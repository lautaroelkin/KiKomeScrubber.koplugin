-- kobold/ui/mybooks_collections.lua — Kobold
-- What the Library's collections can do, split out of mybooks.lua: the options
-- of a collection (rename, add books, remove), removing one book or the
-- selected books from a collection, and opening one. KOReader's own
-- collections (readcollection) hold the data; changes are written right away.
--
-- These are methods of the My Books screen: install() adds them to the class,
-- so they run with `self` as the screen, like the ones in mybooks.lua.

local ConfirmSheet      = require("kobold.ui.confirm_sheet")
local RenamePrompt      = require("kobold.ui.rename_prompt")
local Toast             = require("kobold.ui.toast")
local Clipboard         = require("kobold.data.clipboard")
local KoboldMyBooksData = require("kobold.data.mybooks")
local _                 = require("kobold.i18n")

local Methods = {}
local countText   -- "3 books"; given by mybooks.lua in install()

-- A small message that goes away by itself (toast.lua stacks several).
local function toast(text)
    Toast.show(text)
end

-- New collection: the full-screen editor (collection_editor.lua) asks for a
-- name and the books to put in it, creates it in KOReader's collections, then
-- opens it here.
function Methods:newCollection()
    local ok_rc, ReadCollection = pcall(require, "readcollection")
    if not ok_rc or not ReadCollection or not ReadCollection.addCollection then
        Toast.error(_("KOReader's collections are not available."))
        return
    end
    require("kobold.ui.collection_editor").show{
        mode = "new",
        title = _("New collection"),
        books = self.books,
        validate = function(name)
            if ReadCollection.coll and ReadCollection.coll[name] then
                return _("A collection with that name already exists.")
            end
        end,
        on_done = function(name, picked)
            local ok = pcall(function()
                ReadCollection:addCollection(name)
                if next(picked) then
                    ReadCollection:addItemsMultiple(picked, { [name] = true })
                end
                ReadCollection:write()
            end)
            if not ok then
                Toast.error(_("The collection could not be created."))
                return
            end
            self:openCollection(name)
        end,
    }
end

local function readCollection()
    local ok, ReadCollection = pcall(require, "readcollection")
    if ok and ReadCollection and ReadCollection.coll then return ReadCollection end
    return nil
end

-- The first book (its file) and how many books a collection holds, for the
-- header of its menu. The Library's groups carry them as `books` (each with
-- its `file`); Home's cards as `files`.
local function collectionBooks(group)
    if group.books then
        return group.books[1] and group.books[1].file, #group.books
    end
    if group.files then
        return group.files[1], #group.files
    end
    return nil, 0
end

-- Options for one collection, as a row of Kobold's own menu (book_menu.lua):
-- its name (a title that also opens it), Rename, Add to it and Remove.
-- `anchor` (a Geom) and `align` ("side", "left" or "right") say where the
-- menu points, as for a book. KOReader's built-in Favorites cannot be
-- renamed or removed, as in KOReader.
function Methods:showCollectionOptions(group, anchor, align)
    -- "Uncollected" is a list, not a collection: nothing to rename, add to
    -- or remove. Its menu opens it, or turns the list off (Settings brings it back).
    if group.no_collection then
        local items = {
            { text = group.name, icon = "book-marked", bold = true,
              action = function() self:openGroup(group) end },
            { text = _("Disable collection"), icon = { "square-minus", "trash-2" },
              action = function() self:confirmDisableUncollected() end },
        }
        local first, count = collectionBooks(group)
        require("kobold.ui.book_menu").show{
            items = items, screen = self, anchor = anchor,
            align = align ~= "side" and align or nil, side = align == "side",
            header = { kind = "collection", file = first, count = count },
        }
        return
    end
    local RC = readCollection()
    if not RC then return end
    local name = group.key
    local items = {
        { text = group.name, icon = "book-marked", bold = true,
          action = function() self:openGroup(group) end },
    }
    local editable = name ~= RC.default_collection_name
    -- Favorites and To be read are not removed: they are switched off (they
    -- leave Collections, and Settings brings them back).
    local special = require("kobold.data.chips").collectionKind(RC, name)
    if editable then
        items[#items + 1] = { text = _("Rename collection"), icon = "square-arrow-right-enter",
            action = function() self:renameCollection(group) end }
    end
    items[#items + 1] = { text = string.format(_("Add to %s"), group.name), icon = "square-plus",
        action = function() self:addBookToCollection(group) end }
    if special then
        items[#items + 1] = { text = _("Disable collection"), icon = { "square-minus", "trash-2" },
            action = function() self:confirmDisableCollection(group, special) end }
    elseif editable then
        items[#items + 1] = { text = _("Remove Collection"), icon = "trash-2",
            action = function() self:confirmRemoveCollection(group) end }
    end
    -- the header of the sheet: the collection's first cover (or its grey tile
    -- when it is empty), its name and how many books it holds
    local first, count = collectionBooks(group)
    require("kobold.ui.book_menu").show{
        items = items, screen = self, anchor = anchor,
        align = align ~= "side" and align or nil, side = align == "side",
        header = { kind = "collection", file = first, count = count },
    }
end

-- Saves KOReader's collections file. KOReader itself only writes it when its
-- collections screen closes, so changes made here are written right away.
local function saveCollections(RC, names)
    pcall(function() RC:write(names) end)
end

-- The default collection is the one KOReader suggests when adding books.
function Methods:toggleDefaultCollection(name)
    local RC = readCollection()
    if not RC then return end
    local settings = RC.coll_settings[name]
    if not settings then return end
    local updated = { [name] = true }
    if RC.coll_default == name then
        RC.coll_default = nil
        settings.default = nil
    else
        local old = RC.coll_default
        if old and RC.coll_settings[old] then
            RC.coll_settings[old].default = nil
            updated[old] = true
        end
        RC.coll_default = name
        settings.default = true
    end
    saveCollections(RC, updated)
end

function Methods:renameCollection(group)
    local RC = readCollection()
    if not RC then return end
    local old = group.key
    RenamePrompt.show{
        title = _("Rename collection"),
        text = old,
        placeholder = _("Collection name"),
        validate = function(new)
            if RC.coll[new] then return _("A collection with that name already exists.") end
        end,
        on_save = function(new)
            if new == "" or new == old then return end
            RC:renameCollection(old, new)
            saveCollections(RC, nil)  -- also drops the old name from the file
            self:scheduleReload()
        end,
    }
end

-- Asks before removing a collection; only the collection goes, never the books.
function Methods:confirmRemoveCollection(group)
    if not readCollection() then return end
    ConfirmSheet.show{
        title = group.name,
        message = _("Only the collection is removed. Your books stay in your library."),
        confirm_text = _("Remove"),
        on_confirm = function()
            local RC = readCollection()
            if not RC then return end
            RC:removeCollection(group.key)
            saveCollections(RC, nil)
            self:scheduleReload()
        end,
    }
end

-- Adds books to a collection: the plus inside a collection (no argument: the
-- open one) and "Add to ..." in a collection's long-press menu use it.
function Methods:addBookToCollection(group)
    local RC = readCollection()
    group = group or self.group
    local name = group and group.key
    if not RC or not name or not RC.coll[name] then return end
    -- Every library book not in the collection yet, by title.
    local books = {}
    for _i, b in ipairs(self.books) do
        if not RC.coll[name][b.file] then books[#books + 1] = b end
    end
    books = KoboldMyBooksData.sort(books, "title_asc")
    require("kobold.ui.collection_editor").show{
        mode = "add",
        title = string.format(_("Add to %s"), group.name),
        books = books,
        on_done = function(_name, picked)
            local ok = pcall(function()
                RC:addItemsMultiple(picked, { [name] = true })
                RC:write({ [name] = true })
            end)
            if not ok then
                Toast.error(_("The books could not be added."))
            end
            self:scheduleReload()
        end,
    }
end

-- "Remove from collection" in the menu of a book inside a collection: asks, then
-- removes it from the collection (the book itself is not touched).
function Methods:confirmRemoveFromCollection(item)
    local RC = readCollection()
    local name = self.group and self.group.key
    if not RC or not name then return end
    ConfirmSheet.show{
        title = item.title,
        message = _("Removes it from this collection only. The book stays in your library."),
        confirm_text = _("Remove"),
        on_confirm = function()
            RC:removeItem(item.file, name)  -- writes the collections file
            self:scheduleReload()
        end,
    }
end

-- "Disable collection" on Uncollected: a quick how-to first (how to switch it
-- back on in Settings), then the list is turned off. Home and the Library have
-- their own switch (Chips.collectionShown / libraryCollectionShown).
function Methods:confirmDisableUncollected()
    local Chips = require("kobold.data.chips")
    local on_home = self.is_home_host == true
    local message = on_home
        and _("Uncollected leaves Collections. To turn it back on:\n1. More > Settings\n2. Shelves > Collections\n3. Under Show in Collections, switch on Uncollected")
        or _("Uncollected leaves Collections. To turn it back on:\n1. More > Settings\n2. Library options > Tabs > Collections\n3. Under Show in Collections, switch on Uncollected")
    ConfirmSheet.show{
        title = _("Disable Uncollected?"),
        message = message,
        confirm_text = _("Disable"),
        on_confirm = function()
            if on_home then
                Chips.setCollectionShown(Chips.NO_COLLECTION, false)
            else
                Chips.setLibraryCollectionShown(Chips.NO_COLLECTION, false)
            end
            Toast.show(_("Uncollected disabled."))
            self:scheduleReload()
        end,
    }
end

-- "Disable collection" on Favorites / To be read (`kind`: "favorites" or
-- "tbr"): the same as for Uncollected. The books and the collection stay in
-- KOReader; it only stops being listed in Collections (Home or the Library,
-- whichever this is) until it is switched on again in Settings.
function Methods:confirmDisableCollection(group, kind)
    local Chips = require("kobold.data.chips")
    local on_home = self.is_home_host == true
    local name = group.name
    local message = on_home
        and _("%s leaves Collections. To turn it back on:\n1. More > Settings\n2. Shelves > Collections\n3. Under Show in Collections, switch on %s")
        or _("%s leaves Collections. To turn it back on:\n1. More > Settings\n2. Library options > Tabs > Collections\n3. Under Show in Collections, switch on %s")
    ConfirmSheet.show{
        title = string.format(_("Disable %s?"), name),
        message = string.format(message, name, name),
        confirm_text = _("Disable"),
        on_confirm = function()
            if on_home then
                Chips.setCollectionShown(kind, false)
            else
                Chips.setLibraryCollectionShown(kind, false)
            end
            Toast.show(string.format(_("%s disabled."), name))
            self:scheduleReload()
        end,
    }
end

-- Menu of the actions button in selection mode inside Uncollected: add the
-- selected books to collections, or select every book of the list.
function Methods:showUncollectedSelectionMenu(rect)
    local n = Clipboard.count()
    local items = {
        { text = string.format(_("Add to collections (%d)"), n), icon = { "square-plus", "plus" },
          action = function()
              if n == 0 then
                  toast(_("Select at least one book first."))
                  return
              end
              self:addSelectedToCollections()
          end },
        { text = _("Select all"), icon = { "list-checks", "square-dot" },
          action = function()
              for _i, it in ipairs(self.list) do
                  if not it.is_dir and it.file then Clipboard.add(it.file) end
              end
              self:refreshList()
          end },
    }
    require("kobold.ui.book_menu").show{ screen = self, anchor = rect, align = "right", items = items }
end

-- The same screen as Edit book > Collections (a full-screen list with ticks),
-- but for every selected book at once: tick the collections and Add puts all
-- of them in each one. The books leave Uncollected by themselves.
-- A collection that already holds every selected book shows ticked and greyed
-- ("Already added") and a tap does nothing (inside a collection, that one is
-- the open one); one that holds only some of them can be picked
-- ("2 of 5 already added") and only gets the rest.
function Methods:addSelectedToCollections(only)
    local RC = readCollection()
    -- To be read is listed here too, even if nobody made it yet
    if RC then pcall(function() require("kobold.data.chips").ensureTbrIfWanted() end) end
    -- `only`: a list of files (holding one book of Uncollected); with none, the selection
    local paths = only or Clipboard.selected()
    if not RC or #paths == 0 then return end
    local default_name = RC.default_collection_name or "favorites"
    local function title(name)
        if name == default_name then return _("Favorites") end
        return name
    end
    local names = {}
    for name in pairs(RC.coll) do names[#names + 1] = name end
    -- Favorites first, then A to Z.
    table.sort(names, function(a, b)
        if (a == default_name) ~= (b == default_name) then return a == default_name end
        return title(a):lower() < title(b):lower()
    end)
    local want = {}
    -- how many of the books each collection holds already
    local function heldIn(name)
        local n = 0
        local coll = RC.coll[name] or {}
        for _i, file in ipairs(paths) do
            if coll[file] ~= nil then n = n + 1 end
        end
        return n
    end
    local function full(name) return heldIn(name) >= #paths end
    local function count()
        local n = 0
        for _i, name in ipairs(names) do
            if want[name] and not full(name) then n = n + 1 end
        end
        return n
    end
    require("kobold.ui.list_picker").show{
        title = _("Add to collections"),
        action_label = _("Add"),
        empty_text = _("You have no collections yet."),
        subtitle = countText(#paths),
        rows = function()
            local rows = {}
            for _i, name in ipairs(names) do
                local size = 0
                for _k in pairs(RC.coll[name] or {}) do size = size + 1 end
                local have = heldIn(name)
                local sub
                if have >= #paths then
                    sub = _("Already added")
                elseif have > 0 then
                    sub = string.format(_("%d of %d already added"), have, #paths)
                else
                    sub = (size == 1) and _("1 book") or (size .. _(" books"))
                end
                local locked = have >= #paths
                rows[#rows + 1] = {
                    id = name, icon = "book-marked", text = title(name), sub = sub,
                    marker = "tick", selected = locked or want[name] == true, locked = locked,
                }
            end
            return rows
        end,
        count = count,
        can_finish = function() return count() > 0 end,
        on_tap = function(row, picker)
            want[row.id] = not want[row.id]
            picker:reload()
        end,
        on_finish = function()
            local picked = {}
            for _i, name in ipairs(names) do
                if want[name] and not full(name) then picked[name] = true end
            end
            local ok = pcall(function()
                -- each collection only gets the books it does not hold yet
                for name in pairs(picked) do
                    local files, any = {}, false
                    for _i, file in ipairs(paths) do
                        if RC.coll[name][file] == nil then files[file] = true any = true end
                    end
                    if any then RC:addItemsMultiple(files, { [name] = true }) end
                end
                RC:write(picked)
            end)
            if not ok then
                Toast.error(_("The collections could not be saved."))
                return
            end
            if not only then Clipboard.exitSelect() end
            Toast.show(string.format(_("%s added to the collections."), countText(#paths)), { timeout = 4 })
            self:reload()
        end,
    }
end

-- Menu of the actions button in selection mode inside a collection: remove the
-- selected books from it, add them to other collections (the same screen as in
-- Uncollected), or select every book of the collection.
function Methods:showCollectionSelectionMenu(rect)
    local n = Clipboard.count()
    local items = {
        { text = string.format(_("Remove from collection (%d)"), n), icon = { "square-minus", "trash-2" },
          action = function()
              if n == 0 then
                  toast(_("Select at least one book first."))
                  return
              end
              self:confirmRemoveSelectedFromCollection()
          end },
        { text = string.format(_("Add to collections (%d)"), n), icon = { "square-plus", "plus" },
          action = function()
              if n == 0 then
                  toast(_("Select at least one book first."))
                  return
              end
              self:addSelectedToCollections()
          end },
        { text = _("Select all"), icon = { "list-checks", "square-dot" },
          action = function()
              for _i, it in ipairs(self.list) do
                  if not it.is_dir and it.file then Clipboard.add(it.file) end
              end
              self:refreshList()
          end },
    }
    require("kobold.ui.book_menu").show{ screen = self, anchor = rect, align = "right", items = items }
end

-- Asks before removing the selected books from the open collection (the books
-- themselves are never touched).
function Methods:confirmRemoveSelectedFromCollection()
    local RC = readCollection()
    local name = self.group and self.group.key
    local paths = Clipboard.selected()
    if not RC or not name or #paths == 0 then return end
    ConfirmSheet.show{
        title = self.group.name,
        message = string.format(_("Remove %s from this collection? Only the collection changes. The books stay in your library."),
            countText(#paths)),
        confirm_text = _("Remove"),
        on_confirm = function() self:runRemoveSelectedFromCollection(name, paths) end,
    }
end

function Methods:runRemoveSelectedFromCollection(name, paths)
    local RC = readCollection()
    if not RC or not RC.coll[name] then return end
    local removed = 0
    for _i, file in ipairs(paths) do
        if RC.coll[name][file] then
            -- no_write: the file is written once, below
            if pcall(RC.removeItem, RC, file, name, true) then removed = removed + 1 end
        end
    end
    saveCollections(RC, { [name] = true })
    Clipboard.exitSelect()
    Toast.show(string.format(_("%s removed from the collection."), countText(removed)), { timeout = 4 })
    self:reload()
end

-- Shows collection `name` (by its ReadCollection key) inside the
-- Collections tab, with the back pill returning to the list.
function Methods:openCollection(name)
    self.group_page = self.page
    self.group = self:findGroup("collections", name)
    self.page = 1
    self:applyList()
    self:refresh()
end

-- Adds these methods to the My Books class. `ctx.countText` is its helper.
function Methods.install(KoboldMyBooks, ctx)
    countText = ctx.countText
    for name, fn in pairs(Methods) do
        if name ~= "install" then KoboldMyBooks[name] = fn end
    end
end

return Methods
