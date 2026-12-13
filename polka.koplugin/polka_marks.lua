-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: what the reader says about a book at its end — a rating (1…5) and a line to
themselves, which the card shows again a year later.

Kept in the settings ("polka_marks": book id -> { rating, rating_t, line, line_t }), each
value with the time it was set. A sync sends what changed here and brings what changed on
the card (the site, the iPhone); the newer value wins. The sync process only reads them:
what it brings is written by KOReader itself (Marks.adopt, as with the goal of the year).
]]

local Marks = {}

local KEY = "polka_marks"
Marks.LINE_MAX = 280 -- characters, as on the site

local function finite(n) return type(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge end
local function goodTime(t) return finite(t) and t > 0 and t % 1 == 0 end
local function goodRating(v) return finite(v) and v % 1 == 0 and v >= 1 and v <= 5 end

local function all()
    local t = G_reader_settings:readSetting(KEY)
    return type(t) == "table" and t or {}
end

-- At most LINE_MAX characters of UTF-8, one line, no spaces at its ends.
function Marks.clean(text)
    if type(text) ~= "string" then return nil end
    text = text:gsub("[%z\1-\31\127]+", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    local out, n = {}, 0
    for ch in text:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        n = n + 1
        if n > Marks.LINE_MAX then break end
        out[n] = ch
    end
    text = table.concat(out)
    return text ~= "" and text or nil
end

--- The mark of a book: { rating, line } (either may be nil).
function Marks.get(id)
    local m = id and all()[id]
    if type(m) ~= "table" then return {} end
    return { rating = goodRating(m.rating) and m.rating or nil, line = type(m.line) == "string" and m.line or nil }
end

-- A time for an edit made now: later than every time this mark already carries, so that
-- a sync that has sent the mark up to that time sends the edit too.
local function editTime(cur, now)
    local last = 0
    if type(cur) == "table" then last = math.max(tonumber(cur.rating_t) or 0, tonumber(cur.line_t) or 0) end
    return math.max(now or os.time(), last + 1)
end

local function put(id, field, value, t)
    local marks = all()
    local m = type(marks[id]) == "table" and marks[id] or {}
    m[field], m[field .. "_t"] = value, t
    marks[id] = m
    G_reader_settings:saveSetting(KEY, marks)
end

--- The reader set a rating here (nil takes it away). The same star again takes it away too.
function Marks.rate(id, rating, now)
    if type(id) ~= "string" or id == "" then return false end
    if rating ~= nil and not goodRating(rating) then return false end
    local cur = all()[id]
    put(id, "rating", rating, editTime(cur, now))
    return true
end

--- The reader wrote (or cleared) the line.
function Marks.write(id, text, now)
    if type(id) ~= "string" or id == "" then return false end
    local cur = all()[id]
    put(id, "line", Marks.clean(text), editTime(cur, now))
    return true
end

--- What a sync sends: the marks with a value set after `since` (at most `limit`), and the
-- newest of those times.
function Marks.pending(since, limit)
    since = tonumber(since) or 0
    local out, newest = {}, since
    local ids = {}
    for id in pairs(all()) do ids[#ids + 1] = id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local m = all()[id]
        if type(m) == "table" and type(id) == "string" then
            local rt = goodTime(m.rating_t) and m.rating_t or 0
            local lt = goodTime(m.line_t) and m.line_t or 0
            if (rt > since or lt > since) and #out < (limit or 200) then
                local item = { id = id }
                if rt > 0 then item.rating_t = rt; item.rating = goodRating(m.rating) and m.rating or nil end
                if lt > 0 then item.line_t = lt; item.line = type(m.line) == "string" and m.line or nil end
                out[#out + 1] = item
                if rt > newest then newest = rt end
                if lt > newest then newest = lt end
            end
        end
    end
    return out, newest
end

--- What a sync brought from the card: newer values replace the ones here.
-- Returns true when anything changed (the caller flushes the settings).
function Marks.adopt(list)
    if type(list) ~= "table" then return false end
    local marks, changed = all(), false
    for _, r in ipairs(list) do
        if type(r) == "table" and type(r.id) == "string" and r.id:match("^[%w:_%-]+$") and #r.id <= 80 then
            local m = type(marks[r.id]) == "table" and marks[r.id] or {}
            if goodTime(r.rating_t) and r.rating_t > (tonumber(m.rating_t) or 0)
                    and (r.rating == nil or goodRating(r.rating)) then
                m.rating, m.rating_t, changed = r.rating, r.rating_t, true
            end
            if goodTime(r.line_t) and r.line_t > (tonumber(m.line_t) or 0)
                    and (r.line == nil or type(r.line) == "string") then
                m.line, m.line_t, changed = Marks.clean(r.line), r.line_t, true
            end
            marks[r.id] = m
        end
    end
    if changed then G_reader_settings:saveSetting(KEY, marks) end
    return changed
end

return Marks
