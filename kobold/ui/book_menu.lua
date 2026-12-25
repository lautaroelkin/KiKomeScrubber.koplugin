-- kobold/ui/book_menu.lua — Kobold
-- The menu of Kobold, in the style of Google Play Books: a white sheet that
-- rises from the bottom edge, with a small grey pill (the handle) on top, over
-- a darkened screen. Everything that used to open as a small box opens here:
--
--   * a book (hold it anywhere: Home, Files, a collection, the other tabs of
--     the Library, or its "..." in My Books): a header with its cover, title and
--     "Author · FORMAT" (tapping it reads the book; it takes the place of the old
--     "Read now" row), then always the same four rows: View Details, View
--     Annotations, Collection (the picker of Edit's Collections row: it adds the
--     book to collections and takes it out of them) and Edit, and after them
--     Select where the book can be selected;
--   * a folder or a collection (hold it): a header with the folder / collection
--     tile, its name and how many items / books it holds (tapping it opens it;
--     it takes the place of the old bold row with the icon), then the rows;
--   * the More buttons and the selection menus: only the rows, no header.
--
-- Each row is an svg icon and a text, exactly the entries (and icons) the
-- callers always passed. The screen behind gets the dithering of kobold/ui/dim.
-- Tapping outside the sheet, on its
-- handle, swiping it down or the Back key closes it.
--
-- opts = { file, screen, on_change, koreader, on_remove, on_select,
--          on_add_to_collection, items, header }
--   items   a list of { text, icon, action = function, bold? } that replaces the
--           book rows. A first item with `bold` is the title of a folder / a
--           collection: it becomes the header (its text, icon and action).
--   header  optional, how that header looks: { kind = "folder", path = dir } or
--           { kind = "collection", file = <first book>, count = <n books> }.
--           A folder's `file` (optional) is the cover to show instead of its tile.
--   anchor / align / side are still accepted (the callers pass them) but a sheet
--   has no anchor: it always sits at the bottom.

local Blitbuffer      = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device          = require("device")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local GestureRange    = require("ui/gesturerange")
local InputContainer  = require("ui/widget/container/inputcontainer")
local TextWidget      = require("ui/widget/textwidget")
local UIManager       = require("ui/uimanager")
local lfs             = require("libs/libkoreader-lfs")
local _               = require("kobold.i18n")
local OptionSheet     = require("kobold.ui.option_sheet")
local KoboldMeta      = require("kobold.meta")
local KoboldWidgets   = require("kobold.ui.widgets")
local Refresh         = require("kobold.ui.refresh")
local Rounded         = require("kobold.ui.rounded")
local FolderCard      = require("kobold.ui.folder_card")
local Dim             = require("kobold.ui.dim")

local Screen = Device.screen
local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local C_HANDLE    = Blitbuffer.Color8(0x88)   -- the pill on top of the sheet
local C_RULE      = Blitbuffer.Color8(0xBB)   -- thin rule under the header
local C_SECONDARY = Blitbuffer.Color8(0x55)   -- subtitle of the header
local C_TILE      = Blitbuffer.Color8(0xDD)   -- folder / collection tile
local C_PRESS     = Blitbuffer.Color8(0xE0)   -- a row while it is pressed
-- How long a pressed row stays grey before what it does happens.
local PRESS_S = 0.15

local function U(n) return Screen:scaleBySize(n) end

local KoboldBookMenu = InputContainer:extend{
    modal = true,
    name = "kobold_book_menu",
    file = nil,
    screen = nil,   -- the Kobold screen it opened from
    on_change = nil, -- runs after the KOReader menu changed something
    koreader = false, -- no longer needed: every book menu has the Edit row (kept so callers can still pass it)
    on_remove = nil, -- not used any more (the Collection row takes a book out of a collection); callers may still pass it
    on_select = nil, -- Files tab: adds "Select" and runs this when tapped
    on_add_to_collection = nil, -- not used any more (the Collection row does it); callers may still pass it
    items = nil,     -- a list of { text, icon, action = function, bold? } that replaces the book rows
    header = nil,    -- how the header of a folder / collection looks (see the top of this file)
}

-- The first icon of `names` (a name or a list of names) whose svg exists in
-- the plugin's icons folder, so a missing file never shows as a stray glyph.
local function pickIcon(names)
    if type(names) ~= "table" then return names end
    for _i, name in ipairs(names) do
        local path = KoboldMeta.icon(name .. ".svg")
        if path and lfs.attributes(path, "mode") == "file" then return name end
    end
    return names[#names]
end

-- Title, author and format of a book, for its header.
local function bookText(file)
    local title, author
    local ok, BookInfo = pcall(require, "kobold.data.bookinfo")
    if ok and BookInfo then
        local ok_get, info = pcall(BookInfo.get, file)
        if ok_get and type(info) == "table" then
            if type(info.title) == "string" and info.title ~= "" then title = info.title end
            if type(info.authors) == "string" and info.authors ~= "" then
                local names = {}
                for name in info.authors:gmatch("[^\n]+") do
                    name = name:match("^%s*(.-)%s*$")
                    if name ~= "" then names[#names + 1] = name end
                end
                if #names > 0 then author = table.concat(names, ", ") end
            end
        end
    end
    if not title then
        title = (file:match("([^/]+)%.[^%.]+$") or file):gsub("[_]+", " "):gsub("%s+", " ")
    end
    local ext = (file:match("%.([^%./]+)$") or ""):upper()
    return title, author, ext
end

-- How many things a folder holds (the .sdr folders of the books do not count).
local function folderCount(path)
    local count = 0
    local ok, iter, state = pcall(lfs.dir, path)
    if ok then
        for name in iter, state do
            if name:sub(1, 1) ~= "." and not name:match("%.sdr$") then count = count + 1 end
        end
    end
    return count
end

local function itemsText(count)
    return count == 1 and _("1 item") or string.format(_("%d items"), count)
end

local function booksText(n)
    if n == 1 then return _("1 book") end
    return n .. _(" books")
end

-- Fills a rectangle with its top corners of radius rt and its bottom corners
-- of radius rb (0: square).
local function fillRounded(bb, x, y, w, h, color, rt, rb)
    local limit = math.floor(math.min(w, h) / 2)
    rt = math.max(0, math.min(rt, limit))
    rb = math.max(0, math.min(rb, limit))
    if h - rt - rb > 0 then bb:paintRect(x, y + rt, w, h - rt - rb, color) end
    if rt > 0 then bb:paintRoundedRect(x, y, w, 2 * rt, color, rt) end
    if rb > 0 then bb:paintRoundedRect(x, y + h - 2 * rb, w, 2 * rb, color, rb) end
end

-- The rows (and the header) of this menu: { header, rows }. `header` is nil
-- for a plain menu; a row is { text, icon, action }.
function KoboldBookMenu:collect()
    local header = nil
    if self.header then
        header = {}
        for k, v in pairs(self.header) do header[k] = v end
    end
    local rows = {}
    if self.items then
        for i, item in ipairs(self.items) do rows[i] = item end
        -- A bold first row is the name of a folder / a collection: it is the header now.
        if rows[1] and rows[1].bold then
            local first = table.remove(rows, 1)
            header = header or { kind = "plain" }
            header.kind = header.kind or "plain"
            header.title = header.title or first.text
            header.icon = header.icon or first.icon
            header.action = header.action or first.action
        end
    else
        -- A book: the header (cover, title, author) reads it, so no "Read now" row.
        header = { kind = "book", file = self.file, action = "read" }
        rows[#rows + 1] = { text = _("View Details"), action = "details", icon = "notepad-text" }
        rows[#rows + 1] = { text = _("View Annotations"), action = "annotations", icon = { "bookmark", "notepad-text" } }
        rows[#rows + 1] = { text = _("Collection"), action = "collections", icon = "book-marked" }
        rows[#rows + 1] = { text = _("Edit"), action = "edit", icon = "pencil" }
        -- what depends on where the book is: Select (Files, a collection, Uncollected)
        if self.on_select then
            rows[#rows + 1] = { text = _("Select"), action = "select", icon = { "crop", "square-dot" } }
        end
    end
    return header, rows
end

-- The picture at the left of the header: a cover, or for a folder / a collection
-- the card of the Library's list (see folder_card.lua).
function KoboldBookMenu:headerThumb(header, w, h)
    local function tile(radius, icon)
        return FrameContainer:new{
            width = w, height = h,
            bordersize = 0, margin = 0, padding = 0,
            radius = radius,
            background = C_TILE,
            CenterContainer:new{ dimen = Geom:new{ w = w, h = h }, icon },
        }
    end
    local icon_size = math.floor(math.min(w, h) * 0.45)
    if header.kind == "book" then
        return Rounded.cover(header.file, w, h, { no_select = true })
    elseif header.kind == "folder" then
        -- the card of the Library's list: the folder icon in its header and the
        -- first book's cover (grey when there is none)
        return FolderCard.build(header.title or "", header.path and folderCount(header.path) or 0,
            header.file, w, h, { compact = true })
    elseif header.kind == "collection" then
        return FolderCard.build(header.title or "", header.count or 0, header.file, w, h,
            { icon = "book-marked", compact = true })
    end
    return tile(Rounded.enabled() and U(10) or 0,
        OptionSheet.iconWidget(pickIcon(header.icon or "book-marked"), icon_size, BLACK))
end

function KoboldBookMenu:release()
    for _i, w in ipairs(self.widgets or {}) do
        if w.free then pcall(w.free, w) end
    end
    self.widgets = {}
end

function KoboldBookMenu:build()
    self:release()
    self.widgets = {}
    local function keep(w) self.widgets[#self.widgets + 1] = w; return w end

    local W, H = Screen:getWidth(), Screen:getHeight()
    local side = U(24)
    local radius = U(24)                  -- top corners of the sheet
    local handle_w, handle_h = U(40), U(5)
    local icon_size, icon_gap = U(21), U(20)
    local row_h = U(52)
    local thumb_w, thumb_h = U(56), U(84)
    local rule_h = math.max(1, U(1))

    local header, rows = self:collect()
    self.radius = radius

    -- Header: picture, then the title and the subtitle, top aligned.
    local hd
    if header then
        hd = { action = header.action }
        local title, subtitle
        if header.kind == "book" then
            local t, author, ext = bookText(header.file)
            title = t
            subtitle = author and (author .. " · " .. ext) or ext
        elseif header.kind == "folder" then
            title = header.title
            subtitle = header.path and itemsText(folderCount(header.path)) or nil
        elseif header.kind == "collection" then
            title = header.title
            subtitle = header.count and booksText(header.count) or nil
        else
            title = header.title
        end
        hd.thumb = keep(self:headerThumb(header, thumb_w, thumb_h))
        local ts = hd.thumb:getSize()
        hd.thumb_w, hd.thumb_h = ts.w, ts.h
        local navigates = header.kind == "folder" or header.kind == "collection"
        if navigates then
            hd.chevron = keep(OptionSheet.iconWidget("chevron-right", U(20), BLACK))
        end
        local text_x = side + hd.thumb_w + U(16)
        local text_w = W - text_x - side - (navigates and (U(20) + U(12)) or 0)
        hd.text_x = text_x
        hd.title = keep(TextWidget:new{
            text = title or "", face = KoboldWidgets.face(18), bold = true, max_width = text_w,
        })
        if subtitle and subtitle ~= "" then
            hd.subtitle = keep(TextWidget:new{
                text = subtitle, face = KoboldWidgets.secondaryFace(14),
                fgcolor = C_SECONDARY, max_width = text_w,
            })
        end
        hd.h = math.max(thumb_h, hd.thumb_h)
    end

    -- The rows: an icon and a text, as the old menu had.
    local text_x = side + icon_size + icon_gap
    local list = {}
    for i, item in ipairs(rows) do
        list[i] = {
            action = item.action,
            icon = keep(OptionSheet.iconWidget(pickIcon(item.icon), icon_size, BLACK)),
            text = keep(TextWidget:new{
                text = item.text, face = KoboldWidgets.face(18),
                max_width = W - text_x - side,
            }),
        }
    end

    -- Vertical layout, from the top of the sheet.
    local y = U(10)
    self.handle_y = y
    y = y + handle_h + (hd and U(16) or U(6))
    if hd then
        hd.y = y
        y = y + hd.h + U(16)
        self.rule_y = y
        y = y + rule_h + U(6)
    end
    local rows_y = y
    local bottom_pad = U(18)
    local sheet_h = rows_y + #list * row_h + bottom_pad
    -- A long menu never covers more than 90% of the screen: rows get tighter.
    local max_h = math.floor(H * 0.9)
    if sheet_h > max_h and #list > 0 then
        row_h = math.max(U(40), math.floor((max_h - rows_y - bottom_pad) / #list))
        sheet_h = rows_y + #list * row_h + bottom_pad
    end

    self.sheet_h = sheet_h
    self.top = H - sheet_h
    self.hd, self.list = hd, list
    self.row_h, self.rows_y = row_h, rows_y
    self.side, self.icon_size, self.text_x = side, icon_size, text_x
    self.handle_w, self.handle_h, self.rule_h = handle_w, handle_h, rule_h
    self.row_rects = {}
    for i, r in ipairs(list) do
        self.row_rects[i] = Geom:new{ x = 0, y = self.top + rows_y + (i - 1) * row_h, w = W, h = row_h }
    end
    if hd then
        -- the whole header band is tappable
        self.header_rect = Geom:new{ x = 0, y = self.top + hd.y - U(8), w = W, h = hd.h + U(16) }
    else
        self.header_rect = nil
    end
end

function KoboldBookMenu:init()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }

    self:build()
    if Device:hasKeys() then
        self.key_events = { Close = { { Device.input.group.Back } } }
    end
    if Device:isTouchDevice() then
        self.ges_events = {
            TapMenu   = { GestureRange:new{ ges = "tap",   range = self.dimen } },
            SwipeMenu = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        }
    end
end

function KoboldBookMenu:paintTo(bb, x, y)
    Dim.paint(bb, x, y, self.dimen.w, self.dimen.h)
    local W = self.dimen.w
    local top = y + self.top
    fillRounded(bb, x, top, W, self.sheet_h, WHITE, self.radius, 0)

    -- the handle
    bb:paintRoundedRect(x + math.floor((W - self.handle_w) / 2), top + self.handle_y,
        self.handle_w, self.handle_h, C_HANDLE, math.floor(self.handle_h / 2))

    local hd = self.hd
    -- the row (or the header) being pressed: a soft grey band behind it
    local pressed = self.pressing
    if pressed then
        local m = U(8)
        bb:paintRoundedRect(x + pressed.x + m, y + pressed.y + U(2), pressed.w - 2 * m, pressed.h - U(4), C_PRESS, U(12))
    end
    if hd then
        local hy = top + hd.y
        hd.thumb:paintTo(bb, x + self.side, hy)
        hd.title:paintTo(bb, x + hd.text_x, hy + U(2))
        if hd.subtitle then
            hd.subtitle:paintTo(bb, x + hd.text_x, hy + U(2) + hd.title:getSize().h + U(4))
        end
        if hd.chevron then
            local cs = hd.chevron:getSize()
            hd.chevron:paintTo(bb, x + W - self.side - cs.w + U(4), hy + math.floor((hd.thumb_h - cs.h) / 2))
        end
        bb:paintRect(x + self.side, top + self.rule_y, W - 2 * self.side, self.rule_h, C_RULE)
    end

    for i, r in ipairs(self.list) do
        local ry = top + self.rows_y + (i - 1) * self.row_h
        local isz = r.icon:getSize()
        r.icon:paintTo(bb, x + self.side + math.floor((self.icon_size - isz.w) / 2),
            ry + math.floor((self.row_h - isz.h) / 2))
        r.text:paintTo(bb, x + self.text_x, ry + math.floor((self.row_h - r.text:getSize().h) / 2))
    end
end

local function inside(rect, pos)
    return pos.x >= rect.x and pos.x < rect.x + rect.w and pos.y >= rect.y and pos.y < rect.y + rect.h
end

function KoboldBookMenu:onTapMenu(_, ges)
    local pos = ges.pos
    -- Outside the sheet or on its handle: just close.
    if pos.y < self.top + U(22) then return self:onClose() end
    if self.pressing then return true end   -- a row is already pressed: wait for it
    if self.header_rect and self.hd and self.hd.action and inside(self.header_rect, pos) then
        local action = self.hd.action
        self:pressThen(self.header_rect, function()
            self:onClose()
            UIManager:nextTick(function() self:run(action) end)
        end)
        return true
    end
    for i, rect in ipairs(self.row_rects) do
        if inside(rect, pos) then
            local action = self.list[i].action
            self:pressThen(rect, function()
                self:onClose()
                UIManager:nextTick(function() self:run(action) end)
            end)
            return true
        end
    end
    -- On the sheet but on nothing: stay open.
    return true
end

-- The row paints grey for a moment (the panel gets it first), and then `fn` runs.
function KoboldBookMenu:pressThen(rect, fn)
    self.pressing = rect
    UIManager:setDirty(self, "ui", rect)
    UIManager:forceRePaint()
    UIManager:scheduleIn(PRESS_S, function()
        if self.dismissed then return end   -- closed (Back, swipe) while the row was grey
        fn()
    end)
end

function KoboldBookMenu:onSwipeMenu(_, ges)
    if ges.direction == "south" then return self:onClose() end
    return true
end

function KoboldBookMenu:run(action)
    if type(action) == "function" then
        action()
    elseif action == "read" then
        require("kobold.ui.reader").open(self.screen, self.file)
    elseif action == "details" then
        -- Outside the Library tab the details page has no "..." to KOReader's menu either.
        require("kobold.ui.book_details").show(self.file, self.screen, self.on_change, not self.koreader)
    elseif action == "select" then
        if self.on_select then self.on_select() end
    elseif action == "remove" then
        if self.on_remove then self.on_remove() end
    elseif action == "add_collection" then
        if self.on_add_to_collection then self.on_add_to_collection() end
    elseif action == "annotations" then
        -- Straight to the list of annotations of the details page (the bookmark).
        require("kobold.ui.book_details").show(self.file, self.screen, self.on_change, false, "annotations")
    elseif action == "collections" then
        -- The picker of the Collections row of Edit, on its own (no details page behind it).
        require("kobold.ui.book_details").pickCollections(self.file, self.on_change)
    elseif action == "edit" then
        -- Straight to the Edit screen of the details page (the pencil).
        require("kobold.ui.book_details").show(self.file, self.screen, self.on_change, false, "edit")
    end
end

function KoboldBookMenu:onClose()
    UIManager:close(self)
    return true
end

function KoboldBookMenu:onShow()
    -- The whole screen changes (it gets darker), so the whole screen is refreshed.
    UIManager:setDirty(self, "ui", self.dimen)
    -- Once more when the panel is free, in case this first update is lost.
    Refresh.settle(self, function() return self.dimen end)
    return true
end

function KoboldBookMenu:onCloseWidget()
    self.dismissed = true
    self.pressing = nil
    self:release()
    -- Everything below is drawn again, without the dithering.
    UIManager:setDirty(nil, "ui", self.dimen)
end

-- Opens the menu. See the top of this file for opts. With `items` it is a plain
-- menu of the given rows (the Library's More and selection menus), not a
-- book's. (`koreader` is not needed any more: a book's menu always has Edit.)
function KoboldBookMenu.show(opts)
    local menu = KoboldBookMenu:new(opts)
    UIManager:show(menu, "ui", menu.dimen)
end

return KoboldBookMenu
