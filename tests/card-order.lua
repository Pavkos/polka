-- Run: luajit tests/card-order.lua
-- One card, several readers: what was read last on any of them comes first on «Главная» and in
-- «Недавние»; a book that has just come is not hidden under the old ones; Russian letters to
-- search with. Only made-up settings and files.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(v, label) assert(v, label); checks = checks + 1 end

local now = os.time()
local day = 86400
local files = {}   -- path -> mtime
local history = {} -- KOReader's own
local settings = { polka_root = '/books' }
G_reader_settings = {
    readSetting = function(_, k) return settings[k] end, saveSetting = function(_, k, v) settings[k] = v end,
    isTrue = function(_, k) return settings[k] == true end, nilOrTrue = function(_, k) return settings[k] ~= false end,
}
local sidecars = {}
package.loaded['libs/libkoreader-lfs'] = {
    attributes = function(p, key)
        local a
        if files[p] then a = { mode = 'file', size = 10, modification = files[p] }
        elseif p == '/books' then a = { mode = 'directory', modification = 1 }
        elseif p == '/settings/polka_web.lua' then a = { mode = 'file', size = 10, modification = files.stamp or 1 } end
        return a and (key and a[key] or not key and a) or nil
    end,
    dir = function()
        local names, i = {}, 0
        for p in pairs(files) do local n = p:match('^/books/(.+)$'); if n then names[#names + 1] = n end end
        table.sort(names)
        return function() i = i + 1; return names[i] end
    end,
    currentdir = function() return '/' end,
}
for _, n in ipairs{ 'device', 'ui/renderimage', 'ui/uimanager', 'ui/event' } do package.loaded[n] = {} end
package.loaded.logger = { warn = function(...) error(table.concat({ ... }, ' ')) end, info = function() end, err = function(...) error(table.concat({ ... }, ' ')) end }
package.loaded.datastorage = { getSettingsDir = function() return '/settings' end }
package.loaded.docsettings = { findSidecarFile = function(_, p) return sidecars[p] and p .. '.sdr' or nil end, hasSidecarFile = function(_, p) return sidecars[p] ~= nil end }
package.loaded['document/documentregistry'] = { hasProvider = function() return true end }
package.loaded.readhistory = { reload = function() end, hist = history }
package.loaded['ui/widget/booklist'] = { getBookInfo = function(p)
    local s = sidecars[p]
    return s and { been_opened = true, status = s[1], percent_finished = s[2] } or { been_opened = false }
end, resetBookInfoCache = function() end }
package.loaded.util = { stringLower = string.lower, splitFilePathName = function(p) return p:match('^(.*/)([^/]*)$') end }
local remote, md5 = {}, {}
local store, looking = { remote = remote }, true
package.loaded.luasettings = { open = function(_, path)
    return { readSetting = function(_, k)
        if path == '/settings/polka_web.lua' then return k == 'md5' and md5 or nil end
        return store[k]
    end, saveSetting = function(_, k, v) assert(not looking, 'the order wrote settings'); store[k] = v end, flush = function() assert(not looking, 'the order wrote settings') end }
end }
local paired = true
package.loaded.polka_web = { configured = function() return paired end }
package.loaded.polka_websync = { STATE = '/settings/polka_web.lua' }

local Books = require('polka_books')
function Books:loadMeta() self.meta = {} end
local ids = { A = ('a'):rep(32), B = ('b'):rep(32), C = ('c'):rep(32), D = ('d'):rep(32), N = ('e'):rep(32) }
local function add(name, mtime) files['/books/' .. name .. '.epub'] = mtime; md5['/books/' .. name .. '.epub'] = { h = ids[name], s = 10, m = mtime } end
local function opened(name, t, status, percent) history[#history + 1] = { file = '/books/' .. name .. '.epub', time = t }; sidecars['/books/' .. name .. '.epub'] = { status, percent } end
local function look() files.stamp = (files.stamp or 1) + 1; Books:scan() end
local function names(list) local out = {}; for _, r in ipairs(list) do out[#out + 1] = r.name:gsub('%.epub$', '') end; return table.concat(out, ',') end

-- four books that came long ago; two of them were opened on this reader
for _, n in ipairs{ 'A', 'B', 'C', 'D' } do add(n, now - 100 * day) end
opened('A', now - 2 * day, 'reading', 0.3)
opened('B', now - 5 * day, 'reading', 0.6)
look()
check(names{ Books:current() } == 'A' and names(Books:recent(5)) == 'A,B', 'alone: by this reader')

-- today C is being read on the Xteink: never opened here
remote[ids.C] = { id = ids.C, t = now - 3600, percent = 0.45, kind = 'xteink', model = 'Xteink X4 Pro' }
look()
check(names{ Books:current() } == 'C', 'the book read on the Xteink today is the current one here')
check(names(Books:recent(5, Books:current().path)) == 'A,B', 'then the ones read here')
check(Books.elsewhere['/books/C.epub'].percent == 0.45 and Books.elsewhere['/books/C.epub'].kind == 'xteink', 'and it is known where and how far')
check(names(Books:list('*', 'recent')) == 'C,A,B,D', '«Недавние» of the library too')
check(#Books.hist == 2 and Books.last_read['/books/C.epub'] == nil, 'this reader\'s own history has only what was opened here')

-- B was read further on the iPhone yesterday, A is still the later one of the two
remote[ids.B] = { id = ids.B, t = now - 3 * day, percent = 0.9, kind = 'iphone' }
look()
check(names(Books:recent(5)) == 'C,A,B' and Books.elsewhere['/books/B.epub'] ~= nil, 'a later place from elsewhere moves a book up to its own day')
remote[ids.B].t = now - 6 * day
look()
check(Books.elsewhere['/books/B.epub'] == nil, 'an older one says nothing new')

-- opened here again after the Xteink
history[#history + 1] = { file = '/books/C.epub', time = now - 60 }; sidecars['/books/C.epub'] = { 'reading', 0.5 }
look()
check(names{ Books:current() } == 'C' and Books.elsewhere['/books/C.epub'] == nil, 'read here since: this reader\'s own place counts')
table.remove(history); sidecars['/books/C.epub'] = nil

-- a reader whose clock is ten hours ahead
remote[ids.C].t = now + 36000
look()
check(Books.elsewhere['/books/C.epub'].t <= os.time(), 'a clock that is ahead is not ahead of today')
-- at the last page there, without the mark: it is still being read (only the mark says «Прочитано»)
remote[ids.C].percent = 1
look()
check(names{ Books:current() } == 'C', 'the last page alone does not finish a book')
-- the mark, as polka_done writes it from the card
sidecars['/books/C.epub'] = { 'complete', 1 }; Books:invalidate('/books/C.epub')
look()
check(names{ Books:current() } == 'A', 'a book finished elsewhere is not the one being read')
check(names(Books:recent(1)) == 'C', 'but the latest one')

-- a book that has just come
remote[ids.C].t = now - 3600
add('N', now)
Books._scan_root = nil -- (the folder has changed)
look()
check(names(Books:list('*', 'recent')):sub(1, 1) == 'N', 'a new book is at the top of «Недавние»')
check(names{ Books:current() } == 'A' and names(Books:recent(2, Books:current().path)) == 'N,C', 'on «Главная» it is among the recent ones, not instead of the one being read')
check(names(Books:recent(9, '/books/A.epub')) == 'N,C,B' and names(Books:recent(1, '/books/A.epub')) == 'N', 'once, and no more than there is room for')
files['/books/N.epub'] = now - 2 * day - 50; Books._scan_root = nil; look()
check(names(Books:recent(9)) == 'N,C,A,B', 'first also when other books were read after it came')
files['/books/N.epub'] = now - 4 * day; Books._scan_root = nil; look()
check(names(Books:recent(9)) == 'C,A,B', 'three days later it is a book like the others')
files['/books/N.epub'] = now; Books._scan_root = nil; look()
files['/books/D.epub'] = now + 5; files.stamp = 99 -- its newer copy
Books._scan_root = nil
look()
check(names(Books:list('*', 'recent')):sub(1, 3) == 'D,N', 'and so is a newer copy of an old one')

-- damaged or strange data, a card taken off
remote[ids.A] = 'x'; remote[ids.D] = { t = 'never', percent = {} }; md5['/books/B.epub'] = 7
look()
check(names(Books:list('*', 'title')) == 'A,B,C,D,N', 'damaged places do not harm the library')
paired = false
look()
check(next(Books.elsewhere) == nil and names{ Books:current() } == 'A', 'no card: this reader alone')

-- What a sync brings: a place from the future is dated by its arrival, the ones kept from before too.
looking = false
for k in pairs(remote) do remote[k] = nil end
remote[ids.A] = { id = ids.A, t = now + 20000, percent = 0.2, kind = 'xteink' }
local Places = require('polka_places')
Places.merge{ positions = { { id = ids.B, t = now + 36000, percent = 0.7, kind = 'xteink' }, { id = ids.C, t = now - 500, percent = 0.1, kind = 'iphone' } } }
check(remote[ids.B].t <= os.time() and remote[ids.B].percent == 0.7, 'a place from the future came today')
check(remote[ids.A].t <= os.time(), 'an older one from the future as well')
check(remote[ids.C].t == now - 500, 'a usual one keeps its time')
Places.merge{ positions = { { id = ids.B, t = os.time() + 2, percent = 0.8, kind = 'iphone' } } }
looking = true

-- The letters ------------------------------------------------------------------
local Keyboard = require('polka_keyboard')
local function layouts() return table.concat(settings.keyboard_layouts or {}, ',') end
Keyboard.ready('ru')
check(layouts() == 'ru,en' and settings.keyboard_layout == 'ru', 'both are on the globe key, the search starts in Russian')
settings.keyboard_layout = 'en' -- the globe was tapped
Keyboard.ready('ru')
check(settings.keyboard_layout == 'ru', 'the next search starts in Russian again')
Keyboard.ready('en')
check(settings.keyboard_layout == 'en' and layouts() == 'ru,en', 'an address starts in English')
settings.keyboard_layouts = { 'uk', 'de' }
Keyboard.ready()
check(layouts() == 'uk,de,ru,en', 'the layouts chosen by hand stay')
settings.keyboard_layouts = { 'uk', 'de', 'fr', 'pl' }
Keyboard.ready('ru')
check(layouts() == 'uk,de,fr,pl' and settings.keyboard_layout == 'ru', 'no room for more: still Russian at the start')
settings.keyboard_layouts, settings.keyboard_layout = nil, nil
Keyboard.setUp()
check(layouts() == 'ru,en' and settings.keyboard_layout == 'ru', 'KOReader\'s own fields: Russian the first time')
settings.keyboard_layout = 'en'
Keyboard.setUp()
check(settings.keyboard_layout == 'en', 'once only: then it is as the reader leaves it')
settings.polka_keyboard, settings.keyboard_layout = nil, 'uk'
Keyboard.setUp()
check(settings.keyboard_layout == 'uk', 'another language chosen before stays')
print('card order: ' .. checks .. ' checks passed')
