-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: «Продолжили с iPhone · вчера в 23:10» and «Вернуться», over the foot of the page.

A book opens at once at the newest place of the card (polka_places). The strip
says where that place is from and leads back to the one this reader had. It goes
with the first page turned, with a tap on it, or by itself in a while.

The same strip offers a place that came too late for that, after a page was turned here: «На iPhone · 60 % ·
вчера в 23:10», «Перейти». That one stays while the pages are turned.

It is painted by KOReader's reading view, over the page: a window of its own would
take the page turns for itself. It hears the taps before the page does, and only
those on it.
]]

local Device = require("device")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local Screen = Device.screen

local UI = require("polka_ui")

local Strip = { SHOWN = 15 } -- seconds

local HEIGHT, GAP = 44, 10

local View = {}
View.__index = View

function View:region()
    local h = UI.px(HEIGHT) + 2 * UI.px(GAP)
    return Geom:new{ x = 0, y = Screen:getHeight() - h, w = Screen:getWidth(), h = h }
end

-- What is said and what can be done about it, on grey. Returns also where the button begins.
local function bar(w, text, button)
    local pad = UI.px(14)
    local act = UI.text{ text = button, family = "sans_bold", size = 16 }
    local act_w = act:getSize().w
    return UI.pill(UI.split(w - 2 * pad, UI.text{ text = text, size = 15, max_width = w - 2 * pad - act_w - UI.px(16) }, act, UI.px(HEIGHT)),
        { border = 0, background = UI.C.tint, radius = UI.px(8), hpad = pad, vpad = 0 }), w - pad - act_w - UI.px(16)
end

--- The same as a widget of a window of its own.
function Strip.bar(w, text, button, cb)
    return UI.tap((bar(w, text, button)), cb)
end

-- The strip for this width of the page (the screen can be turned meanwhile).
function View:build(width)
    if self.width == width then return end
    self:free()
    self.width = width
    self.margin = UI.px(16)
    local button_x
    self.box, button_x = bar(width - 2 * self.margin, self.text, self.button)
    self.button_x = self.margin + button_x
end

function View:free()
    if self.box then self.box:free() end
    self.box, self.width = nil, nil
end

function View:paintTo(bb, x, y)
    local r = self:region()
    self:build(r.w)
    bb:paintRect(x + r.x, y + r.y, r.w, r.h, UI.C.paper)
    bb:paintRect(x + r.x, y + r.y, r.w, math.max(1, UI.px(1)), UI.C.line)
    self.box:paintTo(bb, x + self.margin, y + r.y + UI.px(GAP))
end

function View:onTap(ges)
    local pos = ges and ges.ges == "tap" and ges.pos
    if not pos or pos.y < self:region().y then return false end
    self:build(Screen:getWidth())
    local back = pos.x >= self.button_x and self.back
    Strip.hide(self.ui)
    if back then UI.safely(back) end
    return true
end

--- Shows the strip over the page of an open book: { text, button, back = function, stays = true: also over the
-- pages turned meanwhile }.
function Strip.show(ui, o)
    Strip.drop(ui)
    local view = ui.view
    if not view or not view.registerViewModule then return end
    local s = setmetatable({ ui = ui, text = o.text, button = o.button, back = o.back, stays = o.stays }, View)
    view:registerViewModule("polka_strip", s)
    ui._polka_strip = s
    -- this book's reader alone: the class and its touch zones stay as they are
    s.saved = rawget(ui, "onGesture")
    local usual = ui.onGesture
    s.gesture = function(this, ges, ...)
        if ui._polka_strip == s and s:onTap(ges) then return true end
        return usual(this, ges, ...)
    end
    ui.onGesture = s.gesture
    s.timer = function() Strip.hide(ui) end
    UIManager:scheduleIn(Strip.SHOWN, s.timer)
    UIManager:setDirty(ui.dialog or ui, "ui", s:region())
end

--- Takes the strip away without drawing: the page is being drawn anew, or closed.
function Strip.drop(ui)
    local s = ui and ui._polka_strip
    if not s then return end
    ui._polka_strip = nil
    UIManager:unschedule(s.timer)
    if ui.view and ui.view.view_modules then ui.view.view_modules.polka_strip = nil end
    if rawget(ui, "onGesture") == s.gesture then rawset(ui, "onGesture", s.saved) end
    s:free()
    return s
end

--- Takes the strip away and shows the page under it.
function Strip.hide(ui)
    local s = Strip.drop(ui)
    if s and ui.document then UIManager:setDirty(ui.dialog or ui, "ui", s:region()) end
end

return Strip
