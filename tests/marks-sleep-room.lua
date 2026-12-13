-- Synthetic settings only: the mark of a finished book, the quote for the sleep screen and
-- the reading-room timer. No device, no screen.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(v, label) assert(v, label); checks = checks + 1 end
local values = {}
G_reader_settings = {
  readSetting = function(_, k) return values[k] end,
  saveSetting = function(_, k, v) values[k] = v end,
  isTrue = function(_, k) return values[k] == true end,
  flush = function() end,
}

-- Marks ------------------------------------------------------------------------------
local Marks = require('polka_marks')
local id = string.rep('c', 32)
check(Marks.get(id).rating == nil and Marks.get(nil).line == nil, 'a book starts without a mark')
check(Marks.rate(id, 4, 100) and Marks.get(id).rating == 4, 'a rating is kept')
check(not Marks.rate(id, 6, 101) and not Marks.rate(id, 2.5, 101) and not Marks.rate('', 3, 101) and Marks.get(id).rating == 4, 'bad ratings are refused')
check(Marks.write(id, '  Строчка\n себе  ', 100) and Marks.get(id).line == 'Строчка себе', 'a line is one clean line')
Marks.write(id, string.rep('я', 400), 100)
check(#Marks.get(id).line == 280 * 2 and values.polka_marks[id].line_t == 102, 'at most 280 characters; each edit is later than the one before')
local out, newest = Marks.pending(0)
check(#out == 1 and out[1].id == id and out[1].rating == 4 and out[1].rating_t == 100 and out[1].line_t == 102 and newest == 102, 'a sync sends what was set, with its times')
check(#Marks.pending(102) == 0 and select(2, Marks.pending(102)) == 102, 'and nothing once it was sent')
Marks.rate(id, nil, 50)
out = Marks.pending(102)
check(#out == 1 and out[1].rating == nil and out[1].rating_t == 103, 'a rating taken away is sent as taken away')
check(Marks.adopt({ { id = id, rating = 5, rating_t = 90 }, { id = id, line = 'старее', line_t = 5 } }) == false and Marks.get(id).rating == nil, 'older values from the card change nothing')
check(Marks.adopt({ { id = id, rating = 5, rating_t = 200, line = 'С сайта', line_t = 300 } }) and Marks.get(id).rating == 5 and Marks.get(id).line == 'С сайта', 'newer ones replace')
check(Marks.adopt({ { id = id, rating_t = 400 } }) and Marks.get(id).rating == nil, 'a newer «no rating» too')
for _, bad in ipairs { { id = id, rating = 9, rating_t = 999 }, { id = id, rating = 3, rating_t = 0 / 0 }, { id = id, rating = 3, rating_t = math.huge },
                       { id = '../x', rating = 3, rating_t = 999 }, { id = id, line = 5, line_t = 999 }, { id = id, rating = 3, rating_t = 500.5 }, 'x', { rating = 3 } } do
  check(Marks.adopt({ bad }) == false, 'a damaged row is ignored')
end
check(Marks.adopt(nil) == false and Marks.adopt('x') == false, 'no list: nothing')
values.polka_marks = 'damaged'
check(Marks.get(id).rating == nil and #Marks.pending(0) == 0 and Marks.rate(id, 3, 10) and Marks.get(id).rating == 3, 'damaged settings start over')

-- The quote for the sleep screen ---------------------------------------------------------
local Sleep = require('polka_sleep')
check(not Sleep.isOn(), 'off until chosen')
Sleep.set(true); check(Sleep.isOn(), 'chosen'); Sleep.set(false); check(not Sleep.isOn(), 'and off again')
local fit = string.rep('а', 60)
local list = { { q = { text = 'коротко' } }, { q = { text = fit }, book = { title = 'A' } }, { q = { text = string.rep('б', 400) } }, { q = {} }, 'x', { q = { text = fit .. '2' } } }
check(Sleep.pick(list, function(n) check(n == 2, 'only quotes that fit the screen are drawn from'); return 1 end).book.title == 'A', 'the first of them')
check(Sleep.pick(list, function() return 2 end).q.text == fit .. '2', 'or another')
check(Sleep.pick({}, function() error('nothing to draw') end) == nil and Sleep.pick(nil) == nil and Sleep.pick({ { q = { text = 'мало' } } }) == nil, 'no fitting quote: none')
local shown, original = 0, 0
package.loaded['ui/screensaver'] = { show = function() original = original + 1 end }
package.loaded.logger = { warn = function() end }
check(Sleep.install() and not Sleep.install(), 'installed once')
local Screensaver = package.loaded['ui/screensaver']
Screensaver:show(); check(original == 1, 'off: KOReader\'s own sleep screen')
Sleep.set(true)
Sleep.show = function() shown = shown + 1; return true end
Screensaver:show(); check(shown == 1 and original == 1, 'on: the quote, and KOReader\'s is not drawn over it')
Sleep.show = function() return false end
Screensaver:show(); check(original == 2, 'no quote yet: KOReader\'s own')
Sleep.show = function() error('a KOReader that draws differently') end
Screensaver:show(); check(original == 3, 'a failure falls back to KOReader\'s own')

-- The reading room -----------------------------------------------------------------------
local scheduled
package.loaded['ui/uimanager'] = { scheduleIn = function(_, s, fn) scheduled = { s = s, fn = fn } end, unschedule = function() scheduled = nil end }
local Room = require('polka_room')
local page = 10
local ui = { document = { getCurrentPage = function() return page end }, paging = setmetatable({}, { __index = function() return page end }) }
local real_time, now = os.time, 5000
os.time = function(t) if t then return real_time(t) end; return now end
check(not Room.active() and Room.left() == 0, 'idle')
Room.start(ui, 25)
check(Room.active() and Room.left() == 1500 and scheduled.s == 1500 and Room.leftText() == 'ещё 25 мин', 'a stretch of 25 minutes')
now = now + 480
check(Room.left() == 1020 and Room.leftText() == 'ещё 17 мин', 'counts down')
Room.onSuspend(); check(scheduled == nil and Room.left() == 1020, 'asleep: the count waits')
now = now + 36000
check(Room.left() == 1020, 'however long')
Room.onResume(); check(scheduled.s == 1020 and Room.left() == 1020, 'awake: it goes on')
now = now + 1020; page = 31
local r = Room.finish()
check(r.pages == 21 and r.minutes == 25 and r.today == 1 and not Room.active() and Room.count() == 1, 'the end: pages read, the day marked')
Room.start(ui, 25); now = now + 1500; r = Room.finish()
check(r.today == 2 and r.pages == 0, 'a second stretch the same day')
Room.start(ui); Room.stop(); check(not Room.active() and Room.finish() == nil and Room.count() == 2, 'a stopped stretch leaves no mark')
os.time = real_time
print(string.format('marks, sleep screen, reading room: %d checks passed', checks))
