-- kobold/ui/settings.lua — Kobold
-- Kobold Settings: a full-screen window in the style of the Kindle settings
-- screen. Shared status bar on top, then a header (back arrow inside a
-- submenu, title, close button), a thin divider and rows of
-- icon / text / value-or-chevron. No frame, border, radius or shadow.
--
-- Structure follows scrubber_settings.lua:
--   getPageDefinition(page_id) -> { title = ..., items = {...} }
--   pushView(page_id) / popView() with a history; a pop without history closes.
--
-- Item format (the only one this file uses):
--   { section = "General" }                        a small gray heading
--   { kind = "note", text = "...", lines = 2 }     a short gray explanation (2 lines unless `lines` says more), not tappable
--   {
--     text     = "Battery",                       row label
--     icon     = "grid.svg",                      string, or a list of names to try in order
--     kind     = "submenu" | "toggle" | "action" | "radio",
--     value    = "5",                             text on the right (optional)
--     bold     = true,                            bold label (optional)
--     disabled = true,                            gray, not tappable (optional)
--     desc     = "...",                           what the row does (kept for the code; nothing shows it:
--                                                  what needs saying goes in a note row under it)
--     -- submenu: target = page_id               tap pushes that page
--     -- toggle:  setting = "transition",        tap flips the pref (true / nil);
--     --          default = false                drawn with the same on / off glyph as scrubber_settings
--     -- action:  callback = function() end      tap runs it
--     separator = true,                           a thin gray line under the row, edge to edge (optional)
--     on_hold  = function() end,                  runs when the row is held (optional; the rows of KOReader's menus)
--     header_add = true,                          also a + in the header, left of the search button, that
--                                                 does what tapping this row does (for pages with many rows)
--     added    = true,                            a small tick after the name: already added (Add a chip)
--     -- radio:   checked = bool,                a choice inside a choice page: draws a check,
--     --          on_pick = function() end       tap runs on_pick and goes back one level
--     --          stay = true                    ...unless `stay`: it stays on the page (KOReader's menus)
--   }
-- Pages: "root" (the main screen), "general" (opening pill, instant exit, stable pages
-- and the status bar), "appearance" (fonts, cover outline, rounded corners), "fonts" (the
-- primary and the secondary font, opened from Appearance), "advanced" and one choice page per setting
-- (home_top, battery, stable_pages, clock_layout, clock_date_format, clock_pattern,
-- font_primary, font_secondary), "library_tabs"
-- (the Library's tabs: order and on / off) and "library_tab:collections", and the
-- actions: "actions" (the library of your own actions, with New action), "action:<id>"
-- (one of them), "actions_home" (which ones the Actions chip of Home shows, and in
-- what order) and "actions_center" (which actions the Action center shows), with
-- "center_action:<id>" (shown on Home, shown in documents). "action_center" is the Action
-- center itself: its switch (off by default) and its pages (Quick settings, Current book,
-- Recent books): which are on and in what order.
-- "koreader_menus" lists the tabs of KOReader's menu and "kor:..." are their pages, drawn
-- from KOReader's own rows (ui/koreader_pages.lua), so all its settings are here too.

local Blitbuffer      = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device          = require("device")
local Event           = require("ui/event")
local Font            = require("ui/font")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local Toast           = require("kobold.ui.toast")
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
local _               = require("kobold.i18n")
local KoboldChips     = require("kobold.data.chips")
local CenterPages     = require("kobold.data.center_pages")
local KoboldClock     = require("kobold.data.clock")
local CustomActions   = require("kobold.data.custom_actions")
local KoboldCovers    = require("kobold.data.covers")
local KoboldFonts     = require("kobold.data.fonts")
local KoboldLibrary   = require("kobold.data.library")
local KoboldMeta      = require("kobold.meta")
local KoboldPrefs     = require("kobold.data.prefs")
local KoboldTabs      = require("kobold.data.tabs")
local KoboldEditors   = require("kobold.ui.editors")
local KoboldMetrics   = require("kobold.ui.metrics")
local KoboldTaps      = require("kobold.ui.taps")
local KoboldWidgets   = require("kobold.ui.widgets")

local Screen = Device.screen

local BATTERY_LABELS = { fill = _("Fill"), percent = _("Percentage") }
local STABLE_LABELS  = { off = _("Off"), koreader = _("KOReader"), metadata = _("Metadata") }

local KoboldSettings = InputContainer:extend{
    -- Not modal: its editors and the stats popup open on top of it.
    -- Full screen, so the nav bar of the screen below stays covered.
    covers_fullscreen = true,
    name = "kobold_settings",
    history = nil,
    current_view = "root",
    -- The book-search icon is left out of the status bar: the header has the menu-search
    -- button instead (see build).
    status_no_search = true,
}
KoboldWidgets.addScreenEvents(KoboldSettings)

---------------------------------------------------------------------------
-- Icons
---------------------------------------------------------------------------

-- Folders where Kobold's SVG icons may live, relative to this file
-- (kobold/ui/settings.lua). The first one that holds the file wins.
local here = debug.getinfo(1, "S").source:match("^@?(.*[/\\])") or "./"
local ICON_DIRS = {
    here .. "../icons/",
    here .. "icons/",
    here .. "../../icons/",
    here .. "../assets/icons/",
}

local _path_cache = {}

-- Path of an icon file, or nil when no folder has it.
local function getSvgPath(filename)
    if not filename or filename == "" then return nil end
    local cached = _path_cache[filename]
    if cached ~= nil then return cached or nil end
    -- A direct path (starts with "/" on Android, or relative like "plugins/..." on Kindle).
    if filename:sub(1, 1) == "/" or filename:find("[/\\]") then
        local f = io.open(filename, "r")
        if f then
            f:close()
            _path_cache[filename] = filename
            return filename
        end
        if filename:sub(1, 1) == "/" then
            _path_cache[filename] = false
            return nil
        end
    end
    for _i, dir in ipairs(ICON_DIRS) do
        local p = dir .. filename
        local f = io.open(p, "r")
        if f then
            f:close()
            _path_cache[filename] = p
            return p
        end
    end
    _path_cache[filename] = false
    return nil
end

-- A new icon widget (never shared between rows: widgets are freed with
-- their parent), or nil when the file is missing or fails to load.
-- `filename` may be a list of names; the first one found is used.
local function loadSvg(filename, size, fgcolor)
    local names = type(filename) == "table" and filename or { filename }
    for _i, name in ipairs(names) do
        local path = getSvgPath(name)
        if path then
            local ImageWidget = require("ui/widget/imagewidget")
            local ok, widget = pcall(function()
                return ImageWidget:new{
                    file = path,
                    width = size,
                    height = size,
                    alpha = true,
                    fgcolor = fgcolor or Blitbuffer.COLOR_BLACK,
                    original_in_nightmode = false,
                    file_do_cache = false,
                }
            end)
            if ok and widget then return widget end
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- Actions
---------------------------------------------------------------------------

-- Open Kobold screens redraw their status bar (the battery style changed).
local function broadcastChange()
    UIManager:broadcastEvent(Event:new("KoboldSettingsChanged"))
end

local function prepareCovers()
    local files = {}
    for i, book in ipairs(KoboldLibrary.scan()) do files[i] = book.file end
    local n = KoboldCovers.prepareAll(files)
    local text
    if n == nil then
        text = _("Covers cannot be prepared right now. The cover browser is busy or not enabled.")
    elseif n == 0 then
        text = _("Every book already has its cover.")
    else
        text = string.format(_("Preparing %d covers in the background."), n)
    end
    Toast.show(text, { timeout = 4 })
end

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------

-- Closes the Kobold screen this window was opened over (Home, My Books...).
-- Those screens carry `kobold_tab`.
local function closeKoboldScreens()
    local found = {}
    for _i, entry in ipairs(UIManager._window_stack or {}) do
        local w = entry.widget
        if w and w.kobold_tab then found[#found + 1] = w end
    end
    for _i, w in ipairs(found) do UIManager:close(w) end
end

-- A page of radio rows: one row per option, the current one checked.
-- Picking one sets it and goes back to the page that opened this one.
local function radioPage(title, options, current, set)
    local items = {}
    for _i, opt in ipairs(options) do
        items[#items + 1] = {
            text = opt.label, kind = "radio", checked = (opt.id == current),
            on_pick = function() set(opt.id) end,
        }
    end
    return { title = title, items = items }
end

-- The codes of the custom clock pattern, in the order the page lists them:
-- the code, what it is, and a sample from now on the page itself. (Hold-only
-- descriptions were too hidden: nobody knew what %K or %a were.)
local function patternCodes()
    return {
        { "%K", _("Time") },
        { "%a", _("Weekday, short") },
        { "%A", _("Weekday") },
        { "%e", _("Day") },
        { "%d", _("Day, two digits") },
        { "%b", _("Month, short") },
        { "%B", _("Month") },
        { "%m", _("Month, number") },
        { "%Y", _("Year") },
        { "%n", _("New line (two lines at most)") },
    }
end

-- Writes the custom clock pattern, in the plugin's own text prompt.
function KoboldSettings:editClockPattern()
    require("kobold.ui.rename_prompt").show{
        title = _("Custom pattern"),
        text = KoboldClock.customPattern(),
        placeholder = KoboldClock.DEFAULT_PATTERN,
        validate = function(pattern)
            if KoboldClock.expand(pattern):match("^%s*$") then
                return _("The pattern shows nothing.")
            end
        end,
        on_save = function(pattern)
            KoboldPrefs.set("clock_pattern", pattern)
            KoboldPrefs.set("clock_layout", "custom")
            broadcastChange()
            -- What it comes out as, so a wrong code shows at once.
            Toast.show(KoboldClock.preview("custom"))
            self:refresh()
        end,
    }
end

-- The clock row of Settings > General > Status bar. The date format and the
-- custom pattern are inside the Clock page (see "clock_layout").
function KoboldSettings:clockItems()
    return {
        {
            text = _("Clock"), icon = "clock.svg", kind = "submenu", target = "clock_layout",
            value = KoboldClock.preview(),
            desc = _("What the status bar shows where the time is: the time alone, or with the weekday and the date. Tap the clock in the status bar to see the full date. The 12 / 24-hour format is KOReader's."),
        },
    }
end

-- The icon of a row for an action: its own icon (an svg or png file, or one of the
-- plugin's own as "kobold:<name>", see action_icon.lua), else the bolt.
local function actionRowIcon(c)
    local names = {}
    local ok, ActionIcon = pcall(require, "kobold.ui.action_icon")
    local path = ok and ActionIcon and ActionIcon.path(c.icon) or nil
    if path then names[#names + 1] = path end
    names[#names + 1] = "zap.svg"
    return names
end

-- Pages are built fresh on every redraw, so values are always current.
function KoboldSettings:getPageDefinition(page_id)
    local done = function() self:refresh() end

    -- The main screen: everything in one list.
    if page_id == "root" then
        local root = {
            title = _("Settings"),
            items = {
                {
                    text = _("General"), icon = { "settings.svg", "settings-2.svg" }, kind = "submenu", target = "general",
                    desc = _("Opening pill, instant exit from books, stable pages and the status bar."),
                },
                {
                    text = _("Appearance"), icon = "palette.svg", kind = "submenu", target = "appearance",
                    desc = _("Fonts, cover outline and rounded corners."),
                },
                {
                    text = _("Layout"), icon = "grid.svg", kind = "action", chevron = true,
                    callback = function() require("kobold.ui.layout_editor").show(self) end,
                    desc = _("Rows and columns of a page of Home and of the Library, in list and in grid, with a drawing that shows how it will look."),
                },
                { section = _("Home") },
                {
                    text = _("Top of Home"), icon = "house.svg", kind = "submenu", target = "home_top",
                    value = (function()
                        local labels = {
                            recent = _("Recent books"),
                            current = _("Current book"),
                            clock = _("Literary clock (only English)"),
                            goal = _("Daily goal"),
                        }
                        local out = {}
                        for _i, id in ipairs(KoboldPrefs.homeTopEnabled()) do
                            if labels[id] then out[#out + 1] = labels[id] end
                        end
                        return #out > 0 and table.concat(out, ", ") or _("Recent books")
                    end)(),
                    desc = _("What Home shows above the shelves: turn on one or more views and put them in the order you like. The first one opens by default."),
                },
                {
                    text = _("Shelves"), icon = "square-library.svg", kind = "submenu", target = "shelves",
                    desc = _("The chips along the top of Home: their order, which are on, and folder chips."),
                },
                { section = _("Library") },
                {
                    text = _("Tabs"), icon = { "my-books.svg", "grid.svg" }, kind = "submenu", target = "library_tabs",
                    desc = _("The tabs along the top of the Library: Books, Authors, Series, Collections, Genres and Files. Put them in the order you like and turn off the ones you do not use."),
                },
                { section = _("Actions") },
                {
                    text = _("Actions Manager"), icon = "zap.svg", kind = "submenu", target = "actions",
                    value = tostring(#CustomActions.list()),
                    desc = _("Your actions (a name, an icon and what they run) and where they show: Home and the Action center."),
                },
                {
                    text = _("Action center"), icon = "brightness.svg", kind = "submenu", target = "action_center",
                    value = (KoboldPrefs.get("action_center") == true) and _("On") or _("Off"),
                    desc = _("A first tab in KOReader's menu, on Home and in books: its switch and its pages (Quick settings, Current book, Recent books), which are on and in what order."),
                },
                { section = _("Other") },
                {
                    text = _("KOReader Settings"), icon = { "koreader.svg", "tool-case.svg", "settings-2.svg" },
                    kind = "submenu", target = "koreader_menus",
                },
                {
                    text = _("Advanced settings"), icon = "settings-2.svg", kind = "submenu", target = "advanced",
                },
                {
                    text = _("Exit KiKome"), icon = "2square-arrow-right-enter.svg", kind = "action",
                    callback = function() self:exitKobold() end,
                },
            },
        }
        -- opened from the Action center: KOReader's settings come first
        if self.kor_first then
            for i, item in ipairs(root.items) do
                if item.target == "koreader_menus" then
                    table.insert(root.items, 1, table.remove(root.items, i))
                    break
                end
            end
        end
        return root
    end

    -- Appearance: fonts, cover outline and rounded corners.
    if page_id == "appearance" then
        return {
            title = _("Appearance"),
            items = {
                {
                    text = _("Fonts"), icon = { "type.svg", "pencil.svg" }, kind = "submenu", target = "fonts",
                    desc = _("A primary font for most of the text and a secondary one for the details. By default both are KOReader's font."),
                },
                {
                    text = _("Cover outline"), icon = "image.svg", kind = "toggle",
                    setting = "cover_outline", default = true,
                    desc = _("A thin grey line around every cover, on Home and in the library, in grid and list. Off: covers with no outline."),
                },
                {
                    text = _("Rounded corners"), icon = "square.svg", kind = "toggle",
                    setting = "rounded_corners", default = true,
                    desc = _("Round the corners of the covers on Home and in the library, folders and empty collections included. Off: square corners."),
                },
            },
        }
    end

    -- General: opening and closing, books and the Status bar. (Fonts, cover outline
    -- and rounded corners are in Appearance.)
    if page_id == "general" then
        local page = {
            title = _("General"),
            items = {
                {
                    text = _("Book open/close banners"), icon = "sparkles.svg", kind = "toggle",
                    setting = "transition", default = false,
                    desc = _("Shows an \"Opening\" banner on the book's cover when you open a book and a \"Closing\" one when you leave it, instead of KOReader's messages. Off: the same as KOReader."),
                },
                {
                    text = _("Instant exit from books"), icon = "flame.svg", kind = "toggle",
                    setting = "hot_park", default = true,
                },
                {
                    text = _("Tap to select, tap again to open"), icon = "square-dot.svg", kind = "toggle",
                    setting = "select_to_open", default = false,
                    desc = _("The first tap on a book only selects it, with a thick black outline around its cover; a second tap opens it. Off: one tap opens the book."),
                },
                { section = _("Statistics") },
                {
                    text = _("Statistics"), icon = "stats.svg", kind = "action", chevron = true,
                    callback = function() require("kobold.ui.general_stats").show() end,
                },
                { section = _("Books") },
                {
                    text = _("Stable pages"), icon = "book-open-text.svg", kind = "submenu", target = "stable_pages",
                    value = STABLE_LABELS[require("kobold.data.stable_pages").globalMode()] or STABLE_LABELS.off,
                    desc = _("Off: stable pages off in every book. KOReader numbering: every book shows stable pages, with KOReader's own count. Metadata page count: books with Pages in Metadata > More details use that number, the others use KOReader's. With no choice made, KiKome follows KOReader's own setting. A book can have its own choice."),
                },
                { section = _("Status bar") },
                {
                    text = _("Battery"), icon = "battery-medium.svg", kind = "submenu", target = "battery",
                    value = BATTERY_LABELS[KoboldPrefs.get("battery")] or BATTERY_LABELS.fill,
                    desc = _("Show the charge as a fill inside the icon, or as a number."),
                },
            },
        }
        -- The clock comes last: the Status bar section is the end of the page.
        for _i, item in ipairs(self:clockItems()) do page.items[#page.items + 1] = item end
        return page
    end

    -- The Library's tabs: switch, name and up / down arrows, as the chips of
    -- Shelves. Collections opens its own options.
    if page_id == "library_tabs" then
        local tabs = KoboldTabs.list()
        local items = { { section = _("Tabs") } }
        for i, t in ipairs(tabs) do
            items[#items + 1] = {
                kind = "chip", source = "tabs", chip_id = t.id, text = t.label,
                enabled = t.enabled, has_page = (t.id == "collections"),
                can_up = (i > 1), can_down = (i < #tabs),
            }
        end
        return { title = _("Tabs"), items = items }
    end

    -- The Collections tab of the Library: whether Favorites, To be read and
    -- "Uncollected" (the books in no collection) are listed in it. (Home has its own switches, in Shelves.)
    if page_id == "library_tab:collections" then
        return {
            title = _("Collections"),
            items = {
                { section = _("Show in Collections") },
                {
                    text = _("To be read"), icon = "book-marked.svg", kind = "toggle",
                    get = function() return KoboldChips.libraryCollectionShown("tbr") end,
                    set = function(on) KoboldChips.setLibraryCollectionShown("tbr", on) end,
                    desc = _("List the To be read collection in the Library's Collections. Off: it is hidden there. Home has its own switch in Shelves."),
                },
                {
                    text = _("Favorites"), icon = "book-marked.svg", kind = "toggle",
                    get = function() return KoboldChips.libraryCollectionShown("favorites") end,
                    set = function(on) KoboldChips.setLibraryCollectionShown("favorites", on) end,
                    desc = _("List the Favorites collection in the Library's Collections. Off: it is hidden there. Home has its own switch in Shelves."),
                },
                {
                    text = _("Uncollected"), icon = "square-library.svg", kind = "toggle",
                    get = function() return KoboldChips.libraryCollectionShown(KoboldChips.NO_COLLECTION) end,
                    set = function(on) KoboldChips.setLibraryCollectionShown(KoboldChips.NO_COLLECTION, on) end,
                    desc = _("A list in the Library's Collections with the books that are in no collection. A book leaves it when you add it to one. Off: the list is hidden there. Home has its own switch in Shelves."),
                },
            },
        }
    end

    -- Actions Manager: the way in to your actions and to the places that show
    -- them (Home today, the Action center).
    if page_id == "actions" then
        local list = CustomActions.list()
        return {
            title = _("Actions Manager"),
            items = {
                {
                    text = _("Your Actions"), icon = "zap.svg", kind = "submenu", target = "actions_list",
                    value = tostring(#list),
                    desc = _("The actions you made: a name, an icon and what they run. Make new ones, change or delete them."),
                },
                { section = _("Show in") },
                {
                    text = _("Home (Chip)"), icon = "house.svg", kind = "submenu", target = "actions_home",
                    value = string.format(_("%d of %d"), CustomActions.shownCount("actions"), #list),
                    desc = _("Which actions the Actions chip of Home shows, and in what order."),
                },
                {
                    text = _("Action center"), icon = "brightness.svg", kind = "submenu", target = "actions_center",
                    value = string.format(_("%d of %d"), CustomActions.shownCount("center"), #list),
                    desc = _("Which actions the Action center shows, and in what order."),
                },
            },
        }
    end

    -- Your Actions: the library. Every action exists once, here; the places
    -- that show them only pick from this list.
    if page_id == "actions_list" then
        local Flow = require("kobold.ui.action_flow")
        local changed = function() KoboldPrefs.touch(); self:refresh() end
        local list = CustomActions.list()
        local items = {}
        for _i, c in ipairs(list) do
            items[#items + 1] = {
                text = c.name, icon = actionRowIcon(c), kind = "submenu", target = "action:" .. c.id,
                desc = CustomActions.describe(c),
            }
        end
        if #list == 0 then
            items[#items + 1] = { kind = "note", text = _("No actions yet. Tap New action to make one.") }
        end
        items[#items + 1] = {
            text = _("New action"), icon = "plus.svg", kind = "action", header_add = true,
            desc = _("Pick what it runs (a KOReader action or a plugin), then give it a name and an icon. It shows on Home right away."),
            callback = function() Flow.add(changed) end,
        }
        return { title = _("Your Actions"), items = items }
    end

    -- One action: show it on Home or not, rename it, change its icon or what it runs, delete it.
    if page_id:sub(1, 7) == "action:" then
        local Flow = require("kobold.ui.action_flow")
        local c = CustomActions.get(page_id:sub(8))
        if not c then return { title = _("Your Actions"), items = {} } end
        local changed = function() KoboldPrefs.touch(); self:refresh() end
        return {
            title = c.name,
            -- the action's own icon next to its name; it follows Change icon
            -- (the page is built again after every change)
            title_icon = actionRowIcon(c),
            items = {
                {
                    text = _("Show in Home"), icon = "house.svg", kind = "toggle",
                    get = function() return CustomActions.isShown("actions", c.id) end,
                    set = function(on) CustomActions.setShown("actions", c.id, on); KoboldPrefs.touch() end,
                    desc = _("The Actions chip of Home shows this action. Off: it stays in your actions, Home does not show it."),
                },
                {
                    text = _("Action center"), icon = "brightness.svg", kind = "submenu", target = "center_action:" .. c.id,
                    value = (CustomActions.isShown("center", c.id) or CustomActions.isShown("center_docs", c.id))
                        and _("On") or _("Off"),
                    desc = _("Where the Action center shows this action: on Home, in books."),
                },
                {
                    text = _("When tapped"), icon = "2square-arrow-right-enter.svg", kind = "submenu", target = "action_run:" .. c.id,
                    value = (CustomActions.runMode(c) == "menu") and _("Show a menu")
                        or (c.kind == "multi" and _("One after another") or _("Run it")),
                    desc = _("What happens when you tap this action: run it, or show a menu with what it runs."),
                },
                { text = _("Rename"), icon = "pencil.svg", kind = "action",
                  callback = function() Flow.rename(c, changed) end },
                { text = _("Change icon"), icon = "image.svg", kind = "action",
                  callback = function() Flow.changeIcon(c, changed) end },
                {
                    text = _("Change what it runs"), icon = "settings-2.svg", kind = "action",
                    value = CustomActions.kindLabel(c),
                    desc = CustomActions.describe(c),
                    callback = function() Flow.changeTarget(c, changed) end,
                },
                { section = _("Action") },
                {
                    text = _("Delete action"), icon = "trash-2.svg", kind = "action",
                    desc = _("Deletes it for good, from every place that shows it."),
                    callback = function()
                        Flow.confirmDelete(c, function() KoboldPrefs.touch(); self:popView() end)
                    end,
                },
            },
        }
    end

    -- How an action behaves when tapped: run, or show a menu. With several things to run,
    -- "run" means one after another.
    if page_id:sub(1, 11) == "action_run:" then
        local c = CustomActions.get(page_id:sub(12))
        if not c then return { title = _("Your Actions"), items = {} } end
        local run_id = "sequence"
        local run_label = (c.kind == "multi") and _("One after another") or _("Run it")
        return radioPage(_("When tapped"), {
            { id = run_id, label = run_label },
            { id = "menu", label = _("Show a menu") },
        }, CustomActions.runMode(c), function(mode)
            if c.kind == "multi" then
                c.mode = mode
            else
                c.mode = (mode == "menu") and "menu" or nil
            end
            if not CustomActions.save(c) then
                require("kobold.ui.toast").error(_("The action could not be saved."))
            end
            KoboldPrefs.touch()
        end)
    end

    -- Actions on Home: the same rows as Shelves (a switch, the name, up and down).
    if page_id == "actions_home" then
        local entries = CustomActions.surfaceList("actions")
        local chip_on = false
        for _i, ch in ipairs(KoboldChips.list()) do
            if ch.id == "actions" then chip_on = ch.enabled and true or false end
        end
        local items = {
            {
                kind = "note",
                text = chip_on and _("Choose which actions the Actions chip of Home shows, and in what order.")
                    or _("The Actions chip is off. Turn it on in Shelves to see these actions on Home."),
            },
        }
        if #entries == 0 then
            items[#items + 1] = { text = _("No actions yet."), kind = "action", disabled = true }
        else
            items[#items + 1] = { section = _("Actions") }
        end
        for i, e in ipairs(entries) do
            items[#items + 1] = {
                kind = "chip", source = "actions", surface = "actions", chip_id = e.action.id, text = e.action.name,
                enabled = e.enabled, has_page = false,
                can_up = (i > 1), can_down = (i < #entries),
            }
        end
        return { title = _("Home (Chip)"), items = items }
    end

    -- The Action center: the switch (off by default) and its pages, which are on and in what
    -- order (the rows are the same as the Library's tabs: a switch, the name, up and down).
    if page_id == "action_center" then
        local pages = CenterPages.list()
        local items = {
            {
                text = _("Action center"), icon = "brightness.svg", kind = "toggle",
                get = function() return KoboldPrefs.get("action_center") == true end,
                set = function(on)
                    KoboldPrefs.set("action_center", on and true or false)
                    -- Off: KOReader's own tabs are always back (Hide KOReader menu is undone).
                    -- The menus take it the next time they open.
                    if not on then KoboldPrefs.set("action_center_hide_menu", false) end
                end,
                desc = _("Adds a first tab to KOReader's menu, on Home and in books, with quick settings, the book you are reading and your recent books. The other tabs stay next to it, unless you tap Hide there."),
            },
            {
                kind = "note",
                text = _("Open KOReader's menu to see it. Swipe to the side to change page."),
            },
            { section = _("Pages") },
        }
        for i, pg in ipairs(pages) do
            items[#items + 1] = {
                kind = "chip", source = "center_pages", chip_id = pg.id, text = pg.label,
                enabled = pg.enabled, has_page = false,
                can_up = (i > 1), can_down = (i < #pages),
            }
        end
        items[#items + 1] = {
            kind = "note", lines = 3,
            text = _("The first page that is on is where the Action center opens. The actions it shows are chosen in Actions Manager."),
        }
        -- The same switch as the Hide / Show button of Quick settings, for when that page is off.
        items[#items + 1] = { section = _("KOReader menu") }
        items[#items + 1] = {
            text = _("Hide KOReader menu"), icon = "settings-2.svg", kind = "toggle",
            disabled = KoboldPrefs.get("action_center") ~= true,
            get = function() return KoboldPrefs.get("action_center_hide_menu") == true end,
            set = function(on) KoboldPrefs.set("action_center_hide_menu", on and true or false) end,
            desc = _("The other tabs of KOReader's menu go and only the Action center stays, as with the Hide button."),
        }
        items[#items + 1] = {
            kind = "note", lines = 3,
            text = _("The same as the Hide button of Quick settings. It works even with that page off. The menus take it the next time they open."),
        }
        return { title = _("Action center"), items = items }
    end

    -- The actions the Action center shows, in what order (its switch is in Action center).
    if page_id == "actions_center" then
        local entries = CustomActions.surfaceList("center")
        local center_on = KoboldPrefs.get("action_center") == true
        local items = {
            {
                kind = "note",
                text = center_on and _("Actions that switch something on or off show whether it is on.")
                    or _("The Action center is off. Turn it on in Settings > Action center to see these actions."),
            },
        }
        if #entries == 0 then
            items[#items + 1] = { text = _("No actions yet."), kind = "action", disabled = true }
        else
            items[#items + 1] = { section = _("Actions") }
        end
        for i, e in ipairs(entries) do
            items[#items + 1] = {
                kind = "chip", source = "actions", surface = "center", chip_id = e.action.id, text = e.action.name,
                -- on when it shows on Home or in books; the page of the row says which
                enabled = e.enabled or CustomActions.isShown("center_docs", e.action.id), has_page = true,
                can_up = (i > 1), can_down = (i < #entries),
            }
        end
        return { title = _("Action center"), items = items }
    end

    -- One action in the Action center: shown when it opens on Home, shown when it opens in a book.
    if page_id:sub(1, 14) == "center_action:" then
        local c = CustomActions.get(page_id:sub(15))
        if not c then return { title = _("Action center"), items = {} } end
        return {
            title = c.name,
            title_icon = actionRowIcon(c),
            items = {
                {
                    text = _("Show in Home"), icon = "house.svg", kind = "toggle",
                    get = function() return CustomActions.isShown("center", c.id) end,
                    set = function(on) CustomActions.setShown("center", c.id, on); KoboldPrefs.touch() end,
                    desc = _("The Action center shows this action when it opens on Home."),
                },
                {
                    text = _("Show in documents"), icon = "book-open-text.svg", kind = "toggle",
                    get = function() return CustomActions.isShown("center_docs", c.id) end,
                    set = function(on) CustomActions.setShown("center_docs", c.id, on); KoboldPrefs.touch() end,
                    desc = _("The Action center shows this action when it opens inside a book."),
                },
            },
        }
    end

    -- KOReader's own menus (Settings, Tools, Search, ...), one row per tab. A row opens
    -- that tab of KOReader's menu on its own (ui/koreader_menu.lua), above this window.
    if page_id:sub(1, 4) == "kor:" then
        return require("kobold.ui.koreader_pages").page(self, page_id)
    end
    if page_id == "koreader_menus" then
        local Menus = require("kobold.data.koreader_menu")
        local Pages = require("kobold.ui.koreader_pages")
        local items = {}
        local function addRoots(roots, scope)
            for _i, r in ipairs(roots) do
                items[#items + 1] = {
                    text = r.title, icon = r.icon .. ".svg", kind = "submenu",
                    target = Pages.registerRoot(self, scope, r),
                }
            end
        end
        -- KOReader has a menu for the library and another for a book. The library's tabs:
        -- the file browser's menu; with no file browser yet (a book is parked under
        -- KiKome) their names only, and the file browser is made when one is opened.
        local fm_menu = Menus.fileBrowserMenu()
        local roots = fm_menu and Menus.roots({ fm_menu }) or {}
        if #roots == 0 then roots = Menus.staticRoots() end
        local reader_menu = Menus.readerMenu()
        if reader_menu then items[#items + 1] = { section = _("Library") } end
        addRoots(roots, "library")
        -- the book's tabs, when a book is open (or parked): they have tabs of their own
        -- (Typesetting, Navigation) and the others hold more settings
        if reader_menu then
            items[#items + 1] = { section = _("Book") }
            addRoots(Menus.roots({ reader_menu }), "book")
        end
        items[#items + 1] = {
            kind = "note",
            text = _("These are KOReader's own menus. What you change in them is KOReader's, not KiKome's."),
        }
        return { title = _("KOReader Settings"), items = items }
    end

    -- Advanced settings: the rarely used things.
    if page_id == "advanced" then
        -- The row shows the Kobold logo that About uses; info.svg if missing.
        local about_icon = { "info.svg" }
        local logo = KoboldMeta.icon("book-marked.svg")
        if logo then table.insert(about_icon, 1, logo) end
        return {
            title = _("Advanced settings"),
            items = {
                {
                    text = _("Based on Kobold"), icon = about_icon, kind = "action",
                    callback = function()
                        -- Guarded: a missing or broken About module shows its
                        -- error instead of taking KOReader down.
                        local ok, err = pcall(function() require("kobold.ui.about").show() end)
                        if not ok then
                            Toast.error(tostring(err))
                        end
                    end,
                },
                {
                    text = _("Reset to defaults"), icon = "undo.svg", kind = "action",
                    value = _("Reset"),
                    desc = _("Put every KiKome setting back as it was when first installed."),
                    callback = function()
                        KoboldEditors.confirm(_("Reset all KiKome settings?"), _("Reset"), function()
                            KoboldPrefs.resetAll()
                            broadcastChange()
                            UIManager:broadcastEvent(Event:new("KoboldIconsChanged"))
                        end, done)
                    end,
                },
                {
                    text = _("Load missing covers"), icon = "image.svg", kind = "action",
                    value = _("Start"),
                    desc = _("Read the cover of every book that has none yet, in the background. Can take several minutes."),
                    callback = function()
                        KoboldEditors.confirm(_("Load the missing covers for all books now?"), _("Start"), prepareCovers)
                    end,
                },
                {
                    text = _("Restart KiKome"), icon = "refresh-cw.svg", kind = "action",
                    callback = function() self:restartKobold() end,
                },
                {
                    text = _("Check for updates"), icon = "zap.svg", kind = "action",
                    value = KoboldMeta.VERSION and ("v" .. tostring(KoboldMeta.VERSION)) or nil,
                    callback = function()
                        -- Guarded: a missing or broken updater shows its error
                        -- instead of taking KOReader down.
                        local ok, err = pcall(function() require("kobold.updater").check() end)
                        if not ok then
                            Toast.error(tostring(err))
                        end
                    end,
                },
            },
        }
    end

    -- Shelves: the chips along the top of Home.
    if page_id == "shelves" then
        local chips = KoboldChips.list()
        local items = { { section = _("Chips") } }
        for i, c in ipairs(chips) do
            items[#items + 1] = {
                kind = "chip", chip_id = c.id, text = c.label,
                enabled = c.enabled, is_custom = (c.kind == "folder" or c.kind == "collection"),
                can_up = (i > 1), can_down = (i < #chips),
            }
        end
        items[#items + 1] = {
            text = _("Add a chip"), icon = "plus.svg", kind = "action", header_add = true,
            desc = _("A chip for one folder of your books, or for one collection. The chip takes its name."),
            callback = function()
                if KoboldChips.isFull() then
                    Toast.error(string.format(_("Maximum of %d chips on. Turn one off first."), KoboldChips.MAX))
                    return
                end
                self:pushView("chip_folders:" .. KoboldChips.rootDir())
            end,
        }
        return { title = _("Shelves"), items = items }
    end

    -- One chip's own options.
    if page_id:sub(1, 5) == "chip:" then
        local id = page_id:sub(6)
        local chip
        for _i, c in ipairs(KoboldChips.list()) do
            if c.id == id then chip = c; break end
        end
        if not chip then return { title = _("Shelves"), items = {} } end
        local items = {
            {
                text = _("Shelf boards"), icon = "layers.svg", kind = "toggle",
                get = function() return KoboldChips.shelvesOn(id) end,
                set = function(on) KoboldChips.setShelves(id, on) end,
                desc = _("The boards the books stand on in Grid view. Off: the books show without them."),
            },
        }
        -- The Collections chip: whether Favorites, To be read and "No collection
        -- yet" are listed in it.
        -- (They also have chips of their own, off by default.)
        if id == "collections" then
            items[#items + 1] = { section = _("Show in Collections") }
            items[#items + 1] = {
                text = _("To be read"), kind = "toggle",
                get = function() return KoboldChips.collectionShown("tbr") end,
                set = function(on) KoboldChips.setCollectionShown("tbr", on) end,
                desc = _("List the To be read collection here, on Home. Off: it is hidden from this Collections. The Library has its own switch in Library > Tabs > Collections."),
            }
            items[#items + 1] = {
                text = _("Favorites"), kind = "toggle",
                get = function() return KoboldChips.collectionShown("favorites") end,
                set = function(on) KoboldChips.setCollectionShown("favorites", on) end,
                desc = _("List the Favorites collection here, on Home. Off: it is hidden from this Collections. The Library has its own switch in Library > Tabs > Collections."),
            }
            items[#items + 1] = {
                text = _("Uncollected"), kind = "toggle",
                get = function() return KoboldChips.collectionShown(KoboldChips.NO_COLLECTION) end,
                set = function(on) KoboldChips.setCollectionShown(KoboldChips.NO_COLLECTION, on) end,
                desc = _("A list in this Collections, on Home, with the books that are in no collection. A book leaves it when you add it to one. Off: the list is hidden here. The Library has its own switch in Library > Tabs > Collections."),
            }
        end
        if chip.kind == "folder" or chip.kind == "collection" then
            items[#items + 1] = { section = _("Chip") }
            items[#items + 1] = {
                text = _("Remove chip"), icon = "trash-2.svg", kind = "action",
                desc = (chip.kind == "folder")
                    and _("Takes this folder's chip off the shelves. The folder and its books stay.")
                    or _("Takes this collection's chip off the shelves. The collection and its books stay."),
                callback = function()
                    KoboldEditors.confirm(string.format(_("Remove \"%s\" from the shelves?"), chip.label), _("Remove"), function()
                        KoboldChips.remove(id)
                        self:popView()
                    end)
                end,
            }
        end
        return { title = chip.label, items = items }
    end

    -- Choosing a folder for a new chip. The page id carries the folder path,
    -- so Back goes to the folder above.
    if page_id:sub(1, 13) == "chip_folders:" then
        local path = page_id:sub(14)
        local root = KoboldChips.rootDir()
        local files = {}
        local ok, books = pcall(KoboldLibrary.scan)
        if ok and type(books) == "table" then
            for _i, b in ipairs(books) do
                if b.file then files[#files + 1] = b.file end
            end
        end
        local at_root = (path == root or path == "")
        -- Folders and collections that already have a chip get a tick.
        local has_chip = {}
        for _i, c in ipairs(KoboldChips.list()) do has_chip[c.id] = true end
        local items = {}
        -- From the first page the chips are split in two sections: Folders and
        -- Collections. Inside a folder there are only its folders.
        if at_root then items[#items + 1] = { section = _("Folders") } end
        local n_folders = 0
        for _i, name in ipairs(KoboldChips.subfolders(files, path)) do
            n_folders = n_folders + 1
            items[#items + 1] = {
                text = name, icon = "folder.svg", kind = "submenu",
                target = "chip_folders:" .. path .. "/" .. name,
                added = has_chip["folder:" .. path .. "/" .. name],
            }
        end
        if n_folders == 0 then
            items[#items + 1] = { text = _("No folders here."), kind = "action", disabled = true }
        end
        if at_root then
            items[#items + 1] = { section = _("Collections") }
            local names = KoboldChips.collectionNames()
            for _i, cname in ipairs(names) do
                items[#items + 1] = {
                    text = cname, icon = "book-marked.svg", kind = "action",
                    added = has_chip["collection:" .. cname],
                    desc = _("Adds a chip with this collection's name, showing its books."),
                    callback = function()
                        local ok_add, why = KoboldChips.addCollection(cname)
                        if not ok_add then
                            local msg = (why == "dup") and _("That collection already has a chip.")
                                or string.format(_("Maximum of %d chips on. Turn one off first."), KoboldChips.MAX)
                            Toast.error(msg)
                            return
                        end
                        self:backToShelves()
                    end,
                }
            end
            if #names == 0 then
                items[#items + 1] = { text = _("No collections to add."), kind = "action", disabled = true }
            end
        end
        -- Only once a folder is open: the folder you are in is the one added.
        if not at_root then
            items[#items + 1] = { section = _("This folder") }
            items[#items + 1] = {
                text = _("Add this folder as a chip"), icon = "plus.svg", kind = "action",
                added = has_chip["folder:" .. path],
                desc = _("Adds a chip with this folder's name, showing the books under it."),
                callback = function()
                    local ok_add, why = KoboldChips.add(path)
                    if not ok_add then
                        local msg = (why == "dup") and _("That folder already has a chip.")
                            or string.format(_("Maximum of %d chips on. Turn one off first."), KoboldChips.MAX)
                        Toast.error(msg)
                        return
                    end
                    self:backToShelves()
                end,
            }
        end
        return {
            title = at_root and _("Add a chip") or path:match("([^/]+)$"),
            items = items,
        }
    end

    -- Choice pages: same window, same style, a check on the current option.
    if page_id == "clock_layout" then
        -- Each option is drawn as it would look now, so there is nothing to
        -- translate; the custom one has no preview of its own (see its row).
        local options = {}
        for _i, id in ipairs(KoboldClock.LAYOUTS) do
            options[#options + 1] = {
                id = id,
                label = (id == "custom") and _("Custom pattern") or KoboldClock.preview(id),
            }
        end
        local page = radioPage(_("Clock"), options, KoboldClock.layout(), function(id)
            KoboldPrefs.set("clock_layout", id)
            broadcastChange()
            -- Choosing the custom pattern opens its page, with the codes listed.
            if id == "custom" then UIManager:nextTick(function() self:pushView("clock_pattern") end) end
        end)
        -- Below the layouts, each in its own section: only while they apply.
        if KoboldClock.hasDate() then
            page.items[#page.items + 1] = { section = _("Date") }
            page.items[#page.items + 1] = {
                text = _("Date format"), icon = "notepad-text.svg", kind = "submenu", target = "clock_date_format",
                value = KoboldClock.formatWords(KoboldClock.formatId()),
                desc = _("Day first or month first, with the year or without it."),
            }
        end
        if KoboldClock.layout() == "custom" then
            page.items[#page.items + 1] = { section = _("Pattern") }
            page.items[#page.items + 1] = {
                text = _("Custom pattern"), icon = "pencil.svg", kind = "submenu", target = "clock_pattern",
                value = KoboldClock.customPattern(),
                desc = _("Write what the clock shows, or go back to the default pattern."),
            }
        end
        return page
    elseif page_id == "clock_date_format" then
        local options = {}
        for _i, id in ipairs(KoboldClock.FORMATS) do
            options[#options + 1] = { id = id, label = KoboldClock.formatPreview(id) }
        end
        return radioPage(_("Date format"), options, KoboldClock.formatId(), function(id)
            local order, year = KoboldClock.formatParts(id)
            KoboldPrefs.set("clock_date_order", order)
            KoboldPrefs.set("clock_year", year)
            broadcastChange()
        end)
    elseif page_id == "clock_pattern" then
        local pattern = KoboldClock.customPattern()
        local items = {
            {
                text = _("Edit pattern"), icon = "pencil.svg", kind = "action",
                value = pattern,
                desc = _("Write the pattern with the codes below. Any other text stays as written."),
                callback = function() self:editClockPattern() end,
            },
            {
                text = _("Reset to default"), icon = "undo.svg", kind = "action",
                disabled = (pattern == KoboldClock.DEFAULT_PATTERN),
                desc = string.format(_("Goes back to the default pattern: %s"), KoboldClock.DEFAULT_PATTERN),
                callback = function()
                    KoboldPrefs.set("clock_pattern", nil)
                    broadcastChange()
                    Toast.show(KoboldClock.preview("custom"))
                    done()
                end,
            },
            { section = _("Codes: other text stays as written") },
        }
        for _i, code in ipairs(patternCodes()) do
            -- No callback: a row to read. The value is what the code gives now.
            items[#items + 1] = {
                text = code[1] .. "   " .. code[2], kind = "action",
                value = (code[1] ~= "%n") and KoboldClock.expand(code[1]) or nil,
            }
        end
        return { title = _("Custom pattern"), items = items }
    elseif page_id == "stable_pages" then
        local SP = require("kobold.data.stable_pages")
        local own, effective = SP.ownChoice(), SP.globalMode()
        local function finish(save)
            save()
            -- the book that is open (parked under KiKome) does not load again: it gets it now
            pcall(function() SP.applyOpen() end)
            done()
        end
        local function pick(id)
            -- a tap on the option with the dot takes the choice away: KiKome follows KOReader's switch again
            if id == own then return finish(function() SP.clearGlobalMode() end) end
            -- from "no stable pages" to some, every book is numbered differently: say so first
            if effective ~= "off" or id == "off" then
                return finish(function() SP.setGlobalMode(id) end)
            end
            require("kobold.ui.confirm_sheet").show{
                title = _("Stable pages in all books"),
                message = _("Every book you open will show stable pages: the page numbers and the total no longer change with the font size. Books you are already reading may show a different page number and total. Nothing is deleted. To change one book, use Edit > Book settings > Stable pages."),
                confirm_text = _("Turn on"),
                on_confirm = function() finish(function() SP.setGlobalMode(id) end) end,
            }
        end
        local items = {
            { kind = "note", text = _("Page numbers that stay the same whatever the font size, as in a printed book.") },
            { kind = "note", text = _("Bold: in use now. Dot: your choice, for all books; tap it again to follow KOReader's setting.") },
        }
        local options = {
            { id = "off", label = _("Off") },
            { id = "koreader", label = _("KOReader numbering") },
            { id = "metadata", label = _("Metadata page count (or KOReader's)") },
        }
        for _i, opt in ipairs(options) do
            items[#items + 1] = {
                text = opt.label, kind = "radio",
                dot = (own == opt.id), bold = (effective == opt.id),
                on_pick = function() pick(opt.id) end,
            }
        end
        return { title = _("Stable pages"), items = items }
    elseif page_id == "home_top" then
        local labels = {
            recent = _("Recent books"),
            current = _("Current book"),
            clock = _("Literary clock (only English)"),
            goal = _("Daily goal"),
        }
        local list = KoboldPrefs.homeTopList()
        local items = {
            {
                kind = "note",
                text = _("Turn on the views you want and put them in order. The first one is shown when Home opens; swipe or tap the dots in the status bar to switch."),
            },
            { section = _("Views") },
        }
        for i, entry in ipairs(list) do
            items[#items + 1] = {
                kind = "chip", source = "home_top", chip_id = entry.id,
                text = labels[entry.id] or entry.id,
                enabled = entry.enabled, has_page = false,
                can_up = (i > 1), can_down = (i < #list),
            }
        end
        return { title = _("Top of Home"), items = items }
    elseif page_id == "battery" then
        return radioPage(_("Battery"), {
            { id = "fill", label = BATTERY_LABELS.fill },
            { id = "percent", label = BATTERY_LABELS.percent },
        }, KoboldPrefs.get("battery") or "fill", function(id)
            KoboldPrefs.set("battery", id)
            broadcastChange()
        end)
    end

    -- Fonts: the two fonts (opened from Appearance), and one choice page for each.
    if page_id == "fonts" then
        return {
            title = _("Fonts"),
            items = {
                { kind = "note", text = _("Primary: most of the text. Secondary: the details, like notes, values and section headings.") },
                {
                    text = _("Primary font"), font_role = "primary", kind = "submenu", target = "font_primary",
                    value = KoboldFonts.name("primary"),
                    desc = _("Most of the text: titles, rows, menus, buttons, tabs, chips, names and the status bar."),
                },
                {
                    text = _("Secondary font"), font_role = "secondary", kind = "submenu", target = "font_secondary",
                    value = KoboldFonts.name("secondary"),
                    desc = _("The details: authors, book counts, section headings, notes, hints, values and counters."),
                },
                {
                    text = _("Reset fonts"), icon = "undo.svg", kind = "action",
                    disabled = not (KoboldFonts.chosen("primary") or KoboldFonts.chosen("secondary")),
                    desc = _("Both fonts go back to KOReader's font."),
                    callback = function()
                        KoboldFonts.reset()
                        broadcastChange()
                        done()
                    end,
                },
            },
        }
    elseif page_id == "font_primary" or page_id == "font_secondary" then
        -- One row per font, each written in its own font. The first is KOReader's.
        local role = (page_id == "font_primary") and "primary" or "secondary"
        local current = KoboldFonts.chosen(role)
        local items = {
            {
                text = _("KOReader font"), kind = "radio", checked = (current == nil), system_font = true,
                on_pick = function() KoboldFonts.set(role, nil) broadcastChange() end,
            },
        }
        local found = (current == nil)
        for _i, f in ipairs(KoboldFonts.list()) do
            if f.path == current then found = true end
            items[#items + 1] = {
                text = f.label, kind = "radio", checked = (f.path == current), font = f.path,
                on_pick = function() KoboldFonts.set(role, f.path) broadcastChange() end,
            }
        end
        -- The chosen font is no longer in the list (the file was removed): still shown, checked.
        if not found then
            table.insert(items, 2, {
                text = KoboldFonts.name(role), kind = "radio", checked = true,
                on_pick = function() end,
            })
        end
        return {
            title = (role == "primary") and _("Primary font") or _("Secondary font"),
            items = items,
        }
    end

    -- Unknown page: an empty one, never a crash.
    return { title = _("Settings"), items = {} }
end

---------------------------------------------------------------------------
-- Restart and exit KiKome
---------------------------------------------------------------------------

-- Closes this window without the refresh of onClose (used when Kobold is
-- about to go away).
function KoboldSettings:closeAll()
    self.closed = true
    UIManager:close(self)
    closeKoboldScreens()
end

function KoboldSettings:exitKobold()
    self:closeAll()
end

-- Restarts Kobold inside KOReader: closes it, forgets every loaded Kobold
-- module (so the code and its caches are read again from disk) and opens
-- Home fresh. KOReader itself keeps running.
function KoboldSettings:restartKobold()
    self:closeAll()
    for name in pairs(package.loaded) do
        if name:match("^kobold%.") then package.loaded[name] = nil end
    end
    UIManager:nextTick(function()
        local ok, err = pcall(function() require("kobold.ui.router").show("home") end)
        if not ok then
            Toast.error(_("Kobold failed to restart.") .. "\n" .. tostring(err))
        end
    end)
end

---------------------------------------------------------------------------
-- Navigation
---------------------------------------------------------------------------

function KoboldSettings:pushView(target)
    table.insert(self.history, self.current_view)
    self.current_view = target
    self.page = 1
    self:refresh()
end

-- Back one level; with no history left it closes the window.
function KoboldSettings:popView()
    if #self.history > 0 then
        self.current_view = table.remove(self.history)
        self.page = 1
        self:refresh()
    else
        self:onClose()
    end
end

-- Leaves the folder picker, however deep it went, and lands on Shelves.
function KoboldSettings:backToShelves()
    while self.current_view:sub(1, 13) == "chip_folders:" and #self.history > 0 do
        self.current_view = table.remove(self.history)
    end
    self.page = 1
    self:refresh()
end

---------------------------------------------------------------------------
-- Layout
---------------------------------------------------------------------------

local function scale(px) return Screen:scaleBySize(px) end

local function rowHeight() return scale(64) end
local function sectionHeight() return scale(44) end

-- A note holds two lines of small text, or item.lines when it says so.
local function noteHeight(item)
    local lines = math.max(2, (item and item.lines) or 2)
    return scale(64 + 28 * (lines - 2))
end

local function itemHeight(item)
    if item.section then return sectionHeight() end
    if item.kind == "note" then return noteHeight(item) end
    return rowHeight()
end

-- First item of every page. A section heading never ends a page.
local function paginate(items, max_h)
    local starts = { 1 }
    local used, i = 0, 1
    while i <= #items do
        local h = itemHeight(items[i])
        local need = h
        if items[i].section and items[i + 1] then need = need + itemHeight(items[i + 1]) end
        if used > 0 and used + need > max_h then
            starts[#starts + 1] = i
            used = 0
        else
            used = used + h
            i = i + 1
        end
    end
    return starts
end

-- A chip row: a grip on the left (hold the row and drag it to put it elsewhere),
-- the name, and the switch (on / off) on the right. The taps are split up by
-- chipZones(); the grip itself has no tap: the drag starts with a hold, anywhere
-- on the row.
local function chipGeometry(w)
    local grip_w = scale(48)
    local tog_w  = scale(56)
    return grip_w, tog_w
end

-- Tap zones of a chip row, relative to the row's left edge.
local function chipZones(w)
    local grip_w, tog_w = chipGeometry(w)
    return {
        grip   = { x = 0, w = grip_w },
        text   = { x = grip_w, w = w - grip_w - tog_w },
        toggle = { x = w - tog_w, w = tog_w },
    }
end

local function buildChipRow(item, w)
    local row_h = rowHeight()
    local grip_w, tog_w = chipGeometry(w)
    local is_on = item.enabled
    local color = is_on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY

    local glyph = TextWidget:new{
        text = is_on and "\u{EC20}" or "\u{EC21}",
        face = Font:getFace("cfont", scale(24)),
        fgcolor = is_on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY,
    }
    -- The grip: six dots. Black while the row is being dragged, gray otherwise.
    local grip_sz = scale(22)
    local grip = loadSvg("grip-vertical.svg", grip_sz,
        item.dragging and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY)
    if not grip then
        grip = TextWidget:new{
            text = "\u{2261}", face = Font:getFace("cfont", scale(24)), bold = true,
            fgcolor = Blitbuffer.COLOR_DARK_GRAY,
        }
    end
    local chev_sz = scale(18)
    local name = TextWidget:new{
        text = item.text, face = KoboldWidgets.face(18),
        fgcolor = color, max_width = w - grip_w - tog_w - chev_sz - scale(16),
        truncate_with_ellipsis = true,
    }
    -- A small, soft chevron right after the name: the chip opens its own options.
    -- (a Library tab without options of its own has no chevron)
    local chevron = (item.has_page ~= false) and loadSvg("chevron-right.svg", chev_sz, Blitbuffer.COLOR_DARK_GRAY) or nil

    local group = OverlapGroup:new{
        dimen = Geom:new{ w = w, h = row_h },
        LeftContainer:new{
            dimen = Geom:new{ w = w, h = row_h },
            HorizontalGroup:new{
                CenterContainer:new{ dimen = Geom:new{ w = grip_w, h = row_h }, grip },
                HorizontalGroup:new{
                    align = "center",
                    name,
                    chevron and HorizontalSpan:new{ width = scale(8) } or HorizontalSpan:new{ width = 0 },
                    chevron or HorizontalSpan:new{ width = 0 },
                },
            },
        },
        -- The switch sits flush with the right edge, like the switches of other rows.
        RightContainer:new{ dimen = Geom:new{ w = w, h = row_h }, glyph },
    }
    local row = KoboldWidgets.fixed(w, row_h, group)
    if item.dragging then
        -- The row being dragged: a light background, so it can be followed as the
        -- rows move around it.
        return KoboldWidgets.fixed(w, row_h, FrameContainer:new{
            bordersize = 0, padding = 0, margin = 0,
            background = Blitbuffer.Color8(0xE4), radius = scale(10),
            row,
        })
    end
    return row
end

-- The face of a row's label. A row of a font list is written in its own font,
-- so the choice can be seen before it is made.
local function rowFace(item)
    local face
    if item.font then face = KoboldFonts.faceForPath(item.font, 18) end
    if not face and item.system_font then face = KoboldFonts.systemFace(18) end
    return face or KoboldWidgets.face(18)
end

-- One row, exactly w x row_h.
local function buildRow(item, w)
    local row_h    = rowHeight()
    local icon_sz  = scale(26)
    local icon_gap = scale(18)
    local gap      = scale(12)
    local chev_sz  = scale(22)
    local color    = item.disabled and Blitbuffer.COLOR_DARK_GRAY or Blitbuffer.COLOR_BLACK

    -- Right side: value text, then a chevron (submenu), the on / off glyph
    -- (toggle) or a check (radio).
    local right = HorizontalGroup:new{}
    local right_w = 0
    local function addRight(widget, width, spaced)
        if spaced and #right > 0 then
            right[#right + 1] = HorizontalSpan:new{ width = gap }
            right_w = right_w + gap
        end
        right[#right + 1] = widget
        right_w = right_w + width
    end
    if item.value and item.kind ~= "toggle" then
        local value = TextWidget:new{
            text = item.value,
            face = item.font_role and KoboldFonts.face(item.font_role, 16) or KoboldWidgets.secondaryFace(16),
            fgcolor = KoboldWidgets.subtitleColor(),
            max_width = math.floor(w * 0.34),
        }
        addRight(value, value:getSize().w)
    end
    if item.kind == "submenu" or (item.kind == "action" and item.chevron) then
        local chevron = loadSvg("chevron-right.svg", chev_sz, color)
        if chevron then addRight(chevron, chev_sz, true) end
    elseif item.kind == "toggle" then
        -- The same switch glyphs scrubber_settings uses: on is black, off gray.
        local on
        if item.get then
            on = item.get()
        else
            on = KoboldPrefs.get(item.setting)
            if on == nil then on = item.default end
        end
        local glyph = TextWidget:new{
            text = on and "\u{EC20}" or "\u{EC21}",
            face = Font:getFace("cfont", scale(24)),
            fgcolor = item.disabled and Blitbuffer.COLOR_DARK_GRAY
                or (on and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY),
        }
        addRight(glyph, glyph:getSize().w, true)
    elseif item.kind == "radio" and item.dot ~= nil then
        -- Squares, as in Book settings: a dot marks the choice made, bold marks what is in use.
        local mark = loadSvg(item.dot and "square-dot.svg" or "square.svg", chev_sz, color)
        if mark then addRight(mark, chev_sz, true) end
    elseif item.kind == "radio" and item.checked then
        local check = TextWidget:new{
            text = "✓", face = Font:getFace("cfont", scale(22)), bold = true, fgcolor = color,
        }
        addRight(check, check:getSize().w, true)
    end

    -- Left side: icon (blank space when the file is missing, so the labels
    -- stay aligned; radio rows have no icon) and the label.
    local left = HorizontalGroup:new{}
    local lead_w = 0
    if item.font_role then
        -- A font row: "Aa" written in that font instead of an icon.
        local aa = TextWidget:new{ text = "Aa", face = KoboldFonts.face(item.font_role, 19), fgcolor = color }
        local aa_w = aa:getSize().w
        left[#left + 1] = aa
        left[#left + 1] = HorizontalSpan:new{ width = icon_gap + math.max(0, icon_sz - aa_w) }
        lead_w = math.max(icon_sz, aa_w) + icon_gap
    elseif item.kind ~= "radio" then
        left[#left + 1] = loadSvg(item.icon, icon_sz, color) or HorizontalSpan:new{ width = icon_sz }
        left[#left + 1] = HorizontalSpan:new{ width = icon_gap }
        lead_w = icon_sz + icon_gap
    end
    local text_w = w - lead_w - (right_w > 0 and right_w + gap or 0)
    -- A small grey tick right after the name: that folder / collection
    -- already has a chip.
    local tick, tick_w
    if item.added then
        tick = TextWidget:new{
            text = "✓", face = Font:getFace("cfont", scale(15)),
            fgcolor = item.disabled and Blitbuffer.COLOR_DARK_GRAY or KoboldWidgets.subtitleColor(),
        }
        tick_w = tick:getSize().w + scale(6)
        text_w = text_w - tick_w
    end
    left[#left + 1] = TextWidget:new{
        text = item.text, face = rowFace(item),
        bold = item.bold or false, fgcolor = color, max_width = text_w,
    }
    if tick then
        left[#left + 1] = HorizontalSpan:new{ width = scale(6) }
        left[#left + 1] = tick
    end

    local group = OverlapGroup:new{
        dimen = Geom:new{ w = w, h = row_h },
        LeftContainer:new{ dimen = Geom:new{ w = w, h = row_h }, left },
    }
    if #right > 0 then
        group[#group + 1] = RightContainer:new{ dimen = Geom:new{ w = w, h = row_h }, right }
    end
    -- (The thin line under a row that ends a group is not part of the row: build() notes
    -- where it goes and paintTo draws it from edge to edge.)
    return KoboldWidgets.fixed(w, row_h, group)
end

local function buildSection(item, w)
    local h = sectionHeight()
    return KoboldWidgets.fixed(w, h, LeftContainer:new{
        dimen = Geom:new{ w = w, h = h },
        TextWidget:new{
            text = item.section, face = KoboldWidgets.secondaryFace(14),
            fgcolor = KoboldWidgets.subtitleColor(), max_width = w,
        },
    })
end

-- A short explanation under a section heading: gray, two lines at most (cut
-- with "…" beyond that), no icon and nothing to tap.
local function buildNote(item, w)
    local h = noteHeight(item)
    return KoboldWidgets.fixed(w, h, LeftContainer:new{
        dimen = Geom:new{ w = w, h = h },
        TextBoxWidget:new{
            text = item.text, face = KoboldWidgets.secondaryFace(15),
            fgcolor = KoboldWidgets.subtitleColor(),
            width = w, height = h - scale(8),
            height_adjust = true, height_overflow_show_ellipsis = true,
        },
    })
end

-- The top of a Settings page, from the status bar down to the grey divider. The Layout editor
-- (layout_editor.lua) uses it too, so it looks like one more submenu of Settings.
-- opts: w, title, title_icon, has_back, add_item, status_bar.
-- Returns { widget, h, close_rect, search_rect, plus_rect, back_rect } (rects in screen pixels).
local function buildHeader(opts)
    local W         = opts.w
    local bar       = KoboldMetrics.statusBar()
    local margin    = bar.margin
    local content_w = W - 2 * margin
    local header_h  = scale(64)
    local line_h    = scale(3)
    local back_sz   = scale(28)
    local close_sz  = scale(26)
    local search_sz = scale(26)
    local plus_sz   = scale(26)
    local icon_gap  = scale(30)   -- between the search button and the X
    local head_y    = bar.bottom
    local add_item  = opts.add_item

    -- Header: [back] title ........ [search] [X]
    -- The taps: the X owns everything from the middle of the gap to the right edge, the
    -- search button the same on its side.
    local split_x = W - margin - close_sz - math.floor(icon_gap / 2)
    local close_rect = Geom:new{ x = split_x, y = head_y, w = W - split_x, h = header_h }
    local search_x = W - margin - close_sz - icon_gap - search_sz - math.floor(icon_gap / 2)
    local search_rect = Geom:new{ x = search_x, y = head_y, w = split_x - search_x, h = header_h }
    -- The + of a page with an "add" row sits left of the search button and owns the gap on its side.
    local plus_rect
    if add_item then
        local plus_x = search_x - icon_gap - plus_sz - math.floor(icon_gap / 2)
        plus_rect = Geom:new{ x = plus_x, y = head_y, w = search_x - plus_x, h = header_h }
    end
    -- The whole title line goes back (everything left of the first button), not only the arrow.
    local first_button_x = plus_rect and plus_rect.x or search_rect.x
    local back_rect = opts.has_back and Geom:new{ x = 0, y = head_y, w = first_button_x, h = header_h } or nil

    local title_group = HorizontalGroup:new{}
    if opts.has_back then
        title_group[#title_group + 1] = loadSvg("chevron-left.svg", back_sz)
            or TextWidget:new{ text = "‹", face = KoboldWidgets.face(30) }
        title_group[#title_group + 1] = HorizontalSpan:new{ width = scale(12) }
    end
    -- A page about one action shows the action's icon left of its name.
    local title_icon = opts.title_icon and loadSvg(opts.title_icon, scale(32)) or nil
    local title_room = content_w - close_sz - search_sz - icon_gap - scale(80)
    if add_item then title_room = title_room - plus_sz - icon_gap end
    if title_icon then
        title_group[#title_group + 1] = title_icon
        title_group[#title_group + 1] = HorizontalSpan:new{ width = scale(14) }
        title_room = title_room - scale(32) - scale(14)
    end
    title_group[#title_group + 1] = TextWidget:new{
        text = opts.title or _("Settings"), face = KoboldWidgets.face(24), bold = true,
        max_width = title_room,
    }
    local header = OverlapGroup:new{
        dimen = Geom:new{ w = content_w, h = header_h },
        LeftContainer:new{ dimen = Geom:new{ w = content_w, h = header_h }, title_group },
        RightContainer:new{
            dimen = Geom:new{ w = content_w, h = header_h },
            HorizontalGroup:new{
                align = "center",
                add_item and (loadSvg("plus.svg", plus_sz) or TextWidget:new{ text = "+", face = KoboldWidgets.face(30) }) or VerticalSpan:new{ width = 0 },
                add_item and HorizontalSpan:new{ width = icon_gap } or HorizontalSpan:new{ width = 0 },
                -- the same search icon the status bar has in the other screens
                KoboldWidgets.customIcon("search", search_sz,
                    KoboldWidgets.hasIcon("lookup.search") and "lookup.search" or "appbar.search"),
                HorizontalSpan:new{ width = icon_gap },
                KoboldWidgets.icon("close", close_sz),
            },
        },
    }

    -- Status bar and header keep the side margin; the divider below them runs
    -- edge to edge; the rows start at the side margin again.
    local top = FrameContainer:new{
        bordersize = 0, padding = 0,
        padding_top = bar.top, padding_left = margin, padding_right = margin,
        VerticalGroup:new{ align = "left", opts.status_bar, header },
    }
    local divider = LineWidget:new{
        dimen = Geom:new{ w = W, h = line_h },
        background = Blitbuffer.COLOR_LIGHT_GRAY,
    }
    return {
        widget = VerticalGroup:new{ align = "left", top, divider },
        h = head_y + header_h + line_h,
        close_rect = close_rect, search_rect = search_rect,
        plus_rect = plus_rect, back_rect = back_rect,
    }
end
KoboldSettings.buildHeader = buildHeader

function KoboldSettings:build()
    local W, H = self.dimen.w, self.dimen.h
    local bar       = KoboldMetrics.statusBar()
    local margin    = bar.margin
    local content_w = W - 2 * margin
    local status_h  = bar.h
    local header_h  = scale(64)
    local line_h    = scale(3)
    local rule_h    = math.max(1, scale(1))
    local bar_w     = scale(24)
    local bar_gap   = scale(12)

    local data  = self:getPageDefinition(self.current_view)
    local items = data.items or {}
    local has_back = #self.history > 0
    -- the row of the page that adds something (New action, Add a chip): the header gets a + for it
    self.add_item = nil
    for _i, it in ipairs(items) do
        if it.header_add and not it.disabled then
            self.add_item = it
            break
        end
    end

    -- Screen y where the rows start, and the room they have.
    local head_y     = bar.bottom
    local rows_top   = head_y + header_h + line_h
    local max_h      = H - rows_top - margin

    -- Pages. With one page the rows use the full width; with more, the
    -- page bar takes the right edge.
    self.page_starts = paginate(items, max_h)
    local list_w = content_w
    if #self.page_starts > 1 then list_w = content_w - bar_w - bar_gap end
    self.pages = #self.page_starts
    self.page = math.max(1, math.min(self.page or 1, self.pages))

    local first = self.page_starts[self.page]
    local last = (self.page_starts[self.page + 1] or (#items + 1)) - 1

    local list = VerticalGroup:new{ align = "left" }
    local hits = {}
    local chip_rows = {}   -- the chip rows of this page, to find the one a drag is over
    -- The thin gray lines between groups of rows (y of each), drawn by paintTo from the
    -- left edge of the screen to the right one (to the page bar when there is one).
    local rules = {}
    local function addRule(y)
        local prev = rules[#rules]
        if prev and prev >= y - rule_h then return end   -- one line is enough
        rules[#rules + 1] = y
    end
    self.rule_w = (self.pages > 1) and (margin + list_w) or W
    self.rule_h = rule_h
    local cy = rows_top
    for i = first, last do
        local item = items[i]
        if item.section then
            -- a line above every section heading, except at the top of the page
            if i > first then addRule(cy) end
            list[#list + 1] = buildSection(item, list_w)
            cy = cy + sectionHeight()
        elseif item.kind == "note" then
            list[#list + 1] = buildNote(item, list_w)
            cy = cy + noteHeight(item)
        else
            if item.kind == "chip" then
                item.dragging = self:isDragged(item)
                list[#list + 1] = buildChipRow(item, list_w)
                chip_rows[#chip_rows + 1] = { item = item, y = cy }
                local z = chipZones(list_w)
                for zone_name, zr in pairs(z) do
                    hits[#hits + 1] = {
                        rect = Geom:new{ x = margin + zr.x, y = cy, w = zr.w, h = rowHeight() },
                        item = item, zone = zone_name,
                    }
                end
            else
                list[#list + 1] = buildRow(item, list_w)
            end
            if item.kind ~= "chip" and not item.disabled then
                hits[#hits + 1] = {
                    rect = Geom:new{ x = 0, y = cy, w = margin + list_w, h = rowHeight() },
                    item = item,
                }
            end
            -- the line KOReader's menus draw under a row that ends a group
            if item.separator and i < last then addRule(cy + rowHeight() - rule_h) end
            cy = cy + rowHeight()
        end
    end
    self.hits = hits
    self.rules = rules
    self.chip_rows = chip_rows
    -- the part of the screen the rows use: what a drag redraws
    self.list_rect = Geom:new{ x = 0, y = rows_top, w = W, h = max_h }

    self.bar = { w = bar_w, h = max_h, page = self.page, pages = self.pages, arrow = scale(22) }
    self.bar_rect = Geom:new{ x = margin + list_w, y = rows_top, w = bar_w + bar_gap + margin, h = max_h }

    local head = buildHeader{
        w = W, title = data.title, title_icon = data.title_icon,
        has_back = has_back, add_item = self.add_item, status_bar = self.status_bar,
    }
    self.close_rect, self.search_rect = head.close_rect, head.search_rect
    self.plus_rect, self.back_rect = head.plus_rect, head.back_rect

    local rows = FrameContainer:new{
        bordersize = 0, padding = 0, padding_left = margin,
        self.pages > 1 and HorizontalGroup:new{
            align = "top",
            KoboldWidgets.fixed(list_w, max_h, list),
            HorizontalSpan:new{ width = bar_gap },
            KoboldWidgets.pageBar(self.bar),
        } or KoboldWidgets.fixed(list_w, max_h, list),
    }

    -- Plain white, edge to edge: no border, radius or shadow.
    return FrameContainer:new{
        width = W, height = H,
        bordersize = 0, padding = 0, margin = 0,
        background = Blitbuffer.COLOR_WHITE,
        VerticalGroup:new{ align = "left", head.widget, rows },
    }
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

function KoboldSettings:goToPage(page)
    page = math.max(1, math.min(self.pages or 1, page))
    if page == self.page then return end
    self.page = page
    self:refresh()
end

function KoboldSettings:onSettingsNextPage() self:goToPage(self.page + 1) return true end
function KoboldSettings:onSettingsPrevPage() self:goToPage(self.page - 1) return true end

-- Hardware Back key: one level up, or close from the root.
function KoboldSettings:onBack()
    self:popView()
    return true
end

-- Runs what a tapped row does.
function KoboldSettings:activate(item, zone)
    local done = function() self:refresh() end
    if item.kind == "chip" and item.source == "home_top" then
        if zone == "toggle" then
            local ok, why = KoboldPrefs.setHomeTopEnabled(item.chip_id, not item.enabled)
            if not ok and why == "last" then
                Toast.error(_("At least one option must stay on."))
            end
            broadcastChange()
            done()
        end
    elseif item.kind == "chip" and item.source == "center_pages" then
        -- The pages of the Action center: the switch turns one on or off (one stays on).
        if zone == "toggle" then
            local ok, why = CenterPages.setEnabled(item.chip_id, not item.enabled)
            if not ok and why == "last" then
                Toast.error(_("At least one page must stay on."))
            end
            done()
        end
    elseif item.kind == "chip" and item.source == "actions" then
        -- Actions of a surface (Home's chip, the Action center): the switch changes
        -- what it shows (the order is changed by dragging the row).
        local surface = item.surface or "actions"
        if zone == "toggle" then
            CustomActions.setShown(surface, item.chip_id, not item.enabled)
            -- the Action center has a second face, inside a book: the switch sets both
            if surface == "center" then CustomActions.setShown("center_docs", item.chip_id, not item.enabled) end
        elseif zone == "text" and item.has_page and surface == "center" then
            self:pushView("center_action:" .. item.chip_id)
            return
        else
            return
        end
        KoboldPrefs.touch()
        done()
    elseif item.kind == "chip" then
        -- The same rows serve the chips of Home (Shelves) and the Library's tabs.
        local is_tab = (item.source == "tabs")
        local list = is_tab and KoboldTabs or KoboldChips
        if zone == "toggle" then
            local ok, why = list.setEnabled(item.chip_id, not item.enabled)
            if not ok and why == "last" then
                Toast.error(is_tab and _("At least one tab must stay on.") or _("At least one chip must stay on."))
            elseif not ok and why == "max" then
                Toast.error(string.format(_("Maximum of %d chips on. Turn one off first."), KoboldChips.MAX))
            end
            done()
        elseif zone == "text" then
            if not is_tab then
                self:pushView("chip:" .. item.chip_id)
            elseif item.has_page then
                self:pushView("library_tab:" .. item.chip_id)
            end
        end
    elseif item.kind == "submenu" then
        if item.target then self:pushView(item.target) end
    elseif item.kind == "toggle" then
        if item.get and item.set then
            item.set(not item.get())
        else
            local on = KoboldPrefs.get(item.setting)
            if on == nil then on = item.default end
            KoboldPrefs.set(item.setting, not on)
        end
        done()
    elseif item.kind == "radio" then
        if item.on_pick then item.on_pick() end
        if not item.stay then self:popView() end
    elseif item.kind == "action" then
        if item.callback then item.callback() end
    end
end

---------------------------------------------------------------------------
-- Dragging rows to put them in order
--
-- Hold a row of a list that has an order (Home's views and chips, the Library's
-- tabs, the actions of Home and of the Action center) and drag it: as the finger
-- goes past the other rows the row takes their place, and what is dropped stays
-- where it is. At the first or last row of a page, holding it there a moment
-- turns the page and the row keeps going: that is how a row crosses to another page.
---------------------------------------------------------------------------

local function sameChip(a, b)
    return a ~= nil and b ~= nil and a.chip_id == b.chip_id and a.source == b.source
        and (a.surface or "") == (b.surface or "")
end

function KoboldSettings:isDragged(item)
    return self.drag ~= nil and sameChip(self.drag.item, item)
end

-- One place earlier (dir -1) or later (dir 1) in the list the row belongs to.
function KoboldSettings:moveChip(item, dir)
    if item.source == "home_top" then
        KoboldPrefs.moveHomeTop(item.chip_id, dir)
    elseif item.source == "actions" then
        CustomActions.moveIn(item.surface or "actions", item.chip_id, dir)
        KoboldPrefs.touch()
    elseif item.source == "center_pages" then
        CenterPages.move(item.chip_id, dir)
    else
        local list = (item.source == "tabs") and KoboldTabs or KoboldChips
        list.move(item.chip_id, dir)
    end
end

-- Draws the rows again; only that part of the screen is refreshed.
function KoboldSettings:refreshList()
    if self.closed then return end
    self[1] = self:build()
    UIManager:setDirty(self, "ui", self.list_rect or self.dimen)
end

-- How long the row has to stay at the first / last row of a page for it to turn.
local DRAG_EDGE_DELAY = 0.7

-- The hold: which row is picked up.
function KoboldSettings:dragStart(ges)
    if self.drag then return true end
    local item = self:itemAt(ges.pos)
    -- a row with something to do on hold (KOReader's menus: set as default, help)
    if item and item.on_hold then
        item.on_hold()
        return true
    end
    if not (item and item.kind == "chip") then return false end
    if not (item.can_up or item.can_down) then return false end
    self.drag = { item = item, last_pos = ges.pos }
    self:refreshList()
    return true
end

-- Waits (or stops waiting) at an edge: dir -1 is the first row of a page that has
-- one before it, 1 the last row of a page that has one after it, 0 neither. When the
-- row stays there for DRAG_EDGE_DELAY, the page turns.
function KoboldSettings:dragWatchEdge(dir)
    local drag = self.drag
    if not drag or drag.edge == dir then return end
    if drag.timer then
        UIManager:unschedule(drag.timer)
        drag.timer = nil
    end
    drag.edge = dir
    if dir == 0 then return end
    local tick
    tick = function()
        if self.closed or self.drag ~= drag or drag.timer ~= tick then return end
        drag.timer = nil
        drag.edge = nil   -- after the turn, if it is still at an edge, it waits again
        self:dragTurnPage(dir)
    end
    drag.timer = tick
    UIManager:scheduleIn(DRAG_EDGE_DELAY, tick)
end

-- The row crosses to the neighbouring page (one place earlier / later in the list),
-- and then goes to the row that is under the finger, on that page.
function KoboldSettings:dragTurnPage(dir)
    local drag = self.drag
    if not drag then return end
    local target = (self.page or 1) + dir
    if target < 1 or target > (self.pages or 1) then return end
    self:moveChip(drag.item, dir)
    drag.moved = true
    self.page = target
    self:refreshList()
    if drag.last_pos then self:dragTo(drag.last_pos.y) end
end

-- Takes the row to the place at height y (among the rows of this page).
function KoboldSettings:dragTo(y)
    local drag = self.drag
    if not drag then return end
    local rows = self.chip_rows or {}
    local from
    for i, r in ipairs(rows) do
        if sameChip(r.item, drag.item) then from = i break end
    end
    if not from or #rows == 0 then return end
    local to = 1
    for i, r in ipairs(rows) do
        if y >= r.y then to = i end
    end
    if to ~= from then
        local dir = (to > from) and 1 or -1
        for _i = 1, math.abs(to - from) do self:moveChip(drag.item, dir) end
        drag.moved = true
        self:refreshList()
    end
    local edge = 0
    if to == 1 and (self.page or 1) > 1 then
        edge = -1
    elseif to == #rows and (self.page or 1) < (self.pages or 1) then
        edge = 1
    end
    self:dragWatchEdge(edge)
end

-- The finger moves: the row goes to the place under it.
function KoboldSettings:dragMove(ges)
    local drag = self.drag
    if not drag then return false end
    drag.last_pos = ges.pos
    self:dragTo(ges.pos.y)
    return true
end

-- The finger is lifted: the row stays where it is.
function KoboldSettings:dragEnd()
    local drag = self.drag
    if not drag then return false end
    if drag.timer then
        UIManager:unschedule(drag.timer)
        drag.timer = nil
    end
    self.drag = nil
    if drag.moved and drag.item.source == "home_top" then broadcastChange() end
    self:refreshList()
    return true
end

-- "Menu search" in KOReader's menus sends this event, which only KOReader's own menu
-- window listens to; here it opens the search of the pages of KOReader's menus.
function KoboldSettings:onShowMenuSearch()
    return require("kobold.ui.koreader_pages").search(self)
end

function KoboldSettings:itemAt(pos)
    for _i, hit in ipairs(self.hits or {}) do
        if pos:intersectWith(hit.rect) then return hit.item, hit.zone, hit.rect end
    end
    return nil
end

-- A tapped row turns black for a moment (its text and icons come out white), and then does
-- what it does. The band runs the whole width of the screen, so it reaches the edges
-- whatever the margins of the list (up to the page bar, when there is one). It is painted by
-- inverting the row as it is drawn, so everything in it -- the svg icons, the switch, the
-- chevron -- is inverted too. (The grip of a chip row does nothing on a tap, so it does
-- not light up.)
local PRESS_S = 0.15

function KoboldSettings:pressBand()
    local pr = self.pressed
    return pr and Geom:new{ x = 0, y = pr.y, w = self.rule_w or self.dimen.w, h = pr.h } or nil
end

function KoboldSettings:pressThen(item, zone, rect)
    if self.pressing then return end
    if not rect or (item.kind == "chip" and zone == "grip") then
        self:activate(item, zone)
        return
    end
    self.pressing = true
    self.pressed = { y = rect.y, h = rect.h }
    UIManager:setDirty(self, "ui", self:pressBand())
    UIManager:forceRePaint()
    UIManager:scheduleIn(PRESS_S, function()
        local band = self:pressBand()
        self.pressing = false
        self.pressed = nil
        if self.closed then return end
        local before = self[1]
        self:activate(item, zone)
        -- what the row did did not redraw the page (it opened another window, ...):
        -- the band is cleared here
        if not self.closed and self[1] == before and band then
            UIManager:setDirty(self, "ui", band)
        end
    end)
end

function KoboldSettings:init()
    local W, H = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = W, h = H }
    self.history = {}
    self.current_view = "root"
    self.page = 1
    if Device:hasKeys() then
        self.key_events = {
            Back = { { Device.input.group.Back } },
            SettingsNextPage = { { Device.input.group.PgFwd } },
            SettingsPrevPage = { { Device.input.group.PgBack } },
        }
    end
    self.start_revision = KoboldPrefs.revision()

    -- The shared status bar, made once and reused on every redraw.
    self.status_bar = KoboldWidgets.sharedStatusBar(self)
    self[1] = self:build()

    -- One tap zone for the whole screen; the handler finds the button or row.
    KoboldTaps.add(self, "KoboldSettingsTap", 0, 0, W, H, function(ges)
        -- A drag whose release never came: this tap only lets the row go.
        if self.drag then
            if self.drag.timer then UIManager:unschedule(self.drag.timer) end
            self.drag = nil
            self:refreshList()
            return
        end
        if self.plus_rect and ges.pos:intersectWith(self.plus_rect) then
            self:activate(self.add_item)
            return
        end
        if ges.pos:intersectWith(self.search_rect) then
            self:onShowMenuSearch()
            return
        end
        if self.back_rect and ges.pos:intersectWith(self.back_rect) then
            self:popView()
            return
        end
        if ges.pos:intersectWith(self.close_rect) then
            self:onClose()
            return
        end
        if self.pages > 1 and ges.pos:intersectWith(self.bar_rect) then
            KoboldWidgets.pageBarTap(ges.pos.y - self.bar_rect.y, self.bar, function(p) self:goToPage(p) end)
            return
        end
        local item, zone, rect = self:itemAt(ges.pos)
        if item then self:pressThen(item, zone, rect) end
    end)

    self:registerTouchZones({
        -- Hold a row and drag it (see "Dragging rows" above).
        { id = "KoboldSettingsHold", ges = "hold", screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
          handler = function(ges) return self:dragStart(ges) end },
        { id = "KoboldSettingsHoldPan", ges = "hold_pan", screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
          handler = function(ges) return self:dragMove(ges) end },
        { id = "KoboldSettingsHoldRelease", ges = "hold_release", screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
          handler = function() return self:dragEnd() end },
        -- Swipe up for the next page, down for the previous one.
        {
            id = "KoboldSettingsSwipe",
            ges = "swipe",
            screen_zone = { ratio_x = 0, ratio_y = 0, ratio_w = 1, ratio_h = 1 },
            handler = function(ges)
                if ges.direction == "north" then
                    self:goToPage(self.page + 1)
                elseif ges.direction == "south" then
                    self:goToPage(self.page - 1)
                else
                    return false
                end
                return true
            end,
        },
    })

    -- Touch the side bar and slide the finger: the bar and the page follow it.
    KoboldWidgets.registerBarDrag(self, {
        rect = function() return self.pages > 1 and self.bar_rect or nil end,
        bar  = function() return self.bar end,
        top  = function() return self.bar_rect.y end,
        goTo = function(page) self:goToPage(page) end,
    })
end

-- The screen was rotated or resized: build the page again at the new size.
-- (The tap zones cover the whole screen, so they need no change.)
function KoboldSettings:relayout()
    self.dimen.w, self.dimen.h = Screen:getWidth(), Screen:getHeight()
    self.status_bar = KoboldWidgets.sharedStatusBar(self)
    self[1] = self:build()
end

function KoboldSettings:paintTo(bb, x, y)
    -- Painted before the rotation event arrived: lay it out first.
    if not self.closed and KoboldMetrics.sizeChanged(self) then self:relayout() end
    InputContainer.paintTo(self, bb, x, y)
    -- the thin gray lines between groups of rows, from edge to edge
    if self.rules and #self.rules > 0 then
        local rw, rh = self.rule_w or self.dimen.w, self.rule_h or 1
        for _i, ry in ipairs(self.rules) do
            bb:paintRect(x, y + ry, rw, rh, Blitbuffer.COLOR_LIGHT_GRAY)
        end
    end
    -- the row being pressed: black, with its text and icons inverted to white
    local pr = self.pressed
    if pr then
        bb:invertRect(x, y + pr.y, self.rule_w or self.dimen.w, pr.h)
    end
end

function KoboldSettings:refresh()
    if self.closed then return end
    self[1] = self:build()
    UIManager:setDirty(self, "ui", self.dimen)
end

-- The X and the last Back close the whole window. After a change the screen
-- below refreshes in full, clearing what the quick redraws left behind.
function KoboldSettings:onClose()
    if self.closed then return true end
    self.closed = true
    if KoboldPrefs.revision() ~= self.start_revision then
        UIManager:close(self, "full")
    else
        UIManager:close(self, "ui", self.dimen)
    end
    return true
end

-- `view` (optional): a page to open straight on, e.g. "shelves"; Back goes to the
-- main list from there.
-- `opts.kor_first`: the first row of the main screen is KOReader's settings.
function KoboldSettings.show(view, opts)
    local w = KoboldSettings:new{ kor_first = opts and opts.kor_first }
    if type(view) == "string" and view ~= "root" then
        w.history = { "root" }
        w.current_view = view
        w.page = 1
        w[1] = w:build()
    end
    UIManager:show(w, "ui", w.dimen)
    return w
end

return KoboldSettings
