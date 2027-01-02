-- The numbers of «Главная» and «Статистика» with a card: what the site counted, and over it only what was
-- read on this reader since. Synthetic days; no settings, no books.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(ok, label) checks = checks + 1; assert(ok, label) end
G_reader_settings = { readSetting = function() return nil end }
package.loaded.polka_books = { finished = function() return {} end, finishedThisYear = function() return 3 end }
local snapshot
package.loaded.polka_shared = { load = function() return snapshot end }
local since = {}
package.loaded.polka_stats = { MIN_SECS = 60, since = function() return since end,
    compute = function() return { today_day = 100, today = 240, streak = 5, raw = { days = { [100] = { secs = 240 }, [98] = { secs = 600 } } } } end }
local Totals = require('polka_totals')

-- the last days up to 31 December, today the last of them
local function days(...)
    local out, list = {}, { ... }
    for i, secs in ipairs(list) do out[i] = { date = os.date('%Y-%m-%d', os.time{ year = 2026, month = 12, day = 31 - #list + i, hour = 12 }), seconds = secs } end
    return out
end
local function card(list, r)
    r = r or {}
    return { time = 1, days = list, reading = { streak = r.streak or 0, finished_year = r.finished or 0, goal_target = r.goal } }
end
local function now(s, here, finished, today) return Totals.ofCard(s, here or {}, finished or {}, today or '2026-12-31') end

local t = now(card(days(600, 600, 1200), { streak = 27, finished = 1, goal = 30 }))
check(t.today == 1200 and t.streak == 27 and t.finished == 1 and t.goal == 30, 'nothing read here since: exactly the card')
t = now(card(days(600, 600, 1200), { streak = 27 }), { ['2026-12-31'] = 300 })
check(t.today == 1500 and t.streak == 27, 'read here since: added to today, the day was counted already')
t = now(card(days(600, 600, 0), { streak = 2 }), {})
check(t.streak == 2 and t.today == 0, 'a day that has only begun does not break the days on end')
t = now(card(days(600, 600, 0), { streak = 2 }), { ['2026-12-31'] = 30 })
check(t.streak == 2, 'half a minute is not a day yet')
t = now(card(days(600, 600, 0), { streak = 2 }), { ['2026-12-31'] = 90 })
check(t.streak == 3 and t.today == 90, 'a minute is')
t = now(card(days(600, 0, 600), { streak = 1 }))
check(t.streak == 1, 'a day without reading breaks them')
-- more days on end than the card sent
t = now(card(days(600, 600, 600), { streak = 200 }), {})
check(t.streak == 200, 'longer than the days at hand: the card\'s number')
t = now(card(days(600, 600, 600), { streak = 200 }), { ['2027-01-01'] = 600 }, {}, '2027-01-01')
check(t.streak == 201 and #t.days == 4 and t.days[4].date == '2027-01-01', 'and one more with today')
-- the snapshot is some days old
t = now(card(days(600, 600, 600), { streak = 3, finished = 5 }), {}, {}, '2027-01-02')
check(t.streak == 0 and t.today == 0 and #t.days == 5, 'two days without reading: none on end')
check(t.finished == 0, 'a new year begins with no books')
t = now(card(days(600), { finished = 5 }), {}, { { date = '2027-01-01' }, { date = '2026-12-31' }, {} }, '2027-01-02')
check(t.finished == 1, 'and with the ones finished here in it')
t = now(card(days(600, 600), { finished = 5 }), {}, { { date = '2026-12-30' } })
check(t.finished == 5, 'a book the card knows is not counted twice')
t = now(card(days('120', 'x'), {}))
check(t.today == 0 and t.days[1].seconds == 120, 'strange numbers do no harm')

-- what the pages show
local p = Totals.periods(t.days)
check(p.week == 120 and p.month == 120 and p.best == 120 and p.best_day == '2026-12-30', 'the week, the month, the best day')
check(Totals.card() == nil and not Totals.now().card, 'no card: this reader\'s own')
t = Totals.now()
check(t.today == 240 and t.streak == 5 and t.finished == 3 and #t.days == Totals.DAYS and t.days[#t.days].seconds == 240 and t.days[#t.days - 2].seconds == 600, 'day by day')
snapshot = card({}, {})
check(Totals.card() == nil, 'a card with nothing yet: this reader\'s own')
local today = os.date('%Y-%m-%d')
snapshot = card({ { date = today, seconds = 60 } }, { streak = 1, finished = 2 })
since = { [today] = 60 }
t = Totals.now()
check(t.card and t.today == 120 and t.finished == 2 and t.goal == 24, 'with a card: the card')
print('totals: ' .. checks .. ' checks passed')
