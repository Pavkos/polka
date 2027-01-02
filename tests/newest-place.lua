-- A book opens at once at the newest place of the card, says whose it is and leads back.
-- Standalone: a fake book of 200 pages, a fake store and the real polka_places.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(v, label) assert(v, label); checks = checks + 1 end
local id = string.rep("a", 32)
local data, sidecar, strip, sent = {}, nil, nil, {}
for _, n in ipairs{ 'ffi/util', 'logger', 'polka_websync', 'ui/uimanager' } do package.loaded[n] = {} end
package.loaded.logger = { warn = print, err = print }
package.loaded.datastorage = { getSettingsDir = function() return "/unused" end }
package.loaded.luasettings = { open = function()
    return { readSetting = function(_, k) return data[k] end, saveSetting = function(_, k, v) data[k] = v end, flush = function() end }
end }
package.loaded.docsettings = { findSidecarFile = function() return sidecar and "/sidecar" end }
package.loaded["libs/libkoreader-lfs"] = { attributes = function() return sidecar end }
package.loaded["ui/event"] = { new = function(_, name, value) return { name, value } end }
package.loaded.util = { partialMD5 = function() return id end }
package.loaded.polka_strip = { show = function(ui, o) ui._polka_strip, strip = o, o end, drop = function(ui) ui._polka_strip, strip = nil, nil end }
local paired = true
package.loaded.polka_web = { configured = function() return paired end }
-- the real names and words, without KOReader's screen
local brand = "Kindle"
local Dev = dofile("polka.koplugin/polka_device.lua")
Dev.brand = function() return brand end
package.loaded.polka_device = Dev
local ui_code = io.open("polka.koplugin/polka_ui.lua"):read("*a")
local when = assert(loadstring("local UI = { MONTHS_GEN = { [12] = 'декабря', [1] = 'января' } }\n" .. ui_code:match("(function UI%.day.-\nend\n)")
    .. ui_code:match("(function UI%.when.-\nend\n)") .. "return UI.when"))()
package.loaded.polka_ui = { when = when, percent = function(p) return math.floor(p * 100) .. ' %' end, safely = function(f, ...) return f(...) end }
local Places = require("polka_places")

local page, stack, been = 1, {}, false
local ui = {
    doc_settings = { readSetting = function(_, k) if k == "partial_md5_checksum" then return id end; if k == "percent_finished" and been then return 0.2 end end },
    document = { file = "/books/test.epub", getPageCount = function() return 200 end },
    paging = { getLastPercent = function() return page / 200 end },
    link = { location_stack = stack,
        addCurrentLocationToStack = function() stack[#stack + 1] = page end,
        onGoBackLink = function() page = table.remove(stack); Places.moved({ _polka_place = nil }) end },
}
setmetatable(ui.paging, { __index = function(_, k) if k == "current_page" then return page end end })
function ui:handleEvent(ev) assert(ev[1] == "GotoPage"); page = ev[2]; Places.moved(self) end

local now = os.time()
-- opens the book at `at`, last closed here at `closed` (nil: a new copy); the place of the phone, mine
local function open(at, closed, remote, mine)
    page, sidecar, strip, been = at, closed, nil, closed ~= nil
    for i = #stack, 1, -1 do stack[i] = nil end
    data.remote = remote and { [id] = remote } or {}
    data.mine = mine and { [id] = mine } or {}
    Places.opened(ui)
    Places.resume(ui, true)
    return page
end
local function phone(t, percent) return { id = id, kind = "iphone", t = t, percent = percent } end

check(open(40, now - 900, phone(now - 60, 0.5), { t = now - 900, percent = 0.2 }) == 100, "a later place of the phone is opened at once")
check(strip and strip.text:match("^Продолжили с iPhone · ") and strip.button == "Вернуться", "the strip says whose place it is")
check(not ui._polka_place.moved_at and not Places.record(ui), "going there is not reading")
strip.back()
check(page == 40 and not Places.record(ui), "«Вернуться» leads to the old place, and that is no news")
check(open(40, now - 900, phone(now - 60, 0.5), { t = now - 900, percent = 0.2 }) == 40 and not strip, "the same place is not opened again")
check(open(40, now - 900, phone(now - 50, 0.6), { t = now - 900, percent = 0.2 }) == 120, "a later one is")
page = 125; Places.moved(ui)
check(Places.record(ui) and data.mine[id].percent == 125 / 200 and data.pending[id], "reading on from there is this reader's place")
check(open(40, now - 900, phone(now - 50, 0.6)) == 40, "once: with a wrong clock it would come again and again")
data.declined, data.refused = {}, {}
check(open(40, now - 60, phone(now - 900, 0.5), { t = now - 60, percent = 0.2 }) == 40, "an older place changes nothing")
check(open(100, now - 900, phone(now - 60, 0.5)) == 100 and not strip, "nothing to say when it is already there")
check(open(150, now - 900, phone(now - 60, 0.5)) == 100 and strip, "the newest, not the farthest")
paired = false
data.declined = {}
check(open(40, now - 900, phone(now - 60, 0.5)) == 40, "no card, no places from elsewhere")
paired = true

-- the book stays open, and a sync brings a place from elsewhere
data.declined, data.refused = {}, {}
check(open(40, now - 900, nil, { t = now - 900, percent = 0.2 }) == 40 and not strip, "nothing new when it was opened")
data.remote = { [id] = phone(now - 60, 0.5) }
Places.resume(ui)
check(page == 100 and strip, "it goes on from there too")
data.declined, data.refused = {}, {}
open(40, now - 900, nil, { t = now - 900, percent = 0.2 })
page = 41; Places.moved(ui)
data.remote = { [id] = phone(now - 60, 0.5) }
Places.resume(ui)
check(page == 41, "but nobody is moved from a page that was turned here since")
check(strip and strip.text:match("^На iPhone · 50 %% · ") and strip.button == "Перейти", "the strip offers the place: " .. tostring(strip and strip.text))
page = 42; Places.moved(ui)
check(strip, "it stays while the pages are turned")
strip.back()
check(page == 100 and strip.text:match("^Продолжили с iPhone · ") and strip.button == "Вернуться", "«Перейти» goes there, and that leads back too")
strip.back()
check(page == 42, "to the page that was being read")
Places.moved(ui); strip = nil
Places.resume(ui)
check(page == 42 and not strip, "one place is offered once")
data.remote = { [id] = phone(now - 50, 0.7) }
Places.resume(ui)
check(strip and strip.text:match("70 %%"), "a later one is offered too")

-- what was read there before the last time here is no news
local function turned(at, closed, remote, mine)
    data.declined, data.refused = {}, {}
    open(at, closed, nil, mine)
    page = at + 1; Places.moved(ui)
    Places.record(ui) -- an exchange begins with that
    data.remote = { [id] = remote }
    Places.resume(ui)
    return strip and strip.button == "Перейти" and page == at + 1
end
check(not turned(40, now - 900, phone(now - 1200, 0.5), { t = now - 900, percent = 0.2 }), "a place from before the last sitting here is not offered")
check(not turned(40, now - 900, phone(now - 60, 1), { t = now - 900, percent = 0.2 }), "nor the end of a book finished there")
check(not turned(99, now - 900, phone(now - 60, 0.5), { t = now - 900, percent = 99 / 200 }), "nor the place that is on screen")
check(turned(1, nil, phone(now - 60, 0.5)), "a book that is new here: where the phone is in it")
check(data.mine[id].percent == 2 / 200 and data.pending[id], "reading goes on here all the same")
paired = false
check(not turned(40, now - 900, phone(now - 60, 0.5)), "no card, no offers")
paired = true
data.declined = {}
open(40, now - 9000, nil, { t = now - 9000, percent = 0.2 })
page = 41; Places.moved(ui)
ui._polka_place.sat.till = now - 1
data.remote = { [id] = phone(now - 60, 0.5) }
Places.resume(ui)
check(not strip, "nothing is offered to one who has been reading for long")
Places.ask(ui); Places.resume(ui)
check(strip, "unless they ask for an exchange themselves")

-- picked up again with the book open: the evening was read on the phone
data.declined, data.refused = {}, {}
open(40, now - 9000, nil, { t = now - 9000, percent = 0.2 })
page = 60; Places.moved(ui); Places.record(ui)
ui._polka_place.moved_at, data.mine[id].t = now - 7000, now - 7000
Places.sit(ui)
page = 61; Places.moved(ui)
data.remote = { [id] = phone(now - 3600, 0.5) }
Places.resume(ui)
check(page == 61 and strip and strip.text:match("^На iPhone · 50 %%"), "a page turned before the network came takes nothing away")
strip, data.declined = nil, {}
Places.sit(ui); Places.resume(ui)
check(not strip, "the next time it is no news any more")
-- settings that hold only «Прочитано» from another device are no visit
sidecar, been, page, data.mine, data.remote = now - 10, false, 1, {}, { [id] = phone(now - 60, 0.5) }
Places.opened(ui); Places.resume(ui, true)
check(page == 100, "a mark from elsewhere does not hide the place from there")

-- a book taken off this reader and brought back
data.declined, data.refused = {}, {}
local mine = { t = now - 5000, percent = 0.4, spine = 0, frac = 0.4 }
check(open(1, nil, nil, mine) == 80 and strip.text == "Место, где вы остановились" and strip.button == "В начало", "its own place comes back")
check(open(1, nil, nil, mine) == 80, "and again, if it is taken off once more without reading")
strip.back()
check(page == 1, "«В начало»")
check(open(1, nil, nil, mine) == 1 and not strip, "then it stays at the start")
data.refused = {}
check(open(1, nil, phone(now - 60, 0.5), mine) == 100 and strip.text:match("iPhone"), "a later place of the phone wins over it")
check(open(1, nil, phone(now - 9000, 0.5), mine) == 80, "an older one does not")
check(open(1, nil, nil, { t = now - 5000, percent = 1 }) == 1, "a finished book is opened to be read again")
paired = false
check(open(1, nil, nil, mine) == 80, "this works without a card too")
paired = true
check(Places.resumedFrom{ own = true, kind = "kindle", t = now + 600 } == "Место, где вы остановились", "the own place the site gives back")

-- names and moments
local noon = os.time{ year = 2027, month = 1, day = 2, hour = 12 }
local function from(kind, model) return (Places.resumedFrom{ kind = kind, model = model, t = 1 }) end
check(from("iphone") == "Продолжили с iPhone", "iPhone")
check(from("web") == "Продолжили с сайта", "the site")
check(from("ybx") == "Продолжили с Яндекс Книг", "Yandex Books")
check(from("xteink", "Xteink X4 Pro") == "Продолжили с Xteink X4 Pro", "which Xteink")
check(from("xteink", "Metalio E-Ink4 Plus") == "Продолжили с Metalio E-Ink4 Plus", "Metalio")
check(from("kindle", "Kobo Clara BW") == "Продолжили с Kobo", "Kobo")
check(from("kindle", "Kindle Paperwhite") == "Продолжили с другого Kindle", "another Kindle next to a Kindle")
brand = "Kobo"
check(from("kindle", "Kindle Paperwhite") == "Продолжили с Kindle", "a Kindle next to a Kobo")
check(from("watch") == "Продолжили с другого устройства", "what is not known yet")
check(when(noon, noon) == "сегодня в 12:00", "today")
check(when(noon - 13 * 3600, noon) == "вчера в 23:00", "yesterday")
check(when(noon - 4 * 86400 + 600, noon) == "29 декабря в 12:10", "a day of last year")
check(when(noon - 3 * 3600 + 300, noon) == "сегодня в 09:05", "two digits")
print("newest place: " .. checks .. " checks passed")
