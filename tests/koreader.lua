-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[
KOReader's widgets as far as Polka's screens need them, for tests that run without KOReader.

They measure and place themselves the way KOReader's do (a group that was measured keeps its size
until resetLayout, a frame is as big as what is in it, a text without width is an error), so the real
polka_ui stands on them and a test sees what a reader would: K.draw(widget) gives every text with its
place on the screen. Letters have an average width; nothing is really drawn.

    local K = dofile('tests/koreader.lua')
    K.install{ w = 1072, h = 1448, scale = 1.79 }
    local seen = K.draw(widget)          -- { { text, x, y, w, h, cut }, … }
    K.tap(widget, 'Читать')              -- what a finger on that text does
]]

local K = { w = 600, h = 800, scale = 1, shown = {}, scheduled = {}, dirty = 0 }

local function round(n) return math.floor(n + 0.5) end
local function letters(s) return #(tostring(s):gsub('[\128-\191]', '')) end
K.letters = letters

-- Classes ----------------------------------------------------------------------------

local Base = {}
function Base:extend(o)
    o = o or {}
    setmetatable(o, self)
    self.__index = self
    return o
end
function Base:new(o)
    o = self:extend(o)
    if o._init then o:_init() end
    if o.init then o:init() end
    return o
end

local Geom = Base:extend{ x = 0, y = 0, w = 0, h = 0 }
function Geom:new(o) return Geom:extend(o) end
function Geom:copy() return Geom:new{ x = self.x, y = self.y, w = self.w, h = self.h } end
function Geom:contains(g) return g.x >= self.x and g.y >= self.y and g.x + g.w <= self.x + self.w and g.y + g.h <= self.y + self.h end
function Geom:notIntersectWith(g) return self.x >= g.x + g.w or self.y >= g.y + g.h or g.x >= self.x + self.w or g.y >= self.y + self.h end
function Geom:intersectWith(g) return not self:notIntersectWith(g) end

local Widget = Base:extend{}
function Widget:getSize() return self.dimen end
function Widget:paintTo() end
function Widget:free() end
function Widget:handleEvent(event)
    if self[event.handler] then return self[event.handler](self, unpack(event.args or {})) end
end

local Container = Widget:extend{}
function Container:getSize()
    if self.dimen then return self.dimen end
    return self[1] and self[1]:getSize() or Geom:new{}
end
function Container:paintTo(bb, x, y)
    if not self[1] then return end
    if not self.dimen then
        local s = self[1]:getSize()
        self.dimen = Geom:new{ w = s.w, h = s.h }
    end
    self[1]:paintTo(bb, x + (self.dimen.x or 0), y + (self.dimen.y or 0))
end
function Container:free() for _, w in ipairs(self) do if w.free then w:free() end end end
function Container:clear() self:free(); while table.remove(self) do end end

local Input = Container:extend{}
function Input:_init() self.ges_events, self.key_events = self.ges_events or {}, self.key_events or {} end
function Input:paintTo(bb, x, y)
    if not self[1] then return end
    local s = self:getSize()
    self.dimen = self.dimen or Geom:new{ w = s.w, h = s.h }
    self.dimen.x, self.dimen.y = x, y
    self[1]:paintTo(bb, x, y)
end

local function placed(across, down)
    local C = Container:extend{}
    function C:paintTo(bb, x, y)
        local s, d = self[1]:getSize(), self.dimen
        self[1]:paintTo(bb, x + math.floor((d.w - s.w) * across), y + math.floor((d.h - s.h) * down))
    end
    return C
end

local Vertical = Container:extend{ align = 'center' }
function Vertical:getSize()
    if not self._size then
        self._size, self._at = { w = 0, h = 0 }, {}
        for i, w in ipairs(self) do
            local s = w:getSize()
            self._at[i] = { w = s.w, y = self._size.h }
            self._size.h, self._size.w = self._size.h + s.h, math.max(self._size.w, s.w)
        end
    end
    return self._size
end
function Vertical:paintTo(bb, x, y)
    local size = self:getSize()
    for i, w in ipairs(self) do
        local at = self._at[i]
        assert(at, 'a group got something after it was measured (resetLayout)')
        local dx = self.align == 'center' and math.floor((size.w - at.w) / 2) or self.align == 'right' and size.w - at.w or 0
        w:paintTo(bb, x + dx, y + at.y)
    end
end
function Vertical:resetLayout() self._size, self._at = nil, nil end
function Vertical:free() self:resetLayout(); Container.free(self) end

local Horizontal = Container:extend{ align = 'center' }
function Horizontal:getSize()
    if not self._size then
        self._size, self._at = { w = 0, h = 0 }, {}
        for i, w in ipairs(self) do
            local s = w:getSize()
            self._at[i] = { h = s.h, x = self._size.w }
            self._size.w, self._size.h = self._size.w + s.w, math.max(self._size.h, s.h)
        end
    end
    return self._size
end
function Horizontal:paintTo(bb, x, y)
    local size = self:getSize()
    for i, w in ipairs(self) do
        local at = self._at[i]
        assert(at, 'a group got something after it was measured (resetLayout)')
        local dy = self.align == 'center' and math.floor((size.h - at.h) / 2) or self.align == 'bottom' and size.h - at.h or 0
        w:paintTo(bb, x + at.x, y + dy)
    end
end
Horizontal.resetLayout, Horizontal.free = Vertical.resetLayout, Vertical.free

local Overlap = Container:extend{}
function Overlap:init()
    local w, h = 0, 0
    for _, c in ipairs(self) do local s = c:getSize(); w, h = math.max(w, s.w), math.max(h, s.h) end
    self.dimen = Geom:new{ w = self.dimen and self.dimen.w or w, h = self.dimen and self.dimen.h or h }
end
function Overlap:getSize() return self.dimen end
function Overlap:paintTo(bb, x, y)
    for _, c in ipairs(self) do
        local s, o = c:getSize(), c.overlap_offset
        local dx = c.overlap_align == 'right' and self.dimen.w - s.w or c.overlap_align == 'center' and math.floor((self.dimen.w - s.w) / 2) or o and o[1] or 0
        c:paintTo(bb, x + dx, y + (o and o[2] or 0))
    end
end

local Frame = Container:extend{ bordersize = 2, margin = 0, padding = 5 }
function Frame:sides()
    local p = self.padding
    return self.padding_left or p, self.padding_right or p, self.padding_top or p, self.padding_bottom or p
end
function Frame:getSize()
    local l, r, t, b = self:sides()
    local s, e = self[1] and self[1]:getSize() or { w = 0, h = 0 }, 2 * (self.margin + self.bordersize)
    return Geom:new{ w = s.w + e + l + r, h = s.h + e + t + b }
end
function Frame:paintTo(bb, x, y)
    local s = self:getSize()
    self.dimen = Geom:new{ x = x, y = y, w = s.w, h = s.h }
    local l, _, t = self:sides()
    local e = self.margin + self.bordersize
    if self.background then bb.back(self.background, x, y, self.width or s.w, self.height or s.h) end
    if self[1] then self[1]:paintTo(bb, x + e + l, y + e + t) end
end

local Text = Widget:extend{ padding = 2, truncate_with_ellipsis = true }
function Text:measure()
    if self._w then return end
    self.text = tostring(self.text or '')
    local size = self.face.size
    self._w = math.ceil(letters(self.text) * size * (self.face.bold and 0.6 or 0.55))
    self._h, self._baseline_h = math.ceil(size * 1.36) + 2 * self.padding, round(size * 1.07) + self.padding
    if self.max_width then
        assert(self.max_width > 0, 'a text without width: ' .. self.text)
        if self._w > self.max_width then self._w, self.cut = self.max_width, true end
    end
end
function Text:getSize()
    self:measure()
    return Geom:new{ w = self._w, h = self.forced_height or self._h }
end
function Text:getWidth() return self:getSize().w end
function Text:isTruncated() self:measure(); return self.cut or false end
function Text:setText(s) self.text, self._w, self.cut = s, nil, nil end
function Text:free() self._w = nil end
function Text:paintTo(bb, x, y)
    self:measure()
    self.dimen = Geom:new{ x = x, y = y, w = self._w, h = self.forced_height or self._h }
    bb.note(self, x, y, self._w, self.forced_height or self._h)
end

local Box = Widget:extend{ line_height = 0.3, alignment = 'left' }
function Box:init()
    assert(self.width and self.width > 0, 'a paragraph without width: ' .. tostring(self.text))
    local size, per = self.face.size, self.face.size * (self.face.bold and 0.6 or 0.55)
    local lines, used = 0, nil
    for para in (tostring(self.text or '') .. '\n'):gmatch('(.-)\n') do
        used, lines = 0, lines + 1
        for word in para:gmatch('%S+') do
            local w = letters(word) * per
            if used > 0 and used + per * 0.5 + w > self.width then lines, used = lines + 1, 0 end
            while w > self.width do lines, w = lines + 1, w - self.width end
            used = used + (used > 0 and per * 0.5 or 0) + w
        end
    end
    local line = round((1 + self.line_height) * size)
    local room = self.height and math.max(1, math.floor(self.height / line))
    self.lines = room and math.min(lines, room) or lines
    self.cut = room ~= nil and lines > room
    self._h = self.height and not self.height_adjust and self.height or self.lines * line
end
function Box:getSize() return Geom:new{ w = self.width, h = self._h } end
function Box:getTextHeight() return self._h end
function Box:paintTo(bb, x, y) bb.note(self, x, y, self.width, self._h) end

local function sized(w, h) return function(self) return Geom:new{ w = self[w] or 0, h = h and self[h] or 0 } end end
local HSpan, VSpan, Picture = Widget:extend{}, Widget:extend{}, Widget:extend{}
HSpan.getSize = sized('width')
function VSpan:getSize() return Geom:new{ w = 0, h = self.width or 0 } end
Picture.getSize = sized('width', 'height')

-- A bitmap that remembers only its size; painting on it does nothing.
local function bitmap(w, h)
    return setmetatable({ getWidth = function() return w end, getHeight = function() return h end }, { __index = function() return function() end end })
end
K.bitmap = bitmap

-- KOReader around them ---------------------------------------------------------------

K.settings = {}
K.UIManager = {
    show = function(_, w) K.shown[#K.shown + 1] = w end,
    close = function(_, w)
        for i = #K.shown, 1, -1 do if K.shown[i] == w then table.remove(K.shown, i) end end
        if w and w.onCloseWidget then w:onCloseWidget() end
    end,
    setDirty = function() K.dirty = K.dirty + 1 end,
    nextTick = function(_, f) K.scheduled[#K.scheduled + 1] = { 0, f } end,
    tickAfterNext = function(_, f) K.scheduled[#K.scheduled + 1] = { 0, f } end,
    scheduleIn = function(_, s, f) K.scheduled[#K.scheduled + 1] = { s, f } end,
    unschedule = function(_, f) for i = #K.scheduled, 1, -1 do if K.scheduled[i][2] == f then table.remove(K.scheduled, i) end end end,
    getTopmostVisibleWidget = function() return K.shown[#K.shown] end,
    forceRePaint = function() end, broadcastEvent = function() end, sendEvent = function() end,
}

--- Does what was put off, the sooner first; `within`: no further than so many seconds.
function K.run(within)
    table.sort(K.scheduled, function(a, b) return a[1] < b[1] end)
    local todo = K.scheduled
    K.scheduled = {}
    for _, s in ipairs(todo) do
        if within and s[1] > within then K.scheduled[#K.scheduled + 1] = s else s[2]() end
    end
end

--- The light of a Kindle: 24 steps, and as many of warmth, which KOReader counts in per cent. `did`: what it was told.
K.power = { fl_min = 0, fl_max = 24, fl_warmth_min = 0, fl_warmth_max = 24, fl_intensity = 10, fl_warmth = 25, on = true, did = {} }
function K.power:getCapacity() return 76 end
function K.power:isCharging() return false end
function K.power:isFrontlightOn() return self.on end
function K.power:frontlightIntensity() return self.on and self.fl_intensity or 0 end
function K.power:setIntensity(n) self.did[#self.did + 1] = n; self.fl_intensity, self.on = n, n > 0 end
function K.power:turnOffFrontlight() self.did[#self.did + 1] = 'off'; self.on = false end
function K.power:turnOnFrontlight() self.did[#self.did + 1] = 'on'; self.on = true end
function K.power:toggleFrontlight() if self.on then self:turnOffFrontlight() else self:turnOnFrontlight() end end
function K.power:updateResumeFrontlightState() self.resume = self.on end
function K.power:frontlightWarmth() return self.fl_warmth end
function K.power:setWarmth(n) self.fl_warmth = n end
function K.power:toNativeWarmth(n) return math.floor(n * 24 / 100 + 0.5) end
function K.power:fromNativeWarmth(n) return math.floor(n * 100 / 24 + 0.5) end

--- Puts the widgets where `require` finds them. o: w, h, scale, brand (Kindle, Kobo, PocketBook, Android, or false).
function K.install(o)
    o = o or {}
    K.w, K.h, K.scale = o.w or K.w, o.h or K.h, o.scale or K.scale
    local brand = o.brand == nil and 'Kindle' or o.brand
    local function put(name, value) package.loaded[name] = value end
    put('ui/geometry', Geom)
    put('ui/gesturerange', Base:extend{})
    put('ui/event', { new = function(_, name, ...) return { handler = 'on' .. name, args = { ... } } end })
    put('ui/uimanager', K.UIManager)
    put('ui/widget/widget', Widget)
    put('ui/widget/eventlistener', Base)
    put('ui/widget/textwidget', Text)
    put('ui/widget/textboxwidget', Box)
    put('ui/widget/linewidget', Widget:extend{})
    put('ui/widget/horizontalspan', HSpan)
    put('ui/widget/verticalspan', VSpan)
    put('ui/widget/horizontalgroup', Horizontal)
    put('ui/widget/verticalgroup', Vertical)
    put('ui/widget/overlapgroup', Overlap)
    put('ui/widget/imagewidget', Picture)
    put('ui/widget/iconwidget', Picture)
    put('ui/widget/container/widgetcontainer', Container)
    put('ui/widget/container/inputcontainer', Input)
    put('ui/widget/container/framecontainer', Frame)
    put('ui/widget/container/centercontainer', placed(0.5, 0.5))
    put('ui/widget/container/leftcontainer', placed(0, 0.5))
    put('ui/widget/container/rightcontainer', placed(1, 0.5))
    put('ui/widget/container/topcontainer', placed(0.5, 0))
    put('ui/widget/container/bottomcontainer', placed(0.5, 1))
    for _, n in ipairs{ 'buttondialog', 'confirmbox', 'infomessage', 'inputdialog', 'notification', 'spinwidget', 'pathchooser' } do
        put('ui/widget/' .. n, Container:extend{ dialog = n, getInputText = function(self) return self.input end, onShowKeyboard = function() end })
    end
    put('ffi/blitbuffer', setmetatable({ COLOR_BLACK = 'black', COLOR_WHITE = 'white', new = function(w, h) return bitmap(w, h) end,
        Color8 = function(v) return v end }, { __index = function(_, k) return tostring(k):match('^COLOR_') and k or function() end end }))
    put('fontlist', { getFontList = function() return {} end })
    put('ui/font', { getFace = function(_, name, size) return { name = name, size = math.ceil((size or 18) * K.scale), bold = name:find('Bold', 1, true) ~= nil } end })
    put('ui/renderimage', {})
    put('ui/network/manager', { isWifiOn = function() return true end, isConnected = function() return true end, getCurrentNetwork = function() return { ssid = 'Дом' } end })
    put('apps/filemanager/filemanagerutil', { genBookInformationButton = function() end })
    put('ffi/util', { template = function(t) return t end, realpath = function(p) return p end, joinPath = function(a, b) return a .. '/' .. b end })
    put('datetime', { secondsToHour = function(t) return os.date('%H:%M', t) end })
    put('logger', { dbg = function() end, info = function() end, warn = function() end, err = function(...)
        local words = {}; for i = 1, select('#', ...) do words[i] = tostring((select(i, ...))) end
        K.failed = table.concat(words, ' ')
    end })
    -- (modules keep what they took at their start, so the device is one for all and asks K each time)
    K.brand, K.wifi = brand, o.wifi ~= false
    local yes = function(is) return function() return is end end
    local is = function(name) return function() return K.brand == name end end
    K.device = K.device or { model = o.model or 'KindlePaperWhite5', isKindle = is('Kindle'), isKobo = is('Kobo'), isPocketBook = is('PocketBook'), isAndroid = is('Android'),
        isTouchDevice = yes(true), hasWifiToggle = function() return K.wifi end, hasBattery = yes(true), hasFrontlight = function() return K.light ~= false end, hasNaturalLight = function() return K.warm ~= false end,
        canRestart = yes(true), canSuspend = yes(true), hasEinkScreen = yes(true), hasColorScreen = yes(false), hasKeys = yes(false), input = {},
        getPowerDevice = function() return K.power end,
        screen = { getWidth = function() return K.w end, getHeight = function() return K.h end, getSize = function() return Geom:new{ w = K.w, h = K.h } end,
            scaleBySize = function(_, n) return math.ceil(n * K.scale) end, getDPI = yes(300), isColorEnabled = yes(false) } }
    put('device', K.device)
    G_reader_settings = setmetatable({
        readSetting = function(_, k, default) local v = K.settings[k]; if v == nil then return default end; return v end,
        saveSetting = function(_, k, v) K.settings[k] = v end, delSetting = function(_, k) K.settings[k] = nil end,
        isTrue = function(_, k) return K.settings[k] == true end, nilOrTrue = function(_, k) return K.settings[k] ~= false end,
        has = function(_, k) return K.settings[k] ~= nil end, flush = function() end,
    }, { __index = function(_, k) error('G_reader_settings has no ' .. tostring(k)) end })
    return K
end

--- polka_art without its masks: a stamp and a badge as big as the real ones, with their words.
function K.art()
    local Art = { seed = function() return 1 end }
    function Art.stamp(lines, o)
        o = o or {}
        local size = math.ceil((o.size or 12) * K.scale)
        local w = Widget:extend{}:new{ lines = lines, box_h = round(size * (o.big and 4.05 or 3.1)) }
        function w:getSize() return Geom:new{ w = round(size * (o.big and 10.25 or 8.2)), h = self.box_h } end
        function w:paintTo(bb, x, y)
            for i, text in ipairs(lines) do
                bb.note({ text = text, face = { size = size * (i == 1 and 1 or 0.5) } }, x + size, y + round(size * (0.8 + 1.3 * (i - 1))), round(size * 8), round(size * (i == 1 and 1.2 or 0.7)))
            end
        end
        return w
    end
    function Art.medallion(o)
        local side = round((o.units or 48) * K.scale)
        return Picture:new{ width = side, height = side }
    end
    return Art
end

-- Looking ------------------------------------------------------------------------------

--- Every text of a widget with its place, in the order of painting.
function K.draw(widget, x, y)
    local out = {}
    local bb = setmetatable({
        note = function(w, tx, ty, tw, th) if w.text ~= '' then out[#out + 1] = { text = w.text, x = tx, y = ty, w = tw, h = th, cut = w.cut, size = w.face.size, face = w.face.name, lines = w.lines or 1 } end end,
        back = function() end,
        getWidth = function() return K.w end, getHeight = function() return K.h end,
    }, { __index = function() return function() end end })
    widget:paintTo(bb, x or 0, y or 0)
    return out
end

--- The words of a widget in one line, with plain spaces for the ones that hold words together.
local function plain(s) return (tostring(s):gsub('\194\160', ' '):gsub('\226\128\175', ' ')) end
function K.words(widget)
    local words = {}
    for i, t in ipairs(K.draw(widget)) do words[i] = plain(t.text) end
    return table.concat(words, '|')
end

local function holds(widget, text)
    if widget.text and plain(widget.text) == text then return true end
    for _, w in ipairs(widget) do if type(w) == 'table' and holds(w, text) then return true end end
    return false
end

local function innermost(widget, text, key, found)
    if widget[key] and holds(widget, text) then found = widget end
    for _, w in ipairs(widget) do if type(w) == 'table' then found = innermost(w, text, key, holds(w, text) and found or found) or found end end
    return found
end

--- Does what a tap (or `hold`) on this text does; the smallest area that holds the text answers.
function K.tap(widget, text, hold)
    local key = hold and 'hold_callback' or 'callback'
    local w = innermost(widget, text, key)
    assert(w, 'nothing to tap: ' .. text)
    w[key]()
    return w
end

--- All the widgets of a kind: K.all(page, function(w) return w.percent end).
function K.all(widget, is, out)
    out = out or {}
    if is(widget) then out[#out + 1] = widget end
    for _, w in ipairs(widget) do if type(w) == 'table' then K.all(w, is, out) end end
    return out
end

--- What is wrong with a screen: texts beyond its edges, or one over another. nil when nothing is.
function K.wrong(seen, w, h)
    for i, a in ipairs(seen) do
        if a.x < 0 or a.y < 0 or a.x + a.w > w or a.y + a.h > h then
            return string.format('«%s» at %d,%d %dx%d leaves %dx%d', a.text, a.x, a.y, a.w, a.h, w, h)
        end
        for j = i + 1, #seen do
            local b = seen[j]
            -- (the line boxes of neighbours may touch: a quarter of a letter is not a collision)
            local slack = math.min(a.size, b.size) * 0.3
            if a.x + slack < b.x + b.w and b.x + slack < a.x + a.w and a.y + slack < b.y + b.h and b.y + slack < a.y + a.h then
                return string.format('«%s» is over «%s» at %d,%d', b.text, a.text, b.x, b.y)
            end
        end
    end
end

return K
