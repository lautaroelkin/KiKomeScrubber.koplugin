-- kobold/ui/koreader_menu.lua — KiKome
-- Runs a piece of KOReader's own menu: either a setting (a switch, a choice, an
-- action: what a tap on that row does in KOReader's menu), or a whole menu (a tab such
-- as Settings, or a submenu such as Network) opened on its own in KOReader's TouchMenu,
-- so everything in it works as in KOReader: switches, radio choices, dialogs, deeper
-- submenus with their Back arrow. It is what the "KOReader menu" kind of action runs,
-- and what the rows of Settings > KOReader Settings open. The list of menus is in
-- data/koreader_menu.lua.
--
-- KOReader has a menu for the file browser and another for a book (some tabs and
-- settings exist in only one). Inside a book the reader's menu is looked in, in the
-- library the file browser's; a setting the one in use does not have is "not available".
--
--   KoreaderMenu.run(path, ui, row)
--       `path`: ids from the tab down to the menu. `row`: a setting inside it (spec as
--       in data/koreader_menu.lua), run directly; without it the menu is opened.
--       `ui` is the reader when it runs inside a book. false when it is not there (a
--       plugin was turned off, a setting this menu does not have, ...).
--   KoreaderMenu.menus(ui)       the menu objects to read, making the file browser first
--                                when a book is parked under KiKome (its menu does not
--                                exist then, see park.lua)

local CenterContainer = require("ui/widget/container/centercontainer")
local Device          = require("device")
local UIManager       = require("ui/uimanager")
local Menus           = require("kobold.data.koreader_menu")

local Screen = Device.screen

local KoreaderMenu = {}

function KoreaderMenu.menus(ui)
    local list = Menus.menusFor(ui)
    if #list > 0 then return list end
    -- A book parked under KiKome has no file browser: it is made now.
    local fm = require("kobold.ui.park").fm()
    return Menus.menusFor(fm)
end

-- A TouchMenu holding `item`'s rows alone (not shown). `tab` gives the icon of the
-- menu's tab. nil when there are no rows.
local function build(item, tab)
    local TouchMenu = require("ui/widget/touchmenu")
    local container = CenterContainer:new{ ignore = "height", dimen = Screen:getSize() }
    -- one tab: its numbered entries are the rows. It starts with a placeholder so
    -- the menu can be made before the rows are asked for (some of them want the
    -- TouchMenu itself); the real rows go in right after.
    local host_tab = { icon = (tab and tab.icon) or "appbar.settings", { text = "" } }
    local menu = TouchMenu:new{
        width = Screen:getWidth(),
        last_index = 1,
        tab_item_table = { host_tab },
        show_parent = container,
    }
    local rows = Menus.rows(item, menu)
    if type(rows) ~= "table" or #rows == 0 then return nil end
    for i = #host_tab, 1, -1 do host_tab[i] = nil end
    for i, row in ipairs(rows) do host_tab[i] = row end
    menu:updateItems(1)
    container[1] = menu
    return menu, container
end

local function open(item, tab)
    local menu, container = build(item, tab)
    if not menu then return false end
    UIManager:show(container)
    return true
end

-- Runs a setting. Its callback is told about a TouchMenu like the one it is in in
-- KOReader (some call updateItems or closeMenu on it); this one is never shown.
local function runSetting(parent, tab, spec)
    local row = Menus.findRow(parent, spec)
    if not row then return false end
    local menu = build(parent, tab)
    return Menus.runRow(row, menu)
end

function KoreaderMenu.run(path, ui, row)
    local menus = Menus.menusFor(ui)
    if #menus == 0 then
        -- a book parked under KiKome: if the menu is in its menu, use it as it is
        -- rather than closing the book to make a file browser
        local reader = Menus.readerMenu()
        if reader and Menus.find(path, { reader }) then menus = { reader } end
    end
    if #menus == 0 then menus = KoreaderMenu.menus(ui) end
    local item, tab = Menus.find(path, menus)
    if not item then return false end
    local ok, result
    if row then
        ok, result = pcall(runSetting, item, tab, row)
    else
        ok, result = pcall(open, item, tab)
    end
    if not ok then
        require("logger").warn("KiKome: KOReader menu failed:", tostring(result))
        return false
    end
    return result and true or false
end

return KoreaderMenu
