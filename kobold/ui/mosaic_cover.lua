-- kobold/ui/mosaic_cover.lua — Kobold
-- The picture of a folder / author / series / collection in the Library: ONE
-- cover-shaped box (the caller gives it a book's proportion) with a mosaic of
-- up to three covers inside, as Google Play Books shows its collections: the
-- first book big on the left, the second and the third stacked on the right.
-- With only two books the second fills the whole right column.
--
--   MosaicCover.build(files, w, h)   files: 2 or 3 paths (a book's cover each)
--
-- Every tile is a cover scaled and cropped from the middle to fill its slot
-- (a tile that has no cover yet is a light grey one, and the page redraws when
-- the cover is extracted). The box has the same outline and rounded corners as
-- a cover (Settings > Appearance), so it sits among them like one more cover.

local Blitbuffer    = require("ffi/blitbuffer")
local Device        = require("device")
local Geom          = require("ui/geometry")
local Widget        = require("ui/widget/widget")
local KoboldCovers  = require("kobold.data.covers")
local KoboldWidgets = require("kobold.ui.widgets")
local Rounded       = require("kobold.ui.rounded")

local Screen = Device.screen

local COVER_RATIO = 1.5            -- height / width of a book cover
local BIG = 0.62                   -- width of the big tile, of the box's
local C_TILE = Blitbuffer.Color8(0xDD)

-- The cover of `file` scaled and cropped (from the middle) to exactly tw x th,
-- or nil when the book has no cover (yet).
local function tileBitmap(file, tw, th, from_bottom)
    if not file or tw < 1 or th < 1 then return nil end
    -- ask for a bitmap big enough to fill the slot, not just to fit in it
    local need_w = math.max(tw, math.ceil(th / COVER_RATIO))
    local need_h = math.ceil(need_w * COVER_RATIO)
    local src = KoboldCovers.get(file, need_w, need_h)
    if not src then return nil end
    local sw, sh = src:getWidth(), src:getHeight()
    local want = tw / th
    local cx, cy, cw, ch = 0, 0, sw, sh
    if sw / sh > want then
        cw = math.max(1, math.floor(sh * want + 0.5))
        cx = math.floor((sw - cw) / 2)
    else
        ch = math.max(1, math.floor(sw / want + 0.5))
        -- from_bottom: the whole cover is taken as lying under something that
        -- hides its top (the folder card's white header), so what shows is its
        -- bottom part, and only the top is lost; otherwise cut from the middle
        cy = from_bottom and (sh - ch) or math.floor((sh - ch) / 2)
    end
    local ok_crop, crop = pcall(Blitbuffer.new, cw, ch, src:getType())
    if not ok_crop or not crop then return nil end
    local ok, out = pcall(function()
        crop:blitFrom(src, 0, 0, cx, cy, cw, ch)
        return crop:scale(tw, th)
    end)
    -- the crop is released whatever happened (its memory is not Lua's)
    pcall(function() crop:free() end)
    if ok and out then return out end
    return nil
end

local MosaicCover = Widget:extend{ w = 0, h = 0, files = nil, line = 0 }

function MosaicCover:init()
    local line = self.line
    local iw, ih = self.w - 2 * line, self.h - 2 * line
    local g = math.max(1, Screen:scaleBySize(2))   -- the light gap between tiles
    local lw = math.floor((iw - g) * BIG)
    local rw = iw - lw - g
    local rx = line + lw + g
    local files = self.files
    local tiles = { { x = line, y = line, w = lw, h = ih, file = files[1] } }
    if files[3] then
        local h1 = math.floor((ih - g) / 2)
        tiles[2] = { x = rx, y = line, w = rw, h = h1, file = files[2] }
        tiles[3] = { x = rx, y = line + h1 + g, w = rw, h = ih - g - h1, file = files[3] }
    else
        tiles[2] = { x = rx, y = line, w = rw, h = ih, file = files[2] }
    end
    -- Only the layout is kept: the bitmaps are made when painting and released
    -- right after, so rows that are thrown away (quick tab changes) leave no
    -- bitmaps behind.
    self.tiles = tiles
end

function MosaicCover:getSize()
    return Geom:new{ w = self.w, h = self.h }
end

function MosaicCover:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    local rounded = Rounded.enabled()
    local r = Rounded.radiusFor(self.w, self.h)
    -- the grey of the corners is kept before painting, to put back what lies outside the arc
    local snap = rounded and Rounded.snapCorners(bb, x, y, self.w, self.h, r) or nil
    bb:paintRect(x, y, self.w, self.h, Blitbuffer.COLOR_WHITE)   -- the gaps between tiles
    if not self.freed then
        for _i, t in ipairs(self.tiles) do
            local bm = tileBitmap(t.file, t.w, t.h)
            if bm then
                pcall(function() bb:blitFrom(bm, x + t.x, y + t.y, 0, 0, t.w, t.h) end)
                pcall(function() bm:free() end)
            else
                bb:paintRect(x + t.x, y + t.y, t.w, t.h, C_TILE)
            end
        end
    end
    if rounded then
        Rounded.finish(bb, x, y, self.w, self.h, r, self.line, snap)
    elseif self.line > 0 then
        local c, l = Blitbuffer.COLOR_DARK_GRAY, self.line
        bb:paintRect(x, y, self.w, l, c)
        bb:paintRect(x, y + self.h - l, self.w, l, c)
        bb:paintRect(x, y, l, self.h, c)
        bb:paintRect(x + self.w - l, y, l, self.h, c)
    end
end

function MosaicCover:free()
    self.freed = true   -- a repaint still waiting for a discarded row draws only grey tiles
end

local M = {}

-- (also used by folder_card.lua for the folder's one cover)
M.tileBitmap = tileBitmap

function M.build(files, w, h, opts)
    return MosaicCover:new{ w = w, h = h, files = files, line = KoboldWidgets.outlineWidth(opts) }
end

return M
