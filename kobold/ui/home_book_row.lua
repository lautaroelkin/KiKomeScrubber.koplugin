-- kobold/ui/home_book_row.lua — KiKome
-- The header line of the book being read, shared by the views of the top of Home that are not the row of
-- recent books or the Current book card (the Clock card and the Daily goal card). It is the same height as
-- the "Your Books >" header of the row of recent books, at the same place, and level with the marks of
-- the top of Home at the top right corner, so the four views line up. No buttons, no fills:
--
--      > Title of the book being read  |  [details icon]
--
-- Tapping the play icon or the title opens the book; tapping the details icon (or holding anywhere on
-- the line) opens Book Details. The hit areas reach down over the gap under the line, so the finger has
-- more than the 24 dp or so the line takes.
--
-- HomeBookRow.build(file, title, max_w, row_h) returns the row, its rects relative to the row (read,
-- details) and its height; nil when there is no book. `row_h` is the height of the header of the row of
-- recent books (home.lua passes it), so the pager's dots are centred on the line.

local Blitbuffer      = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device          = require("device")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local TextWidget      = require("ui/widget/textwidget")
local KoboldWidgets   = require("kobold.ui.widgets")
local OptionSheet     = require("kobold.ui.option_sheet")

local Screen = Device.screen
local BLACK  = Blitbuffer.COLOR_BLACK

local HomeBookRow = {}

-- The height of the line when home.lua does not say, and the gap between it and what goes under it, in dp.
HomeBookRow.PILL_H   = 24
HomeBookRow.PILL_GAP = 8

local function U(n) return Screen:scaleBySize(n) end

-- The thin vertical line between the title and the details icon.
local function hairLine(h, color)
    return FrameContainer:new{
        bordersize = 0, padding = 0, background = color,
        CenterContainer:new{
            dimen = Geom:new{ w = math.max(1, U(1)), h = h },
            HorizontalSpan:new{ width = 0 },
        },
    }
end

function HomeBookRow.build(file, title, max_w, row_h)
    if not file then return nil end

    local face = KoboldWidgets.face(17)
    local probe = TextWidget:new{ text = "Ag", face = face, bold = true }
    local text_h = probe:getSize().h
    probe:free()

    local h           = row_h or math.max(text_h + U(2), U(HomeBookRow.PILL_H))
    local play_sz     = U(14)
    local play_gap    = U(6)
    local sep_gap     = U(10)
    local sep_w       = math.max(1, U(1))
    local details_sz  = U(16)
    local muted       = KoboldWidgets.subtitleColor()

    local fixed_w = play_sz + play_gap + sep_gap + sep_w + sep_gap + details_sz
    local label
    if type(title) == "string" and title ~= "" then
        label = TextWidget:new{
            text = title, face = face, bold = true, fgcolor = BLACK,
            max_width = math.max(U(40), max_w - fixed_w),
        }
    end
    local label_w = label and label:getSize().w or 0

    local content = HorizontalGroup:new{ align = "center",
        OptionSheet.iconWidget("play", play_sz, BLACK),
    }
    local read_w = play_sz
    if label then
        content[#content + 1] = HorizontalSpan:new{ width = play_gap }
        content[#content + 1] = label
        read_w = read_w + play_gap + label_w
    end
    content[#content + 1] = HorizontalSpan:new{ width = sep_gap }
    content[#content + 1] = hairLine(math.max(U(11), math.floor(text_h * 0.72)), muted)
    content[#content + 1] = HorizontalSpan:new{ width = sep_gap }
    content[#content + 1] = OptionSheet.iconWidget("notepad-text", details_sz, BLACK)
    local total_w = read_w + sep_gap + sep_w + sep_gap + details_sz

    local row = FrameContainer:new{
        width = total_w, height = h, bordersize = 0, padding = 0,
        CenterContainer:new{ dimen = Geom:new{ w = total_w, h = h }, content },
    }

    -- The hit areas: the play icon and the title, and the details icon (at least 36 dp wide), both
    -- reaching down over the gap under the line.
    local hit_h = h + U(HomeBookRow.PILL_GAP)
    local details_x = read_w + math.floor(sep_gap / 2)
    local rel_hits = {
        read    = { x = 0, y = 0, w = details_x, h = hit_h },
        details = { x = details_x, y = 0, w = math.max(U(36), total_w - details_x + U(8)), h = hit_h },
    }
    return row, rel_hits, h
end

return HomeBookRow
