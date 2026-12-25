-- kobold/ui/general_stats.lua — KiKome
-- The reading statistics of every book together, on a full screen, opened from the
-- clock of the status bar and from the More menu. The same look as the rest of the
-- plugin: soft grey cards, black for what matters, one number big and the rest small.
--
--   Week | Month | Year | All time     one control at the top: each is a tab of its own
--   Goals                             a grey pill beside the refresh button (black while it is open, no tab chosen
--                                     then; any tab leaves it): the daily goal (a ring, the last 7 days) and the
--                                     books finished this year against the yearly goal (the "ahead / behind pace" note
--                                     at the right of the count, to save a row) and, under them, the covers of the
--                                     books finished this year: a row that slides sideways with a swipe (as the
--                                     recent books of Home), its covers cut a little in from the edges of the card.
--                                     Tapping the first two cards sets their goal.
--
--   Week, Month and Year (the last 7 days, 30 days, 12 months):
--     Overview        time read (and how it compares with the range before) with the
--                     pages, the days with reading and the books as grey buttons at the side
--     Reading time    one bar per day (week), per five days (month: six bars) or per month
--                     (year); tap a bar for its time. The week also shows the pages read
--                     (the average a day, or the day that is tapped) next to the time
--     Most read       the covers of the books of the range, the time on each in a black pill
--                     (CoverBadge); no bar under them: it would look like the progress of the book.
--                     In Week (weekPodium) it is one grey box with at most three books, the first at
--                     the left, the second at its right and the third at the right of all, each cover
--                     with its information at its right (rank and time read, pages read, part of the
--                     book read); with two books two covers, with one only that one
--
--   Year (two cards): the summary (the ‹ year › switcher, the time read, how it compares with the year
--     before, the best streak and the best day) and, in ONE grey card, the 12 monthly pills with the
--     three most read books of the month that is tapped (or of the year) under them
--
--   All time (two cards, so it fits a small screen):
--     Summary         one card with three parts: a row of grey pills (time read, pages, days
--                     and since when); under it, at the left, Books (the library by status) and, at
--                     the right, Most read (the three books read the most, ever: the first one in a
--                     grey pill, with the black badge (award icon + "#1" + time) inside its cover,
--                     centred at the bottom)
--     Habits          one card with how you read: the 24 hours of the day with the busiest hour
--                     next to the title ("Most reading at 9 PM") and a label for the kind of reader
--                     you are (Night owl, Early bird...), your favourite day of the week (with the
--                     seven days as small bars) and the three authors you read the most
--
-- The cards of a tab are put in pages (as many as fit the screen, never cut): swipe to the
-- side (or up and down) or tap the dots. A card grows a little when there is room (the bars
-- get taller) and the screen is the same on a phone, an e-reader or in landscape.
--
-- Speed: the screen is painted at once with the tab chosen and its cards come a moment
-- later (the first time a tab is opened, its numbers are read from the database then; see
-- data/stats.lua). What is slowest comes after that, card by card: the pages and books of a
-- range, the covers of Most read and the library count show "..." and draw again when they are
-- ready. The bars and squares are drawn directly instead of being one widget each.
-- Every card and query is timed in KOReader's log ("[kobold perf] stats ...").
--
-- Covers: the first time a book's cover is drawn on this screen it is a grey placeholder
-- (the same shape), the screen is painted, and only then the cover is read and drawn
-- (see coverOrPlaceholder / scheduleCovers), so the person sees that something loads.
--
--   require("kobold.ui.general_stats").show()

local Blitbuffer      = require("ffi/blitbuffer")
local BottomContainer = require("ui/widget/container/bottomcontainer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device          = require("device")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local GestureRange    = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local InputContainer  = require("ui/widget/container/inputcontainer")
local LeftContainer   = require("ui/widget/container/leftcontainer")
local LineWidget      = require("ui/widget/linewidget")
local OverlapGroup    = require("ui/widget/overlapgroup")
local RightContainer  = require("ui/widget/container/rightcontainer")
local TextBoxWidget   = require("ui/widget/textboxwidget")
local TextWidget      = require("ui/widget/textwidget")
local UIManager       = require("ui/uimanager")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")
local Widget          = require("ui/widget/widget")
local logger          = require("logger")
local _               = require("kobold.i18n")
local CoverBadge      = require("kobold.ui.cover_badge")
local KoboldClock     = require("kobold.data.clock")
local KoboldCovers    = require("kobold.data.covers")
local KoboldPerf      = require("kobold.data.perf")
local KoboldPrefs     = require("kobold.data.prefs")
local KoboldStats     = require("kobold.data.stats")
local KoboldWidgets   = require("kobold.ui.widgets")

local Screen = Device.screen
local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
-- The soft grey of the cards and the grey of lines and empty tracks, as in book details.
local SOFT = Blitbuffer.COLOR_GRAY_E or Blitbuffer.COLOR_LIGHT_GRAY
local LINE = Blitbuffer.COLOR_LIGHT_GRAY
local MID  = Blitbuffer.Color8(0x77)   -- the bars that are not the one that matters
local MIDTEXT = Blitbuffer.Color8(0x4A)   -- the text that is not the one that matters: dark enough to read on an e-reader
local PILL = Blitbuffer.Color8(0xD6)   -- the grey buttons of the overview, a little darker than the card
local PLACEHOLDER = Blitbuffer.Color8(0xBE)   -- a cover that has not been read yet (darker than card and pill)
-- The squares of the consistency grid, from a day with little reading to one with the most.
local HEAT = {
    Blitbuffer.Color8(0xDF),
    Blitbuffer.Color8(0xBF),
    Blitbuffer.Color8(0x8F),
    Blitbuffer.Color8(0x55),
    BLACK,
}

local MAX_W = 640   -- dp: on a wide screen the cards stay this wide, in the middle

-- Timing lines in the log. Set to false to turn them off.
local PROFILE = true

local function U(n) return Screen:scaleBySize(n) end

local Module = {}

local GeneralStats = InputContainer:extend{
    name = "kobold_general_stats",
    covers_fullscreen = true,
    dithered = true,
}

-- ── Small pieces ───────────────────────────────────────────────────────────

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

local function mark() return PROFILE and KoboldPerf.start() or nil end

local function logged(label, t, ...)
    if t then KoboldPerf.log(label, t, ...) end
end

-- Runs fn once the screen has been painted (the tick after the next one).
local function later(fn)
    if UIManager.tickAfterNext then
        UIManager:tickAfterNext(fn)
    else
        UIManager:scheduleIn(0.1, fn)
    end
end

-- A filled rectangle, with rounded corners when radius > 0.
local function paintFill(bb, x, y, w, h, color, radius)
    if w <= 0 or h <= 0 then return end
    local r = clamp(radius or 0, 0, math.floor(math.min(w, h) / 2))
    if r > 0 then
        bb:paintRoundedRect(x, y, w, h, color, r)
    else
        bb:paintRect(x, y, w, h, color)
    end
end

-- A w x h filled rectangle with rounded corners: one widget that paints itself.
local Fill = Widget:extend{ width = 0, height = 0, color = nil, radius = 0 }

function Fill:getSize() return Geom:new{ w = self.width, h = self.height } end

function Fill:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    paintFill(bb, x, y, self.width, self.height, self.color or BLACK, self.radius)
end

local function rect(w, h, color, radius)
    return Fill:new{ width = w, height = h, color = color, radius = radius or 0 }
end

-- A window w x h on a row that is wider than it (the finished books of Goals): the row is painted aside
-- and the part from `offset` on is copied, so what does not fit is cut at the edges of the window. `bg` is
-- the colour behind the row (the card).
local ClipRow = Widget:extend{ width = 0, height = 0, offset = 0, child = nil, bg = nil }

function ClipRow:getSize() return Geom:new{ w = self.width, h = self.height } end

function ClipRow:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    local full_w = math.max(self.child:getSize().w, self.offset + self.width)
    local off = Blitbuffer.new(full_w, self.height, bb:getType())
    off:fill(self.bg or WHITE)
    self.child:paintTo(off, 0, 0)
    bb:blitFrom(off, x, y, self.offset, 0, self.width, self.height)
    off:free()
end

function ClipRow:free()
    if self.child and self.child.free then self.child:free() end
end

-- Vertical yearly consistency grid (7 columns Mon..Sun x ~53 week rows):
-- cells[yday] = { level = 0..5, month = 1..12 }
-- level 0 = past unread, 1..4 = reading intensity, 5 = future day of the year.
local YearHeat = Widget:extend{
    rows = 0, cell = 0, gap = 0, first_wday = 1, cells = nil, sel_month = nil,
    ind_w = 0, ind_gap = 0,
}

function YearHeat:getSize()
    local side = (self.ind_w > 0) and (self.ind_w + self.ind_gap) or 0
    return Geom:new{
        w = 2 * side + 7 * self.cell + 6 * self.gap,
        h = self.rows * self.cell + (self.rows - 1) * self.gap,
    }
end

function YearHeat:paintTo(bb, x, y)
    local size = self:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = size.w, h = size.h }
    local step = self.cell + self.gap
    local radius = math.floor(self.cell / 2)
    local inner_r = math.max(0, radius - U(1))
    local sel = self.sel_month
    local side = (self.ind_w > 0) and (self.ind_w + self.ind_gap) or 0
    local grid_x = x + side
    local min_row, max_row
    for yday, c in ipairs(self.cells or {}) do
        local slot = (self.first_wday - 1) + (yday - 1)
        local col = slot % 7
        local row = math.floor(slot / 7)
        local cx = grid_x + col * step
        local cy = y + row * step
        local lvl = c.level
        if lvl == 5 then
            paintFill(bb, cx, cy, self.cell, self.cell, LINE, radius)
            if self.cell > U(2) then
                paintFill(bb, cx + U(1), cy + U(1), self.cell - U(2), self.cell - U(2), WHITE, inner_r)
            end
        else
            paintFill(bb, cx, cy, self.cell, self.cell, HEAT[lvl + 1], radius)
        end
        if sel and c.month == sel then
            if not min_row or row < min_row then min_row = row end
            if not max_row or row > max_row then max_row = row end
        end
    end
    if sel and min_row and max_row and self.ind_w > 0 then
        local bar_y = y + min_row * step
        local bar_h = (max_row - min_row) * step + self.cell
        local bar_r = math.floor(self.ind_w / 2)
        paintFill(bb, x, bar_y, self.ind_w, bar_h, BLACK, bar_r)
        paintFill(bb, x + size.w - self.ind_w, bar_y, self.ind_w, bar_h, BLACK, bar_r)
    end
end

-- The wooden board the covers stand on: a light top lip and a darker front. The same board as the grid of
-- Home (ShelfBoard in ui/library_shelf.lua).
local ShelfBoard = Widget:extend{ width = 0, height = 0 }

function ShelfBoard:getSize() return Geom:new{ w = self.width, h = self.height } end

function ShelfBoard:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    local lip = math.max(2, math.floor(self.height * 0.4))
    bb:paintRect(x, y, self.width, lip, Blitbuffer.COLOR_LIGHT_GRAY)
    bb:paintRect(x, y + lip, self.width, self.height - lip, Blitbuffer.COLOR_GRAY)
end

-- A ring (the daily goal): a grey track and, over it, the part reached in black, from the top, clockwise.
local Ring = Widget:extend{ size = 0, thickness = 0, fraction = 0 }

function Ring:getSize() return Geom:new{ w = self.size, h = self.size } end

function Ring:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.size, h = self.size }
    local t = math.max(2, self.thickness)
    local outer = math.floor(self.size / 2)
    local cx, cy = x + outer, y + outer
    pcall(function()
        bb:paintCircle(cx, cy, outer, LINE, t)
        local f = clamp(self.fraction or 0, 0, 1)
        if f <= 0 then return end
        if f >= 1 then
            bb:paintCircle(cx, cy, outer, BLACK, t)
            return
        end
        local r = outer - t / 2
        local n = math.max(24, math.ceil(2 * math.pi * r / math.max(1, t / 3)))
        local steps = math.max(1, math.floor(n * f))
        local dot = math.max(1, math.floor(t / 2))
        for i = 0, steps do
            local a = -math.pi / 2 + 2 * math.pi * f * (i / steps)
            bb:paintCircle(math.floor(cx + r * math.cos(a) + 0.5), math.floor(cy + r * math.sin(a) + 0.5), dot, BLACK)
        end
    end)
end

-- A horizontal bar: a grey track with the part reached in black (rounded; never thinner than it is tall).
local function progressBar(w, h, fraction)
    local fill = math.floor(w * clamp(fraction or 0, 0, 1) + 0.5)
    local group = OverlapGroup:new{ dimen = Geom:new{ w = w, h = h }, rect(w, h, LINE, math.floor(h / 2)) }
    if fill > 0 then group[#group + 1] = rect(math.max(fill, h), h, BLACK, math.floor(h / 2)) end
    return group
end

-- Bars side by side, bottom aligned, all painted by one widget: items = { { v, color, zero_color } }.
-- The tallest `max_v` is the whole height; a column with nothing is only a small dot.
local Bars = Widget:extend{ width = 0, height = 0, items = nil, max_v = 0, col_w = 0, bar_w = 0, radius = nil }

function Bars:getSize() return Geom:new{ w = self.width, h = self.height } end

function Bars:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    local dot_h = clamp(self.bar_w, U(3), U(6))
    local radius = self.radius or math.floor(self.bar_w / 2)
    local off = math.floor((self.col_w - self.bar_w) / 2)
    for i, it in ipairs(self.items) do
        local h, color = dot_h, it.zero_color or LINE
        if it.v > 0 and self.max_v > 0 then
            h = math.max(dot_h, math.floor(self.height * it.v / self.max_v))
            color = it.color
        end
        paintFill(bb, x + (i - 1) * self.col_w + off, y + self.height - h, self.bar_w, h, color, radius)
    end
end

-- Stock-market style continuous line chart for 24 hourly values, with horizontal
-- reference gridlines, subtle area fill beneath the curve, and a highlighted peak dot.
local StockChart = Widget:extend{
    width = 0, height = 0, values = nil, max_v = 0, peak_idx = nil, sel_idx = nil,
}

function StockChart:getSize() return Geom:new{ w = self.width, h = self.height } end

function StockChart:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    local vals = self.values or {}
    local n = #vals
    if n < 2 or self.width <= 0 or self.height <= 0 then return end

    local pad_x = U(4)
    local pad_top = U(6)
    local pad_bot = U(4)
    local plot_w = math.max(1, self.width - 2 * pad_x)
    local plot_h = math.max(1, self.height - pad_top - pad_bot)
    local base_y = y + pad_top + plot_h
    local max_v = self.max_v or 0

    -- Subtle horizontal reference gridlines (top & mid dashed, baseline solid)
    local dash, gap = U(4), U(4)
    for _i, gy in ipairs({ y + pad_top, y + pad_top + math.floor(plot_h / 2) }) do
        local gx = x + pad_x
        local gx_end = x + pad_x + plot_w
        while gx < gx_end do
            bb:paintRect(gx, gy, math.min(dash, gx_end - gx), U(1), LINE)
            gx = gx + dash + gap
        end
    end
    bb:paintRect(x + pad_x, base_y, plot_w, U(1), LINE)

    -- Compute (px, py) coordinates for each hour
    local px, py = {}, {}
    for i = 1, n do
        px[i] = x + pad_x + math.floor((i - 1) * plot_w / (n - 1) + 0.5)
        local ratio = (max_v > 0) and (vals[i] / max_v) or 0
        py[i] = y + pad_top + math.floor((1 - ratio) * plot_h + 0.5)
    end

    -- Subtle area shading under the line (2px columns to minimize FFI calls)
    local area_col = PILL
    for i = 1, n - 1 do
        local x0, x1 = px[i], px[i + 1]
        local y0, y1 = py[i], py[i + 1]
        local span = math.max(1, x1 - x0)
        for cx = x0, x1 - 1, 2 do
            local t = (cx - x0) / span
            local cy = math.floor(y0 + t * (y1 - y0) + 0.5)
            if cy < base_y then
                bb:paintRect(cx, cy, math.min(2, x1 - cx), base_y - cy, area_col)
            end
        end
    end

    -- Crisp continuous polyline (flat spans drawn in one call)
    local thick = math.max(2, U(2))
    local half_t = math.floor(thick / 2)
    for i = 1, n - 1 do
        local x0, x1 = px[i], px[i + 1]
        local y0, y1 = py[i], py[i + 1]
        if y0 == y1 then
            bb:paintRect(x0, y0 - half_t, math.max(1, x1 - x0 + 1), thick, BLACK)
        else
            local span = math.max(1, x1 - x0)
            local prev_cy = y0
            for cx = x0, x1 do
                local t = (cx - x0) / span
                local cy = math.floor(y0 + t * (y1 - y0) + 0.5)
                local top_y = math.min(prev_cy, cy) - half_t
                local bot_y = math.max(prev_cy, cy) + (thick - half_t)
                bb:paintRect(cx, top_y, 1, math.max(thick, bot_y - top_y), BLACK)
                prev_cy = cy
            end
        end
    end

    -- Vertical guide & ring marker on selected or peak hour
    local focus = self.sel_idx or self.peak_idx
    if focus and px[focus] and max_v > 0 then
        local fx, fy = px[focus], py[focus]
        local dy = fy + U(5)
        while dy < base_y do
            bb:paintRect(fx, dy, U(1), math.min(U(3), base_y - dy), MID)
            dy = dy + U(6)
        end
        local r_out = U(4)
        local r_in = math.max(1, U(1.5))
        bb:paintRoundedRect(fx - r_out, fy - r_out, r_out * 2, r_out * 2, BLACK, r_out)
        bb:paintRoundedRect(fx - r_in, fy - r_in, r_in * 2, r_in * 2, WHITE, r_in)
    end
end

-- The squares of the consistency grid, painted by one widget: levels[column][row] is
-- 0..4 (index of HEAT less one), or -1 for a day that has not come yet (nothing drawn).
local Heat = Widget:extend{ cols = 0, cell = 0, gap = 0, levels = nil }

function Heat:getSize()
    return Geom:new{
        w = self.cols * self.cell + (self.cols - 1) * self.gap,
        h = 7 * self.cell + 6 * self.gap,
    }
end

function Heat:paintTo(bb, x, y)
    local size = self:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = size.w, h = size.h }
    local step = self.cell + self.gap
    local radius = U(3)
    for k = 1, self.cols do
        local col = self.levels[k]
        for r = 1, 7 do
            local level = col and col[r]
            if level and level >= 0 then
                paintFill(bb, x + (k - 1) * step, y + (r - 1) * step, self.cell, self.cell, HEAT[level + 1], radius)
            end
        end
    end
end

-- Current-month calendar grid (7 columns Mon..Sun): cells[day] = { level = 0..5 }
-- level 0 = past unread, 1..4 = reading intensity, 5 = future day of the month.
local MonthCalendar = Widget:extend{
    rows = 0, cell_w = 0, cell_h = 0, gap = 0, first_wday = 1, cells = nil, sel = nil,
}

function MonthCalendar:getSize()
    return Geom:new{
        w = 7 * self.cell_w + 6 * self.gap,
        h = self.rows * self.cell_h + (self.rows - 1) * self.gap,
    }
end

function MonthCalendar:paintTo(bb, x, y)
    local size = self:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = size.w, h = size.h }
    local step_x = self.cell_w + self.gap
    local step_y = self.cell_h + self.gap
    local radius = U(5)
    local ring = U(2)
    for day, c in ipairs(self.cells) do
        local slot = (self.first_wday - 1) + (day - 1)
        local col = slot % 7
        local row = math.floor(slot / 7)
        local cx = x + col * step_x
        local cy = y + row * step_y
        if c.level == 5 then
            paintFill(bb, cx, cy, self.cell_w, self.cell_h, LINE, radius)
            paintFill(bb, cx + U(1), cy + U(1), self.cell_w - U(2), self.cell_h - U(2), WHITE, math.max(0, radius - U(1)))
        else
            paintFill(bb, cx, cy, self.cell_w, self.cell_h, HEAT[c.level + 1], radius)
        end
        if self.sel == day then
            local frame_col = (c.level == 4) and WHITE or BLACK
            local inset = (c.level == 4) and U(2) or 0
            local fw = self.cell_w - 2 * inset
            local fh = self.cell_h - 2 * inset
            local fx, fy = cx + inset, cy + inset
            paintFill(bb, fx, fy, fw, ring, frame_col, 0)
            paintFill(bb, fx, fy + fh - ring, fw, ring, frame_col, 0)
            paintFill(bb, fx, fy, ring, fh, frame_col, 0)
            paintFill(bb, fx + fw - ring, fy, ring, fh, frame_col, 0)
        end
    end
end

-- The small texts are drawn a little bigger (they were too small to read on an e-reader): up to 10 grow
-- two points, 11 to 13 grow one. A card whose content does not fit its height with them is built again
-- at the old sizes (buildOne in GeneralStats:build; cardFrame tells it when the content is too tall).
local text_boost = true
local overflowed = false

local function boosted(size)
    if not text_boost then return size end
    if size <= 10 then return size + 2 end
    if size <= 13 then return size + 1 end
    return size
end

local function text(str, size, opts)
    opts = opts or {}
    size = boosted(size)
    return TextWidget:new{
        text = str, face = opts.secondary and KoboldWidgets.secondaryFace(size) or KoboldWidgets.face(size),
        bold = opts.bold, fgcolor = opts.color, max_width = opts.max_width,
    }
end

local function grey(str, size, max_w)
    return text(str, size, { secondary = true, color = KoboldWidgets.subtitleColor(), max_width = max_w })
end

-- A text at the biggest of `sizes` (big to small) that fits `max_w`; at the smallest, cut
-- with "..." when none does.
local function fitText(str, sizes, max_w, opts)
    opts = opts or {}
    local t
    for _i, size in ipairs(sizes) do
        if t then pcall(function() t:free() end) end
        t = text(str, size, opts)
        if t:getSize().w <= max_w then return t end
    end
    if t then pcall(function() t:free() end) end
    return text(str, sizes[#sizes], { secondary = opts.secondary, bold = opts.bold, color = opts.color, max_width = max_w })
end

-- Words wrapped into lines of at most `w` px, each a grey text, in a VerticalGroup (the lines
-- are centred on each other when `center`). Not a TextBoxWidget: that one paints a white box,
-- and on a grey card it shows.
local function wrapText(str, size, w, center)
    local function measure(line)
        local t = grey(line, size)
        local tw = t:getSize().w
        pcall(function() t:free() end)
        return tw
    end
    local lines, line = {}, ""
    for word in tostring(str):gmatch("%S+") do
        local try = (line == "") and word or (line .. " " .. word)
        if line ~= "" and measure(try) > w then
            lines[#lines + 1] = line
            line = word
        else
            line = try
        end
    end
    if line ~= "" then lines[#lines + 1] = line end
    local group = VerticalGroup:new{ align = center and "center" or "left" }
    for _i, l in ipairs(lines) do group[#group + 1] = grey(l, size, w) end
    return group
end

-- A grey text that wraps in `w`, at the biggest of `sizes` that is no taller than `max_h`
-- (the smallest one when none is).
local function greyBox(str, sizes, w, max_h)
    local g
    for _i, size in ipairs(sizes) do
        if g then pcall(function() g:free() end) end
        g = wrapText(str, size, w)
        if g:getSize().h <= max_h then break end
    end
    return g
end

-- Same texts as book details, so they are translated already.
local function durationText(seconds)
    seconds = math.floor((tonumber(seconds) or 0) + 0.5)
    if seconds <= 0 then return string.format(_("%d min"), 0) end
    if seconds < 60 then return _("< 1 min") end
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60 + 0.5)
    if m == 60 then h, m = h + 1, 0 end
    if h == 0 then return string.format(_("%d min"), m) end
    if m == 0 then return string.format(_("%d h"), h) end
    return string.format(_("%d h %d min"), h, m)
end

-- The time on a cover's pill, short: "2h 58m", "58m", "3h".
local function compactTime(seconds)
    seconds = math.floor((tonumber(seconds) or 0) + 0.5)
    if seconds < 60 then return "<1m" end
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60 + 0.5)
    if m == 60 then h, m = h + 1, 0 end
    if h == 0 then return m .. "m" end
    if m == 0 then return h .. "h" end
    return h .. "h " .. m .. "m"
end

local function hoursText(seconds)
    return string.format(_("%d h"), math.floor((tonumber(seconds) or 0) / 3600 + 0.5))
end

local function daysText(n)
    return string.format(n == 1 and _("%d day") or _("%d days"), n)
end

-- "21:00" or "9 PM", as the clock of KOReader is set.
local function hourText(h)
    if KoboldClock.clock24() then return string.format("%02d:00", h) end
    local t = os.date("%I %p", os.time{ year = 2000, month = 1, day = 1, hour = h })
    return (t:gsub("^0", ""))
end

-- The short mark under an hour bar: "6", "12" or "6 AM", "12 PM" (as the clock of KOReader is set).
local function hourMark(h)
    if KoboldClock.clock24() then return tostring(h) end
    return hourText(h)
end

local function pagesText(n)
    n = math.floor((tonumber(n) or 0) + 0.5)
    return string.format(n == 1 and _("%d page") or _("%d pages"), n)
end

-- The first letter (a whole UTF-8 character) of a text, in capitals when it has them.
local function firstLetter(str)
    return (tostring(str or ""):match("^[%z\1-\127\194-\244][\128-\191]*") or ""):upper()
end

-- A text with its first letter in capitals ("martes" -> "Martes").
local function capitalize(str)
    str = tostring(str or "")
    local first = str:match("^[%z\1-\127\194-\244][\128-\191]*") or ""
    return first:upper() .. str:sub(#first + 1)
end

-- The name of a day of the week (1 is Monday ... 7 is Sunday), as the clock of KOReader writes it.
-- (2001-01-01 was a Monday.)
local function weekdayName(i, long)
    return KoboldClock.expand(long and "%A" or "%a", os.time{ year = 2001, month = 1, day = i, hour = 12 })
end

-- The parts of the day a reader is told apart by.
local DAY_PARTS = {
    { id = "early",     from = 5,  to = 8  },
    { id = "morning",   from = 9,  to = 11 },
    { id = "afternoon", from = 12, to = 17 },
    { id = "evening",   from = 18, to = 21 },
    { id = "night",     from = 22, to = 4  },   -- 22:00 to 04:59, past midnight
}

local function partOfDay(hour)   -- hour is 0..23
    for _i, p in ipairs(DAY_PARTS) do
        if p.from <= p.to then
            if hour >= p.from and hour <= p.to then return p.id end
        elseif hour >= p.from or hour <= p.to then
            return p.id
        end
    end
end

local function readerLabel(id)
    if id == "early" then return _("Early bird") end
    if id == "morning" then return _("Morning reader") end
    if id == "afternoon" then return _("Afternoon reader") end
    if id == "evening" then return _("Evening reader") end
    return _("Night owl")
end

-- What kind of reader the hours say: the label of the part of the day with most of the reading, and
-- the share of the reading that falls in it (0..1). `hours` is the list of 24 (index 1 is 00:00).
-- nil when there is no reading.
local function readerType(hours)
    local by_part, total = {}, 0
    for i = 1, 24 do
        local secs = hours[i] or 0
        total = total + secs
        local id = partOfDay(i - 1)
        by_part[id] = (by_part[id] or 0) + secs
    end
    if total <= 0 then return nil end
    local best, best_secs = nil, -1
    for _i, p in ipairs(DAY_PARTS) do
        local secs = by_part[p.id] or 0
        if secs > best_secs then best, best_secs = p.id, secs end
    end
    return readerLabel(best), best_secs / total
end

-- A black pill with a white text (at the biggest of 12, 11 and 10 that fits `max_w`).
local function blackPill(str, max_w)
    local t = fitText(str, { 12, 11, 10 }, math.max(U(30), max_w - 2 * U(10)), { bold = true, color = WHITE })
    return FrameContainer:new{
        bordersize = 0, padding = 0, radius = U(11), background = BLACK,
        padding_left = U(10), padding_right = U(10), padding_top = U(3), padding_bottom = U(3),
        t,
    }
end

-- The top line of a card: a small grey caption on the left and, on the right, a bold
-- value (a text) or any widget. Returns it and its height.
local function headRow(inner, caption, right)
    local cap = grey(caption, 13, math.floor(inner * 0.6))
    local head_h = cap:getSize().h
    if right == nil or right == "" then return cap, head_h end
    local val = right
    if type(right) == "string" then
        -- the biggest size that fits (a long value like "1 h 20 min · 35 pages / day" is not cut)
        val = fitText(right, { 15, 14, 13, 12 }, math.max(U(40), inner - cap:getSize().w - U(8)), { bold = true })
    end
    head_h = math.max(head_h, val:getSize().h)
    return OverlapGroup:new{
        dimen = Geom:new{ w = inner, h = head_h },
        LeftContainer:new{ dimen = Geom:new{ w = inner, h = head_h }, cap },
        RightContainer:new{ dimen = Geom:new{ w = inner, h = head_h }, val },
    }, head_h
end

-- A row of numbers: each cell its value in bold over a small grey caption, the cells
-- separated by hairlines. cells = { { value, caption, weight }, ... } (weight: the share of
-- the width a cell gets, 1 when missing). With `shrink` a value that does not fit gets a
-- smaller size instead of being cut. Returns it and its height.
local function cellsRow(inner, cells, size, shrink)
    local n = #cells
    local line_w = U(1)
    local total_weight = 0
    for _j, c in ipairs(cells) do total_weight = total_weight + (c.weight or 1) end
    local room = inner - (n - 1) * line_w
    local widths = {}
    for j, c in ipairs(cells) do
        widths[j] = math.floor(room * (c.weight or 1) / total_weight)
    end
    local made = {}
    for j, c in ipairs(cells) do
        local val
        if shrink then
            val = fitText(c.value, { size or 18, 16, 15, 14, 13 }, widths[j] - U(8), { bold = true })
        else
            val = text(c.value, size or 18, { bold = true, max_width = widths[j] - U(8) })
        end
        made[j] = VerticalGroup:new{
            align = "center",
            val,
            VerticalSpan:new{ width = U(1) },
            grey(c.caption, 12, widths[j] - U(8)),
        }
    end
    local cell_h = made[1]:getSize().h
    local row = HorizontalGroup:new{ align = "center" }
    for j, m in ipairs(made) do
        if j > 1 then
            row[#row + 1] = LineWidget:new{ dimen = Geom:new{ w = line_w, h = cell_h }, background = LINE }
        end
        row[#row + 1] = CenterContainer:new{ dimen = Geom:new{ w = widths[j], h = cell_h }, m }
    end
    return row, cell_h
end

-- Labels under (or over) a row of columns: items = { [column] = { text, bold, color } }.
-- Each is centred under its column and kept inside the row. Returns it and its height.
local function labelRow(inner, col_w, labels, size, x0)
    local probe = text("0", size, { secondary = true })
    local h = probe:getSize().h
    pcall(function() probe:free() end)
    local row = OverlapGroup:new{ dimen = Geom:new{ w = inner, h = h } }
    for i, l in pairs(labels) do
        local t = text(l.text, size, { secondary = true, bold = l.bold, color = l.color or KoboldWidgets.subtitleColor() })
        local tw = t:getSize().w
        local x = (x0 or 0) + math.floor((i - 1) * col_w + (col_w - tw) / 2)
        x = clamp(x, 0, math.max(0, inner - tw))
        row[#row + 1] = FrameContainer:new{ bordersize = 0, padding = 0, padding_left = x, t }
    end
    return row, h
end

-- Bars side by side over `inner` px: items = { { v, color, zero_color } }, the tallest `max_v`
-- being `bar_h` tall. Returns the widget, the width of a column and the width of a bar.
local function barsRow(inner, bar_h, items, max_v, max_bar_w, ratio, radius)
    local n = #items
    local col_w = math.floor(inner / n)
    local bar_w = clamp(math.floor(col_w * (ratio or 0.55)), U(3), max_bar_w)
    return Bars:new{
        width = col_w * n, height = bar_h, items = items, max_v = max_v, col_w = col_w, bar_w = bar_w,
        radius = radius,
    }, col_w, bar_w
end

-- A soft rounded card w x h; `group` is its content, put at the top (or in the middle
-- when it is shorter than the room it has). `top_pad` (optional) is a smaller padding at
-- the top than at the other sides.
local function cardFrame(w, h, pad, group, middle, top_pad)
    top_pad = top_pad or pad
    local inner_h = h - top_pad - pad
    local content = group
    if text_boost and group:getSize().h > inner_h + U(2) then overflowed = true end
    if middle then
        local gap = math.floor((inner_h - group:getSize().h) / 2)
        if gap > 0 then
            content = VerticalGroup:new{ align = "left", VerticalSpan:new{ width = gap }, group }
        end
    end
    return FrameContainer:new{
        bordersize = 0, padding = 0, radius = U(16), background = SOFT,
        KoboldWidgets.fixed(w, h, FrameContainer:new{
            bordersize = 0, padding = pad, padding_top = top_pad, content,
        }),
    }
end

-- The same card with a message in the middle (nothing to show, or an error).
local function emptyCard(w, h, message)
    local t = wrapText(message, 14, w - 2 * U(24), true)
    local th = t:getSize().h
    return cardFrame(w, h, U(16), VerticalGroup:new{
        align = "left",
        VerticalSpan:new{ width = math.max(0, math.floor((h - 2 * U(16) - th) / 2)) },
        CenterContainer:new{ dimen = Geom:new{ w = w - 2 * U(16), h = th }, t },
    }, false)
end

-- Side-by-side rounded grey pills, each with a bold number on top and a caption line below.
-- items = { { value, caption, weight }, ... } (weight: the share of the width a pill gets, 1 when
-- missing). Returns the row widget and its height.
local function statPillsRow(w, h, items)
    local n = #items
    local gap = U(6)
    local total_weight = 0
    for _i, it in ipairs(items) do total_weight = total_weight + (it[3] or 1) end
    local room = w - (n - 1) * gap
    local used = 0
    local row = HorizontalGroup:new{ align = "center" }
    for i, it in ipairs(items) do
        -- the last one takes what is left, so the row is as wide as asked
        local pill_w = (i == n) and (room - used) or math.floor(room * (it[3] or 1) / total_weight)
        used = used + pill_w
        local inner_w = math.max(U(20), pill_w - U(8))
        if i > 1 then row[#row + 1] = HorizontalSpan:new{ width = gap } end
        local val = fitText(it[1], { 17, 15, 14, 12 }, inner_w, { bold = true })
        local cap = grey(it[2], 11, inner_w)
        -- The boxes of the two texts have air that is not ink (under the number, over the caption), so
        -- stacked they look far apart. The caption goes up over that air, and the pair is centred.
        local vs, cs = val:getSize(), cap:getSize()
        local stack_w = math.max(vs.w, cs.w)
        local trim = U(6)
        val.overlap_offset = { math.floor((stack_w - vs.w) / 2), 0 }
        cap.overlap_offset = { math.floor((stack_w - cs.w) / 2), vs.h - trim }
        local stack = OverlapGroup:new{
            dimen = Geom:new{ w = stack_w, h = vs.h + cs.h - trim },
            val,
            cap,
        }
        row[#row + 1] = FrameContainer:new{
            bordersize = 0, padding = 0, radius = U(12), background = PILL,
            CenterContainer:new{ dimen = Geom:new{ w = pill_w, h = h }, stack },
        }
    end
    return row, h
end

-- The same message in the middle of a w x h box, without a card around it (for the parts of a card).
local function bareEmpty(w, h, message)
    return CenterContainer:new{ dimen = Geom:new{ w = w, h = h }, wrapText(message, 13, math.max(U(20), w - U(8)), true) }
end

-- ── Covers ─────────────────────────────────────────────────────────────────
-- Reading a cover (the first time in a session) is the slow part of a card that has covers.
-- So a book whose cover has not been drawn yet is a grey placeholder of the same shape: the
-- screen is painted with those, and ONE step after the paint the covers are read and the screen
-- is drawn again with them (scheduleCovers). A cover drawn once is not a placeholder again.
local cover_ready = {}   -- [file] = true once its cover has been read

-- The widget of a book's cover for a cw x ch slot, with the size it takes (bw x bh), for a cover
-- that is drawn over with badges. `file` nil is a placeholder that waits for nothing (the books
-- of the card are not known yet). The fourth value is true for a placeholder.
function GeneralStats:coverOrPlaceholder(file, cw, ch, radius)
    if not file or not cover_ready[file] then
        if file then
            self.cover_wait = self.cover_wait or {}
            self.cover_order = self.cover_order or {}
            local asked = self.cover_wait[file]
            if not asked then
                self.cover_order[#self.cover_order + 1] = file   -- the order the cards asked for them
                self.cover_wait[file] = { w = cw, h = ch }
            elseif cw > asked.w then
                self.cover_wait[file] = { w = cw, h = ch }
            end
        end
        return rect(cw, ch, PLACEHOLDER, radius or U(6)), cw, ch, true
    end
    local ok_c, cover = pcall(KoboldWidgets.makeCover, file, cw, ch)
    local ok_b, bw, bh = pcall(KoboldWidgets.coverBox, file, cw, ch)
    if not ok_c or not cover then
        return rect(cw, ch, PLACEHOLDER, radius or U(6)), cw, ch, true
    end
    if not ok_b or not bw or not bh then bw, bh = cw, ch end
    return cover, bw, bh, false
end

-- Reads the covers that the screen just painted as placeholders and draws it again. They are read
-- in small batches (KoboldCovers.warm), in the order the cards asked for them, so a tap is handled
-- between batches; the screen is drawn again ONCE, when the last one is read. A newer build (a tap
-- that changes the screen) drops the batches that were left; it asks for what is missing itself.
-- Called at the end of every build; does nothing when no cover is waiting.
function GeneralStats:scheduleCovers()
    local wait, order = self.cover_wait, self.cover_order
    self.cover_wait, self.cover_order = nil, nil
    if not wait or next(wait) == nil then return end
    self.cover_token = (self.cover_token or 0) + 1
    local token = self.cover_token
    local jobs = {}
    for _i, file in ipairs(order or {}) do
        local asked = wait[file]
        if asked then jobs[#jobs + 1] = { file = file, w = asked.w, h = asked.h } end
    end
    later(function()
        if self.closed or token ~= self.cover_token then return end
        local t = mark()
        KoboldCovers.warm(jobs, {
            should_stop = function() return self.closed or token ~= self.cover_token end,
            on_loaded = function(file) cover_ready[file] = true end,
            on_done = function()
                if self.closed or token ~= self.cover_token then return end
                logged("stats covers", t, "covers=%d", #jobs)
                if not self.lazy then self:redraw() end
            end,
        })
    end)
end

-- The badge of the first book, drawn INSIDE its cover, centred at the bottom: a small black pill with
-- the award icon (icons/award.svg), the "#1" and the time read, all in white (as the pills of the
-- covers). On one line when it fits the cover (`max_w`); when it does not, the time goes under the
-- icon and the "#1"; the text gets smaller before the pill is cut. Without `time_str` it is only
-- the icon and the "#1".
local function rankPill(max_w, time_str)
    local function build(size, stacked)
        local lbl = text("#1", size, { bold = true, color = WHITE })
        local head = HorizontalGroup:new{ align = "center" }
        local ok, icon = pcall(function()
            local OptionSheet = require("kobold.ui.option_sheet")
            return KoboldWidgets.inverted(OptionSheet.iconWidget("award", lbl:getSize().h, BLACK))
        end)
        if ok and icon then
            head[#head + 1] = icon
            head[#head + 1] = HorizontalSpan:new{ width = U(3) }
        end
        head[#head + 1] = lbl
        local body = head
        if time_str then
            local tm = text(time_str, size, { bold = true, color = WHITE })
            if stacked then
                body = VerticalGroup:new{ align = "center", head, VerticalSpan:new{ width = U(1) }, tm }
            else
                head[#head + 1] = HorizontalSpan:new{ width = U(6) }
                head[#head + 1] = tm
            end
        end
        return FrameContainer:new{
            bordersize = 0, margin = 0, padding = 0,
            padding_left = U(6), padding_right = U(6), padding_top = U(3), padding_bottom = U(3),
            radius = U(6), background = BLACK,
            body,
        }
    end
    local last
    for _i, stacked in ipairs({ false, true }) do
        if not time_str and stacked then break end
        for _j, size in ipairs({ 11, 10, 9 }) do
            if last then pcall(function() last:free() end) end
            last = build(size, stacked)
            if last:getSize().w <= max_w then return last end
        end
    end
    return last
end

-- "Since" on its own (from the text that is translated already): "Desde", "Since".
local function sinceWord()
    local word = string.format(_("Since %s"), "")
    word = word:gsub("%s+$", "")
    return word
end

-- ── Data ───────────────────────────────────────────────────────────────────

function GeneralStats:rangeBack(range)
    if range == "year" then return self.year_back or 0 end
    if range == "month" then return self.month_back or 0 end
    return 0
end

function GeneralStats:general()
    self.cache.general = self.cache.general or {}
    local range = self.range
    local back = self:rangeBack(range)
    local key = (back > 0) and (range .. ":" .. back) or range
    local d = self.cache.general[key]
    if d == nil then
        d = KoboldStats.general(range, nil, back) or false
        self.cache.general[key] = d
    end
    if d and d.pending then self:scheduleSlow() end
    return d or nil
end

-- The last 7 days and this year, for the Goals screen (kept until the refresh button): { week, year }.
function GeneralStats:goalData()
    if self.cache.goals == nil then
        self.cache.goals = {
            week = KoboldStats.general("week", nil, 0) or false,
            year = KoboldStats.general("year", nil, 0) or false,
        }
    end
    return self.cache.goals
end

-- The pages and books of a range come from the slowest query there is (see data/stats.lua): the
-- card is painted with "..." in their place (see scheduleSlow).
function GeneralStats:computeExtra(range, back)
    back = back or 0
    local key = (back > 0) and (range .. ":" .. back) or range
    local d = self.cache.general and self.cache.general[key]
    if not d or not d.pending then return end
    local t = mark()
    local full = KoboldStats.general(range, true, back)
    logged("stats extra " .. key, t)
    if full then self.cache.general[key] = full else d.pending = nil end
end

-- Everything ever read: { seconds, pages, days, books, first }.
function GeneralStats:life()
    if self.cache.life == nil then self.cache.life = KoboldStats.lifetime() or false end
    return self.cache.life or nil
end

local RANGE_TEXT = {
    week  = function() return _("Last 7 days") end,
    month = function() return _("Last 30 days") end,
    year  = function() return _("Last 12 months") end,
}
local VS_TEXT = {
    week  = function() return _("vs the previous 7 days") end,
    month = function() return _("vs the previous month") end,
    year  = function() return _("vs last year") end,
}

-- How many books are finished, being read, on hold and not started; false when the
-- library cannot be read (or is empty).
local function countLibrary()
    local ok, res = pcall(function()
        local ok_lib, Library = pcall(require, "kobold.data.library")
        local Data = require("kobold.data.mybooks")
        local books = Data.getBooks()
        if (not books or #books == 0) and ok_lib and Library and Library.scan then
            pcall(Library.scan)
            books = Data.getBooks()
        end
        if not books or #books == 0 then return false end
        if Data.resolve then pcall(Data.resolve, books) end
        local c = { total = #books, finished = 0, reading = 0, onhold = 0, unread = 0 }
        for _i, b in ipairs(books) do
            local s = b.status or "unread"
            c[s] = (c[s] or 0) + 1
        end
        return c
    end)
    return (ok and res and res.total > 0) and res or false
end

-- Counts the library (once, the result is also kept for two minutes for the next screen).
function GeneralStats:computeLibrary()
    if self.cache.library ~= nil then return end
    local t = mark()
    local counts = countLibrary()
    logged("stats library", t)
    if counts then
        Module.library_memo = { at = os.time(), counts = counts }
    end
    self.cache.library = counts
end

-- The library by status, or nil. The second value is true while it has not been counted:
-- counting reads every book's file of progress (see scheduleSlow).
function GeneralStats:library()
    local c = self.cache.library
    if c ~= nil then return c or nil, false end
    local m = Module.library_memo
    if m and os.time() - m.at < 120 then
        self.cache.library = m.counts
        return m.counts or nil, false
    end
    self:scheduleSlow()
    return nil, true
end

-- The slow things of a tab (the pages and books of a range, the files and covers of Most read, the
-- library count) are not worked out while the screen is built: their cards show "..." and ONE step
-- after the paint works out all that the tab is waiting for and draws it again, so the screen is
-- not refreshed once for each of them.
function GeneralStats:scheduleSlow()
    local range = self.range
    local back = self:rangeBack(range)
    local qkey = (back > 0) and (range .. ":" .. back) or range
    self.slow_queued = self.slow_queued or {}
    if self.slow_queued[qkey] then return end
    self.slow_queued[qkey] = true
    later(function()
        self.slow_queued[qkey] = nil
        if self.closed then return end
        local t = mark()
        if range == "all" then
            if self.cache.library == nil then
                self:computeLibrary()
                logged("stats slow library", t)
                if self.range == "all" and not self.lazy then self:redraw() end
                if not self.closed and self.range == "all" then
                    self:scheduleSlow()
                end
                return
            end
            self.cache.top = self.cache.top or {}
            if self.cache.top.all == nil then
                self:computeTop("all", 0)
                logged("stats slow all_top", t)
                if self.range == "all" and not self.lazy then self:redraw() end
                if not self.closed and self.range == "all" and self.cache.authors == nil then
                    self:scheduleSlow()   -- the authors of the Habits card come next
                end
                return
            end
            self:computeAuthors()
            logged("stats slow all_authors", t)
            if self.range == "all" and not self.lazy then self:redraw() end
            return
        end
        self:computeExtra(range, back)
        self:computeTop(range, back)
        logged("stats slow " .. qkey, t)
        if self.range == range and self:rangeBack(range) == back and not self.lazy then self:redraw() end
    end)
end

-- ── The cards ──────────────────────────────────────────────────────────────
-- Each one is built for a w x h box (h is between its min and max below) and gets the
-- place (x, y) it will have on the screen, for the cards that react to a tap.

-- The time read big at the left; pages, days with reading and books as three grey buttons
-- at the right. The same for a range and for all time.
function GeneralStats:cardOverview(w, h)
    local all = (self.range == "all")
    local d = all and self:life() or self:general()
    if not d then return emptyCard(w, h, _("Nothing to show yet.")) end
    local pad = U(16)
    local inner = w - 2 * pad
    local gap = U(10)

    local metrics_w = math.floor(inner * 0.48)
    local left_w = inner - metrics_w - gap
    local pills_h = clamp(h - 2 * pad - U(16), U(54), U(64))

    local function num(v)
        if v ~= nil then return tostring(v) end
        return d.pending and "…" or "–"
    end
    local middle_metric
    if self.range == "week" then
        local streak = (KoboldStats.streaks() or {}).current or 0
        middle_metric = { tostring(streak), _("Streak") }
    else
        middle_metric = { tostring(d.days), _("Days") }
    end
    local pills = statPillsRow(metrics_w, pills_h, {
        { num(d.pages), _("Pages") },
        middle_metric,
        { num(d.books), _("Books") },
    })

    local cap = grey(all and _("All time") or RANGE_TEXT[self.range](), 13, left_w)
    local big_text = durationText(d.seconds)
    if all and d.seconds >= 36000 then big_text = hoursText(d.seconds) end
    local big = fitText(big_text, { 28, 24, 20, 17 }, left_w, { bold = true })
    local left = VerticalGroup:new{ align = "left", cap, VerticalSpan:new{ width = U(1) }, big }

    -- how it compares with the range before (or since when, for all time)
    local note = ""
    if all then
        if d.first then note = string.format(_("Since %s"), KoboldClock.expand("%b %Y", d.first)) end
    elseif d.prev_seconds and d.prev_seconds > 0 then
        local pct = math.floor((d.seconds - d.prev_seconds) / d.prev_seconds * 100 + 0.5)
        note = (pct >= 0 and "+" or "-") .. math.abs(pct) .. "% " .. VS_TEXT[self.range]()
    end
    if note ~= "" then
        local room = math.max(U(28), h - 2 * pad - cap:getSize().h - big:getSize().h - U(6))
        left[#left + 1] = VerticalSpan:new{ width = U(3) }
        left[#left + 1] = greyBox(note, { 12, 11, 10 }, left_w, room)
    end

    local row_h = math.max(left:getSize().h, pills_h)
    local row = HorizontalGroup:new{
        align = "center",
        LeftContainer:new{ dimen = Geom:new{ w = left_w, h = row_h }, left },
        HorizontalSpan:new{ width = gap },
        pills,
    }
    return cardFrame(w, h, pad, row, true)
end

function GeneralStats:cardChart(w, h, x, y)
    local d = self:general()
    if not d then return emptyCard(w, h, _("Nothing to show yet.")) end
    local pad = U(16)
    local inner = w - 2 * pad
    local n = #d.buckets
    local sel = self.sel
    local b = sel and d.buckets[sel]
    local grouped = (self.range == "month")   -- six bars of five days
    local caption, value
    if b then
        if self.range == "year" then
            caption = KoboldClock.expand("%B %Y", b.ts)
        elseif grouped then
            caption = string.format("%s – %s", KoboldClock.expand("%d %b", b.ts), KoboldClock.expand("%d %b", b.ts_end))
        else
            caption = KoboldClock.expand("%a %d %b", b.ts)
        end
        value = durationText(b.seconds)
    else
        caption = _("Reading time")
        if self.range == "year" then
            value = string.format(_("%s / month"), durationText(d.seconds / 12))
        else
            value = string.format(_("%s / day"), durationText(d.seconds / (self.range == "week" and 7 or 30)))
        end
    end
    local head, head_h = headRow(inner, caption, value)

    local items, labels, most = {}, {}, 0
    for i, bk in ipairs(d.buckets) do
        most = math.max(most, bk.seconds)
        local black = (sel and i == sel) or (not sel and bk.current)
        items[i] = {
            v = bk.seconds,
            color = black and BLACK or (sel and LINE or MID),
            zero_color = black and BLACK or LINE,
        }
        labels[i] = {
            text = grouped and string.format("%d–%d", bk.day, bk.day_end) or bk.label,
            bold = black, color = black and BLACK or nil,
        }
    end
    local label_gap = U(6)
    local gap = U(12)
    local probe = text("0", 12, { secondary = true })
    local label_h = probe:getSize().h
    pcall(function() probe:free() end)
    local bar_h = math.max(U(36), h - 2 * pad - head_h - gap - label_gap - label_h)
    local bars, col_w = barsRow(inner, bar_h, items, most,
        grouped and U(44) or U(26), grouped and 0.6 or 0.55, grouped and U(8) or nil)
    local marks = labelRow(inner, col_w, labels, 12)

    local group = VerticalGroup:new{
        align = "left", head, VerticalSpan:new{ width = gap }, bars, VerticalSpan:new{ width = label_gap }, marks,
    }
    -- where a tap on a bar lands
    self.chart_cols = {}
    for i = 1, n do
        self.chart_cols[i] = Geom:new{
            x = x + pad + (i - 1) * col_w, y = y + pad + head_h, w = col_w, h = h - pad - head_h,
        }
    end
    return cardFrame(w, h, pad, group, true)
end

-- All-time square Most read card: the three books read the most. The first one (#1) is on a grey
-- pill like the other two, with the cover alone; the grey badge (award icon + "#1" + the time read)
-- is in the top line of the card, centred over the first cover, and "Most read" is at the right; #2 and #3 are small grey pills
-- with a thumbnail, the rank and the time. Not interactive.
function GeneralStats:cardAllTop(w, h, bare)
    local top, pending = self:topData()
    if pending then
        -- the books are not known yet: three placeholders in their places
        top = { { pending = true }, { pending = true }, { pending = true } }
    elseif not top then
        if bare then return bareEmpty(w, h, _("No reading in this period.")) end
        return emptyCard(w, h, _("No reading in this period."))
    end

    -- `bare`: only the content, w x h, as a part of the summary card (no card and no padding around it)
    local pad, top_pad = U(16), U(12)
    if bare then pad, top_pad = 0, 0 end
    local inner = w - 2 * pad
    local count = math.min(3, #top)

    -- the top line: only "Most read" (the badge of the first book is on its cover)
    local first = top[1]
    local title = grey(_("Most read"), 13, math.floor(inner * 0.6))
    local head_h = title:getSize().h
    local top_gap = U(8)
    local stage_h = math.max(U(96), h - top_pad - pad - head_h - top_gap)

    local inset = CoverBadge.inset()
    local hp = U(5)          -- the grey pill around the first cover
    local col_gap = U(8)
    local side_min = U(72)   -- the least width the pills of #2 and #3 get, so "12h 45m" is not cut
    local SHRINK = 1.0       -- (1 = the covers as big as the room allows)

    -- The first cover on its grey pill, max_w x max_h being the whole pill. Returns the pill, its
    -- width and its height.
    local function heroCover(it, max_w, max_h)
        local room_w = math.max(U(40), max_w - 2 * hp)
        local room_h = max_h - 2 * hp
        local cov_w = math.min(room_w, math.floor(room_h / 1.5))   -- the widest 2:3 cover that fits
        cov_w = math.floor(cov_w * SHRINK)
        local cov_h = math.floor(cov_w * 1.5)

        local cover, bw, bh = self:coverOrPlaceholder(it.file, cov_w, cov_h, U(8))
        local layers = OverlapGroup:new{ dimen = Geom:new{ w = bw, h = bh }, cover }
        -- the "#1" badge inside the cover, centred at the bottom
        local rank = rankPill(bw - 2 * inset, (not it.pending) and compactTime(it.seconds) or nil)
        local rs = rank:getSize()
        rank.overlap_offset = { math.max(0, math.floor((bw - rs.w) / 2)), math.max(0, bh - rs.h - inset) }
        layers[#layers + 1] = rank

        local pill = FrameContainer:new{
            bordersize = 0, padding = hp, radius = U(10), background = PILL,
            CenterContainer:new{ dimen = Geom:new{ w = cov_w, h = cov_h }, layers },
        }
        return pill, cov_w + 2 * hp, cov_h + 2 * hp
    end

    local stage
    if count == 1 then
        local hero = heroCover(top[1], inner, stage_h)
        stage = CenterContainer:new{ dimen = Geom:new{ w = inner, h = stage_h }, hero }
    else
        local max_hero_w = math.max(U(64), inner - side_min - col_gap)
        local hero, hw, hh = heroCover(top[1], max_hero_w, stage_h)
        local side_w = math.max(U(44), inner - hw - col_gap)

        local slot_gap = U(8)
        local slot_h = math.max(U(40), math.floor((hh - slot_gap) / 2))
        local side_stack = VerticalGroup:new{ align = "left" }
        if count == 2 then
            side_stack[#side_stack + 1] = VerticalSpan:new{ width = math.floor((hh - slot_h) / 2) }
        end

        for idx = 2, count do
            if idx > 2 then side_stack[#side_stack + 1] = VerticalSpan:new{ width = slot_gap } end
            local it = top[idx]
            local pad_s = U(5)
            local th = math.max(U(28), math.floor((slot_h - 2 * pad_s) * SHRINK))
            local tw = math.max(U(18), math.floor(th / 1.5))
            local thumb = self:coverOrPlaceholder(it.file, tw, th, U(4))
            local meta_w = math.max(U(22), side_w - 2 * pad_s - tw - U(5))
            local time_str = it.pending and "…" or compactTime(it.seconds)
            local info = VerticalGroup:new{
                align = "left",
                fitText("#" .. idx, { 10, 9 }, meta_w, { secondary = true, bold = true, color = MIDTEXT }),
                VerticalSpan:new{ width = U(1) },
                -- smaller than the time of #1 (12)
                fitText(time_str, { 11, 10, 9 }, meta_w, { bold = true }),
            }
            side_stack[#side_stack + 1] = FrameContainer:new{
                bordersize = 0, padding = pad_s, radius = U(10), background = PILL,
                KoboldWidgets.fixed(side_w - 2 * pad_s, slot_h - 2 * pad_s, HorizontalGroup:new{
                    align = "center",
                    thumb,
                    HorizontalSpan:new{ width = U(5) },
                    info,
                }),
            }
        end

        stage = CenterContainer:new{
            dimen = Geom:new{ w = inner, h = stage_h },
            HorizontalGroup:new{
                align = "center",
                hero,
                HorizontalSpan:new{ width = col_gap },
                LeftContainer:new{ dimen = Geom:new{ w = side_w, h = hh }, side_stack },
            },
        }
    end

    local head = title
    local group = VerticalGroup:new{
        align = "left",
        head,
        VerticalSpan:new{ width = top_gap },
        stage,
    }
    if bare then return group end
    return cardFrame(w, h, pad, group, true, top_pad)
end

-- The library by status: clean text breakdown inside a square card.
function GeneralStats:cardLibrary(w, h, bare)
    local lib, pending = self:library()
    if pending then
        if bare then return bareEmpty(w, h, "...") end
        return emptyCard(w, h, "...")
    end

    local rows
    local total_str
    if lib then
        total_str = tostring(lib.total)
        rows = {
            { caption = _("Finished"),    value = tostring(lib.finished or 0) },
            { caption = _("Reading"),     value = tostring(lib.reading or 0) },
            { caption = _("On hold"),     value = tostring(lib.onhold or 0) },
            { caption = _("Not started"), value = tostring(lib.unread or 0) },
        }
    else
        local d = self:life()
        if not d or not d.books or d.books <= 0 then
            if bare then return bareEmpty(w, h, _("Nothing to show yet.")) end
            return emptyCard(w, h, _("Nothing to show yet."))
        end
        total_str = tostring(d.books)
        rows = {
            { caption = _("Books read"), value = tostring(d.books) },
            { caption = _("Days"),       value = tostring(d.days or 0) },
            { caption = _("Pages"),      value = tostring(d.pages or 0) },
        }
    end

    local pad, top_pad = U(16), U(12)
    if bare then pad, top_pad = 0, 0 end   -- only the content, as a part of the summary card
    local inner = w - 2 * pad
    -- "Books" and the total right next to it, both in the same font
    local head_cap = grey(_("Books"), 13, math.floor(inner * 0.6))
    local head_num = grey(total_str, 13, math.floor(inner * 0.3))
    local head_h = math.max(head_cap:getSize().h, head_num:getSize().h)
    local head = HorizontalGroup:new{ align = "center", head_cap, HorizontalSpan:new{ width = U(8) }, head_num }
    local top_gap = U(10)

    -- everything under the title goes in a grey box of its own, as wide as the card's content and as
    -- tall as what is left of the card
    local box_pad_x, box_pad_y = U(18), U(6)
    local box_h = math.max(U(60), h - top_pad - pad - head_h - top_gap)
    local rows_w = inner - 2 * box_pad_x

    -- Each row has a cell of its own, all of the same height (the box shared out among them, with a
    -- hairline between cells), and is centred in it: so the first and the last row have the same air
    -- above and below as the ones in the middle, and none of them is flat against the edge of the box.
    local n = #rows
    local n_div = math.max(0, n - 1)
    local function buildRows()
        local made, max_rh = {}, 0
        for i, r in ipairs(rows) do
            local val = text(r.value, 14, { bold = true })
            local vw = val:getSize().w
            local cap = fitText(r.caption, { 13, 12, 11 }, math.max(U(36), rows_w - vw - U(8)), {
                secondary = true,
                color = KoboldWidgets.subtitleColor(),
            })
            local rh = math.max(cap:getSize().h, val:getSize().h)
            made[i] = OverlapGroup:new{
                dimen = Geom:new{ w = rows_w, h = rh },
                LeftContainer:new{ dimen = Geom:new{ w = rows_w, h = rh }, cap },
                RightContainer:new{ dimen = Geom:new{ w = rows_w, h = rh }, val },
            }
            max_rh = math.max(max_rh, rh)
        end
        return made, max_rh
    end
    local built, max_rh = buildRows()
    local cell_h = math.floor((box_h - n_div * U(1)) / math.max(n, 1))
    if text_boost and cell_h < max_rh + U(4) then
        -- the bigger texts leave the rows no air: back to the old sizes for this block
        for _i, g in ipairs(built) do pcall(function() g:free() end) end
        text_boost = false
        built, max_rh = buildRows()
        text_boost = true
    end
    cell_h = math.max(cell_h, max_rh)

    local rows_group = VerticalGroup:new{ align = "left" }
    for i, row in ipairs(built) do
        if i > 1 then
            rows_group[#rows_group + 1] = LineWidget:new{
                dimen = Geom:new{ w = rows_w, h = U(1) }, background = Blitbuffer.Color8(0xB4),   -- a hairline that shows on the grey
            }
        end
        rows_group[#rows_group + 1] = CenterContainer:new{ dimen = Geom:new{ w = rows_w, h = cell_h }, row }
    end

    local box = FrameContainer:new{
        bordersize = 0, padding = 0, radius = U(12), background = PILL,
        KoboldWidgets.fixed(inner, box_h, CenterContainer:new{
            dimen = Geom:new{ w = inner, h = box_h }, rows_group,
        }),
    }

    local group = VerticalGroup:new{
        align = "left",
        head,
        VerticalSpan:new{ width = top_gap },
        box,
    }
    if bare then return group end
    return cardFrame(w, h, pad, group, true, top_pad)
end

-- All time, one card instead of three: a row of grey pills with the totals (time read, pages, days,
-- since when), and under it the library by status at the left and the books read the most at
-- the right. Not interactive.
function GeneralStats:cardAllSummary(w, h)
    local d = self:life()
    if not d then return emptyCard(w, h, _("Nothing to show yet.")) end
    local pad, top_pad = U(16), U(14)
    local inner = w - 2 * pad
    local gap, col_gap = U(10), U(12)

    local total_str = (d.seconds >= 36000) and hoursText(d.seconds) or compactTime(d.seconds)
    local items = {
        { total_str,              _("Total time"), 1.2 },
        { tostring(d.pages or 0), _("Pages") },
        { tostring(d.days or 0),  _("Days") },
    }
    if d.first then items[#items + 1] = { KoboldClock.expand("%b %Y", d.first), sinceWord(), 1.35 } end
    local pills_h = U(46)
    local pills = statPillsRow(inner, pills_h, items)

    -- what is left of the card goes to the two columns
    local cols_h = math.max(U(120), h - top_pad - pad - pills_h - gap)
    local left_w = math.floor((inner - col_gap) * 0.42)
    local right_w = inner - col_gap - left_w
    local cols = HorizontalGroup:new{
        align = "top",
        self:cardLibrary(left_w, cols_h, true),
        HorizontalSpan:new{ width = col_gap },
        self:cardAllTop(right_w, cols_h, true),
    }
    return cardFrame(w, h, pad, VerticalGroup:new{
        align = "left", pills, VerticalSpan:new{ width = gap }, cols,
    }, true, top_pad)
end

-- The file of each book of `list` ({ title, md5, seconds }), in the same order (nil for a book that
-- is not in the library any more). The library is searched by title, which costs nothing; the
-- md5 of the book's own file (as KOReader keeps it in its sidecar) tells apart two books with
-- the same title and finds the one whose title was edited since it was read.
local function bookFiles(list)
    local files = {}
    pcall(function()
        local Data = require("kobold.data.mybooks")
        local Library = require("kobold.data.library")
        local books = Data.getBooks()
        local by_title = {}
        for _i, b in ipairs(books) do
            local key = tostring(b.title or ""):lower()
            if key ~= "" then
                by_title[key] = by_title[key] or {}
                table.insert(by_title[key], b.file)
            end
        end
        local function md5Of(file)
            local ok, info = pcall(Library.getDocInfoCached, file)
            return ok and info and info.md5 or nil
        end
        local unmatched = {}
        for i, it in ipairs(list) do
            local cands = by_title[tostring(it.title or ""):lower()]
            if cands and #cands == 1 then
                files[i] = cands[1]
            elseif cands then
                for _j, f in ipairs(cands) do
                    if not files[i] and it.md5 and md5Of(f) == it.md5 then files[i] = f end
                end
                files[i] = files[i] or cands[1]
            else
                unmatched[#unmatched + 1] = i
            end
        end
        if #unmatched > 0 then
            local by_md5 = {}
            for _i, b in ipairs(books) do
                local m = md5Of(b.file)
                if m then by_md5[m] = b.file end
            end
            for _j, i in ipairs(unmatched) do
                local m = list[i].md5
                if m then files[i] = by_md5[m] end
            end
        end
    end)
    return files
end

-- Works out the books read the most in a range, with their files (see scheduleSlow).
function GeneralStats:computeTop(range, back)
    back = back or 0
    local tkey = (back > 0) and (range .. ":" .. back) or range
    self.cache.top = self.cache.top or {}
    if self.cache.top[tkey] ~= nil then return end
    local t = mark()
    local function keyOf(it)
        return tostring(it.title or "") .. "\0" .. tostring(it.md5 or "")
    end

    local list, by_day
    if range == "week" then
        by_day = KoboldStats.weekBooksByDay(10)
        if by_day then
            local agg = {}
            list = {}
            for _d, items in pairs(by_day) do
                for _i, it in ipairs(items) do
                    local k = keyOf(it)
                    local entry = agg[k]
                    if not entry then
                        entry = { title = it.title, md5 = it.md5, seconds = 0 }
                        agg[k] = entry
                        list[#list + 1] = entry
                    end
                    entry.seconds = entry.seconds + (it.seconds or 0)
                end
            end
            table.sort(list, function(a, b) return a.seconds > b.seconds end)
        end
    else
        list = KoboldStats.topBooks(range, (range == "all") and 3 or 10, back)
    end

    local unique, seen = {}, {}
    local function collect(items)
        for _i, it in ipairs(items or {}) do
            local k = keyOf(it)
            if not seen[k] then
                seen[k] = #unique + 1
                unique[#unique + 1] = it
            end
        end
    end
    collect(list)
    if by_day then
        for _d, items in pairs(by_day) do collect(items) end
    end

    local files = (#unique > 0) and bookFiles(unique) or {}
    -- the pages read of each book in the week (and on each day), by title; nil when they are not known
    local book_pages = (range == "week") and KoboldStats.weekBookPages() or nil
    local out = {}
    for _i, it in ipairs(list or {}) do
        local f = files[seen[keyOf(it)]]
        if f then
            out[#out + 1] = {
                title = it.title, seconds = it.seconds, file = f,
                pages = book_pages and book_pages.week[tostring(it.title or "")] or nil,
            }
        end
    end
    if range == "week" then
        local day_out = {}
        for d, items in pairs(by_day or {}) do
            local resolved = {}
            for _i, it in ipairs(items) do
                local f = files[seen[keyOf(it)]]
                if f then
                    local day_pages = book_pages and book_pages.days[d]
                    resolved[#resolved + 1] = {
                        title = it.title, seconds = it.seconds, file = f,
                        pages = day_pages and day_pages[tostring(it.title or "")] or nil,
                    }
                end
            end
            if #resolved > 0 then day_out[d] = resolved end
        end
        self.cache.week_days = day_out
    end
    logged("stats top " .. tkey, t)
    self.cache.top[tkey] = (#out > 0) and out or false
end

-- The books read the most in the tab in view, with their files: { { title, seconds, file } }, or nil
-- when there are none. The second value is true while it has not been worked out: finding the
-- files reads the library.
function GeneralStats:topData()
    self.cache.top = self.cache.top or {}
    local back = self:rangeBack(self.range)
    local tkey = (back > 0) and (self.range .. ":" .. back) or self.range
    local c = self.cache.top[tkey]
    if c ~= nil then return c or nil, false end
    self:scheduleSlow()
    return nil, true
end

-- How the Most read card is laid out for a card w px wide: four covers (three on a very narrow
-- screen), as wide as the room gives them up to 100 dp, in the 2:3 shape of a book. The card is
-- as tall as they need (h, in px), so it does not stretch with the screen.
local function topLayout(w)
    local pad = U(16)
    local inner = w - 2 * pad
    local g = U(8)
    local slots = (inner >= U(240)) and 4 or 3
    local cw = math.min(U(100), math.floor((inner - (slots - 1) * g) / slots))
    local cov_h = math.floor(cw * 1.5)
    local probe = grey("Ag", 13)
    local head_h = probe:getSize().h
    pcall(function() probe:free() end)
    local L = {
        pad = pad, inner = inner, slots = slots, cw = cw, cov_h = cov_h,
        gap = math.floor((inner - slots * cw) / (slots - 1)),
        head_gap = U(10),
    }
    L.h = 2 * pad + head_h + L.head_gap + cov_h
    return L
end

-- The covers of the books read the most, side by side, the one read the most first, with the time
-- read on each in the black pill of the covers.
function GeneralStats:cardTop(w, h)
    local top, pending = self:topData()
    if not pending and not top then return emptyCard(w, h, _("No reading in this period.")) end
    local L = topLayout(w)
    local head = headRow(L.inner, _("Most read"), nil)
    -- the books are not known yet: the places of the covers are grey placeholders
    local n = pending and L.slots or math.min(L.slots, #top)
    local inset = CoverBadge.inset()

    local row = HorizontalGroup:new{ align = "top" }
    for i = 1, n do
        local it = pending and { pending = true } or top[i]
        local cover, bw, bh = self:coverOrPlaceholder(it.file, L.cw, L.cov_h)
        local on_cover = OverlapGroup:new{ dimen = Geom:new{ w = bw, h = bh }, cover }
        if not it.pending then
            local pill = CoverBadge.pill(compactTime(it.seconds), nil, bw - 2 * inset, 12)
            local ps = pill:getSize()
            pill.overlap_offset = { math.max(0, math.floor((bw - ps.w) / 2)), math.max(0, bh - ps.h - inset) }
            on_cover[#on_cover + 1] = pill
        end
        if i > 1 then row[#row + 1] = HorizontalSpan:new{ width = L.gap } end
        row[#row + 1] = CenterContainer:new{ dimen = Geom:new{ w = L.cw, h = L.cov_h }, on_cover }
    end
    return cardFrame(w, h, L.pad, VerticalGroup:new{
        align = "left", head, VerticalSpan:new{ width = L.head_gap }, row,
    }, true)
end

-- The authors read the most, ever (see scheduleSlow): { { name, seconds, books } }, or false when
-- there are none. One plain query, so it comes after the covers of Most read.
function GeneralStats:computeAuthors()
    if self.cache.authors ~= nil then return end
    local t = mark()
    self.cache.authors = KoboldStats.authors(3) or false
    logged("stats authors", t)
end

-- All-time Habits, one card for how you read:
--   top line   "Most reading at 9 PM" (the hour with most reading) and, at the right, a black pill with
--              the kind of reader you are (Night owl, Early bird...: the part of the day with most of
--              your reading); with an hour tapped, "At 9 PM" and, at the right, "12% of your reading"
--              (its share of all the reading; the time read in that hour is not shown).
--   chart      the 24 hours of the day, the busiest one marked; tap an hour to see its time and its
--              share of your reading (the title and the pill change; tap it again to go back)
--   bottom     left: your favourite day of the week ("Favorite day" and its name on the same line,
--              the seven days as bars under them, the favourite one in black); right: the three
--              authors you read the most
function GeneralStats:cardHabits(w, h, x, y)
    local hours = KoboldStats.hours()
    if not hours then return emptyCard(w, h, _("Nothing to show yet.")) end
    local most, peak, total = 0, nil, 0
    for i = 1, 24 do
        total = total + hours[i]
        if hours[i] > most then most, peak = hours[i], i end
    end
    if total <= 0 or not peak then return emptyCard(w, h, _("Nothing to show yet.")) end

    if self.cache.weekdays == nil then self.cache.weekdays = KoboldStats.weekdays() or false end
    local wd = self.cache.weekdays or nil

    local pad, top_pad = U(16), U(14)
    local inner = w - 2 * pad

    -- the hour in view: the one that is tapped, or the busiest one
    local sel = self.hours_sel
    if sel and (sel < 1 or sel > 24) then sel = nil end
    local focus = sel or peak

    -- the top line: the title with the hour in view and, at the right, the kind of reader (nothing
    -- tapped) or the time read in the hour that is tapped and its share of all the reading
    local caption = string.format(sel and _("At %s") or _("Most reading at %s"), hourText(focus - 1))
    local right
    if sel then
        local share = math.floor((hours[sel] or 0) / total * 100 + 0.5)
        right = string.format(_("%d%% of your reading"), share)
    else
        local label = readerType(hours)
        if label then
            local probe = grey(caption, 13, math.floor(inner * 0.6))
            local cap_w = probe:getSize().w
            pcall(function() probe:free() end)
            right = blackPill(label, inner - cap_w - U(8))
        end
    end
    local head, head_h = headRow(inner, caption, right)

    local labels = {}
    local active_tick = math.floor((focus - 1) / 6) * 6 + 1
    for _k, idx in ipairs({ 1, 7, 13, 19, 24 }) do
        local is_active = (idx == active_tick) or (idx == 24 and focus >= 22)
        labels[idx] = {
            text = hourMark(idx - 1),
            bold = is_active,
            color = is_active and BLACK or nil,
        }
    end
    local gap, label_gap, div_gap = U(10), U(6), U(11)
    local probe = text("0", 12, { secondary = true })
    local label_h = probe:getSize().h
    pcall(function() probe:free() end)

    -- the bottom row: the favourite day at the left, the authors at the right
    local col_gap = U(12)
    local left_w = math.floor((inner - 2 * col_gap - U(1)) * 0.45)
    local right_w = inner - 2 * col_gap - U(1) - left_w

    -- the authors (built first: the height of the bottom row, and so the room of the day bars, comes from it)
    local rank_w = U(14)
    local right_col = VerticalGroup:new{ align = "left", grey(_("Top authors"), 12, right_w) }
    right_col[#right_col + 1] = VerticalSpan:new{ width = U(5) }
    local authors = self.cache.authors
    if authors == nil then
        -- not worked out yet: it is read after the paint and the card is drawn again (see scheduleSlow)
        self:scheduleSlow()
        right_col[#right_col + 1] = grey("…", 14)
    elseif not authors or #authors == 0 then
        right_col[#right_col + 1] = grey(_("No authors yet"), 13, right_w)
    else
        for i, it in ipairs(authors) do
            local when = grey(compactTime(it.seconds), 12)
            local when_w = when:getSize().w
            local rank = grey(tostring(i), 12)
            local rank_text_w = rank:getSize().w
            local name = fitText(it.name, { 13, 12 }, math.max(U(30), right_w - rank_w - when_w - U(10)), { bold = true })
            local row_h = math.max(name:getSize().h, when:getSize().h)
            if i > 1 then right_col[#right_col + 1] = VerticalSpan:new{ width = U(3) } end
            right_col[#right_col + 1] = OverlapGroup:new{
                dimen = Geom:new{ w = right_w, h = row_h },
                LeftContainer:new{
                    dimen = Geom:new{ w = right_w, h = row_h },
                    HorizontalGroup:new{
                        align = "center",
                        rank,
                        HorizontalSpan:new{ width = math.max(0, rank_w - rank_text_w) },
                        name,
                    },
                },
                RightContainer:new{ dimen = Geom:new{ w = right_w, h = row_h }, when },
            }
        end
    end

    -- what the two columns need (never less than a card with three authors, so the card does not
    -- change its shape when they arrive)
    local bottom_min = math.max(right_col:getSize().h, U(84))

    -- the favourite day: "Favorite day" at the left and its name at the right of the same line (so the
    -- bars under them get the room the name used to take)
    local left = VerticalGroup:new{ align = "left" }
    local cap = grey(_("Favorite day"), 12, left_w)
    if wd and wd.total > 0 then
        local fav, fav_secs, day_most = 1, -1, 0
        for i = 1, 7 do
            day_most = math.max(day_most, wd.secs[i])
            if wd.secs[i] > fav_secs then fav, fav_secs = i, wd.secs[i] end
        end
        -- the whole name when it fits next to the caption, else the short one ("Wed")
        local name_room = math.max(U(20), left_w - cap:getSize().w - U(8))
        local name
        for _i, cand in ipairs({ capitalize(weekdayName(fav, true)), capitalize(weekdayName(fav)) }) do
            for _j, size in ipairs({ 14, 13, 12 }) do
                local t = text(cand, size, { bold = true })
                if t:getSize().w <= name_room then name = t break end
                pcall(function() t:free() end)
            end
            if name then break end
        end
        if not name then
            name = text(capitalize(weekdayName(fav)), 12, { bold = true, max_width = name_room })
        end
        local line_h = math.max(cap:getSize().h, name:getSize().h)
        left[#left + 1] = OverlapGroup:new{
            dimen = Geom:new{ w = left_w, h = line_h },
            LeftContainer:new{ dimen = Geom:new{ w = left_w, h = line_h }, cap },
            RightContainer:new{ dimen = Geom:new{ w = left_w, h = line_h }, name },
        }
        local probe_d = text("0", 11, { secondary = true })
        local day_label_h = probe_d:getSize().h
        pcall(function() probe_d:free() end)
        left[#left + 1] = VerticalSpan:new{ width = U(6) }
        local bar_h = clamp(bottom_min - line_h - U(6) - U(3) - day_label_h, U(18), U(64))
        local items, day_labels = {}, {}
        for i = 1, 7 do
            local is_fav = (i == fav)
            items[i] = { v = wd.secs[i], color = is_fav and BLACK or MID, zero_color = LINE }
            day_labels[i] = {
                text = firstLetter(weekdayName(i)), bold = is_fav, color = is_fav and BLACK or nil,
            }
        end
        local bars, day_col_w = barsRow(left_w, bar_h, items, day_most, U(12), 0.5)
        left[#left + 1] = bars
        left[#left + 1] = VerticalSpan:new{ width = U(3) }
        left[#left + 1] = (labelRow(left_w, day_col_w, day_labels, 11))
    else
        left[#left + 1] = cap
        left[#left + 1] = VerticalSpan:new{ width = U(6) }
        left[#left + 1] = grey("–", 16)
    end

    local bottom_h = math.max(left:getSize().h, right_col:getSize().h, U(84))
    local bottom = HorizontalGroup:new{
        align = "top",
        LeftContainer:new{ dimen = Geom:new{ w = left_w, h = bottom_h }, left },
        HorizontalSpan:new{ width = col_gap },
        LineWidget:new{ dimen = Geom:new{ w = U(1), h = bottom_h }, background = LINE },
        HorizontalSpan:new{ width = col_gap },
        LeftContainer:new{ dimen = Geom:new{ w = right_w, h = bottom_h }, right_col },
    }

    -- the chart takes what is left
    local fixed_h = top_pad + pad + head_h + gap + label_gap + label_h + (2 * div_gap + U(1)) + bottom_h
    local chart_h = math.max(U(56), h - fixed_h)
    local chart = StockChart:new{
        width = inner, height = chart_h, values = hours, max_v = most,
        peak_idx = peak, sel_idx = sel,
    }
    local col_w = inner / 24
    local marks = labelRow(inner, col_w, labels, 12)
    local group = VerticalGroup:new{
        align = "left",
        head, VerticalSpan:new{ width = gap },
        chart, VerticalSpan:new{ width = label_gap },
        marks,
        VerticalSpan:new{ width = div_gap },
        LineWidget:new{ dimen = Geom:new{ w = inner, h = U(1) }, background = LINE },
        VerticalSpan:new{ width = div_gap },
        bottom,
    }

    -- where a tap on the chart lands (the hour is worked out from x in onTapStats: the first hour is at
    -- the left end of the line and the last one at the right end, `pad_x` of the chart in from each side)
    local extra = math.max(0, math.floor((h - top_pad - pad - group:getSize().h) / 2))
    local chart_y0 = y + top_pad + extra + head_h + gap
    local edge = U(4)
    self.hours_rect = Geom:new{
        x = x + pad + edge, y = chart_y0 - U(6),
        w = inner - 2 * edge, h = chart_h + label_gap + label_h + U(12),
    }
    return cardFrame(w, h, pad, group, true, top_pad)
end

function GeneralStats:cardMonth(w, h, x, y)
    local d = self:general()
    if not d then return emptyCard(w, h, _("Nothing to show yet.")) end
    local pad = U(16)
    local inner = w - 2 * pad
    local sel = self.sel
    local b = sel and d.buckets[sel]
    local back = self.month_back or 0

    local metrics_w = math.floor(inner * 0.48)
    local gap_top = U(10)
    local left_w = inner - metrics_w - gap_top

    local function num(v)
        if v ~= nil then return tostring(v) end
        return d.pending and "…" or "–"
    end
    local metrics, metrics_h = cellsRow(metrics_w, {
        { value = num(d.pages),       caption = _("Pages") },
        { value = tostring(d.days),   caption = _("Days") },
        { value = num(d.books),       caption = _("Books") },
    }, 16)

    local cap, big_str, note
    local can_prev, can_next = false, false
    local icon_sz = U(14)
    local prev_w, next_w, m_lbl_w = 0, 0, 0
    if b then
        cap = grey(KoboldClock.expand("%a %d %b", b.ts), 13, left_w)
        big_str = durationText(b.seconds)
        note = _("Tap again for month total")
    else
        local m_ts = d.month_ts or os.time()
        local fmt = (d.month_year and d.current_year and d.month_year ~= d.current_year) and "%B %Y" or "%B"
        local mname = KoboldClock.expand(fmt, m_ts):gsub("^%l", string.upper)
        can_prev = (d.month_ym ~= nil and d.min_month_ym ~= nil and d.min_month_ym ~= "" and d.month_ym > d.min_month_ym)
        can_next = (back > 0)
        if can_prev or can_next then
            local m_txt = text(mname, 13, { secondary = true, bold = true, color = BLACK })
            m_lbl_w = m_txt:getSize().w
            local row_h = math.max(m_txt:getSize().h, icon_sz)
            local hdr = HorizontalGroup:new{ align = "center" }
            if can_prev then
                prev_w = icon_sz + U(4)
                hdr[#hdr + 1] = LeftContainer:new{
                    dimen = Geom:new{ w = prev_w, h = row_h },
                    KoboldWidgets.chevronLeft(icon_sz),
                }
            end
            hdr[#hdr + 1] = m_txt
            if can_next then
                next_w = icon_sz + U(4)
                hdr[#hdr + 1] = RightContainer:new{
                    dimen = Geom:new{ w = next_w, h = row_h },
                    KoboldWidgets.chevronRight(icon_sz),
                }
            end
            cap = hdr
        else
            cap = grey(mname, 13, left_w)
        end

        big_str = durationText(d.seconds)
        if d.prev_seconds and d.prev_seconds > 0 then
            local pct = math.floor((d.seconds - d.prev_seconds) / d.prev_seconds * 100 + 0.5)
            note = (pct >= 0 and "+" or "-") .. math.abs(pct) .. "% " .. VS_TEXT.month()
        else
            note = string.format(_("%s / day"), durationText(d.seconds / math.max(1, d.elapsed_days or 1)))
        end
    end

    local big = fitText(big_str, { 28, 24, 20, 17 }, left_w, { bold = true })
    local left = VerticalGroup:new{
        align = "left", cap, VerticalSpan:new{ width = U(1) }, big,
        VerticalSpan:new{ width = U(3) }, grey(note, 12, left_w),
    }
    local top_h = math.max(left:getSize().h, metrics_h)
    local top_row = HorizontalGroup:new{
        align = "center",
        LeftContainer:new{ dimen = Geom:new{ w = left_w, h = top_h }, left },
        HorizontalSpan:new{ width = gap_top },
        metrics,
    }

    -- Scale levels against P90 of active days so one marathon day doesn't wash out the rest
    local active = {}
    for _i, bk in ipairs(d.buckets) do
        if not bk.future and bk.seconds > 0 then active[#active + 1] = bk.seconds end
    end
    table.sort(active)
    local cap_secs = 0
    if #active > 0 then
        cap_secs = active[math.max(1, math.ceil(#active * 0.9))]
    end

    local cells = {}
    for i, bk in ipairs(d.buckets) do
        local level = 0
        if bk.future then
            level = 5
        elseif bk.seconds > 0 and cap_secs > 0 then
            level = clamp(math.ceil(4 * math.min(bk.seconds, cap_secs) / cap_secs), 1, 4)
        end
        cells[i] = { level = level }
    end

    local first_wday = d.first_wday or 1
    local rows = math.ceil(((first_wday - 1) + #d.buckets) / 7)
    local g = U(5)
    local cell_w = math.floor((inner - 6 * g) / 7)
    local wday_labels = {}
    -- 2026-12-07 is a Monday
    local mon_ts = os.time{ year = 2026, month = 12, day = 7, hour = 12 }
    for col = 1, 7 do
        local lbl = KoboldClock.expand("%a", mon_ts + (col - 1) * 86400)
        local c = lbl:match("^[%z\1-\127\194-\244][\128-\191]*") or ""
        wday_labels[col] = { text = c:upper() }
    end
    local marks, marks_h = labelRow(7 * cell_w + 6 * g, cell_w + g, wday_labels, 11)

    local mid_gap = U(12)
    local lbl_gap = U(5)
    local avail_h = h - 2 * pad - top_h - mid_gap - marks_h - lbl_gap
    local cell_h = clamp(math.floor((avail_h - (rows - 1) * g) / rows), U(16), U(40))
    local cal = MonthCalendar:new{
        rows = rows, cell_w = cell_w, cell_h = cell_h, gap = g,
        first_wday = first_wday, cells = cells, sel = sel,
    }

    local group = VerticalGroup:new{
        align = "left",
        top_row,
        VerticalSpan:new{ width = mid_gap },
        marks,
        VerticalSpan:new{ width = lbl_gap },
        cal,
    }
    local content_h = group:getSize().h
    local extra_y = math.max(0, math.floor((h - 2 * pad - content_h) / 2))
    local left_y0 = y + pad + extra_y + math.floor((top_h - left:getSize().h) / 2)
    local cap_h = cap:getSize().h
    self.month_prev_rect = can_prev and Geom:new{
        x = x + pad - U(8),
        y = left_y0 - U(6),
        w = prev_w + U(12),
        h = cap_h + U(12),
    } or nil
    self.month_next_rect = can_next and Geom:new{
        x = x + pad + prev_w + m_lbl_w - U(4),
        y = left_y0 - U(6),
        w = next_w + U(12),
        h = cap_h + U(12),
    } or nil

    local cal_x0 = x + pad
    local cal_y0 = y + pad + extra_y + top_h + mid_gap + marks_h + lbl_gap
    self.month_cells = {}
    for day, bk in ipairs(d.buckets) do
        if not bk.future then
            local slot = (first_wday - 1) + (day - 1)
            local col = slot % 7
            local row = math.floor(slot / 7)
            self.month_cells[day] = Geom:new{
                x = cal_x0 + col * (cell_w + g),
                y = cal_y0 + row * (cell_h + g),
                w = cell_w,
                h = cell_h,
            }
        end
    end

    return cardFrame(w, h, pad, group, true)
end

-- Combined Week card: daily bars on top + covers below (weekly most read, or books read on the tapped day).
-- Where things go in the box of the books of the week, for a box `w` px wide: the books are in three
-- columns that share the width (a cover with its information at the right), and the cover is as big as
-- its column allows while the information keeps room. Also gives the height of the box.
local function weekBooksGeom(w)
    local g = { pad = U(8), gap = U(8), side_gap = U(8) }
    local iw = w - 2 * g.pad
    g.iw = iw
    g.col_w = math.floor((iw - 2 * g.gap) / 3)
    local cw = math.min(math.floor(g.col_w * 0.46), U(80), g.col_w - g.side_gap - U(56))
    g.cw = math.max(U(30), cw)
    g.ch = math.floor(g.cw * 1.5)
    g.h = g.ch + 2 * g.pad
    return g
end

-- A grey box (the grey of the pills) w x h px with `child` inside, the child's room being the box
-- less `pad` all around.
local function greyPanel(w, h, pad, child)
    return FrameContainer:new{
        bordersize = 0, margin = 0, padding = pad, radius = U(10), background = PILL,
        KoboldWidgets.fixed(w - 2 * pad, h - 2 * pad, child),
    }
end

-- The books of the week (or of the day that is tapped), w px wide, in one grey box under "Most read".
-- At most three books, from left to right: the first one at the left, the second at its right and
-- the third at the right of all. Each is its cover with, at its right, all its information: a black
-- pill with the rank and the time read ("#1  55m"), the pages read of that book in the period and
-- how much of the book is read now (a finished book is 100%). A line is left out when it is not
-- known. With fewer than three books the first columns are used; the box has the same height whatever
-- the books are, so the card never jumps (weekBooksGeom). `pending`: the books are not known yet (grey
-- placeholders and the ranks).
function GeneralStats:weekPodium(w, list, pending)
    local g = weekBooksGeom(w)
    local n = pending and 3 or math.min(3, #list)
    local info_w = g.col_w - g.cw - g.side_gap
    local Library
    pcall(function() Library = require("kobold.data.library") end)

    local row = HorizontalGroup:new{ align = "center" }
    for i = 1, n do
        local it = pending and { pending = true } or list[i]
        local cover = self:coverOrPlaceholder(it.file, g.cw, g.ch)

        -- the rank (and the time) in a black pill, then the pages and the part of the book read
        local block = VerticalGroup:new{ align = "left" }
        local room = info_w - U(12)
        local label = it.pending and text("#" .. i .. "  ...", 12, { bold = true, color = WHITE })
            or fitText("#" .. i .. "  " .. compactTime(it.seconds), { 12, 11, 10, 9 }, room,
                { bold = true, color = WHITE })
        block[#block + 1] = FrameContainer:new{
            bordersize = 0, margin = 0, padding = 0,
            padding_left = U(6), padding_right = U(6), padding_top = U(2), padding_bottom = U(2),
            radius = U(6), background = BLACK,
            label,
        }
        if it.pending then
            -- loading: grey bars where the two lines of text will be, the same height as those lines, so
            -- the pill is already where it will stay
            local function bar(size, bold, share)
                local probe = text("Ag", size, { bold = bold })
                local lh = probe:getSize().h
                pcall(function() probe:free() end)
                return LeftContainer:new{
                    dimen = Geom:new{ w = info_w, h = lh },
                    rect(math.floor(info_w * share), math.max(U(6), lh - U(8)), PLACEHOLDER, U(4)),
                }
            end
            block[#block + 1] = VerticalSpan:new{ width = U(5) }
            block[#block + 1] = bar(12, true, 0.78)
            block[#block + 1] = VerticalSpan:new{ width = U(2) }
            block[#block + 1] = bar(11, false, 0.56)
        else
            if it.pages then
                block[#block + 1] = VerticalSpan:new{ width = U(5) }
                block[#block + 1] = fitText(pagesText(it.pages), { 12, 11, 10 }, info_w, { bold = true })
            end
            local info
            if Library and it.file then
                local ok, got = pcall(Library.getDocInfoCached, it.file)
                if ok then info = got end
            end
            local pct
            if info and info.status == "complete" then
                pct = 100
            elseif info and tonumber(info.percent) then
                pct = math.floor(info.percent * 100)
            end
            if pct then
                block[#block + 1] = VerticalSpan:new{ width = U(2) }
                block[#block + 1] = text(string.format(_("%d%% read"), pct), 11, {
                    secondary = true, color = KoboldWidgets.subtitleColor(), max_width = info_w,
                })
            end
        end

        if i > 1 then row[#row + 1] = HorizontalSpan:new{ width = g.gap } end
        row[#row + 1] = HorizontalGroup:new{
            align = "center",
            CenterContainer:new{ dimen = Geom:new{ w = g.cw, h = g.ch }, cover },
            HorizontalSpan:new{ width = g.side_gap },
            -- the information is centred on the height of its cover
            LeftContainer:new{ dimen = Geom:new{ w = info_w, h = g.ch }, block },
        }
    end
    return greyPanel(w, g.h, g.pad, LeftContainer:new{ dimen = Geom:new{ w = g.iw, h = g.ch }, row })
end

function GeneralStats:cardWeek(w, h, x, y)
    local d = self:general()
    if not d then return emptyCard(w, h, _("Nothing to show yet.")) end
    local pad = U(16)
    local inner = w - 2 * pad
    local n = #d.buckets
    local sel = self.sel
    local b = sel and d.buckets[sel]

    -- the time and, beside it, the pages: the average of a day, or the day that is tapped. The pages of
    -- each day come with the slow query of the range (see data/stats.lua): until then "…" is shown.
    local caption = b and KoboldClock.expand("%a %d %b", b.ts) or _("Reading time")
    local pages_by_day = (d.buckets[1] and d.buckets[1].pages ~= nil)
    local value
    if b then
        value = durationText(b.seconds)
        if pages_by_day then
            value = value .. "  ·  " .. pagesText(b.pages)
        elseif d.pending then
            value = value .. "  ·  …"
        end
    else
        value = durationText(d.seconds / 7)
        if pages_by_day then
            local total_pages = 0
            for _i, bk in ipairs(d.buckets) do total_pages = total_pages + (bk.pages or 0) end
            value = value .. "  ·  " .. pagesText(total_pages / 7)
        elseif d.pending then
            value = value .. "  ·  …"
        end
        value = string.format(_("%s / day"), value)
    end
    local head, head_h = headRow(inner, caption, value)

    local items, labels, most = {}, {}, 0
    for i, bk in ipairs(d.buckets) do
        most = math.max(most, bk.seconds)
        local black = (sel and i == sel) or (not sel and bk.current)
        items[i] = {
            v = bk.seconds,
            color = black and BLACK or MID,
            zero_color = black and BLACK or LINE,
        }
        labels[i] = {
            text = bk.label,
            bold = black,
            color = black and BLACK or nil,
        }
    end

    -- The books under "Most read" (kept at a fixed height so tapping bars never causes layout jumps): at most three
    local slots = 3
    local cov_h = weekBooksGeom(inner).h

    local top, pending = self:topData()
    local books_list = top
    local sub_caption = _("Most read")
    local sub_right = nil
    if b then
        sub_caption = _("Books read")
        books_list = (self.cache.week_days and self.cache.week_days[b.key]) or nil
        if books_list and #books_list > slots then
            sub_right = string.format(_("%d books"), #books_list)
        end
    end
    local sub_head, sub_head_h = headRow(inner, sub_caption, sub_right)

    local gap = U(10)
    local label_gap = U(5)
    local div_gap = U(12)
    local cov_gap = U(8)
    local probe = text("0", 12, { secondary = true })
    local label_h = probe:getSize().h
    pcall(function() probe:free() end)

    local fixed_h = 2 * pad + head_h + gap + label_gap + label_h + div_gap + sub_head_h + cov_gap + cov_h
    local bar_h = math.max(U(40), h - fixed_h)
    local bars, col_w = barsRow(inner, bar_h, items, most, U(26), 0.55)
    local marks = labelRow(inner, col_w, labels, 12)

    local bottom_box
    if not pending and (not books_list or #books_list == 0) then
        local msg = b and _("No reading on this day.") or _("No reading in this period.")
        bottom_box = greyPanel(inner, cov_h, U(8), CenterContainer:new{
            dimen = Geom:new{ w = inner - U(16), h = cov_h - U(16) }, grey(msg, 13, inner - U(32)),
        })
    else
        -- the books are not known yet: the places of the covers are grey placeholders
        bottom_box = self:weekPodium(inner, books_list, pending)
    end

    local group = VerticalGroup:new{
        align = "left",
        head,
        VerticalSpan:new{ width = gap },
        bars,
        VerticalSpan:new{ width = label_gap },
        marks,
        VerticalSpan:new{ width = div_gap },
        sub_head,
        VerticalSpan:new{ width = cov_gap },
        bottom_box,
    }

    -- Restrict bar hitboxes to the chart section so tapping covers below does not toggle bars
    local extra_y = math.max(0, math.floor((h - 2 * pad - group:getSize().h) / 2))
    local bars_top = y + pad + extra_y + head_h
    local bars_touch_h = gap + bar_h + label_gap + label_h + U(6)
    self.chart_cols = {}
    for i = 1, n do
        self.chart_cols[i] = Geom:new{
            x = x + pad + (i - 1) * col_w, y = bars_top, w = col_w, h = bars_touch_h,
        }
    end

    return cardFrame(w, h, pad, group, true)
end

function GeneralStats:yearBooks()
    local back = self.year_back or 0
    self.cache.year_books = self.cache.year_books or {}
    self.cache.year_top = self.cache.year_top or {}
    if self.cache.year_books[back] == nil then
        local by_month = KoboldStats.yearBooksByMonth(10, back)
        self.cache.year_books[back] = by_month or false
        if by_month then
            local agg, list = {}, {}
            for _ym, items in pairs(by_month) do
                for _i, it in ipairs(items) do
                    local key = tostring(it.title or "")
                    local entry = agg[key]
                    if not entry then
                        entry = { title = it.title, authors = it.authors, seconds = 0 }
                        agg[key] = entry
                        list[#list + 1] = entry
                    end
                    entry.seconds = entry.seconds + (it.seconds or 0)
                end
            end
            table.sort(list, function(a, b) return a.seconds > b.seconds end)
            local top = {}
            for i = 1, math.min(3, #list) do top[i] = list[i] end
            self.cache.year_top[back] = (#top > 0) and top or false
        else
            self.cache.year_top[back] = false
        end
    end
    return self.cache.year_books[back] or nil, self.cache.year_top[back] or nil
end

-- Year, first card: the summary of the year. The ‹ year › switcher with the time read, how it compares
-- with the year before, and the best streak and the best day of the year as two numbers at the side.
function GeneralStats:cardYearSummary(w, h, x, y)
    local d = self:general()
    if not d then return emptyCard(w, h, _("Nothing to show yet.")) end
    local pad = U(16)
    local inner = w - 2 * pad
    local back = self.year_back or 0

    local metrics_w = math.floor(inner * 0.58)   -- three numbers: Finished, Best streak, Best day
    local gap_top = U(10)
    local left_w = inner - metrics_w - gap_top

    local streak_str = daysText(d.best_streak or 0)
    local has_best = (d.best_day_secs and d.best_day_secs > 0)
    local record_str = has_best and compactTime(d.best_day_secs) or "–"
    local record_cap = (has_best and d.best_day_ts)
        and string.format(_("Best · %s"), KoboldClock.expand("%d %b", d.best_day_ts))
        or _("Best day")

    local metrics, metrics_h = cellsRow(metrics_w, {
        { value = d.finished ~= nil and tostring(d.finished) or "–", caption = _("Finished") },
        { value = streak_str, caption = _("Best streak") },
        { value = record_str, caption = record_cap },
    }, 16, true)

    local yr = d.year or tonumber(os.date("%Y"))
    local can_prev = (yr > (d.min_year or yr))
    local can_next = (back > 0)
    local cap
    local icon_sz = U(14)
    local prev_w, next_w, yr_lbl_w = 0, 0, 0
    if can_prev or can_next then
        local yr_txt = text(tostring(yr), 13, { secondary = true, bold = true, color = BLACK })
        yr_lbl_w = yr_txt:getSize().w
        local row_h = math.max(yr_txt:getSize().h, icon_sz)
        local hdr = HorizontalGroup:new{ align = "center" }
        if can_prev then
            prev_w = icon_sz + U(4)
            hdr[#hdr + 1] = LeftContainer:new{
                dimen = Geom:new{ w = prev_w, h = row_h },
                KoboldWidgets.chevronLeft(icon_sz),
            }
        end
        hdr[#hdr + 1] = yr_txt
        if can_next then
            next_w = icon_sz + U(4)
            hdr[#hdr + 1] = RightContainer:new{
                dimen = Geom:new{ w = next_w, h = row_h },
                KoboldWidgets.chevronRight(icon_sz),
            }
        end
        cap = hdr
    else
        cap = grey(tostring(yr), 13, left_w)
    end

    local big_text = (d.seconds >= 360000) and hoursText(d.seconds) or durationText(d.seconds)
    local big = fitText(big_text, { 28, 24, 20, 17 }, left_w, { bold = true })
    local note
    if d.prev_seconds and d.prev_seconds > 0 then
        local pct = math.floor((d.seconds - d.prev_seconds) / d.prev_seconds * 100 + 0.5)
        note = (pct >= 0 and "+" or "-") .. math.abs(pct) .. "% " .. VS_TEXT.year()
    else
        local months_div = (yr == d.current_year) and math.max(1, d.current_month or 1) or 12
        note = string.format(_("%s / month"), durationText(d.seconds / months_div))
    end
    local left = VerticalGroup:new{
        align = "left", cap, VerticalSpan:new{ width = U(1) }, big,
        VerticalSpan:new{ width = U(3) }, grey(note, 12, left_w),
    }
    local top_h = math.max(left:getSize().h, metrics_h)
    local top_row = HorizontalGroup:new{
        align = "center",
        LeftContainer:new{ dimen = Geom:new{ w = left_w, h = top_h }, left },
        HorizontalSpan:new{ width = gap_top },
        metrics,
    }

    -- where a tap on the arrows of the year lands
    local extra_y = math.max(0, math.floor((h - 2 * pad - top_h) / 2))
    local left_y0 = y + pad + extra_y + math.floor((top_h - left:getSize().h) / 2)
    local cap_h = cap:getSize().h
    self.year_prev_rect = can_prev and Geom:new{
        x = x + pad - U(8),
        y = left_y0 - U(6),
        w = prev_w + U(12),
        h = cap_h + U(12),
    } or nil
    self.year_next_rect = can_next and Geom:new{
        x = x + pad + prev_w + yr_lbl_w - U(4),
        y = left_y0 - U(6),
        w = next_w + U(12),
        h = cap_h + U(12),
    } or nil

    return cardFrame(w, h, pad, top_row, true)
end

-- The height (px) the books of a month need at most (three of them), so that the card does not change
-- its shape when a month is tapped (a month with fewer books, or none, leaves the room empty).
local function yearSpotHeight()
    local function hOf(size, bold, secondary)
        local t = text("Ag", size, { bold = bold, secondary = secondary })
        local th = t:getSize().h
        pcall(function() t:free() end)
        return th
    end
    local head_h = math.max(hOf(13, false, true), hOf(15, true))
    local row1 = math.max(hOf(15, true) + U(1) + hOf(12, false, true), hOf(12, true) + U(6))
    local row_n = math.max(hOf(13, false, true), hOf(12, true, true))
    return head_h + U(10) + row1 + U(7) + row_n + U(5) + row_n + U(2)
end

-- The books under the pills of the year: the three most read of the month that is tapped (its name and,
-- at the right, its time and days) or, with no month tapped, of the whole year. `spot_h` px high, in the
-- same grey card as the pills (it is a part of it, not a card of its own).
function GeneralStats:yearSpot(d, inner, spot_h)
    local sel = self.sel
    local by_month, year_top = self:yearBooks()

    local title_str, right_str, books, empty_msg
    local bk = sel and d.buckets[sel]
    if bk then
        title_str = KoboldClock.expand("%B %Y", bk.ts):gsub("^%l", string.upper)
        if bk.seconds > 0 then
            right_str = string.format("%s · %s", durationText(bk.seconds), daysText(bk.days or 0))
        end
        books = by_month and by_month[bk.key]
        empty_msg = bk.future and _("Future month.") or _("No reading in this month.")
    else
        title_str = string.format(_("%s · Most read"), tostring(d.year or os.date("%Y")))
        if d.days and d.days > 0 then
            right_str = daysText(d.days)
        end
        books = year_top
        empty_msg = _("No reading in this year yet.")
    end

    local head, head_h = headRow(inner, title_str, right_str)
    if not books or #books == 0 then
        return KoboldWidgets.fixed(inner, spot_h, VerticalGroup:new{
            align = "left",
            head,
            CenterContainer:new{
                dimen = Geom:new{ w = inner, h = math.max(U(30), spot_h - head_h) },
                grey(empty_msg, 13, inner),
            },
        })
    end

    local rank_w = U(18)
    local top1 = books[1]
    local pill_lbl = text(compactTime(top1.seconds), 12, { bold = true, color = WHITE })
    local pill_h = pill_lbl:getSize().h + U(6)
    local time_pill = FrameContainer:new{
        bordersize = 0,
        padding_top = U(3),
        padding_bottom = U(3),
        padding_left = U(9),
        padding_right = U(9),
        radius = math.floor(pill_h / 2),
        background = BLACK,
        pill_lbl,
    }
    local pill_w = time_pill:getSize().w
    local mid1_w = math.max(U(40), inner - rank_w - pill_w - U(10))
    local title1 = fitText(top1.title, { 15, 14, 13 }, mid1_w, { bold = true })
    local title1_h = title1:getSize().h

    local info1 = VerticalGroup:new{
        align = "left",
        title1,
    }
    if top1.authors and top1.authors ~= "" then
        info1[#info1 + 1] = VerticalSpan:new{ width = U(1) }
        info1[#info1 + 1] = grey(top1.authors, 12, mid1_w)
    end

    local row1_h = math.max(info1:getSize().h, time_pill:getSize().h)
    local row1 = OverlapGroup:new{
        dimen = Geom:new{ w = inner, h = row1_h },
        LeftContainer:new{
            dimen = Geom:new{ w = inner, h = row1_h },
            HorizontalGroup:new{
                align = "top",
                LeftContainer:new{
                    dimen = Geom:new{ w = rank_w, h = title1_h },
                    text("1", 14, { bold = true }),
                },
                info1,
            },
        },
        RightContainer:new{
            dimen = Geom:new{ w = inner, h = row1_h },
            time_pill,
        },
    }

    local group = VerticalGroup:new{
        align = "left",
        head,
        VerticalSpan:new{ width = U(10) },
        row1,
    }

    if #books > 1 then
        group[#group + 1] = VerticalSpan:new{ width = U(7) }
        for i = 2, math.min(3, #books) do
            if i > 2 then group[#group + 1] = VerticalSpan:new{ width = U(5) } end
            local it = books[i]
            local dur = text(compactTime(it.seconds), 12, { secondary = true, bold = true })
            local title_w = math.max(U(40), inner - rank_w - dur:getSize().w - U(10))
            local lbl = grey(it.title, 13, title_w)
            local rh = math.max(lbl:getSize().h, dur:getSize().h)
            group[#group + 1] = OverlapGroup:new{
                dimen = Geom:new{ w = inner, h = rh },
                LeftContainer:new{
                    dimen = Geom:new{ w = inner, h = rh },
                    HorizontalGroup:new{
                        align = "center",
                        LeftContainer:new{
                            dimen = Geom:new{ w = rank_w, h = rh },
                            grey(tostring(i), 13),
                        },
                        lbl,
                    },
                },
                RightContainer:new{
                    dimen = Geom:new{ w = inner, h = rh },
                    dur,
                },
            }
        end
    end

    return KoboldWidgets.fixed(inner, math.max(spot_h, group:getSize().h), group)
end

-- Year, second card: 3 x 4 monthly pills and Top 3 books in a left card, paired with a
-- separate vertical yearly heatmap card (7 days x ~53 weeks) on the right.
function GeneralStats:cardYearGrid(w, h, x, y)
    local d = self:general()
    if not d then return emptyCard(w, h, _("Nothing to show yet.")) end
    local pad = U(16)
    local card_gap = U(12)
    local sel = self.sel

    -- Compact vertical heatmap block on the right (full card height `h`)
    local yr = d.year or tonumber(os.date("%Y"))
    local now = os.date("*t")
    local is_cur_year = (yr == (d.current_year or now.year))
    local jan1_ts = os.time{ year = yr, month = 1, day = 1, hour = 12 }
    local dec31_ts = os.time{ year = yr, month = 12, day = 31, hour = 12 }
    local first_wday = (os.date("*t", jan1_ts).wday + 5) % 7 + 1
    local days_in_year = os.date("*t", dec31_ts).yday
    local heat_rows = math.ceil(((first_wday - 1) + days_in_year) / 7)
    local today_yday = is_cur_year and now.yday or days_in_year

    local sel_bk = sel and d.buckets[sel]
    local days_str
    if sel_bk then
        days_str = sel_bk.future and "–" or daysText(sel_bk.days or 0)
    else
        days_str = daysText(d.days or 0)
    end
    local days_lbl = fitText(days_str, { 11, 10, 9 }, U(72), { bold = true, color = BLACK })

    local right_pad = U(10)
    local hdr_gap = U(5)
    local grid_avail_h = math.max(U(120), h - 2 * right_pad - days_lbl:getSize().h - hdr_gap)
    local min_gap = math.max(1, U(1))
    local heat_cell = clamp(math.floor((grid_avail_h - (heat_rows - 1) * min_gap) / heat_rows), U(3), U(10))
    local heat_gap = min_gap
    for g_try = U(4), min_gap, -1 do
        if heat_rows * heat_cell + (heat_rows - 1) * g_try <= grid_avail_h then
            heat_gap = g_try
            break
        end
    end
    local ind_w, ind_gap = math.max(2, U(2)), U(3)
    local side_w = ind_w + ind_gap
    local heat_w = 2 * side_w + 7 * heat_cell + 6 * heat_gap
    local right_inner_w = math.max(heat_w, days_lbl:getSize().w, U(52))
    local right_w = right_inner_w + 2 * right_pad

    -- Left card: 3 columns x 4 rows of monthly pills + separator + Top 3 books
    local left_card_w = w - right_w - card_gap
    local left_w = left_card_w - 2 * pad
    local spot_h = yearSpotHeight()
    local div_gap = U(11)
    local sep_h = 2 * div_gap + U(1)

    local cols, rows = 3, 4
    local gx, gy = U(8), U(8)
    local avail_h = h - 2 * pad - spot_h - sep_h
    local cell_h = clamp(math.floor((avail_h - (rows - 1) * gy) / rows), U(34), U(56))
    local radius = math.floor(cell_h / 2)
    local cell_w = math.floor((left_w - (cols - 1) * gx) / cols)

    local grid = VerticalGroup:new{ align = "left" }
    for r = 1, rows do
        if r > 1 then grid[#grid + 1] = VerticalSpan:new{ width = gy } end
        local row_grp = HorizontalGroup:new{ align = "center" }
        for c = 1, cols do
            if c > 1 then row_grp[#row_grp + 1] = HorizontalSpan:new{ width = gx } end
            local m = (r - 1) * cols + c
            local bk = d.buckets[m]
            local is_sel = (sel ~= nil and m == sel)
            local is_current = (bk and bk.current)
            local has_read = (bk and bk.seconds > 0)
            local is_future = (bk and bk.future)

            local bg, border, border_col
            if is_sel then
                bg, border, border_col = BLACK, 0, BLACK
            elseif has_read then
                bg = PILL
                border = is_current and U(1) or 0
                border_col = BLACK
            elseif is_future then
                bg, border, border_col = WHITE, U(1), LINE
            else
                bg = SOFT
                border = U(1)
                border_col = is_current and BLACK or LINE
            end

            local m_col = is_sel and WHITE or (is_future and LINE or MIDTEXT)
            local t_col = is_sel and WHITE or (has_read and BLACK or (is_future and LINE or MIDTEXT))
            local m_lbl = text(bk and bk.label or "", 10, { secondary = true, bold = is_sel, color = m_col })
            local t_str = has_read and compactTime(bk.seconds) or "–"
            local t_lbl = fitText(t_str, { 14, 13, 12, 11 }, math.max(U(24), cell_w - U(10)), {
                bold = true,
                color = t_col,
            })

            local mw, mh = m_lbl:getSize().w, m_lbl:getSize().h
            local tw, th = t_lbl:getSize().w, t_lbl:getSize().h
            local stack_w = math.max(mw, tw)
            local overlap = U(3)
            local stack_h = math.max(mh, mh - overlap + th)
            m_lbl.overlap_offset = { math.floor((stack_w - mw) / 2), 0 }
            t_lbl.overlap_offset = { math.floor((stack_w - tw) / 2), math.max(0, mh - overlap) }
            local inside_stack = OverlapGroup:new{
                dimen = Geom:new{ w = stack_w, h = stack_h },
                m_lbl,
                t_lbl,
            }

            local pill_box = FrameContainer:new{
                bordersize = border,
                color = border_col,
                padding = 0,
                radius = radius,
                background = bg,
                CenterContainer:new{
                    dimen = Geom:new{ w = cell_w - 2 * border, h = cell_h - 2 * border },
                    inside_stack,
                },
            }
            row_grp[#row_grp + 1] = pill_box
        end
        grid[#grid + 1] = row_grp
    end

    local left_group = VerticalGroup:new{
        align = "left",
        grid,
        VerticalSpan:new{ width = div_gap },
        LineWidget:new{ dimen = Geom:new{ w = left_w, h = U(1) }, background = LINE },
        VerticalSpan:new{ width = div_gap },
        self:yearSpot(d, left_w, spot_h),
    }
    local left_h = left_group:getSize().h

    -- Resolve daily seconds for the year (uses d.day_secs if available, else cached monthly passes)
    local day_secs = d.day_secs
    if not day_secs then
        self.cache.year_day_secs = self.cache.year_day_secs or {}
        if self.cache.year_day_secs[yr] == nil then
            local map = {}
            for m = 1, 12 do
                if yr < now.year or (yr == now.year and m <= now.month) then
                    local m_back = (now.year - yr) * 12 + (now.month - m)
                    local ok, md = pcall(KoboldStats.general, "month", nil, m_back)
                    if ok and md and md.buckets then
                        for day, bk in ipairs(md.buckets) do
                            if bk.seconds and bk.seconds > 0 then
                                map[string.format("%04d-%02d-%02d", yr, m, day)] = bk.seconds
                            end
                        end
                    end
                end
            end
            self.cache.year_day_secs[yr] = map
        end
        day_secs = self.cache.year_day_secs[yr]
    end

    -- Build vertical heatmap cells (P90 cap so a single marathon day does not flatten the scale)
    local active = {}
    for _k, s in pairs(day_secs) do
        if s > 0 then active[#active + 1] = s end
    end
    table.sort(active)
    local cap_secs = (#active > 0) and active[math.max(1, math.ceil(#active * 0.9))] or 0

    local is_leap = (yr % 4 == 0 and (yr % 100 ~= 0 or yr % 400 == 0))
    local mdays = { 31, is_leap and 29 or 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 }
    local heat_cells, yday = {}, 0
    for m = 1, 12 do
        for day = 1, mdays[m] do
            yday = yday + 1
            local level = 0
            if is_cur_year and yday > today_yday then
                level = 5
            else
                local s = day_secs[string.format("%04d-%02d-%02d", yr, m, day)] or 0
                if s > 0 and cap_secs > 0 then
                    level = clamp(math.ceil(4 * math.min(s, cap_secs) / cap_secs), 1, 4)
                end
            end
            heat_cells[yday] = { level = level, month = m }
        end
    end

    local heat = YearHeat:new{
        rows = heat_rows, cell = heat_cell, gap = heat_gap,
        first_wday = first_wday, cells = heat_cells, sel_month = sel,
        ind_w = ind_w, ind_gap = ind_gap,
    }
    local right_col = VerticalGroup:new{
        align = "center",
        days_lbl,
        VerticalSpan:new{ width = hdr_gap },
        heat,
    }

    local left_card = cardFrame(left_card_w, h, pad, left_group, true)
    local right_card = cardFrame(right_w, h, right_pad, CenterContainer:new{
        dimen = Geom:new{ w = right_inner_w, h = right_col:getSize().h },
        right_col,
    }, true)
    local main_row = HorizontalGroup:new{
        align = "top",
        left_card,
        HorizontalSpan:new{ width = card_gap },
        right_card,
    }

    -- where a tap on a pill lands
    local extra_y = math.max(0, math.floor((h - 2 * pad - left_h) / 2))
    local grid_x0 = x + pad
    local grid_y0 = y + pad + extra_y
    self.year_pills = {}
    for m = 1, 12 do
        local r = math.floor((m - 1) / cols)
        local c = (m - 1) % cols
        self.year_pills[m] = Geom:new{
            x = grid_x0 + c * (cell_w + gx),
            y = grid_y0 + r * (cell_h + gy),
            w = cell_w,
            h = cell_h,
        }
    end

    return main_row
end

-- id, the least and the most height (dp) of each card.
-- Goals, first card: today against the daily goal (a ring) and the last 7 days, a black dot for each day
-- that reached it. Tapping the card changes the goal.
function GeneralStats:cardGoalDay(w, h, x, y)
    local g = self:goalData()
    local wk = g and g.week
    if not wk or not wk.buckets then return emptyCard(w, h, _("Nothing to show yet.")) end
    self.goal_day_rect = Geom:new{ x = x, y = y, w = w, h = h }
    local pad = U(16)
    local inner = w - 2 * pad
    local goal_s = (tonumber(KoboldPrefs.get("goal_daily_min")) or 30) * 60
    local today_s = 0
    for _i, b in ipairs(wk.buckets) do
        if b.current then today_s = b.seconds end
    end
    local frac = math.min(1, today_s / goal_s)

    local ring_size = U(92)
    local pct = fitText(math.floor(frac * 100 + 0.5) .. "%", { 22, 20, 17 }, ring_size - U(30), { bold = true })
    local ring_box = OverlapGroup:new{
        dimen = Geom:new{ w = ring_size, h = ring_size },
        Ring:new{ size = ring_size, thickness = U(10), fraction = frac },
        CenterContainer:new{ dimen = Geom:new{ w = ring_size, h = ring_size }, pct },
    }
    local right_w = inner - ring_size - U(14)
    local note = today_s >= goal_s and _("Goal reached")
        or string.format(_("%s to go"), durationText(goal_s - today_s))
    local right = VerticalGroup:new{
        align = "left",
        grey(_("Daily goal"), 13, right_w),
        VerticalSpan:new{ width = U(3) },
        fitText(string.format(_("%s of %s"), durationText(today_s), durationText(goal_s)),
            { 22, 20, 17, 15 }, right_w, { bold = true }),
        VerticalSpan:new{ width = U(3) },
        grey(note, 13, right_w),
    }
    local top = HorizontalGroup:new{
        align = "center",
        ring_box,
        HorizontalSpan:new{ width = U(14) },
        LeftContainer:new{ dimen = Geom:new{ w = right_w, h = ring_size }, right },
    }

    local col_w = math.floor(inner / math.max(1, #wk.buckets))
    local d, bs = U(20), U(2)
    local row = HorizontalGroup:new{ align = "top" }
    for _i, b in ipairs(wk.buckets) do
        local dot
        if b.seconds >= goal_s then
            dot = rect(d, d, BLACK, math.floor(d / 2))
        elseif b.current then
            -- a ring: a black circle with a smaller one of the card's colour over it
            local inner_d = d - 2 * bs
            dot = OverlapGroup:new{
                dimen = Geom:new{ w = d, h = d },
                rect(d, d, BLACK, math.floor(d / 2)),
                CenterContainer:new{
                    dimen = Geom:new{ w = d, h = d },
                    rect(inner_d, inner_d, SOFT, math.floor(inner_d / 2)),
                },
            }
        else
            dot = rect(d, d, LINE, math.floor(d / 2))
        end
        local lbl = text(tostring(b.label or ""), 12,
            { secondary = true, bold = b.current, color = b.current and BLACK or nil, max_width = col_w })
        row[#row + 1] = CenterContainer:new{
            dimen = Geom:new{ w = col_w, h = d + U(4) + lbl:getSize().h },
            VerticalGroup:new{ align = "center", dot, VerticalSpan:new{ width = U(4) }, lbl },
        }
    end
    local group = VerticalGroup:new{ align = "left", top, VerticalSpan:new{ width = U(14) }, row }
    return cardFrame(w, h, pad, group, true)
end

-- Goals, second card: the books finished this year against the yearly goal (a bar) and whether that is
-- ahead of the pace or behind it. Tapping the card changes the goal.
function GeneralStats:cardGoalBooks(w, h, x, y)
    local g = self:goalData()
    local yr = g and g.year
    if not yr then return emptyCard(w, h, _("Nothing to show yet.")) end
    self.goal_books_rect = Geom:new{ x = x, y = y, w = w, h = h }
    local pad = U(16)
    local inner = w - 2 * pad
    local goal = tonumber(KoboldPrefs.get("goal_year_books")) or 12
    local done = yr.finished
    local now = os.date("*t")
    local pace = ""
    if done ~= nil then
        if done >= goal then
            pace = _("Goal reached")
        else
            local ydays = os.date("*t", os.time{ year = now.year, month = 12, day = 31 }).yday
            local diff = done - math.floor(goal * now.yday / ydays + 0.5)
            if diff > 0 then
                pace = string.format(_("%d ahead of pace"), diff)
            elseif diff < 0 then
                pace = string.format(_("%d behind pace"), -diff)
            else
                pace = _("On pace")
            end
        end
    end
    -- "3 of 12" at the left and the note ("2 behind pace") at its right, on the same row
    local pace_t = grey(pace, 13)
    local pace_w = pace_t:getSize().w
    local count_t = fitText(done ~= nil and string.format(_("%s of %s"), done, goal) or "–",
        { 28, 24, 20, 17 }, math.max(U(40), inner - pace_w - U(10)), { bold = true })
    local row_h = count_t:getSize().h
    local pace_h = pace_t:getSize().h
    local row = OverlapGroup:new{
        dimen = Geom:new{ w = inner, h = row_h },
        LeftContainer:new{ dimen = Geom:new{ w = inner, h = row_h }, count_t },
        RightContainer:new{
            dimen = Geom:new{ w = inner, h = row_h },
            VerticalGroup:new{
                align = "right",
                VerticalSpan:new{ width = math.max(0, row_h - pace_h - U(3)) },
                pace_t,
            },
        },
    }
    local group = VerticalGroup:new{
        align = "left",
        grey(string.format(_("Books in %d"), yr.year or now.year), 13, inner),
        VerticalSpan:new{ width = U(2) },
        row,
        VerticalSpan:new{ width = U(8) },
        progressBar(inner, U(10), done and (done / goal) or 0),
    }
    return cardFrame(w, h, pad, group, true)
end

-- How the shelf of finished books (the third card of Goals, and a card of Year) is laid out for a card w px
-- wide: a row of covers (44 to 64 dp wide; 30 to 44 in the small one of Year) in the 2:3 shape of a book, in a
-- window that is the width of the card less its padding, so the cover that is cut at an edge is cut a little
-- in from the card, never at its edge. The width of a cover is worked out so that the window holds a whole
-- number of covers (L.k) and HALF of one more: the cover at the right is always cut in half and so it shows
-- that the row slides (the same as the recent books of Home).
-- Under them goes a wooden board (L.board_h), as in the grid of Home, so they stand on it.
-- The card is as tall as the covers and the board need (h, in px), so it never cuts them.
local function finishedLayout(w, small)
    local pad = small and U(12) or U(16)
    local inner = w - 2 * pad
    local gap = small and U(6) or U(8)
    local max_cw, min_cw = small and U(44) or U(64), small and U(30) or U(44)
    -- the fewest whole covers (k) with which the cover is not wider than the most: k covers, k gaps and half a cover
    local k = 1
    while k < 14 and (inner - k * gap) / (k + 0.5) > max_cw do k = k + 1 end
    local cw = clamp(math.floor((inner - k * gap) / (k + 0.5)), min_cw, max_cw)
    local probe = grey("Ag", 13)
    local head_h = probe:getSize().h
    pcall(function() probe:free() end)
    local L = {
        pad = pad, inner = inner, gap = gap, k = k, cw = cw, cov_h = math.floor(cw * 1.5),
        step = cw + gap, head_gap = small and U(6) or U(8), board_h = small and U(8) or U(10),
    }
    L.h = 2 * pad + head_h + L.head_gap + L.cov_h + L.board_h
    return L
end

-- The shelf: the covers of `list` (the books finished in `year`, the last one finished first) in a row that
-- slides sideways (a swipe that starts on the card: onSwipeStats), as the recent books of Home: a swipe moves
-- the covers that were fully showing. The covers are cut at the edges of the window (see finishedLayout) and
-- stand on a wooden board under them. Only the covers that show are drawn; they are grey placeholders until
-- they are read (see coverOrPlaceholder). `key` tells which shelf it is (Goals or Year, and the year): when it
-- is not the one that was showing, the row starts from the first cover again.
-- x, y: where the card is on the screen (the swipe has to start inside it).
function GeneralStats:finishedShelf(w, h, x, y, list, year, small, key)
    if #list == 0 then
        return emptyCard(w, h, string.format(_("No books finished in %d yet."), year))
    end
    if self.finished_key ~= key then
        self.finished_key = key
        self.finished_page = 1
    end

    local L = finishedLayout(w, small)
    local head = headRow(L.inner, string.format(_("Finished in %d"), year), nil)

    local n = #list
    local per_view = math.max(1, math.floor((L.inner + L.gap) / L.step))
    local page_step = per_view * L.step
    local max_offset = math.max(0, n * L.step - L.gap - L.inner)
    local pages = max_offset > 0 and (math.ceil(max_offset / page_step) + 1) or 1
    local page = clamp(self.finished_page or 1, 1, pages)
    self.finished_page = page
    local offset = math.min((page - 1) * page_step, max_offset)
    if x and y then
        self.finished = { pages = pages, page = page, rect = Geom:new{ x = x, y = y, w = w, h = h } }
    end

    -- only the covers that show are made: the row starts at the first of them
    local first = math.floor(offset / L.step) + 1
    local last = math.min(n, math.ceil((offset + L.inner) / L.step))
    local row = HorizontalGroup:new{ align = "top" }
    for i = first, last do
        local cover = self:coverOrPlaceholder(list[i].file, L.cw, L.cov_h)
        if i > first then row[#row + 1] = HorizontalSpan:new{ width = L.gap } end
        row[#row + 1] = CenterContainer:new{ dimen = Geom:new{ w = L.cw, h = L.cov_h }, cover }
    end
    local strip = ClipRow:new{
        width = L.inner, height = L.cov_h, offset = offset - (first - 1) * L.step, bg = SOFT, child = row,
    }
    return cardFrame(w, h, L.pad, VerticalGroup:new{
        align = "left", head, VerticalSpan:new{ width = L.head_gap }, strip,
        ShelfBoard:new{ width = L.inner, height = L.board_h },
    }, true)
end

-- Goals, third card: the shelf of the books finished this year.
function GeneralStats:cardGoalFinished(w, h, x, y)
    local g = self:goalData()
    local yr = g and g.year
    if not yr or yr.finished_books == nil then return emptyCard(w, h, _("Nothing to show yet.")) end
    local year = yr.year or os.date("*t").year
    return self:finishedShelf(w, h, x, y, yr.finished_books, year, false, "goals:" .. year)
end

-- The first card of Week (overview) and of Year (year_summary) have the same, fixed height, so
-- switching between the two tabs does not move what is under the tab bar.
local SUMMARY_H = 124

local CARD = {
    overview     = { id = "overview",     min = SUMMARY_H, max = SUMMARY_H, build = GeneralStats.cardOverview },
    all_summary  = { id = "all_summary",  min = 236, max = 290, build = GeneralStats.cardAllSummary },
    week         = { id = "week",         min = 290, max = 460, build = GeneralStats.cardWeek, fill = true },
    chart        = { id = "chart",        min = 176, max = 300, build = GeneralStats.cardChart, fill = true },
    month        = { id = "month",        min = 250, max = 400, build = GeneralStats.cardMonth, fill = true },
    year_summary = { id = "year_summary", min = SUMMARY_H, max = SUMMARY_H, build = GeneralStats.cardYearSummary },
    year_grid    = { id = "year_grid",    min = 300, max = 380, build = GeneralStats.cardYearGrid, fill = true },
    goal_day     = { id = "goal_day",     min = 186, max = 220, build = GeneralStats.cardGoalDay },
    goal_books   = { id = "goal_books",   min = 108, max = 124, build = GeneralStats.cardGoalBooks },
    top          = { id = "top",          min = 160, max = 160, build = GeneralStats.cardTop },   -- its height: see topCard
    habits       = { id = "habits",       min = 252, max = 300, build = GeneralStats.cardHabits },
}

-- The Most read card, as tall (in dp) as its covers need for the width of the screen.
function GeneralStats:topCard()
    local dp = math.ceil(topLayout(self.content_w).h / (Screen:scaleBySize(1000) / 1000)) + 1
    return { id = "top", min = dp, max = dp, build = GeneralStats.cardTop }
end

-- The covers card of Goals, as tall (in dp) as its covers need for the width of the screen.
function GeneralStats:finishedCard()
    local dp = math.ceil(finishedLayout(self.content_w).h / (Screen:scaleBySize(1000) / 1000)) + 1
    return { id = "goal_finished", min = dp, max = dp, build = GeneralStats.cardGoalFinished }
end

-- The cards of the tab in view, in the order they appear.
function GeneralStats:cards()
    local top = self:topCard()
    if self.goals then
        return { CARD.goal_day, CARD.goal_books, self:finishedCard() }
    end
    if self.range == "all" then
        return {
            CARD.all_summary,
            CARD.habits,
        }
    end
    if self.range == "week" then
        return { CARD.overview, CARD.week }
    end
    if self.range == "month" then
        return { CARD.month, top }
    end
    if self.range == "year" then
        return { CARD.year_summary, CARD.year_grid }
    end
    return { CARD.overview, CARD.chart, top }
end

-- The cards in pages, as many in each as fit `body_h` at their least height.
local function paginate(cards, body_h, gap)
    local pages, cur, used = {}, {}, 0
    for _i, c in ipairs(cards) do
        local need = U(c.min) + (#cur > 0 and gap or 0)
        if #cur > 0 and used + need > body_h then
            pages[#pages + 1] = cur
            cur, used, need = {}, 0, U(c.min)
        end
        cur[#cur + 1] = c
        used = used + need
    end
    if #cur > 0 then pages[#pages + 1] = cur end
    return pages
end

-- ── The screen ─────────────────────────────────────────────────────────────

local RANGES = { "week", "month", "year", "all" }

function GeneralStats:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.range = self.range or "week"
    self.month_back = self.month_back or 0
    self.year_back = self.year_back or 0
    self.page = 1
    self.sel = nil
    self.cache = {}
    self.warm = {}      -- the tabs whose numbers have been read already
    -- available: nil until it is known whether there is any reading (it is known when the
    -- cards are first drawn), false when there is no statistics file at all
    if not KoboldStats.exists() then self.available = false end
    -- with something to read, the frame is painted first and the cards come after
    self.lazy = (self.available ~= false)
    self:build()
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
    if Device:isTouchDevice() then
        self.ges_events = {
            TapStats = { GestureRange:new{ ges = "tap", range = self.dimen } },
            SwipeStats = { GestureRange:new{ ges = "swipe", range = self.dimen } },
            HoldStats = { GestureRange:new{ ges = "hold", range = function() return self.shot_rect or Geom:new{ x = 0, y = 0, w = 0, h = 0 } end } },
        }
    end
end

function GeneralStats:rangeLabel(id)
    if id == "week" then return _("Week") end
    if id == "month" then return _("Month") end
    if id == "year" then return _("Year") end
    return _("All time")
end

-- Week | Month | Year | All time: a soft pill with the chosen one in black.
function GeneralStats:segmented(w)
    local h, inset = U(38), U(3)
    local seg_w = math.floor((w - 2 * inset) / #RANGES)
    local seg_h = h - 2 * inset
    local row = HorizontalGroup:new{ align = "center" }
    for _i, id in ipairs(RANGES) do
        local on = (id == self.range) and not self.goals
        local label = fitText(self:rangeLabel(id), { 16, 15, 14, 13 }, seg_w - U(8),
            { bold = on, color = on and WHITE or BLACK })
        row[#row + 1] = FrameContainer:new{
            bordersize = 0, padding = 0, radius = math.floor(seg_h / 2), background = on and BLACK or SOFT,
            CenterContainer:new{ dimen = Geom:new{ w = seg_w, h = seg_h }, label },
        }
    end
    local pill_box = FrameContainer:new{
        bordersize = 0, padding = inset, radius = math.floor(h / 2), background = SOFT, row,
    }
    return pill_box, h, seg_w, inset
end

function GeneralStats:build()
    local old = self[1]
    local t_build = mark()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen.w, self.dimen.h = W, H
    local content_w = math.min(W - 2 * U(30), U(MAX_W))
    self.content_w = content_w
    local margin = math.floor((W - content_w) / 2)
    local y = U(32)
    local gap = U(12)

    local body = VerticalGroup:new{ align = "left" }
    body[#body + 1] = VerticalSpan:new{ width = y }

    -- title and close
    local header_h = U(48)
    local close_size = U(26)
    local refresh_size = U(24)
    local refresh_gap = U(26)
    -- refresh-cw.svg (icons/ of the plugin); the icon of KOReader's own set when it cannot be read
    local ok_r, refresh_icon = pcall(function()
        return require("kobold.ui.option_sheet").iconWidget("refresh-cw", refresh_size, BLACK)
    end)
    if not ok_r or not refresh_icon then refresh_icon = KoboldWidgets.icon("refresh-cw", refresh_size) end
    -- Goals: a pill of the size of the ones of the tabs below, grey, black while Goals is open
    local goals_gap = U(18)
    local goals_h = U(38) - 2 * U(3)
    local goals_on = self.goals and true or false
    -- as wide as the word (measured in bold, the widest it gets, so the pill does not change when it opens)
    local goals_sizes = { 16, 15, 14, 13 }
    local goals_probe = fitText(_("Goals"), goals_sizes, math.floor(content_w / 3), { bold = true })
    local goals_w = goals_probe:getSize().w + 2 * U(16)
    pcall(function() goals_probe:free() end)
    local goals_pill = FrameContainer:new{
        bordersize = 0, padding = 0, margin = 0, radius = math.floor(goals_h / 2),
        background = goals_on and BLACK or SOFT,
        CenterContainer:new{
            dimen = Geom:new{ w = goals_w, h = goals_h },
            fitText(_("Goals"), goals_sizes, goals_w - U(8),
                { bold = goals_on, color = goals_on and WHITE or BLACK }),
        },
    }
    body[#body + 1] = KoboldWidgets.fixed(content_w, header_h, OverlapGroup:new{
        dimen = Geom:new{ w = content_w, h = header_h },
        LeftContainer:new{
            dimen = Geom:new{ w = content_w, h = header_h },
            text(_("Statistics"), 26, { bold = true,
                max_width = content_w - close_size - refresh_size - refresh_gap - goals_w - goals_gap - U(30) }),
        },
        RightContainer:new{
            dimen = Geom:new{ w = content_w, h = header_h },
            HorizontalGroup:new{
                align = "center",
                goals_pill,
                HorizontalSpan:new{ width = goals_gap },
                refresh_icon,
                HorizontalSpan:new{ width = refresh_gap },
                KoboldWidgets.icon("close", close_size),
            },
        },
    })
    self.close_rect = Geom:new{ x = margin + content_w - close_size - U(24), y = y, w = close_size + U(24) + margin, h = header_h }
    local refresh_x = margin + content_w - close_size - refresh_gap - refresh_size - U(12)
    self.refresh_rect = Geom:new{ x = refresh_x, y = y, w = self.close_rect.x - refresh_x, h = header_h }
    local goals_x = margin + content_w - close_size - refresh_gap - refresh_size - goals_gap - goals_w
    -- the pill is small now: the tap area takes a little room at its left too
    self.goals_rect = Geom:new{ x = goals_x - U(10), y = y, w = refresh_x - goals_x + U(10), h = header_h }
    -- debug mode: a long press on the title (from the top edge of the screen to the bottom of the header, up
    -- to the Goals pill) saves a screenshot, as the clock of the status bar does on Home and Library
    self.shot_rect = Geom:new{ x = 0, y = 0, w = math.max(1, goals_x - U(10)), h = y + header_h }
    y = y + header_h

    self.seg_rects, self.chart_cols, self.month_cells, self.year_pills, self.dots_rect = {}, {}, {}, {}, nil
    self.month_prev_rect, self.month_next_rect = nil, nil
    self.year_prev_rect, self.year_next_rect = nil, nil
    self.hours_rect = nil
    self.goal_day_rect, self.goal_books_rect, self.finished = nil, nil, nil
    local npages = 1
    if self.available ~= false then
        body[#body + 1] = VerticalSpan:new{ width = U(6) }
        y = y + U(6)
        local seg, seg_h, seg_w, inset = self:segmented(content_w)
        body[#body + 1] = seg
        for i, id in ipairs(RANGES) do
            self.seg_rects[i] = {
                id = id, rect = Geom:new{ x = margin + inset + (i - 1) * seg_w, y = y, w = seg_w, h = seg_h },
            }
        end
        y = y + seg_h
    end
    body[#body + 1] = VerticalSpan:new{ width = gap + U(4) }
    y = y + gap + U(4)

    local dots_h = U(8)
    local bottom = H - U(18)
    local body_h = bottom - y - dots_h - U(20)

    if self.available == false then
        local msg = TextBoxWidget:new{
            text = _("There are no reading statistics yet. Read a little with KOReader's Reading statistics turned on and they will show here."),
            face = KoboldWidgets.secondaryFace(15), fgcolor = KoboldWidgets.subtitleColor(),
            width = content_w - U(40), alignment = "center",
        }
        body[#body + 1] = VerticalSpan:new{ width = math.floor(body_h / 3) }
        body[#body + 1] = CenterContainer:new{ dimen = Geom:new{ w = content_w, h = msg:getSize().h }, msg }
    elseif self.lazy then
        self.npages = 1
    else
        self.body_h = body_h
        local pages = paginate(self:cards(), body_h, gap)
        npages = #pages
        self.npages = npages
        self.page = clamp(self.page, 1, npages)
        local cards = pages[self.page]
        -- the room left over is shared out among the cards, up to the most each takes
        local used = (#cards - 1) * gap
        local cap = 0
        for _i, c in ipairs(cards) do
            used = used + U(c.min)
            cap = cap + (U(c.max) - U(c.min))
        end
        local extra = math.max(0, math.min(body_h - used, cap))
        -- Every tab ends where the All time tab does, so the cards stop at the same height going from one
        -- tab to another: what the caps leave over (up to that edge) goes to the card marked `fill`.
        local target = math.min(body_h, U(CARD.all_summary.max) + U(CARD.habits.max) + gap)
        local left = math.max(0, target - (used + extra))
        self.cover_wait, self.cover_order = nil, nil
        local function buildOne(spec, cw, ch, cx, cy)
            local t_card = mark()
            overflowed = false
            local ok, card = pcall(spec.build, self, cw, ch, cx, cy)
            if ok and overflowed and text_boost then
                -- the bigger texts do not fit this card: again at the old sizes
                pcall(function() if card and card.free then card:free() end end)
                text_boost = false
                ok, card = pcall(spec.build, self, cw, ch, cx, cy)
                text_boost = true
            end
            overflowed = false
            logged("stats card " .. spec.id, t_card)
            if not ok then
                logger.warn("KiKome: the statistics card", spec.id, "failed:", tostring(card))
                card = emptyCard(cw, ch, _("Nothing to show yet."))
            end
            return card
        end

        for i, c in ipairs(cards) do
            local ch = U(c.min)
            if cap > 0 then ch = ch + math.floor(extra * (U(c.max) - U(c.min)) / cap) end
            if c.fill and left > 0 then
                ch = ch + left
                left = 0
            end
            if c.pair then
                local half_w = math.floor((content_w - gap) * (c.left_ratio or 0.5))
                local right_w = content_w - half_w - gap
                local left_card = buildOne(c.left, half_w, ch, margin, y)
                local right_card = buildOne(c.right, right_w, ch, margin + half_w + gap, y)
                body[#body + 1] = HorizontalGroup:new{
                    align = "top",
                    left_card,
                    HorizontalSpan:new{ width = gap },
                    right_card,
                }
            else
                body[#body + 1] = buildOne(c, content_w, ch, margin, y)
            end
            y = y + ch
            if i < #cards then
                body[#body + 1] = VerticalSpan:new{ width = gap }
                y = y + gap
            end
        end
    end

    local layers = OverlapGroup:new{
        dimen = Geom:new{ w = W, h = H },
        FrameContainer:new{ bordersize = 0, padding = 0, padding_left = margin, body },
    }
    -- the dots of the pages
    if npages > 1 then
        local d, dgap = U(8), U(10)
        local total = npages * d + (npages - 1) * dgap
        local dots = HorizontalGroup:new{ align = "center" }
        for i = 1, npages do
            if i > 1 then dots[#dots + 1] = HorizontalSpan:new{ width = dgap } end
            dots[#dots + 1] = rect(d, d, (i == self.page) and BLACK or LINE, math.floor(d / 2))
        end
        local dx = math.floor((W - total) / 2)
        local dy = bottom - d
        layers[#layers + 1] = FrameContainer:new{
            bordersize = 0, padding = 0, padding_left = dx, padding_top = dy, dots,
        }
        self.dots_rect = { x = dx, y = dy, w = total, h = d, step = d + dgap,
            hit = Geom:new{ x = 0, y = dy - U(16), w = W, h = d + U(32) } }
    end

    self[1] = FrameContainer:new{
        width = W, height = H, bordersize = 0, padding = 0, background = WHITE, layers,
    }
    if old then pcall(function() old:free() end) end
    local qkey = (self:rangeBack(self.range) > 0) and (self.range .. ":" .. self:rangeBack(self.range)) or self.range
    local has_slow = (self.slow_queued and self.slow_queued[qkey]) and true or false
    local has_covers = (self.cover_wait and next(self.cover_wait) ~= nil) and true or false
    self.still_loading = (self.lazy or has_slow or has_covers) and true or false
    logged("stats screen " .. self.range .. (self.lazy and " (frame)" or ""), t_build,
        "page %d of %d", self.page, npages)
    -- the covers that were painted as placeholders are read after this paint
    self:scheduleCovers()
end

-- Draws the screen again: uses lightweight "fast" while progressive data/covers are still loading,
-- and switches to high-quality "ui" once everything on screen has finished loading.
function GeneralStats:redraw(mode)
    self:build()
    UIManager:setDirty(self, mode or (self.still_loading and "fast" or "ui"))
end

-- Draws the cards of the tab in view once the frame has been painted: the first time the
-- screen opens and the first time each tab is opened. Asking again drops the draw that was waiting.
function GeneralStats:scheduleFill()
    self.fill_token = (self.fill_token or 0) + 1
    local token = self.fill_token
    later(function()
        if self.closed or token ~= self.fill_token then return end
        if self.available == nil then self.available = KoboldStats.hasData() end
        self.lazy = false
        self.warm[self.range] = true
        self:redraw()
    end)
end

-- The refresh button: only when the person asks. Writes what the statistics plugin has not saved yet
-- (the book being read), forgets every number and cover list kept (here, in KoboldStats and in the
-- library count) and reads it all again: the frame is painted first, the cards come after.
function GeneralStats:refresh()
    if self.refreshing then return end
    self.refreshing = true
    self.cache = {}
    self.warm = {}
    Module.library_memo = nil   -- the library count that is kept for two minutes (see library())
    self.cover_token = (self.cover_token or 0) + 1   -- drops the covers that were being read
    self.sel, self.hours_sel, self.page = nil, nil, 1
    self.lazy = true
    self:redraw()
    later(function()
        if self.closed then return end
        local t = mark()
        KoboldStats.refresh()
        pcall(function() require("kobold.data.library").invalidate() end)
        logged("stats refresh", t)
        self.refreshing = nil
        if KoboldStats.exists() then
            self.available = nil   -- known again when the cards are drawn
            self:scheduleFill()
        else
            self.available = false
            self.lazy = false
            self:redraw()
        end
    end)
end

function GeneralStats:goToPage(page)
    local n = self.npages or 1
    page = clamp(page, 1, n)
    if page == self.page then return end
    self.page, self.sel, self.hours_sel = page, nil, nil
    self:redraw()
end

function GeneralStats:setRange(id)
    local was_goals = self.goals
    self.goals = false
    if id == self.range and not was_goals then return end
    self.range, self.page, self.sel, self.hours_sel = id, 1, nil, nil
    if self.warm[id] or self.available == false then
        self:redraw()
        return
    end
    -- a tab never opened: the tab is chosen at once, its numbers are read a moment later
    self.lazy = true
    self:redraw()
    self:scheduleFill()
end

-- The Goals button: opens the goals (no tab is chosen then) or goes back to the tab that was open.
function GeneralStats:toggleGoals()
    self.goals = not self.goals
    self.page, self.sel, self.hours_sel = 1, nil, nil
    self.finished_page = 1
    self:redraw()
end

-- Asks for a number (the goal typed by hand) in the plugin's own text prompt, with its keyboard, and calls
-- on_set with it when it is between min and max (Save stays grey until it is).
function GeneralStats:askGoal(title, current, min, max, on_set)
    require("kobold.ui.rename_prompt").show{
        title = title,
        text = tostring(current),
        validate = function(str)
            local n = str:match("^%d+$") and tonumber(str)
            if not n or n < min or n > max then
                return string.format(_("Enter a number from %d to %d."), min, max)
            end
        end,
        on_save = function(str)
            local n = tonumber(str)
            if n then on_set(math.floor(n)) end
        end,
    }
end

-- The sheet that changes a goal: kind is "day" (minutes a day) or "books" (books in the year). A few
-- usual values and "Other...", which asks for the number; a value typed before is listed too.
function GeneralStats:pickGoal(kind)
    local key, values, title, default, fmt, min, max, ask_title
    if kind == "day" then
        key, values, title, default = "goal_daily_min", { 5, 10, 15, 20, 30, 45, 60, 90 }, _("Daily goal"), 30
        min, max, ask_title = 1, 720, _("Daily goal (minutes)")
        fmt = function(n) return string.format(_("%d min"), n) end
    else
        key, values, title, default = "goal_year_books", { 1, 3, 6, 12, 18, 24, 36, 52 }, _("Yearly goal"), 12
        min, max, ask_title = 1, 365, _("Yearly goal (books)")
        fmt = function(n) return n == 1 and _("1 book") or string.format(_("%d books"), n) end
    end
    local current = tonumber(KoboldPrefs.get(key)) or default
    local known = false
    for _i, n in ipairs(values) do if n == current then known = true end end
    if not known then
        values[#values + 1] = current
        table.sort(values)
    end
    local options = {}
    for _i, n in ipairs(values) do options[#options + 1] = { id = n, label = fmt(n) } end
    options[#options + 1] = { id = "custom", label = _("Other…") }
    pcall(function()
        require("kobold.ui.option_sheet").show{
            title = title,
            rows = { {
                options = options, selected = current, close = true,
                on_pick = function(id)
                    if id == "custom" then
                        -- after the sheet has closed
                        UIManager:nextTick(function()
                            self:askGoal(ask_title, current, min, max, function(n)
                                KoboldPrefs.set(key, n)
                                self:redraw()
                            end)
                        end)
                    elseif id then
                        KoboldPrefs.set(key, id)
                        self:redraw()
                    end
                end,
            } },
        }
    end)
end

-- ── Taps ───────────────────────────────────────────────────────────────────

local function inside(r, pos)
    return r and pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h
end

function GeneralStats:onTapStats(_ev, ges)
    local pos = ges.pos
    if inside(self.close_rect, pos) then return self:dismiss() end
    if inside(self.refresh_rect, pos) then
        self:refresh()
        return true
    end
    if inside(self.goals_rect, pos) and self.available ~= false then
        self:toggleGoals()
        return true
    end
    for _i, s in ipairs(self.seg_rects or {}) do
        if inside(s.rect, pos) then
            self:setRange(s.id)
            return true
        end
    end
    if inside(self.goal_day_rect, pos) then
        self:pickGoal("day")
        return true
    end
    if inside(self.goal_books_rect, pos) then
        self:pickGoal("books")
        return true
    end
    local dots = self.dots_rect
    if dots and inside(dots.hit, pos) then
        local idx = math.floor((pos.x - dots.x) / dots.step) + 1
        self:goToPage(clamp(idx, 1, self.npages or 1))
        return true
    end
    if inside(self.hours_rect, pos) then
        local r = self.hours_rect
        local rel = clamp((pos.x - r.x) / math.max(1, r.w), 0, 1)
        local idx = clamp(math.floor(rel * 23 + 0.5) + 1, 1, 24)
        if self.hours_sel == idx then self.hours_sel = nil else self.hours_sel = idx end
        self:redraw()
        return true
    end
    -- a bar of the chart: its day (a second tap on it brings the average back)
    for i, r in ipairs(self.chart_cols or {}) do
        if inside(r, pos) then
            -- (not `x and nil or i`: that is always i)
            if self.sel == i then self.sel = nil else self.sel = i end
            self:redraw()
            return true
        end
    end
    if inside(self.month_prev_rect, pos) then
        self.month_back = (self.month_back or 0) + 1
        self.sel = nil
        self:redraw()
        return true
    end
    if inside(self.month_next_rect, pos) then
        self.month_back = math.max(0, (self.month_back or 0) - 1)
        self.sel = nil
        self:redraw()
        return true
    end
    -- a day cell of the month calendar (a second tap restores the month total)
    for day, r in pairs(self.month_cells or {}) do
        if inside(r, pos) then
            if self.sel == day then self.sel = nil else self.sel = day end
            self:redraw()
            return true
        end
    end
    if inside(self.year_prev_rect, pos) then
        self.year_back = (self.year_back or 0) + 1
        self.sel = nil
        self:redraw()
        return true
    end
    if inside(self.year_next_rect, pos) then
        self.year_back = math.max(0, (self.year_back or 0) - 1)
        self.sel = nil
        self:redraw()
        return true
    end
    -- a month pill in the Year view (a second tap unselects and returns to the annual top 3)
    for m, r in ipairs(self.year_pills or {}) do
        if inside(r, pos) then
            if self.sel == m then self.sel = nil else self.sel = m end
            self:redraw()
            return true
        end
    end
    return true
end

-- Debug mode (Settings > Advanced settings > Based on Kobold, ten taps on the logo): a long press on the
-- title saves a screenshot of this screen through KOReader's Screenshoter. Without debug mode it does nothing.
function GeneralStats:onHoldStats(_ev, _ges)
    local ok, on = pcall(function() return require("kobold.meta").debugOn() end)
    if ok and on then KoboldWidgets.debugScreenshot() end
    return true
end

function GeneralStats:onSwipeStats(_ev, ges)
    local dir = ges.direction
    -- a sideways swipe that starts on the shelf of finished books (Goals, Year) slides their covers; once they are at the
    -- end (or when they all fit) it turns the page as any other
    local f = self.finished
    if f and f.pages > 1 and (dir == "west" or dir == "east") and inside(f.rect, ges.pos) then
        local page = f.page + (dir == "west" and 1 or -1)
        if page >= 1 and page <= f.pages then
            self.finished_page = page
            self:redraw()
            return true
        end
    end
    if dir == "west" or dir == "north" then
        self:goToPage(self.page + 1)
    elseif dir == "east" or dir == "south" then
        self:goToPage(self.page - 1)
    end
    return true
end

function GeneralStats:onSetDimensions()
    self:redraw()
end

function GeneralStats:onScreenResize()
    self:redraw()
end

function GeneralStats:dismiss()
    self.closed = true
    UIManager:close(self, "ui")
    return true
end

function GeneralStats:onClose()
    -- Back inside Goals goes back to the tab that was open; the close button leaves the screen
    if self.goals then
        self:toggleGoals()
        return true
    end
    return self:dismiss()
end

-- opts (optional): { goals = true } opens it on the Goals screen (the Daily goal card of Home does).
function Module.show(opts)
    local screen = GeneralStats:new{ goals = opts and opts.goals or nil }
    UIManager:show(screen, screen.still_loading and "fast" or "ui")
    if screen.lazy then screen:scheduleFill() end
    return screen
end

return Module
