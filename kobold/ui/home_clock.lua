-- kobold/ui/home_clock.lua — KiKome
-- The "Clock" card: what the top of Home shows when Settings > Home > Top of
-- Home is set to Clock. It tells the time with a line from a book that mentions
-- it (see data/literary.lua, based on the Literary Clock plugin). The book the
-- line comes from is always under it (title and author, no switch for that).
-- There is no box and no buttons: the quote sits on the page, centred in the
-- height of the top of Home, with a margin above and below that keeps it clear
-- of the marks of the top of Home at the top right corner.
--
--      ...and at ten past two the telephone rang...        (secondary font, the time
--                                                            words in the primary font)
--                      Book title, Author                  (title primary, author secondary)
--
-- HomeClock.build{ w, h, now } returns the widget (w x h).

local Blitbuffer      = require("ffi/blitbuffer")
local Device          = require("device")
local FrameContainer  = require("ui/widget/container/framecontainer")
local KoboldFonts     = require("kobold.data.fonts")
local KoboldWidgets   = require("kobold.ui.widgets")
local Literary        = require("kobold.data.literary")
local QuoteLayout     = require("kobold.ui.quote_layout")

local Screen = Device.screen
local BLACK = Blitbuffer.COLOR_BLACK

local HomeClock = {}

local MIN_QUOTE = 9    -- smallest quote font size (dp)
local MAX_QUOTE = 22   -- largest quote font size (dp)

local function U(n) return Screen:scaleBySize(n) end

-- The name KOReader finds a font file by: its file name, or the whole path.
local function fontName(path)
    local Font = require("ui/font")
    local base = path:match("([^/\\]+)$") or path
    for _i, candidate in ipairs({ base, path }) do
        local ok, face = pcall(function() return Font:getFace(candidate, 12) end)
        if ok and face then return candidate end
    end
    return nil
end

-- The four-style font set quote_layout.lua expects:
--   [0] regular      the quote's body and the author         (secondary)
--   [1] italic       (secondary; upright when it has none)
--   [2] bold         the time words and the book title        (primary)
--   [3] bold italic
-- With no font chosen for a role, KOReader's own Noto Sans.
local function fontSet()
    local secondary = KoboldFonts.chosen("secondary")
    local primary   = KoboldFonts.chosen("primary")
    local sec_name  = secondary and fontName(secondary)
    local pri_name  = primary and fontName(primary)
    local reg  = sec_name or "NotoSans-Regular.ttf"
    local ital = sec_name or "NotoSans-Italic.ttf"
    local bold = pri_name or "NotoSans-Bold.ttf"
    -- A chosen primary font is one file of unknown weight: KOReader thickens
    -- it itself, so the emphasis shows whatever the font is.
    local fake = {}
    if pri_name then fake[2], fake[3] = true, true end
    return {
        [0] = reg, [1] = ital, [2] = bold, [3] = bold,
        fake_bold = fake,
        key = table.concat({ reg, ital, bold, fake[2] and "fb" or "" }, "|"),
    }
end

-- Options (o): w, h (the size of the card), now (default: now).
function HomeClock.build(o)
    local W, H = o.w, o.h
    local text, title, author = Literary.pick(o.now or os.time())
    local show_attr = (title or "") ~= "" or (author or "") ~= ""

    -- The same margin above and below, so the quote is centred in the card; it is big enough for the
    -- marks of the top of Home (top right corner) not to touch a long quote.
    local pad_y   = U(20)
    local inner_h = math.max(U(24), H - 2 * pad_y)

    local quote = QuoteLayout.build{
        quote = text, title = title, author = author, show_attribution = show_attr,
        width = W, height = inner_h, min_size = MIN_QUOTE, max_size = MAX_QUOTE,
        attr_scale = 0.75, min_attr_size = 10, attr_one_line = true,
        fonts = fontSet(), emphasis = QuoteLayout.EMPHASIS.bold, line_spacing = 1.0,
        fg = BLACK, accent = BLACK, muted = BLACK,
        align = "left", align_attribution = "left",
    }

    local box = FrameContainer:new{
        width = W, height = H, bordersize = 0,
        padding_left = 0, padding_right = 0, padding_top = pad_y, padding_bottom = pad_y,
        quote,
    }
    return KoboldWidgets.fixed(W, H, box)
end

return HomeClock
