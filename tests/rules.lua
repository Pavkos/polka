-- Numbers and times as on every other device: the examples of the site's docs/rules.json.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(got, want, label)
    assert(got == want, label .. ": " .. tostring(got) .. " instead of " .. tostring(want)); checks = checks + 1
end
-- a small reader of JSON
local src, at = io.open("tests/rules.json"):read("*a"), 1
local function value()
    at = src:match("^%s*()", at)
    local c = src:sub(at, at)
    if c == "{" or c == "[" then
        local out, n, list = {}, 0, c == "["
        at = src:match("^%s*()", at + 1)
        while src:sub(at, at) ~= (list and "]" or "}") do
            n = n + 1
            local key = n
            if not list then key = value(); at = src:match("^%s*:()", at) end
            out[key] = value()
            at = src:match("^%s*,?%s*()", at)
        end
        at = at + 1
        return out
    elseif c == '"' then
        local s, e = src:match('^"(.-[^\\])"()', at)
        if not s then s, e = "", at + 2 end
        at = e
        return (s:gsub("\\(.)", "%1"))
    end
    local word, e = src:match("^([^%s,%]}]+)()", at)
    at = e
    if word == "true" then return true elseif word == "false" then return false elseif word == "null" then return nil end
    return assert(tonumber(word), word)
end
local rules = value()
-- the functions as they stand in polka_ui, without KOReader's screen
local code, UI = io.open("polka.koplugin/polka_ui.lua"):read("*a"), nil
local parts = { "local UI = {}\n" }
for _, name in ipairs{ "duration", "timeLeft", "percentNumber", "percent", "plural", "day", "when" } do
    parts[#parts + 1] = assert(code:match("(function UI%." .. name .. "%b().-\nend\n)"), name)
end
parts[#parts + 1] = "UI.MONTHS_GEN = { 'января', 'февраля', 'марта', 'апреля', 'мая', 'июня', 'июля', 'августа', 'сентября', 'октября', 'ноября', 'декабря' }\nreturn UI"
UI = assert(loadstring(table.concat(parts)))()
local function plain(s) return (s:gsub("\194\160", " ")) end
for _, r in ipairs(rules.duration) do check(plain(UI.duration(r[1])), r[2], "duration of " .. r[1]) end
for _, r in ipairs(rules.left) do check(plain(UI.timeLeft(r[1])), r[2], "left of " .. r[1]) end
for _, r in ipairs(rules.percent) do check(plain(UI.percent(r.share, r.done)), r.text, "percent of " .. r.share) end
-- the time left goes by the share of the book that was read, never more than it took
package.loaded.polka_books = nil
local Books = { readingStats = function(_, rec) return rec.stats end }
local left = assert(loadstring("local Books = ...\n" .. io.open("polka.koplugin/polka_books.lua"):read("*a"):match("(function Books:timeLeft.-\nend\n)")))
left(Books)
for _, r in ipairs(rules.time_left) do
    local s = r.sittings[1]
    if #r.sittings == 1 and s.pages > 0 and (s.total == r.pages * 2 or s.total == r.pages) and r.percent < 1 and s.pages >= 5 then
        check(math.floor(Books:timeLeft{ percent = r.percent, stats = { time = s.seconds, pages_read = s.pages, pages = s.total } } + 0.5), r.seconds, r.why)
    end
end
-- the page cap is KOReader's own statistics plugin's: 5 seconds and 2 minutes unless changed there
-- moments by this reader's clock
local now = os.time{ year = 2027, month = 1, day = 1, hour = 0, min = 20 }
check(UI.when(now - 600, now), "сегодня в 00:10", "today")
check(UI.when(now - 1800, now), "вчера в 23:50", "yesterday, over the new year")
check(UI.when(now - 3 * 86400, now), "29 декабря в 00:20", "three days ago")
print("rules: " .. checks .. " checks passed")
