-- kobold/ui/layout_editor.lua — Kobold
-- Settings > Appearance > Layout: how many rows and columns a page of Home and of the Library
-- shows, for the list and for the grid, with a drawing of the page that changes as the numbers do.
--
--   require("kobold.ui.layout_editor").show()
--
-- The numbers are only for the screen held upright. On a horizontal screen everything is
-- Automatic: the window shows the drawing and says so, with no numbers and no Confirm.
--
-- It looks like one more submenu of Settings (same top). Nothing is saved until Confirm: back and
-- the X leave things as they were.
--
-- It keeps its choices in Kobold's settings (data/prefs.lua), one pair for each place and view,
-- and nothing means Automatic (what fits the screen, as before):
--
--   home_list_rows,    home_list_cols       (columns: 1 or 2)
--   home_grid_rows,    home_grid_cols
--   library_list_rows                       (the Library's list is always one column)
--   library_grid_rows, library_grid_cols
--
-- Home and the Library read them when they are drawn (Home: library_shelf.lua, the Library:
-- mybooks.lua) and lay themselves out again when they are shown after a change.
--
-- The window is made of pills, like the rest of Kobold: Home | Library in one grey pill and
-- List | Grid (icons) in another, the chosen one in a black pill inside; every number has an
-- "Automatic" pill and a grey [-] value [+] pill. The Automatic pill is a choice of its own: with
-- it on, the number is what the screen comes to (the drawing shows it) and the pill beside it is
-- dimmed; turning it off keeps that number as the first one chosen.
--
-- THE DRAWING IS NOT A SKETCH. buildModel() works out the page in real screen pixels with the same
-- numbers and formulas as the screens that draw it, and the drawing is that page scaled down:
--
--   Home list     library_shelf.lua   LibraryShelf:buildList
--   Home grid     library_shelf.lua   LibraryShelf:setColumns / shelfMetrics / fitScale / buildShelves
--   Library list  mybooks.lua         KoboldMyBooks:listRowsCount / maxListRows / layoutRows
--   Library grid  mybooks.lua         KoboldMyBooks:layoutRows (gridSet and what follows it)
--
-- So a cover that stops growing there (a list with few rows) stops growing here, the empty
-- shelves under the books of Home's grid show up here, and so on. If one of those formulas
-- changes, change its copy in buildModel() too. The whole window is painted by one function
-- (paintTo) from a list of drawing steps that build() makes, and the taps are rectangles from the
-- same pass.

local Blitbuffer     = require("ffi/blitbuffer")
local Device         = require("device")
local Geom           = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextBoxWidget  = require("ui/widget/textboxwidget")
local TextWidget     = require("ui/widget/textwidget")
local UIManager      = require("ui/uimanager")
local _              = require("kobold.i18n")
local KoboldMetrics  = require("kobold.ui.metrics")
local KoboldPrefs    = require("kobold.data.prefs")
local KoboldTaps     = require("kobold.ui.taps")
local KoboldWidgets  = require("kobold.ui.widgets")
local OptionSheet    = require("kobold.ui.option_sheet")

local Screen = Device.screen
local unpack = table.unpack or unpack
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min

local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local C_PILL     = Blitbuffer.Color8(0xDD)   -- the grey of Kobold's pills (Library, chips)
local C_PILL_OFF = Blitbuffer.Color8(0xEC)   -- a pill that cannot be used right now
local C_LIGHT    = Blitbuffer.Color8(0xE8)   -- light bars of the drawing
local C_COVER    = Blitbuffer.Color8(0xCC)   -- a cover in the drawing
local C_EDGE     = Blitbuffer.Color8(0x99)   -- the outline of a cover, a line
local C_BOARD    = Blitbuffer.Color8(0x80)   -- a shelf board
local C_TEXT     = Blitbuffer.Color8(0x60)   -- the title bar of a row
local C_TEXT2    = Blitbuffer.Color8(0xA8)   -- the other bars of a row
local C_GREY     = Blitbuffer.Color8(0x80)   -- the hint, a number that is Automatic
local C_FRAME    = Blitbuffer.Color8(0x55)   -- the outline of the drawing

local COVER_RATIO = 1.5   -- cover height / width, the same in Home and the Library

local function U(n) return Screen:scaleBySize(n) end

-- What each number can be in this window, { lowest, highest } (Automatic is a choice of its own),
-- or nil when there is no such setting. Home can have a single row; the Library needs three on a
-- list and two on a grid, and its list has no columns setting.
local function rangeOf(target, mode, kind)
    if mode == "list" then
        if kind == "rows" then return (target == "home") and { 1, 8 } or { 3, 8 } end
        return (target == "home") and { 1, 2 } or nil
    end
    if kind == "rows" then return (target == "home") and { 1, 6 } or { 2, 6 } end
    return { 2, 8 }
end

-- What the screens themselves accept for each setting (they clamp a saved number to these), so
-- the drawing uses the number the screen would use.
local REAL_RANGE = {
    home_list_rows    = { 1, 8 },  home_list_cols    = { 1, 2 },
    home_grid_rows    = { 1, 8 },  home_grid_cols    = { 2, 8 },
    library_list_rows = { 1, 12 }, library_grid_rows = { 2, 8 }, library_grid_cols = { 2, 8 },
}

-- Where the editor was left, so it opens there next time.
local last = { target = "home", mode = "list" }

local function keyOf(target, mode, kind)
    return target .. "_" .. mode .. "_" .. kind
end

-- A layout setting as it is saved: a number, or false for Automatic.
local function savedPref(key)
    local r = REAL_RANGE[key]
    return KoboldPrefs.layoutNumber(key, r[1], r[2]) or false
end

-- An optional module of Kobold (nil when it cannot be loaded here).
local function optional(name)
    local ok, mod = pcall(require, name)
    return ok and mod or nil
end

-- ── the page, in real screen pixels ─────────────────────────────────────────

-- The page of Home or of the Library as `target`, `mode` and the numbers chosen (nil: Automatic)
-- make it. Returns the shapes to draw (covers, bars of text, rules, boards, the chips and so on)
-- and what the page comes to: rows, cols. Nothing is painted here.
local function buildModel(target, mode, rows_pref, cols_pref)
    local W, H = Screen:getWidth(), Screen:getHeight()
    local bar = KoboldMetrics.statusBar()
    local Nav = optional("kobold.ui.nav")
    local nav_h = (Nav and Nav.height and Nav.height()) or U(58)
    local margin = bar.margin
    local content_w = W - 2 * margin
    local landscape = W > H

    -- Height of a line of text, as the screens measure it.
    local cache = {}
    local function th(size, bold, secondary, sample)
        local key = size .. (bold and "b" or "") .. (secondary and "s" or "") .. (sample or "")
        if not cache[key] then
            local face = secondary and KoboldWidgets.secondaryFace(size) or KoboldWidgets.face(size)
            local t = TextWidget:new{ text = sample or "Ag", face = face, bold = bold }
            cache[key] = t:getSize().h
            t:free()
        end
        return cache[key]
    end

    local m = {
        W = W, H = H, target = target, mode = mode,
        status = { y = bar.top, h = bar.h, margin = margin },
        nav = { y = H - nav_h, h = nav_h },
        covers = {}, bars = {}, rules = {}, boards = {}, chips = {}, pills = {},
        rows = 1, cols = 1,
    }
    local function cover(x, y, w, h)
        if w >= 1 and h >= 1 then m.covers[#m.covers + 1] = { x = x, y = y, w = w, h = h } end
    end
    -- A cover of the usual shape put into a box w x h of the screen: it keeps its shape (as wide
    -- as the box allows, or as tall), sits at the left of the box and, when the box is taller than
    -- the cover, at the bottom (`bottom`) or the top of it.
    local function coverIn(x, y, w, h, bottom)
        local cw, ch = w, floor(w * COVER_RATIO)
        if ch > h then cw, ch = floor(h / COVER_RATIO), h end
        cover(x, bottom and (y + h - ch) or y, cw, ch)
    end
    local function textbar(x, y, w, h, tone)
        if w >= 1 and h >= 1 then m.bars[#m.bars + 1] = { x = x, y = y, w = w, h = h, tone = tone } end
    end

    -- The lines of text of a book row (title of one or two lines, author, reading state), drawn as
    -- bars, centred on the cover. Their sizes do not depend on the cover's: that is why a big cover
    -- has a lot of room around its text and a small one none.
    local function textBlock(tx, cy, ch, tw, compact)
        if tw < U(30) then return end
        local tline = floor(U(17) * 1.3 + 0.5)
        local gap = compact and U(2) or U(4)
        local lines = compact and 1 or 2
        local author_h, state_h = th(14, false, true), th(13)
        local block_h = lines * tline + gap + author_h + gap + state_h
        local y = cy + max(0, floor((ch - block_h) / 2))
        local bh = max(2, floor(tline * 0.42))
        for k = 0, lines - 1 do
            textbar(tx, y + k * tline + floor((tline - bh) / 2), floor(tw * (k == 0 and 0.9 or 0.55)), bh, 1)
        end
        y = y + lines * tline + gap
        textbar(tx, y + floor(author_h * 0.3), floor(tw * 0.5), max(2, floor(author_h * 0.4)), 2)
        y = y + author_h + gap
        local pb = min(U(110), floor(tw * 0.5))
        textbar(tx, y + floor((state_h - U(5)) / 2), pb, max(2, U(5)), 2)
        textbar(tx + pb + U(10), y + floor(state_h * 0.3), min(U(46), floor(tw * 0.2)), max(2, floor(state_h * 0.4)), 2)
    end

    if target == "home" then
        -- ---- Home: status bar, the row of recent books, the shelf (chips, books, side bar), nav ----
        local gap, status_gap, shelf_gap, tight_gap = U(16), U(8), U(10), U(4)
        local caption_h = th(16) + U(2)
        local room_h = H - nav_h - (bar.top + bar.h + status_gap) - U(8)
        local top_w = floor((content_w - 3 * gap) / 4.5)
        local max_top_h = floor(room_h * 0.33) - tight_gap - caption_h
        top_w = min(top_w, floor(max_top_h / COVER_RATIO))
        top_w = max(top_w, U(60))
        local top_h = floor(top_w * COVER_RATIO)
        local read_h = top_h + tight_gap + caption_h
        local hdr_h = th(18, true) + U(2)
        local hdr_gap = U(6)
        local cov_h = max(read_h - hdr_h - hdr_gap, 20)
        local cov_w = floor(cov_h / COVER_RATIO)
        local y_read = bar.top + bar.h + status_gap
        local y_lib = y_read + read_h + shelf_gap
        local shelf_h = H - nav_h - y_lib - U(8)

        -- "Your Books >" and the covers under it, the last one cut by the edge of the screen
        textbar(margin, y_read + floor(hdr_h * 0.25), U(112), max(2, floor(hdr_h * 0.5)), 1)
        local cx = margin
        while cx < W do
            cover(cx, y_read + hdr_h + hdr_gap, cov_w, cov_h)
            cx = cx + cov_w + gap
        end

        -- the shelf: chips above the books, the side bar on the right
        local chip_pad, chip_h, chip_gap = U(8), U(41), U(8)
        local chips_h = chip_pad + chip_h + chip_pad
        local bar_gap, bar_w, bar_shift, bar_inset = U(10), U(28), U(10), U(20)
        local body_w = content_w - bar_gap - bar_w
        local avail = shelf_h - chips_h
        local by = y_lib + chips_h
        local chip_x = margin
        for k = 1, 4 do
            local w = U(k == 1 and 78 or 92)
            m.chips[#m.chips + 1] = { x = chip_x, y = y_lib + chip_pad, w = w, h = chip_h, on = (k == 1) }
            chip_x = chip_x + w + chip_gap
        end
        m.sidebar = { x = margin + body_w + bar_gap + bar_shift, y = by + bar_inset, w = bar_w, h = avail - 2 * bar_inset }

        if mode == "list" then
            -- LibraryShelf:buildList
            local line_h = max(1, U(1))
            local base_thumb = U(110)
            local base_row = base_thumb + 2 * floor(base_thumb * 0.08)
            local min_thumb = floor(base_thumb * 0.88)
            local min_row = min_thumb + 2 * floor(min_thumb * 0.08)
            local rows = floor((avail + line_h) / (base_row + line_h) + 0.5)
            rows = min(rows, floor((avail + line_h) / (min_row + line_h)))
            if rows_pref then rows = rows_pref else rows = max(3, rows) end
            local row_target = floor((avail + line_h) / rows) - line_h
            local thumb_h = floor(row_target / 1.16)
            local pad_v = floor((row_target - thumb_h) / 2)
            if rows_pref then
                -- a row is its cover plus a fixed 10 dp above and below, as in the Library's list;
                -- the covers stop at 45% of the width and then the rows stay stacked at the top
                -- (same as LibraryShelf:buildList)
                thumb_h = max(row_target - 2 * U(10), thumb_h)
                pad_v = floor((row_target - thumb_h) / 2)
                local max_thumb = floor(body_w * 0.45 / 0.72)
                if thumb_h > max_thumb then
                    thumb_h = max_thumb
                    pad_v = floor(thumb_h * 0.08)
                end
            end
            local book_w = floor(thumb_h * 0.72)
            local col_w = book_w   -- the cover column is as wide as a cover (the covers start at the first chip)
            local row_h = thumb_h + 2 * pad_v
            local text_gap = U(16)
            local compact = thumb_h < min_thumb
            local col_gap = U(24)
            local two_cols
            if cols_pref then two_cols = (cols_pref == 2) else two_cols = landscape end
            if cols_pref == 2 and floor((body_w - col_gap) / 2) - col_w - text_gap < U(100) then
                two_cols = false
            end
            local ncols = two_cols and 2 or 1
            local cell_w = two_cols and floor((body_w - col_gap) / 2) or body_w
            for r = 0, rows - 1 do
                local ry = by + r * row_h
                for c = 0, ncols - 1 do
                    local cx0 = margin + c * (cell_w + col_gap)
                    coverIn(cx0, ry + pad_v, book_w, thumb_h)
                    textBlock(cx0 + col_w + text_gap, ry + pad_v, thumb_h, cell_w - col_w - text_gap, compact)
                end
            end
            m.rows, m.cols = rows, ncols
        else
            -- LibraryShelf:setColumns / shelfMetrics / fitScale / buildShelves
            local sgap, board_h, top_min = U(14), U(12), U(10)
            local nb = KoboldMetrics.gridCols(content_w, sgap, avail, 0, 0, top_min + board_h + 2, 1)
            local cols_fixed = cols_pref ~= nil
            if cols_pref then nb = cols_pref end
            local cols_book = nb

            local function shelfMetrics(scale)
                local n = cols_book
                local wb = floor((body_w - sgap * (n - 1)) / n)
                local bw = floor(wb * scale)
                local g = sgap
                if scale < 1 then
                    local fit = KoboldMetrics.fitRow(body_w, sgap, bw, n)
                    if fit > n and not cols_fixed then n = fit end
                    g = floor((body_w - n * bw) / (n - 1))
                end
                return { gap = g, cols = n, w = bw, h = floor(bw * COVER_RATIO) }
            end

            local function fitScale()
                local m1 = shelfMetrics(1)
                local fixed, flex = top_min + board_h, m1.h
                if rows_pref then
                    local sc = (avail / rows_pref - fixed - 2) / flex
                    return max(0.35, min(1, sc))
                end
                local rows = ceil(avail / (fixed + flex))
                if rows < 1 then return 1 end
                local sc = (avail / rows - fixed - 2) / flex
                local min_scale = (rows == 2) and 0.55 or 0.80
                if sc >= min_scale and sc < 1 then
                    if cols_book > 1 and not cols_fixed then
                        local wb = floor((body_w - sgap * (cols_book - 1)) / cols_book)
                        local bw = floor(wb * sc)
                        local gap_now = (body_w - cols_book * bw) / (cols_book - 1)
                        if gap_now > sgap * 1.8 then
                            local bw_next = floor((body_w - sgap * cols_book) / (cols_book + 1))
                            local sn = bw_next / wb
                            if sn >= 0.70 and sn < sc then return sn end
                        end
                    end
                    return sc
                end
                return 1
            end

            local sm = shelfMetrics(fitScale())
            local row_h = top_min + sm.h + board_h
            -- rows of books that fit (never more than Settings says), then empty shelves
            local n_books = max(1, floor(avail / row_h))
            if rows_pref then n_books = min(n_books, rows_pref) end
            local used = n_books * row_h
            local boards_on = true
            local Chips = optional("kobold.data.chips")
            if Chips and Chips.shelvesOn then
                local ok, on = pcall(Chips.shelvesOn, "home")
                if ok then boards_on = on ~= false end
            end
            local page_rows = n_books
            while boards_on and avail - used >= row_h do
                page_rows = page_rows + 1
                used = used + row_h
            end
            -- the spare height becomes a little air above each row
            local per = floor(max(0, avail - used) / page_rows)
            per = min(per, U(10))
            local y = by
            for r = 1, page_rows do
                local top_gap = top_min + per
                if r <= n_books then
                    for c = 0, sm.cols - 1 do
                        coverIn(margin + c * (sm.w + sm.gap), y + top_gap, sm.w, sm.h, true)
                    end
                end
                m.boards[#m.boards + 1] = { x = margin, y = y + top_gap + sm.h, w = body_w, h = max(2, U(4)) }
                y = y + top_gap + sm.h + board_h
            end
            m.rows, m.cols = n_books, sm.cols
        end
    else
        -- ---- the Library: status bar, tabs, pills, the books (list or grid), side bar, nav ----
        local tabs_gap, tabs_h, pills_gap, pills_h, list_gap = U(12), U(40), U(12), U(38), U(10)
        local line_h, bar_w, bar_gap, bar_shift, bar_inset = U(1), U(28), U(10), U(10), U(20)
        local row_pad = U(10)
        local y_tabs = bar.top + bar.h + tabs_gap
        local y_pills = y_tabs + tabs_h + pills_gap
        local y_list = y_pills + pills_h + list_gap
        local list_h = H - nav_h - y_list
        local list_w = content_w - bar_gap - bar_w
        m.tabs = { y = y_tabs, h = tabs_h, rule = U(2), bar = U(3), gap = U(26) }
        m.pills = { y = y_pills, h = pills_h }
        m.sidebar = { x = margin + list_w + bar_gap + bar_shift, y = y_list + bar_inset, w = bar_w, h = list_h - 2 * bar_inset }

        if mode == "list" then
            -- KoboldMyBooks:maxListRows
            local content = th(17, true) + th(14, false, true) + U(4) + th(13, false, true) + U(2)
                + th(13) + 2 * U(3) + U(5)
            local min_row_h = content + 2 * row_pad
            local most = max(1, floor((list_h + line_h) / (min_row_h + line_h)))
            -- KoboldMyBooks:listRowsCount
            local n
            if rows_pref then
                n = min(rows_pref, most)
            else
                local natural = floor(min(W, H) * 0.25)
                local total = list_h + line_h
                local up = max(1, ceil(total / (natural + line_h)))
                n = up
                if total / up - line_h < natural * 0.88 then n = max(1, up - 1) end
                n = max(KoboldPrefs.COVER_ROWS_MIN or 3, min(KoboldPrefs.COVER_ROWS_MAX or 8, n))
                n = min(n, most)
            end
            -- KoboldMyBooks:layoutRows: n rows fill the list exactly
            local row_h = floor((list_h - (n - 1) * line_h) / n)
            local thumb_h = row_h - 2 * row_pad
            local thumb_w = floor(thumb_h / COVER_RATIO)
            local col_gap = U(16)
            for r = 0, n - 1 do
                local ry = y_list + r * (row_h + line_h)
                coverIn(margin, ry + row_pad, thumb_w, thumb_h)
                textBlock(margin + thumb_w + col_gap, ry + row_pad, thumb_h,
                    list_w - thumb_w - 2 * col_gap - U(40), thumb_h < U(80))
                if r < n - 1 then m.rules[#m.rules + 1] = { x = margin, y = ry + row_h, w = list_w, h = max(1, line_h) } end
            end
            m.rows, m.cols = n, 1
        else
            -- KoboldMyBooks:layoutRows, the grid of books
            local gap_x, gap_y, bottom_gap, text_gap = U(18), U(14), U(24), U(6)
            local status_h, dots_h = th(14), th(18, true, false, "…")
            local grid_h = list_h - bottom_gap
            local grid_w = list_w
            local cols = KoboldMetrics.gridCols(content_w, gap_x, grid_h, gap_y,
                text_gap + status_h + dots_h, 0, nil, KoboldMetrics.portraitCoverW(W - content_w, gap_x))
            local fixed_cols = cols_pref
            if fixed_cols then cols = fixed_cols end
            local cell_w = floor((grid_w - (cols - 1) * gap_x) / cols)

            local function gridSet()
                local nat_cover = floor(cell_w * COVER_RATIO)
                local avail = grid_h + gap_y
                local rows, cover_h
                if rows_pref then
                    rows = rows_pref
                    cover_h = floor((grid_h - (rows - 1) * gap_y) / rows)
                    if landscape then
                        local min_cover_h = floor(cell_w * COVER_RATIO * 0.75)
                        while rows > 2 and cover_h < min_cover_h do
                            rows = rows - 1
                            cover_h = floor((grid_h - (rows - 1) * gap_y) / rows)
                        end
                    end
                else
                    rows = floor(avail / (nat_cover + gap_y))
                    cover_h = nat_cover
                    local up = ceil(avail / (nat_cover + gap_y))
                    if up > rows then
                        local sc = (avail / up - gap_y) / nat_cover
                        if sc >= 0.88 and sc < 1 then
                            rows = up
                            cover_h = floor((grid_h - (rows - 1) * gap_y) / rows)
                        end
                    end
                end
                if rows < 2 then
                    rows = 2
                    cover_h = floor((grid_h - gap_y) / 2)
                end
                local min_rows = KoboldMetrics.MIN_ROWS
                local room_h = floor((grid_h - (min_rows - 1) * gap_y) / min_rows)
                local floor_h = max(1, min(floor(cell_w * 0.5), room_h))
                cover_h = max(floor_h, cover_h)
                return { cover_h = cover_h, rows = rows }
            end
            local set = gridSet()
            -- more columns when the covers came out narrower than their cells
            local base_gap_x = gap_x
            local max_cols = cols * 2
            for _pass = 1, (fixed_cols and 0 or 3) do
                local cw = floor(set.cover_h / COVER_RATIO)
                if cw >= cell_w * 0.92 then break end
                local c2 = min(max_cols, (KoboldMetrics.fitRow(grid_w, base_gap_x, cw, cols)))
                if c2 <= cols then break end
                cols = c2
                cell_w = floor((grid_w - (cols - 1) * base_gap_x) / cols)
                set = gridSet()
            end
            -- what is left over goes between the covers
            local cw = min(cell_w, floor(set.cover_h / COVER_RATIO))
            if cols > 1 and cw >= 1 and cw < cell_w then
                cell_w = cw
                gap_x = max(base_gap_x, floor((grid_w - cols * cw) / (cols - 1)))
            end
            for r = 0, set.rows - 1 do
                for c = 0, cols - 1 do
                    coverIn(margin + c * (cell_w + gap_x), y_list + r * (set.cover_h + gap_y), cell_w, set.cover_h, true)
                end
            end
            m.rows, m.cols = set.rows, cols
        end
    end
    return m
end

-- ── drawing the page ────────────────────────────────────────────────────────

-- The page `m` (buildModel) scaled into the box x, y, w, h: a rounded outline, then the status bar,
-- what is above the books, the books and the navigation bar. `icons` are the two icons of the
-- navigation bar ({ widget, size } for Home and for Library), made by Editor:build.
local function drawPreview(bb, x, y, w, h, m, icons)
    local t = max(2, U(2))
    bb:paintRect(x, y, w, h, WHITE)
    local ix, iy, iw, ih = x + t, y + t, w - 2 * t, h - 2 * t
    local sx, sy = iw / m.W, ih / m.H
    local Rounded = optional("kobold.ui.rounded")
    local rounded_on = false
    if Rounded and Rounded.enabled then
        local ok, on = pcall(Rounded.enabled)
        rounded_on = ok and on and true or false
    end

    -- Where drawing stops at the bottom: the screen's end, or the navigation bar while the books are
    -- drawn (a page of covers too tall for the screen runs under the bar, as it does there).
    local cut_y = m.H

    -- A rectangle given in screen pixels, cut where the screen ends.
    local function R(rx, ry, rw, rh, color)
        if rx + rw > m.W then rw = m.W - rx end
        if ry + rh > cut_y then rh = cut_y - ry end
        local x0, y0 = ix + floor(rx * sx + 0.5), iy + floor(ry * sy + 0.5)
        local x1, y1 = ix + floor((rx + rw) * sx + 0.5), iy + floor((ry + rh) * sy + 0.5)
        local ww, hh = x1 - x0, y1 - y0
        if rw <= 0 or rh <= 0 then return end
        bb:paintRect(x0, y0, max(1, ww), max(1, hh), color)
    end
    local function pillR(rx, ry, rw, rh, color)
        local x0, y0 = ix + floor(rx * sx + 0.5), iy + floor(ry * sy + 0.5)
        local x1, y1 = ix + floor((rx + rw) * sx + 0.5), iy + floor((ry + rh) * sy + 0.5)
        local ww, hh = max(2, x1 - x0), max(2, y1 - y0)
        bb:paintRoundedRect(x0, y0, ww, hh, color, floor(min(ww, hh) / 2))
    end
    local function coverR(c)
        local cw, chh = c.w, c.h
        if c.x + cw > m.W then cw = m.W - c.x end   -- cut by the edge: a plain rectangle
        if c.y + chh > cut_y then chh = cut_y - c.y end
        if cw <= 0 or chh <= 0 then return end
        local cut = cw < c.w or chh < c.h
        local x0, y0 = ix + floor(c.x * sx + 0.5), iy + floor(c.y * sy + 0.5)
        local x1, y1 = ix + floor((c.x + cw) * sx + 0.5), iy + floor((c.y + chh) * sy + 0.5)
        local ww, hh = x1 - x0, y1 - y0
        if ww < 2 or hh < 2 then
            if ww >= 1 and hh >= 1 then bb:paintRect(x0, y0, ww, hh, C_EDGE) end
            return
        end
        if rounded_on and not cut and ww >= 6 and hh >= 6 then
            local r = 3
            if Rounded.radiusFor then
                local ok, rr = pcall(Rounded.radiusFor, c.w, c.h)
                if ok and rr then r = max(2, floor(rr * sx + 0.5)) end
            end
            r = min(r, floor(min(ww, hh) / 2))
            bb:paintRoundedRect(x0, y0, ww, hh, C_EDGE, r)
            bb:paintRoundedRect(x0 + 1, y0 + 1, ww - 2, hh - 2, C_COVER, max(0, r - 1))
        else
            bb:paintRect(x0, y0, ww, hh, C_EDGE)
            bb:paintRect(x0 + 1, y0 + 1, max(1, ww - 2), max(1, hh - 2), C_COVER)
        end
    end

    -- status bar: the clock on the left, three icons on the right
    local sb = m.status
    local sbh = sb.h
    R(sb.margin, sb.y + floor(sbh * 0.3), U(60), floor(sbh * 0.4), C_TEXT)
    for k = 0, 2 do
        R(m.W - sb.margin - (k + 1) * U(26) + U(8), sb.y + floor(sbh * 0.2), U(18), floor(sbh * 0.6), C_TEXT)
    end

    -- navigation bar (nav.lua): two tabs, Home and Library, a bar over each (black on the one that
    -- is open) and its icon centred in what is left of the bar
    local nav = m.nav
    R(0, nav.y, m.W, 1, C_EDGE)
    local open = (m.target == "home") and 0 or 1
    local tab_w, bar_h = floor(m.W / 2), U(3)
    for k = 0, 1 do
        R(k * tab_w, nav.y, tab_w, bar_h, (k == open) and BLACK or C_LIGHT)
        local ic = icons and icons[k + 1]
        if ic and ic.widget then
            local cx = ix + floor((k * tab_w + tab_w / 2) * sx + 0.5)
            local cy = iy + floor((nav.y + bar_h + (nav.h - bar_h) / 2) * sy + 0.5)
            pcall(ic.widget.paintTo, ic.widget, bb, cx - floor(ic.size / 2), cy - floor(ic.size / 2))
        else
            R(k * tab_w + floor((tab_w - U(30)) / 2), nav.y + floor(nav.h * 0.35), U(30), floor(nav.h * 0.3),
                (k == open) and BLACK or C_TEXT2)
        end
    end

    -- what is above the books
    for _i, c in ipairs(m.chips) do pillR(c.x, c.y, c.w, c.h, c.on and BLACK or C_PILL) end
    if m.tabs then
        local tb = m.tabs
        local tx = m.status.margin
        for k = 0, 4 do
            local w = U(k == 0 and 60 or 72)
            R(tx, tb.y + floor(tb.h * 0.3), w, floor(tb.h * 0.32), k == 0 and BLACK or C_TEXT2)
            if k == 0 then R(tx, tb.y + tb.h - tb.rule - tb.bar, w, tb.bar, BLACK) end
            tx = tx + w + tb.gap
        end
        R(0, tb.y + tb.h - tb.rule, m.W, tb.rule, C_LIGHT)
        local pl = m.pills
        pillR(m.status.margin, pl.y, U(128), pl.h, C_PILL)
        local right = m.W - m.status.margin + U(10)
        pillR(right - pl.h, pl.y, pl.h, pl.h, C_PILL)
        pillR(right - 2 * pl.h - U(10), pl.y, pl.h, pl.h, C_PILL)
    end

    -- the books
    cut_y = m.nav.y
    for _i, r in ipairs(m.rules) do R(r.x, r.y, r.w, r.h, C_LIGHT) end
    for _i, b in ipairs(m.boards) do R(b.x, b.y, b.w, b.h, C_BOARD) end
    for _i, c in ipairs(m.covers) do coverR(c) end
    for _i, b in ipairs(m.bars) do R(b.x, b.y, b.w, b.h, b.tone == 1 and C_TEXT or C_TEXT2) end
    cut_y = m.H

    -- the side bar: a thin track and the thumb of the page
    local sd = m.sidebar
    if sd then
        R(sd.x + floor(sd.w / 2) - 1, sd.y, max(1, U(2)), sd.h, C_LIGHT)
        R(sd.x + floor((sd.w - U(8)) / 2), sd.y, U(8), floor(sd.h * 0.35), C_TEXT2)
    end

    -- the outline, on top of everything
    pcall(bb.paintBorder, bb, x, y, w, h, t, C_FRAME, U(12))
end

-- ── the window ──────────────────────────────────────────────────────────────

local Editor = InputContainer:extend{
    name = "kobold_layout_editor",
    covers_fullscreen = true,
    target = "home",   -- "home" or "library"
    mode = "list",     -- "list" or "grid"
    parent = nil,      -- the Settings window it was opened from
    status_no_search = true,   -- the header has the search button, as in Settings
}
KoboldWidgets.addScreenEvents(Editor)

function Editor:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ops, self.hits, self.widgets = {}, {}, {}
    -- What was changed and not confirmed yet: key -> number, or false for Automatic.
    self.draft = self.draft or {}
    self.status_bar = KoboldWidgets.sharedStatusBar(self)
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
    self:build()
    -- One tap zone for the whole screen, as in Settings. It has to be a touch zone (not
    -- ges_events): that is how addScreenEvents knows a tap in a corner is Kobold's, and does not
    -- give it to the KOReader gesture set on that corner ("<", the X and "+" are in corners).
    KoboldTaps.add(self, "KoboldLayoutTap", 0, 0, self.dimen.w, self.dimen.h, function(ges)
        self:onTapEditor(nil, ges)
    end)
end

-- Frees the text and icons of the last drawing.
function Editor:freeWidgets()
    for _i, w in ipairs(self.widgets or {}) do
        if w.free then pcall(w.free, w) end
    end
    self.widgets = {}
end

-- A setting as the editor has it now: what was changed here, or else what is saved.
-- A number, or nil for Automatic; clamped to lo..hi when given. Always nil on a horizontal
-- screen (what was changed upright is kept for when it is turned back).
function Editor:pref(key, lo, hi)
    if Screen:getWidth() > Screen:getHeight() then return nil end
    local v = self.draft[key]
    if v == nil then v = savedPref(key) end
    if not v then return nil end
    if lo then v = max(lo, min(hi, v)) end
    return v
end

function Editor:changed()
    for key, v in pairs(self.draft) do
        if v ~= savedPref(key) then return true end
    end
    return false
end

-- Saves what was changed and goes back to Settings.
function Editor:confirm()
    for key, v in pairs(self.draft) do
        if v ~= savedPref(key) then KoboldPrefs.set(key, v or nil) end
    end
    return self:close()
end

-- The numbers chosen for the rows and the columns (nil: Automatic) and the page they make.
function Editor:state()
    local key_r = keyOf(self.target, self.mode, "rows")
    local key_c = keyOf(self.target, self.mode, "cols")
    local rows_range = rangeOf(self.target, self.mode, "rows")
    local cols_range = rangeOf(self.target, self.mode, "cols")
    local chosen_rows = self:pref(key_r, unpack(rows_range))
    local chosen_cols = cols_range and self:pref(key_c, unpack(cols_range)) or nil
    local model = buildModel(self.target, self.mode, self:pref(key_r), cols_range and self:pref(key_c) or nil)
    return chosen_rows, chosen_cols, model
end

-- One step of a number you chose. `shown` is what the page really has: a screen that is too short
-- for the number chosen has fewer, and a step down then starts from that, not from the number.
function Editor:step(kind, dir, shown)
    local range = rangeOf(self.target, self.mode, kind)
    if not range then return end
    local lo, hi = unpack(range)
    local key = keyOf(self.target, self.mode, kind)
    local cur = self:pref(key, lo, hi)
    if cur == nil then return end
    local from = cur
    if dir < 0 and shown and shown < cur then from = shown end
    local nxt = max(lo, min(hi, from + dir))
    if nxt == cur then return end
    self.draft[key] = nxt
    self:redraw()
end

-- Automatic on or off for a number. Turning it off keeps the number the page has now, so the
-- drawing does not change until you step; turning it on lets the screen decide again.
function Editor:setAutomatic(kind, on, shown)
    local range = rangeOf(self.target, self.mode, kind)
    if not range then return end
    local lo, hi = unpack(range)
    local key = keyOf(self.target, self.mode, kind)
    if on then
        self.draft[key] = false
    else
        self.draft[key] = max(lo, min(hi, shown or lo))
    end
    self:redraw()
end

function Editor:pick(target, mode)
    if target then self.target = target end
    if mode then self.mode = mode end
    last.target, last.mode = self.target, self.mode
    self:redraw()
end

function Editor:redraw()
    self:build()
    UIManager:setDirty(self, "ui")
end

function Editor:build()
    self:freeWidgets()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    local margin = KoboldMetrics.statusBar().margin
    local content_w = W - 2 * margin
    local landscape = W > H
    local ops, hits = {}, {}
    self.ops, self.hits = ops, hits

    local function track(w)
        self.widgets[#self.widgets + 1] = w
        return w
    end
    local function text(str, face, fg, bg, bold, max_width)
        return track(TextWidget:new{
            text = str, face = face, fgcolor = fg or BLACK, bgcolor = bg, bold = bold, max_width = max_width,
        })
    end
    local function put(w, x, y)
        ops[#ops + 1] = function(bb, ox, oy) w:paintTo(bb, ox + floor(x), oy + floor(y)) end
    end
    local function putCentered(w, x, y, bw, bh)
        local s = w:getSize()
        put(w, x + (bw - s.w) / 2, y + (bh - s.h) / 2)
    end
    -- A pill: as round as it is tall.
    local function pill(x, y, w, h, color)
        ops[#ops + 1] = function(bb, ox, oy)
            bb:paintRoundedRect(ox + floor(x), oy + floor(y), floor(w), floor(h), color, floor(h / 2))
        end
    end
    -- An icon (an svg of the icons folder) centred on cx, cy. `white`: for a black pill; it is drawn
    -- black on white and inverted, as the action center does.
    local function putIcon(name, cx, cy, size, white)
        local icon = track(OptionSheet.iconWidget(name, size, BLACK))
        ops[#ops + 1] = function(bb, ox, oy)
            local ix, iy = ox + floor(cx - size / 2), oy + floor(cy - size / 2)
            if white then
                bb:paintRect(ix, iy, size, size, WHITE)
                icon:paintTo(bb, ix, iy)
                bb:invertRect(ix, iy, size, size)
            else
                icon:paintTo(bb, ix, iy)
            end
        end
    end
    -- The - and + of a number: two round-ended bars like the strokes of the icons, painted by hand so
    -- that a button that cannot be used can be grey.
    local function putSign(plus, cx, cy, size, color)
        local t = max(2, floor(size / 9))
        local len = floor(size * 0.8)
        ops[#ops + 1] = function(bb, ox, oy)
            local x0, y0 = ox + floor(cx), oy + floor(cy)
            bb:paintRoundedRect(x0 - floor(len / 2), y0 - floor(t / 2), len, t, color, floor(t / 2))
            if plus then
                bb:paintRoundedRect(x0 - floor(t / 2), y0 - floor(len / 2), t, len, color, floor(t / 2))
            end
        end
    end
    local function hit(x, y, w, h, fn)
        hits[#hits + 1] = { rect = Geom:new{ x = floor(x), y = floor(y), w = floor(w), h = floor(h) }, fn = fn }
    end

    -- The top of a Settings submenu: status bar, "< Layout", search, X and the grey divider.
    local head = require("kobold.ui.settings").buildHeader{
        w = W, title = _("Layout"), has_back = true, status_bar = self.status_bar,
    }
    ops[#ops + 1] = function(bb, ox, oy) head.widget:paintTo(bb, ox, oy) end
    local function hitRect(r, fn) hit(r.x, r.y, r.w, r.h, fn) end
    hitRect(head.back_rect, function() self:close() end)
    hitRect(head.close_rect, function() self:closeAll() end)
    hitRect(head.search_rect, function() self:search() end)
    local y = head.h + U(14)

    -- The drawing has the screen's own shape. Upright it goes between the pills and the numbers;
    -- on a horizontal screen it takes the left side and everything else goes to its right.
    -- cx, cw: the column of the pills, the numbers and the hint.
    local chosen_rows, chosen_cols, model = self:state()
    local has_cols = rangeOf(self.target, self.mode, "cols") ~= nil
    local any_auto = chosen_rows == nil or (has_cols and chosen_cols == nil)
    local cx, cw = margin, content_w
    local px, py, pw, ph
    if landscape then
        ph = max(U(110), H - y - U(16))
        pw = floor(ph * W / H)
        local most = floor(content_w * 0.4)
        if pw > most then
            pw = most
            ph = floor(pw * H / W)
        end
        px, py = margin, y
        cx = margin + pw + U(24)
        cw = W - margin - cx
    end

    -- Two grey pills of the same width: Home | Library and List | Grid, all of them icons (the
    -- ones of the navigation bar and of the view menu). What is chosen is a black pill inside its
    -- grey one.
    local ctrl_h, inset = U(46), U(4)
    local function segmented(sx, sw, items, selected, on_pick)
        pill(sx, y, sw, ctrl_h, C_PILL)
        local seg_w = (sw - 2 * inset) / #items
        for i, item in ipairs(items) do
            local x0 = sx + inset + (i - 1) * seg_w
            local on = (i == selected)
            local iy, ih = y + inset, ctrl_h - 2 * inset
            if on then pill(x0, iy, seg_w, ih, BLACK) end
            if item.icon then
                putIcon(item.icon, x0 + seg_w / 2, iy + ih / 2, U(22), on)
            else
                putCentered(text(item.label, KoboldWidgets.face(17), on and WHITE or BLACK,
                    on and BLACK or C_PILL, on), x0, iy, seg_w, ih)
            end
            hit(x0, y, seg_w, ctrl_h, function() on_pick(i) end)
        end
    end
    local ctrl_gap = U(10)
    -- Confirm sits right of them (upright only: sideways there is nothing to change); grey
    -- while there is nothing to confirm.
    local dirty = not landscape and self:changed()
    local ok_label, ok_w, ok_room = nil, 0, 0
    if not landscape then
        ok_label = text(_("Confirm"), KoboldWidgets.face(16), dirty and WHITE or C_TEXT2,
            dirty and BLACK or C_PILL_OFF, true)
        ok_w = ok_label:getSize().w + U(28)
        ok_room = ok_w + ctrl_gap
    end
    local ctrl_w = floor((cw - ok_room - ctrl_gap) / 2)
    segmented(cx, ctrl_w, { { icon = "home" }, { icon = "my-books" } },
        self.target == "home" and 1 or 2, function(i) self:pick(i == 1 and "home" or "library", nil) end)
    segmented(cx + ctrl_w + ctrl_gap, ctrl_w, { { icon = "list" }, { icon = "grid" } },
        self.mode == "list" and 1 or 2, function(i) self:pick(nil, i == 1 and "list" or "grid") end)
    if ok_label then
        local ok_x = cx + cw - ok_w
        pill(ok_x, y, ok_w, ctrl_h, dirty and BLACK or C_PILL_OFF)
        putCentered(ok_label, ok_x, y, ok_w, ctrl_h)
        if dirty then hit(ok_x, y, ok_w, ctrl_h, function() self:confirm() end) end
    end
    y = y + ctrl_h + U(16)

    -- A line that explains, and (upright) a row for each number.
    local function note(str)
        return track(TextBoxWidget:new{
            text = str, face = KoboldWidgets.secondaryFace(14), fgcolor = C_GREY,
            width = cw, alignment = "center",
        })
    end
    local hint, hint_h, row_h, row_gap
    if landscape then
        hint = note(_("In landscape the layout adjusts automatically. Rotate to portrait to change it."))
    else
        local hint_auto = note(_("Automatic fits this screen: the drawing shows what it comes to."))
        local hint_set = note(_("Home and the Library will lay out like this once you confirm."))
        hint = any_auto and hint_auto or hint_set
        hint_h = max(hint_auto:getSize().h, hint_set:getSize().h)
        row_h, row_gap = U(56), U(6)
        -- Room for both rows of numbers whether the page has columns or not, so that the drawing
        -- is always the same size, whatever is chosen below it: as big as what is left allows
        -- (it does not depend on Home or Library, List or Grid, or on the numbers).
        local avail = H - y - U(12) - hint_h - U(10) - (2 * row_h + row_gap) - U(30)
        ph = max(U(110), avail)
        pw = floor(ph * W / H)
        if pw > content_w then
            pw = content_w
            ph = floor(pw * H / W)
        end
        px, py = floor((W - pw) / 2), y
    end
    -- the icons of the navigation bar at the size they come to in the drawing; the open tab has
    -- its filled icon, as in nav.lua
    local frame = max(2, U(2))
    local isz = max(8, floor(U(26) * (pw - 2 * frame) / W + 0.5))
    local nav_icons = {
        { widget = track(OptionSheet.iconWidget(self.target == "home" and "home-filled" or "home", isz, BLACK)), size = isz },
        { widget = track(OptionSheet.iconWidget(self.target == "library" and "my-books-filled" or "my-books", isz, BLACK)), size = isz },
    }
    ops[#ops + 1] = function(bb, ox, oy)
        drawPreview(bb, ox + px, oy + py, pw, ph, model, nav_icons)
    end
    -- sideways there is nothing else: the note goes under the pills, beside the drawing
    if landscape then
        put(hint, cx, y + U(8))
        return
    end
    put(hint, cx, y + ph + U(12))
    y = y + ph + U(12) + hint_h + U(10)

    -- A number: its name on the left; on the right the Automatic pill and a grey pill with [-] the
    -- number [+]. With Automatic on the number is what the page comes to (in grey) and the grey
    -- pill is dimmed.
    local function stepper(sy, label, kind, chosen, shown)
        local lo, hi = unpack(rangeOf(self.target, self.mode, kind))
        local auto = (chosen == nil)
        local name = text(label, KoboldWidgets.face(17), BLACK, WHITE)
        put(name, cx, sy + (row_h - name:getSize().h) / 2)
        local ph2 = U(44)
        local py2 = sy + (row_h - ph2) / 2
        local sw = min(U(150), floor(cw * 0.42))
        local sx = cx + cw - sw
        pill(sx, py2, sw, ph2, auto and C_PILL_OFF or C_PILL)
        local btn_w = min(U(48), floor(sw / 3))
        -- (a number the screen has no room for shows what it does have, and cannot go up)
        local can_minus = (not auto) and min(chosen, shown) > lo
        local can_plus = (not auto) and chosen < hi and shown >= chosen
        putSign(false, sx + btn_w / 2, py2 + ph2 / 2, U(22), can_minus and BLACK or C_TEXT2)
        putSign(true, sx + sw - btn_w / 2, py2 + ph2 / 2, U(22), can_plus and BLACK or C_TEXT2)
        if can_minus then hit(sx - U(4), sy, btn_w + U(4), row_h, function() self:step(kind, -1, shown) end) end
        if can_plus then hit(sx + sw - btn_w, sy, btn_w + U(4), row_h, function() self:step(kind, 1, shown) end) end
        local value = text(tostring(shown), KoboldWidgets.face(20), auto and C_GREY or BLACK,
            auto and C_PILL_OFF or C_PILL, not auto)
        putCentered(value, sx + btn_w, py2, sw - 2 * btn_w, ph2)

        local auto_label = text(_("Automatic"), KoboldWidgets.face(15), auto and WHITE or BLACK,
            auto and BLACK or C_PILL, auto)
        local aw = auto_label:getSize().w + U(30)
        local ax = sx - U(10) - aw
        pill(ax, py2, aw, ph2, auto and BLACK or C_PILL)
        putCentered(auto_label, ax, py2, aw, ph2)
        hit(ax, sy, aw, row_h, function() self:setAutomatic(kind, not auto, shown) end)
    end
    stepper(y, _("Rows"), "rows", chosen_rows, model.rows)
    if has_cols then stepper(y + row_h + row_gap, _("Columns"), "cols", chosen_cols, model.cols) end
end

function Editor:paintTo(bb, x, y)
    -- Painted before the rotation event arrived: lay it out first.
    if not self.closed and KoboldMetrics.sizeChanged(self) then self:relayout() end
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, WHITE)
    for _i, op in ipairs(self.ops) do op(bb, x, y) end
end

function Editor:onTapEditor(_ev, ges)
    local pos = ges.pos
    for _i, h in ipairs(self.hits) do
        local r = h.rect
        if pos.x >= r.x and pos.x < r.x + r.w and pos.y >= r.y and pos.y < r.y + r.h then
            h.fn()
            return true
        end
    end
    return true
end

-- The screen turned while the editor was open: build it again for the new size.
function Editor:relayout()
    self.dimen.w, self.dimen.h = Screen:getWidth(), Screen:getHeight()
    self.status_bar = KoboldWidgets.sharedStatusBar(self)
    self:build()
end

function Editor:close()
    if self.closed then return true end
    self.closed = true
    self:freeWidgets()
    UIManager:close(self, "ui")
    return true
end

function Editor:onClose()
    return self:close()
end

-- The X: closes Settings too, as in its other submenus. Nothing is saved.
function Editor:closeAll()
    self:close()
    if self.parent then self.parent:onClose() end
end

-- The search button: back to Settings (nothing is saved), which does the search.
function Editor:search()
    local parent = self.parent
    self:close()
    if parent then parent:onShowMenuSearch() end
end

function Editor:onCloseWidget()
    self.closed = true
    self:freeWidgets()
end

local LayoutEditor = {}

function LayoutEditor.show(parent)
    local editor = Editor:new{ target = last.target, mode = last.mode, parent = parent }
    UIManager:show(editor, "ui")
    return editor
end

-- The page as the screens make it (see buildModel); the checks of this file use it.
LayoutEditor.model = buildModel

return LayoutEditor
