-- kobold/ui/action_flow.lua — KiKome
-- The screens for making and changing custom actions (data/custom_actions.lua),
-- all in KiKome's own pickers: a sheet for the kind (a KOReader action, a menu of
-- KOReader, a plugin), the list picker for what it runs (one or several: with several, a sheet asks how they run, a menu or one
-- after another), the rename prompt (with KiKome's keyboard) for the name and the icon
-- picker (icon_picker.lua) for the icon. Every function calls `on_change` once
-- something was saved, so whoever shows the actions can draw them again.
--
--   Flow.add(on_change)                 new action: what it runs, name, icon
--   Flow.rename(c, on_change)
--   Flow.changeIcon(c, on_change)
--   Flow.changeTarget(c, on_change)     what it runs
--   Flow.confirmDelete(c, on_change)
--   Flow.menu{ screen, anchor, align, action = c, on_change }
--                                        the small menu of holding a tile (on the
--                                        Actions chip of Home)
--
-- `c` is an action as CustomActions.list() gives it.

local UIManager     = require("ui/uimanager")
local _             = require("kobold.i18n")
local CustomActions = require("kobold.data.custom_actions")
local IconPicker    = require("kobold.ui.icon_picker")
local ListPicker    = require("kobold.ui.list_picker")
local OptionSheet   = require("kobold.ui.option_sheet")
local RenamePrompt  = require("kobold.ui.rename_prompt")
local Toast         = require("kobold.ui.toast")

local Flow = {}

local function call(fn, ...) if fn then fn(...) end end

-- The next screen opens a moment after the one before it closed.
local function later(fn) UIManager:nextTick(fn) end

-- ── What it runs ───────────────────────────────────────────────────────────
-- The choices of one kind, as { id, title, sub, target } for the list picker.
local function targetChoices(kind)
    local out = {}
    if kind == "action" then
        for _i, a in ipairs(require("kobold.ui.actions").list()) do
            out[#out + 1] = {
                id = a.id, title = a.title, sub = a.id,
                target = { kind = "action", action = a.id, title = a.title },
            }
        end
    else
        for _i, e in ipairs(require("kobold.data.plugins").list()) do
            out[#out + 1] = {
                id = e.module .. "\0" .. e.entry, title = e.title, sub = e.module,
                target = { kind = "plugin", module = e.module, entry = e.entry, title = e.title },
            }
        end
    end
    return out
end

-- The ids `c` already runs among the choices of its kind, in order (to start with
-- them ticked). An action that runs several things has them all.
local function currentChoiceIds(c, kind)
    local ids = {}
    if not c then return ids end
    local function add(step)
        if step.kind ~= kind then return end
        if kind == "action" then
            ids[#ids + 1] = step.action
        else
            ids[#ids + 1] = step.module .. "\0" .. step.entry
        end
    end
    if c.kind == "multi" then
        for _i, st in ipairs(c.steps or {}) do add(st) end
    else
        add(c)
    end
    return ids
end

-- The values `c` already runs its actions with: { [action id] = value }, for the
-- actions that ask for one (to start with them chosen).
local function currentValues(c)
    local values = {}
    if not c then return values end
    local function add(step)
        if step.kind == "action" and step.value ~= nil then values[step.action] = step.value end
    end
    if c.kind == "multi" then
        for _i, st in ipairs(c.steps or {}) do add(st) end
    else
        add(c)
    end
    return values
end

local function indexOf(list, id)
    for i, v in ipairs(list) do
        if v == id then return i end
    end
    return nil
end

-- Ticks `id`, or lets it go when it was ticked. The order of the list is the order
-- they were ticked in: the order a sequence runs them.
local function toggleId(list, id)
    local i = indexOf(list, id)
    if i then table.remove(list, i) else list[#list + 1] = id end
end

-- Several were chosen: how should they run? A menu to tap the one wanted, or one
-- after another.
local function chooseMode(on_mode)
    OptionSheet.show{
        title = _("How should they run?"),
        rows = {
            {
                options = {
                    { id = "menu", label = _("Show a menu"), icon = "list" },
                    { id = "sequence", label = _("One after another"), icon = "play" },
                },
                close = true,
                on_pick = function(mode)
                    later(function() on_mode(mode) end)
                end,
            },
        },
    }
end

-- What was ticked, as the one target the rest of the flow works with: the target
-- itself when there is one, else a "multi" target after asking how they run.
local function finishPick(targets, on_pick)
    if #targets == 1 then return on_pick(targets[1]) end
    chooseMode(function(mode)
        local titles = {}
        for _i, t in ipairs(targets) do titles[#titles + 1] = t.title end
        on_pick({ kind = "multi", mode = mode, steps = targets, title = table.concat(titles, " + ") })
    end)
end

-- The value of an action that asks for one. A number: KOReader's number dialog,
-- between the limits the action has. One of a list: a list screen with the
-- choices (their names are KOReader's), the current one ticked; tapping one picks
-- it and "Use value" confirms. on_value(value) runs once it is confirmed.
local function askValue(a, current, on_value)
    local Actions = require("kobold.ui.actions")
    if a.value_kind == "number" then
        local r = Actions.range(a.id)
        if not r then return end
        local start = tonumber(current) or r.default
        require("kobold.ui.editors").number({
            title = a.title, value = start, min = r.min, max = r.max, step = r.step,
            default = r.default, unit = r.unit,
            precision = (r.step ~= math.floor(r.step)) and "%.2f" or nil,
        }, function(v) on_value(v) end)
        return
    end
    local choices = Actions.choices(a.id) or {}
    local function same(i, v)
        return choices[i] ~= nil and v ~= nil and choices[i].value == v
    end
    ListPicker.show{
        title = a.title,
        action_label = _("Use value"),
        subtitle = _("Choose a value"),
        empty_text = _("This action has no values to choose from."),
        state = { value = current },
        rows = function(picker)
            local rows = {}
            for i, ch in ipairs(choices) do
                rows[#rows + 1] = {
                    id = i, text = ch.label, icon = "play",
                    marker = "tick", selected = same(i, picker.state.value),
                }
            end
            return rows
        end,
        can_finish = function(picker) return picker.state.value ~= nil end,
        on_tap = function(row, picker)
            picker.state.value = choices[row.id].value
            picker:reload()
        end,
        on_finish = function(picker)
            local v = picker.state.value
            if v ~= nil then later(function() on_value(v) end) end
        end,
    }
end

-- KOReader actions, by the classification KOReader gives them (General, Device,
-- Screen and lights, ...): a list of those sections first, the actions of one
-- section when it is tapped. It is one screen: "All categories" goes back. What
-- is ticked stays ticked while moving between sections. on_pick(target) runs
-- once "Next" is tapped.
local function pickAction(c, on_pick)
    local Actions = require("kobold.ui.actions")
    local sections = Actions.sections({ values = true })
    local by_key, by_id = {}, {}
    for _i, s in ipairs(sections) do
        by_key[s.key] = s
        for _j, a in ipairs(s.items) do
            by_id[a.id] = by_id[a.id] or {
                id = a.id, title = a.title, value_kind = a.value_kind,
                target = { kind = "action", action = a.id, title = a.title },
            }
        end
    end
    local picked = currentChoiceIds(c, "action")
    local values = currentValues(c)
    -- changing what an action runs opens on the section of the first one it runs
    local open_key
    if picked[1] then
        for _i, s in ipairs(sections) do
            for _j, a in ipairs(s.items) do
                if a.id == picked[1] then open_key = s.key break end
            end
            if open_key then break end
        end
    end
    local function countText(n)
        if n == 1 then return _("1 action") end
        return string.format(_("%d actions"), n)
    end
    ListPicker.show{
        title = _("KOReader action"),
        action_label = _("Next"),
        empty_text = _("No KOReader actions were found."),
        state = { picked = picked, values = values, section = open_key },
        subtitle = function(picker)
            local s = by_key[picker.state.section]
            return s and s.title or nil
        end,
        count = function(picker) return #picker.state.picked end,
        rows = function(picker)
            local rows = {}
            local list = picker.state.picked
            local s = by_key[picker.state.section]
            if not s then
                for _i, sec in ipairs(sections) do
                    local k = 0
                    for _j, a in ipairs(sec.items) do
                        if indexOf(list, a.id) then k = k + 1 end
                    end
                    local sub = countText(#sec.items)
                    if k > 0 then sub = sub .. " \u{00B7} " .. string.format(_("%d selected"), k) end
                    rows[#rows + 1] = {
                        id = "section:" .. sec.key, text = sec.title, sub = sub,
                        icon = sec.icon, marker = "chevron", section = sec.key,
                    }
                end
                return rows
            end
            rows[#rows + 1] = { id = "__up", icon = "arrow-left", text = _("All categories"), up = true }
            for _i, a in ipairs(s.items) do
                local at = indexOf(list, a.id)
                -- an action that asks for a value shows the one chosen (or that it
                -- needs one); tapping it asks for the value
                local small = a.id
                if a.value_kind then
                    local v = picker.state.values[a.id]
                    local shown = (at and v ~= nil) and Actions.valueText(a.id, v) or _("Needs a value")
                    small = shown .. " \u{00B7} " .. a.id
                end
                rows[#rows + 1] = {
                    id = a.id, text = a.title,
                    icon = a.value_kind and "settings-2" or "play",
                    -- with several ticked, each shows its place: the order they run in
                    sub = (at and #list > 1) and ("#" .. at .. " \u{00B7} " .. small) or small,
                    marker = (a.value_kind and not at) and "chevron" or "tick",
                    selected = (at ~= nil),
                }
            end
            return rows
        end,
        can_finish = function(picker) return #picker.state.picked > 0 end,
        on_tap = function(row, picker)
            if row.up then
                picker.state.section = nil
                picker:reload(true)
            elseif row.section then
                picker.state.section = row.section
                picker:reload(true)
            else
                local item = by_id[row.id]
                if item and item.value_kind and not indexOf(picker.state.picked, row.id) then
                    -- not chosen yet: ask for its value first
                    askValue(item, picker.state.values[row.id], function(v)
                        picker.state.values[row.id] = v
                        if not indexOf(picker.state.picked, row.id) then
                            picker.state.picked[#picker.state.picked + 1] = row.id
                        end
                        picker:reload()
                    end)
                else
                    toggleId(picker.state.picked, row.id)
                    if item and item.value_kind then picker.state.values[row.id] = nil end
                    picker:reload()
                end
            end
        end,
        on_finish = function(picker)
            local targets = {}
            for _i, id in ipairs(picker.state.picked) do
                local ch = by_id[id]
                if ch and ch.value_kind then
                    local v = picker.state.values[id]
                    if v ~= nil then
                        targets[#targets + 1] = {
                            kind = "action", action = id, value = v,
                            title = ch.title .. ": " .. Actions.valueText(id, v),
                        }
                    end
                elseif ch then
                    targets[#targets + 1] = ch.target
                end
            end
            if #targets > 0 then later(function() finishPick(targets, on_pick) end) end
        end,
    }
end

-- KOReader's own menus (Settings, Tools, Network, ...): its tabs first, then what is
-- inside the one tapped, as deep as it goes: menus (a chevron) and settings (a tick).
-- A setting ticked is run directly when the action runs (a switch is flipped, a choice
-- is made); a menu ticked is opened on its own (ui/koreader_menu.lua). One screen, as
-- for the actions: the first row of an open menu is that menu itself (tick it to open
-- it), the row above it goes back up one level. What is ticked stays ticked while
-- moving. `scope`: "book" to read the menu of the book that is open (it has tabs and
-- settings the library's does not), else the file browser's.
-- on_pick(target) runs once "Next" is tapped.
local SEP = "\0"

local function pathKey(path) return table.concat(path, SEP) end

-- Whether key `k` is `key` or something inside it.
local function insideKey(key, k) return k == key or k:sub(1, #key + 1) == key .. SEP end

local function slice(path, n)
    local out = {}
    for i = 1, n do out[i] = path[i] end
    return out
end

-- The key of a setting inside the menu at `path`: it starts with the key of the menu so
-- that "selected inside" counts it, and cannot be the key of a menu.
local function settingKey(path, spec)
    return pathKey(path) .. SEP .. "\1" .. (spec.id or ("text:" .. spec.text))
end

local function pickMenu(c, on_pick, scope)
    local Menus = require("kobold.data.koreader_menu")
    local menus
    if scope == "book" and Menus.readerMenu() then
        menus = { Menus.readerMenu() }
    else
        menus = require("kobold.ui.koreader_menu").menus(nil)
    end
    Menus.forget()
    local roots = Menus.roots(menus)
    -- picked: the keys of the menus ticked, in order; known[key]: their path and name;
    -- stack: the menus that are open, the last one is the one on screen
    local st = { picked = {}, known = {}, stack = {} }

    -- what `c` runs already starts ticked
    local function add(step)
        if step.kind ~= "menu" or type(step.path) ~= "table" then return end
        local key = step.row and settingKey(step.path, step.row) or pathKey(step.path)
        if indexOf(st.picked, key) then return end
        st.picked[#st.picked + 1] = key
        st.known[key] = {
            path = step.path, row = step.row,
            title = (step.row and step.row.title) or step.title or step.target or step.path[#step.path],
        }
    end
    if c then
        if c.kind == "multi" then
            for _i, step in ipairs(c.steps or {}) do add(step) end
        else
            add(c)
        end
    end

    -- changing what it runs opens on the menu that holds the first one
    local first = st.known[st.picked[1]]
    local depth = first and (first.row and #first.path or #first.path - 1) or 0
    if first and depth >= 1 then
        for k = 1, depth do
            local prefix = slice(first.path, k)
            local item = Menus.find(prefix, menus)
            if not item then st.stack = {} break end
            st.stack[#st.stack + 1] = { path = prefix, title = Menus.title(item) or prefix[k], item = item }
        end
    end

    -- the row of a menu inside the open one: a tick when nothing is inside it, else a
    -- chevron that opens it
    local function rowFor(node, base)
        local path = slice(base, #base)
        path[#path + 1] = node.id
        local key = pathKey(path)
        st.known[key] = { path = path, title = node.title }
        local icon = node.icon or "settings-2"
        if Menus.hasEntries(node.item) then
            local n = 0
            for _i, k in ipairs(st.picked) do
                if insideKey(key, k) then n = n + 1 end
            end
            return {
                id = "go:" .. key, text = node.title, icon = icon, marker = "chevron",
                sub = n > 0 and string.format(_("%d selected"), n) or nil,
                go = { path = path, title = node.title, item = node.item },
            }
        end
        local at = indexOf(st.picked, key)
        return {
            id = key, key = key, text = node.title, icon = icon, marker = "tick",
            selected = (at ~= nil),
            sub = (at and #st.picked > 1) and ("#" .. at) or nil,
        }
    end

    -- the row of a setting inside the open menu: a tick
    local function settingRow(leaf, base)
        local spec = { id = leaf.id, text = leaf.text, title = leaf.title }
        local key = settingKey(base, spec)
        st.known[key] = { path = slice(base, #base), row = spec, title = leaf.title }
        local at = indexOf(st.picked, key)
        return {
            id = key, key = key, text = leaf.title, icon = "play", marker = "tick",
            selected = (at ~= nil),
            sub = (at and #st.picked > 1) and ("#" .. at) or nil,
        }
    end

    ListPicker.show{
        title = _("KOReader menu"),
        action_label = _("Next"),
        empty_text = _("No KOReader menus were found."),
        state = st,
        subtitle = function()
            local frame = st.stack[#st.stack]
            return frame and frame.title or nil
        end,
        count = function() return #st.picked end,
        rows = function()
            local rows = {}
            local frame = st.stack[#st.stack]
            if not frame then
                for _i, r in ipairs(roots) do rows[#rows + 1] = rowFor(r, {}) end
                return rows
            end
            local above = st.stack[#st.stack - 1]
            rows[#rows + 1] = {
                id = "__up", icon = "arrow-left", up = true,
                text = above and above.title or _("All categories"),
            }
            local key = pathKey(frame.path)
            st.known[key] = { path = frame.path, title = frame.title }
            local at = indexOf(st.picked, key)
            rows[#rows + 1] = {
                id = key, key = key, text = frame.title, sub = _("Open this menu"),
                icon = "settings-2", marker = "tick", selected = (at ~= nil),
            }
            for _i, node in ipairs(Menus.submenus(frame.item)) do
                rows[#rows + 1] = rowFor(node, frame.path)
            end
            for _i, leaf in ipairs(Menus.leaves(frame.item)) do
                rows[#rows + 1] = settingRow(leaf, frame.path)
            end
            return rows
        end,
        can_finish = function() return #st.picked > 0 end,
        on_tap = function(row, picker)
            if row.up then
                table.remove(st.stack)
                picker:reload(true)
            elseif row.go then
                st.stack[#st.stack + 1] = row.go
                picker:reload(true)
            elseif row.key then
                toggleId(st.picked, row.key)
                picker:reload()
            end
        end,
        on_finish = function()
            local targets = {}
            for _i, key in ipairs(st.picked) do
                local k = st.known[key]
                if k then
                    targets[#targets + 1] = { kind = "menu", path = k.path, row = k.row, title = k.title }
                end
            end
            if #targets > 0 then later(function() finishPick(targets, on_pick) end) end
        end,
    }
end

-- A full-screen list of every KOReader action (by section), or every plugin entry.
-- on_pick(target) runs once "Next" is tapped.
local function pickFrom(kind, c, on_pick, scope)
    if kind == "action" then return pickAction(c, on_pick) end
    if kind == "menu" then return pickMenu(c, on_pick, scope) end
    local choices = targetChoices(kind)
    local by_id = {}
    for _i, ch in ipairs(choices) do by_id[ch.id] = ch end
    ListPicker.show{
        title = _("Plugin"),
        action_label = _("Next"),
        empty_text = _("No plugins with menu entries were found."),
        state = { picked = currentChoiceIds(c, kind) },
        count = function(picker) return #picker.state.picked end,
        rows = function(picker)
            local rows = {}
            local list = picker.state.picked
            for _i, ch in ipairs(choices) do
                local at = indexOf(list, ch.id)
                rows[#rows + 1] = {
                    id = ch.id, text = ch.title,
                    sub = (at and #list > 1) and ("#" .. at .. " \u{00B7} " .. ch.sub) or ch.sub,
                    icon = "package", marker = "tick", selected = (at ~= nil),
                }
            end
            return rows
        end,
        can_finish = function(picker) return #picker.state.picked > 0 end,
        on_tap = function(row, picker)
            toggleId(picker.state.picked, row.id)
            picker:reload()
        end,
        on_finish = function(picker)
            local targets = {}
            for _i, id in ipairs(picker.state.picked) do
                local ch = by_id[id]
                if ch then targets[#targets + 1] = ch.target end
            end
            if #targets > 0 then later(function() finishPick(targets, on_pick) end) end
        end,
    }
end

-- KOReader has one menu for the library and another for a book. When a book is open
-- (or parked under KiKome) both can be read, so ask which one; with none open only the
-- library's can.
local function chooseMenuScope(on_scope)
    local function row(id, label, icon)
        return {
            options = { { id = id, label = label, icon = icon } },
            close = true,
            on_pick = function(scope) later(function() on_scope(scope) end) end,
        }
    end
    OptionSheet.show{
        title = _("Which KOReader menu?"),
        rows = {
            row("library", _("Library menu"), "home"),
            row("book", _("Book menu"), "book-open-text"),
        },
    }
end

-- Step 1: KOReader action, a menu of KOReader or a plugin, then the list of that kind.
-- One pill per row: the three names do not fit side by side on a phone.
local function chooseTarget(c, on_pick)
    local function row(id, label, icon)
        return {
            options = { { id = id, label = label, icon = icon } },
            close = true,
            on_pick = function(kind)
                if kind == "menu" and require("kobold.data.koreader_menu").readerMenu() then
                    later(function() chooseMenuScope(function(scope) pickFrom(kind, c, on_pick, scope) end) end)
                else
                    later(function() pickFrom(kind, c, on_pick) end)
                end
            end,
        }
    end
    OptionSheet.show{
        title = _("What should it run?"),
        rows = {
            row("action", _("KOReader action"), "play"),
            row("menu", _("KOReader menu"), "settings-2"),
            row("plugin", _("Plugin"), "package"),
        },
    }
end

-- ── Name and icon ──────────────────────────────────────────────────────────
local function askName(default, save_text, on_save)
    RenamePrompt.show{
        title = _("Action name"), text = default or "", placeholder = _("Name"),
        save_text = save_text, allow_unchanged = true, on_save = on_save,
    }
end

local function askIcon(current, none_label, on_finish)
    IconPicker.show{
        title = _("Choose an icon"), action_label = _("Use icon"),
        none_label = none_label, current = current, on_finish = on_finish,
    }
end

local function saved(c, message, on_change)
    if CustomActions.save(c) then
        if message then Toast.show(message) end
    else
        Toast.error(_("The action could not be saved."))
    end
    call(on_change)
end

-- ── The flows ──────────────────────────────────────────────────────────────
function Flow.add(on_change)
    chooseTarget(nil, function(target)
        askName(target.title, _("Next"), function(name)
            later(function()
                askIcon(nil, _("Skip"), function(spec)
                    saved({
                        name = name, icon = spec, kind = target.kind, action = target.action,
                        value = target.value, module = target.module, entry = target.entry, target = target.title,
                        mode = target.mode, steps = target.steps, path = target.path, row = target.row,
                    }, _("Action added."), on_change)
                end)
            end)
        end)
    end)
end

function Flow.rename(c, on_change)
    askName(c.name, _("Save"), function(name)
        c.name = name
        saved(c, nil, on_change)
    end)
end

function Flow.changeIcon(c, on_change)
    askIcon(c.icon, _("Default icon"), function(spec)
        c.icon = spec
        saved(c, nil, on_change)
    end)
end

function Flow.changeTarget(c, on_change)
    chooseTarget(c, function(target)
        c.kind, c.action, c.value = target.kind, target.action, target.value
        c.module, c.entry, c.target = target.module, target.entry, target.title
        -- several: the mode they were just asked for; one: keeps the "show a menu" choice
        -- (nothing is asked for one)
        local mode = target.mode
        if target.kind ~= "multi" then mode = (c.mode == "menu") and "menu" or nil end
        c.mode, c.steps, c.path, c.row = mode, target.steps, target.path, target.row
        saved(c, _("Action updated."), on_change)
    end)
end

function Flow.confirmDelete(c, on_change)
    require("kobold.ui.confirm_sheet").show{
        title = _("Delete this action?"),
        message = c.name .. "\n" .. _("It is deleted for good. What it runs is not changed."),
        confirm_text = _("Delete"),
        on_confirm = function()
            CustomActions.delete(c.id)
            call(on_change)
        end,
    }
end

-- The small menu of holding a tile: Rename, Change icon, Change what it runs,
-- Move earlier / later (among the tiles Home shows), Hide from Home (the action
-- stays in Settings > Actions) and Delete.
function Flow.menu(o)
    local c, on_change = o.action, o.on_change
    local idx, count = nil, 0
    for i, a in ipairs(CustomActions.forChip("actions")) do
        count = i
        if a.id == c.id then idx = i end
    end
    local items = {
        { text = _("Rename"), icon = "pencil", action = function() Flow.rename(c, on_change) end },
        { text = _("Change icon"), icon = "image", action = function() Flow.changeIcon(c, on_change) end },
        { text = _("Change what it runs"), icon = "settings-2",
          action = function() Flow.changeTarget(c, on_change) end },
    }
    if idx and idx > 1 then
        items[#items + 1] = { text = _("Move earlier"), icon = "chevron-left",
            action = function() CustomActions.moveIn("actions", c.id, -1, true); call(on_change) end }
    end
    if idx and idx < count then
        items[#items + 1] = { text = _("Move later"), icon = "chevron-right",
            action = function() CustomActions.moveIn("actions", c.id, 1, true); call(on_change) end }
    end
    items[#items + 1] = { text = _("Hide from Home"), icon = { "square-minus", "minus" },
        action = function() CustomActions.setShown("actions", c.id, false); call(on_change) end }
    items[#items + 1] = { text = _("Delete"), icon = "trash-2",
        action = function() Flow.confirmDelete(c, on_change) end }
    require("kobold.ui.book_menu").show{
        screen = o.screen, anchor = o.anchor, align = o.align or "right", items = items,
    }
end

return Flow
