-- kobold/ui/actions.lua — Kobold
-- KOReader actions (the ones gestures and profiles can run, including those
-- other plugins register) for Kobold's tap targets: listing them for a
-- picker, and running one by id.
--
-- Two kinds of action:
--   * simple: a plain event with nothing to choose (Toggle night mode);
--   * with a value: KOReader asks for one when it is added to a gesture (Set
--     frontlight brightness -> a number, Set screen rotation -> one of a
--     list). The value is chosen when the action is made and kept with it
--     (see action_flow.lua); run(id, ui, value) runs it with that value.

local Event           = require("ui/event")
local UIManager       = require("ui/uimanager")
local _               = require("kobold.i18n")

local KoboldActions = {}

-- KOReader keeps its action table private inside the dispatcher module. Its
-- registerAction function closes over it, so it is read from there. Returns
-- the table, or nil when this KOReader build is laid out differently.
local function actionTable()
    local ok, Dispatcher = pcall(require, "dispatcher")
    if not ok or not Dispatcher or not Dispatcher.registerAction then return nil end
    pcall(function() Dispatcher:init() end)
    local i = 1
    while true do
        local name, value = debug.getupvalue(Dispatcher.registerAction, i)
        if not name then return nil end
        if name == "settingsList" and type(value) == "table" then return value end
        i = i + 1
    end
end

-- A runnable action: a plain event with no value to choose.
local function isSimple(def)
    return type(def) == "table" and def.title and def.event and def.category == "none"
        and (def.condition == nil or def.condition == true)
end

-- ── Actions with a value ───────────────────────────────────────────────────
-- KOReader's categories "string" (one of a list: args, with their names in
-- toggle) and "absolutenumber" / "incrementalnumber" (a number between min and
-- max) ask for a value. Others are left out, as their value cannot be chosen
-- from a list or a number.
local function evaluate(v)
    if type(v) == "function" then
        local ok, r = pcall(v)
        return ok and r or nil
    end
    return v
end

-- The choices of a "string" action: { { value, label }, ... }, or nil.
local function choicesOf(def)
    if type(def) ~= "table" or def.category ~= "string" then return nil end
    local args, toggle = def.args, def.toggle
    if type(def.args_func) == "function" then
        local ok, a, t = pcall(def.args_func)
        if ok and type(a) == "table" then
            args, toggle = a, (type(t) == "table" and t or a)
        end
    end
    if type(args) ~= "table" or #args == 0 then return nil end
    local out = {}
    for i, v in ipairs(args) do
        local label = type(toggle) == "table" and toggle[i] or v
        out[#out + 1] = { value = v, label = tostring(label) }
    end
    return out
end

-- The range of a number action: { min, max, default, step, unit }, or nil.
local function rangeOf(def)
    if type(def) ~= "table" then return nil end
    if def.category ~= "absolutenumber" and def.category ~= "incrementalnumber" then return nil end
    local min, max = tonumber(evaluate(def.min)), tonumber(evaluate(def.max))
    if not (min and max and max >= min) then return nil end
    local default = tonumber(evaluate(def.default))
    if not default or default < min or default > max then default = min end
    local step = tonumber(evaluate(def.step)) or 1
    if step <= 0 then step = 1 end
    local unit = evaluate(def.unit)
    return { min = min, max = max, default = default, step = step,
        unit = type(unit) == "string" and unit ~= "" and unit or nil }
end

-- A usable action that asks for a value: "choice" (one of a list) or "number".
local function valueKindOf(def)
    if not (type(def) == "table" and def.title and def.event
        and (def.condition == nil or def.condition == true)) then
        return nil
    end
    if choicesOf(def) then return "choice" end
    if rangeOf(def) then return "number" end
    return nil
end

-- "choice", "number" or nil (a simple action, or one that is not offered).
function KoboldActions.valueKind(id)
    return valueKindOf((actionTable() or {})[id])
end

-- { { value, label }, ... } of a "choice" action.
function KoboldActions.choices(id)
    return choicesOf((actionTable() or {})[id])
end

-- { min, max, default, step, unit } of a "number" action.
function KoboldActions.range(id)
    return rangeOf((actionTable() or {})[id])
end

-- A value in words: the name of the choice, or the number with its unit.
function KoboldActions.valueText(id, value)
    local def = (actionTable() or {})[id]
    local choices = choicesOf(def)
    if choices then
        for _i, ch in ipairs(choices) do
            if ch.value == value then return ch.label end
        end
        return tostring(value)
    end
    local r = rangeOf(def)
    if r and r.unit then
        return tostring(value) .. (r.unit == "%" and "" or " ") .. r.unit
    end
    return tostring(value)
end

-- Simple actions, sorted by title: { { id, title }, ... }. With `with_values`
-- the actions that ask for a value too, marked value_kind = "choice" / "number".
local function collect(with_values)
    local out = {}
    for id, def in pairs(actionTable() or {}) do
        if isSimple(def) then
            out[#out + 1] = { id = id, title = tostring(def.title) }
        elseif with_values then
            local kind = valueKindOf(def)
            if kind then
                out[#out + 1] = { id = id, title = tostring(def.title), value_kind = kind }
            end
        end
    end
    table.sort(out, function(a, b) return a.title:lower() < b.title:lower() end)
    return out
end

-- Every simple action, sorted by title: { { id, title }, ... }.
function KoboldActions.list()
    return collect(false)
end

-- ── Categories ─────────────────────────────────────────────────────────────
-- The same classification KOReader gives its actions in the gesture / profile
-- menus: each action says in which sections it appears (general, device, screen,
-- filemanager, reader, rolling, paging). The titles are KOReader's own, so they
-- come out in the language KOReader is in.
local SECTION_ICONS = {
    { "general", "settings-2" },
    { "device", "zap" },
    { "screen", "brightness" },
    { "filemanager", "folder" },
    { "reader", "book-open-text" },
    { "rolling", "type" },
    { "paging", "image" },
}

local function sectionTitle(key)
    if key == "general" then return _("General")
    elseif key == "device" then return _("Device")
    elseif key == "screen" then return _("Screen and lights")
    elseif key == "filemanager" then return _("File browser")
    elseif key == "reader" then return _("Reader")
    elseif key == "rolling" then return _("Reflowable documents (epub, fb2, txt…)")
    elseif key == "paging" then return _("Fixed layout documents (pdf, djvu, pics…)")
    end
    return key
end

-- The simple actions grouped in KOReader's order of sections:
-- { { key, title, icon, items = { { id, title }, ... } }, ... }. An action can be
-- in more than one section, as in KOReader. What no section claims goes last,
-- under "Other", so no action is left out. Sections with nothing in them are not
-- listed. With opts.values the actions that ask for a value are in too.
function KoboldActions.sections(opts)
    local all = collect(opts and opts.values)
    local defs = actionTable() or {}
    local out, used = {}, {}
    for _i, s in ipairs(SECTION_ICONS) do
        local items = {}
        for _j, a in ipairs(all) do
            local def = defs[a.id]
            if def and def[s[1]] == true then
                items[#items + 1] = a
                used[a.id] = true
            end
        end
        if #items > 0 then
            out[#out + 1] = { key = s[1], title = sectionTitle(s[1]), icon = s[2], items = items }
        end
    end
    local rest = {}
    for _i, a in ipairs(all) do
        if not used[a.id] then rest[#rest + 1] = a end
    end
    if #rest > 0 then
        out[#out + 1] = { key = "other", title = _("Other"), icon = "list", items = rest }
    end
    return out
end

-- Title of action `id`, or the id itself when it is not registered.
function KoboldActions.title(id)
    local def = (actionTable() or {})[id]
    return def and def.title and tostring(def.title) or tostring(id)
end

-- ── On / off state ─────────────────────────────────────────────────────────
-- Some actions toggle something: night mode, the frontlight, Wi-Fi, the
-- accelerometer. They are told by the event they send; each has a function
-- that says whether the thing is on now. An action that is not here has no
-- state (it just does something), unless a plugin says it has one (see state()).
local STATE = {
    ToggleNightMode = function()
        return G_reader_settings:isTrue("night_mode")
    end,
    ToggleFrontlight = function()
        local Device = require("device")
        local powerd = Device:getPowerDevice()
        if powerd and type(powerd.isFrontlightOn) == "function" then return powerd:isFrontlightOn() end
        if powerd and type(powerd.frontlightIntensity) == "function" then
            return (tonumber(powerd:frontlightIntensity()) or 0) > 0
        end
    end,
    ToggleGSensor = function()
        return G_reader_settings:nilOrFalse("input_ignore_gsensor")
    end,
    ToggleWifi = function()
        return require("ui/network/manager"):isWifiOn()
    end,
}

-- Whether the thing action `id` toggles is on now: true or false; nil when the
-- action has no on / off state.
function KoboldActions.state(id)
    local def = (actionTable() or {})[id]
    if not (def and def.event) then return nil end
    local fn = STATE[def.event]
    if fn then
        local ok, value = pcall(fn)
        if ok and value ~= nil then return value and true or false end
        return nil
    end
    -- Toggles that plugins add (FileBrowser Plus, ZenFM, ...): see data/plugins.lua
    local ok, value = pcall(function()
        return require("kobold.data.plugins").stateOfEvent(def.event, id)
    end)
    if ok and value ~= nil then return value and true or false end
    return nil
end

-- Runs action `id`. Its event goes to `ui` (the reader, when it is run from
-- inside a book) or else to the file manager, which passes it to KOReader's
-- modules and plugins (statistics, cloud storage, ...). Sending it through
-- UIManager would hand it to the top widget, a Kobold screen, which does not
-- handle it. Anything it opens shows above Kobold.
-- `value` is for the actions that ask for one (see above).

-- An action with a value goes through KOReader's own Dispatcher, which knows how
-- each kind of value is turned into an event. The Dispatcher sends its events
-- with UIManager:sendEvent (to the top widget); for this one call they are sent
-- to `fm` instead, as a simple action's are.
local function runWithValue(id, value, fm)
    local ok_d, Dispatcher = pcall(require, "dispatcher")
    if ok_d and Dispatcher and type(Dispatcher.execute) == "function" then
        local original = UIManager.sendEvent
        UIManager.sendEvent = function(_self, event)
            return fm:handleEvent(event)
        end
        local ok, err = pcall(Dispatcher.execute, Dispatcher, { [id] = value })
        UIManager.sendEvent = original
        return ok, err
    end
    local def = (actionTable() or {})[id]
    return pcall(function() fm:handleEvent(Event:new(def.event, value)) end)
end

function KoboldActions.run(id, ui, value)
    local def = (actionTable() or {})[id]
    local valued = valueKindOf(def) ~= nil
    -- A book parked under KiKome has no file browser: it is made now.
    local fm = (isSimple(def) or valued) and (ui or require("kobold.ui.park").fm()) or nil
    if not (fm and (isSimple(def) or valued)) then
        require("kobold.ui.toast").error(_("This action is not available: ") .. tostring(id))
        return false
    end
    if valued and value == nil then
        require("kobold.ui.toast").error(_("This action needs a value: ") .. tostring(id))
        return false
    end
    local ok, err
    if valued then
        ok, err = runWithValue(id, value, fm)
    else
        ok, err = pcall(function() fm:handleEvent(Event:new(def.event, def.arg)) end)
    end
    if not ok then
        require("kobold.ui.toast").error(_("The action failed: ") .. tostring(err))
    end
    return ok
end

return KoboldActions
