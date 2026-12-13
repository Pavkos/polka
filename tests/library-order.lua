-- Lua 5.1 host regression test; no reader settings, books or filesystem writes.
package.path = './polka.koplugin/?.lua;' .. package.path
local names = {'datastorage','device','docsettings','document/documentregistry','readhistory','ui/renderimage','ui/uimanager','libs/libkoreader-lfs','logger','ui/widget/booklist'}
for _, name in ipairs(names) do package.loaded[name] = {} end
package.loaded.util = { stringLower = string.lower }
local Books = require('polka_books')
local function book(path, title, time)
    return { path = path, name = path .. '.epub', key_title = string.lower(title), title = title, key_author = '', key_name = path,
             mtime = 100, last_read = time, _info = true }
end
local function paths(items)
    local out = {}; for _, b in ipairs(items) do out[#out + 1] = b.path end; return table.concat(out, ',')
end
local a, b, c = book('a', 'Alpha', 42), book('b', 'Beta', 42), book('c', 'Gamma', 42)
Books.records = {c, b, a}
local view = {shelf = '*', sort = 'title', page = 1}
assert(paths(Books:libraryList(view)) == 'a,b,c')
-- Background cover metadata gives Alpha a title that sorts last.
a.key_title, a.title = 'zulu', 'Zulu'
view.page = 2
assert(paths(Books:libraryList(view)) == 'a,b,c', 'cover arrival must not move a book between pages')
assert(Books:libraryList(view)[1].title == 'Zulu', 'caption metadata can still refresh in place')
view._order = nil -- leaveView / next library visit
assert(paths(Books:libraryList(view)) == 'b,c,a', 'next visit uses the new title')
view.sort = 'author'; Books:libraryList(view)
a.key_author = 'A'
view.sort = 'title'
assert(paths(Books:libraryList(view)) == 'b,c,a', 'changing a sort creates a new order')
view.query = 'Zulu'
assert(paths(Books:libraryList(view)) == 'a', 'search rebuilds its membership')
view.query = nil
Books.records = {b, c} -- a rescan removed a file
assert(paths(Books:libraryList(view)) == 'b,c', 'file rescans invalidate obsolete rows')
-- Enumeration order must not matter for equal recent timestamps.
for _, records in ipairs({{a,b,c}, {c,b,a}, {b,a,c}, {a,c,b}, {b,c,a}, {c,a,b}}) do
    Books.records = records
    assert(paths(Books:list('*','recent')) == 'b,c,a', 'equal recent timestamps need deterministic ties')
end
print('library order: 13 checks passed')
