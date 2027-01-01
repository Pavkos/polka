-- The picture of an article: which one of its file, how it is cut, made in another process, kept and shown.
-- Files are synthetic; the picture is a table that remembers what was done to it.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(ok, label) checks = checks + 1; assert(ok, label) end

local JPEG, PNG = '\255\216\255\224' .. ('j'):rep(7000), '\137PNG\r\n\26\n' .. ('p'):rep(7000)
-- A JPEG header that says how big it is: 1200 x 630, and 9000 x 9000.
local function jpeg(w, h) return '\255\216\255\192\0\17\8' .. string.char(math.floor(h / 256), h % 256, math.floor(w / 256), w % 256) .. ('j'):rep(7000) end
local OPF = '<package><manifest><item id="c" href="images/cover.jpg" media-type="image/jpeg" properties="cover-image"/></manifest></package>'
local BARE = '<package><manifest><item id="i1" href="images/img0001.png" media-type="image/png"/></manifest></package>'
local function book(opf, pictures)
    local list = { { 'META-INF/container.xml', '<rootfile full-path="OEBPS/content.opf"/>' }, { 'OEBPS/content.opf', opf } }
    for _, p in ipairs(pictures) do list[#list + 1] = p end
    return list
end
local archives = {
    ['/a/new.epub'] = book(OPF, { { 'OEBPS/images/img0001.png', PNG }, { 'OEBPS/images/cover.jpg', jpeg(1200, 630) } }),
    ['/a/old.epub'] = book(BARE, { { 'OEBPS/images/icon.png', '\137PNG\r\n\26\n' }, { 'OEBPS/images/img0001.png', PNG }, { 'OEBPS/images/img0002.jpg', JPEG } }),
    ['/a/words.epub'] = book(BARE, {}),
    ['/a/huge.epub'] = book(BARE, { { 'OEBPS/images/img0001.jpg', jpeg(9000, 9000) } }),
}
local Reader = {}
Reader.__index = Reader
function Reader:new() return setmetatable({}, Reader) end
function Reader:open(path) self.list = archives[path]; return self.list ~= nil end
function Reader:iterate()
    local i = 0
    self.entries = {}
    return function()
        i = i + 1
        local e = self.list[i]
        if not e then return end
        local entry = { mode = 'file', path = e[1], size = #e[2] }
        self.entries[e[1]] = entry
        return entry
    end
end
function Reader:extractToMemory(key) for _, e in ipairs(self.list) do if e[1] == key then return e[2] end end end
function Reader:close() end
package.loaded['ffi/archiver'] = { Reader = Reader }

local Picture = require('polka_picture')
check(Picture.ofEpub('/a/new.epub') == jpeg(1200, 630) and Picture.ofEpub('/a/new.epub', true) == jpeg(1200, 630), 'the cover the file names')
check(Picture.ofEpub('/a/old.epub') == nil, 'a book without a cover has none')
check(Picture.ofEpub('/a/old.epub', true) == PNG, 'an article without one: the first picture, not the icon')
check(Picture.ofEpub('/a/words.epub', true) == nil and Picture.ofEpub('/a/none.epub', true) == nil, 'no picture, no file')
check(table.concat({ Picture.jpegSize(jpeg(1200, 630)) }, 'x') == '1200x630', 'the size of a JPEG without decoding it')

-- KOReader, as far as the covers need it.
local disk, made, now = {}, {}, 100
local lfs = {}
function lfs.attributes(path, k)
    local a = disk[path] and { mode = 'file', size = #disk[path], modification = now } or archives[path] and { mode = 'file', size = 9, modification = 1 }
    if k then return a and a[k] end
    return a
end
function lfs.dir()
    local names = {}
    for path in pairs(disk) do names[#names + 1] = path:match('[^/]+$') end
    local i = 0
    return function() i = i + 1; return names[i] end
end
package.loaded['libs/libkoreader-lfs'] = lfs
local function bitmap(w, h)
    local bb = { w = w, h = h }
    function bb:getWidth() return self.w end
    function bb:getHeight() return self.h end
    function bb:getType() return 1 end
    function bb:blitFrom(_, _, _, x, y, cw, ch) self.cut = { x, y, cw, ch } end
    function bb:writePNG(path) disk[path] = 'png'; made[#made + 1] = { w = self.w, h = self.h, cut = self.cut } end
    function bb:free() end
    return bb
end
package.loaded['ffi/blitbuffer'] = { new = bitmap, Color8 = function(n) return n end }
package.loaded['ui/renderimage'] = {
    renderImageData = function(_, data) local w, h = 800, 1200; if data:sub(1, 2) == '\255\216' then w, h = Picture.jpegSize(data) end; return bitmap(w, h) end,
    scaleBlitBuffer = function(_, bb, w, h) local s = bitmap(w, h); s.cut = bb.cut; return s end,
    renderImageFile = function() return bitmap(198, 148) end,
}
local tasks, running = {}, nil
package.loaded['ui/uimanager'] = { scheduleIn = function(_, _, f) tasks[#tasks + 1] = f end, unschedule = function(_, f) for i, t in ipairs(tasks) do if t == f then table.remove(tasks, i) end end end }
local killed = 0
package.loaded['ffi/util'] = { runInSubProcess = function(f) running = f; return 7 end, isSubProcessDone = function() return running == nil end, terminateSubProcess = function() killed = killed + 1; running = nil end }
package.loaded['ffi/sha2'] = { md5 = function(s) return (s:gsub('%W', '_')) end }
package.loaded.datastorage = { getDataDir = function() return '/ko' end }
package.loaded.util = { makePath = function() end }
package.loaded.logger = { warn = function(...) error(table.concat({ ... }, ' ')) end, dbg = function() end }
local io_open, os_rename = io.open, os.rename
io.open = function(path, mode) if mode == 'wb' then disk[path] = ''; return { close = function() end } end; return io_open(path, mode) end
os.rename = function(a, b) if disk[a] then disk[a], disk[b] = nil, disk[a]; return true end; return os_rename(a, b) end
local Books = { cover_cache = {} }
function Books:cacheCover(k, bb) self.cover_cache[k] = bb end
package.loaded.polka_books = Books
local function widget(p) function p:getSize() return { w = p.width or p.w, h = p.height or p.h } end; return p end
for _, n in ipairs{ 'container/centercontainer', 'container/framecontainer', 'imagewidget' } do package.loaded['ui/widget/' .. n] = { new = function(_, p) return widget(p) end } end
package.loaded['ui/geometry'] = { new = function(_, p) return p end }
local said
package.loaded.polka_ui = { C = { line = 1, tint = 2, paper = 3, ink = 4 }, px = function(n) return n end, text = function(p) return widget{ w = #p.text * p.size / 4, h = p.size } end, para = function(p) said = p; return widget{ w = p.width, h = 20 } end }

local Pages = require('polka_pages')
local function rec(path, site) return { path = path, site = site, title = 'Заголовок' } end
local c = Pages.cover(rec('/a/new.epub', 'Хабр'), 200, 150)
check(c.width == 200 and c.height == 150 and said.text == 'Хабр', 'not made yet: the name of the place')
local function size(site, w) Pages.cover(rec('/a/none.epub', site), w, w * 3 / 4); return said.size end
check(size('Хабр', 200) == 20 and size('Электроэнергетика', 100) < 14 and size('Электроэнергетика', 100) * 34 / 4 <= 90, 'a long word is set smaller, not broken')
Pages.wanted = { Pages.wanted[1] }
Pages.cover(rec('/a/old.epub', 'Маяк'), 200, 150); Pages.cover(rec('/a/words.epub', ''), 200, 150); Pages.cover(rec('/a/huge.epub', 'Сайт'), 200, 150)
Pages.cover(rec('/a/new.epub', 'Хабр'), 200, 150)
check(said.text == 'Хабр' and #Pages.wanted == 5 and not running, 'nothing is decoded while the page is drawn')
local updates = 0
local function update() updates = updates + 1; for _, p in ipairs{ 'new', 'old', 'words', 'huge' } do Pages.cover(rec('/a/' .. p .. '.epub', p), 200, 150) end end
Pages.flush(update)
check(running and Pages.pid == 7, 'the work is in another process')
Pages.flush(update)
check(#tasks == 1, 'one at a time')
running(); running = nil
check(#made == 2 and made[1].w == 198 and made[1].h == 148, 'two pictures, one for each file, exactly as big as the frame holds')
check(table.concat(made[1].cut, ',') == '178,0,843,630' and table.concat(made[2].cut, ',') == '0,301,800,598', 'cut from the middle: a wide one at the sides, a tall one above and below: ' .. table.concat(made[1].cut, ',') .. ' ' .. table.concat(made[2].cut, ','))
table.remove(tasks, 1)()
check(updates == 1 and Pages.pid == nil and #tasks == 0, 'the page is drawn again, once')
said = nil
check(Pages.cover(rec('/a/new.epub', 'Хабр'), 200, 150)[1].image and said == nil, 'with the picture')
Pages.cover(rec('/a/words.epub', ''), 200, 150)
check(said.text == 'Заголовок' and #Pages.wanted == 0, 'without a picture and a place: the title, and nobody looks again')
Books.cover_cache = {}
check(Pages.cover(rec('/a/old.epub', 'Маяк'), 200, 150)[1].image and #Pages.wanted == 0, 'the next time it is there at once')
Pages.cover(rec('/a/old.epub', 'Маяк'), 100, 75)
Pages.flush(update)
Pages.stop()
check(killed == 1 and #Pages.wanted == 0 and Pages.pid == nil and #tasks == 1, 'closed: the work stops')
print('article pages: ' .. checks .. ' checks passed')
