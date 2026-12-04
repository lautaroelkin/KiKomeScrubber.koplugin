-- kobold/ui/outlined_icon.lua — KiKome
-- An svg icon in white with a black outline, drawn over a book cover (the
-- "..." of Library's grid and the squares of selection mode, in Library and
-- in Home). Shared by mybooks.lua and library_shelf.lua.

local Blitbuffer  = require("ffi/blitbuffer")
local Device      = require("device")
local Geom        = require("ui/geometry")
local Widget      = require("ui/widget/widget")
local OptionSheet = require("kobold.ui.option_sheet")

local Screen = Device.screen

-- An svg icon in white with a black outline. The svg is drawn once, in black,
-- onto a white scratch buffer, and the dark pixels are kept as a mask. The
-- outline is that mask grown with a round brush (so the corners of the icon
-- keep a smooth edge, which a square brush does not, least of all on a
-- high-density screen like the Kindle's); mask and outline are kept as
-- horizontal runs of pixels, painted in black and then the mask in white.
-- (A white tint of the svg itself does not come out white.)
local OutlinedIcon = Widget:extend{ name = nil, size = 0 }

-- Horizontal runs { x, y, length, ... } of the set pixels of a grid of n x n
-- (grid[y * n + x] = true), moved by (-shift, -shift).
local function runsOf(grid, n, shift)
    local runs = {}
    for yy = 0, n - 1 do
        local start
        for xx = 0, n do
            local on = xx < n and grid[yy * n + xx]
            if on and not start then
                start = xx
            elseif not on and start then
                runs[#runs + 1] = start - shift
                runs[#runs + 1] = yy - shift
                runs[#runs + 1] = xx - start
                start = nil
            end
        end
    end
    return runs
end

function OutlinedIcon:init()
    local img = OptionSheet.iconWidget(self.name, self.size, Blitbuffer.COLOR_BLACK)
    local mask = Blitbuffer.new(self.size, self.size, Blitbuffer.TYPE_BB8)
    mask:fill(Blitbuffer.COLOR_WHITE)
    pcall(function() img:paintTo(mask, 0, 0) end)
    local n = self.size
    local ink, pts = {}, {}
    for yy = 0, n - 1 do
        for xx = 0, n - 1 do
            local px = mask:getPixel(xx, yy)
            if px and px:getColor8().a < 140 then
                ink[yy * n + xx] = true
                pts[#pts + 1] = xx
                pts[#pts + 1] = yy
            end
        end
    end
    mask:free()
    if img.free then img:free() end

    -- the round brush: every offset within a disc of radius o
    local o = math.max(1, Screen:scaleBySize(1))
    local offs = {}
    for dy = -o, o do
        for dx = -o, o do
            if dx * dx + dy * dy <= o * o + o then offs[#offs + 1] = { dx, dy } end
        end
    end
    local m = n + 2 * o
    local grown = {}
    for i = 1, #pts, 2 do
        for _k, off in ipairs(offs) do
            grown[(pts[i + 1] + off[2] + o) * m + (pts[i] + off[1] + o)] = true
        end
    end
    self.black_runs = runsOf(grown, m, o)
    self.white_runs = runsOf(ink, n, 0)
end

function OutlinedIcon:getSize() return Geom:new{ w = self.size, h = self.size } end

function OutlinedIcon:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.size, h = self.size }
    local runs = self.black_runs
    for i = 1, #runs, 3 do
        bb:paintRect(x + runs[i], y + runs[i + 1], runs[i + 2], 1, Blitbuffer.COLOR_BLACK)
    end
    runs = self.white_runs
    for i = 1, #runs, 3 do
        bb:paintRect(x + runs[i], y + runs[i + 1], runs[i + 2], 1, Blitbuffer.COLOR_WHITE)
    end
end

function OutlinedIcon:free() end

return OutlinedIcon
