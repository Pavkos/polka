-- What a book looks like before its reader has changed anything, and what stays as the reader left it.
package.path = './polka.koplugin/?.lua;' .. package.path
for _, name in ipairs{ 'ffi/blitbuffer', 'datastorage', 'ui/event', 'ui/geometry', 'ui/widget/textwidget', 'ui/uimanager', 'libs/libkoreader-lfs', 'logger', 'util', 'polka_ui' } do package.loaded[name] = {} end
package.loaded.device = { screen = {} }
local checks = 0
local function check(ok, label) checks = checks + 1; assert(ok, label) end
local global = {}
G_reader_settings = { readSetting = function(_, k) return global[k] end, saveSetting = function(_, k, v) global[k] = v end }
local Reader = require('polka_reader')
local faces = { { name = 'Noto Serif' }, { name = 'Bookerly' } }
local function open(data, rolling)
    local ds = { has = function(_, k) return data[k] ~= nil end, readSetting = function(_, k) return data[k] end, saveSetting = function(_, k, v) data[k] = v end }
    local reader = Reader.new{ ui = { doc_settings = ds, rolling = rolling } }
    function reader:fontChoices() self._fonts = faces return faces end
    reader:applyNewBookDefaults()
    check(reader._fonts == nil, 'the list of fonts is made again when the language of the book is known')
    return data
end
local function page(d)
    return string.format('%s %s %s/%s/%s %s', tostring(d.copt_font_size), tostring(d.copt_line_spacing), tostring(d.copt_h_page_margins and d.copt_h_page_margins[1]),
        tostring(d.copt_t_page_margin), tostring(d.copt_b_page_margin), d.copt_word_spacing and table.concat(d.copt_word_spacing, ',') or 'nil')
end

-- Nothing was ever chosen: a page of a Kindle.
local new = open({}, true)
check(new.font_face == 'Bookerly' and page(new) == 'nil 117 40/40/16 100,90', 'a new book: ' .. page(new))
check(new.copt_h_page_margins[2] == 40 and new.copt_sync_t_b_page_margins == 0, 'both sides alike')
check(new.style_tweaks == nil, 'the fonts a book brings with it stay')
faces = { { name = 'Noto Serif' } }
check(open({}, true).font_face == nil, 'where there is no Bookerly the font is that of KOReader')
faces = { { name = 'Noto Serif' }, { name = 'Bookerly' } }
check(next(open({}, false)) == nil, 'PDF and comics have no such page')

-- What was set in KOReader for every book is not touched.
global = { cre_font = 'Literata', copt_line_spacing = 90, copt_h_page_margins = { 5, 5 }, copt_word_spacing = { 75, 50 } }
new = open({}, true)
check(new.font_face == nil and page(new) == 'nil nil nil/nil/nil nil', "KOReader's own defaults of the reader: " .. page(new))

-- What was chosen in «Aa» goes before both.
global = { polka_text = { font = 'Bookerly', size = 24, spacing = 110, margins = { 25, 20, 20 }, align = 'justify', weight = 0.375 } }
local cached = open({ doc_props = { title = 'Cached title' }, annotations = { { text = 'Keep' } } }, true)
check(cached.font_face == 'Bookerly' and page(cached) == '24 110 25/20/20 100,90' and cached.copt_font_base_weight == 0.375, 'a book known by its title only was not opened yet: ' .. page(cached))
check(cached.style_tweaks.font_family_all_inherit and cached.style_tweaks.text_align_most_justify, 'a font and an alignment that were picked win over those of the book')
check(cached.doc_props.title == 'Cached title' and cached.annotations[1].text == 'Keep', 'title and marks are untouched')

-- «Обычный» and «Обычные» of an older Polka are the ordinary ones of now; the rest of the choices stays.
global = { polka_text = { font = 'Bookerly', size = 22, spacing = 100, margins = { 30, 22, 12 } } }
new = open({}, true)
check(page(new) == '22 117 40/40/16 100,90' and new.font_face == 'Bookerly', 'an ordinary page means what it means now: ' .. page(new))
check(global.polka_text.look == 1 and global.polka_text.spacing == nil and global.polka_text.margins == nil and global.polka_text.size == 22, 'changed once in what is remembered')
global.polka_text.spacing = 100 -- «Плотный» of now
check(page(open({}, true)) == '22 100 40/40/16 100,90', 'and a choice made after that is kept')
global = { polka_text = { spacing = 118, margins = { 55, 32, 16 } } }
check(page(open({}, true)) == 'nil 118 55/32/16 100,90', 'other choices are kept')

-- A book read before: the new page only if its reader changed nothing in it, and once.
global = {}
local function read(spacing, h, t, b, words) return { last_xpointer = '/body/p[7]', font_face = 'Noto Serif', copt_font_size = 22, copt_line_spacing = spacing, copt_h_page_margins = { h, h }, copt_t_page_margin = t, copt_b_page_margin = b, copt_word_spacing = words or { 95, 75 } } end
local old = open(read(100, 10, 15, 15), true)
check(page(old) == '22 117 40/40/16 100,90' and old.polka_look == 1, 'as KOReader had it: ' .. page(old))
check(old.last_xpointer == '/body/p[7]' and old.font_face == 'Noto Serif', 'the place and the font stay')
old.copt_line_spacing, old.copt_h_page_margins, old.copt_t_page_margin, old.copt_b_page_margin = 100, { 10, 10 }, 15, 15
check(page(open(old, true)) == '22 100 10/15/15 100,90', 'what is set after that is the choice of the reader')
check(page(open(read(100, 30, 22, 12), true)) == '22 117 40/40/16 100,90', '«Обычно» of an older Polka')
check(page(open(read(100, 30, 22, 12, { 75, 50 }), true)) == '22 117 40/40/16 75,50', 'narrow spaces that were asked for stay')
for _, own in ipairs{ read(118, 30, 22, 12), read(100, 55, 32, 16), read(85, 12, 12, 8), read(100, 10, 15, 20) } do
    local before = page(own)
    check(page(open(own, true)) == before and own.polka_look == nil, 'the page of its reader: ' .. before)
end
for _, key in ipairs{ 'last_xpointer', 'font_face', 'copt_font_size', 'copt_h_page_margins' } do
    local data, n = open({ [key] = 'saved' }, true), 0
    for _ in pairs(data) do n = n + 1 end
    check(n == 1 and data[key] == 'saved', 'settings of a book stay as they are: ' .. key)
end

-- The parts of a word at the edge of a page.
local told = {}
local doc = { setHyphLeftHyphenMin = function(_, n) told[1] = n end, setHyphRightHyphenMin = function(_, n) told[2] = n end }
local r = Reader.new{ ui = { rolling = {}, document = doc } }
r:onReadSettings()
check(told[1] == nil, "not while Polka's reading is off")
r.active = true
r:onReadSettings()
check(told[1] == 3 and told[2] == 3, 'three letters at least')
r:setWordParts(0)
check(told[1] == 0 and told[2] == 0, 'the language decides again when it is switched off')
global.hyph_left_hyphen_min = 2
r:onReadSettings()
check(told[1] == 0, 'a number set in KOReader is left alone')
print('reader defaults: ' .. checks .. ' checks passed')
