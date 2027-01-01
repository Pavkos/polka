-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: Библиотека.

Two sections, books and saved pages, and under each the same four words: Все, Читаю, Не начаты,
Прочитано. Books are covers on shelves, articles a list with the picture of each page. The order,
the shelf and the rarer filters are on one page of their own («Недавние ⌄», polka_filterpage).
Swipes left and right, or the arrows, turn the pages.
]]

local HorizontalGroup = require("ui/widget/horizontalgroup")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local Books = require("polka_books")
local Covers = require("polka_covers")
local Pages = require("polka_pages")
local Places = require("polka_places")
local UI = require("polka_ui")

local Library = {}

local ROW_PAD = 11 -- above and below an article, together

-- Covers on a screen that stands; lying on its side it has one row of more.
Library.LAYOUTS = { { n = 6, cols = 3, rows = 2 }, { n = 8, cols = 4, rows = 2 }, { n = 12, cols = 4, rows = 3 } }

function Library.layout()
    local n = tonumber(G_reader_settings:readSetting("polka_grid")) or 6
    local best = Library.LAYOUTS[1]
    for _, l in ipairs(Library.LAYOUTS) do
        if l.n <= n then best = l end -- nine of an older Polka are eight now
    end
    return best
end

function Library.sorts(lib)
    return lib.articles and Books.ARTICLE_SORTS or Books.SORTS
end

-- «Недавние», «Недавние · Классика», «Название · Отложены»: what the list is now.
function Library.orderLabel(lib)
    local sorts = Library.sorts(lib)
    local parts = { sorts[1].label }
    for _, s in ipairs(sorts) do if s.id == lib.sort then parts[1] = s.label end end
    if lib.shelf == "" then parts[2] = "Без полки"
    elseif lib.shelf and lib.shelf ~= "*" then parts[2] = lib.shelf:gsub("^.*/", "") end
    for _, f in ipairs(Books.FILTERS) do
        if f.id == lib.filter and (f.id == "almost" or f.id == "abandoned") then parts[#parts + 1] = f.label end
    end
    return table.concat(parts, " · ")
end

-- Книги · 17 | Статьи · 7. While something is searched for, how much of it each section has.
local function sections(shell, cw, items)
    local lib = shell.lib
    local all = #(Books.records or {})
    local other
    if lib.query then
        other = #Books:list("*", "title", lib.query, nil, not lib.articles)
    else
        other = lib.articles and all - Books.articles or Books.articles
    end
    local here = lib.query and #items or all - other
    local function label(name, articles)
        return string.format("%s · %d", name, lib.articles == articles and here or other)
    end
    return UI.segments(cw, {
        { id = "books", label = label("Книги", false) },
        { id = "articles", label = label("Статьи", true) },
    }, lib.articles and "articles" or "books", function(id)
        local articles = id == "articles"
        if articles ~= lib.articles then shell:openLibrary{ articles = articles } end
    end)
end

local function statuses(shell, cw)
    local chips = {}
    for _, id in ipairs({ "all", "reading", "new", "complete" }) do
        for _, f in ipairs(Books.FILTERS) do
            if f.id == id then
                chips[#chips + 1] = { text = f.label, on = (shell.lib.filter or "all") == id, callback = function() shell:openLibrary{ filter = id } end }
            end
        end
    end
    return UI.chips(chips, cw)
end

-- Nothing to list: why, and what to do about it.
local function emptyNote(shell, cw)
    local lib = shell.lib
    local filtered = lib.filter and lib.filter ~= "all"
    local msg
    if filtered then
        msg = lib.articles and "Нет статей с таким статусом. Нажмите, чтобы убрать фильтр."
            or "Нет книг с таким статусом. Нажмите, чтобы убрать фильтр."
    elseif lib.query then
        msg = "Ничего не нашлось по запросу «" .. lib.query .. "»."
    elseif lib.articles then
        msg = "Здесь будут статьи из интернета. Сохраните страницу в «Полке» на телефоне или на сайте: она придёт при синхронизации."
    elseif Books.records and #Books.records == 0 then
        msg = "В папке " .. (Books.root or "") .. " пока нет книг. Папку можно поменять в настройках."
    else
        msg = "На этой полке пока пусто."
    end
    local note = UI.para{ text = msg, size = 17, color = UI.C.text2, width = cw, align = "center" }
    if filtered then
        note = UI.tap(note, function() shell:openLibrary{ filter = "all" } end)
    end
    return VerticalGroup:new{ align = "left", UI.vgap(UI.px(40)), note }
end

-- «сегодня», «вчера», «29 декабря», and the year when it is another one: when a page was saved.
local function savedOn(t)
    if not t or t <= 0 then return nil end
    local day = UI.day(t)
    return os.date("%Y", t) == os.date("%Y") and day or day .. " " .. os.date("%Y", t)
end

-- An article's name, in two lines at most.
local function articleName(text, w)
    return UI.para{ text = text, family = "serif_bold", size = 20, width = w, max_lines = 2, line_height = 0.1 }
end

local function readMark(size)
    return UI.text{ text = "ПРОЧИТАНО", size = size or 12.5, family = "sans_bold" }
end

-- A cover that lies on its side: a fifth of the line.
function Library.pageSize(cw)
    local w = math.floor(cw * 116 / 544)
    return w, math.floor(w * 3 / 4)
end

-- One article: its cover and, beside it, the name, where it is from with the day it came, and how
-- far it is read. `h`: the same height for each, two lines of the name.
function Library.articleRow(shell, rec, cw, h, remote)
    Books:info(rec)
    Books:wantMeta(rec)
    local percent = remote and remote.percent or rec.percent
    local cover = Pages.cover(rec, Library.pageSize(cw))
    local gap = UI.px(18)
    local w = cw - cover:getSize().w - gap
    local about = {}
    if rec.site and rec.site ~= "" then about[#about + 1] = rec.site end
    about[#about + 1] = savedOn(rec.mtime)
    local text = VerticalGroup:new{ align = "left", articleName(rec.title or rec.name, w),
        UI.text{ text = table.concat(about, " · "), size = 15, color = UI.C.text2, max_width = w } }
    if not remote and rec.status == "complete" then
        table.insert(text, UI.vgap(UI.px(2)))
        table.insert(text, readMark(13))
    elseif percent and percent > 0 then
        table.insert(text, UI.vgap(UI.px(3)))
        table.insert(text, HorizontalGroup:new{ align = "center", UI.bar(math.min(UI.px(200), w - UI.px(60)), UI.px(4), percent), UI.hgap(UI.px(10)),
            UI.text{ text = UI.percent(percent), size = 15, family = "sans_bold", color = UI.C.text2 } })
    end
    local body = HorizontalGroup:new{ align = "top", cover, UI.hgap(gap), text }
    local above = math.floor(UI.px(ROW_PAD) / 2)
    local row = VerticalGroup:new{ align = "left", UI.vgap(above), body,
        UI.vgap(math.max(0, h - above - body:getSize().h - UI.px(1))), UI.hline(cw) }
    return UI.tap(row, function() shell:openBook(rec.path) end, function() shell:bookActions(rec) end)
end

function Library.articleHeight(cw)
    local _, page = Library.pageSize(cw)
    local line = UI.text{ text = "Ag", size = 15 }:getSize().h
    return math.max(page, articleName("Ag\nAg", UI.px(100)):getSize().h + 2 * line + UI.px(3)) + UI.px(ROW_PAD) + UI.px(1)
end

-- A book on the shelf: its cover, how far it is read (or that it is finished), its name.
function Library.cell(shell, rec, w, cover_w, cover_h, remote)
    Books:info(rec) -- progress only for the books on this page
    local fw = Covers.fittedWidth(rec, cover_w, cover_h)
    local percent = remote and remote.percent or rec.percent
    local mark_h = math.max(UI.px(5), readMark():getSize().h)
    local mark
    if not remote and rec.status == "complete" then
        mark = readMark()
    elseif percent and percent > 0 then
        mark = UI.bar(fw, UI.px(4), percent)
    end
    mark = UI.FrameContainer:new{ bordersize = 0, padding = 0, margin = 0, width = w, height = mark_h, mark or UI.vgap(mark_h) }
    local cell = VerticalGroup:new{ align = "left",
        UI.left(w, UI.FrameContainer:new{ bordersize = 0, padding = 0, margin = 0, width = fw, height = cover_h, Covers.widget(rec, fw, cover_h) }),
        UI.vgap(UI.px(5)), mark, UI.vgap(UI.px(2)),
        UI.text{ text = rec.title or rec.name, size = 15.5, max_width = w } }
    return UI.tap(cell, function() shell:openBook(rec.path) end, function() shell:bookActions(rec) end)
end

-- The page to show and how many there are.
local function paged(lib, count, per_page)
    local pages = math.max(1, math.ceil(count / per_page))
    lib.pages = pages
    lib.page = math.max(1, math.min(lib.page or 1, pages))
    return pages, (lib.page - 1) * per_page + 1
end

-- «Недавние ⌄» on the left; the pages, the words searched for or the number of books on the right.
local function orderRow(shell, cw, items, pages)
    local lib = shell.lib
    local right
    if lib.query then
        right = UI.tap(UI.pill(HorizontalGroup:new{ align = "center",
            UI.text{ text = "«" .. lib.query .. "»", size = 15, max_width = math.floor(cw * 0.3) }, UI.hgap(UI.px(6)), UI.glyph("close", 16) },
            { hpad = UI.px(12), vpad = UI.px(4), radius = UI.px(16) }), function() shell:openLibrary{ query = "" } end)
        if pages > 1 then right = HorizontalGroup:new{ align = "center", right, UI.pager(lib.page, pages, function(d) Library.turn(shell, d) end) } end
    else
        right = UI.pager(lib.page, pages, function(d) Library.turn(shell, d) end, function() Library.jump(shell) end)
            or UI.text{ text = lib.articles and UI.articles(#items) or UI.books(#items), size = 15, color = UI.C.text2 }
    end
    local left = UI.tap(UI.pad(HorizontalGroup:new{ align = "center",
        UI.text{ text = Library.orderLabel(lib), size = 16, family = "sans_bold", max_width = cw - right:getSize().w - UI.px(40) },
        UI.hgap(UI.px(3)), UI.glyph("down", 18) }, { top = UI.px(9), bottom = UI.px(9), right = UI.px(20) }), function() shell:openPage("filter") end)
    return UI.split(cw, left, right, UI.px(44))
end

function Library.build(shell, W, H)
    local M = shell:margin()
    local cw = W - 2 * M
    local lib = shell.lib
    local vg, used = VerticalGroup:new{ align = "left" }, 0
    local function add(w)
        table.insert(vg, w)
        used = used + w:getSize().h
    end
    local items = Books:libraryList(lib)
    add(UI.vgap(UI.px(8)))
    add(sections(shell, cw, items))
    add(UI.vgap(UI.px(12)))
    add(statuses(shell, cw))
    add(UI.vgap(UI.px(4)))
    local room = H - used - UI.px(44) - UI.px(4)
    local incoming = Places.displaySnapshot()

    if lib.articles then
        local h = Library.articleHeight(cw)
        local per_page = math.max(1, math.floor(room / h))
        local pages, first = paged(lib, #items, per_page)
        add(orderRow(shell, cw, items, pages))
        if #items == 0 then add(emptyNote(shell, cw)) end
        for i = first, math.min(first + per_page - 1, #items) do
            add(Library.articleRow(shell, items[i], cw, h, incoming(items[i])))
        end
        return UI.pad(vg, { left = M, right = M })
    end

    local lay = Library.layout()
    local cols, rows = lay.cols, lay.rows
    if W > H then cols, rows = cols * 2, math.max(1, rows - 1) end
    local gap_x, gap_y = UI.px(16), UI.px(12)
    local cell_w = math.floor((cw - (cols - 1) * gap_x) / cols)
    local caption_h = UI.px(7) + math.max(UI.px(5), readMark():getSize().h) + UI.text{ text = "Ag", size = 15.5 }:getSize().h
    local cover_h = math.min(math.floor((room - (rows - 1) * gap_y) / rows) - caption_h, math.floor(cell_w * 1.5))
    local cover_w = math.min(cell_w, math.floor(cover_h * 0.85))
    local per_page = cols * rows
    local pages, first = paged(lib, #items, per_page)
    add(orderRow(shell, cw, items, pages))
    if #items == 0 then
        add(emptyNote(shell, cw))
        return UI.pad(vg, { left = M, right = M })
    end
    for r = 1, rows do
        local row = HorizontalGroup:new{ align = "top" }
        for c = 1, cols do
            local rec = items[first + (r - 1) * cols + c - 1]
            if c > 1 then table.insert(row, UI.hgap(gap_x)) end
            table.insert(row, rec and Library.cell(shell, rec, cell_w, cover_w, cover_h, incoming(rec)) or UI.hgap(cell_w))
        end
        if r > 1 then add(UI.vgap(gap_y)) end
        add(row)
    end

    -- Warm the next page's covers while this one is being looked at.
    if lib.page < pages then
        local i = first + per_page - 1
        local last = math.min(#items, first + 2 * per_page - 1)
        shell:schedulePrefetch(function()
            i = i + 1
            if i <= last then Covers.prefetch(items[i], cover_w, cover_h) end
            return i < last
        end)
    end
    return UI.pad(vg, { left = M, right = M })
end

function Library.jump(shell)
    local pages = shell.lib.pages or 1
    if pages < 2 then return end
    local SpinWidget = require("ui/widget/spinwidget")
    UIManager:show(SpinWidget:new{
        title_text = "Перейти на страницу",
        value = shell.lib.page,
        value_min = 1,
        value_max = pages,
        value_step = 1,
        value_hold_step = 5,
        ok_text = "Перейти",
        cancel_text = "Отмена",
        callback = function(spin)
            shell.lib.page = spin.value
            shell:refresh("ui")
        end,
    })
end

function Library.turn(shell, delta)
    local p = shell.lib.page + delta
    if p < 1 or p > (shell.lib.pages or 1) then return true end
    shell.lib.page = p
    shell:refresh("ui")
    return true
end

return Library
