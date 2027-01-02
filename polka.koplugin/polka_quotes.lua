-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: Цитаты — what was marked in every book: quotes, notes, bookmarks.

They come from the books' sidecars, read in the same pass as the finished books
(Books:finishInfo), and from the card: the quotes of its other devices. Newest first; of one
book, in the book's order. A tap shows one quote large, with «Открыть», «Копировать», «QR-код»,
«Удалить»; swipes flip through the list. Deleting edits the book's sidecar the way KOReader's own
annotation tools do (and flags it for KOReader to re-sort).
]]

local Dev = require("polka_device")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local Device = require("device")
local DocSettings = require("docsettings")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local InputDialog = require("ui/widget/inputdialog")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local logger = require("logger")
local util = require("util")

local Books = require("polka_books")
local Tools = require("polka_tools")
local UI = require("polka_ui")

local Shared = require("polka_shared")
local Quotes = {}

local cache = nil -- { gen, list, books }

local function formatDate(datetime)
    local key = tostring(datetime or ""):match("^(%d%d%d%d%-%d%d%-%d%d)")
    return key and require("polka_achievements").formatDate(key) or nil
end

-- Every quote from the reading history: { q, book }, newest first, and the
-- books that have quotes: { path, title, authors, count }.
function Quotes.all()
    local shared = Shared.load()
    if cache and cache.gen == Books.generation and cache.shared == shared then return cache.list, cache.books end
    local list, books, marks = {}, {}, {}
    for _, path in ipairs(Books.hist or {}) do
        local f = Books:finishInfo(path)
        if f.bookmarks and #f.bookmarks > 0 then
            local rec = Books:brief(Books:record(path))
            local book = { path = path, title = rec.title or rec.name, authors = rec.authors, count = #f.bookmarks }
            for _, q in ipairs(f.bookmarks) do marks[#marks + 1] = { q = q, book = book } end
        end
        if f.quotes and #f.quotes > 0 then
            local rec = Books:brief(Books:record(path))
            local book = { path = path, title = rec.title or rec.name, authors = rec.authors, count = #f.quotes }
            books[#books + 1] = book
            for _, q in ipairs(f.quotes) do
                list[#list + 1] = { q = q, book = book }
            end
        end
    end
    Shared.appendQuotes(list, books, shared)
    local function newest(a, b)
        if a.q.datetime ~= b.q.datetime then return a.q.datetime > b.q.datetime end
        if a.book.path ~= b.book.path then return a.book.path < b.book.path end
        return a.q.order < b.q.order
    end
    table.sort(list, newest)
    table.sort(marks, newest)
    table.sort(books, function(a, b) return Books.sortKey(a.title) < Books.sortKey(b.title) end)
    cache = { gen = Books.generation, list = list, books = books, shared = shared, marks = marks }
    return list, books
end

--- What one side of the switch shows: "quotes", the ones with a note ("notes"), or page bookmarks ("marks").
function Quotes.of(kind)
    local all = Quotes.all()
    if kind == "marks" then return cache.marks end
    if kind ~= "notes" then return all end
    local out = {}
    for _, it in ipairs(all) do if UI.plainNote(it.q.note) then out[#out + 1] = it end end
    return out
end

-- The list as filtered now (by book, by words).
local function filtered(st)
    local all = Quotes.of(st.kind)
    local out = {}
    local q = st.query and Books.sortKey(st.query) or nil
    for _, it in ipairs(all) do
        if not st.book or it.book.path == st.book then
            local ok = true
            if q then
                it.key = it.key or Books.sortKey((it.q.text or it.q.chapter or "") .. " " .. (it.q.note or "") .. " " .. (it.book.title or "") .. " " .. (it.book.authors or ""))
                ok = it.key:find(q, 1, true) ~= nil
            end
            if ok then out[#out + 1] = it end
        end
    end
    if st.book then
        table.sort(out, function(a, b) return a.q.order < b.q.order end) -- the book's own order
    end
    return out
end

local function state(shell)
    shell.q = shell.q or { kind = "quotes", starts = { 1 }, page = 1 }
    return shell.q
end

local function reset(shell, changes)
    local st = state(shell)
    for k, v in pairs(changes) do st[k] = v end
    st.starts, st.page = { 1 }, 1
    shell:refresh("ui")
end

-- Actions ---------------------------------------------------------------------

local function copy(it)
    if Device.input and Device.input.setClipboardText then
        Device.input.setClipboardText(it.q.text)
        UIManager:show(Notification:new{ text = "Цитата скопирована" })
    end
end

local function showQR(it)
    local QRMessage = require("ui/widget/qrmessage")
    local text = it.q.text .. "\n\n— " .. (it.book.title or "") .. (it.book.authors and (", " .. it.book.authors) or "")
    local size = math.floor(math.min(Device.screen:getWidth(), Device.screen:getHeight()) * 0.8)
    UIManager:show(QRMessage:new{ text = text, width = size, height = size })
end

local function samePos(a, b)
    if type(a) == "table" and type(b) == "table" then
        return a.page == b.page and a.x == b.x and a.y == b.y
    end
    return tostring(a) == tostring(b)
end

-- A PDF may keep its highlights inside the file too ("Write highlights into
-- PDF"): only KOReader can take those out, from the open book.
local function writtenIntoPDF(path)
    if not path:lower():match("%.pdf$") then return false end
    local ok, ds = pcall(DocSettings.open, DocSettings, path)
    if ok and ds and ds:has("highlight_write_into_pdf") then return ds:isTrue("highlight_write_into_pdf") end
    return G_reader_settings:isTrue("highlight_write_into_pdf")
end

-- Removes the highlight from the book's sidecar (the book is closed while the
-- shell is up), matched by its text, time and both ends. Returns true when
-- it was there and is gone.
function Quotes.delete(it)
    if it.q.shared then return false end
    local removed = false
    local ok, err = pcall(function()
        local ds = DocSettings:open(it.book.path)
        local anns = ds:readSetting("annotations")
        if type(anns) ~= "table" then return end
        for i = #anns, 1, -1 do
            local a = anns[i]
            if type(a) == "table" and a.text == it.q.text and (a.datetime or "") == it.q.datetime
                    and tostring(a.page) == tostring(it.q.page)
                    and samePos(a.pos0, it.q.pos0) and samePos(a.pos1, it.q.pos1) then
                table.remove(anns, i)
                removed = true
                break
            end
        end
        if removed then
            ds:saveSetting("annotations", anns)
            ds:flush()
        end
    end)
    if not ok then logger.warn("Polka: cannot delete quote:", err) end
    Books:invalidate(it.book.path)
    return ok and removed
end

local function openInBook(shell, it)
    if it.q.shared then
        UIManager:show(InfoMessage:new{ text = "" .. Shared.sourceLabel(it.q) .. ". Точное место выделения доступно на исходном устройстве." })
        return
    end
    local plugin = shell.plugin
    if plugin and plugin.openAt then
        plugin.openAt(it.book.path, it.q.page, it.q.pos0)
    else
        shell:openBook(it.book.path)
    end
end

local function confirmDelete(shell, it)
    if it.q.shared then return end
    if writtenIntoPDF(it.book.path) then
        UIManager:show(ConfirmBox:new{
            text = "Эта цитата записана и в сам PDF. Удалить её можно в книге: нажмите на выделение и выберите «Удалить».",
            ok_text = "Открыть в книге",
            cancel_text = "Отмена",
            ok_callback = function() openInBook(shell, it) end,
        })
        return
    end
    UIManager:show(ConfirmBox:new{
        text = "Удалить эту цитату из книги «" .. (it.book.title or "") .. "»?",
        ok_text = "Удалить",
        cancel_text = "Отмена",
        ok_callback = function()
            if not Quotes.delete(it) then
                UIManager:show(InfoMessage:new{ text = "Не получилось удалить цитату. Попробуйте удалить её в книге." })
            end
            local st = state(shell)
            st.starts, st.page = { 1 }, 1
            if st.book then
                -- that book's last quote: back to all books
                local still = false
                for _, x in ipairs((Quotes.all())) do
                    if x.book.path == st.book then still = true break end
                end
                if not still then st.book = false end
            end
            if shell.page and shell.page.id == "quote" then shell:closePage() else shell:refresh("ui") end
        end,
    })
end


local function pickBook(shell)
    local _, books = Quotes.all()
    local st = state(shell)
    local dialog
    local buttons = { {{ text = "Все книги" .. (st.book and "" or "  ✓"), callback = function()
        UIManager:close(dialog)
        reset(shell, { book = false })
    end }} }
    for _, b in ipairs(books) do
        table.insert(buttons, {{
            text = string.format("%s · %d%s", b.title, b.count, st.book == b.path and "  ✓" or ""),
            callback = function()
                UIManager:close(dialog)
                reset(shell, { book = b.path })
            end,
        }})
    end
    dialog = ButtonDialog:new{ title = "Книги с цитатами", title_align = "center", buttons = buttons }
    UIManager:show(dialog)
end

--- The round search button on this section looks in the quotes.
function Quotes.search(shell)
    require("polka_keyboard").ready("ru")
    local st = state(shell)
    local dialog
    dialog = InputDialog:new{
        title = "Поиск в цитатах",
        input = st.query or "",
        input_hint = "Слово из цитаты, заметки или книги",
        buttons = {{
            { text = "Отмена", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Найти", is_enter_default = true, callback = function()
                local q = util.trim(dialog:getInputText() or "")
                UIManager:close(dialog)
                reset(shell, { query = q ~= "" and q or false })
            end },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Drawing -----------------------------------------------------------------------

local KINDS = { { id = "quotes", label = "Цитаты" }, { id = "notes", label = "Заметки" }, { id = "marks", label = "Закладки" } }

-- «Отцы и дети · 28 декабря · Xteink»: where it is from. Of one book: the chapter in place of its name.
local function source(it, by_book)
    local meta = {}
    if by_book then meta[1] = it.q.chapter else meta[1] = it.book.title end
    meta[#meta + 1] = formatDate(it.q.datetime)
    if it.q.shared then meta[#meta + 1] = Shared.deviceName(it.q) end
    return table.concat(meta, " · ")
end

local function actions(shell, it)
    local dialog
    local function item(text, fn)
        return { text = text, callback = function()
            UIManager:close(dialog)
            fn(shell, it)
        end }
    end
    dialog = ButtonDialog:new{
        buttons = {
            { item(it.q.shared and "Об этой цитате" or "Открыть в книге", openInBook) },
            { item("Копировать", function() copy(it) end), item("QR-код", function() showQR(it) end) },
            not it.q.shared and { item("Удалить", confirmDelete) } or nil,
        },
    }
    UIManager:show(dialog)
end

local function card(shell, it, cw, index, st)
    local vg = VerticalGroup:new{ align = "left", UI.vgap(UI.px(15)) }
    local note = UI.plainNote(it.q.note)
    local open
    if it.q.bookmark then
        table.insert(vg, UI.para{ text = it.q.chapter or it.book.title, family = "serif", size = 20, width = cw, max_lines = 2, line_height = 0.2 })
        local about = { it.q.chapter and not st.book and it.book.title or nil }
        if it.q.pageno then about[#about + 1] = "стр. " .. it.q.pageno end
        about[#about + 1] = formatDate(it.q.datetime)
        if note then
            table.insert(vg, UI.vgap(UI.px(4)))
            table.insert(vg, UI.para{ text = note, size = 16, width = cw, max_lines = 2 })
        end
        table.insert(vg, UI.vgap(UI.px(7)))
        table.insert(vg, UI.text{ text = table.concat(about, " · "), size = 15, color = UI.C.text2, max_width = cw })
        open = function() openInBook(shell, it) end
    else
        if st.kind == "notes" then
            table.insert(vg, UI.para{ text = note, size = 18, width = cw, max_lines = 4, line_height = 0.25 })
            table.insert(vg, UI.vgap(UI.px(6)))
            table.insert(vg, UI.para{ text = it.q.text, family = "serif", size = 16, color = UI.C.text2, width = cw, max_lines = 2, line_height = 0.2 })
        else
            table.insert(vg, UI.para{ text = it.q.text, family = "serif", size = 20, width = cw, max_lines = 6, line_height = 0.25 })
            if note then
                table.insert(vg, UI.vgap(UI.px(6)))
                table.insert(vg, UI.para{ text = note, size = 16, width = cw, max_lines = 2 })
            end
        end
        table.insert(vg, UI.vgap(UI.px(7)))
        table.insert(vg, UI.text{ text = source(it, st.book), size = 15, color = UI.C.text2, max_width = cw })
        open = function()
            st.index = index
            shell:openPage("quote")
        end
    end
    table.insert(vg, UI.vgap(UI.px(15)))
    table.insert(vg, UI.hline(cw))
    return UI.tap(vg, open, not it.q.bookmark and function() actions(shell, it) end or nil)
end

-- Nothing here yet: what it is for and how it is made.
local EMPTY = {
    quotes = { "Здесь будут ваши выделения из всех книг.", "В книге задержите палец на слове и протяните до конца фразы, потом нажмите «Выделить»." },
    notes = { "Здесь будут ваши заметки.", "Выделите фразу в книге и нажмите «Заметка»." },
    marks = { "Здесь будут ваши закладки.", "В книге нажмите вверху страницы и выберите «Закладка»." },
}

local function bookLabel(st)
    for _, b in ipairs(st.book and select(2, Quotes.all()) or {}) do
        if b.path == st.book then return b.title end
    end
    return "Все книги"
end

local function listView(shell, W, H)
    local M = shell:margin()
    local cw = W - 2 * M
    local st = state(shell)
    local all, list = Quotes.of(st.kind), filtered(st)
    local vg, used = VerticalGroup:new{ align = "left" }, 0
    local function add(w)
        table.insert(vg, w)
        used = used + w:getSize().h
    end
    add(UI.vgap(UI.px(8)))
    add(UI.segments(cw, KINDS, st.kind, function(id) reset(shell, { kind = id }) end))
    if #all == 0 then
        add(UI.vgap(UI.px(44)))
        add(UI.para{ text = EMPTY[st.kind][1], family = "serif_bold", size = 22, width = cw, align = "center" })
        add(UI.vgap(UI.px(10)))
        add(UI.para{ text = EMPTY[st.kind][2], size = 17, color = UI.C.text2, width = cw, align = "center" })
        return UI.pad(vg, { left = M, right = M })
    end
    local row_h = UI.px(44)
    local room = H - used - row_h - UI.px(6)
    local first = st.starts[st.page] or 1
    local rows, next_i = Tools.fillPage(list, first, room, function(it, i) return card(shell, it, cw, i, st) end)
    st.starts[st.page + 1] = list[next_i] and next_i or nil

    -- which book and what words; the pages on the right
    local right
    if st.page > 1 or list[next_i] then
        local function arrow(name, enabled, delta)
            return UI.tap(UI.center(UI.px(56), row_h, UI.glyph(name, 24, enabled and UI.C.ink or UI.C.line)),
                enabled and function() Quotes.turn(shell, delta) end or function() end)
        end
        right = HorizontalGroup:new{ align = "center", arrow("left", st.page > 1, -1),
            UI.text{ text = string.format("%d–%d из %d", first, next_i - 1, #list), size = 16, family = "sans_bold" }, arrow("right", list[next_i] ~= nil, 1) }
    else
        right = UI.text{ text = tostring(#list), size = 15, color = UI.C.text2 }
    end
    local room_left = cw - right:getSize().w - UI.px(20)
    local left = HorizontalGroup:new{ align = "center" }
    if st.query then
        table.insert(left, UI.tap(UI.pill(HorizontalGroup:new{ align = "center",
            UI.text{ text = "«" .. st.query .. "»", size = 15, max_width = math.max(UI.px(40), room_left - UI.px(60)) }, UI.hgap(UI.px(6)), UI.glyph("close", 16) },
            { hpad = UI.px(12), vpad = UI.px(4), radius = UI.px(16) }), function() reset(shell, { query = false }) end))
    elseif st.kind == "quotes" then
        table.insert(left, UI.tap(UI.pad(HorizontalGroup:new{ align = "center",
            UI.text{ text = bookLabel(st), size = 16, family = "sans_bold", max_width = room_left - UI.px(24) }, UI.hgap(UI.px(3)), UI.glyph("down", 18) },
            { top = UI.px(9), bottom = UI.px(9), right = UI.px(20) }), function() pickBook(shell) end))
    end
    add(UI.vgap(UI.px(4)))
    add(UI.split(cw, left, right, row_h))
    if #list == 0 then
        add(UI.vgap(UI.px(30)))
        add(UI.para{ text = "Ничего не нашлось.", size = 17, color = UI.C.text2, width = cw, align = "center" })
    else
        add(rows)
    end
    return UI.pad(vg, { left = M, right = M })
end

local function actionButton(icon, label, cb, w)
    return UI.tap(UI.center(w, UI.px(70), VerticalGroup:new{ align = "center", UI.glyph(icon, 27), UI.vgap(UI.px(5)),
        UI.text{ text = label, size = 13.5, max_width = w - UI.px(4) } }), cb)
end

-- One quote on a page of its own.
local function oneView(shell, W, H)
    local M = shell:margin()
    local cw = W - 2 * M
    local st = state(shell)
    local list = filtered(st)
    local it = list[st.index or 1]
    if not it then
        UIManager:nextTick(function() if shell.shown and shell.page and shell.page.id == "quote" then shell:closePage() end end)
        return UI.vgap(UI.px(10))
    end
    local vg, used = VerticalGroup:new{ align = "left" }, 0
    local function add(w)
        table.insert(vg, w)
        used = used + w:getSize().h
    end
    -- Bottom first: actions and the position, so the quote gets the rest.
    local col_w = math.floor(cw / (it.q.shared and 3 or 4))
    local buttons = HorizontalGroup:new{
        align = "center",
        actionButton("open", it.q.shared and "Источник" or "Открыть", function() openInBook(shell, it) end, col_w),
        actionButton("copy", "Копировать", function() copy(it) end, col_w),
        actionButton("qr", "QR-код", function() showQR(it) end, col_w),
        not it.q.shared and actionButton("trash", "Удалить", function() confirmDelete(shell, it) end, cw - 3 * col_w) or nil,
    }
    local footer_h = UI.px(52)
    local lines = { it.q.chapter, formatDate(it.q.datetime) }
    if not it.q.chapter then lines = { formatDate(it.q.datetime) } end
    if it.q.shared then lines[#lines + 1] = Shared.deviceName(it.q) end
    local from = VerticalGroup:new{
        align = "left",
        UI.text{ text = (it.book.title or "") .. ((it.book.authors and it.book.authors ~= "") and (", " .. it.book.authors) or ""), size = 16, max_width = cw },
        UI.text{ text = table.concat(lines, " · "), size = 15, color = UI.C.text2, max_width = cw },
    }
    local note
    local note_text = UI.plainNote(it.q.note)
    if note_text then
        note = UI.FrameContainer:new{
            bordersize = 0, padding = UI.px(14), margin = 0, background = UI.C.tint, radius = UI.px(10),
            UI.para{ text = note_text, size = 17, width = cw - 2 * UI.px(14), bgcolor = UI.C.tint, max_lines = 6 },
        }
    end
    local below = from:getSize().h + UI.px(18) + buttons:getSize().h + footer_h + (note and note:getSize().h + UI.px(16) or 0)
    local room = H - used - below - UI.px(16)
    local line_h = math.floor(1.25 * UI.face("serif", 23).size + 0.5)
    local quote = UI.para{ text = it.q.text, family = "serif", size = 23, width = cw, line_height = 0.25,
                           max_lines = math.max(1, math.floor(room / line_h)) } -- shrinks to a short quote
    -- A short quote sits in the middle of the page, like a card.
    local block = VerticalGroup:new{ align = "left", quote }
    if note then
        table.insert(block, UI.vgap(UI.px(16)))
        table.insert(block, note)
    end
    table.insert(block, UI.vgap(UI.px(16)))
    table.insert(block, from)
    local spare = H - used - block:getSize().h - buttons:getSize().h - footer_h - UI.px(2)
    local above = math.max(0, math.floor(spare * 0.4))
    if above > 0 then add(UI.vgap(above)) end
    add(block)
    if spare - above > 0 then add(UI.vgap(spare - above)) end
    add(UI.hline(cw))
    add(buttons)
    add(UI.center(cw, footer_h, UI.pager(st.index or 1, #list, function(delta) Quotes.flip(shell, delta) end) or UI.vgap(1)))
    return UI.pad(vg, { left = M, right = M })
end

function Quotes.build(shell, W, H)
    return listView(shell, W, H)
end

function Quotes.turn(shell, delta)
    local st = state(shell)
    local p = st.page + delta
    if p < 1 or not st.starts[p] then return true end
    st.page = p
    shell:refresh("ui")
    return true
end

function Quotes.flip(shell, delta)
    local st = state(shell)
    local i = (st.index or 1) + delta
    if i < 1 or i > #filtered(st) then return end
    st.index = i
    shell:refresh("ui")
end

function Quotes.swipe(shell, dir)
    return Quotes.turn(shell, dir == "west" and 1 or -1)
end

function Quotes.leave(shell)
    shell.q = nil
end

--- The section opened at the quotes of one book.
function Quotes.ofBook(shell, path)
    shell:switchTab("quotes")
    reset(shell, { kind = "quotes", book = path, query = false })
end

-- The page of one quote (polka_shell) ---------------------------------------------

function Quotes.pageTitle() return "Цитата" end
function Quotes.buildPage(shell, id, W, H) return oneView(shell, W, H) end
function Quotes.swipePage(shell, id, dir) Quotes.flip(shell, dir == "west" and 1 or -1) end

return Quotes
