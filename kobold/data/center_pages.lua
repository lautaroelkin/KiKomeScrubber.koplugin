-- kobold/data/center_pages.lua — KiKome
-- The pages of the Action center (kobold/ui/menu_tab.lua): their order and which are
-- on. Stored in G_reader_settings, so the Action center and Settings > Action center
-- read the same list. The same model as data/tabs.lua (the Library's tabs).
--
--   CenterPages.list()           every page, in order (on and off): { id, label, enabled }
--   CenterPages.enabledList()    the pages on, in order
--   CenterPages.enabledIds()     the same, just the ids
--   CenterPages.isEnabled(id)
--   CenterPages.setEnabled(id, on)   false, "last" when it would leave no page on
--   CenterPages.move(id, dir)    dir = -1 (up) or 1 (down)
--   CenterPages.signature()      a string that changes when the pages change
--
-- The ids are the ones menu_tab.lua knows: "controls" (Quick settings), "book" (Current
-- book) and "recents" (Recent books).

local _ = require("kobold.i18n")

local M = {}

local KEY = "kikome_center_pages"

-- The pages and their names. Their order here is the order they start in.
local ORDER = { "controls", "book", "recents" }
local function labelOf(id)
    if id == "controls" then return _("Quick settings") end
    if id == "book" then return _("Current book") end
    if id == "recents" then return _("Recent books") end
end

local function readSaved()
    local ok, saved = pcall(function() return G_reader_settings:readSetting(KEY) end)
    return (ok and type(saved) == "table") and saved or {}
end

local function writeSaved(list)
    local out = {}
    for _i, p in ipairs(list) do out[#out + 1] = { id = p.id, enabled = p.enabled } end
    pcall(function() G_reader_settings:saveSetting(KEY, out) end)
    -- Open screens are told something changed (Settings checks this when it is painted).
    local ok, Prefs = pcall(require, "kobold.data.prefs")
    if ok and Prefs and Prefs.touch then Prefs.touch() end
end

function M.list()
    local out, seen = {}, {}
    for _i, e in ipairs(readSaved()) do
        if type(e) == "table" and type(e.id) == "string" and labelOf(e.id) and not seen[e.id] then
            seen[e.id] = true
            out[#out + 1] = { id = e.id, label = labelOf(e.id), enabled = (e.enabled ~= false) }
        end
    end
    -- Pages missing from the saved list (a new version, or nothing saved yet) go in their
    -- own order, on.
    for _i, id in ipairs(ORDER) do
        if not seen[id] then
            seen[id] = true
            out[#out + 1] = { id = id, label = labelOf(id), enabled = true }
        end
    end
    return out
end

function M.enabledList()
    local out = {}
    for _i, p in ipairs(M.list()) do
        if p.enabled then out[#out + 1] = p end
    end
    return out
end

function M.enabledIds()
    local out = {}
    for _i, p in ipairs(M.enabledList()) do out[#out + 1] = p.id end
    return out
end

function M.isEnabled(id)
    for _i, p in ipairs(M.list()) do
        if p.id == id then return p.enabled end
    end
    return false
end

local function countEnabled(list)
    local n = 0
    for _i, p in ipairs(list) do
        if p.enabled then n = n + 1 end
    end
    return n
end

function M.setEnabled(id, on)
    local list = M.list()
    for _i, p in ipairs(list) do
        if p.id == id then
            if not on and p.enabled and countEnabled(list) <= 1 then
                return false, "last"
            end
            p.enabled = on and true or false
            writeSaved(list)
            return true
        end
    end
    return false
end

function M.move(id, dir)
    local list = M.list()
    local idx
    for i, p in ipairs(list) do
        if p.id == id then idx = i; break end
    end
    if not idx then return false end
    local target = idx + dir
    if target < 1 or target > #list then return false end
    list[idx], list[target] = list[target], list[idx]
    writeSaved(list)
    return true
end

function M.signature()
    local parts = {}
    for _i, p in ipairs(M.list()) do
        parts[#parts + 1] = p.id .. (p.enabled and "+" or "-")
    end
    return table.concat(parts, "|")
end

return M
