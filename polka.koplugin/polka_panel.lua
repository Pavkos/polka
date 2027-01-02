-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: the quick panel.

Opens with a swipe down from the top, over an open book and over every screen of Polka, as on a
Kindle: the light, its warmth, and what is switched on and off many times a day. KOReader's own
menu, which used to open there, is behind the last line.

  Wi‑Fi · Ночной режим · Синхронизировать · Настройки
  Подсветка · 12                          [ on ]
  −  ━━━━━●──────────────  +
  Тёплый свет · 6
  −  ━━●─────────────────  +
  Меню KOReader ›

A tap under the panel or a swipe up closes it.
]]

local Device = require("device")
local Event = require("ui/event")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local InputContainer = require("ui/widget/container/inputcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local Screen = Device.screen

local UI = require("polka_ui")

local Panel = InputContainer:extend{
    name = "polka_panel",
    reader = nil, -- the open book (polka_reader) ...
    shell = nil,  -- ... or the screen of Polka under the panel
}

-- On paper that answers slowly a drag is followed by the light at once and by the picture this often.
local REDRAW = 0.15

local function powerd() return Device:getPowerDevice() end

-- The light: one more step than the numbers, 0 is off. ------------------------------------

local Light = {}

function Light.has() return Device:hasFrontlight() and powerd() ~= nil end
function Light.max() return math.max(1, powerd().fl_max or 10) end
function Light.on() return powerd():isFrontlightOn() and true or false end
-- What is set, also while the light is off: that is what it comes back to.
function Light.level()
    local p = powerd()
    return math.max(0, math.min(Light.max(), Light.on() and p:frontlightIntensity() or p.fl_intensity or 0))
end
function Light.set(n)
    local p = powerd()
    n = math.max(p.fl_min or 0, math.min(Light.max(), n))
    if n <= (p.fl_min or 0) then
        p:turnOffFrontlight()
    else
        p:setIntensity(n)
        if not Light.on() then p:turnOnFrontlight() end
    end
    if p.updateResumeFrontlightState then p:updateResumeFrontlightState() end
end
function Light.toggle()
    local p = powerd()
    p:toggleFrontlight()
    if p.updateResumeFrontlightState then p:updateResumeFrontlightState() end
end

local Warmth = {}

function Warmth.has() return Light.has() and Device:hasNaturalLight() and powerd().toNativeWarmth ~= nil end
function Warmth.max() return math.max(1, powerd().fl_warmth_max or 100) end
function Warmth.level()
    local p = powerd()
    return math.max(0, math.min(Warmth.max(), p:toNativeWarmth(p:frontlightWarmth() or 0)))
end
function Warmth.set(n)
    local p = powerd()
    p:setWarmth(p:fromNativeWarmth(math.max(0, math.min(Warmth.max(), n))))
end

Panel.Light, Panel.Warmth = Light, Warmth

-- «−» and «+». A Kindle has 24 levels, and it goes one by one. Others have a hundred: one by one too where it is
-- dark and each of them is seen, by five further on.
function Panel.beside(what, by)
    local n, max = what.level(), what.max()
    if max <= 30 then return n + by end
    local dark, five = math.floor(max / 10), math.floor(max / 20)
    if by > 0 then return n < dark and n + 1 or (math.floor(n / five) + 1) * five end
    return n <= dark and n - 1 or (math.ceil(n / five) - 1) * five
end

-- Opening -----------------------------------------------------------------------------------

--- o: { reader = … } over an open book, { shell = … } over a screen of Polka.
function Panel.show(o)
    if Panel.current then return Panel.current end
    local panel = Panel:new{ reader = o.reader, shell = o.shell }
    UIManager:show(panel)
    return panel
end

--- A swipe that asks for it: down, from the upper third of the screen.
function Panel.asked(ges)
    local y = ges and ges.pos and ges.pos.y
    return ges and ges.direction == "south" and y ~= nil and y <= Screen:getHeight() / 3
end

function Panel:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ges_events = {
        TapPanel = { GestureRange:new{ ges = "tap", range = self.dimen } },
        PanPanel = { GestureRange:new{ ges = "pan", range = self.dimen } },
        PanReleasePanel = { GestureRange:new{ ges = "pan_release", range = self.dimen } },
        SwipePanel = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        HoldPanel = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    if Device:hasKeys() then self.key_events = { Close = { { Device.input.group.Back } } } end
    self:build()
end

-- Drawing -----------------------------------------------------------------------------------

-- A round switch with its name under it (in letters of `text` size), filled while it is on.
function Panel:round(w, o, text)
    local size = UI.px(60)
    local color = o.on and UI.C.paper or UI.C.ink
    local circle = FrameContainer:new{
        width = size, height = size, margin = 0, padding = 0,
        bordersize = o.on and 0 or math.max(1, UI.px(1.5)), color = UI.C.ink,
        background = o.on and UI.C.ink or UI.C.paper, radius = math.floor(size / 2),
        UI.center(size - (o.on and 0 or 2 * math.max(1, UI.px(1.5))), size - (o.on and 0 or 2 * math.max(1, UI.px(1.5))), UI.glyph(o.icon, 28, color)),
    }
    local col = VerticalGroup:new{ align = "center", circle, UI.vgap(UI.px(7)),
        UI.text{ text = o.label, size = text, max_width = w } }
    return UI.tap(UI.center(w, col:getSize().h, col), o.cb)
end

-- The line with the knob. What is left of the knob is filled; it is pale while the light is off.
local function track(w, h, level, max, pale)
    return UI.canvas(w, h, function(bb, x, y)
        local r = UI.px(11)
        local x0, span = x + r, w - 2 * r
        local cy = y + math.floor(h / 2)
        local thin, thick = math.max(2, UI.px(2)), math.max(4, UI.px(6))
        local kx = x0 + math.floor(span * level / max + 0.5)
        local ink = pale and UI.C.mid or UI.C.ink
        bb:paintRect(x0, cy - math.floor(thin / 2), span, thin, UI.C.mid)
        if kx > x0 then bb:paintRoundedRect(x0 - math.floor(thick / 2), cy - math.floor(thick / 2), kx - x0 + math.floor(thick / 2), thick, ink, math.floor(thick / 2)) end
        bb:paintCircle(kx, cy, r, ink)
        bb:paintCircle(kx, cy, r - math.max(2, UI.px(2)), UI.C.paper)
    end)
end

-- «Подсветка · 12», a switch on the right, and the line between «−» and «+». W: with the margins M, which
-- also answer to the finger.
function Panel:slider(W, M, o)
    local cw = W - 2 * M
    local head = UI.pad(UI.split(cw, HorizontalGroup:new{ align = "center",
        UI.text{ text = o.title, family = "sans_bold", size = 17 }, UI.hgap(UI.px(8)),
        UI.text{ text = o.value, size = 17, color = UI.C.text2 } },
        o.switch and UI.tap(UI.pad(UI.switch(o.switch.on), { left = UI.px(24), top = UI.px(8), bottom = UI.px(8) }), o.switch.cb) or nil, UI.px(36)), { left = M, right = M })
    local h, side = UI.px(50), UI.px(48)
    local function step(name, by)
        local icon = UI.glyph(name, 26)
        local rest, over = side - icon:getSize().w, math.floor((h - icon:getSize().h) / 2)
        return UI.tap(UI.pad(icon, { left = by > 0 and rest or M, right = by < 0 and rest or M, top = over, bottom = h - icon:getSize().h - over }),
            function() self:change(o.what, Panel.beside(o.what, by)) end)
    end
    local w = cw - 2 * side
    local line = track(w, h, o.what.level(), o.what.max(), o.pale)
    self.lines[#self.lines + 1] = { widget = line, what = o.what, pad = UI.px(11) }
    return VerticalGroup:new{ align = "left", head, HorizontalGroup:new{ align = "center", step("minus", -1), line, step("plus", 1) } }
end

-- What stands under the two arrows.
function Panel:syncLabel()
    local Web = require("polka_web")
    if not Web.configured() then return "Подключить" end
    if Web.pid then return "Синхронизирую…" end
    if self.synced then return self.synced end
    return "Синхронизировать"
end

function Panel:build()
    if self[1] then self[1]:free() end
    self.lines = {}
    local W = self.dimen.w
    local M = UI.px(20)
    local cw = W - 2 * M
    local vg = VerticalGroup:new{ align = "left" }
    local function add(widget) table.insert(vg, UI.pad(widget, { left = M, right = M })) end
    local function gap(h) table.insert(vg, UI.vgap(UI.px(h))) end
    gap(4)
    add(UI.statusRow(cw, UI.px(28)))
    gap(12)

    local buttons = {}
    if Device:hasWifiToggle() then
        local Wifi = require("polka_wifi")
        local on = require("ui/network/manager"):isWifiOn()
        buttons[#buttons + 1] = { icon = "wifi", label = Wifi.connecting and "Подключаюсь…" or "Wi‑Fi", on = on or Wifi.connecting, cb = function() self:toggleWifi(on) end }
    end
    local night = G_reader_settings:isTrue("night_mode")
    buttons[#buttons + 1] = { icon = "moon", label = "Ночной режим", on = night, cb = function() self:toggleNight() end }
    buttons[#buttons + 1] = { icon = "sync", label = self:syncLabel(), on = require("polka_web").pid ~= nil, cb = function() self:sync() end }
    buttons[#buttons + 1] = { icon = "gear", label = "Настройки", cb = function() self:settings() end }
    local row, w, words = HorizontalGroup:new{ align = "top" }, math.floor(cw / #buttons), {}
    for i, b in ipairs(buttons) do words[i] = b.label end
    local size = UI.sizeFor(words, "sans", w - UI.px(4), 14, 9)
    for _, b in ipairs(buttons) do table.insert(row, self:round(w, b, size)) end
    add(row)
    gap(14)

    if Light.has() then
        add(UI.hline(cw))
        gap(8)
        local on = Light.on()
        table.insert(vg, self:slider(W, M, { title = "Подсветка", value = on and tostring(Light.level()) or "выключена", what = Light, pale = not on,
            switch = { on = on, cb = function() Light.toggle() self:redraw() end } }))
        if Warmth.has() then
            gap(4)
            table.insert(vg, self:slider(W, M, { title = "Тёплый свет", value = tostring(Warmth.level()), what = Warmth, pale = not on }))
        end
        gap(6)
    end
    add(UI.hline(cw))
    table.insert(vg, UI.tap(UI.pad(HorizontalGroup:new{ align = "center", UI.text{ text = "Меню KOReader", size = 15, color = UI.C.text2 }, UI.hgap(UI.px(2)), UI.glyph("right", 17, UI.C.text2) },
        { left = M, top = UI.px(12), bottom = UI.px(14), right = UI.px(30) }), function() self:koreader() end))
    table.insert(vg, UI.hline(W, UI.C.ink, math.max(2, UI.px(2))))

    self.frame = FrameContainer:new{ background = UI.C.paper, bordersize = 0, padding = 0, margin = 0, vg }
    self[1] = OverlapGroup:new{ dimen = Geom:new{ w = W, h = self.dimen.h }, self.frame }
end

function Panel:region()
    return Geom:new{ x = 0, y = 0, w = self.dimen.w, h = self.frame:getSize().h }
end

function Panel:redraw()
    if self._later then
        UIManager:unschedule(self._later)
        self._later = nil
    end
    local before = self.frame:getSize().h
    self:build()
    local region = self:region()
    region.h = math.max(region.h, before)
    UIManager:setDirty(self, "ui", region)
end

-- The picture waits for the finger a little, the light does not.
function Panel:redrawSoon()
    if self._later then return end
    self._later = function()
        self._later = nil
        if Panel.current == self then self:redraw() end
    end
    UIManager:scheduleIn(REDRAW, self._later)
end

-- Gestures -----------------------------------------------------------------------------------

-- The line under the finger: { what, widget }, and the level at this place of it.
function Panel:lineAt(pos)
    for _, l in ipairs(self.lines) do
        local d = l.widget.dimen
        if d and pos and pos.y >= d.y and pos.y < d.y + d.h and pos.x >= d.x - l.pad and pos.x < d.x + d.w + l.pad then return l end
    end
end

local function levelAt(l, x)
    local d = l.widget.dimen
    local f = (x - d.x - l.pad) / math.max(1, d.w - 2 * l.pad)
    return math.floor(math.max(0, math.min(1, f)) * l.what.max() + 0.5)
end

function Panel:change(what, n, soon)
    n = math.max(0, math.min(what.max(), n))
    local was_on = what ~= Light or Light.on()
    if n ~= what.level() or not was_on or (what == Light and n == 0 and was_on) then what.set(n) end
    if soon then self:redrawSoon() else self:redraw() end
end

function Panel:onTapPanel(_, ges)
    local pos = ges and ges.pos
    local l = self:lineAt(pos)
    if l then
        self:change(l.what, levelAt(l, pos.x))
    elseif pos and pos.y >= self:region().h then
        self:close()
    end
    return true
end

function Panel:onPanPanel(_, ges)
    local l = self.dragged
    if not l then
        l = self:lineAt(ges and (ges.start_pos or ges.pos))
        if not l then return true end
        self.dragged = { what = l.what, widget = { dimen = l.widget.dimen:copy() }, pad = l.pad } -- the widget itself is drawn anew on the way
        l = self.dragged
    end
    self:change(l.what, levelAt(l, ges.pos.x), true)
    return true
end

function Panel:onPanReleasePanel(_, ges)
    local l = self.dragged
    self.dragged = nil
    if l and ges and ges.pos then self:change(l.what, levelAt(l, ges.pos.x)) end
    return true
end

function Panel:onSwipePanel(_, ges)
    local l = self.dragged or self:lineAt(ges and ges.pos)
    self.dragged = nil
    if l and ges.end_pos and (ges.direction == "east" or ges.direction == "west") then
        self:change(l.what, levelAt(l, ges.end_pos.x))
    elseif ges and ges.direction == "north" then
        self:close()
    end
    return true
end

function Panel:onHoldPanel() return true end

-- What the buttons do --------------------------------------------------------------------------

function Panel:toggleWifi(on)
    local Wifi = require("polka_wifi")
    if Wifi.connecting then return end
    Wifi.toggle(not on, function() if Panel.current == self then self:redraw() end end)
    self:redraw()
end

function Panel:toggleNight()
    UIManager:broadcastEvent(Event:new("ToggleNightMode"))
    self:build()
    UIManager:setDirty("all", "full")
end

-- The exchange goes on while the panel is open, and the panel says when it is over.
function Panel:sync()
    local Web = require("polka_web")
    if not Web.configured() then
        return self:leave(function() self:openPage("connect") end)
    end
    if Web.pid then return end
    local function go()
        self.synced = nil
        Web.tap()
        if Panel.current ~= self then return end
        self:redraw()
        self:watch()
    end
    if Web.online() then return go() end
    require("polka_wifi").run("Нужен, чтобы синхронизировать.", go)
end

function Panel:watch()
    if self._watch then return end
    self._watch = function()
        self._watch = nil
        if Panel.current ~= self then return end
        local Web = require("polka_web")
        if Web.pid then return self:watch() end
        local last = Web.last
        self.synced = last and last.ok and "Обмен в " .. os.date("%H:%M", last.at) or "Не получилось"
        self:redraw()
    end
    UIManager:scheduleIn(0.7, self._watch)
end

-- Closes first, then opens what was asked for.
function Panel:leave(fn)
    self:close()
    UIManager:nextTick(function() UI.safely(fn) end)
end

function Panel:openPage(id)
    if self.shell then
        if self.shell.page and self.shell.page.id == id then return end
        return self.shell:openPage(id)
    end
    self.reader.plugin:onPolkaShow(id)
end

function Panel:settings()
    self:leave(function() self:openPage("settings") end)
end

function Panel:koreader()
    self:leave(function()
        if self.shell then return self.shell:openKOReaderMenu() end
        local ui = self.reader.ui
        if ui.document then ui.menu:onShowMenu() end
    end)
end

-- Lifecycle ---------------------------------------------------------------------------------------

function Panel:onShow()
    Panel.current = self
    UIManager:setDirty(self, "ui", self:region())
    return true
end

function Panel:close()
    UIManager:close(self, "ui", self:region())
end

function Panel:onClose()
    self:close()
    return true
end

function Panel:onCloseWidget()
    if Panel.current == self then Panel.current = nil end
    for _, name in ipairs{ "_later", "_watch" } do
        if self[name] then UIManager:unschedule(self[name]) end
        self[name] = nil
    end
    if self[1] then
        self[1]:free()
        self[1] = nil
    end
end

-- The screen was turned.
function Panel:onSetDimensions()
    self:close()
end

return Panel
