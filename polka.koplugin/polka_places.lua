-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: the place in a book, across the readers of one card.

When a book is closed after reading, Polka notes where the reader stopped,
in forms both kinds of readers understand: percent, the EPUB spine item
(0-based) and how far into it (frac), and KOReader's own xpointer. The next
sync sends these and brings back the places the card's other readers
(another Kindle, an Xteink, the iPhone app) reached since. A book opens at once at
the newest of them, before its first page is drawn, and a strip at the foot says
whose it is and leads back (polka_strip): «Продолжили с iPhone · вчера в 23:10»,
«Вернуться». A place that comes when a page has been turned here already moves nobody: the
strip offers it, «На iPhone · 60 % · вчера в 23:10», «Перейти». A book taken off this reader
and brought back opens where it was left.

Everything lives in settings/polka_places.lua (written only here, in
KOReader itself; the sync process reads it):
  mine      book id -> the last place here { t, percent, spine, frac, xp }
  pending   book id -> true: not sent yet
  remote    book id -> the newest place from another reader
  declined  book id -> the time of the last place from elsewhere the book opened at
  refused   book id -> the time of a place the reader went back from
Book ids are KOReader's partial MD5 of the file, the same on every reader.
]]

local DataStorage = require("datastorage")
local DocSettings = require("docsettings")
local Event = require("ui/event")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local Places = {
    FILE = DataStorage:getSettingsDir() .. "/polka_places.lua",
}

local store = nil

local function open()
    if not store then store = LuaSettings:open(Places.FILE) end
    return store
end

local function tbl(key)
    local s = open()
    local t = s:readSetting(key)
    if type(t) ~= "table" then
        t = {}
        s:saveSetting(key, t)
    end
    return t
end

local function flush()
    if store then pcall(store.flush, store) end
end

function Places.bookId(ui)
    local id = ui.doc_settings and ui.doc_settings:readSetting("partial_md5_checksum")
    if type(id) ~= "string" or id == "" then
        id = ui.document and util.partialMD5(ui.document.file)
    end
    return id
end

-- Geometry of the book -------------------------------------------------------------

-- Where spine item n (1-based, crengine's DocFragment[n]) starts and ends,
-- in document pixels and in pages.
local function fragment(doc, n)
    local xs = string.format("/body/DocFragment[%d]", n)
    local xe = string.format("/body/DocFragment[%d]", n + 1)
    local ok, res = pcall(function()
        if doc.isXPointerInDocument and not doc:isXPointerInDocument(xs) then return nil end
        local f = {
            pos0 = doc:getPosFromXPointer(xs),
            page0 = doc:getPageFromXPointer(xs),
        }
        if not doc.isXPointerInDocument or doc:isXPointerInDocument(xe) then
            local okn, pos1 = pcall(doc.getPosFromXPointer, doc, xe)
            if okn and pos1 and pos1 > f.pos0 then
                f.pos1 = pos1
                f.page1 = doc:getPageFromXPointer(xe)
            end
        end
        f.pos1 = f.pos1 or doc.info.doc_height
        f.page1 = f.page1 or (doc:getPageCount() + 1)
        return f
    end)
    if ok then return res end
end

--- Where the reader is now: { percent, spine, frac, xp, page, pages }.
function Places.here(ui)
    local doc = ui.document
    if not doc then return nil end
    local p = {}
    local ok, err = pcall(function()
        if ui.rolling then
            p.xp = ui.rolling:getBookLocation() or doc:getXPointer()
            p.percent = ui.rolling:getLastPercent()
            p.page = ui.rolling.current_page or doc:getCurrentPage()
            p.pages = doc:getPageCount()
            local n = type(p.xp) == "string" and tonumber(p.xp:match("^/body/DocFragment%[(%d+)%]"))
            if n then
                local f = fragment(doc, n)
                local cur = doc:getPosFromXPointer(p.xp)
                if f and cur and f.pos1 > f.pos0 then
                    p.spine = n - 1
                    p.frac = math.max(0, math.min(1, (cur - f.pos0) / (f.pos1 - f.pos0)))
                end
            end
        elseif ui.paging then
            p.percent = ui.paging:getLastPercent()
            p.page = ui.paging.current_page
            p.pages = doc:getPageCount()
        end
    end)
    if not ok then logger.warn("Polka places: here:", err) end
    if not p.percent then return nil end
    p.percent = math.max(0, math.min(1, p.percent))
    if not p.spine then p.spine, p.frac = 0, p.percent end
    return p
end

-- The page a place from another reader means in this book.
local function targetPage(ui, r)
    local doc = ui.document
    local pages = doc:getPageCount()
    if ui.rolling and r.kind == "kindle" and type(r.xp) == "string" and r.xp ~= "" then
        -- another KOReader's exact place
        local ok, page = pcall(function()
            if doc.isXPointerInDocument and not doc:isXPointerInDocument(r.xp) then return nil end
            return doc:getPageFromXPointer(r.xp)
        end)
        if ok and tonumber(page) then return math.max(1, math.min(pages, page)) end
    end
    if ui.rolling and r.spine and r.frac and r.spine >= 0 then
        local f = fragment(doc, r.spine + 1)
        if f and f.page1 > f.page0 then
            return math.max(1, math.min(pages, f.page0 + math.floor(r.frac * (f.page1 - f.page0))))
        end
    end
    return math.max(1, math.min(pages, math.floor((r.percent or 0) * pages + 0.5)))
end

-- Recording ------------------------------------------------------------------------

--- The book has just been opened: remember where it opened, and since when
-- this Kindle had been there (the book's settings were last written then).
function Places.opened(ui)
    ui._polka_place = {
        start = Places.here(ui),
        since = 0,
    }
    local ds, been = ui.doc_settings, false
    for _, k in ipairs({ "percent_finished", "last_xpointer", "last_page" }) do been = been or ds and ds:readSetting(k) ~= nil end
    -- (settings without a place say only «Прочитано», which came from another device)
    local ok, sidecar = pcall(DocSettings.findSidecarFile, DocSettings, ui.document.file)
    if been and ok and sidecar then
        ui._polka_place.since = lfs.attributes(sidecar, "modification") or 0
    end
end

--- The book is being closed: if the reader moved, that is the new place here.
-- (Also called with the book still open — the Kindle goes to sleep, a sync starts
-- while reading — so the time is that of the last page turned, not of this call:
-- a book left open overnight must not look read in the morning.)
function Places.record(ui)
    local info = ui._polka_place
    local here = Places.here(ui)
    if not here then return end
    local moved = true
    local start = info and (info.jumped or info.start)
    if start and start.xp and here.xp then
        moved = start.xp ~= here.xp
    elseif start then
        moved = math.abs((start.percent or 0) - here.percent) > 0.0005
    end
    if not moved then return end
    local id = Places.bookId(ui)
    if not id then return end
    local now = os.time()
    local t = info and tonumber(info.moved_at) or now
    if t > now then t = now end
    tbl("mine")[id] = {
        t = t, percent = here.percent, spine = here.spine, frac = here.frac, xp = here.xp,
    }
    tbl("pending")[id] = true
    flush()
    if info then
        -- noted: the next call records only if the reader moves on from here
        info.start, info.jumped = here, nil
    end
    return true
end

--- A page was turned (or the text scrolled): when the reader was last here.
function Places.moved(ui)
    if Places.going then return end -- taken there, not read up to there
    local info = ui and ui._polka_place
    if info then info.moved_at, info.turned = os.time(), true end
    if ui and ui._polka_strip and not ui._polka_strip.stays then require("polka_strip").drop(ui) end
end

--- What a finished sync brought (polka_web): sent places stop being pending,
-- places of the other readers are kept (the newest per book).
function Places.merge(last)
    if type(last) ~= "table" then return end
    local changed = false
    local mine, pending, remote = tbl("mine"), tbl("pending"), tbl("remote")
    if type(last.positions_sent) == "table" then
        for id, t in pairs(last.positions_sent) do
            local m = mine[id]
            if pending[id] and (not m or (tonumber(m.t) or 0) <= (tonumber(t) or 0)) then
                pending[id] = nil
                changed = true
            end
        end
    end
    if type(last.ybx_books) == "table" then
        local links = {}
        for _, id in ipairs(last.ybx_books) do
            if type(id) == "string" and #id == 32 and id:match("^%x+$") then links[id] = true end
        end
        open():saveSetting("ybx_books", links)
        changed = true
    end
    if last.ybx_snapshot then
        -- A revoked link or a conflict cancels an outstanding offer.
        for id, r in pairs(remote) do
            if type(r) == "table" and r.kind == "ybx" then remote[id] = nil; changed = true end
        end
    end
    if type(last.positions) == "table" then
        -- A reader whose clock is ahead (an Xteink's may be by hours) says a time that has not come yet.
        -- Nothing was read later than it got here: else its place would be «the newest» for hours on.
        local now = os.time()
        for _, p in pairs(remote) do
            if type(p) == "table" and (tonumber(p.t) or 0) > now then p.t = now; changed = true end
        end
        for _, p in ipairs(last.positions) do
            if type(p) == "table" and tonumber(p.t) then p.t = math.min(p.t, now) end
            if type(p) == "table" and type(p.id) == "string" and tonumber(p.t) then
                -- (this reader's own place, `own`, comes back for a book that was brought here again)
                local cur = remote[p.id]
                if not cur or (tonumber(cur.t) or 0) < p.t then
                    remote[p.id] = p
                    changed = true
                end
            end
        end
    end
    if changed then flush() end
end

--- A new card, or none: the other readers' places no longer apply.
function Places.reset()
    local s = open()
    s:saveSetting("remote", {})
    s:saveSetting("ybx_books", {})
    s:saveSetting("declined", {})
    s:saveSetting("refused", {})
    s:flush()
end

-- Since when this reader has been where it is in a book. The book's settings are written also when it
-- is only opened and closed: while the place is the one noted here, the reading was then, and a later
-- place from another device is still the later one.
local function hereSince(mine, written, percent)
    local t = type(mine) == "table" and tonumber(mine.t) or 0
    local noted = type(mine) == "table" and tonumber(mine.percent)
    percent = tonumber(percent)
    if t > 0 and noted and percent and math.abs(noted - percent) < 0.003 then return t end
    return math.max(t, tonumber(written) or 0)
end

-- For so long after the reader was picked up a place from elsewhere is still offered over the pages turned here.
local SITTING = 15 * 60

--- A sitting begins: the book has been opened, or the reader was picked up with it open. What was read elsewhere
-- since the last one is news here, also if a page is turned before the exchange brings it.
function Places.sit(ui)
    local info = ui and ui._polka_place
    local here = info and Places.here(ui)
    local id = here and Places.bookId(ui)
    if not id then return end
    info.turned = nil
    info.sat = { before = math.max(hereSince(tbl("mine")[id], info.since, here.percent), tonumber(info.moved_at) or 0),
                 till = os.time() + SITTING }
end

--- The reader asked for an exchange: what it brings is offered however long the sitting is.
function Places.ask(ui)
    local sat = ui and ui._polka_place and ui._polka_place.sat
    if sat then sat.till = math.max(sat.till, os.time() + 300) end
end

-- path -> checksum of the files here, as the last sync left them; read again once they change.
local sums
local function checksums()
    local file = require("polka_websync").STATE
    local a = lfs.attributes(file)
    if not sums or not a or sums.m ~= a.modification or sums.s ~= a.size then
        local md5 = a and LuaSettings:open(file):readSetting("md5")
        sums = { m = a and a.modification, s = a and a.size, md5 = type(md5) == "table" and md5 or {} }
    end
    return sums.md5
end

--- path -> { t, percent, kind, model }: where the card's other devices are in the books that are
-- here. What is read there is read: «Главная» and «Недавние» put it first here too. Two settings
-- files and no book are opened; the exact place is for the book itself (see the offer below).
function Places.elsewhere()
    if not require("polka_web").configured() then return {} end
    local ok, out = pcall(function()
        local remote, found, now = open():readSetting("remote"), {}, os.time()
        if type(remote) ~= "table" or not next(remote) then return found end
        for path, c in pairs(checksums()) do
            local r = type(c) == "table" and type(c.h) == "string" and remote[c.h:lower()]
            local t = type(r) == "table" and tonumber(r.t)
            local percent = t and tonumber(r.percent)
            -- (a reader whose clock is ahead is not ahead of today)
            if percent and t > 0 then found[path] = { t = math.min(t, now), percent = percent, kind = r.kind, model = r.model } end
        end
        return found
    end)
    if not ok then logger.warn("Polka places: elsewhere:", out) end
    return ok and out or {}
end

-- A render-only view of incoming places. Never writes settings, hashes books,
-- changes their local progress/status, or changes the library's frozen order.
-- The sync checksum cache is read once per view, then verified for visible files.
function Places.displaySnapshot()
    local function none() end
    if not require("polka_web").configured() then return none end
    local ok, state = pcall(function()
        local s = open()
        local remote = s:readSetting("remote")
        if type(remote) ~= "table" or not next(remote) then return end
        local ids = LuaSettings:open(require("polka_websync").STATE):readSetting("md5")
        if type(ids) ~= "table" then return end
        return { remote = remote, ids = ids, mine = s:readSetting("mine") or {},
                 pending = s:readSetting("pending") or {}, declined = s:readSetting("declined") or {} }
    end)
    if not ok or not state then return none end
    local function number(v)
        local n = tonumber(v)
        return n and n == n and n > -math.huge and n < math.huge and n or nil
    end
    return function(rec)
        local safe, result = pcall(function()
            local c = state.ids[rec.path]
            if type(c) ~= "table" or type(c.h) ~= "string" or #c.h ~= 32 or c.h:find("[^%x]") then return end
            local attr = lfs.attributes(rec.path)
            if not attr or attr.mode ~= "file" or c.s ~= attr.size or c.m ~= attr.modification then return end
            local id = c.h:lower()
            local r = state.remote[id]
            if type(r) ~= "table" then return end
            local t, percent = number(r.t), number(r.percent)
            if not t or t <= 0 or not percent or percent < 0 or percent > 1 then return end
            local declined = number(state.declined[id])
            if declined and declined >= t then return end
            local mine = state.mine[id]
            local local_t = type(mine) == "table" and number(mine.t) or nil
            -- An unsent place without a reliable clock always keeps local priority.
            if state.pending[id] and (not local_t or local_t <= 0) then return end
            local_t = math.max(local_t or 0, 0)
            local sidecar = DocSettings:findSidecarFile(rec.path)
            if sidecar then
                local modified = number(lfs.attributes(sidecar, "modification"))
                if not modified then return end
                local_t = hereSince(mine, modified, rec.percent)
            end
            -- Match the existing confirmation's conservative clock-skew margin.
            if t <= local_t + (r.kind == "ybx" and 0 or 30) then return end
            return { percent = percent, t = t, kind = r.kind, model = r.model }
        end)
        if safe then return result end
    end
end

function Places.displayLabel(remote)
    if remote.kind == "ybx" then return "В Яндекс Книгах · " .. require("polka_ui").percent(remote.percent) end
    local name = require("polka_device").brandOf(remote.kind, remote.model)
    return "На " .. (name or "устройстве") .. " · " .. require("polka_ui").percent(remote.percent)
end

-- Opening at the newest place ------------------------------------------------------

--- «Продолжили с iPhone · вчера в 23:10»: whose place the book opened at.
function Places.resumedFrom(r)
    if r.own then return "Место, где вы остановились" end
    local line = "Продолжили с " .. require("polka_device").fromName(r.kind, r.model)
    local t, now = tonumber(r.t) or 0, os.time()
    -- (a clock that was never set says nothing about the moment)
    if t < 1600000000 or now < 1600000000 then return line end
    return line .. " · " .. require("polka_ui").when(math.min(t, now), now)
end

local function goTo(ui, r)
    local doc = ui.document
    local done = false
    if ui.rolling then
        if r.kind == "kindle" and type(r.xp) == "string" and r.xp ~= ""
                and (not doc.isXPointerInDocument or doc:isXPointerInDocument(r.xp)) then
            ui:handleEvent(Event:new("GotoXPointer", r.xp))
            done = true
        elseif r.spine and r.frac then
            local f = fragment(doc, r.spine + 1)
            if f then
                if ui.view and ui.view.view_mode ~= "page" and ui.rolling._gotoPos then
                    ui.rolling:_gotoPos(math.floor(f.pos0 + r.frac * (f.pos1 - f.pos0)))
                    ui.rolling.xpointer = doc:getXPointer()
                else
                    local page = math.max(1, f.page0 + math.floor(r.frac * (f.page1 - f.page0)))
                    ui:handleEvent(Event:new("GotoPage", math.min(page, doc:getPageCount())))
                end
                done = true
            end
        end
        if not done and r.percent then
            ui:handleEvent(Event:new("GotoPercent", r.percent * 100))
            done = true
        end
    elseif ui.paging and r.percent then
        local pages = doc:getPageCount()
        ui:handleEvent(Event:new("GotoPage", math.max(1, math.min(pages, math.floor(r.percent * pages + 0.5)))))
        done = true
    end
    return done
end

-- Going somewhere by itself turns pages like a reader does: not to be taken for reading.
local function byItself(fn, ...)
    Places.going = true
    local ok, res = pcall(fn, ...)
    Places.going = nil
    if not ok then logger.warn("Polka places: go:", res) end
    return ok and res
end

--- Goes to a place from elsewhere (the place here stays reachable with "back").
function Places.go(ui, r)
    if not ui.document then return end
    if ui.link and ui.link.addCurrentLocationToStack then ui.link:addCurrentLocationToStack() end
    if byItself(goTo, ui, r) and ui._polka_place then
        -- going there is not reading: the place here changes only once the reader moves on
        ui._polka_place.jumped = Places.here(ui)
    end
end

--- «Вернуться»: to the place this reader had, which is then no news to the card.
function Places.back(ui, id, r, here)
    if not ui.document then return end
    tbl("declined")[id], tbl("refused")[id] = r.t, r.t
    flush()
    byItself(function()
        if ui.link and ui.link.onGoBackLink and ui.link.location_stack and #ui.link.location_stack > 0 then
            ui.link:onGoBackLink()
        elseif ui.rolling and here.xp then
            ui:handleEvent(Event:new("GotoXPointer", here.xp))
        elseif here.page then
            ui:handleEvent(Event:new("GotoPage", here.page))
        end
    end)
    local info = ui._polka_place
    if info then info.start, info.jumped = Places.here(ui), nil end
end

-- Goes there and says so. `here`: where this reader was.
local function resumeAt(ui, id, r, here)
    Places.go(ui, r)
    local info = ui._polka_place
    if not info or not info.jumped then return false end
    require("polka_strip").show(ui, {
        text = Places.resumedFrom(r),
        button = (tonumber(here.page) or 1) > 1 and "Вернуться" or "В начало",
        back = function() Places.back(ui, id, r, here) end,
    })
    return true
end

-- Only the linked physical EPUB may start a network check.
function Places.linked(ui)
    if not ui or not ui.document or not (ui.document.file or ""):lower():match("%.epub$") then return end
    local links = tbl("ybx_books")
    if not next(links) then return end
    local id = Places.bookId(ui)
    if id and links[id] then return id end
end

function Places.outgoing(id)
    local p = id and tbl("pending")[id] and tbl("mine")[id]
    if type(p) == "table" and tonumber(p.t) and tonumber(p.percent) then
        return { id = id, t = p.t, percent = p.percent, spine = p.spine, frac = p.frac, xp = p.xp }
    end
end

function Places.applyYbx(ui, opening, id, reply)
    if not opening or ui._polka_place ~= opening or opening.moved_at or opening.jumped or
       Places.linked(ui) ~= id or Places.outgoing(id) or type(reply) ~= "table" or reply.ok ~= true then return end
    if type(reply.ybx_books) ~= "table" then return end
    if reply.ybx_books[1] ~= id then
        tbl("ybx_books")[id] = nil
        if (tbl("remote")[id] or {}).kind == "ybx" then tbl("remote")[id] = nil end
        flush()
        return
    end
    local r = type(reply.ybx_positions) == "table" and reply.ybx_positions[1]
    if type(r) ~= "table" or r.id ~= id or r.kind ~= "ybx" or type(r.t) ~= "number" or
       type(r.percent) ~= "number" or not (r.percent > 0 and r.percent <= 1) then return end
    local mine = tbl("mine")[id]
    local here = Places.here(ui)
    if not here or not opening.start or here.percent ~= opening.start.percent or r.percent <= here.percent or
       (mine and (tonumber(mine.t) or 0) > (tonumber(r.base) or 0)) or
       r.t <= (tonumber(tbl("declined")[id]) or 0) then return end
    -- Discard any external XPath or chapter fields. Do not echo a programmatic jump.
    if resumeAt(ui, id, { kind = "ybx", percent = r.percent, t = r.t }, here) then
        tbl("declined")[id] = r.t
        flush()
    end
end

-- The place to open the book at, or nil: it is already there. `percent`: where it is now.
local function newest(id, info, percent)
    local mine, r = tbl("mine")[id], nil
    if require("polka_web").configured() then r = tbl("remote")[id] end
    if type(r) ~= "table" or not tonumber(r.t) or (r.kind == "ybx" and tbl("ybx_books")[id]) then r = nil end
    local mine_t = type(mine) == "table" and tonumber(mine.t) or 0
    if (info.since or 0) > 0 then
        -- read here before: only what is later, and only once
        if not r or (tonumber(tbl("declined")[id]) or 0) >= r.t
                or r.t <= math.max(hereSince(mine, info.since, percent), tonumber(info.moved_at) or 0) + (r.kind == "ybx" and 0 or 30) then return nil end
        return r
    end
    -- A new copy of the book. If it has been here before, this reader's own place still counts;
    -- one that was read to the end is opened to be read again.
    if mine_t > 0 and (not r or mine_t >= r.t) then
        r = { own = true, kind = "kindle", t = mine_t, percent = mine.percent, spine = mine.spine, frac = mine.frac, xp = mine.xp }
    end
    if not r or (tonumber(r.percent) or 0) >= 0.99 or (tonumber(tbl("refused")[id]) or 0) >= r.t then return nil end
    return r
end

-- Is the reader at this place already? Where it is in this book, as this reader lays it out.
local function isThere(ui, r, here)
    local page = targetPage(ui, r)
    local pages = ui.document:getPageCount()
    local there = (pages and pages > 0) and page / pages or (r.percent or 0)
    return math.abs(here.percent - there) < 0.003 or (here.page and here.page == page)
end

-- The place of another device that came too late to open the book at: a page has been turned here since. Nobody is
-- moved from what they read; the strip says where the other device has got to, once for each place.
local function offer(ui, info, id, here)
    local sat = info.sat
    if not sat or not info.turned or os.time() > sat.till or not require("polka_web").configured() then return end
    local r = tbl("remote")[id]
    local t = type(r) == "table" and not r.own and r.kind ~= "ybx" and tonumber(r.t)
    if not t or t <= sat.before + 30 or (tonumber(r.percent) or 0) >= 0.99
            or math.max(tonumber(tbl("declined")[id]) or 0, tonumber(tbl("refused")[id]) or 0) >= t or isThere(ui, r, here) then return end
    local UI = require("polka_ui")
    require("polka_strip").show(ui, {
        text = "На " .. require("polka_device").onName(r.kind, r.model) .. " · " .. UI.percent(r.percent) .. " · " .. UI.when(t, os.time()),
        button = "Перейти", stays = true,
        back = function()
            local from = Places.here(ui)
            if from then resumeAt(ui, id, r, from) end
        end,
    })
    tbl("declined")[id] = t
    flush()
end

--- Called when the book is ready and not drawn yet: opens it at the newest place. Called again
-- when a sync has brought news with the book open: a page turned here since then is newer, and the place from
-- elsewhere is only offered.
function Places.resume(ui, opening)
    local info = ui._polka_place
    if opening and info then
        info.moved_at = nil
        Places.sit(ui)
    end
    local here = ui.document and info and Places.here(ui)
    local id = here and Places.bookId(ui)
    if not id then return end
    local r = newest(id, info, here.percent)
    if not r or isThere(ui, r, here) then return offer(ui, info, id, here) end
    if resumeAt(ui, id, r, here) and (info.since or 0) > 0 then
        tbl("declined")[id] = r.t -- once: with a wrong clock it would come again and again
        flush()
    end
end

return Places
