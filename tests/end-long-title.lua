-- «Прочитано» on small screens: a title of several lines must never leave a text without width
-- (KOReader stops with an error when it is drawn) nor push the buttons off the screen.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(ok, label) checks = checks + 1; assert(ok, label) end

local K = dofile('tests/koreader.lua')
K.install{}
for _, n in ipairs{ 'libs/libkoreader-lfs', 'util', 'datastorage', 'docsettings' } do package.loaded[n] = {} end
package.loaded['ui/widget/booklist'] = {}
package.loaded.polka_covers, package.loaded.polka_art = {}, K.art()
local marks = {}
package.loaded.polka_marks = { get = function() return marks end, rate = function(_, n) marks.rating = n end, write = function(_, s) marks.line = s end }
package.loaded.polka_books = { cover = function() end, finished = function() return {} end, hist = {}, root = '/books', isArticlePath = function() return false end, timeLeft = function() end }
package.loaded.polka_places = { displayLabel = function() return '' end }
package.loaded.polka_totals, package.loaded.polka_pages = {}, {}
package.loaded.polka_achievements = { formatDate = function(key, year) return year and '31 декабря 2026' or '31 декабря' end }
local End = require('polka_end').End

local LONG = 'Необыкновенно длинное название книги, которое на небольшом экране занимает не одну и не две строки'
local function open(w, h, scale, title, next_title, marked)
    K.install{ w = w, h = h, scale = scale }
    local e = setmetatable({ dimen = { w = w, h = h }, path = '/books/a.epub', title = title, authors = 'Автор книги', marked = marked ~= false, book_id = 'x',
        secs = 4 * 3600 + 720, first = os.time() - 20 * 86400,
        ui = { doc_settings = { readSetting = function() return { modified = '2026-12-31' } end } },
        next = next_title and { path = '/books/b.epub', title = next_title, authors = 'Другой автор', status = 'new' } }, { __index = End })
    e:build()
    return e[1]
end
for _, s in ipairs{ { 600, 800, 1 }, { 1072, 1448, 1.79 }, { 1236, 1648, 2.06 }, { 1264, 1680, 2.1 }, { 758, 1024, 1.26 }, { 1404, 1872, 1.6 }, { 1080, 2280, 2.6 },
                     { 800, 600, 1 }, { 1448, 1072, 1.79 } } do
    for _, title in ipairs{ 'Ася', 'Почему мы перечитываем книги', LONG } do
        for _, nxt in ipairs{ false, 'Ася', LONG } do
            marks = nxt and { rating = 4, line = 'Длинная строчка о книге, которую хочется вспомнить через год, вся целиком' } or {}
            local page = open(s[1], s[2], s[3], title, nxt or nil)
            local where = string.format('%dx%d «%s» → %s: ', s[1], s[2], title:sub(1, 40), tostring(nxt):sub(1, 40))
            local seen = K.draw(page)
            local bad = K.wrong(seen, s[1], s[2])
            check(not bad, where .. tostring(bad))
            local words = K.words(page)
            check(words:find(title, 1, true) and words:find('Снять отметку', 1, true), where .. 'the title and the way to take the mark off: ' .. words)
            check(words:find('с начала', 1, true) and words:find('за год', 1, true), where .. 'the numbers')
        end
    end
end
marks = {}
local page = open(600, 800, 1, 'Ася', 'Белые ночи')
local words = K.words(page)
check(words:find('Дальше|Бн|Белые ночи|Ещё не начата|Читать', 1, true), 'what is next, with its button: ' .. words)
check(words:find('ПРОЧИТАНО|31 декабря 2026|Ася', 1, true), 'the stamp with its day, and the book under it')
check(words:find('Ваша оценка', 1, true) and words:find('Строчка себе на потом', 1, true), 'the rating and the line to oneself')
words = K.words(open(600, 800, 1, 'Почему мы перечитываем книги', 'Белые ночи'))
check(words:find('Белые ночи', 1, true), 'two lines: still there')
words = K.words(open(600, 800, 1, 'Ася', nil, false))
check(words:find('Отметить прочитанной', 1, true) and not words:find('Дальше', 1, true), 'the mark taken off: a way to put it back')
print('end of a book: ' .. checks .. ' checks passed')
