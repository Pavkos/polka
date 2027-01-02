-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: the numbers on «Главная» and «Статистика».

With a card they are the card's, the same on every device: what the site counted at the last
sync (polka_shared) and what was read on this reader since then. Without one they are this
reader's own. Nothing is stored here and nothing of it is sent.
]]

local Books = require("polka_books")
local Shared = require("polka_shared")
local Stats = require("polka_stats")

local Totals = {}

Totals.DAYS = 287       -- 41 weeks, as many as the calendar of «Статистика» has room for
local MIN = Stats.MIN_SECS or 60 -- a day counts from a minute of reading

local function dayAfter(key)
    local y, m, d = key:match("^(%d+)-(%d+)-(%d+)$")
    return os.date("%Y-%m-%d", os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d) + 1, hour = 12 })
end

function Totals.goal(target)
    return tonumber(G_reader_settings:readSetting("polka_goal")) or tonumber(target) or 24
end

-- Days on end up to today; a day that has only begun does not break them.
local function streakOf(days)
    local i = #days
    if i > 0 and days[i].seconds < MIN then i = i - 1 end
    local n = 0
    while i >= 1 and days[i].seconds >= MIN do
        n, i = n + 1, i - 1
    end
    return n, i < 1
end

--- The card's numbers as of now. `since`: seconds read here after the snapshot, by day;
-- `finished`: the books finished on this reader, { date } each.
function Totals.ofCard(snapshot, since, finished, today)
    local r, days = snapshot.reading, {}
    for i, d in ipairs(snapshot.days) do days[i] = { date = d.date, seconds = tonumber(d.seconds) or 0 } end
    local taken = #days > 0 and days[#days].date or today
    -- the days that have come since
    while #days > 0 and days[#days].date < today and #days < 800 do
        days[#days + 1] = { date = dayAfter(days[#days].date), seconds = 0 }
    end
    local more = 0 -- days that count now and did not at the snapshot
    for _, d in ipairs(days) do
        local secs = since[d.date]
        if secs and secs > 0 then
            if d.date >= taken and d.seconds < MIN and d.seconds + secs >= MIN then more = more + 1 end
            d.seconds = d.seconds + secs
        end
    end
    local streak, whole = streakOf(days)
    if whole then streak = math.max(streak, (tonumber(r.streak) or 0) + more) end
    local year, n = today:sub(1, 4), 0
    if taken:sub(1, 4) == year then n = tonumber(r.finished_year) or 0 end
    for _, f in ipairs(finished) do
        if f.date and f.date > taken and f.date:sub(1, 4) == year then n = n + 1 end
    end
    return { card = true, time = tonumber(snapshot.time) or 0, days = days, streak = streak, finished = n,
             today = #days > 0 and days[#days].seconds or 0, goal = Totals.goal(r.goal_target) }
end

--- This reader's own numbers.
function Totals.ofReader()
    local s = Stats.compute()
    local days = {}
    local now = os.date("*t")
    for i = Totals.DAYS - 1, 0, -1 do
        local d = s and s.raw.days[s.today_day - i]
        days[#days + 1] = { date = os.date("%Y-%m-%d", os.time{ year = now.year, month = now.month, day = now.day - i, hour = 12 }),
                            seconds = d and d.secs or 0 }
    end
    return { days = days, today = s and s.today or 0, streak = s and s.streak or 0, finished = Books:finishedThisYear(),
             goal = Totals.goal(), stats = s }
end

--- The card's numbers, or nil: no card, or nothing has come from it yet. `quick`: without the books
-- finished here since the last sync.
function Totals.card(quick)
    local snapshot = Shared.load()
    if not snapshot or type(snapshot.days) ~= "table" or #snapshot.days == 0 then return nil end
    return Totals.ofCard(snapshot, Stats.since(snapshot.time), quick and {} or Books:finished(), os.date("%Y-%m-%d"))
end

-- The numbers of this reader as they were counted last, made right for today: at the start of a session
-- they are shown until the exact ones are counted in idle time (polka_shell).
local KEY = "polka_numbers" -- { day, today, streak, finished }

local function last()
    local s = G_reader_settings:readSetting(KEY)
    if type(s) ~= "table" or type(s.day) ~= "string" then return nil end
    local day = os.date("%Y-%m-%d")
    local t = { today = tonumber(s.today) or 0, streak = tonumber(s.streak) or 0, finished = tonumber(s.finished) or 0, goal = Totals.goal() }
    if s.day ~= day then
        if t.today < MIN or dayAfter(s.day) ~= day then t.streak = 0 end -- a day without reading in between
        if s.day:sub(1, 4) ~= day:sub(1, 4) then t.finished = 0 end
        t.today = 0
    end
    return t
end

local function keep(t)
    local s = G_reader_settings:readSetting(KEY)
    local day = os.date("%Y-%m-%d")
    if type(s) == "table" and s.day == day and s.today == t.today and s.streak == t.streak and s.finished == t.finished then return end
    G_reader_settings:saveSetting(KEY, { day = day, today = t.today, streak = t.streak, finished = t.finished })
end

--- What «Главная» shows: the card's numbers when there is a card.
function Totals.now()
    local ready = Books:warmed()
    local t = Totals.card(not ready)
    if t then return t end
    t = not ready and last()
    if t then return t end
    t = Totals.ofReader()
    keep(t)
    return t
end

--- { week, month, best, best_day } of a list of days.
function Totals.periods(days)
    local r = { week = 0, month = 0, best = 0 }
    for i = #days, 1, -1 do
        local age, secs = #days - i, days[i].seconds
        if age < 7 then r.week = r.week + secs end
        if age < 30 then r.month = r.month + secs end
        if secs > r.best then r.best, r.best_day = secs, days[i].date end
    end
    return r
end

return Totals
