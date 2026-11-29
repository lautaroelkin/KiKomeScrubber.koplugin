-- kobold/ui/cover_stack.lua — Kobold
-- Two covers as in Google Play Books' lists: the front one big, and the one
-- behind it showing only a narrow edge to its right, both standing on the same
-- line. The whole is a box with the proportion of a single book (2:3), so a row
-- with a stack is as wide as a row with one cover.
--
--   CoverStack.build(front_file, back_file, cell_w, cell_h, centered)
--
-- Returns a widget exactly cell_w x cell_h. `centered`: the stack sits in the
-- middle of the box (a list row); else it stands on its bottom edge, as the
-- covers of a grid do.

local Device       = require("device")
local Geom         = require("ui/geometry")
local OverlapGroup = require("ui/widget/overlapgroup")
local KoboldWidgets = require("kobold.ui.widgets")
local Rounded      = require("kobold.ui.rounded")

local Screen = Device.screen

local COVER_RATIO = 1.5   -- height / width of a book cover
local PEEK = 0.14         -- how much of the back cover shows, of the front cover's width
local BACK = 0.88         -- the size of the back cover, of the front cover's

local CoverStack = {}

-- Size a cover really takes when asked for in w x h (a real cover keeps its shape).
local function slotSize(file, w, h)
    local sw, sh = KoboldWidgets.coverSize(file, w, h)
    return math.min(sw or w, w), math.min(sh or h, h)
end

function CoverStack.build(front, back, cell_w, cell_h, centered)
    local fbw = math.min(math.floor(cell_w / (1 + PEEK)), math.floor(cell_h / COVER_RATIO))
    local fbh = math.floor(fbw * COVER_RATIO)
    local fcw, fch = slotSize(front, fbw, fbh)
    local peek = math.max(Screen:scaleBySize(6), math.floor(fcw * PEEK))

    local bbw = math.floor(fbw * BACK)
    local bbh = math.floor(bbw * COVER_RATIO)
    local bcw, bch = slotSize(back, bbw, bbh)

    -- The back cover ends `peek` to the right of the front one; the rest of it
    -- is hidden behind the front cover. The pair is centred in the box.
    local back_x = math.max(0, math.min(cell_w - bcw, fcw + peek - bcw))
    local total = math.max(fcw, back_x + bcw)
    local x0 = math.max(0, math.floor((cell_w - total) / 2))

    local bottom = cell_h
    if centered then bottom = math.floor((cell_h - fch) / 2) + fch end

    local back_cover = Rounded.cover(back, bbw, bbh, { outline = true })
    back_cover.overlap_offset = { x0 + back_x, math.max(0, bottom - bch) }
    local front_cover = Rounded.cover(front, fbw, fbh, { outline = true })
    front_cover.overlap_offset = { x0, math.max(0, bottom - fch) }

    return OverlapGroup:new{
        dimen = Geom:new{ w = cell_w, h = cell_h },
        back_cover,
        front_cover,
    }
end

return CoverStack
