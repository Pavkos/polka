-- «Прочитано» on small screens: a title of several lines must never leave a text without width
-- (KOReader stops with an error when it is drawn) nor push the buttons off the screen.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(ok, label) checks = checks + 1; assert(ok, label) end

local scale, narrow = 1, nil
local function box(w, h, p) p = p or {}; function p:getSize() return { w = w, h = h } end; function p:free() end; return p end
local function sum(p, key, across)
    local a, b = 0, 0
    for _, c in ipairs(p) do local s = c:getSize(); a = a + s[key]; b = math.max(b, s[across]) end
    return a, b
end
local vertical = { new = function(_, p) function p:getSize() local h, w = sum(p, 'h', 'w'); return { w = w, h = h } end; function p:free() end; return p end }
local horizontal = { new = function(_, p) function p:getSize() local w, h = sum(p, 'w', 'h'); return { w = w, h = h } end; function p:free() end; return p end }
local utf8len = function(s) return #(s:gsub('[\128-\191]', '')) end
local texts
local function text(p)
    if p.max_width and p.max_width <= 0 then narrow = p.text end
    texts[#texts + 1] = p.text
    local size = (p.size or 18) * scale
    return box(math.min(p.max_width or 1e9, utf8len(p.text) * size * 0.55), size * 1.36)
end
local ui = { C = setmetatable({}, { __index = function() return 0 end }) }
function ui.px(n) return math.floor(n * scale + 0.5) end
ui.text = text
function ui.para(p)
    texts[#texts + 1] = p.text
    local size = (p.size or 18) * scale
    local lines = math.min(p.max_lines or 99, math.ceil(utf8len(p.text) * size * 0.58 / p.width))
    return box(p.width, math.floor((1 + (p.line_height or 0.18)) * size + 0.5) * lines)
end
function ui.vgap(h) return box(0, h) end
function ui.hgap(w) return box(w, 0) end
function ui.hline(w, _, h) return box(w, h or 1) end
function ui.left(w, p) return box(w, p:getSize().h, { p }) end
function ui.center(w, h, p) return box(w, h or p:getSize().h, { p }) end
function ui.split(w, l, r, h) return box(w, h or math.max(l:getSize().h, r:getSize().h), { l, r }) end
function ui.pad(p, o) local s = p:getSize(); return box(s.w + (o.left or 0) + (o.right or 0), s.h + (o.top or 0) + (o.bottom or 0), { p }) end
function ui.tap(p) return p end
function ui.statusRow(w) return box(w, ui.px(30)) end
function ui.duration() return '1 ч' end
function ui.percent(p) return math.floor(p * 100) .. ' %' end
function ui.plural(n, one, few, many) return many end
ui.OverlapGroup = { new = function(_, p) return box(p.dimen.w, p.dimen.h, p) end }
ui.FrameContainer = { new = function(_, p) local s = p[1]:getSize(); return box(p.width or s.w, p.height or s.h, p) end }
package.loaded.polka_ui = ui
package.loaded.polka_art = { stamp = function() return { box_h = ui.px(130), getSize = function() return { w = ui.px(320), h = ui.px(130) } end } end, seed = function() return 1 end }
package.loaded.polka_icons = { widget = function(_, s) return box(s, s) end }
package.loaded.polka_covers = {}
package.loaded.polka_marks = { get = function() return {} end }
package.loaded.polka_books = { cover = function() end, finished = function() return {} end, hist = {}, root = '/books', isArticlePath = function() return false end }
for _, n in ipairs{ 'ui/widget/booklist', 'ui/gesturerange', 'ui/uimanager', 'libs/libkoreader-lfs', 'logger', 'util' } do package.loaded[n] = {} end
package.loaded.device = { screen = {} }
package.loaded['ui/geometry'] = { new = function(_, p) return p end }
package.loaded['ui/widget/horizontalgroup'], package.loaded['ui/widget/verticalgroup'] = horizontal, vertical
package.loaded['ui/widget/container/inputcontainer'] = { extend = function(_, p) return p end }
G_reader_settings = { readSetting = function() return 24 end }
local End = require('polka_end').End

local LONG = 'Необыкновенно длинное название книги, которое на небольшом экране занимает не одну и не две строки'
local function draw(w, h, title, next_title)
    texts, narrow = {}, nil
    local e = setmetatable({ dimen = { w = w, h = h }, path = '/books/a.epub', title = title, authors = 'Автор книги', marked = true, book_id = 'x',
        ui = { doc_settings = { readSetting = function() return { modified = '2026-12-31' } end } },
        next = next_title and { path = '/books/b.epub', title = next_title, authors = 'Другой автор', status = 'new' } }, { __index = End })
    e:build()
    return e[1][1]:getSize(), table.concat(texts, '|')
end
for _, s in ipairs{ { 600, 800, 1 }, { 1072, 1448, 1.875 }, { 1236, 1648, 1.875 }, { 758, 1024, 1.325 }, { 800, 600, 1 }, { 1448, 1072, 1.875 } } do
    scale = s[3]
    for _, title in ipairs{ 'Ася', 'Почему мы перечитываем книги', LONG } do
        for _, nxt in ipairs{ false, 'Ася', LONG } do
            local size, seen = draw(s[1], s[2], title, nxt or nil)
            local where = string.format('%dx%d «%s» → %s', s[1], s[2], title:sub(1, 40), tostring(nxt):sub(1, 40))
            check(not narrow, where .. ': a text without width: ' .. tostring(narrow))
            check(size.h <= s[2], where .. ': ' .. size.h .. ' px high')
            check(size.w <= s[1], where .. ': ' .. size.w .. ' px wide')
            check(seen:find(title, 1, true) and seen:find('В библиотеку', 1, true), where .. ': the title and the way out')
        end
    end
end
scale = 1
local _, seen = draw(600, 800, 'Ася', 'Белые ночи')
check(seen:find('Белые ночи', 1, true), 'a short title: what is next is there')
_, seen = draw(600, 800, 'Почему мы перечитываем книги', 'Белые ночи')
check(seen:find('Белые ночи', 1, true), 'two lines: still there')
print('end of a book: ' .. checks .. ' checks passed')
