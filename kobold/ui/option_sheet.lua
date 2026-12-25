-- kobold/ui/option_sheet.lua — KiKome
-- A reusable bottom sheet: a white panel that rises from the bottom edge with a
-- black top line and a chevron-down at the top, a bold heading over a rule,
-- then one or more rows of pill options. Each row can have a small label
-- above it. The chosen option of a row is filled black with an inverted icon;
-- the others are filled grey with a black icon.
--
-- A row can also be a section heading: { heading = "Sort & Filter" } draws a bold
-- title with a rule under it, like the sheet's own title, and starts a new
-- section. A row can hold several choices side by side, each with its own
-- subtitle: { cols = { { label = "Alphabetical", ... }, { label = "Language", ... } } }.
--
-- A row can be an action instead of a choice: set close = true and the sheet
-- closes after the tap (use it to jump somewhere, e.g. open the Recent tab).
--
-- Usage from anywhere in the plugin:
--
--   local OptionSheet = require("kobold.ui.option_sheet")
--   OptionSheet.show{
--       title = "View options",
--       rows  = {
--           { label = "Layout",
--             options  = { { id = "grid", label = "Grid", icon = "grid" },
--                          { id = "list", label = "List", icon = "list" } },
--             selected = "grid",
--             on_pick  = function(id) ... end },
--           { label = "Order", options = { ... }, selected = "desc", on_pick = ... },
--           { options = { { id = "recent", label = "Recent", icon = "sparkles" } },
--             close = true, on_pick = function(id) ... end },
--       },
--   }
--
-- By default the sheet rises from the bottom of the screen, full width, with
-- its top corners rounded. Pass anchor (a Geom: the rectangle of a window) to
-- sit it at the bottom of that window instead, as wide as the window, with all
-- the bottom corners following the window's own. radius sets the radius of the
-- top corners (default: the same as the book menu, 14); bottom_radius, the
-- radius of the window's corners (default: radius).
--
--   OptionSheet.show{ title = "Filter", anchor = popup_dimen,
--                     bottom_radius = popup_radius, rows = { ... } }
--
-- on_close (optional) runs once when the sheet goes away, however it closes (a
-- tap outside, swipe down, a row with close = true). Use it when the choices
-- change what is behind the sheet: draw that again here, not on every pick.
--
-- Icons are svg files in the plugin's icons folder (grid.svg, list.svg, ...).
-- "grid", "list" and "adjust" also have drawn fallbacks if the file is missing.

local _ = require("kobold.i18n")
local Blitbuffer     = require("ffi/blitbuffer")
local Device         = require("device")
local Geom           = require("ui/geometry")
local GestureRange   = require("ui/gesturerange")
local ImageWidget    = require("ui/widget/imagewidget")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget     = require("ui/widget/textwidget")
local UIManager      = require("ui/uimanager")
local Widget         = require("ui/widget/widget")
local lfs            = require("libs/libkoreader-lfs")
local KoboldWidgets  = require("kobold.ui.widgets")
local Refresh        = require("kobold.ui.refresh")
local Dim            = require("kobold.ui.dim")

local Screen = Device.screen
local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local C_RULE      = Blitbuffer.Color8(0x99)  -- thin grey rule under the heading
local C_IDLE      = Blitbuffer.Color8(0xDD)  -- fill of an option that is not chosen
local C_SECONDARY = Blitbuffer.Color8(0x55)  -- row labels

local function U(n) return Screen:scaleBySize(n) end

local OptionSheet = {}

-- ── Icons ──────────────────────────────────────────────────────────────────
local function iconPath(name)
    local ok, meta = pcall(require, "kobold.meta")
    local dir = ok and meta and meta.DIR
    if not dir then return nil, {} end
    local tried = {}
    for _i, sub in ipairs({ "/icons/", "/kobold/icons/", "/icons/toolbar/" }) do
        local path = dir .. sub .. name .. ".svg"
        tried[#tried + 1] = path
        if lfs.attributes(path, "mode") == "file" then return path, tried end
    end
    return nil, tried
end

local Glyph = Widget:extend{ kind = "adjust", size = 24, color = nil }

function Glyph:getSize() return Geom:new{ w = self.size, h = self.size } end
function Glyph:free() end

function Glyph:paintTo(bb, x, y)
    local s, t = self.size, math.max(2, math.floor(self.size / 12))
    local ink = self.color or BLACK
    if self.kind == "grid" then
        local c = math.floor((s - 2 * t) / 2)
        for i = 0, 1 do for j = 0, 1 do
            bb:paintBorder(x + i * (c + 2 * t), y + j * (c + 2 * t), c, c, t, ink, math.floor(c / 5))
        end end
    elseif self.kind == "list" then
        for i = 0, 2 do
            local ly = y + math.floor(s * (0.2 + 0.3 * i)) - math.floor(t / 2)
            bb:paintRect(x, ly, t * 2, t * 2, ink)
            bb:paintRect(x + t * 3, ly + math.floor(t / 2), s - t * 3, t, ink)
        end
    else -- adjust: two sliders
        for i = 0, 1 do
            local ly = y + math.floor(s * (0.3 + 0.4 * i))
            bb:paintRect(x, ly, s, t, ink)
            local kx = x + math.floor(s * (i == 0 and 0.65 or 0.3)) - t * 2
            bb:paintRoundedRect(kx, ly - t * 2, t * 4 + 2, t * 4 + 2, ink, t * 2 + 1)
        end
    end
end

-- An icon widget by name, tinted with fg (default black). The tint goes
-- through fgcolor with alpha = true, which keeps the svg background
-- transparent on a grey fill instead of painting it white.
local function iconWidget(name, size, fg)
    fg = fg or BLACK
    local path, tried = iconPath(name)
    if path then
        local ok, w = pcall(function()
            return ImageWidget:new{
                file = path, width = size, height = size,
                alpha = true, fgcolor = fg,
                original_in_nightmode = false,
                file_do_cache = false,
            }
        end)
        if ok and w then return w end
    end
    local okl, logger = pcall(require, "logger")
    if okl and logger then
        logger.warn("KiKome: icon '" .. name .. ".svg' not found, tried: " .. table.concat(tried, ", "))
    end
    return Glyph:new{ kind = name, size = size, color = fg }
end

OptionSheet.iconWidget = iconWidget

-- ── The sheet ──────────────────────────────────────────────────────────────
local Sheet = InputContainer:extend{
    title = _("Options"), rows = {},
    anchor = nil,   -- Geom of the window it sits at the bottom of (nil: the screen)
    corner = nil,   -- radius of the top corners
    bottom_corner = nil,  -- radius of the bottom corners when anchored to a window
    on_close = nil,       -- runs once when the sheet goes away
    on_clear = nil,       -- "Clear all" at the right of the title (see OptionSheet.show)
    action = nil,         -- { label, on_tap }: the same underlined word, for something else
}

function Sheet:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    -- Where the sheet stands: the whole screen's width, or one window's.
    local a = self.anchor
    self.left   = a and a.x or 0
    self.width  = a and a.w or Screen:getWidth()
    self.bottom = a and (a.y + a.h) or Screen:getHeight()
    self.corner = self.corner or U(14)
    -- On the screen the bottom edge is square (off-screen); in a window it
    -- takes the window's own radius, so only the window's corner shows there.
    self.anchored = (a ~= nil)
    self.bottom_corner = a and (self.bottom_corner or self.corner) or 0
    self.border = U(2)
    self.ges_events = {
        TapSheet   = { GestureRange:new{ ges = "tap",   range = self.dimen } },
        SwipeSheet = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    self.key_events = self.key_events or {}
    if Device:hasKeys() then
        self.key_events.AnyKeyPressed = { { Device.input.group.Any } }
    end
    self.chevron_size = U(26)
    self:build()
end

function Sheet:release()
    for _i, w in ipairs(self.widgets or {}) do
        if w.free then w:free() end
    end
end

-- True when a toggle row (or a column of one) has a choice on.
function Sheet:hasSelection()
    local function chosen(src) return src.toggle and src.selected ~= nil end
    for _i, row in ipairs(self.rows) do
        if row.cols then
            for _j, col in ipairs(row.cols) do
                if chosen(col) then return true end
            end
        elseif chosen(row) then
            return true
        end
    end
    return false
end

-- "Clear all": every toggle row goes back to no choice, on_clear does the same
-- to what is behind the sheet (once, not once per row), and the sheet is drawn
-- again with nothing chosen.
function Sheet:clearAll()
    local function reset(src) if src.toggle then src.selected = nil end end
    for _i, row in ipairs(self.rows) do
        if row.cols then
            for _j, col in ipairs(row.cols) do reset(col) end
        else
            reset(row)
        end
    end
    if self.on_clear then self.on_clear() end
    self:build()
    UIManager:setDirty(self, "ui", self:region())
end

function Sheet:build()
    self:release()
    self.widgets, self.chips = {}, {}
    self.labels, self.heads = {}, {}
    local function keep(w)
        self.widgets[#self.widgets + 1] = w
        return w
    end
    local w = self.width
    local inset = U(45)
    local chip_h, chip_gap, chip_pad = U(41), U(8), U(17)
    local icon_size, icon_gap = U(20), U(15)
    local label_h, row_gap = U(24), U(14)

    local y = U(3)
    self.chevron = keep(iconWidget("chevron-down", self.chevron_size, BLACK))
    self.heading = keep(TextWidget:new{ text = self.title, face = KoboldWidgets.face(17), bold = true })
    local center = y + U(61)
    self.heading_pos = { x = inset, y = center - math.floor(self.heading:getSize().h / 2) }
    -- "Clear all", underlined, at the right end of the title line: only when
    -- the sheet has an on_clear and some choice of a toggle row is on.
    -- A section heading marked clear = true (the "Sort & Filter" under "View")
    -- takes it in the place of the sheet's title.
    self.clear_btn = nil
    -- Same size as the headings, so it sits on the line of "Sort & Filter" at the
    -- same height. A white copy of the text is for the pressed state (a black
    -- rectangle behind it).
    local function clearButton(cy, word)
        local label = word or _("Clear all")
        local text = keep(TextWidget:new{ text = label, face = KoboldWidgets.face(17) })
        local pressed = keep(TextWidget:new{ text = label, face = KoboldWidgets.face(17), fgcolor = WHITE })
        local ts = text:getSize()
        return {
            w = text, white = pressed, x = w - inset - ts.w, y = cy - math.floor(ts.h / 2),
            tw = ts.w, th = ts.h,
        }
    end
    local heading_hosts = false
    for _i, row in ipairs(self.rows) do
        if row.heading and row.clear then heading_hosts = true end
    end
    if self.on_clear and not heading_hosts and self:hasSelection() then
        self.clear_btn = clearButton(center)
    elseif self.action then
        self.clear_btn = clearButton(center, self.action.label)
        self.clear_btn.on_tap = self.action.on_tap
    end
    local rule_y = center + U(24)
    self.rule = { x = U(17.5), y = rule_y, w = w - 2 * U(17.5), h = math.max(1, U(2)) }
    y = rule_y + self.rule.h + U(13)

    local col_gap = U(28)

    -- Measures the chips of one choice (a row, or one column of a row).
    local function measure(src)
        local block = { src = src, chips = {} }
        if src.label then
            block.lbl = keep(TextWidget:new{
                text = src.label, face = KoboldWidgets.secondaryFace(14), fgcolor = C_SECONDARY,
            })
        end
        local line = 0
        for _i, opt in ipairs(src.options or {}) do
            local selected = (opt.id == src.selected)
            local chip = { id = opt.id, src = src, selected = selected }
            chip.label = keep(TextWidget:new{
                text = opt.label, face = KoboldWidgets.face(15),
                fgcolor = selected and WHITE or BLACK,
            })
            if opt.icon then
                chip.image = keep(iconWidget(opt.icon, icon_size, BLACK))
            end
            local icon_space = chip.image and (icon_size + icon_gap) or 0
            chip.w = chip.label:getSize().w + icon_space + 2 * chip_pad
            block.chips[#block.chips + 1] = chip
            line = line + chip.w + ((#block.chips > 1) and chip_gap or 0)
        end
        block.w = math.max(line, block.lbl and block.lbl:getSize().w or 0)
        return block
    end

    -- Places a measured block with its left edge at x0, its subtitle (if any)
    -- over its chips; with wrap, chips that do not fit go on the next line.
    -- Returns the y under it.
    local function place(block, x0, y0, wrap)
        local py = y0
        if block.lbl then
            self.labels[#self.labels + 1] = { w = block.lbl, x = x0, y = py, h = label_h }
            py = py + label_h
        end
        local x = x0
        for _i, chip in ipairs(block.chips) do
            if wrap and x > x0 and x + chip.w > w - inset then
                -- no room left on this line: continue on the next one
                x = x0
                py = py + chip_h + chip_gap
            end
            chip.rect = Geom:new{ x = x, y = py, w = chip.w, h = chip_h }
            chip.label_x = x + chip.w - chip_pad - chip.label:getSize().w
            self.chips[#self.chips + 1] = chip
            x = x + chip.w + chip_gap
        end
        return py + chip_h + row_gap
    end

    for _ri, row in ipairs(self.rows) do
        if row.heading then
            -- a section heading: bold title over a rule, like the sheet's own
            local hw = keep(TextWidget:new{ text = row.heading, face = KoboldWidgets.face(17), bold = true })
            local hc = y + U(26)
            if row.clear and self.on_clear and self:hasSelection() then
                self.clear_btn = clearButton(hc)
            end
            local hrule_y = hc + U(24)
            self.heads[#self.heads + 1] = {
                w = hw, x = inset, y = hc - math.floor(hw:getSize().h / 2), rule_y = hrule_y,
            }
            y = hrule_y + math.max(1, U(2)) + U(13)
        elseif row.cols then
            -- several choices side by side, each with its own subtitle; when
            -- they do not fit on one line they stack as separate rows
            local blocks, total = {}, 0
            for _i, col in ipairs(row.cols) do
                local b = measure(col)
                blocks[#blocks + 1] = b
                total = total + b.w
            end
            total = total + col_gap * math.max(0, #blocks - 1)
            if total <= w - 2 * inset then
                local x, ny = inset, y
                for _i, b in ipairs(blocks) do
                    ny = math.max(ny, place(b, x, y, false))
                    x = x + b.w + col_gap
                end
                y = ny
            else
                for _i, b in ipairs(blocks) do y = place(b, inset, y, true) end
            end
        else
            y = place(measure(row), inset, y, true)
        end
    end
    self.height = y + U(5)
    self.top = self.bottom - self.height
end

-- A thin white line sits just above the black one, so the sheet stands off
-- from whatever is behind it. The region covers it, so it is drawn and cleared.
local function sepHeight() return U(3) end

-- Inside a window the sheet needs no such line: the window is already white.
function Sheet:sep()
    return self.anchored and 0 or sepHeight()
end

-- Fills a rectangle with its top corners of radius rt and its bottom corners
-- of radius rb (0: square).
local function fillRounded(bb, x, y, w, h, color, rt, rb)
    local limit = math.floor(math.min(w, h) / 2)
    rt = math.max(0, math.min(rt, limit))
    rb = math.max(0, math.min(rb, limit))
    -- the body between the corner bands; a pill two radii tall gives each pair of corners
    if h - rt - rb > 0 then bb:paintRect(x, y + rt, w, h - rt - rb, color) end
    if rt > 0 then
        bb:paintRoundedRect(x, y, w, 2 * rt, color, rt)
    end
    if rb > 0 then
        bb:paintRoundedRect(x, y + h - 2 * rb, w, 2 * rb, color, rb)
    end
end

function Sheet:region()
    local sep = self:sep()
    return Geom:new{ x = self.left, y = self.top - sep, w = self.width, h = self.height + sep }
end

function Sheet:paintTo(bb, x, y)
    x = x + self.left
    local top = y + self.top
    local w, h, r, b = self.width, self.height, self.corner, self.border
    local rb = self.bottom_corner
    local sep = self:sep()
    if sep > 0 then fillRounded(bb, x, top - sep, w, h + sep, WHITE, r, rb) end
    -- black outline, then the white panel inside it (no bottom outline on the
    -- screen, where the bottom edge is off-screen; in a window it closes the
    -- window's own bottom edge, square or rounded like the window)
    fillRounded(bb, x, top, w, h, BLACK, r, rb)
    fillRounded(bb, x + b, top + b, w - 2 * b, h - b - (self.anchored and b or 0), WHITE,
        math.max(0, r - b), math.max(0, rb - b))
    self.chevron:paintTo(bb, x + math.floor((w - self.chevron_size) / 2),
        top + U(21) - math.floor(self.chevron_size / 2))
    bb:paintRect(x + self.rule.x, top + self.rule.y, self.rule.w, self.rule.h, C_RULE)
    self.heading:paintTo(bb, x + self.heading_pos.x, top + self.heading_pos.y)
    local cb = self.clear_btn
    if cb then
        local ul = math.max(1, U(1))
        if self.clear_pressed then
            -- tapped: a black rectangle (square corners) behind the text, which turns white
            local px, py = U(12), U(5)
            bb:paintRect(x + cb.x - px, top + cb.y - py, cb.tw + 2 * px, cb.th + ul + U(1) + 2 * py, BLACK)
            cb.white:paintTo(bb, x + cb.x, top + cb.y)
            bb:paintRect(x + cb.x, top + cb.y + cb.th + U(1), cb.tw, ul, WHITE)
        else
            cb.w:paintTo(bb, x + cb.x, top + cb.y)
            bb:paintRect(x + cb.x, top + cb.y + cb.th + U(1), cb.tw, ul, BLACK)
        end
    end
    for _i, hd in ipairs(self.heads or {}) do
        bb:paintRect(x + self.rule.x, top + hd.rule_y, self.rule.w, self.rule.h, C_RULE)
        hd.w:paintTo(bb, x + hd.x, top + hd.y)
    end
    for _i, l in ipairs(self.labels or {}) do
        l.w:paintTo(bb, x + l.x, top + l.y + math.floor((l.h - l.w:getSize().h) / 2))
    end
    for _i, chip in ipairs(self.chips) do
        local r = chip.rect
        local radius = math.floor(r.h / 2)
        if chip.selected then
            bb:paintRoundedRect(x + r.x, top + r.y, r.w, r.h, BLACK, radius)
        else
            bb:paintRoundedRect(x + r.x, top + r.y, r.w, r.h, C_IDLE, radius)
        end
        if chip.image then
            local isz = chip.image:getSize()
            local ix, iy = x + r.x + U(17), top + r.y + math.floor((r.h - isz.h) / 2)
            if chip.selected then
                -- black icon on white, then invert the area: white icon on the black chip
                bb:paintRect(ix, iy, isz.w, isz.h, WHITE)
                chip.image:paintTo(bb, ix, iy)
                bb:invertRect(ix, iy, isz.w, isz.h)
            else
                chip.image:paintTo(bb, ix, iy)
            end
        end
        chip.label:paintTo(bb, x + chip.label_x, top + r.y + math.floor((r.h - chip.label:getSize().h) / 2))
    end
end

function Sheet:dismiss()
    UIManager:close(self)
    return true
end

function Sheet:onTapSheet(_ev, ges)
    local pos = ges.pos
    local cb = self.clear_btn
    if cb and pos.x >= self.left + cb.x - U(16) and pos.x < self.left + self.width
        and pos.y >= self.top + cb.y - U(14) and pos.y < self.top + cb.y + cb.th + U(14) then
        if self.clear_pressed then return true end
        -- the button turns black for a moment, then everything is cleared
        self.clear_pressed = true
        UIManager:setDirty(self, "ui", self:region())
        UIManager:scheduleIn(0.15, function()
            self.clear_pressed = false
            if cb.on_tap then
                self:dismiss()
                cb.on_tap()
            else
                self:clearAll()
            end
        end)
        return true
    end
    -- a tap outside the sheet, or on its handle, closes it
    if pos.y < self.top + U(42) or pos.x < self.left or pos.x >= self.left + self.width then
        return self:dismiss()
    end
    for _i, chip in ipairs(self.chips) do
        local r = chip.rect
        if pos.x >= self.left + r.x and pos.x < self.left + r.x + r.w
            and pos.y >= self.top + r.y and pos.y < self.top + r.y + r.h then
            local row = chip.src
            if chip.selected and not row.toggle then break end
            -- a toggle row clears its choice when the chosen chip is tapped again
            local value = (not chip.selected) and chip.id or nil
            row.selected = value
            if row.on_pick then row.on_pick(value) end
            if row.close then return self:dismiss() end
            self:build()
            UIManager:setDirty(self, "ui", self:region())
            break
        end
    end
    return true
end

function Sheet:onSwipeSheet(_ev, ges)
    if ges.direction == "south" then return self:dismiss() end
    return true
end

function Sheet:onAnyKeyPressed()
    return self:dismiss()
end

function Sheet:onShow()
    UIManager:setDirty(self, "ui", self:region())
    -- Once more when the panel is free, in case this first update is lost.
    Refresh.settle(self, function() return self:region() end)
    return true
end

function Sheet:onCloseWidget()
    -- the darkened screen behind the sheet goes with it
    Dim.close(self.dim_layer)
    self.dim_layer = nil
    self:release()
    UIManager:setDirty(nil, "ui", self:region())
    if self.on_close then
        local cb = self.on_close
        self.on_close = nil
        UIManager:nextTick(cb)
    end
end

-- Open the sheet. opts.title, opts.anchor and opts.radius (both optional, see
-- the top of this file), and opts.rows: a list of
--   { label?, options = { {id, label, icon?}, ... }, selected = id,
--     on_pick = function(id) end, close? = true, toggle? = true }
-- or a section heading: { heading = "Sort & Filter", clear = true? }
-- or several choices side by side: { cols = { <row>, <row> } }, each with its own
-- label (they stack when they do not fit on one line)
-- toggle: tapping the chosen option again clears it; on_pick receives nil.
-- opts.on_clear (optional): shows "Clear all", underlined, at the right of the
-- title (or of a heading row with clear = true) while a toggle row has a choice on; tapping it clears every toggle row
-- and calls on_clear once (it clears what the choices changed behind the sheet).
-- opts.action (optional): { label, on_tap }, an underlined word in the same place; tapping it
-- closes the sheet and runs on_tap.
-- Without rows, a single row can be given as opts.options / opts.selected / opts.on_pick.
function OptionSheet.show(opts)
    local rows = opts.rows or {
        { options = opts.options or {}, selected = opts.selected, on_pick = opts.on_pick },
    }
    local sheet = Sheet:new{
        title = opts.title or _("Options"), rows = rows,
        anchor = opts.anchor, corner = opts.radius, bottom_corner = opts.bottom_radius,
        on_close = opts.on_close, on_clear = opts.on_clear, action = opts.action,
    }
    -- The screen behind is darkened (a layer of its own under the sheet, see
    -- dim.lua), then the sheet is shown with its own area, not the whole
    -- screen (the sheet's window is full-screen but only its panel is drawn).
    sheet.dim_layer = Dim.show()
    UIManager:show(sheet, "ui", sheet:region())
    return sheet
end

return OptionSheet
