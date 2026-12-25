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
--   KoreaderPages.search(screen)    "Menu search" (Help in the main menu, and the search button
--                                   in the header of Settings): asks for a word with KiKome's own
--                                   keyboard, looks for it in KiKome's settings and in every
--                                   KOReader menu, lists what it finds and opens the page of the
--                                   one tapped. KOReader's own row sends an event only its own
--                                   menu window listens to, so here the Settings window answers
--                                   it (settings.lua, onShowMenuSearch)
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
    -- where the result is: KOReader's menu of the library, or the one of the open book
    local origin = (scope == "book") and (_("KOReader") .. " (" .. _("Book") .. ")") or _("KOReader")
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
                        results[#results + 1] = {
                            title = title, page_id = page_id,
                            tab = trail[1],   -- KOReader's tab, to filter by
                            trail = origin .. " \u{203A} " .. table.concat(trail, " \u{203A} "),
                        }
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
    -- Back goes up from the page through its parents, then the list of KOReader's menus, then
    -- the main screen: whichever page the search was started from (the search button of the
    -- header works on every page of Settings)
    local base = { "root", "koreader_menus" }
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

-- Opens a page of KiKome's own settings, with the pages above it in the history so Back goes
-- up through them (`ancestors` runs from "root" down to the parent of the page).
local function openKikomePage(screen, page_id, ancestors)
    local history = {}
    for k, id in ipairs(ancestors or {}) do history[k] = id end
    screen.history = history
    screen.current_view = page_id
    screen.page = 1
    screen:refresh()
end

-- ── KiKome's own settings ──────────────────────────────────────────────────
-- Every row (and section heading) of KiKome's Settings whose name has `query` in it, found by
-- walking the pages from the main screen through their submenus, as
-- { title, trail ("KiKome › General"), page_id (the page that holds it), ancestors }.
-- A row whose name does not match but whose explanation does comes after those that match
-- by name. KOReader's menus have their own walk (findRows); the choices inside a choice page
-- (the fonts, "Fill" / "Percentage") are not listed, their page is.
local MAX_KIKOME_RESULTS = 200

local function findKikome(screen, query)
    local needle = query:lower()
    local by_name, by_desc = {}, {}
    local visited, count = {}, 0
    local sep = " \u{203A} "
    local function copy(list)
        local out = {}
        for k, v in ipairs(list) do out[k] = v end
        return out
    end
    local function walk(page_id, ancestors, trail, depth)
        if visited[page_id] or depth > 6 then return end
        visited[page_id] = true
        local ok, def = pcall(screen.getPageDefinition, screen, page_id)
        if not ok or type(def) ~= "table" or type(def.items) ~= "table" then return end
        local here = copy(trail)
        if depth > 0 and def.title and def.title ~= "" then here[#here + 1] = def.title end
        local trail_text = table.concat(here, sep)
        local below = copy(ancestors)
        below[#below + 1] = page_id
        for _i, item in ipairs(def.items) do
            count = count + 1
            if count > MAX_SEARCH_ROWS or #by_name + #by_desc >= MAX_KIKOME_RESULTS then return end
            local name = item.section or item.text
            if type(name) == "string" and name ~= "" and item.kind ~= "note" and item.kind ~= "radio" then
                local entry = { title = name, trail = trail_text, page_id = page_id, ancestors = ancestors }
                if name:lower():find(needle, 1, true) then
                    by_name[#by_name + 1] = entry
                elseif type(item.desc) == "string" and item.desc:lower():find(needle, 1, true) then
                    by_desc[#by_desc + 1] = entry
                end
            end
            if item.kind == "submenu" and type(item.target) == "string" then
                local target = item.target
                -- KOReader's pages are searched by findRows
                if target:sub(1, 4) ~= "kor:" and target ~= "koreader_menus" then
                    walk(target, below, here, depth + 1)
                end
            end
        end
    end
    walk("root", {}, { _("KiKome") }, 0)
    for _i, entry in ipairs(by_desc) do by_name[#by_name + 1] = entry end
    return by_name
end

-- A filter is nil (everything), "kikome", "koreader" or "tab:<name of KOReader's tab>".
local function matches(r, filter)
    if not filter then return true end
    if filter == "kikome" then return r.ancestors ~= nil end
    if filter == "koreader" then return r.ancestors == nil end
    return r.ancestors == nil and filter == "tab:" .. tostring(r.tab)
end

local function filterName(filter)
    if filter == "kikome" then return _("KiKome") end
    if filter == "koreader" then return _("KOReader") end
    return filter and filter:sub(5) or nil
end

-- The filter's sheet, over the results: everything, each of the two, and KOReader's tabs, each
-- with how many results it has (those with none are left out). "New search" at its top right.
local function showFilter(screen, results, picker)
    local current = picker.state.filter or "all"
    local function pick(id)
        picker.state.filter = (id ~= "all") and id or nil
        picker:reload(true)
    end
    local function option(list, text, id)
        local n = 0
        for _i, r in ipairs(results) do
            if matches(r, (id ~= "all") and id or nil) then n = n + 1 end
        end
        if n > 0 then list[#list + 1] = { id = id, label = text .. " (" .. n .. ")" } end
    end
    local sources, tabs, seen = {}, {}, {}
    option(sources, _("All results"), "all")
    option(sources, _("KiKome"), "kikome")
    option(sources, _("KOReader"), "koreader")
    for _i, r in ipairs(results) do
        if not r.ancestors and r.tab and not seen[r.tab] then
            seen[r.tab] = true
            option(tabs, r.tab, "tab:" .. r.tab)
        end
    end
    local rows = { { options = sources, selected = current, close = true, on_pick = pick } }
    if #tabs > 0 then
        rows[#rows + 1] = {
            label = _("KOReader tabs"), options = tabs, selected = current,
            close = true, on_pick = pick,
        }
    end
    require("kobold.ui.option_sheet").show{
        title = _("Filter"),
        rows = rows,
        action = {
            label = _("New search"),
            -- the results stay until another word is searched
            on_tap = function() KoreaderPages.search(screen, picker) end,
        },
    }
end

local function showResults(screen, query, results)
    require("kobold.ui.list_picker").show{
        title = _("Menu search"),
        action_label = _("Filter"),
        keep_open = true,
        subtitle = function(picker)
            local name = filterName(picker.state.filter)
            return name and (query .. " \u{00B7} " .. name) or query
        end,
        empty_text = string.format(_("No results for “%s”."), query),
        rows = function(picker)
            -- (the picker has its state by the time it reads the rows)
            local rows = {}
            for _i, r in ipairs(results) do
                if matches(r, picker.state.filter) then
                    rows[#rows + 1] = {
                        text = r.title, sub = r.trail, marker = "chevron",
                        icon = r.ancestors and "kobold" or "koreader", result = r,
                    }
                end
            end
            return rows
        end,
        on_tap = function(row, picker)
            picker:dismiss()
            local r = row.result
            if r.ancestors then
                openKikomePage(screen, r.page_id, r.ancestors)
            else
                openPage(screen, r.page_id)
            end
        end,
        on_finish = function(picker) showFilter(screen, results, picker) end,
    }
end

-- Looks for `query` in KiKome's settings and in KOReader's menus, and shows what it finds.
local function runSearch(screen, scope, query)
    if not query or query == "" then return end
    G_reader_settings:saveSetting("menu_search_string", query)
    local results = {}
    local ok_own, own = pcall(findKikome, screen, query)
    if ok_own and type(own) == "table" then
        for _i, r in ipairs(own) do results[#results + 1] = r end
    end
    -- From inside one of KOReader's pages: that menu. From anywhere else: the library's menu,
    -- and the book's too when a book is open (or parked under KiKome).
    local scopes = { scope }
    if not (screen.current_view or ""):match("^kor:") then
        scopes = { "library" }
        local ok_reader, reader = pcall(Menus.readerMenu)
        if ok_reader and reader then scopes[2] = "book" end
    end
    for _i, which in ipairs(scopes) do
        local ok_kor, kor = pcall(findRows, screen, which, query)
        if ok_kor and type(kor) == "table" then
            for _j, r in ipairs(kor) do results[#results + 1] = r end
        end
    end
    if #results == 0 then
        Toast.show(string.format(_("No results for “%s”."), query))
        return
    end
    showResults(screen, query, results)
end

-- `old` (optional): the results on screen, which the new search replaces.
function KoreaderPages.search(screen, old)
    local scope = (screen.current_view or ""):match("^kor:(%a+):") or "library"
    -- KiKome's own prompt and keyboard (not KOReader's input dialog). The last word searched
    -- is there to be changed; Search works with it as it is.
    require("kobold.ui.rename_prompt").show{
        title = _("Menu search"),
        text = G_reader_settings:readSetting("menu_search_string") or "",
        placeholder = _("Search settings"),
        save_text = _("Search"),
        allow_unchanged = true,
        on_save = function(query)
            if old then old:dismiss() end
            runSearch(screen, scope, query)
        end,
    }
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
