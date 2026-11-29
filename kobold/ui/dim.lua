-- kobold/ui/dim.lua — Kobold
-- The darkened screen behind a sheet or a page (the layer the X-Ray cards use),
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
-- Dim.show(alpha) takes how dark it gets (0 = not at all, 1 = black); the
-- default is Dim.ALPHA. If the AlphaContainer is missing the layer does
-- nothing, so the sheet still works, just without the darkening.

local Blitbuffer = require("ffi/blitbuffer")
local Device     = require("device")
local Geom       = require("ui/geometry")
local Refresh    = require("kobold.ui.refresh")
local UIManager  = require("ui/uimanager")
local Widget     = require("ui/widget/widget")

local Screen = Device.screen

local Dim = {}

Dim.ALPHA = 0.4

local Layer = Widget:extend{ name = "kobold_dim_layer", alpha = nil }

function Layer:init()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    local ok, AlphaContainer = pcall(require, "ui/widget/container/alphacontainer")
    if ok and AlphaContainer then
        local black = {
            getSize = function() return Geom:new{ w = W, h = H } end,
            paintTo = function(_this, bb, x, y)
                bb:paintRoundedRect(x, y, W, H, Blitbuffer.COLOR_BLACK, 0)
            end,
        }
        self.alpha_box = AlphaContainer:new{ alpha = self.alpha or Dim.ALPHA, black }
    end
end

function Layer:getSize()
    return self.dimen
end

function Layer:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    if self.alpha_box then pcall(self.alpha_box.paintTo, self.alpha_box, bb, x, y) end
end

function Layer:onCloseWidget()
    if self.alpha_box then
        pcall(self.alpha_box.onCloseWidget, self.alpha_box)
        self.alpha_box = nil
    end
end

-- Shows the layer (the whole screen is refreshed once: it gets darker).
-- Returns it, to give to Dim.close.
function Dim.show(alpha)
    local layer = Layer:new{ alpha = alpha }
    UIManager:show(layer, "ui", layer.dimen)
    -- Once more when the panel is free, in case this first update is lost (on
    -- e-ink the tap's own update often is still running): the darkening is the
    -- whole screen, so a lost update would leave part of it bright.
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
