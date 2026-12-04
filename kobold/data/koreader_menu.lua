-- kobold/data/koreader_menu.lua — KiKome
-- KOReader's own menu (the one that comes down from the top edge: Settings,
-- Tools, Search, ...), read as a tree so an action can open any of its
-- submenus (see ui/koreader_menu.lua, which opens it) and so Settings can list
-- its tabs. Builds no widgets.
--
-- A menu is the tab list of KOReader's menu object (file browser: FileManagerMenu,
-- inside a book: ReaderMenu). A tab holds rows; a row with `sub_item_table` or
-- `sub_item_table_func` holds more rows: that is a submenu. KOReader gives the
-- tabs and the submenus of its own order files an `id`; that id is what is saved.
--
--   KoreaderMenu.fileBrowserMenu()      the file browser's menu object now, or nil
--   KoreaderMenu.menusFor(ui)           the menu objects to look in: ui.menu inside a
--                                       book, else the file browser's
--   KoreaderMenu.roots(menus)           the tabs: { { id, title, icon, item }, ... }
--   KoreaderMenu.staticRoots()          the tabs of the file browser's menu by name only
--                                       (for when it does not exist yet)
--   KoreaderMenu.submenus(item)         the submenus inside a tab or a submenu:
--                                       { { id, title, item }, ... }
--   KoreaderMenu.hasSubmenus(item)      whether it has any
--   KoreaderMenu.leaves(item)           the settings inside a tab or a submenu that can be
--                                       run on their own (a switch, a choice, an action):
--                                       { { id, text, title, row }, ... }. Only the ones that
--                                       can be found again: with an id, or a name that never
--                                       changes. The spec of one is { id =, text =, title = }.
--   KoreaderMenu.hasEntries(item)       whether it has submenus or settings
--   KoreaderMenu.findRow(item, spec)    the row of that setting inside `item`, or nil
--   KoreaderMenu.resolveRow(path, spec, menus)   row, parent, tab, menu
--   KoreaderMenu.checked(row)           true/false when the row is a switch or a choice, else nil
--   KoreaderMenu.loadedMenus()          the menu objects that exist now (file browser, book)
--   KoreaderMenu.readerMenu()           the menu of the book that is open (or parked), or nil
--   KoreaderMenu.runRow(row, host)      runs the setting, `host` being the TouchMenu it is told
--                                       about; false when it could not
--   KoreaderMenu.canHold(row)           whether holding the row in KOReader's menu does something
--                                       (set it as the default, show its help)
--   KoreaderMenu.holdRow(row, host)     does it: the row's hold callback, else shows its help text
--   KoreaderMenu.find(path, menus)      item, tab, menu of the submenu at `path`
--                                       (ids, tab first), or nil when it is gone
--   KoreaderMenu.rows(item, owner)      the rows that open when `item` is tapped
--   KoreaderMenu.title(item)            the name of a tab or a row
--   KoreaderMenu.forget()               drop what submenus() remembers
--
-- (The way of walking the menu follows what Zenos does for its KOReader menu
-- buttons: only rows with an id can be found again, so only those are offered.)

local _ = require("kobold.i18n")

local KoreaderMenu = {}

-- The tabs KOReader gives an id but no name (the icon is all they have).
local ROOT_TITLES = {
    filemanager_settings = _("File browser"),
    main                 = _("Main menu"),
    navi                 = _("Navigation"),
    search               = _("Search"),
    setting              = _("Settings"),
    tools                = _("Tools"),
    typeset              = _("Typesetting"),
}

-- Names of the tabs of the file browser's menu, in KOReader's order, for the
-- moment there is no menu to read them from (a book is parked under KiKome).
local FM_ROOTS = { "filemanager_settings", "setting", "tools", "search", "main" }

local ROOT_ICONS = {
    filemanager_settings = "square-library",
    setting = "settings-2", tools = "tool-case", search = "search",
    navi = "book-marked", typeset = "type", main = "more",
}

-- KiKome's own tab (the Action center) and tabs that only switch app, with no rows.
local OWN_TAB = "kikome_center"

local function trim(text)
    if type(text) ~= "string" then return nil end
    return (text:gsub("^%s+", ""):gsub("%s+$", ""))
end

-- A stand-in for the TouchMenu while the rows are only being read.
local STUB = {
    closeMenu = function() end,
    onClose = function() end,
    updateItems = function() end,
    handleEvent = function() return false end,
}

function KoreaderMenu.title(item)
    if type(item) ~= "table" then return nil end
    if type(item.text_func) == "function" then
        local ok, t = pcall(item.text_func)
        t = ok and trim(t) or nil
        if t and t ~= "" then return t end
    end
    local t = trim(item.text)
    if t and t ~= "" then return t end
    if ROOT_TITLES[item.id] then return ROOT_TITLES[item.id] end
    local id = type(item.id) == "string" and item.id or ""
    return (id:gsub("_", " "):gsub("^%l", string.upper))
end

-- ── The menu objects ───────────────────────────────────────────────────────
function KoreaderMenu.fileBrowserMenu()
    local FM = package.loaded["apps/filemanager/filemanager"]
    local fm = type(FM) == "table" and FM.instance or nil
    return fm and fm.menu or nil
end

function KoreaderMenu.menusFor(ui)
    if type(ui) == "table" and type(ui.menu) == "table" then return { ui.menu } end
    local menu = KoreaderMenu.fileBrowserMenu()
    return menu and { menu } or {}
end

-- The menu of the book that is open (or parked under KiKome), or nil.
function KoreaderMenu.readerMenu()
    local RU = package.loaded["apps/reader/readerui"]
    local reader = type(RU) == "table" and RU.instance or nil
    return reader and reader.menu or nil
end

-- Every menu object that exists now: the file browser's and the book's.
function KoreaderMenu.loadedMenus()
    local out = {}
    local fm, reader = KoreaderMenu.fileBrowserMenu(), KoreaderMenu.readerMenu()
    if fm then out[#out + 1] = fm end
    if reader then out[#out + 1] = reader end
    return out
end

-- The tabs of a menu object, with the ones KiKome's "Hide KOReader menu" took out
-- (kept in menu._kikome_hidden) put back.
local function tabsOf(menu)
    if type(menu) ~= "table" then return {} end
    if type(menu.tab_item_table) ~= "table" and type(menu.setUpdateItemTable) == "function" then
        pcall(menu.setUpdateItemTable, menu)
    end
    local tabs = menu.tab_item_table
    if type(tabs) ~= "table" then return {} end
    local out, seen = {}, {}
    for _i, tab in ipairs(tabs) do
        out[#out + 1] = tab
        seen[tab] = true
    end
    if type(menu._kikome_hidden) == "table" then
        for _i, tab in ipairs(menu._kikome_hidden) do
            if not seen[tab] then out[#out + 1] = tab end
        end
    end
    return out
end

-- ── Rows ───────────────────────────────────────────────────────────────────
-- Whether a row opens more rows (without building them).
local function hasChildren(row)
    return type(row) == "table"
        and (type(row.sub_item_table) == "table" or type(row.sub_item_table_func) == "function")
end

-- Whether a row opens more rows (exposed for the pages that draw them).
KoreaderMenu.hasChildren = hasChildren

-- The rows inside a tab or a row: its list, or what its function gives. `host` is
-- what the function is told is the TouchMenu.
local function childrenOf(item, host)
    if type(item) ~= "table" then return nil end
    if type(item.sub_item_table) == "table" then return item.sub_item_table end
    if type(item.sub_item_table_func) == "function" then
        local ok, list = pcall(item.sub_item_table_func, host or STUB)
        if ok and type(list) == "table" then return list end
        return nil
    end
    if #item > 0 then return item end   -- a tab: its rows are the tab itself
    return nil
end

-- What to open for `item`: its rows, or nil. `owner` is the TouchMenu that shows them.
function KoreaderMenu.rows(item, owner)
    return childrenOf(item, owner)
end

local function hasId(row)
    return type(row.id) == "string" and row.id ~= ""
end

local cache = setmetatable({}, { __mode = "k" })

local leafCache  -- (defined below, with the settings)
function KoreaderMenu.forget()
    cache = setmetatable({}, { __mode = "k" })
    if leafCache then leafCache = setmetatable({}, { __mode = "k" }) end
end

-- What identifies a submenu inside its parent, so it can be found again: its id; else,
-- when it has a name that never changes, "~" and the name; else its position, "#3".
-- (Only ids are KOReader's own: the other two are KiKome's, for the many submenus
-- KOReader leaves without one.)
local function fixedName(row)
    if type(row.text_func) == "function" then return nil end
    local t = trim(row.text)
    return (t and t ~= "") and t or nil
end

local function rowKey(row, index)
    if hasId(row) then return row.id end
    local name = fixedName(row)
    if name then return "~" .. name end
    return "#" .. index
end

-- The submenus inside `item`, as the menu has them: { id = <its key>, title, item }.
function KoreaderMenu.submenus(item)
    if type(item) ~= "table" then return {} end
    if cache[item] then return cache[item] end
    local out = {}
    for i, row in ipairs(childrenOf(item) or {}) do
        if type(row) == "table" and hasChildren(row) then
            local title = KoreaderMenu.title(row)
            if title and title ~= "" then
                out[#out + 1] = { id = rowKey(row, i), title = title, item = row }
            end
        end
    end
    cache[item] = out
    return out
end

function KoreaderMenu.hasSubmenus(item)
    return #KoreaderMenu.submenus(item) > 0
end

-- ── Settings (rows that do something when tapped) ─────────────────────────
local function runnable(row)
    return type(row) == "table" and not hasChildren(row)
        and (type(row.callback) == "function" or type(row.callback_func) == "function"
            or row.tap_input ~= nil or type(row.tap_input_func) == "function")
end

-- Whether tapping a row does something (exposed for the pages that draw them).
KoreaderMenu.isRunnable = runnable

-- The name a row keeps: none when it is made by a function (it shows a value that
-- changes, so it could not be found again by it).
local function fixedText(row)
    if type(row.text_func) == "function" then return nil end
    local t = trim(row.text)
    return (t and t ~= "") and t or nil
end

-- The settings directly inside `item`; with `flatten` also the ones inside its rows that
-- have no id (how older saved actions found them).
local function collectLeaves(item, flatten)
    local out, seen = {}, {}
    local function walk(list, depth)
        for _i, row in ipairs(list) do
            if type(row) == "table" then
                if runnable(row) then
                    local title = KoreaderMenu.title(row)
                    local text = fixedText(row)
                    if title and title ~= "" and (hasId(row) or text) then
                        out[#out + 1] = {
                            id = hasId(row) and row.id or nil,
                            text = (not hasId(row)) and text or nil,
                            title = title, row = row,
                        }
                    end
                elseif flatten and not hasId(row) and hasChildren(row) and depth < 3 then
                    local inner = childrenOf(row)
                    if inner and not seen[inner] then
                        seen[inner] = true
                        walk(inner, depth + 1)
                    end
                end
            end
        end
    end
    walk(childrenOf(item) or {}, 0)
    return out
end

leafCache = setmetatable({}, { __mode = "k" })

function KoreaderMenu.leaves(item)
    if type(item) ~= "table" then return {} end
    if not leafCache[item] then leafCache[item] = collectLeaves(item) end
    return leafCache[item]
end

function KoreaderMenu.hasEntries(item)
    return #KoreaderMenu.submenus(item) > 0 or #KoreaderMenu.leaves(item) > 0
end

function KoreaderMenu.findRow(item, spec)
    if type(spec) ~= "table" then return nil end
    for _pass = 1, 2 do
        for _i, leaf in ipairs(collectLeaves(item, _pass == 2)) do
            if (spec.id and leaf.id == spec.id) or (not spec.id and spec.text and leaf.text == spec.text) then
                return leaf.row
            end
        end
    end
    return nil
end

function KoreaderMenu.checked(row)
    if type(row) ~= "table" then return nil end
    if type(row.checked_func) == "function" then
        local ok, value = pcall(row.checked_func)
        if ok then return value and true or false end
        return nil
    end
    if type(row.checked) == "boolean" then return row.checked end
    return nil
end

-- A row that asks for a text or a number (KOReader's `tap_input` / `hold_input`): its
-- input window, shown as KOReader's menu does. `host` is told when it closes.
local function showInput(input, host)
    local InputContainer = require("ui/widget/container/inputcontainer")
    local proxy = {
        closeInputDialog = function(self)
            require("ui/uimanager"):close(self.input_dialog)
            if host and type(host.updateItems) == "function" then host:updateItems() end
        end,
    }
    InputContainer.onInput(proxy, input)
end

-- Runs the setting a row stands for, as a tap on it in KOReader's menu would.
function KoreaderMenu.runRow(row, host)
    if type(row) ~= "table" then return false end
    if row.enabled == false then return false end
    if type(row.enabled_func) == "function" then
        local ok, enabled = pcall(row.enabled_func)
        if ok and not enabled then return false end
    end
    local input = row.tap_input
    if type(row.tap_input_func) == "function" then
        local ok, got = pcall(row.tap_input_func)
        if ok then input = got end
    end
    if type(input) == "table" then
        local ok, err = pcall(showInput, input, host or STUB)
        if not ok then
            require("logger").warn("KiKome: KOReader input failed:", tostring(err))
            return false
        end
        return true
    end
    local callback = row.callback
    if type(row.callback_func) == "function" then
        local ok, f = pcall(row.callback_func)
        if ok and type(f) == "function" then callback = f end
    end
    if type(callback) ~= "function" then return false end
    local ok, err = pcall(callback, host or STUB)
    if not ok then
        require("logger").warn("KiKome: KOReader setting failed:", tostring(err))
        return false
    end
    return true
end

-- Holding a row in KOReader's menu: its hold callback (the star, "set as default"),
-- or else a message with its help text.
local function helpText(row, host)
    local help = row.help_text
    if type(row.help_text_func) == "function" then
        local ok, got = pcall(row.help_text_func, host or STUB)
        if ok then help = got end
    end
    return type(help) == "string" and help ~= "" and help or nil
end

function KoreaderMenu.canHold(row)
    if type(row) ~= "table" then return false end
    return type(row.hold_callback) == "function" or type(row.hold_callback_func) == "function"
        or row.hold_input ~= nil or type(row.hold_input_func) == "function"
        or helpText(row) ~= nil
end

function KoreaderMenu.holdRow(row, host)
    if type(row) ~= "table" then return false end
    local input = row.hold_input
    if type(row.hold_input_func) == "function" then
        local ok, got = pcall(row.hold_input_func)
        if ok then input = got end
    end
    if type(input) == "table" then
        return pcall(showInput, input, host or STUB)
    end
    local callback = row.hold_callback
    if type(row.hold_callback_func) == "function" then
        local ok, f = pcall(row.hold_callback_func)
        if ok and type(f) == "function" then callback = f end
    end
    if type(callback) == "function" then
        local ok, err = pcall(callback, host or STUB, row)
        if not ok then
            require("logger").warn("KiKome: KOReader hold failed:", tostring(err))
            return false
        end
        return true
    end
    local help = helpText(row, host)
    if help then
        local ok = pcall(function()
            local InfoMessage = require("ui/widget/infomessage")
            require("ui/uimanager"):show(InfoMessage:new{ text = help })
        end)
        return ok
    end
    return false
end

-- ── Tabs ───────────────────────────────────────────────────────────────────
function KoreaderMenu.roots(menus)
    local out, seen = {}, {}
    for _i, menu in ipairs(menus or {}) do
        for _j, tab in ipairs(tabsOf(menu)) do
            local id = tab.id
            if type(id) == "string" and id ~= "" and id ~= OWN_TAB and not tab.kikome_panel
                and not seen[id] and (hasChildren(tab) or #tab > 0) then
                seen[id] = true
                out[#out + 1] = {
                    id = id, title = KoreaderMenu.title(tab) or id,
                    icon = ROOT_ICONS[id] or "package", item = tab,
                }
            end
        end
    end
    return out
end

function KoreaderMenu.staticRoots()
    local out = {}
    for _i, id in ipairs(FM_ROOTS) do
        out[#out + 1] = { id = id, title = ROOT_TITLES[id], icon = ROOT_ICONS[id] or "package" }
    end
    return out
end

-- ── Finding a submenu again ────────────────────────────────────────────────
-- The submenu with key `key` inside `item` (see rowKey): among its rows, else (how older
-- saved actions found them) inside the rows that have no id.
local function descend(item, key)
    local list = childrenOf(item)
    if not list then return nil end
    for i, row in ipairs(list) do
        if type(row) == "table" and hasChildren(row) and rowKey(row, i) == key then return row end
    end
    local seen = {}
    local function search(rows, depth)
        for _i, row in ipairs(rows) do
            if type(row) == "table" and row.id == key then return row end
        end
        if depth >= 3 then return nil end
        for _i, row in ipairs(rows) do
            if type(row) == "table" and not hasId(row) and hasChildren(row) then
                local inner = childrenOf(row)
                if inner and not seen[inner] then
                    seen[inner] = true
                    local found = search(inner, depth + 1)
                    if found then return found end
                end
            end
        end
    end
    return search(list, 0)
end

-- `path`: the keys from the tab down to the submenu (ids, mostly). Looks in each menu in turn
-- (inside a book the reader's, else the file browser's).
function KoreaderMenu.find(path, menus)
    if type(path) ~= "table" or #path == 0 then return nil end
    for _i, menu in ipairs(menus or {}) do
        local tab
        for _j, t in ipairs(tabsOf(menu)) do
            if t.id == path[1] then tab = t break end
        end
        if tab then
            local item = tab
            for k = 2, #path do
                item = item and descend(item, path[k]) or nil
                if not item then break end
            end
            if item and (hasChildren(item) or #item > 0) then return item, tab, menu end
        end
    end
    return nil
end

-- The row of a setting: the submenu at `path`, then the row inside it.
function KoreaderMenu.resolveRow(path, spec, menus)
    local item, tab, menu = KoreaderMenu.find(path, menus)
    if not item then return nil end
    local row = KoreaderMenu.findRow(item, spec)
    if not row then return nil end
    return row, item, tab, menu
end

return KoreaderMenu
