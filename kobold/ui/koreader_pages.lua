-- kobold/ui/koreader_pages.lua — KiKome
-- KOReader's own menus drawn as pages of KiKome's Settings (Settings > KOReader
-- Settings), so all of KOReader's settings can be read and changed without leaving
-- the window: a submenu is a page, a switch is a switch, a choice is a check, and what
-- opens a dialog (a number, a text) opens it above the window, as in KOReader.
--
-- The rows are KOReader's own, read live every time a page is drawn (a switch shows
-- what it is now), and tapping one does what a tap does in KOReader's menu
-- (data/koreader_menu.lua, runRow). Holding a row does what holding it does in
-- KOReader's menu (set it as the default, show its help). Nothing is copied or saved
-- by KiKome.
--
--   KoreaderPages.registerRoot(screen, scope, root)  makes the page of a tab of
--                                   KOReader's menu ("library" or "book"); returns the page id
--   KoreaderPages.page(screen, page_id)  the page definition (Settings format) for a
--                                   page id that starts with "kor:"
--   KoreaderPages.search(screen)    "Menu search" (Help in the main menu): asks for a word,
--                                   looks for it in every menu, lists what it finds and opens
--                                   the page of the one tapped. KOReader's own row sends an
--                                   event only its own menu window listens to, so here the
--                                   Settings window answers it (settings.lua, onShowMenuSearch)
--
-- A page is made by a function that gives its rows; `screen` keeps them by page id
-- (screen.kor_sources), and the page of a submenu is "<page of its parent>/<its
-- position>", so drawing a page again gives the same ids.

local _     = require("kobold.i18n")
local Menus = require("kobold.data.koreader_menu")
local Toast = require("kobold.ui.toast")

local KoreaderPages = {}

-- What KOReader's callbacks are told is the TouchMenu: they call updateItems after a
-- change (the page is drawn again) and some close or go back.
local function touchMenuFor(screen)
    return {
        show_parent = screen,
        item_table = {},
        item_table_stack = {},
        tab_item_table = {},
        updateItems = function() screen:refresh() end,
        closeMenu = function() end,
        onClose = function() end,
        backToUpperMenu = function() screen:popView() end,
        switchMenuTab = function() end,
        handleEvent = function() return false end,
    }
end

local function register(screen, page_id, title, source)
    screen.kor_sources = screen.kor_sources or {}
    screen.kor_sources[page_id] = { title = title, source = source }
end

-- The page of a submenu row: "<its parent's page>/<its position>".
local function registerChild(screen, parent_id, i, row, title)
    local target = parent_id .. "/" .. i
    register(screen, target, title, function()
        return Menus.rows(row, touchMenuFor(screen)) or {}
    end)
    return target
end

local function isDisabled(row)
    if row.enabled == false then return true end
    if type(row.enabled_func) == "function" then
        local ok, enabled = pcall(row.enabled_func)
        if ok and not enabled then return true end
    end
    return false
end

-- The text KOReader shows on the right of a row, if any.
local function valueOf(row)
    local v = row.mandatory
    if type(row.mandatory_func) == "function" then
        local ok, got = pcall(row.mandatory_func)
        if ok then v = got end
    end
    if v == nil or v == "" then return nil end
    return tostring(v)
end

-- The Settings items for a list of KOReader rows.
local function itemsFor(screen, rows, page_id)
    local out = {}
    -- `redrawn`: whoever calls it draws the page again anyway (a switch does)
    local function run(row, title, redrawn)
        if not Menus.runRow(row, touchMenuFor(screen)) then
            Toast.error(string.format(_("%s is not available here."), title))
        end
        if not redrawn then screen:refresh() end
    end
    -- holding a row does what holding it in KOReader's menu does: set it as the
    -- default (the star), or show its help
    local function holdOf(row)
        if not Menus.canHold(row) then return nil end
        return function()
            Menus.holdRow(row, touchMenuFor(screen))
            screen:refresh()
        end
    end
    for i, row in ipairs(rows) do
        if type(row) == "table" then
            local title = Menus.title(row)
            if title and title ~= "" then
                local disabled = isDisabled(row)
                local value = valueOf(row)
                local on = Menus.checked(row)
                if Menus.hasChildren(row) then
                    -- a submenu: its own page (a switch that also has a submenu shows On / Off)
                    local target = registerChild(screen, page_id, i, row, title)
                    if not value and on ~= nil then value = on and _("On") or _("Off") end
                    out[#out + 1] = { text = title, kind = "submenu", target = target, value = value, disabled = disabled }
                elseif row.radio and on ~= nil then
                    -- one choice among several: a check on the one in use, stays on the page
                    out[#out + 1] = {
                        text = title, kind = "radio", checked = on, stay = true, disabled = disabled,
                        on_pick = function() run(row, title) end,
                    }
                elseif on ~= nil then
                    out[#out + 1] = {
                        text = title, kind = "toggle", disabled = disabled,
                        get = function() return Menus.checked(row) end,
                        set = function() run(row, title, true) end,
                    }
                elseif Menus.isRunnable(row) then
                    out[#out + 1] = {
                        text = title, kind = "action", value = value, disabled = disabled,
                        callback = function() run(row, title) end,
                    }
                else
                    -- a label with nothing to do (information)
                    out[#out + 1] = { text = title, kind = "action", value = value, disabled = true }
                end
                out[#out].on_hold = holdOf(row)
                -- the line KOReader draws under a row that ends a group (not under the last one)
                out[#out].separator = (row.separator and i < #rows) and true or nil
            end
        end
    end
    return out
end

-- The menu objects of a scope: the book's, or the file browser's (made now when a book
-- is parked under KiKome and there is none).
local function menusOf(scope)
    if scope == "book" then
        local reader = Menus.readerMenu()
        return reader and { reader } or {}
    end
    return require("kobold.ui.koreader_menu").menus(nil)
end

function KoreaderPages.registerRoot(screen, scope, root)
    local page_id = "kor:" .. scope .. ":" .. root.id
    register(screen, page_id, root.title, function()
        local menus = menusOf(scope)
        local item = Menus.find({ root.id }, menus)
        return item and Menus.rows(item, touchMenuFor(screen)) or {}
    end)
    return page_id
end

-- ── Menu search ────────────────────────────────────────────────────────────
local MAX_SEARCH_ROWS = 4000   -- a safety stop: plugins can build very long menus

-- Every row whose name has `query` in it, in every menu of the scope, as
-- { title, trail ("Settings › Screen"), page_id (the page that holds the row) }.
local function findRows(screen, scope, query)
    local needle = query:lower()
    local results, visited, count = {}, {}, 0
    local function walk(list, page_id, trail, depth)
        if depth > 8 or visited[list] or list.ignored_by_menu_search then return end
        visited[list] = true
        for i, row in ipairs(list) do
            if count > MAX_SEARCH_ROWS then return end
            if type(row) == "table" and not row.ignored_by_menu_search then
                count = count + 1
                local title = Menus.title(row)
                if title and title ~= "" then
                    if title:lower():find(needle, 1, true) then
                        results[#results + 1] = { title = title, trail = table.concat(trail, " \u{203A} "), page_id = page_id }
                    end
                    if Menus.hasChildren(row) then
                        local child_id = registerChild(screen, page_id, i, row, title)
                        local inner = Menus.rows(row, touchMenuFor(screen))
                        if type(inner) == "table" then
                            local deeper = {}
                            for k, t in ipairs(trail) do deeper[k] = t end
                            deeper[#deeper + 1] = title
                            walk(inner, child_id, deeper, depth + 1)
                        end
                    end
                end
            end
        end
    end
    for _i, root in ipairs(Menus.roots(menusOf(scope))) do
        local root_id = KoreaderPages.registerRoot(screen, scope, root)
        local rows = Menus.rows(root.item, touchMenuFor(screen))
        if type(rows) == "table" then walk(rows, root_id, { root.title }, 1) end
    end
    return results
end

-- Opens `page_id` inside Settings > KOReader Settings, with each page above it
-- in the history so Back goes up through them.
local function openPage(screen, page_id)
    local base = {}
    for _i, view in ipairs(screen.history) do
        base[#base + 1] = view
        if view == "koreader_menus" then break end
    end
    local acc = ""
    local chain = {}
    for part in page_id:gmatch("[^/]+") do
        acc = (acc == "") and part or (acc .. "/" .. part)
        chain[#chain + 1] = acc
    end
    -- the page the search was started from is dropped from the history: the search
    -- replaces it, it does not stack on it
    for k = 1, #chain - 1 do base[#base + 1] = chain[k] end
    screen.history = base
    screen.current_view = chain[#chain] or page_id
    screen.page = 1
    screen:refresh()
end

local function showResults(screen, scope, query, results)
    require("kobold.ui.list_picker").show{
        title = _("Menu search"),
        action_label = _("Search"),
        subtitle = query,
        empty_text = string.format(_("No results for “%s”."), query),
        rows = function()
            local rows = {}
            for _i, r in ipairs(results) do
                rows[#rows + 1] = { text = r.title, sub = r.trail, marker = "chevron", icon = "settings-2", result = r }
            end
            return rows
        end,
        on_tap = function(row, picker)
            picker:dismiss()
            openPage(screen, row.result.page_id)
        end,
        -- the black pill starts another search
        on_finish = function() KoreaderPages.search(screen) end,
    }
end

function KoreaderPages.search(screen)
    local scope = (screen.current_view or ""):match("^kor:(%a+):") or "library"
    local InputDialog = require("ui/widget/inputdialog")
    local UIManager = require("ui/uimanager")
    local dialog
    dialog = InputDialog:new{
        title = _("Menu search"),
        input = G_reader_settings:readSetting("menu_search_string") or "",
        buttons = {{
            { text = _("Cancel"), id = "close", callback = function() UIManager:close(dialog) end },
            {
                text = _("Search"), is_enter_default = true,
                callback = function()
                    local query = dialog:getInputText()
                    UIManager:close(dialog)
                    if not query or query == "" then return end
                    G_reader_settings:saveSetting("menu_search_string", query)
                    local ok, results = pcall(findRows, screen, scope, query)
                    if not ok or #results == 0 then
                        Toast.show(string.format(_("No results for “%s”."), query))
                        return
                    end
                    showResults(screen, scope, query, results)
                end,
            },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
    return true
end

function KoreaderPages.page(screen, page_id)
    local entry = screen.kor_sources and screen.kor_sources[page_id]
    if not entry then
        return {
            title = _("KOReader Settings"),
            items = { { kind = "note", text = _("This menu is not available any more.") } },
        }
    end
    local ok, rows = pcall(entry.source)
    local items = ok and type(rows) == "table" and itemsFor(screen, rows, page_id) or {}
    if #items == 0 then
        items[1] = { kind = "note", text = _("There is nothing here.") }
    end
    return { title = entry.title, items = items }
end

return KoreaderPages
