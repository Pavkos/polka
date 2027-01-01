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

--- The card's numbers, or nil: no card, or nothing has come from it yet.
function Totals.card()
    local snapshot = Shared.load()
    if not snapshot or type(snapshot.days) ~= "table" or #snapshot.days == 0 then return nil end
    return Totals.ofCard(snapshot, Stats.since(snapshot.time), Books:finished(), os.date("%Y-%m-%d"))
end

--- What «Главная» shows: the card's numbers when there is a card.
function Totals.now()
    return Totals.card() or Totals.ofReader()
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
