-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: the place in a book, across the readers of one card.

When a book is closed after reading, Polka notes where the reader stopped,
in forms both kinds of readers understand: percent, the EPUB spine item
(0-based) and how far into it (frac), and KOReader's own xpointer. The next
sync sends these and brings back the places the card's other readers
(another Kindle, an Xteink, the iPhone app) reached since. When a book is opened and another
reader got further in it later than this Kindle did, a small sheet offers to
go there: «Продолжить с места на Xteink?» — «Перейти» / «Остаться».

Everything lives in settings/polka_places.lua (written only here, in
KOReader itself; the sync process reads it):
  mine      book id -> the last place here { t, percent, spine, frac, xp }
  pending   book id -> true: not sent yet
  remote    book id -> the newest place from another reader
  declined  book id -> the time of a place the reader chose to ignore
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
        -- another Kindle's exact place, where «Перейти» goes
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
    local ok, sidecar = pcall(DocSettings.findSidecarFile, DocSettings, ui.document.file)
    if ok and sidecar then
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
    local info = ui and ui._polka_place
    if info then info.moved_at = os.time() end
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

-- Offering a newer place ------------------------------------------------------------

-- «на другом Kindle», «на Kobo»: the other reader by its brand (the site sends the model).
local function readerName(kind, model)
    local Dev = require("polka_device")
    local name = Dev.brandOf(kind, model)
    if not name then return "другой читалке" end
    if kind == "kindle" and name == Dev.brand() then return "другом " .. name end
    return name
end

local function pct(p)
    return require("polka_ui").percent(p)
end

--- Goes to a place from another reader (the place here stays reachable with "back").
function Places.go(ui, r)
    local doc = ui.document
    if not doc then return end
    if ui.link and ui.link.addCurrentLocationToStack then ui.link:addCurrentLocationToStack() end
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
    if done and ui._polka_place then
        -- going there is not reading: the place here changes only once the reader moves on
        ui._polka_place.jumped = Places.here(ui)
    end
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
    Places.go(ui, {kind = "ybx", percent = r.percent})
    if opening.jumped then tbl("declined")[id] = r.t; flush() end
end

--- Called once the book is on screen: offers a newer place from another reader.
function Places.offer(ui)
    local Web = require("polka_web")
    if not Web.configured() or not ui.document then return end
    local id = Places.bookId(ui)
    local r = id and tbl("remote")[id]
    if type(r) ~= "table" or not tonumber(r.t) then return end
    if r.kind == "ybx" and tbl("ybx_books")[id] then return end
    local declined = tonumber(tbl("declined")[id])
    if declined and declined >= r.t then return end
    local mine = tbl("mine")[id]
    local info = ui._polka_place or {}
    local here = Places.here(ui)
    local local_t = hereSince(mine, info.since, here and here.percent)
    if r.t <= local_t + (r.kind == "ybx" and 0 or 30) then return end
    -- where that is in this book, as this Kindle lays it out
    local page = targetPage(ui, r)
    local pages = ui.document:getPageCount()
    local there = (pages and pages > 0) and page / pages or (r.percent or 0)
    if here and (math.abs(here.percent - there) < 0.003 or (here.page and here.page == page)) then return end
    local Sheet = require("polka_sheet")
    local function decline()
        tbl("declined")[id] = r.t
        flush()
    end
    Sheet:new{
        title = r.kind == "ybx" and "Продолжить с места в Яндекс Книгах?" or "Продолжить с места на " .. readerName(r.kind, r.model) .. "?",
        body = string.format("Там — %s, стр. %d. Здесь — %s.", pct(there), page, here and pct(here.percent) or "начало"),
        buttons = {
            { text = "Перейти", primary = true, callback = function()
                decline() -- asked and answered
                require("polka_ui").safely(Places.go, ui, r)
            end },
            { text = "Остаться", callback = decline },
        },
        on_dismiss = decline,
    }:show()
end

return Places
