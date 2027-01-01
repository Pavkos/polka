-- «Прочитано» and the quotes of a book with several devices on the card: the site's docs/RULES.md.
-- Standalone: fake books in memory, the real polka_done, polka_websync and polka_books.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(v, label) assert(v, label); checks = checks + 1 end
local files, flushed, cleared = {}, 0, {}
-- a file: { md5, mtime, settings = {…} or nil }
local function settingsOf(path)
    local f = files[path]
    return { path = path, readSetting = function(_, k) return f.settings and f.settings[k] end,
        saveSetting = function(_, k, v) f.settings = f.settings or {}; f.settings[k] = v end,
        flush = function() flushed = flushed + 1; f.mtime = (f.mtime or 0) + 1 end }
end
for _, n in ipairs{ 'device', 'document/documentregistry', 'readhistory', 'ui/renderimage', 'ui/uimanager', 'polka_picture', 'polka_net' } do package.loaded[n] = {} end
package.loaded.logger = { warn = print, err = print, info = function() end, dbg = function() end }
package.loaded.datastorage = { getSettingsDir = function() return "/s" end, getDataDir = function() return "/data" end }
package.loaded.luasettings = {}
package.loaded.docsettings = {
    open = function(_, path) return settingsOf(path) end,
    findSidecarFile = function(_, path) return files[path] and files[path].settings and path .. ".sdr" or nil end,
    hasSidecarFile = function(_, path) return files[path] and files[path].settings ~= nil end,
}
package.loaded["libs/libkoreader-lfs"] = { attributes = function(p, what)
    if p:match("%.sdr$") then return files[p:gsub("%.sdr$", "")].mtime end
    if files[p] then return what == "mode" and "file" or what == "modification" and 1 or { mode = "file" } end
end }
package.loaded.util = { partialMD5 = function(p) return files[p].md5 end, splitFilePathName = function(p) return p:match("^(.*/)([^/]+)$") end,
    fixUtf8 = function(s) return s end, stringLower = function(s) return s:lower() end }
package.loaded["ui/widget/booklist"] = { getBookInfo = function(p)
    local s = files[p].settings
    return s and { been_opened = true, status = s.summary and s.summary.status, percent_finished = s.percent_finished } or {}
end, resetBookInfoCache = function(p) cleared[p] = true end }
package.loaded["ffi/sha2"] = { sha1 = function(s) -- enough to tell one from another
    local h = 5381
    for i = 1, #s do h = (h * 33 + s:byte(i)) % 4294967296 end
    return string.format("%08x%08x%08x", h, (h * 7) % 4294967296, #s)
end }
package.loaded.polka_ui = { plural = function(_, one) return one end }
local io_open = io.open
io.open = function(p, ...) if p:match("^/s/") then return nil end; return io_open(p, ...) end
G_reader_settings = { readSetting = function() end, saveSetting = function() end }
local Done, Books, Sync = require("polka_done"), require("polka_books"), require("polka_websync")

-- what came from the card is written into the books
local A, B, C = string.rep("a", 32), string.rep("b", 32), string.rep("c", 32)
files = {
    ["/b/a.epub"] = { md5 = A, settings = { summary = { status = "reading", modified = "2026-12-01" }, percent_finished = 0.4 } },
    ["/b/b.epub"] = { md5 = B, settings = { summary = { status = "complete", modified = "2026-12-30" }, percent_finished = 1 } },
    ["/b/c.epub"] = { md5 = C },
}
local by_path = {}
for p, f in pairs(files) do by_path[p] = { path = p, md5 = f.md5 } end
local here = Sync.doneHere({ { id = A, finished = "2026-12-28", t = 5 }, { id = B, t = 6 }, { id = C, finished = "", t = 7 },
    { id = string.rep("d", 32), finished = "2026-12-28", t = 8 }, { id = A, finished = "yesterday" }, "junk" }, by_path, {})
check(#here == 3, "only the books that are here, only sound days")
check(Done.adopt(here) == 3, "three books changed")
local function summary(p) return files[p].settings.summary end
check(summary("/b/a.epub").status == "complete" and summary("/b/a.epub").modified == "2026-12-28", "finished elsewhere, with its day")
check(files["/b/a.epub"].settings.percent_finished == 0.4, "the place here stays")
check(summary("/b/b.epub").status == "reading", "taken off elsewhere")
check(summary("/b/c.epub").status == "complete" and summary("/b/c.epub").modified == nil, "a book never opened here; a day nobody knows is not today")
check(cleared["/b/a.epub"] and cleared["/b/b.epub"] and flushed == 3, "written down, and the lists look again")
check(Done.adopt(here) == 0 and flushed == 3, "the same once more changes nothing")
check(Done.adopt{ { path = "/b/a.epub", done = true, day = "2026-12-20" } } == 1 and summary("/b/a.epub").modified == "2026-12-20", "the first day stays")
check(Done.adopt{ { path = "/b/gone.epub", done = true } } == 0 and Done.adopt(nil) == 0, "a file that is gone")
Books.by_path = {}
check(Books:info(Books:record("/b/c.epub")).status == "complete" and Books.by_path["/b/c.epub"].percent == 1, "the library says so")
-- the book is open: its settings in memory would be written over the file's
local open_ds = settingsOf("/b/b.epub")
package.loaded["apps/reader/readerui"] = { instance = { document = { file = "/b/b.epub" }, doc_settings = open_ds } }
check(Done.adopt{ { path = "/b/b.epub", done = true, day = "2027-01-01" } } == 1 and flushed == 4 and summary("/b/b.epub").status == "complete", "an open book is told in memory")
package.loaded["apps/reader/readerui"] = nil

-- closed on the last page
local function book(pages, status)
    local s = { status = status, modified = "x" }
    local ui = { document = { file = "/b/a.epub", getPageCount = function() return pages end }, doc_settings = { readSetting = function() return s end } }
    ui.status = { markBook = function() s.status = "complete" end }
    return ui, s
end
local ui, s = book(100, "reading")
for _, p in ipairs{ 97, 98, 99 } do Done.turned(ui, p) end
check(not Done.closing(ui) and s.status == "reading", "the page before the last")
Done.turned(ui, 100)
check(Done.closing(ui) and s.status == "complete", "turned to the last page and closed there")
ui, s = book(100, "reading"); Done.turned(ui, 40); Done.turned(ui, 100)
check(not Done.closing(ui), "a jump through the contents is not reading")
ui, s = book(100, "reading"); Done.turned(ui, 98); Done.turned(ui, 100)
check(Done.closing(ui), "two pages side by side")
ui, s = book(100, "reading"); Done.turned(ui, 100)
check(not Done.closing(ui), "a book opened on its last page")
ui, s = book(100, "reading"); Done.turned(ui, 99); Done.turned(ui, 100); Done.turned(ui, 99)
check(not Done.closing(ui), "turned back")
ui, s = book(100, "reading"); Done.turned(ui, 20); Done.turned(ui, 99, true); Done.turned(ui, 100)
check(not Done.closing(ui) == false, "taken to the page before the last, then turned")
ui, s = book(100, "reading"); Done.turned(ui, 99); Done.turned(ui, 100); ui._polka_unmarked = true
check(not Done.closing(ui) and s.status == "reading", "a hand took it off: it stays off")

-- quotes taken off by hand, and a book taken anew
local function quote(text, at) return { drawer = "lighten", text = text, datetime = at, page = "/p", pos0 = "/p/" .. at } end
files = { ["/b/q.epub"] = { md5 = A, mtime = 10, settings = { partial_md5_checksum = A, polka_copy = "c1",
    annotations = { quote("one", "2026-12-01 10:00:00"), quote("two", "2026-12-02 10:00:00") } } } }
local history = { { file = "/b/q.epub", time = 100 } }
local real_dofile = dofile
dofile = function(p) if p == "/data/history.lua" then return history end; return real_dofile(p) end
local function sync(st)
    Books._finish = nil
    local _, _, hl, now, ids, paths = Sync.history({}, {}, st.hl or {}, st.ids or {})
    st.hl, st.ids = now, ids
    return hl[1], paths
end
local st = {}
local first, paths = sync(st)
check(#first.items == 2 and not first.gone and paths["/b/q.epub"] == A, "all the quotes of a book, and where it is")
check(not sync(st), "nothing changed")
files["/b/q.epub"].settings.annotations = {}; files["/b/q.epub"].mtime = 11
local second = sync(st)
check(#second.items == 0 and #second.gone == 2 and second.gone[1] == first.items[1].id, "both deleted by hand: they are named")
files["/b/q.epub"].settings.annotations = { quote("three", "2026-12-03 10:00:00") }; files["/b/q.epub"].mtime = 12
check(not sync(st).gone, "a new one takes nothing away")
files["/b/q.epub"].settings = { partial_md5_checksum = A, polka_copy = "c2", annotations = {} }; files["/b/q.epub"].mtime = 13
local anew = sync(st)
check(#anew.items == 0 and not anew.gone, "a new copy of the book: nobody deleted anything")
st = { hl = { ["/b/q.epub"] = 13 } } -- a Kindle that was updated: what it sent before is not known by name
check(not sync(st) and st.ids["/b/q.epub"].ids == "", "the first sync after the update only notes them")
print("one book: " .. checks .. " checks passed")
