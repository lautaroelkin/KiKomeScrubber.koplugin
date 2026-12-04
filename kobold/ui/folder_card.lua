-- kobold/ui/folder_card.lua — Kobold
-- The picture of a folder in the Library's grid (Files tab), after the
-- collections of a Kindle:
--
--     two sheets peeking out behind the card
--   ┌──────────────┐
--   │ Folder name  │   white header with the name
--   ├──────────────┤
--   │ first book's │   the cover of the folder's first book, whole and as tall
--   │ cover        │   as the card: the header lies over its top (light grey
--   │              │   when there is none)
--   │ (📁 12)      │   a pill: the folder icon and how many books are inside
--   └──────────────┘
--
-- The card has an outline all round, always (whatever the cover outline
-- setting says), because its white header would melt into the white page
-- otherwise. Its corners, and those of the sheets and the pill, follow
-- Settings > Rounded corners: round with it on, square with it off.
--
-- Only ONE cover is used (a folder can hold many books, and decoding a lot of
-- them for one page would make the Library slow). The bitmap is made when
-- painting and released right after, as mosaic_cover.lua does, so rows thrown
-- away by quick tab changes leave nothing behind.
--
-- In a LIST row (opts.compact) the text beside the picture already has the
-- name and the count, so the card keeps its white header but shows the icon
-- at the left of it in the place of the name, and has no pill: nothing is
-- said twice.
--
--   FolderCard.build(name, count, file, w, h, opts)
--     name   the folder's (or collection's) name
--     count  how many books it holds
--     file   path of the first book, or nil (grey body)
--     opts   icon    "folder" (default) or "book-marked" (collections)
--            compact true: the icon in the header instead of the name, no pill

local Blitbuffer      = require("ffi/blitbuffer")
local Device          = require("device")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local TextWidget      = require("ui/widget/textwidget")
local Widget          = require("ui/widget/widget")
local KoboldWidgets   = require("kobold.ui.widgets")
local MosaicCover     = require("kobold.ui.mosaic_cover")
local OptionSheet     = require("kobold.ui.option_sheet")
local Rounded         = require("kobold.ui.rounded")

local Screen = Device.screen

local C_BODY = Blitbuffer.Color8(0xDD)   -- the body when there is no cover

local function U(n) return Screen:scaleBySize(n) end

local FolderCard = Widget:extend{ w = 0, h = 0, name = "", count = 0, file = nil }

function FolderCard:init()
    local w = self.w
    self.lw = math.max(1, U(1))               -- the outline, always there
    self.compact = self.compact and true or false
    self.step = self.compact and U(3) or U(4) -- how far each sheet peeks out
    self.stack_h = 2 * self.step              -- room of the two sheets above the card
    self.pad = self.compact and U(5) or U(8)
    self.rounded = Rounded.enabled()
    self.icon_name = self.icon_name or "folder"
    local card_h = self.h - self.stack_h
    local border = self.lw

    if self.compact then
        -- the same white header as the grid's, with the icon at its left
        -- (iconWidget finds the plugin's own icons/<name>.svg; KoboldWidgets.icon
        -- only looks in KOReader's folders and drew its file-browser folder
        -- instead of "book-marked")
        self.header_h = math.max(math.floor(card_h * 0.26), U(24))
        self.header_icon_size = math.max(U(12), math.floor(self.header_h * 0.6))
        self.header_icon = OptionSheet.iconWidget(self.icon_name, self.header_icon_size, Blitbuffer.COLOR_BLACK)
        return
    end

    self.name_widget = TextWidget:new{
        text = self.name, face = KoboldWidgets.face(14), bold = true,
        max_width = math.max(U(20), w - 2 * self.pad - 2 * self.lw),
    }
    local name_h = self.name_widget:getSize().h
    self.header_h = math.max(math.floor(card_h * 0.26), name_h + 2 * U(6))

    -- the pill: the icon, then the number of books. It must fit inside the
    -- card with the same margin the name has at the left, so on a narrow card
    -- (many columns, or a small cover) the icon, the gaps and the number
    -- shrink until it does, instead of running into the card's right edge.
    local count = tonumber(self.count) or 0
    local label = count > 999 and "999+" or tostring(count)
    local border = self.lw
    local max_pill_w = math.max(U(24), w - 2 * self.pad - 2 * self.lw)
    local function makePill(scale)
        local function s(n) return math.max(1, math.floor(U(n) * scale)) end
        local icon = OptionSheet.iconWidget(self.icon_name, math.max(U(10), s(18)), Blitbuffer.COLOR_BLACK)
        local num = TextWidget:new{
            text = label, face = KoboldWidgets.face(scale < 0.8 and 11 or 13), bold = true,
            fgcolor = Blitbuffer.COLOR_BLACK,
        }
        local row = HorizontalGroup:new{ align = "center", icon, HorizontalSpan:new{ width = s(5) }, num }
        local pad_y = s(3)
        local pill = FrameContainer:new{
            bordersize = border, color = Blitbuffer.COLOR_DARK_GRAY,
            margin = 0, padding = 0,
            padding_left = s(8), padding_right = s(10), padding_top = pad_y, padding_bottom = pad_y,
            radius = self.rounded and math.floor((row:getSize().h + 2 * pad_y + 2 * border) / 2) or 0,
            background = Blitbuffer.COLOR_WHITE,
            row,
        }
        return pill, icon, num
    end
    local scale = 1
    local pill, icon, num = makePill(scale)
    while pill:getSize().w > max_pill_w and scale > 0.45 do
        pill:free()
        scale = scale - 0.1
        pill, icon, num = makePill(scale)
    end
    self.pill = pill
end

function FolderCard:getSize()
    return Geom:new{ w = self.w, h = self.h }
end

-- The two sheets behind the card: the farther one narrower. Drawn BEFORE the
-- card's corners are saved, so where the card's corner is cut they show through.
function FolderCard:paintSheets(bb, x, y, cy, rr)
    local w, lw = self.w, self.lw
    local dark, white = Blitbuffer.COLOR_DARK_GRAY, Blitbuffer.COLOR_WHITE
    local sheets = {
        { inset = math.floor(w * 0.10), top = y },
        { inset = math.floor(w * 0.05), top = y + self.step },
    }
    for _i, s in ipairs(sheets) do
        local sx, sw = x + s.inset, w - 2 * s.inset
        local sh = (cy - s.top) + 2 * rr + U(2)      -- tucked behind the card
        if rr > 0 then
            local radius = math.min(rr, math.floor(sw / 2))
            pcall(function() bb:paintRoundedRect(sx, s.top, sw, sh, dark, radius) end)
            pcall(function()
                bb:paintRoundedRect(sx + lw, s.top + lw, sw - 2 * lw, sh - lw, white, math.max(0, radius - lw))
            end)
        else
            bb:paintRect(sx, s.top, sw, sh, dark)
            bb:paintRect(sx + lw, s.top + lw, sw - 2 * lw, sh - lw, white)
        end
    end
end

function FolderCard:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    local w, lw = self.w, self.lw
    local dark = Blitbuffer.COLOR_DARK_GRAY
    local rounded = self.rounded

    local cy, ch = y + self.stack_h, self.h - self.stack_h      -- the card itself
    local r = rounded and Rounded.radiusFor(w, ch) or 0

    self:paintSheets(bb, x, y, cy, r)
    local snap = rounded and Rounded.snapCorners(bb, x, cy, w, ch, r) or nil

    -- header, white
    bb:paintRect(x, cy, w, ch, Blitbuffer.COLOR_WHITE)
    local body_y = cy + self.header_h
    local body_h = ch - self.header_h

    -- body: the first book's cover, as if it lay under the header (its top is the
    -- part that is hidden), or grey
    local top_off = lw                            -- under the header's line
    local bm = (not self.freed) and MosaicCover.tileBitmap(self.file, w, body_h - top_off, true) or nil
    if bm then
        pcall(function() bb:blitFrom(bm, x, body_y + top_off, 0, 0, w, body_h - top_off) end)
        pcall(function() bm:free() end)
    else
        bb:paintRect(x, body_y, w, body_h, C_BODY)
    end
    bb:paintRect(x, body_y, w, lw, dark)                        -- header / body line

    if not self.freed then
        if self.name_widget then
            -- the folder's name
            local nh = self.name_widget:getSize().h
            self.name_widget:paintTo(bb, x + self.pad, cy + math.floor((self.header_h - nh) / 2))
        elseif self.header_icon then
            -- list rows: the icon in the name's place
            local isz = self.header_icon_size
            self.header_icon:paintTo(bb, x + self.pad + self.lw, cy + math.floor((self.header_h - isz) / 2))
        end
        if self.pill then
            -- the pill, on the body's lower left
            local ps = self.pill:getSize()
            self.pill:paintTo(bb, x + self.pad, cy + ch - self.pad - ps.h)
        end
    end

    -- the outline's straight sides, between the corners (the corners are cut
    -- and outlined along the arc by Rounded.finish)
    bb:paintRect(x + r, cy, w - 2 * r, lw, dark)                 -- top
    bb:paintRect(x + r, cy + ch - lw, w - 2 * r, lw, dark)       -- bottom
    bb:paintRect(x, cy + r, lw, ch - 2 * r, dark)                -- left
    bb:paintRect(x + w - lw, cy + r, lw, ch - 2 * r, dark)       -- right

    if rounded then
        Rounded.finish(bb, x, cy, w, ch, r, lw, snap)
    end
end

function FolderCard:free()
    self.freed = true   -- a repaint still waiting for a discarded row draws no bitmap
    if self.name_widget then pcall(function() self.name_widget:free() end) end
    if self.header_icon then pcall(function() self.header_icon:free() end) end
    if self.pill then pcall(function() self.pill:free() end) end
end

local M = {}

function M.build(name, count, file, w, h, opts)
    opts = opts or {}
    return FolderCard:new{
        w = w, h = h, name = name, count = count, file = file,
        icon_name = opts.icon, compact = opts.compact,
    }
end

return M
