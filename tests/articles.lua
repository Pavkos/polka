-- Articles apart from books: the scan, the lists, the home page and the switch in the library.
-- Synthetic files and widgets; nothing is read or written.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(ok, label) checks = checks + 1; assert(ok, label) end

-- A card with books, articles in two folders (one of them KOReader's Instapaper) and a look-alike.
local files = {
    ['/books/root.epub'] = 10, ['/books/Проза/Роман.epub'] = 20, ['/books/Проза/Повесть.epub'] = 30,
    ['/books/Мои статьи/Сборник.epub'] = 40,
    ['/books/Статьи/Старая.epub'] = 50, ['/books/Статьи/Новая.epub'] = 90, ['/books/Статьи/Прочитанная.epub'] = 95,
    ['/books/Статьи/2026/Во вложенной.epub'] = 60, ['/books/Instapaper/Page.html'] = 70,
}
local entries, nodes = {}, { ['/books'] = { mode = 'directory', modification = 1 } }
for path, t in pairs(files) do
    nodes[path] = { mode = 'file', modification = t }
    local parent, name = path:match('^(.*)/([^/]+)$')
    while true do
        entries[parent] = entries[parent] or {}
        entries[parent][name] = true
        if parent == '/books' then break end
        nodes[parent] = nodes[parent] or { mode = 'directory', modification = 1 }
        parent, name = parent:match('^(.*)/([^/]+)$')
    end
end
local lfs = {}
function lfs.attributes(p, k) local a = nodes[p]; if k then return a and a[k] end; return a end
function lfs.dir(p)
    local names = {}
    for n in pairs(entries[p] or {}) do names[#names + 1] = n end
    table.sort(names)
    local i = 0
    return function() i = i + 1; return names[i] end
end
for _, n in ipairs{ 'datastorage', 'device', 'docsettings', 'readhistory', 'ui/renderimage', 'ui/uimanager', 'logger' } do package.loaded[n] = {} end
local sidecars = {} -- path -> { status, percent }; a path looked at is counted
local opened = {}
package.loaded.datastorage = { getSettingsDir = function() return '/settings' end } -- (no statistics there)
package.loaded['ffi/blitbuffer'] = {}
package.loaded['ui/widget/booklist'] = { getBookInfo = function(path)
    opened[path] = (opened[path] or 0) + 1
    local s = sidecars[path]
    return s and { been_opened = true, status = s[1], percent_finished = s[2] } or { been_opened = false }
end }
package.loaded['libs/libkoreader-lfs'] = lfs
package.loaded['document/documentregistry'] = { hasProvider = function() return true end }
package.loaded.util = { stringLower = string.lower, splitFilePathName = function(p) return p:match('^(.*/)([^/]*)$') end }
local settings = { polka_root = '/books' }
G_reader_settings = { readSetting = function(_, k) return settings[k] end, saveSetting = function(_, k, v) settings[k] = v end }
local Books = require('polka_books')
function Books:loadMeta() self.meta = {} end
function Books:loadHistory()
    self.last_read = { ['/books/Статьи/Старая.epub'] = 200, ['/books/Проза/Роман.epub'] = 150, ['/books/Проза/Повесть.epub'] = 140, ['/books/Статьи/Прочитанная.epub'] = 210 }
    self.hist = { '/books/Статьи/Прочитанная.epub', '/books/Статьи/Старая.epub', '/books/Проза/Роман.epub', '/books/Проза/Повесть.epub' }
    self:orderByCard()
end
package.loaded.polka_places = { elsewhere = function() return {} end } -- read elsewhere: tests/card-order.lua
sidecars['/books/Статьи/Прочитанная.epub'] = { 'complete', 1 }
sidecars['/books/Статьи/Старая.epub'] = { 'reading', 0.4 }
sidecars['/books/Проза/Роман.epub'] = { 'reading', 0.3 }
sidecars['/books/Проза/Повесть.epub'] = { 'complete', 1 }
Books:scan()

local function names(list)
    local out = {}
    for _, r in ipairs(list) do out[#out + 1] = r.name:gsub('%.%w+$', '') end
    return table.concat(out, ',')
end
check(#Books.records == 9 and Books.articles == 5, 'every file is there, five of them articles')
local shelves = {}
for _, s in ipairs(Books.shelves) do shelves[#shelves + 1] = s.label .. s.count end
check(table.concat(shelves, ',') == 'Мои статьи1,Проза2,Без полки1', 'the shelves are of books: ' .. table.concat(shelves, ','))
local folders = {}
for _, s in ipairs(Books.article_shelves) do folders[#folders + 1] = s.name .. s.count end
check(table.concat(folders, ',') == 'Instapaper1,Статьи3,Статьи/20261', 'the folders of articles: ' .. table.concat(folders, ','))
check(#Books:list('*', 'title') == 4 and #Books:list(nil, 'title') == 4, 'all books: no articles')
check(#Books:list('Статьи', 'title') == 0, 'nor by the name of their shelf')
check(#Books:list('*', 'title', nil, nil, true) == 5 and #Books:list('Статьи', 'title', nil, nil, true) == 4, 'the articles: all, and a folder with what is in it')
check(not next(opened), 'browsing opens no sidecar')
check(names(Books:list('*', 'added', nil, nil, true)) == 'Новая,Page,Во вложенной,Старая,Прочитанная', 'the newest first, what is read last')
check(names(Books:list('*', 'added')) == 'Сборник,Повесть,Роман,root', 'books by date as before, read or not')
check(names(Books:list('*', 'title', 'нов', nil, true)) == '' and names(Books:list('*', 'title', 'Нов', nil, true)) == 'Новая', 'a search in the section')
check(names(Books:list('*', 'title', nil, 'reading', true)) == 'Старая' and names(Books:list('*', 'title', nil, 'reading')) == 'Роман', 'a filter in the section')

check(Books:current().name == 'Роман.epub', 'the book being read, though two articles were opened later')
check(names(Books:recent(5, Books:current().path)) == 'Повесть', 'the recent books: no articles')
check(names(Books:unreadArticles(3)) == 'Старая,Новая,Page', 'articles to read: opened or saved last, not the read ones')
sidecars['/books/Проза/Роман.epub'] = { 'complete', 1 }
Books:invalidate('/books/Проза/Роман.epub')
check(Books:current().name == 'Роман.epub', 'everything read: the book opened last')
Books.last_read = { ['/books/Статьи/Старая.epub'] = 200 }; Books:orderByCard()
check(Books:current() == nil, 'only articles were opened: no book to go on with')
Books:loadHistory()

for shelf, is in pairs{ ['Статьи'] = true, ['Polka/Статьи'] = true, ['Статьи/2026'] = true, ['Instapaper'] = true, ['instapaper'] = true,
                        ['Мои статьи'] = false, ['Статьи о кино'] = false, ['Проза'] = false, [''] = false } do
    check(Books.isArticleShelf(shelf) == is, 'shelf ' .. shelf)
end
check(Books.isArticleShelf(nil) == false, 'no shelf')
check(Books.isArticlePath('/books/Статьи/x.epub') and Books.isArticlePath('/books/Статьи/2026/deep/x.epub'), 'a file by its path')
check(not Books.isArticlePath('/books/Проза/Статьи.epub') and not Books.isArticlePath('/elsewhere/Статьи/x.epub') and not Books.isArticlePath('/books/x.epub'), 'and not by its name')

local view = { shelf = '*', sort = 'title', articles = false }
local a = Books:libraryList(view)
view.articles = true
check(#a == 4 and #Books:libraryList(view) == 5, 'the other section is another list')

-- The screens, on the real polka_ui (tests/koreader.lua measures it as KOReader does).
local K = dofile('tests/koreader.lua')
K.settings = settings
K.install{ w = 600, h = 800 }
for _, n in ipairs{ 'polka_ui', 'polka_glyphs', 'polka_covers' } do package.loaded[n] = nil end
local covers = {}
local UI = require('polka_ui')
package.loaded.polka_pages = { cover = function(rec, w, h) covers[#covers + 1] = { rec = rec, w = w, h = h }; return UI.canvas(w, h) end }
package.loaded.polka_places = { elsewhere = function() return {} end, displaySnapshot = function() return function() end end, displayLabel = function() return '' end }
package.loaded.polka_totals = { now = function() return { today = 0, streak = 0, finished = 0, goal = 24 } end }
function Books:cover() end
package.loaded.docsettings.findSidecarFile = function() end
local Library, Home = require('polka_library'), require('polka_home')
local asked, book
local shell = { lib = { shelf = '*', sort = 'added', filter = 'all', page = 1, articles = true }, margin = function() return 28 end,
                schedulePrefetch = function() end, openBook = function(_, p) book = p end, bookActions = function() end }
function shell:openLibrary(o) asked = o end
local page
local function draw(what, h)
    page = what.build(shell, 600, h or 660)
    local seen = K.draw(page)
    local bad = K.wrong(seen, 600, h or 660)
    check(not bad, bad)
    return K.words(page)
end
local function has(s, t) return s:find(t, 1, true) ~= nil end

local seen = draw(Library, 900)
check(has(seen, 'Книги · 4') and has(seen, 'Статьи · 5'), 'the switch says how many there are: ' .. seen)
check(has(seen, 'Новая') and has(seen, '40 %') and has(seen, 'ПРОЧИТАНО') and has(seen, '5 статей') and not has(seen, 'Роман'), 'the list of articles: ' .. seen)
check(#covers == 5 and covers[1].w == 116 and covers[1].h == 87, 'each with a cover that lies on its side, a fifth of the line: ' .. covers[1].w)
check(has(seen, 'Сначала новые'), 'the newest first, and the line says so')
K.tap(page, 'Книги · 4')
check(asked and asked.articles == false, 'to the books')
asked = nil; K.tap(page, 'Статьи · 5')
check(asked == nil, 'the open section again: nothing')
K.tap(page, 'Прочитано')
check(asked and asked.filter == 'complete', 'the same four words as for books')
K.tap(page, 'Прочитанная')
check(book == '/books/Статьи/Прочитанная.epub', 'a tap opens the article')
draw(Library, 300)
check(shell.lib.pages > 1, 'more than fits: pages')
shell.lib.query = 'Нов'
seen = draw(Library)
check(has(seen, 'Книги · 0') and has(seen, 'Статьи · 1'), 'a search counts in both sections')
shell.lib.query = nil

shell.lib.articles, shell.lib.sort = false, 'title'
seen = draw(Library)
check(has(seen, 'Роман') and not has(seen, 'Новая') and has(seen, 'Название') and has(seen, '4 книги'), 'the books: ' .. seen)
seen = draw(Home)
check(has(seen, 'Статьи|') and has(seen, 'Старая') and not has(seen, 'Прочитанная'), 'home: an article to read: ' .. seen)
check(has(seen, '0 из 24') and has(seen, 'книг за год'), 'and the three numbers')
K.tap(page, 'Все')
check(asked.articles == true and asked.shelf == '*', '«Все» opens the section')
-- what has just come is named: «Новая» on its cover
nodes['/books/Мои статьи/Сборник.epub'].modification = os.time() - 60
nodes['/books/Мои статьи'].modification = 2
Books:scan()
check(has(draw(Home), 'Новая'), 'a book of today has «Новая» on its cover')
nodes['/books/Мои статьи/Сборник.epub'].modification = 40
nodes['/books/Мои статьи'].modification = 3
Books:scan()

-- No articles on the card: both words stay, so that the page does not change its shape.
for path in pairs(files) do if path:find('/Статьи/', 1, true) or path:find('Instapaper', 1, true) then nodes[path] = nil end end
entries['/books/Статьи'], entries['/books/Instapaper'] = {}, {}
nodes['/books/Статьи'].modification = 2
Books:scan()
check(Books.articles == 0 and has(draw(Library), 'Статьи · 0'), 'no articles')
check(not has(draw(Home), 'Статьи|'), 'nor a place for them at home')
shell.lib.articles = true
seen = draw(Library)
check(has(seen, 'Здесь будут статьи'), 'the last one deleted: a word on how to save')

-- The shell: which section a shelf is in, and each section's own order.
local any = setmetatable({}, { __index = function() return function() end end })
for _, n in ipairs{ 'apps/filemanager/filemanagerutil', 'polka_statspage', 'polka_settingspage', 'polka_tools', 'polka_icons', 'polka_device', 'polka_web',
                    'polka_update', 'polka_site', 'polka_quotes', 'polka_keyboard', 'polka_wifi', 'polka_bookpage', 'polka_filterpage', 'polka_addpage' } do package.loaded[n] = any end
local Shell = require('polka_shell')
local s = setmetatable({ lib = {}, tab = 'home' }, { __index = Shell })
function s:refresh() end
function s:leaveView() end
settings.polka_sort = 'author'
s:librarySection(false)
check(s.lib.articles == false and s.lib.sort == 'author' and s.lib.shelf == '*', 'the books come with their order')
s:openLibrary{ articles = true }
check(s.tab == 'library' and s.lib.articles and s.lib.sort == 'added', 'the articles with theirs')
s:openLibrary{ shelf = 'Проза' }
check(s.lib.articles == false and s.lib.shelf == 'Проза' and s.lib.sort == 'author', 'a shelf of books is among the books')
s:openLibrary{ shelf = 'Статьи/2026' }
check(s.lib.articles == true and s.lib.shelf == 'Статьи/2026', 'a folder of articles among the articles')
s:openLibrary{ query = 'x' }
check(s.lib.articles == true and s.lib.query == 'x' and s.lib.page == 1, 'a search stays where it is')
s:switchTab('library')
check(s.lib.articles == false and s.lib.query == nil, 'the tab again: back to all books')
s:switchTab('articles')
check(s.tab == 'library' and s.lib.articles == true, 'after an article is finished: the articles')
print('articles: ' .. checks .. ' checks passed')
