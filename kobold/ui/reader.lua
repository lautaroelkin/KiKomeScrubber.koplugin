-- kobold/ui/reader.lua — Kobold
-- Opens a book from a Kobold screen.

local UIManager       = require("ui/uimanager")
local _               = require("kobold.i18n")
local KoboldSession   = require("kobold.ui.session")
local CoverBadge      = require("kobold.ui.cover_badge")

local KoboldReader = {}

-- The annotation to jump to once the book is open: { file, item }. The reader
-- tells Kobold it is ready through Kobold:onReaderReady (main.lua), which
-- calls runPendingGoto; a book that was parked and is brought back has no such
-- event, so open() jumps by itself then.
local pending_goto = nil

-- Moves the open reader to `item` (an annotation: page, pos0, ...), the same
-- way KOReader's own bookmark list does, so the jump is remembered in the
-- location stack (the "back" link). `rui` defaults to the live reader.
function KoboldReader.gotoAnnotation(rui, item)
    if not item then return false end
    if not rui then
        local RU = package.loaded["apps/reader/readerui"]
        rui = RU and RU.instance
    end
    if not (rui and rui.document) then return false end
    local ok = pcall(function()
        if rui.bookmark and rui.bookmark.gotoBookmark then
            rui.bookmark:gotoBookmark(item.page, item.pos0)
        elseif rui.document.info and rui.document.info.has_pages and rui.paging then
            rui.paging:onGotoPage(tonumber(item.page) or tonumber(item.pageno))
        elseif rui.rolling then
            rui.rolling:onGotoXPointer(item.page, item.pos0)
        end
    end)
    return ok
end

-- Called when the reader is ready (main.lua): jumps to the annotation that
-- open() was asked for, if it is for this book.
function KoboldReader.runPendingGoto(rui)
    local p = pending_goto
    if not p then return end
    pending_goto = nil
    if rui and rui.document and rui.document.file == p.file then
        UIManager:nextTick(function() KoboldReader.gotoAnnotation(rui, p.item) end)
    end
end

-- Closes `screen`, then opens the book with KOReader's reader (the same call
-- SimpleUI uses). The screen is remembered so closing the book returns to it.
-- A failure is shown on screen instead of being ignored.
--
-- `opts` (optional): splash = true shows the book's cover full screen while it
-- opens (used by the mini cover in the navigation bar); pill_screen = the
-- window that holds the cover with the "Opening" pill when that is not
-- `screen` (Book Details); on_ready runs when the book is open, on_fail if it
-- could not be opened; annotation = a KOReader annotation (as saved in the book's
-- sidecar) to jump to once the book is open, e.g. "Show in book" in the
-- annotations list of Book Details.
function KoboldReader.open(screen, file, opts)
    opts = opts or {}
    -- A selected cover (see tapOpen) stays outlined while the "Opening" pill is on it, so
    -- the cover does not go off and on again; it is let go when the book is open (see
    -- KoboldReader.opened). With no pill there is nothing to wait for.
    if not require("kobold.ui.transition").enabled() then
        require("kobold.ui.widgets").setSelectedFile(nil)
    end
    -- The same book is parked under KiKome: bring it back as it was, with
    -- no loading (see park.lua). The screen it is opened from is the one to
    -- come back to when the book is left again.
    local Park = require("kobold.ui.park")
    if Park.isParked() and Park.parkedFile() == file and Park.unpark(screen) then
        require("kobold.ui.widgets").setSelectedFile(nil)
        KoboldSession.rememberScreen(screen)
        if opts.annotation then
            UIManager:nextTick(function() KoboldReader.gotoAnnotation(nil, opts.annotation) end)
        end
        return
    end
    if opts.annotation then
        local mine = { file = file, item = opts.annotation }
        pending_goto = mine
        -- never left waiting for a book that did not open
        UIManager:scheduleIn(60, function()
            if pending_goto == mine then pending_goto = nil end
        end)
    end
    -- The screen is parked, not closed: it stays under the reader so it
    -- can come back at once when the book closes (see session.lua).
    KoboldSession.rememberScreen(screen)
    -- "Opening" pill on the book's cover (Kobold Settings), painted before
    -- KOReader starts the slow part; the book then opens on the next tick.
    -- It goes away once the book is fully open, through showReader's
    -- after-open callback (or after 15 s, if the book never reports back).
    local Transition = require("kobold.ui.transition")
    local pill_screen = opts.pill_screen or screen
    -- The screen area that was just painted with the pill (or the splash): it
    -- is sent to the panel again before the slow part starts (see below).
    local painted
    if Transition.enabled() then
        local Splash = require("kobold.ui.cover_splash")
        if opts.splash then
            Splash.show(file)
            painted = Splash.region()
        else
            -- From Book Details its own cover gets the pill (the one painted
            -- last); otherwise the cover nearest to the tap does.
            local pos = (not opts.pill_screen) and require("kobold.ui.taps").recentPos() or nil
            if CoverBadge.setOpening(file, pill_screen, pos) then
                painted = CoverBadge.openingRegion()
                UIManager:scheduleIn(15, function()
                    require("kobold.ui.widgets").setSelectedFile(nil)
                    CoverBadge.clearOpening(pill_screen, true)
                end)
            else
                -- No cover of this book is on screen to carry the pill (a
                -- list without covers, a screen not painted yet): the opening
                -- splash gives the feedback instead of nothing.
                Splash.show(file)
                painted = Splash.region()
            end
        end
    end
    local function openNow()
        local ok, err = pcall(function()
            -- Another book is parked: it closes first, inside this wait.
            if Park.isParked() then Park.closeForSwitch() end
            -- What KiKome keeps in memory is cut down and the garbage collected
            -- before the book loads: a big book needs all the memory it can get.
            require("kobold.data.memory").releaseForReader()
            local ReaderUI = package.loaded["apps/reader/readerui"]
                or require("apps/reader/readerui")
            -- With the pill on, KOReader's own "Opening file" message is
            -- hidden (its "seamless" open), so only the pill shows. The
            -- book was opened quietly (a light refresh), so a full one
            -- leaves the page clean.
            local quiet = Transition.enabled()
            ReaderUI:showReader(file, nil, quiet or nil, nil,
                quiet and function()
                    KoboldReader.opened()
                    if opts.on_ready then opts.on_ready() end
                    UIManager:setDirty("all", "full")
                end or nil)
        end)
        if not ok then
            pending_goto = nil
            KoboldReader.opened(pill_screen, true)
            -- no pill to repaint the cover: it is repainted here, without the selection
            if not Transition.enabled() then UIManager:setDirty(pill_screen, "ui") end
            if opts.on_fail then opts.on_fail() end
            require("kobold.ui.toast").error(_("Could not open the book: ") .. tostring(err), { timeout = 6 })
        end
    end
    if Transition.enabled() then
        -- Opening the book blocks the screen for a while. First the pill has to
        -- really reach the panel: on a Kindle the update asked for when it was
        -- painted can be lost, and then it would never show.
        require("kobold.ui.refresh").afterPaint(painted, openNow)
    else
        openNow()
    end
end

-- The book is open (or could not be opened): takes away the "Opening" pill
-- and the cover splash. With `refresh`, the cover is repainted too.
function KoboldReader.opened(pill_screen, refresh)
    -- first the selection, so the cover that clearOpening repaints comes out without it
    require("kobold.ui.widgets").setSelectedFile(nil)
    CoverBadge.clearOpening(pill_screen, refresh)
    require("kobold.ui.cover_splash").close()
end

-- How a tap opens a book: "single" or "double". Kobold Settings can pick
-- one; by default it follows KOReader, where double-tap opening comes from
-- the "browser double tap" user patch (setting browser_double_tap).
local function tapMode()
    local own = require("kobold.data.prefs").get("open_tap")
    if own == "single" or own == "double" then return own, 500 end
    local cfg = G_reader_settings and G_reader_settings:readSetting("browser_double_tap")
    if type(cfg) == "table" and cfg.require_double_tap then
        return "double", tonumber(cfg.timeout_ms) or 500
    end
    return "single", 500
end

local last_tap = nil  -- { file, ms }

-- Opens `file` from a tap. In double-tap mode the first tap only arms it:
-- a second tap on the same book within the time limit opens it.
--
-- With Settings > General > "Tap to select, tap again to open" the first tap
-- only selects the book (its cover is painted with a thick black outline, see
-- widgets.lua) and a tap on the selected book opens it, however long after.
-- A tap on another book moves the selection to it.
function KoboldReader.tapOpen(screen, file, opts)
    if require("kobold.data.prefs").get("select_to_open") == true and file then
        local Widgets = require("kobold.ui.widgets")
        if Widgets.isSelected(file) then
            return KoboldReader.open(screen, file, opts)  -- open() lets the selection go once the book is open
        end
        Widgets.setSelectedFile(file)
        -- The covers are painted again, and the one selected comes out outlined.
        UIManager:setDirty(screen, "ui")
        require("kobold.ui.refresh").settle(screen, function() return screen and screen.dimen end)
        return
    end
    local mode, timeout_ms = tapMode()
    if mode == "single" then return KoboldReader.open(screen, file, opts) end
    local now = os.time() * 1000 + math.floor((os.clock() % 1) * 1000)
    local ok, time = pcall(require, "ui/time")
    if ok and time and time.now then now = time.to_ms(time.now()) end
    if last_tap and last_tap.file == file and now - last_tap.ms <= timeout_ms then
        last_tap = nil
        return KoboldReader.open(screen, file, opts)
    end
    last_tap = { file = file, ms = now }
end

return KoboldReader
