-- Every section and page of Polka on the screens it may have: small and big Kindles, a Kobo, a PocketBook,
-- phones, a reader turned on its side. Long names, many books, no books at all. On each of them the page is
-- built by the real modules (tests/koreader.lua stands in for KOReader), nothing fails, no text leaves the
-- screen, none is over another, and the sections stay at the foot.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(ok, label) checks = checks + 1; assert(ok, label) end
local K = dofile('tests/koreader.lua')

local now = os.time()
local LONG = 'Необыкновенно длинное название книги, которое на небольшом экране занимает не одну и не две строки'
local books, entries, nodes = {}, {}, { ['/books'] = { mode = 'directory', modification = 1 } }
local function add(path, b)
    b.path = path; books[#books + 1] = b; books[path] = b
    nodes[path] = { mode = 'file', modification = b.added or (now - 50 * 86400), size = 1000 }
    local parent, name = path:match('^(.*)/([^/]+)$')
    while true do
        entries[parent] = entries[parent] or {}; entries[parent][name] = true
        if parent == '/books' then break end
        nodes[parent] = nodes[parent] or { mode = 'directory', modification = 1 }
        parent, name = parent:match('^(.*)/([^/]+)$')
    end
end
add('/books/Классика/Отцы и дети.epub', { title = 'Отцы и дети', authors = 'Иван Тургенев', status = 'reading', percent = 0.31, read = 100 })
add('/books/Классика/Преступление.epub', { title = 'Преступление и наказание', authors = 'Фёдор Достоевский', status = 'reading', percent = 0.65, read = 2000 })
add('/books/Классика/Анна.epub', { title = 'Анна Каренина', authors = 'Лев Толстой', status = 'complete', percent = 1, read = 3000, date = '2026-12-30' })
add('/books/Длинные/Длинная.epub', { title = LONG, authors = 'Длиннофамильный-Составной Константин Константинович, Другой Автор', status = 'reading', percent = 0.995, read = 4000 })
add('/books/Новая.epub', { title = 'Бежин луг', authors = 'Иван Тургенев', added = now - 60 })
for i = 1, 14 do add('/books/Полка ' .. i .. '/Книга ' .. i .. '.epub', { title = 'Книга номер ' .. i, authors = 'Автор ' .. i, read = i % 3 == 0 and 9000 + i or nil, status = i % 3 == 0 and 'abandoned' or nil, percent = 0.1 }) end
add('/books/Статьи/Длинная статья.epub', { title = LONG, series = 'N + 1', added = now - 86400 })
add('/books/Статьи/Короткая.epub', { title = 'Как читать «Анну Каренину»', series = 'Газета Пример', status = 'reading', percent = 0.4, read = 500 })
add('/books/Статьи/Прочитанная.epub', { title = 'Прочитанная статья', series = 'Полка', status = 'complete', percent = 1, read = 600 })

package.loaded['libs/libkoreader-lfs'] = {
    attributes = function(p, k) local a = nodes[p]; if k then return a and a[k] end; return a end,
    dir = function(p)
        local names, i = {}, 0
        for n in pairs(entries[p] or {}) do names[#names + 1] = n end
        table.sort(names)
        return function() i = i + 1; return names[i] end
    end,
}
package.loaded.datastorage = { getSettingsDir = function() return '/settings' end, getDataDir = function() return '/data' end }
package.loaded.docsettings = { findSidecarFile = function() end, hasSidecarFile = function() return false end, open = function() return { readSetting = function() end } end }
package.loaded.readhistory = { hist = {} }
package.loaded['document/documentregistry'] = { hasProvider = function() return true end }
package.loaded.util = { stringLower = string.lower, partialMD5 = function(p) return ('%032x'):format(#p) end, trim = function(s) return (s:gsub('^%s+', ''):gsub('%s+$', '')) end, splitFilePathName = function(p) return p:match('^(.*/)([^/]*)$') end, getFriendlySize = function(n) return n .. ' Б' end, unicodeCodepointToUtf8 = function() return 'o' end }
package.loaded['ui/widget/booklist'] = { getBookInfo = function(p) local b = books[p]; return b and b.status and { been_opened = true, status = b.status, percent_finished = b.percent } or { been_opened = false } end }
package.loaded.polka_art = K.art()
K.settings = { polka_root = '/books' }
K.install{}
local paired = true
package.loaded.polka_web = { configured = function() return paired end, online = function() return true end, card = function() return 2 end, tap = function() end, host = function() return 'polka.example.org' end, server = function() return 'https://polka.example.org' end,
    summary = function() return 'Не получилось вчера в 05:03: нет связи с сайтом · данные от 31 дек в 23:10' end, koreader = function() return '2026.07' end, VERSION = '1.18.1', cfg = {} }
package.loaded.polka_update = { available = function() end, current = function() return '1.18.1' end, short = function(v) return (v:gsub('%.0$', '')) end, hint = 'Проверено сегодня' }
package.loaded.polka_launcher = { possible = function() return true end, installed = function() return false end }
package.loaded.polka_wifi = {}
package.loaded.version = { getShortVersion = function() return 'v2026.07' end }

local Books = require('polka_books')
function Books:loadMeta()
    self.meta = {}
    for _, b in ipairs(books) do self.meta[b.path] = { title = b.title, authors = b.authors, series = b.series } end
end
function Books:loadHistory()
    self.last_read, self.hist = {}, {}
    for _, b in ipairs(books) do if b.read then self.last_read[b.path] = now - b.read; self.hist[#self.hist + 1] = b.path end end
    table.sort(self.hist, function(a, b) return self.last_read[a] > self.last_read[b] end)
    self:orderByCard()
end
function Books:cover() end
function Books:flushExtraction() end
local quotes = {}
for i = 1, 9 do
    quotes[i] = { text = i == 2 and ('Длинная цитата, которая занимает много строк. '):rep(12) or 'Природа не храм, а мастерская, и человек в ней работник. ' .. i, note = i % 2 == 0 and ('Заметка на полях ' .. i) or nil,
        chapter = 'Глава ' .. i .. '. ' .. (i == 3 and LONG or 'В деревне'), datetime = '2026-12-' .. (10 + i) .. ' 10:00:00', order = i, page = i, pageno = i * 10 }
end
local marks = { { bookmark = true, chapter = LONG, datetime = '2026-12-01 10:00:00', order = 1, page = 1, pageno = 12 }, { bookmark = true, datetime = '2026-12-02 10:00:00', order = 2, page = 2, pageno = 120 } }
function Books:finishInfo(path)
    local b = books[path] or {}
    return { status = b.status, date = b.date, year = b.date and tonumber(b.date:sub(1, 4)), quotes = path:find('Отцы') and quotes or {}, bookmarks = path:find('Отцы') and marks or {} }
end
package.loaded.polka_places = { elsewhere = function() return {} end, displayLabel = function(r) return 'На Xteink · ' .. math.floor(r.percent * 100) .. ' %' end,
    displaySnapshot = function() return function(rec) return rec.path:find('Преступление') and { percent = 0.7, kind = 'xteink' } or nil end end }
local pages = { flush = function() end, stop = function() end }
package.loaded.polka_pages = pages
local UI = require('polka_ui')
function pages.cover(_, w, h) return UI.canvas(w, h) end
local days = {}
for i = 1, 287 do days[i] = { date = os.date('%Y-%m-%d', now - (287 - i) * 86400), seconds = (i * 137) % 4000 } end
local snapshot = { card = 2, time = now, days = days, quotes = {}, revision = 'r', reading = { streak = 127, finished_year = 24, goal_target = 120 } }
package.loaded.polka_shared = { load = function() return paired and snapshot or nil end, appendQuotes = function() end, deviceName = function() return 'Xteink' end, sourceLabel = function() return '' end }
package.loaded.polka_stats = { MIN_SECS = 60, since = function() return {} end, periods = function() return { week = 0, previous = 0, total = 0, active = 0, best = 0, average = 0 } end,
    compute = function() return { today = 720, streak = 12, total_secs = 360000, total_pages = 12345, today_day = 100, best_streak = 30, pages_per_hour = 41, raw = { off = 0, days = { [100] = { secs = 720 } } } } end }
local A = require('polka_achievements')
local badges = {}
for i = 1, 30 do badges[i] = { id = 'b' .. i, title = 'Двадцать пять', num = tostring(i), cap = 'дней', value = 3, target = 25, earned = i < 9, date = '2026-12-01', seen = true, hint = 'по часу в сб и вс' } end
A.compute = function() return { rank = { name = 'Новый читатель', n = 0 }, next_rank = { name = 'Абонент', n = 5 }, count = 3, total_pages = 12345, total_secs = 360000, since = now - 9e6, earned = 8, badges = badges,
    finished = { { path = '/books/Классика/Анна.epub', date = '2026-12-30' }, { path = '/books/Длинные/Длинная.epub', date = '2026-12-01' }, { path = '/books/Новая.epub' } },
    challenge = { title = 'Читать пять дней', hint = 'хотя бы по минуте', value = 3, target = 5, days = true, days_left = 2, streak = 1 } } end

local Shell = require('polka_shell')
-- KOReader makes the shorter side 600 units wide; with «Screen DPI» set by hand the letters are bigger.
local SCREENS = {
    { 'Kindle 7', 600, 800, 1 }, { 'Kindle 11', 1072, 1448, 1.787 }, { 'Kindle Paperwhite 5', 1236, 1648, 2.06 }, { 'Kindle Scribe', 1860, 2480, 3.1 },
    { 'Kobo Nia', 758, 1024, 1.264, 'Kobo' }, { 'Kobo Libra', 1264, 1680, 2.107, 'Kobo' }, { 'PocketBook Basic', 758, 1024, 1.264, 'PocketBook' }, { 'PocketBook InkPad', 1404, 1872, 2.34, 'PocketBook' },
    { 'phone', 1080, 2340, 1.8, 'Android' }, { 'Kindle on its side', 1448, 1072, 1.787 }, { 'small on its side', 800, 600, 1 },
    { 'phone, bigger letters', 1080, 2340, 2.15, 'Android', big = true }, { 'Kindle, bigger letters', 1072, 1448, 2.14, big = true }, { 'narrow phone, huge letters', 720, 1520, 2, 'Android', big = true },
}
-- what the reader wrote, searched for or marked
local books_of, OWN = {}, { ['«Такого нет ни в одной книге на свете»'] = true }
for _, q in ipairs(quotes) do OWN[q.text] = true end
for _, b in ipairs(books) do books_of[b.title], books_of[b.authors or ''] = true, true end
local function texts(shell)
    K.failed = nil
    local seen = K.draw(shell)
    return seen, K.words(shell)
end
for _, s in ipairs(SCREENS) do
    local name, W, H, scale, brand = s[1], s[2], s[3], s[4], s[5]
    K.install{ w = W, h = H, scale = scale, brand = brand }
    require('polka_device')._brand = nil
    for _, with_card in ipairs{ true, false } do
        paired = with_card
        K.failed = nil
        local shell = Shell:new{ tab = 'home', plugin = {} }
        shell.shown = true
        local function look(what, sections)
            local seen, words = texts(shell)
            local where = string.format('%s %dx%d, %s, %s: ', name, W, H, what, with_card and 'card' or 'no card')
            check(not K.failed, where .. tostring(K.failed))
            check(not words:find('Не получилось показать', 1, true) and not words:find('не смогла нарисовать', 1, true), where .. words)
            local bad = K.wrong(seen, W, H)
            -- the words of Polka itself are whole (a long name of a book may end with «…»)
            for _, t in ipairs(seen) do
                if t.cut and not s.big and not OWN[t.text] and not books_of[t.text] then bad = bad or 'cut short: ' .. t.text end
            end
            check(not bad, where .. tostring(bad))
            if sections then
                local low = 0
                for _, t in ipairs(seen) do if t.text == 'Библиотека' then low = math.max(low, t.y + t.h) end end
                check(low > H - 30 * scale and low <= H, where .. 'the sections are at the foot, at ' .. low)
            end
            return words
        end
        local words = look('home', true)
        check(words:find('Отцы и дети', 1, true) and words:find('Читать', 1, true), name .. ': the book being read: ' .. words)
        check(words:find('Новая', 1, true), name .. ': and the one that has just come: ' .. words)
        local panel = shell:_swipe{ direction = 'south', pos = { x = W / 2, y = 10 } }
        check(type(panel) == 'table' and panel.name == 'polka_panel' and panel.shell == shell, name .. ': a swipe from the top brings the light')
        shell:openLibrary{ shelf = '*', articles = false }
        words = look('library', true)
        check(words:find('Книги · 19', 1, true) and words:find('Статьи · 3', 1, true), name .. ': ' .. words)
        -- names under the covers stand in rows, whatever is over them: a line, «ПРОЧИТАНО» or nothing
        local lines, n = {}, 0
        for _, t in ipairs((texts(shell))) do if books_of[t.text] and t.size == math.ceil(15.5 * scale) and t.face:find('Sans-Regular', 1, true) then lines[t.y] = (lines[t.y] or 0) + 1 end end
        for _ in pairs(lines) do n = n + 1 end
        check(n == (W > H and 1 or 2), name .. ': the names stand in rows: ' .. n)
        for _ = 1, 3 do shell:_swipe{ direction = 'west' } end
        look('library, a later page', true)
        shell:openLibrary{ shelf = '*', articles = false, sort = 'added', filter = 'complete' }
        check(look('library, finished', true):find('ПРОЧИТАНО', 1, true), name .. ': the mark of a finished book')
        shell:openLibrary{ shelf = '*', articles = false, query = 'Такого нет ни в одной книге на свете' }
        look('library, nothing found', true)
        shell:openLibrary{ shelf = '*', articles = true, query = '' }
        words = look('articles', true)
        check(words:find('40 %', 1, true), name .. ': an article with its place: ' .. words)
        shell:openPage('filter')
        check(look('order and filter'):find('Сначала новые', 1, true), name .. ': the orders')
        shell:closePage()
        shell:bookActions(Books:record('/books/Классика/Преступление.epub'))
        check(look('a book'):find('На Xteink · 70 %', 1, true), name .. ': its place on another device')
        shell:closePages()
        shell:bookActions(Books:record('/books/Длинные/Длинная.epub'))
        look('a book with a long name')
        shell:closePages()
        shell:switchTab('stats')
        words = look('statistics', true)
        check(words:find(with_card and '24 дня' or '12 дней', 1, true) and words:find('книг за год', 1, true), name .. ': ' .. words)
        if with_card then
            shell.stats_scope = 'reader'; shell:refresh()
            look('statistics of this reader', true)
            shell.stats_scope = 'card'
        end
        shell:openPage('card'); look('the library card'); shell:closePage()
        shell:openPage('badges'); look('badges'); shell:closePage()
        shell:switchTab('quotes')
        words = look('quotes', true)
        check(words:find('Цитаты', 1, true) and words:find('мастерская', 1, true), name .. ': ' .. words)
        for _, kind in ipairs{ 'notes', 'marks' } do shell.q.kind, shell.q.starts, shell.q.page = kind, { 1 }, 1; shell:refresh(); look(kind, true) end
        for _, page in ipairs{ 'settings', 'set_reading', 'set_screen', 'set_library', 'set_koreader', 'about', 'site', 'add' } do
            shell:openPage(page)
            look(page)
        end
        shell:closePages()
        shell.shown = false
        K.scheduled = {}
    end
end

-- A page asked for from an open book leads back to it; a section chosen meanwhile does not.
local util, there, read = require('util'), true, nil
util.fileExists = function(p) return there and p == '/books/Классика/Анна.epub' end
local function from_book()
    read = nil
    local shell = Shell:new{ tab = 'settings', back = '/books/Классика/Анна.epub', plugin = {} }
    shell.shown = true
    function shell:openBook(p) read = p end
    return shell
end
local shell = from_book()
check(shell.page.id == 'settings', 'the page is on screen')
shell:openPage('set_screen'); shell:closePage()
check(not read and shell.page.id == 'settings', 'from a page under it: to that page')
shell:closePage()
check(read == '/books/Классика/Анна.epub' and not shell.back, 'and from there to the book')
shell = from_book()
shell:switchTab('library')
shell:openPage('settings'); shell:closePage()
check(not read and shell.tab == 'library' and not shell.page, 'the library was chosen: the library it is')
there = false
shell = from_book()
shell:closePage()
check(not read and shell.tab == 'home' and not shell.page, 'the book is gone: «Главная»')
print('screens: ' .. checks .. ' checks passed')
