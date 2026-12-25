-- kobold/ui/dim.lua — Kobold
-- The dithered screen behind a sheet or a page (a checkerboard of black pixels),
-- as a window of its own that sits right under the widget it darkens:
--
--   local Dim = require("kobold.ui.dim")
--   widget.dim_layer = Dim.show()          -- before UIManager:show(widget, ...)
--   ...
--   Dim.close(widget.dim_layer)            -- when the widget goes away
--
-- Being a window of its own it is painted once, when it is shown, and not
-- again each time the widget above it is painted: a partial refresh of the
-- sheet (a tap on a chip, a star) cannot darken what is around it a second
-- time, and the rounded corners of the sheet never get darker and darker.
-- When everything is painted again (the keyboard going away, say) the stack
-- is painted in order: screen, layer, sheet.
--
-- Dim.show() puts that layer up. A widget that paints its own background can
-- call Dim.paint(bb, x, y, w, h) instead.

local Blitbuffer = require("ffi/blitbuffer")
local Device     = require("device")
local Geom       = require("ui/geometry")
local Refresh    = require("kobold.ui.refresh")
local UIManager  = require("ui/uimanager")
local Widget     = require("ui/widget/widget")

local Screen = Device.screen

local Dim = {}

Dim.CELL = 2.5   -- size of each square before scaling: bigger = more visible

local tile -- the checkerboard, built once and reused

-- Only the first two rows of squares are set pixel by pixel; the rest is
-- copied by doubling, which is fast.
local function buildTile(w, h, cell)
    local bb = Blitbuffer.new(w, h, Blitbuffer.TYPE_BB8A)
    local on, off = Blitbuffer.Color8A(0, 0xFF), Blitbuffer.Color8A(0, 0)
    local seed_h = math.min(cell * 2, h)
    for py = 0, seed_h - 1 do
        local row = math.floor(py / cell)
        for px = 0, w - 1 do
            bb:setPixel(px, py, (math.floor(px / cell) + row) % 2 == 0 and on or off)
        end
    end
    local done = seed_h
    while done < h do
        local n = math.min(done, h - done)
        bb:blitFrom(bb, 0, done, 0, 0, w, n)
        done = done + n
    end
    return bb
end

function Dim.paint(bb, x, y, w, h)
    local cell = math.max(2, math.floor(Screen:scaleBySize(Dim.CELL) + 0.5))
    if not tile or tile.cell ~= cell or tile.w ~= w or tile.h ~= h then
        if tile then tile.bb:free() end
        tile = { bb = buildTile(w, h, cell), w = w, h = h, cell = cell }
    end
    bb:alphablitFrom(tile.bb, x, y, 0, 0, w, h)
end

local Layer = Widget:extend{ name = "kobold_dim_layer" }

function Layer:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
end

function Layer:getSize()
    return self.dimen
end

function Layer:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    Dim.paint(bb, x, y, self.dimen.w, self.dimen.h)
end

-- Shows the layer (the whole screen is refreshed once: it gets darker).
-- Returns it, to give to Dim.close.
function Dim.show()
    local layer = Layer:new{}
    UIManager:show(layer, "ui", layer.dimen)
    -- Once more when the panel is free, in case this first update is lost (on
    -- e-ink the tap's own update often is still running): the pattern covers
    -- the whole screen, so a lost update would leave part of it without it.
    Refresh.settle(layer, function() return layer.dimen end)
    return layer
end

-- Takes the layer away and refreshes the whole screen, so no dark is left.
-- Safe to call with nil or twice.
function Dim.close(layer)
    if not layer or layer.closed_by_dim then return end
    layer.closed_by_dim = true
    layer._kobold_settle = nil   -- a pending second update is no longer wanted
    UIManager:close(layer, "ui", layer.dimen)
end

return Dim
