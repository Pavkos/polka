-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: design system.

Colors, fonts and the small set of primitives every screen is built from.
Everything is grayscale and calm on purpose: black text, two grays,
thin rules, no boxes unless they mean something.
]]

local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FontList = require("fontlist")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local InputContainer = require("ui/widget/container/inputcontainer")
local LeftContainer = require("ui/widget/container/leftcontainer")
local LineWidget = require("ui/widget/linewidget")
local OverlapGroup = require("ui/widget/overlapgroup")
local RightContainer = require("ui/widget/container/rightcontainer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local Widget = require("ui/widget/widget")
local logger = require("logger")
local Screen = Device.screen

local UI = {}

UI.C = {
    ink = Blitbuffer.COLOR_BLACK,
    text2 = Blitbuffer.COLOR_GRAY_4,
    text3 = Blitbuffer.COLOR_GRAY_7,
    line = Blitbuffer.COLOR_LIGHT_GRAY,
    track = Blitbuffer.COLOR_GRAY_D,
    tint = Blitbuffer.COLOR_GRAY_E,
    paper = Blitbuffer.COLOR_WHITE,
    mid = Blitbuffer.COLOR_GRAY_9,
}

function UI.px(n)
    return Screen:scaleBySize(n)
end

-- Fonts -----------------------------------------------------------------

-- The Kindle's own fonts (/usr/java/lib/fonts): Bookerly, and Amazon Ember,
-- the font of the Kindle's menus and of its line under the page. Elsewhere,
-- or when a Kindle font has no Russian letters, the fonts KOReader bundles.
local FAMILIES = {
    serif = { "Bookerly-Regular.ttf", "NotoSerif-Regular.ttf" },
    serif_bold = { "Bookerly-Bold.ttf", "NotoSerif-Bold.ttf" },
    sans = { "Amazon-Ember-Regular.ttf", "NotoSans-Regular.ttf" },
    sans_bold = { "Amazon-Ember-Bold.ttf", "NotoSans-Bold.ttf" },
    mono = { "DroidSansMono.ttf" }, -- addresses to type
}
-- A bold face comes from the same family as the regular one (or a later one).
local BASE = { serif_bold = "serif", sans_bold = "sans" }
local CYRILLIC = { 0x0416, 0x044B, 0x0451 } -- Ж ы ё
local resolved, resolved_index = {}, {}

local function readsRussian(path)
    local ok, res = pcall(function()
        local face = Font:getFace(path, 12)
        if not face then return false end
        if not (face.ftsize and face.ftsize.hasGlyph) then return true end -- can't tell: trust the name
        for _, c in ipairs(CYRILLIC) do
            if not face.ftsize:hasGlyph(c) then return false end
        end
        return true
    end)
    return ok and res
end

local function resolveFamily(family)
    if resolved[family] then return resolved[family] end
    local candidates = FAMILIES[family] or FAMILIES.sans
    local from = 1
    if BASE[family] then
        resolveFamily(BASE[family])
        from = resolved_index[BASE[family]] or 1
    end
    local ok, list = pcall(FontList.getFontList, FontList)
    if ok and type(list) == "table" then
        for i = from, #candidates - 1 do
            local name = candidates[i]
            for _, path in ipairs(list) do
                if path:sub(-#name - 1) == "/" .. name and readsRussian(path) then
                    resolved[family], resolved_index[family] = path, i
                    return path
                end
            end
        end
        -- the bundled font, found where KOReader keeps it
        local name = candidates[#candidates]
        for _, path in ipairs(list) do
            if path:sub(-#name - 1) == "/" .. name then
                resolved[family], resolved_index[family] = path, #candidates
                return path
            end
        end
    end
    resolved[family], resolved_index[family] = candidates[#candidates], #candidates
    return resolved[family]
end

function UI.face(family, size)
    local face = Font:getFace(resolveFamily(family), size)
    if not face then
        face = Font:getFace("cfont", size)
    end
    return face
end

function UI.hasBookerly()
    return resolveFamily("serif"):find("Bookerly", 1, true) ~= nil
end

-- Text ------------------------------------------------------------------

-- One line of text, truncated with an ellipsis when max_width is given.
function UI.text(o)
    return TextWidget:new{
        text = o.text or "",
        face = UI.face(o.family or "sans", o.size or 18),
        fgcolor = o.color or UI.C.ink,
        max_width = o.max_width,
        padding = o.padding or 0,
        bold = o.bold,
    }
end

-- One line in a line box of `lh` times its size (CSS line-height: 1.05 for the
-- big code, 1.1 for the card's number), the spare split above and below.
function UI.lineText(o, lh)
    local t = UI.text(o)
    local natural = t:getSize().h
    local h = math.floor(UI.px(o.size or 18) * lh + 0.5)
    t.forced_height = h
    t.forced_baseline = t._baseline_h - math.floor((natural - h) / 2)
    return t
end

-- Where a line's letters stand (from its top).
function UI.baseline(t)
    t:getSize()
    return t.forced_baseline or t._baseline_h
end

-- A paragraph; max_lines caps the height and ends with an ellipsis.
function UI.para(o)
    local face = UI.face(o.family or "sans", o.size or 18)
    local line_height = o.line_height or 0.18
    local height
    if o.max_lines then
        height = math.floor((1 + line_height) * face.size + 0.5) * o.max_lines
    end
    local tb = TextBoxWidget:new{
        text = o.text or "",
        face = face,
        width = o.width,
        height = height,
        height_adjust = height and true or nil,
        height_overflow_show_ellipsis = height and true or nil,
        alignment = o.align or "left",
        fgcolor = o.color or UI.C.ink,
        bgcolor = o.bgcolor or UI.C.paper,
        bold = o.bold,
        line_height = line_height,
    }
    return tb
end

-- One line when it fits the width, else two: letters made bigger in KOReader (its «Screen DPI») must not
-- eat the second half of a sentence.
function UI.fit(o, w)
    local t = UI.text(o)
    if t:getSize().w <= w then return t end
    t:free()
    o.width, o.max_lines, o.line_height = w, o.max_lines or 2, o.line_height or 0.12
    return UI.para(o)
end

-- The biggest of the sizes at which all the words fit the width.
function UI.sizeFor(words, family, w, from, to)
    for size = from, to + 1, -1 do
        local ok = true
        for _, text in ipairs(words) do
            local t = UI.text{ text = text, family = family, size = size }
            ok = ok and t:getSize().w <= w
            t:free()
        end
        if ok then return size end
    end
    return to
end

-- A note as plain text: newer KOReader may keep notes as HTML.
function UI.plainNote(note)
    if type(note) ~= "string" then return nil end
    if note:find("<%a") then
        note = note:gsub("<[Bb][Rr]%s*/?>", "\n"):gsub("</[Pp]>", "\n"):gsub("<(/?)%a[%w]*[^<>]*>", "")
        note = note:gsub("&lt;", "<"):gsub("&gt;", ">"):gsub("&quot;", '"'):gsub("&#39;", "'"):gsub("&nbsp;", " "):gsub("&amp;", "&")
        note = note:gsub("\n\n+", "\n"):gsub("^%s+", ""):gsub("%s+$", "")
    end
    return note:find("%S") and note or nil
end

-- Layout ----------------------------------------------------------------

function UI.vgap(h) return VerticalSpan:new{ width = h } end
function UI.hgap(w) return HorizontalSpan:new{ width = w } end

function UI.hline(w, color, thickness)
    return LineWidget:new{
        dimen = Geom:new{ w = w, h = thickness or UI.px(1) },
        background = color or UI.C.line,
    }
end

-- Left-aligned content stretched to a fixed width.
function UI.left(w, widget)
    return LeftContainer:new{ dimen = Geom:new{ w = w, h = widget:getSize().h }, widget }
end

function UI.right(w, widget)
    return RightContainer:new{ dimen = Geom:new{ w = w, h = widget:getSize().h }, widget }
end

function UI.center(w, h, widget)
    return CenterContainer:new{ dimen = Geom:new{ w = w or widget:getSize().w, h = h or widget:getSize().h }, widget }
end

-- Two widgets on one line: one hugging the left edge, one the right edge.
function UI.split(w, left, right, h)
    h = h or math.max(left:getSize().h, right and right:getSize().h or 0)
    local group = OverlapGroup:new{
        dimen = Geom:new{ w = w, h = h },
        LeftContainer:new{ dimen = Geom:new{ w = w, h = h }, left },
    }
    if right then
        table.insert(group, RightContainer:new{ dimen = Geom:new{ w = w, h = h }, right })
    end
    return group
end

function UI.pad(widget, o)
    return FrameContainer:new{
        bordersize = 0,
        padding = 0,
        padding_left = o.left or 0,
        padding_right = o.right or 0,
        padding_top = o.top or 0,
        padding_bottom = o.bottom or 0,
        background = o.background,
        widget,
    }
end

-- A rounded outline, used for chips and buttons.
function UI.pill(widget, o)
    o = o or {}
    return FrameContainer:new{
        bordersize = o.border or UI.px(1),
        color = o.border_color or UI.C.mid,
        background = o.background or UI.C.paper,
        radius = o.radius or UI.px(14),
        padding = 0,
        padding_left = o.hpad or UI.px(12),
        padding_right = o.hpad or UI.px(12),
        padding_top = o.vpad or UI.px(4),
        padding_bottom = o.vpad or UI.px(4),
        widget,
    }
end

-- Letters set apart, like a printed form ("К О Д", "Ч И Т А Т Е Л Ь С К И Й"),
-- each letter its own glyph so the spacing is exact on any font.
function UI.spaced(text, o)
    o = o or {}
    local size = o.size or 13
    local gap = o.spacing or math.max(1, math.floor(UI.px(size) * 0.08))
    local row = HorizontalGroup:new{ align = "center" }
    local first = true
    for ch in tostring(text):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if not first then table.insert(row, HorizontalSpan:new{ width = gap }) end
        if ch == " " then
            table.insert(row, HorizontalSpan:new{ width = math.floor(UI.px(size) * 0.3) })
        else
            table.insert(row, UI.text{ text = ch, size = size, family = o.family or "sans_bold", color = o.color or UI.C.ink })
        end
        first = false
    end
    return row
end

-- A round-ended outlined button ("Подключить", "Новый код"), 42 units high.
function UI.pillButton(text, callback, o)
    o = o or {}
    local h = UI.px(o.height or 42)
    local border = math.max(2, UI.px(2))
    local label = UI.text{ text = text, size = o.size or 15, family = "sans_bold",
                           color = o.filled and UI.C.paper or UI.C.ink }
    local w = label:getSize().w + 2 * UI.px(o.hpad or 18) + 2 * border
    local frame = FrameContainer:new{
        bordersize = border, color = UI.C.ink,
        background = o.filled and UI.C.ink or UI.C.paper,
        radius = o.radius or math.floor(h / 2), padding = 0, margin = 0,
        width = w, height = h,
        CenterContainer:new{ dimen = Geom:new{ w = w - 2 * border, h = h - 2 * border }, label },
    }
    if not callback then return frame end
    return UI.tap(frame, callback)
end

-- Interaction -------------------------------------------------------------

-- Wraps any widget and makes the whole area tappable (and long-pressable).
local Tap = InputContainer:extend{
    callback = nil,
    hold_callback = nil,
}

function Tap:init()
    local size = self[1]:getSize()
    self.dimen = Geom:new{ x = 0, y = 0, w = size.w, h = size.h }
    self.ges_events = {
        TapPolka = { GestureRange:new{ ges = "tap", range = self.dimen } },
        HoldPolka = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
end

-- A failing action must never take KOReader down: log it and say so.
function UI.safely(fn, ...)
    local ok, err = xpcall(fn, debug.traceback, ...)
    if not ok then
        logger.err("Polka:", err)
        local InfoMessage = require("ui/widget/infomessage")
        local UIManager = require("ui/uimanager")
        UIManager:show(InfoMessage:new{
            text = "Что-то пошло не так. Подробности — в crash.log.", -- (the error itself is in the log)
            timeout = 6,
        })
    end
    return ok
end

-- A tap area inside another one (the round «sync now» on a row) also hears
-- the outer one's event on its way down: it answers only to its own taps.
local function mine(self, ges)
    return not (ges and ges.pos and self.dimen and self.dimen.x) or ges.pos:intersectWith(self.dimen)
end

function Tap:onTapPolka(_, ges)
    if self.callback and mine(self, ges) then
        UI.safely(self.callback)
        return true
    end
end

function Tap:onHoldPolka(_, ges)
    if self.hold_callback and mine(self, ges) then
        UI.safely(self.hold_callback)
        return true
    end
end

function UI.tap(widget, callback, hold_callback)
    return Tap:new{ callback = callback, hold_callback = hold_callback, widget }
end

-- Painted widgets -----------------------------------------------------------

-- Thin progress bar: light track, black fill.
local Bar = Widget:extend{
    width = 100,
    height = 4,
    percent = 0,
    track = nil,
    fill = nil,
}

function Bar:getSize()
    return Geom:new{ w = self.width, h = self.height }
end

function Bar:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    local h = self.height
    local r = h >= 6 and math.floor(h / 2) or 0 -- a thinner line has no ends to round
    local function strip(w, color)
        if r > 0 and w > 2 * r then bb:paintRoundedRect(x, y, w, h, color, r) else bb:paintRect(x, y, w, h, color) end
    end
    strip(self.width, self.track or UI.C.track)
    local p = math.max(0, math.min(1, self.percent or 0))
    local fw = math.floor(self.width * p + 0.5)
    if fw > 0 then strip(fw, self.fill or UI.C.ink) end
end

function UI.bar(w, h, percent, fill)
    return Bar:new{ width = w, height = h, percent = percent, fill = fill }
end

-- On/off switch in the style of the Kindle settings.
local Switch = Widget:extend{
    on = false,
    width = 40,
    height = 22,
}

function Switch:getSize()
    return Geom:new{ w = self.width, h = self.height }
end

function Switch:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    local r = math.floor(self.height / 2)
    local bw = math.max(2, UI.px(1))
    if self.on then
        bb:paintRoundedRect(x, y, self.width, self.height, UI.C.ink, r)
    else
        bb:paintRoundedRect(x, y, self.width, self.height, UI.C.paper, r)
        bb:paintBorder(x, y, self.width, self.height, bw, UI.C.ink, r)
    end
    local inset = bw + UI.px(2)
    local kr = r - inset
    local cx = self.on and (x + self.width - inset - kr) or (x + inset + kr)
    bb:paintCircle(cx, y + r, kr, self.on and UI.C.paper or UI.C.ink)
end

function UI.switch(on)
    return Switch:new{ on = on, width = UI.px(40), height = UI.px(22) }
end

-- Battery glyph: outline, nub and a fill proportional to the level.
local Battery = Widget:extend{
    level = 100,
    width = 22,
    height = 11,
}

function Battery:getSize()
    return Geom:new{ w = self.width, h = self.height }
end

function Battery:paintTo(bb, x, y)
    local bw = math.max(1, UI.px(1))
    local nub = math.max(2, UI.px(2))
    local body = self.width - nub
    bb:paintBorder(x, y, body, self.height, bw, UI.C.ink)
    bb:paintRect(x + body, y + math.floor(self.height / 3), nub, self.height - 2 * math.floor(self.height / 3), UI.C.ink)
    local inner = body - 4 * bw
    local fw = math.floor(inner * math.max(0, math.min(100, self.level)) / 100 + 0.5)
    if fw > 0 then
        bb:paintRect(x + 2 * bw, y + 2 * bw, fw, self.height - 4 * bw, UI.C.ink)
    end
end

function UI.battery(level)
    return Battery:new{ level = level, width = UI.px(22), height = UI.px(11) }
end

-- Generic painter: a widget of fixed size whose paint function is given.
local Canvas = Widget:extend{
    width = 0,
    height = 0,
    painter = nil,
}

function Canvas:getSize()
    return Geom:new{ w = self.width, h = self.height }
end

function Canvas:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    if self.painter then self.painter(bb, x, y, self.width, self.height) end
end

function UI.canvas(w, h, painter)
    return Canvas:new{ width = w, height = h, painter = painter }
end

-- Views side by side in one frame, the open one filled. `dots`: id -> true for a view with news.
function UI.segments(w, views, active, pick, dots)
    local n = #views
    local seg_w = math.floor(w / n)
    w = seg_w * n
    local h = UI.px(42)
    local r = UI.px(10)
    local bw = math.max(1, UI.px(1.5))
    local active_i = 1
    for i, v in ipairs(views) do
        if v.id == active then active_i = i end
    end
    local frame = UI.canvas(w, h, function(bb, x, y)
        bb:paintRoundedRect(x, y, w, h, UI.C.ink, r)
        bb:paintRoundedRect(x + bw, y + bw, w - 2 * bw, h - 2 * bw, UI.C.paper, r - bw)
        local sx = x + (active_i - 1) * seg_w
        if active_i == 1 then
            bb:paintRoundedRect(sx, y, seg_w, h, UI.C.ink, r)
            bb:paintRect(sx + seg_w - r, y, r, h, UI.C.ink)
        elseif active_i == n then
            bb:paintRoundedRect(sx, y, seg_w, h, UI.C.ink, r)
            bb:paintRect(sx, y, r, h, UI.C.ink)
        else
            bb:paintRect(sx, y, seg_w, h, UI.C.ink)
        end
        for i = 2, n do
            if i ~= active_i and i - 1 ~= active_i then
                bb:paintRect(x + (i - 1) * seg_w, y + UI.px(10), math.max(1, UI.px(1)), h - 2 * UI.px(10), UI.C.line)
            end
        end
    end)
    local labels = HorizontalGroup:new{ align = "center" }
    for i, v in ipairs(views) do
        local on = i == active_i
        local label = HorizontalGroup:new{
            align = "center",
            UI.text{ text = v.label, size = 16.5, family = on and "sans_bold" or "sans", color = on and UI.C.paper or UI.C.ink,
                     max_width = seg_w - UI.px(10) },
        }
        if dots and dots[v.id] and not on then
            local d = UI.px(7)
            table.insert(label, UI.hgap(UI.px(6)))
            table.insert(label, UI.canvas(d, d, function(bb, x, y, dw)
                bb:paintCircle(x + math.floor(dw / 2), y + math.floor(dw / 2), math.floor(dw / 2), UI.C.ink)
            end))
        end
        table.insert(labels, UI.tap(UI.center(seg_w, h, label), function() pick(v.id) end))
    end
    return OverlapGroup:new{ dimen = Geom:new{ w = w, h = h }, frame, labels }
end

-- The parts of the common screens ------------------------------------------
-- The sections of Polka look the same on the iPhone, a KOReader reader and an Xteink; the sizes
-- are those of the accepted drawings (600 x 800 of them is this screen).

local function glyph(name, size, color) return require("polka_glyphs").widget(name, UI.px(size), color) end
UI.glyph = glyph

--- A black button, as wide as the line or as its words.
function UI.primary(text, w, cb, o)
    o = o or {}
    local h = UI.px(o.height or 50)
    local label = UI.text{ text = text, family = "sans_bold", size = o.size or 18, color = UI.C.paper, max_width = w and w - UI.px(20) }
    w = w or label:getSize().w + 2 * UI.px(o.hpad or 24)
    return UI.tap(FrameContainer:new{
        bordersize = 0, background = UI.C.ink, radius = UI.px(10), padding = 0, margin = 0, width = w, height = h,
        CenterContainer:new{ dimen = Geom:new{ w = w, h = h }, label },
    }, cb)
end

--- An outlined one, for what is not the main thing here.
function UI.secondary(text, w, cb, o)
    o = o or {}
    local h, border = UI.px(o.height or 48), math.max(1, UI.px(1.5))
    local label = UI.text{ text = text, size = o.size or 18, max_width = w and w - UI.px(20) }
    w = w or label:getSize().w + 2 * UI.px(o.hpad or 20)
    return UI.tap(FrameContainer:new{
        bordersize = border, color = UI.C.ink, background = UI.C.paper, radius = UI.px(10), padding = 0, margin = 0, width = w, height = h,
        CenterContainer:new{ dimen = Geom:new{ w = w - 2 * border, h = h - 2 * border }, label },
    }, cb)
end

--- Chips in lines: { { text, on = bool, callback }, … }, no wider than cw.
function UI.chips(items, cw, o)
    o = o or {}
    local gap, hpad, h = UI.px(8), UI.px(o.hpad or 17), UI.px(38)
    local border = math.max(1, UI.px(1.5))
    local lines, line, used = VerticalGroup:new{ align = "left" }, nil, 0
    for _, it in ipairs(items) do
        local label = UI.text{ text = it.text, size = 16, family = it.on and "sans_bold" or "sans",
                               color = it.on and UI.C.paper or UI.C.ink, max_width = cw - 2 * hpad }
        local w = label:getSize().w + 2 * hpad
        local chip = UI.tap(FrameContainer:new{
            bordersize = border, color = UI.C.ink, background = it.on and UI.C.ink or UI.C.paper,
            radius = math.floor(h / 2), padding = 0, margin = 0, width = w, height = h,
            CenterContainer:new{ dimen = Geom:new{ w = w - 2 * border, h = h - 2 * border }, label },
        }, it.callback or function() end)
        if line and used + gap + w <= cw then
            table.insert(line, UI.hgap(gap))
            used = used + gap
        else
            if line then table.insert(lines, UI.vgap(gap)) end
            line, used = HorizontalGroup:new{ align = "center" }, 0
            table.insert(lines, line)
        end
        table.insert(line, chip)
        used = used + w
    end
    return lines
end

--- Three numbers under a rule: { { "8 мин", "сегодня", callback }, … }. `first`: how much wider the first is.
function UI.numbers(cw, items, first, size)
    local n, unit = #items, cw / (#items - 1 + (first or 1))
    local line = math.max(1, UI.px(1))
    local cells, x, high = {}, 0, 0
    for i, it in ipairs(items) do
        local w = math.floor(i == 1 and unit * (first or 1) or i == n and cw - x or unit)
        local left = i > 1 and UI.px(14) or 0
        local room = w - left - UI.px(6)
        local value = UI.text{ text = it[1], family = "serif_bold", size = size or 27 }
        -- a long time is set smaller rather than cut
        local s = size or 27
        while value:getSize().w > room and s > 15 do
            value:free()
            s = s - 1
            value = UI.text{ text = it[1], family = "serif_bold", size = s }
        end
        local group = VerticalGroup:new{ align = "left", value, UI.vgap(UI.px(1)), UI.text{ text = it[2], size = 15, color = UI.C.text2, max_width = room } }
        cells[i] = { w = w, left = left, group = group, cb = it[3] }
        high = math.max(high, group:getSize().h)
        x = x + w
    end
    local h = high + 2 * UI.px(10)
    local row = HorizontalGroup:new{ align = "top" }
    for i, c in ipairs(cells) do
        local cell = OverlapGroup:new{ dimen = Geom:new{ w = c.w, h = h },
            UI.pad(c.group, { left = c.left, top = h - UI.px(10) - c.group:getSize().h }) }
        if i > 1 then table.insert(cell, 1, LineWidget:new{ dimen = Geom:new{ w = line, h = h }, background = UI.C.line }) end
        table.insert(row, c.cb and UI.tap(cell, c.cb) or cell)
    end
    return VerticalGroup:new{ align = "left", UI.hline(cw), row, UI.hline(cw) }
end

--- The name of a part of the screen, with something quiet on its right.
function UI.h2(cw, title, right)
    return UI.split(cw, UI.text{ text = title, family = "sans_bold", size = 18, max_width = cw - (right and right:getSize().w + UI.px(12) or 0) }, right)
end

--- «Все ›»
function UI.link(text, cb)
    return UI.tap(UI.pad(HorizontalGroup:new{ align = "center", UI.text{ text = text, size = 16, color = UI.C.text2 }, UI.hgap(UI.px(2)), glyph("right", 17, UI.C.text2) },
        { left = UI.px(20), top = UI.px(4), bottom = UI.px(4) }), cb)
end

--- A line of a list: { icon, title, note, right = widget, a function of the width that makes one, or
-- false (no arrow), cb, hold, last, pad }.
function UI.listRow(cw, o)
    local right = o.right
    if type(right) == "function" then right = right(cw) end
    if right == nil then right = glyph("right", 20, UI.C.text2) end
    local icon = o.icon and glyph(o.icon, 30)
    local left = icon and UI.px(30 + 18) or 0
    local room = cw - left - (right and right:getSize().w + UI.px(14) or 0)
    local texts = VerticalGroup:new{ align = "left", UI.fit({ text = o.title, size = 19 }, room) }
    if o.note and o.note ~= "" then
        table.insert(texts, UI.vgap(UI.px(2)))
        table.insert(texts, UI.fit({ text = o.note, size = 15, color = UI.C.text2 }, room))
    end
    local h = math.max(texts:getSize().h, icon and UI.px(30) or 0, right and right:getSize().h or 0) + 2 * UI.px(o.pad or 12)
    local body = icon and HorizontalGroup:new{ align = "center", icon, UI.hgap(UI.px(18)), texts } or texts
    local row = VerticalGroup:new{ align = "left", UI.split(cw, body, right or nil, h) }
    if not o.last then table.insert(row, UI.hline(cw)) end
    if not o.cb then return row end
    return UI.tap(row, o.cb, o.hold)
end

--- Lines of a list under one another. `room`: as high as they may be; when they are higher, they stand in
-- two columns on a screen that is wide enough, and closer together on the others; where even that is too
-- much (letters made very big), without the notes under the names.
function UI.list(cw, rows, room)
    local function column(w, from, to, pad, bare)
        local vg = VerticalGroup:new{ align = "left" }
        for i = from, to do
            local o = {}
            for k, v in pairs(rows[i]) do o[k] = v end
            o.last, o.pad = i == to, pad or o.pad
            if bare then o.note = nil end
            table.insert(vg, UI.listRow(w, o))
        end
        return vg
    end
    local n = #rows
    local one = column(cw, 1, n)
    local h = one:getSize().h
    if not room or h <= room then return one end
    if n > 2 and cw >= UI.px(640) then
        local gap, half = UI.px(32), math.ceil(n / 2)
        local w = math.floor((cw - gap) / 2)
        return HorizontalGroup:new{ align = "top", column(w, 1, half), UI.hgap(gap), column(w, half + 1, n) }
    end
    local close = column(cw, 1, n, math.max(3, 12 - math.ceil((h - room) / n / 2 / UI.px(1))))
    if close:getSize().h <= room then return close end
    return column(cw, 1, n, 9, true)
end

--- A fact: its name on the left, its value on the right, an arrow when it opens something.
function UI.factRow(cw, name, value, cb, last)
    local right = HorizontalGroup:new{ align = "center", UI.text{ text = value, size = 17, family = "sans_bold", max_width = math.floor(cw * 0.66) } }
    if cb then
        table.insert(right, UI.hgap(UI.px(4)))
        table.insert(right, glyph("right", 18))
    end
    local left = UI.text{ text = name, size = 17, max_width = cw - right:getSize().w - UI.px(12) }
    local row = VerticalGroup:new{ align = "left", UI.split(cw, left, right, math.max(left:getSize().h, right:getSize().h) + 2 * UI.px(7)) }
    if not last then table.insert(row, UI.hline(cw)) end
    return cb and UI.tap(row, cb) or row
end

--- «‹ 1 из 3 ›»: pages of a list. Nothing when there is one.
function UI.pager(page, pages, on_turn, on_jump)
    if pages < 2 then return nil end
    local function arrow(name, enabled, delta)
        return UI.tap(UI.center(UI.px(56), UI.px(44), glyph(name, 24, enabled and UI.C.ink or UI.C.line)), enabled and function() on_turn(delta) end or function() end)
    end
    local label = UI.center(nil, UI.px(44), UI.text{ text = string.format("%d из %d", page, pages), size = 16, family = "sans_bold" })
    return HorizontalGroup:new{ align = "center", arrow("left", page > 1, -1), on_jump and UI.tap(label, on_jump) or label, arrow("right", page < pages, 1) }
end

-- Kindle's status line: Wi‑Fi on the left, the clock in the middle,
-- battery on the right.
function UI.statusRow(w, h)
    local IconWidget = require("ui/widget/iconwidget")
    local NetworkMgr = require("ui/network/manager")
    local datetime = require("datetime")
    h = h or UI.px(30)
    local left
    if Device:hasWifiToggle() and NetworkMgr:isWifiOn() then
        left = IconWidget:new{ icon = "wifi.open.100", width = UI.px(18), height = UI.px(18) }
    else
        left = UI.text{ text = "", size = 13 }
    end
    -- «05:03», as everywhere in Polka
    local clock = UI.text{ text = G_reader_settings:isTrue("twelve_hour_clock") and datetime.secondsToHour(os.time(), true) or os.date("%H:%M"),
                           size = 14, family = "sans_bold" }
    local right = HorizontalGroup:new{ align = "center" }
    local powerd = Device:getPowerDevice()
    if Device:hasBattery() and powerd then
        local ok, level = pcall(powerd.getCapacity, powerd)
        level = ok and tonumber(level) or nil
        if level then
            local charging = false
            pcall(function() charging = powerd:isCharging() end)
            table.insert(right, UI.text{ text = string.format(charging and "%d %% ⚡" or "%d %%", level), size = 13, color = UI.C.text2 })
            table.insert(right, UI.hgap(UI.px(6)))
            table.insert(right, UI.battery(level))
        end
    end
    local row = OverlapGroup:new{
        dimen = Geom:new{ w = w, h = h },
        LeftContainer:new{ dimen = Geom:new{ w = w, h = h }, left },
        CenterContainer:new{ dimen = Geom:new{ w = w, h = h }, clock },
        RightContainer:new{ dimen = Geom:new{ w = w, h = h }, right },
    }
    return row
end

-- An icon from KOReader's symbols font (Font Awesome code points).
function UI.icon(codepoint, size, color)
    return TextWidget:new{
        text = require("util").unicodeCodepointToUtf8(codepoint),
        face = Font:getFace("nerdfonts/symbols.ttf", size or 18),
        fgcolor = color or UI.C.ink,
        padding = 0,
    }
end

-- Russian plural forms: plural(5, "книга", "книги", "книг") -> "книг"
function UI.plural(n, one, few, many)
    n = math.abs(math.floor(n or 0))
    local n10, n100 = n % 10, n % 100
    if n10 == 1 and n100 ~= 11 then return one end
    if n10 >= 2 and n10 <= 4 and (n100 < 10 or n100 >= 20) then return few end
    return many
end

function UI.books(n)
    return string.format("%d %s", n, UI.plural(n, "книга", "книги", "книг"))
end

function UI.quotes(n)
    return string.format("%d %s", n, UI.plural(n, "цитата", "цитаты", "цитат"))
end

function UI.articles(n)
    return string.format("%d %s", n, UI.plural(n, "статья", "статьи", "статей"))
end

-- Numbers and times the one way Polka says them on every device: the site's docs/RULES.md,
-- its examples in tests/rules.json. A no-break space between a number and its unit.

-- «1 ч 49 мин»: never more than was read, no seconds; from a hundred hours on the minutes say nothing.
function UI.duration(secs, short)
    local m = math.floor(math.max(0, tonumber(secs) or 0) / 60)
    local h = math.floor(m / 60)
    if h == 0 then return string.format("%d\194\160мин", m) end
    if short or m % 60 == 0 or h >= 100 then return string.format("%d\194\160ч", h) end
    return string.format("%d\194\160ч %d\194\160мин", h, m % 60)
end

-- «≈ 40 мин», «≈ 5 ч»: a guess does not pretend to know the minutes of the fifth hour.
function UI.timeLeft(secs)
    secs = tonumber(secs) or 0
    if secs < 3570 then return string.format("≈\194\160%d\194\160мин", math.max(1, math.floor(secs / 60 + 0.5))) end
    return string.format("≈\194\160%d\194\160ч", math.floor(secs / 3600 + 0.5))
end

-- How much is read, of a hundred: rounded down, and the whole hundred is for a finished book
-- alone (`done`). p is a fraction (0.62).
function UI.percentNumber(p, done)
    if done then return 100 end
    return math.max(0, math.min(99, math.floor((tonumber(p) or 0) * 100 + 1e-6)))
end

function UI.percent(p, done)
    return string.format("%d\194\160%%", UI.percentNumber(p, done))
end

-- Thin space thousands separator: 12345 -> "12 345"
function UI.number(n)
    local s = tostring(math.floor(n or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1 "):reverse()
    return (out:gsub("^ ", ""))
end

--- «сегодня», «вчера», «29 декабря»: a day, by this reader's clock.
function UI.day(t, now)
    local d, today = os.date("*t", t), os.date("*t", now or os.time())
    local function noon(x) return os.time{ year = x.year, month = x.month, day = x.day, hour = 12 } end
    local ago = math.floor((noon(today) - noon(d)) / 86400 + 0.5)
    return ago == 0 and "сегодня" or ago == 1 and "вчера" or d.day .. " " .. UI.MONTHS_GEN[d.month]
end

--- «сегодня в 09:40», «вчера в 23:10», «29 декабря в 22:10»: a moment.
function UI.when(t, now)
    return UI.day(t, now) .. os.date(" в %H:%M", t)
end

UI.MONTHS_GEN = { "января", "февраля", "марта", "апреля", "мая", "июня", "июля", "августа", "сентября", "октября", "ноября", "декабря" }
UI.MONTHS_SHORT = { "янв", "фев", "мар", "апр", "май", "июн", "июл", "авг", "сен", "окт", "ноя", "дек" }
UI.WEEKDAYS = { "Пн", "Вт", "Ср", "Чт", "Пт", "Сб", "Вс" }

-- Containers re-exported so screens need a single require.
UI.HorizontalGroup = HorizontalGroup
UI.VerticalGroup = VerticalGroup
UI.FrameContainer = FrameContainer
UI.OverlapGroup = OverlapGroup
UI.Geom = Geom

return UI
