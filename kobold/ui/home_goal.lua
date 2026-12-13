-- kobold/ui/home_goal.lua — KiKome
-- The "Daily goal" card: a view of the top of Home (Settings > Home > Top of Home), off by default.
-- It is the Daily goal card of the Goals screen of the statistics (ui/general_stats.lua) made to fit
-- the top of Home, with the reading streak added. It takes the whole height of the top of Home (the
-- same as the other views), but what it draws is small: a ring, the numbers beside it and the streak at
-- the right. Under the numbers, quiet, the books finished this year against the yearly goal, as one
-- more small grey row. Everything beside the ring is packed close together and centred on it:
--
--      ( ring )  Daily goal                         [flame] 12 days
--      ( 83%  )  25 min of 30 min                   Current streak
--      (      )  5 min to go
--                Books in 2026  ·  3 of 12
--
-- The ring and the numbers are today against the goal (Settings > Goals, or by tapping a card of the
-- Goals screen); at the right the days in a row with reading (0 when there are none). The books row
-- is the second card of the Goals screen (books finished this year, yearly goal) made small; it is left
-- out when the statistics have no figure for it, or when the card is too short for it.
-- The marks of the top of Home views are painted over its top right corner by home.lua; the streak is
-- centred in the height of the block, well under them. Tapping the card opens the Goals screen of the
-- statistics (home.lua).
--
-- HomeGoal.build{ w, h } returns the widget (w x h).

local Blitbuffer      = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device          = require("device")
local FrameContainer  = require("ui/widget/container/framecontainer")
local Geom            = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan  = require("ui/widget/horizontalspan")
local LeftContainer   = require("ui/widget/container/leftcontainer")
local OverlapGroup    = require("ui/widget/overlapgroup")
local RightContainer  = require("ui/widget/container/rightcontainer")
local TextWidget      = require("ui/widget/textwidget")
local VerticalGroup   = require("ui/widget/verticalgroup")
local VerticalSpan    = require("ui/widget/verticalspan")
local Widget          = require("ui/widget/widget")
local lfs             = require("libs/libkoreader-lfs")
local logger          = require("logger")
local _               = require("kobold.i18n")
local KoboldPrefs     = require("kobold.data.prefs")
local KoboldStats     = require("kobold.data.stats")
local KoboldWidgets   = require("kobold.ui.widgets")
local OptionSheet     = require("kobold.ui.option_sheet")
local Rounded         = require("kobold.ui.rounded")

local Screen = Device.screen
local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
local SOFT = Blitbuffer.COLOR_GRAY_E or Blitbuffer.COLOR_LIGHT_GRAY   -- the card (as the Clock card)
local LINE = Blitbuffer.COLOR_LIGHT_GRAY                              -- the empty part of the ring

local HomeGoal = {}

local function U(n) return Screen:scaleBySize(n) end
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

-- ── Small shapes (the same as in ui/general_stats.lua, which keeps its own copies) ──

-- The ring: a grey track and, over it, the part reached in black, from the top, clockwise.
local Ring = Widget:extend{ size = 0, thickness = 0, fraction = 0 }

function Ring:getSize() return Geom:new{ w = self.size, h = self.size } end

function Ring:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.size, h = self.size }
    local t = math.max(2, self.thickness)
    local outer = math.floor(self.size / 2)
    local cx, cy = x + outer, y + outer
    pcall(function()
        bb:paintCircle(cx, cy, outer, LINE, t)
        local f = clamp(self.fraction or 0, 0, 1)
        if f <= 0 then return end
        if f >= 1 then
            bb:paintCircle(cx, cy, outer, BLACK, t)
            return
        end
        local r = outer - t / 2
        local n = math.max(24, math.ceil(2 * math.pi * r / math.max(1, t / 3)))
        local steps = math.max(1, math.floor(n * f))
        local dot = math.max(1, math.floor(t / 2))
        for i = 0, steps do
            local a = -math.pi / 2 + 2 * math.pi * f * (i / steps)
            bb:paintCircle(math.floor(cx + r * math.cos(a) + 0.5), math.floor(cy + r * math.sin(a) + 0.5), dot, BLACK)
        end
    end)
end

-- ── Texts ──

local function text(str, size, opts)
    opts = opts or {}
    return TextWidget:new{
        text = str, face = opts.secondary and KoboldWidgets.secondaryFace(size) or KoboldWidgets.face(size),
        bold = opts.bold, fgcolor = opts.color, max_width = opts.max_width,
    }
end

local function grey(str, size, max_w)
    return text(str, size, { secondary = true, color = KoboldWidgets.subtitleColor(), max_width = max_w })
end

-- A text at the biggest of `sizes` (big to small) that fits `max_w`; cut at the smallest.
local function fitText(str, sizes, max_w, opts)
    opts = opts or {}
    local t
    for _i, size in ipairs(sizes) do
        if t then pcall(function() t:free() end) end
        t = text(str, size, opts)
        if t:getSize().w <= max_w then return t end
    end
    if t then pcall(function() t:free() end) end
    return text(str, sizes[#sizes], { secondary = opts.secondary, bold = opts.bold, color = opts.color, max_width = max_w })
end

-- Same texts as the statistics and book details, so they are translated already.
local function durationText(seconds)
    seconds = math.floor((tonumber(seconds) or 0) + 0.5)
    if seconds <= 0 then return string.format(_("%d min"), 0) end
    if seconds < 60 then return _("< 1 min") end
    local h = math.floor(seconds / 3600)
    local m = math.floor((seconds % 3600) / 60 + 0.5)
    if m == 60 then h, m = h + 1, 0 end
    if h == 0 then return string.format(_("%d min"), m) end
    if m == 0 then return string.format(_("%d h"), h) end
    return string.format(_("%d h %d min"), h, m)
end

local function daysText(n)
    return string.format(n == 1 and _("%d day") or _("%d days"), n)
end

-- ── The card ──

-- The card with only a message in the middle (no reading statistics yet, or an error).
local function messageCard(w, h, message)
    local t = grey(message, 14, w - 2 * U(24))
    return KoboldWidgets.fixed(w, h, FrameContainer:new{
        width = w, height = h, bordersize = 0, padding = 0,
        radius = Rounded.enabled() and U(12) or 0, background = SOFT,
        CenterContainer:new{ dimen = Geom:new{ w = w, h = h }, t },
    })
end

-- What the card shows depends on: the day (today's reading, the streak), the two goals and the statistics
-- database (it changes every time a reading session is saved). Home keeps this text from the build and
-- builds the card again when it is not the same (the day turned while Home was open, a goal was changed in
-- the Goals screen that a tap on the card opens, the statistics were refreshed there...).
function HomeGoal.signature()
    local db = ""
    pcall(function()
        local attr = lfs.attributes(require("datastorage"):getSettingsDir() .. "/statistics.sqlite3")
        if attr and attr.mode == "file" then db = (attr.size or 0) .. ":" .. (attr.modification or 0) end
    end)
    return table.concat({
        os.date("%Y-%m-%d"), tostring(KoboldPrefs.get("goal_daily_min")), tostring(KoboldPrefs.get("goal_year_books")), db,
    }, "|")
end

-- The books of the year are kept while nothing they depend on changes (the signature above) and for two
-- minutes at most: finding the books marked as finished goes over the whole library, which is too much to
-- do on every build of Home. Home drops it (HomeGoal.invalidate) when it comes back from a book or its
-- details, where the status of a book may have been changed.
local books_memo

function HomeGoal.invalidate() books_memo = nil end

-- The books finished this year and the yearly goal, or nil when the statistics have no figure for them
-- (the same numbers as the second card of the Goals screen).
local function booksThisYear()
    local sig = HomeGoal.signature()
    if books_memo and books_memo.sig == sig and os.time() - books_memo.t < 120 then
        return books_memo.value
    end
    local ok, res = pcall(function()
        if not KoboldStats.exists() then return nil end
        local yr = KoboldStats.general("year", nil, 0)
        if not yr or yr.finished == nil then return nil end
        local goal = tonumber(KoboldPrefs.get("goal_year_books")) or 12
        if goal < 1 then goal = 12 end
        return {
            done = math.max(0, tonumber(yr.finished) or 0),
            goal = goal,
            year = tonumber(yr.year) or os.date("*t").year,
        }
    end)
    if ok and res then
        books_memo = { sig = sig, t = os.time(), value = res }
        return res
    end
    return nil
end

-- The streak: the flame beside the days in bold (so the block is short and stays under the marks of the
-- top of Home) and a small grey caption under them.
local function streakBlock(days, max_w)
    local icon_sz = U(24)
    local icon = OptionSheet.iconWidget("flame", icon_sz, BLACK)
    local num = fitText(daysText(days), { 26, 24, 22, 20, 18, 16, 14 }, math.max(U(30), max_w - icon_sz - U(4)), { bold = true })
    local cap = grey(_("Current streak"), 14, max_w)
    return VerticalGroup:new{
        align = "center",
        HorizontalGroup:new{ align = "center", icon, HorizontalSpan:new{ width = U(4) }, num },
        VerticalSpan:new{ width = U(1) },
        cap,
    }
end

-- The column beside the ring: "Daily goal", today of the goal and what is left, close together; under
-- them, when `books` is given, the books of the year as one small grey row ("Books in 2026  ·  3 of 12").
local function rightColumn(text_w, today_s, goal_s, books)
    local note = today_s >= goal_s and _("Goal reached")
        or string.format(_("%s to go"), durationText(goal_s - today_s))
    local col = VerticalGroup:new{
        align = "left",
        grey(_("Daily goal"), 15, math.max(U(40), text_w)),
        VerticalSpan:new{ width = U(1) },
        fitText(string.format(_("%s of %s"), durationText(today_s), durationText(goal_s)),
            { 26, 24, 22, 20, 18, 16, 14 }, text_w, { bold = true }),
        VerticalSpan:new{ width = U(1) },
        grey(note, 15, text_w),
    }
    if books then
        col[#col + 1] = VerticalSpan:new{ width = U(4) }
        col[#col + 1] = grey(string.format(_("Books in %d"), books.year) .. "  ·  "
            .. string.format(_("%s of %s"), books.done, books.goal), 14, text_w)
    end
    return col
end

-- The ring, the numbers, the streak and the books of the year, centred in a `W` x `area_h` area.
local function statsArea(W, area_h, wk, books)
    local st = KoboldStats.streaks()
    local streak = st and tonumber(st.current) or 0

    local goal_s = (tonumber(KoboldPrefs.get("goal_daily_min")) or 30) * 60
    local today_s = 0
    for _i, b in ipairs(wk.buckets) do
        if b.current then today_s = b.seconds end
    end
    local frac = math.min(1, today_s / goal_s)

    -- a medium ring: what the card has, never wider than 37% of it and never bigger than 140 dp
    local ring_size = clamp(math.min(area_h - U(4), math.floor(W * 0.37)), U(44), U(140))
    local thick = math.max(U(5), math.floor(ring_size / 9))
    local pct = fitText(math.floor(frac * 100 + 0.5) .. "%", { 26, 24, 22, 20, 18, 16, 14, 12 },
        ring_size - 2 * thick - U(6), { bold = true })
    local ring_box = OverlapGroup:new{
        dimen = Geom:new{ w = ring_size, h = ring_size },
        Ring:new{ size = ring_size, thickness = thick, fraction = frac },
        CenterContainer:new{ dimen = Geom:new{ w = ring_size, h = ring_size }, pct },
    }

    local streak_t = streakBlock(streak, U(110))
    local streak_w = streak_t:getSize().w
    local text_gap = U(18)   -- between the ring and the texts beside it
    local right_w = W - ring_size - text_gap
    local text_w = math.max(U(80), right_w - streak_w - U(12))

    -- the column with the books of the year; when it does not fit the card, without the books row
    local right = rightColumn(text_w, today_s, goal_s, books)
    if books and right:getSize().h > area_h - U(4) then
        pcall(function() right:free() end)
        right = rightColumn(text_w, today_s, goal_s, nil)
    end

    -- the block is as tall as the ring or the column, whichever is taller; the ring is centred in it
    local block_h = math.max(ring_size, right:getSize().h)
    local top = OverlapGroup:new{
        dimen = Geom:new{ w = W, h = block_h },
        LeftContainer:new{ dimen = Geom:new{ w = W, h = block_h }, ring_box },
        LeftContainer:new{
            dimen = Geom:new{ w = W, h = block_h },
            HorizontalGroup:new{
                align = "center",
                HorizontalSpan:new{ width = ring_size + text_gap },
                right,
            },
        },
        RightContainer:new{
            dimen = Geom:new{ w = W, h = block_h },
            -- the streak at the right edge, a little in from it, level with the ring
            HorizontalGroup:new{ align = "center", streak_t, HorizontalSpan:new{ width = U(8) } },
        },
    }
    -- what is left over is shared above and below the block
    local above = math.floor(math.max(0, area_h - block_h) / 2)
    return KoboldWidgets.fixed(W, area_h, VerticalGroup:new{
        align = "left",
        VerticalSpan:new{ width = above },
        top,
    })
end

function HomeGoal.build(o)
    local W, H = o.w, o.h
    local ok, card = pcall(function()
        local wk = KoboldStats.exists() and KoboldStats.general("week", nil, 0) or nil
        if not wk or not wk.buckets or #wk.buckets == 0 then
            return messageCard(W, H, _("Nothing to show yet."))
        end
        return KoboldWidgets.fixed(W, H, statsArea(W, H, wk, booksThisYear()))
    end)
    if ok and card then return card end
    logger.warn("KiKome: the Daily goal card of Home failed:", tostring(card))
    return messageCard(W, H, _("Nothing to show yet."))
end

return HomeGoal
