-- SPDX-License-Identifier: AGPL-3.0-or-later
-- A complete, read-only card snapshot. Never merge these totals into local stats
-- or these quotes into sidecars: the sync would upload them a second time.
local DataStorage = require("datastorage")
local Shared = { FILE = DataStorage:getSettingsDir() .. "/polka_shared.json" }
local MAX_BYTES, MAX_QUOTES = 16 * 1024 * 1024, 5000
local cached, loaded_scope

local function config()
    local web = package.loaded.polka_web
    return web and web.cfg or (G_reader_settings and G_reader_settings:readSetting("polka_web"))
end
function Shared.scope(cfg)
    cfg = cfg or config()
    if type(cfg) ~= "table" or type(cfg.url) ~= "string" or type(cfg.token) ~= "string" or cfg.token == "" then return nil end
    return require("ffi/sha2").sha1(cfg.url .. "\n" .. cfg.token)
end
function Shared.invalidate()
    cached, loaded_scope = nil, nil
end
function Shared.load(cfg)
    local scope = Shared.scope(cfg)
    if not scope then return nil end
    if loaded_scope == scope then return cached end
    loaded_scope, cached = scope, nil
    local f = io.open(Shared.FILE, "rb")
    if not f then return nil end
    local raw = f:read(MAX_BYTES + 1); f:close()
    if not raw or #raw > MAX_BYTES then return nil end
    local data = require("polka_net").decode(raw)
    if type(data) == "table" and data.scope == scope and data.v == 1
            and type(data.reading) == "table" and type(data.quotes) == "table"
            and type(data.days) == "table" and type(data.revision) == "string" then cached = data end
    return cached
end
function Shared.save(cfg, data)
    local scope = Shared.scope(cfg)
    if not scope then return nil, "not_connected" end
    data.scope, data.v = scope, 1
    local ok, raw = pcall(require("polka_net").encode, data)
    if not ok or type(raw) ~= "string" or #raw > MAX_BYTES then return nil, "cache_too_large" end
    local tmp = Shared.FILE .. ".tmp"
    local f = io.open(tmp, "wb")
    if not f then return nil, "cache_write" end
    local wrote = f:write(raw)
    local flushed = wrote and f:flush()
    local closed = f:close()
    if not wrote or not flushed or not closed then os.remove(tmp); return nil, "cache_write" end
    local renamed = os.rename(tmp, Shared.FILE)
    if not renamed then os.remove(tmp); return nil, "cache_write" end
    Shared.invalidate()
    return true
end
function Shared.timezone()
    local offset = os.date("%z") or ""
    local sign, hh, mm = offset:match("^([+-])(%d%d)(%d%d)$")
    if not sign then return 0 end
    return (tonumber(hh) * 60 + tonumber(mm)) * (sign == "-" and -1 or 1)
end

-- get(path, byte_limit) returns a decoded table and HTTP status. A 409 means
-- restart once; no partial page ever replaces the last complete offline copy.
function Shared.fetch(get, card, tz)
    local deadline = os.time() + 90
    for attempt = 1, 2 do
        -- (a site that does not know `days` yet answers with a month)
        local summary, status = get("/api/device/reading?days=287&tz=" .. tostring(tz or 0), 32768)
        if status ~= 200 or not summary or summary.ok ~= true or summary.card ~= card
                or type(summary.reading) ~= "table" or type(summary.days) ~= "table" or #summary.days < 31 or #summary.days > 371 then
            return nil, "reading_unavailable"
        end
        local all, seen, after, revision, total, stale, bytes = {}, {}, "", nil, nil, false, 0
        repeat
            if os.time() > deadline then return nil, "snapshot_timeout" end
            local page, code = get("/api/device/quotes?limit=8" .. (after ~= "" and "&after=" .. after or ""), 32768)
            if code == 409 then stale = true; break end
            if code ~= 200 or not page or page.ok ~= true or page.card ~= card or type(page.quotes) ~= "table"
                    or type(page.revision) ~= "string" or not page.revision:match("^[a-zA-Z0-9]+$")
                    or type(page.total) ~= "number" or page.total < 0 or page.total > MAX_QUOTES
                    or type(page.next) ~= "string" or #page.next > 400 or (page.next ~= "" and not page.next:match("^[%w_-]+$")) then
                return nil, "quotes_unavailable"
            end
            if revision and (page.revision ~= revision or page.total ~= total) then stale = true; break end
            revision, total = page.revision, page.total
            for _, q in ipairs(page.quotes) do
                if type(q.id) ~= "string" or not q.id:match("^[a-f0-9]+$") or #q.id < 8 or #q.id > 64
                        or seen[q.id] or type(q.book_id) ~= "string" or type(q.text_preview) ~= "string" then
                    return nil, "invalid_quote"
                end
                seen[q.id] = true
                if q.text_truncated or q.note_truncated then
                    local detail, detail_code = get("/api/device/quotes/" .. q.id .. "?revision=" .. revision, 180000)
                    if detail_code == 409 then stale = true; break end
                    if detail_code ~= 200 or not detail or detail.ok ~= true or detail.card ~= card
                            or detail.revision ~= revision or type(detail.quote) ~= "table"
                            or detail.quote.id ~= q.id or detail.quote.book_id ~= q.book_id
                            or type(detail.quote.text) ~= "string" then return nil, "quote_unavailable" end
                    q = detail.quote
                else
                    q.text, q.note = q.text_preview, q.note_preview
                    q.text_preview, q.note_preview = nil, nil
                end
                -- Bound the accumulated snapshot before JSON encoding; a large
                -- library of long quotes must not exhaust the Kindle's memory.
                bytes = bytes + #q.text + (type(q.note) == "string" and #q.note or 0) + 2048
                if bytes > MAX_BYTES / 2 then return nil, "cache_too_large" end
                all[#all + 1] = q
                if #all > MAX_QUOTES or #all > total then return nil, "invalid_snapshot" end
            end
            if stale then break end
            if page.next ~= "" and (#page.quotes == 0 or page.next == after) then return nil, "invalid_cursor" end
            after = page.next
        until after == ""
        if not stale then
            if #all ~= total then return nil, "incomplete_snapshot" end
            return { card = card, time = summary.time, timezone_minutes = summary.timezone_minutes,
                reading = summary.reading, days = summary.days, quotes = all, revision = revision }
        end
    end
    return nil, "snapshot_changed"
end
function Shared.refresh(cfg, get, card)
    local snapshot, err = Shared.fetch(get, card, Shared.timezone())
    if not snapshot then return nil, err end
    return Shared.save(cfg, snapshot)
end

-- Local annotations remain authoritative for this Kindle, including deletions
-- not sent yet. Only other devices' quotes supplement them; never edit/jump using
-- their page number, which belongs to a different renderer and file edition.
function Shared.appendQuotes(list, books, snapshot)
    if not snapshot then return end
    local bybook, seen = {}, {}
    for _, q in ipairs(snapshot.quotes or {}) do
        if not q.mine and not seen[q.id] and type(q.text) == "string" and q.text ~= "" then
            seen[q.id] = true
            local book = bybook[q.book_id]
            if not book then
                book = { path = "shared:" .. q.book_id, title = q.title or "Без названия", authors = q.authors, count = 0 }
                bybook[q.book_id] = book; books[#books + 1] = book
            end
            book.count = book.count + 1
            list[#list + 1] = { book = book, q = { shared = true, id = q.id, text = q.text, note = q.note,
                datetime = q.created or "", chapter = q.chapter, page = q.page, order = #list + 1,
                device_kind = q.device_kind } }
        end
    end
end
function Shared.sourceLabel(q)
    -- another KOReader reader of the card: a Kindle next to a Kindle, else it may be any brand
    local labels = { xteink = "Xteink", kindle = require("polka_device").isKindle() and "другого Kindle" or "другой читалки", iphone = "iPhone", web = "сайта" }
    return "С " .. (labels[q.device_kind] or "другого устройства") .. " · сохранено в Полке"
end

--- «Xteink», «iPhone»: in a line with other facts about the quote.
function Shared.deviceName(q)
    local names = { xteink = "Xteink", iphone = "iPhone", web = "сайт", kindle = require("polka_device").isKindle() and "другой Kindle" or "другая читалка" }
    return names[q.device_kind]
end
return Shared
