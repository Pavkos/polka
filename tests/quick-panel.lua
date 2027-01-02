-- The quick panel: what opens it, what it does with the light, and that it fits every screen.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(ok, label) checks = checks + 1; assert(ok, label) end
local K = dofile('tests/koreader.lua')
K.settings = {}
K.install{ w = 1236, h = 1648, scale = 2.06 }
local web = { paired = true, net = true }
package.loaded.polka_web = web
function web.configured() return web.paired end
function web.online() return web.net end
function web.tap() web.tapped = (web.tapped or 0) + 1; web.pid = 7 end
local wifi = {}
package.loaded.polka_wifi = wifi
function wifi.toggle(on, changed) wifi.asked = on; changed() end
function wifi.run(reason, fn) wifi.reason = reason; fn() end

local Panel = require('polka_panel')
local UI = require('polka_ui')
local ui = package.loaded['ui/uimanager']
ui.close = function(_, w) for i, s in ipairs(K.shown) do if s == w then table.remove(K.shown, i) end end; if w.onCloseWidget then w:onCloseWidget() end end
local show = ui.show
ui.show = function(this, w, ...) show(this, w, ...); if w.onShow then w:onShow() end end
ui.broadcastEvent = function(_, e) K.event = e.handler; if e.handler == 'onToggleNightMode' then K.settings.night_mode = not K.settings.night_mode end end

-- What opens it -------------------------------------------------------------------
local function swipe(dir, y) return { direction = dir, pos = { x = 600, y = y } } end
check(Panel.asked(swipe('south', 20)) and Panel.asked(swipe('south', 540)), 'down from the top')
check(not Panel.asked(swipe('south', 900)) and not Panel.asked(swipe('north', 20)) and not Panel.asked(swipe('west', 20)) and not Panel.asked(nil), 'and nothing else')

local opened = {}
local shell = { openPage = function(_, id) opened[#opened + 1] = id end, openKOReaderMenu = function() opened[#opened + 1] = 'menu' end }
local panel = Panel.show{ shell = shell }
check(Panel.show{ shell = shell } == panel and Panel.current == panel, 'there is one')
local function at(n, f) -- a place on a line: its `f` from the left
    K.draw(panel)
    local l = panel.lines[n]
    return { x = l.widget.dimen.x + l.pad + (l.widget.dimen.w - 2 * l.pad) * f, y = l.widget.dimen.y + 10 }
end

-- The light -------------------------------------------------------------------------
check(K.words(panel):find('Подсветка|10', 1, true) and K.words(panel):find('Тёплый свет|6', 1, true), 'what it is now: ' .. K.words(panel))
panel:onTapPanel(nil, { pos = at(1, 0.5) })
check(K.power.fl_intensity == 12 and K.power.on and K.power.resume, 'a tap in the middle of the line is half of the light')
panel:onTapPanel(nil, { pos = at(2, 1) })
check(K.power.fl_warmth == 100 and K.words(panel):find('Тёплый свет|24', 1, true), 'warmth goes in the steps of the reader')
panel:onTapPanel(nil, { pos = at(1, 0) })
check(not K.power.on and not K.power.resume and K.words(panel):find('Подсветка|выключена', 1, true), 'the left end is off')
check(panel.Light.level() == 12, 'and it remembers how bright it was')
panel:change(panel.Light, panel.Light.level() + 1)
check(K.power.on and K.power.fl_intensity == 13, '«+» lights it again')
panel.Light.toggle()
check(not K.power.on, 'the switch')
panel.Light.toggle()
check(K.power.on and K.power.fl_intensity == 13, 'and back to the same')
panel:change(panel.Light, 99)
check(K.power.fl_intensity == 24, 'not beyond the last step')

-- «−» and «+»: every level of a Kindle; of a hundred, every one in the dark and every fifth in the light.
local function walk(max, from, by, n)
    local what, out = { level = function() return from end, max = function() return max end }, {}
    for i = 1, n do from = Panel.beside(what, by); out[i] = from end
    return table.concat(out, ' ')
end
check(walk(24, 10, 1, 3) == '11 12 13' and walk(24, 3, -1, 3) == '2 1 0', 'a Kindle')
check(walk(100, 8, 1, 5) == '9 10 15 20 25', 'up of a hundred: ' .. walk(100, 8, 1, 5))
check(walk(100, 23, -1, 6) == '20 15 10 9 8 7', 'and down: ' .. walk(100, 23, -1, 6))
check(walk(100, 99, 1, 1) == '100' and walk(100, 1, -1, 1) == '0', 'to both ends')

-- A drag: the light follows the finger at once, the picture some times a second.
K.scheduled, K.power.did = {}, {}
local start = at(1, 1)
for i = 0, 12 do panel:onPanPanel(nil, { start_pos = start, pos = at(1, 1 - i / 24) }) end
check(#K.power.did == 12 and K.power.fl_intensity == 12, 'every step of the drag is heard: ' .. #K.power.did)
check(#K.scheduled == 1, 'one picture is waiting, not twelve')
panel:onPanPanel(nil, { start_pos = start, pos = { x = at(1, 0.25).x, y = 1500 } })
check(K.power.fl_intensity == 6, 'the finger may leave the line on its way')
panel:onPanReleasePanel(nil, { pos = at(1, 0.25) })
check(#K.scheduled == 0 and not panel.dragged, 'the last picture is made at once')
panel:onPanPanel(nil, { start_pos = { x = 600, y = 1600 }, pos = at(1, 1) })
check(K.power.fl_intensity == 6, 'a drag that began elsewhere is not for the line')
local from = at(1, 0.25)
panel:onSwipePanel(nil, { direction = 'east', pos = from, end_pos = at(1, 0.75) })
check(K.power.fl_intensity == 18 and Panel.current == panel, 'a quick drag is a swipe')

-- The buttons ---------------------------------------------------------------------------
K.tap(panel, 'Wi‑Fi')
check(wifi.asked == false and Panel.current == panel, 'Wi‑Fi off')
K.tap(panel, 'Ночной режим')
check(K.event == 'onToggleNightMode' and K.settings.night_mode, 'the night')
K.tap(panel, 'Синхронизировать')
check(web.tapped == 1 and K.words(panel):find('Синхронизирую…', 1, true), 'the exchange goes on')
K.tap(panel, 'Синхронизирую…')
check(web.tapped == 1, 'and is not begun twice')
web.pid, web.last = nil, { ok = true, at = 1767347100 }
K.run()
check(K.words(panel):find('Обмен в ' .. os.date('%H:%M', 1767347100), 1, true), 'when it was: ' .. K.words(panel))
web.net = false
K.tap(panel, 'Обмен в ' .. os.date('%H:%M', 1767347100))
check(wifi.reason and web.tapped == 2, 'without a network it is asked for first')
web.pid, web.last = nil, { ok = false }
K.run()
check(K.words(panel):find('Не получилось', 1, true), 'and what went wrong is said')

-- Closing ------------------------------------------------------------------------------------
panel:onTapPanel(nil, { pos = { x = 600, y = panel:region().h - 5 } })
check(Panel.current == panel, 'a tap on the panel itself does nothing')
panel:onTapPanel(nil, { pos = { x = 600, y = panel:region().h + 5 } })
check(Panel.current == nil and #K.shown == 0, 'a tap under it closes it')
panel = Panel.show{ shell = shell }
panel:onSwipePanel(nil, swipe('north', 1200))
check(Panel.current == nil, 'so does a swipe up')
panel = Panel.show{ shell = shell }
K.tap(panel, 'Настройки'); K.run()
check(Panel.current == nil and opened[1] == 'settings', 'Настройки over a screen of Polka')
panel = Panel.show{ shell = shell }
K.tap(panel, 'Меню KOReader'); K.run()
check(opened[2] == 'menu', "KOReader's own menu is still there")
web.paired = false
panel = Panel.show{ shell = shell }
K.tap(panel, 'Подключить'); K.run()
check(opened[3] == 'connect', 'a reader without a card is led to it')
web.paired = true

-- Over a book ------------------------------------------------------------------------------------
local asked
local reader = { ui = { document = {}, menu = { onShowMenu = function() asked = 'menu' end } }, plugin = { onPolkaShow = function(_, tab) asked = tab end } }
panel = Panel.show{ reader = reader }
K.tap(panel, 'Настройки'); K.run()
check(asked == 'settings', 'Настройки from a book')
panel = Panel.show{ reader = reader }
K.tap(panel, 'Меню KOReader'); K.run()
check(asked == 'menu', "KOReader's menu of the book")

-- The same swipes in the book itself: KOReader's handlers are replaced while Polka's reading is on, and come back.
package.loaded.util = { tableEquals = function() return false end }
package.loaded.datastorage = {}
package.loaded['libs/libkoreader-lfs'] = {}
local Reader = require('polka_reader')
local events = {}
local book = { rolling = {}, document = { configurable = {} }, menu = {}, config = {}, handleEvent = function(_, e) events[#events + 1] = e.handler end }
local menu_class = { onTapShowMenu = function() return 'KOReader' end, onSwipeShowMenu = function() return 'KOReader' end }
local config_class = { onTapShowConfigMenu = function() return 'KOReader' end, onSwipeShowConfigMenu = function() return 'KOReader' end }
setmetatable(book.menu, { __index = menu_class }); setmetatable(book.config, { __index = config_class })
book.menu.ui, book.config.ui = book, book
local r = Reader.new{ ui = book, onPolkaShow = function() end }
r.active = true
r:patchTaps()
function r:openToolbar() self.opened = 'toolbar' end
check(book.menu:onSwipeShowMenu(swipe('south', 20)) == true and Panel.current and Panel.current.reader == r, 'a swipe from the top: the panel')
check(events[1] == 'onHandledAsSwipe', 'KOReader forgets the scrolling made on the way')
r:closeOverlays()
check(Panel.current == nil and not r.panel, 'it goes with the other panels')
check(book.menu:onSwipeShowMenu(swipe('west', 20)) == nil and Panel.current == nil, 'a page turned at the top is a page turned')
check(book.config:onSwipeShowConfigMenu(swipe('north', 1600)) == true and r.opened == 'toolbar', 'a swipe from the foot: the menu of the book')
r:openPanel()
Panel.current:close()
r:closeOverlays() -- (closed already: nothing to close twice)
r:restorePatches()
check(book.menu:onSwipeShowMenu(swipe('south', 20)) == 'KOReader' and book.config:onSwipeShowConfigMenu(swipe('north', 1600)) == 'KOReader', 'KOReader as it was')

-- Every screen --------------------------------------------------------------------------------------
local SCREENS = {
    { 'Kindle 7', 600, 800, 1 }, { 'Kindle 11', 1072, 1448, 1.787 }, { 'Kindle Paperwhite 5', 1236, 1648, 2.06 }, { 'Kindle Scribe', 1860, 2480, 3.1 },
    { 'Kobo Nia', 758, 1024, 1.264, 'Kobo' }, { 'PocketBook InkPad', 1404, 1872, 2.34, 'PocketBook' }, { 'phone', 1080, 2340, 1.8, 'Android' },
    { 'Kindle on its side', 1448, 1072, 1.787 }, { 'small on its side', 800, 600, 1 }, { 'phone, bigger letters', 1080, 2340, 2.15, 'Android' }, { 'narrow phone, huge letters', 720, 1520, 2, 'Android' },
}
for _, s in ipairs(SCREENS) do
    for _, has in ipairs{ { true, true, true }, { true, false, true }, { false, false, true }, { true, true, false } } do
        K.light, K.warm = has[1], has[2]
        K.install{ w = s[2], h = s[3], scale = s[4], brand = s[5], wifi = has[3] }
        web.pid = has[1] and not has[2] and 7 or nil
        panel = Panel.show{ shell = shell }
        local seen = K.draw(panel)
        local where = s[1] .. (has[1] and ', light' or '') .. (has[2] and ', warm' or '') .. (has[3] and ', Wi‑Fi' or '') .. ': '
        check(not K.failed, where .. tostring(K.failed))
        local bad = K.wrong(seen, s[2], panel:region().h)
        for _, t in ipairs(seen) do if t.cut then bad = bad or 'cut short: ' .. t.text end end
        check(not bad, where .. tostring(bad))
        local words = K.words(panel)
        check((words:find('Подсветка', 1, true) ~= nil) == has[1] and (words:find('Тёплый свет', 1, true) ~= nil) == (has[1] and has[2]) and (words:find('Wi‑Fi', 1, true) ~= nil) == has[3], where .. words)
        check(panel:region().h < s[3] * (s[2] > s[3] and 0.95 or 0.6), where .. 'there is a page left under it')
        panel:close()
    end
end
print('quick panel: ' .. checks .. ' checks passed')
