-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: Библиотека.

Two sections. Книги is a grid of covers, all books or a shelf and its
second-level sub-shelves, with shelf chips across the top. Статьи is a list of
the saved pages, each with the picture of its page; the switch between the two is
there once the first article is. A sort switch and page arrows in both; swipe left and right to turn
pages.
]]

local ButtonDialog = require("ui/widget/buttondialog")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")

local Books = require("polka_books")
local Covers = require("polka_covers")
local Pages = require("polka_pages")
local Places = require("polka_places")
local UI = require("polka_ui")

local Library = {}

local ROW_PAD = 14 -- above and below an article, together

local LAYOUTS = {
    [6] = { cols = 3, rows = 2 },
    [9] = { cols = 3, rows = 3 },
    [12] = { cols = 4, rows = 3 },
}

local function chip(text, active, cb)
    local label = UI.text{
        text = text,
        size = 15,
        family = active and "sans_bold" or "sans",
        color = active and UI.C.paper or UI.C.ink,
    }
    return UI.tap(UI.pill(label, {
        background = active and UI.C.ink or UI.C.paper,
        border_color = active and UI.C.ink or UI.C.mid,
        hpad = UI.px(13), vpad = UI.px(5), radius = UI.px(16),
    }), cb)
end

-- More shelves than fit on a sheet of chips: KOReader's list, which scrolls.
local SHEET_SHELVES = 24

local function shelfDialog(shell, parent)
    local articles = shell.lib.articles
    local shelves = articles and Books.article_shelves or parent and Books:childShelves(parent) or Books.shelves or {}
    local whole = articles and "Все статьи" or parent and "Вся полка" or "Все книги"
    if #shelves <= SHEET_SHELVES then
        local items = { {
            text = whole,
            on = shell.lib.shelf == (parent or "*"),
            callback = function() shell:openLibrary{ shelf = parent or "*", query = "" } end,
        } }
        for _, s in ipairs(shelves) do
            local id = s.name or ""
            items[#items + 1] = {
                text = string.format("%s · %d", s.label, s.count),
                on = shell.lib.shelf == id,
                callback = function() shell:openLibrary{ shelf = id, query = "" } end,
            }
        end
        return require("polka_sheet"):new{ title = parent or "Полки", choices = { { items = items } } }:show()
    end
    local dialog
    local buttons = {}
    local function pick(name)
        UIManager:close(dialog)
        shell:openLibrary{ shelf = name, query = "" }
    end
    table.insert(buttons, {{
        text = whole .. (shell.lib.shelf == (parent or "*") and "  ✓" or ""),
        callback = function() pick(parent or "*") end,
    }})
    for _, s in ipairs(shelves) do
        local id = s.name or ""
        table.insert(buttons, {{
            text = string.format("%s · %d%s", s.label, s.count, shell.lib.shelf == id and "  ✓" or ""),
            callback = function() pick(id) end,
        }})
    end
    dialog = ButtonDialog:new{ title = parent or "Полки", title_align = "center", buttons = buttons }
    UIManager:show(dialog)
end

local function sortsOf(shell)
    return shell.lib.articles and Books.ARTICLE_SORTS or Books.SORTS
end

local function sortDialog(shell)
    local filters, sorts = {}, {}
    for _, f in ipairs(Books.FILTERS or {}) do
        filters[#filters + 1] = {
            text = f.label,
            on = (shell.lib.filter or "all") == f.id,
            callback = function() shell:openLibrary{ filter = f.id } end,
        }
    end
    for _, s in ipairs(sortsOf(shell)) do
        sorts[#sorts + 1] = {
            text = s.label,
            on = shell.lib.sort == s.id,
            callback = function()
                G_reader_settings:saveSetting(shell.lib.articles and "polka_sort_articles" or "polka_sort", s.id)
                shell:openLibrary{ sort = s.id }
            end,
        }
    end
    require("polka_sheet"):new{
        title = "Фильтр и сортировка",
        choices = { { label = "Показать", items = filters }, { label = "Порядок", items = sorts } },
    }:show()
end

-- Chips that fit on one line; overflow goes into "Ещё".
local function chipsRow(shell, cw, parent)
    local gap = UI.px(8)
    local articles = shell.lib.articles
    local current = (parent or articles) and shell.lib.shelf or Books.shelfParent(shell.lib.shelf) or shell.lib.shelf
    local items = { { id = parent or "*", label = parent and "Вся полка" or "Все" } }
    local active_item
    for _, s in ipairs(articles and Books.article_shelves or parent and Books:childShelves(parent) or Books.shelves or {}) do
        local it = { id = s.name or "", label = s.label }
        if it.id == current then active_item = it end
        items[#items + 1] = it
    end
    local more = chip("Ещё  ▾", false, function() shelfDialog(shell, parent) end)
    local more_w = more:getSize().w
    local function fit(list)
        local chips, used = {}, 0
        for i, it in ipairs(list) do
            local c = chip(it.label, it.id == current, function() shell:openLibrary{ shelf = it.id, query = "" } end)
            local w = c:getSize().w
            local need = used + (#chips > 0 and gap or 0) + w
            local rest = #list - i
            if need + (rest > 0 and (gap + more_w) or 0) > cw then break end
            chips[#chips + 1] = { chip = c, item = it }
            used = need
        end
        return chips
    end
    -- Natural order; if the active shelf doesn't fit, pull it right after "Все".
    local chips = fit(items)
    if active_item then
        local visible = false
        for _, c in ipairs(chips) do
            if c.item == active_item then visible = true end
        end
        if not visible then
            for i = #items, 2, -1 do
                if items[i] == active_item then table.remove(items, i) end
            end
            table.insert(items, 2, active_item)
            chips = fit(items)
        end
    end
    local row = HorizontalGroup:new{ align = "center" }
    for i, c in ipairs(chips) do
        if i > 1 then table.insert(row, UI.hgap(gap)) end
        table.insert(row, c.chip)
    end
    if #chips < #items then
        if #chips > 0 then table.insert(row, UI.hgap(gap)) end
        table.insert(row, more)
    end
    return row
end

function Library.layout(shell)
    local n = tonumber(G_reader_settings:readSetting("polka_grid")) or 9
    return LAYOUTS[n] or LAYOUTS[9]
end

-- Книги · 17 | Статьи · 7. While something is searched for, how much of it each section has.
local function sections(shell, cw, items)
    local lib = shell.lib
    local other
    if lib.query then
        other = #Books:list("*", "title", lib.query, nil, not lib.articles)
    else
        other = lib.articles and #Books.records - Books.articles or Books.articles
    end
    local here = lib.query and #items or (#Books.records - other)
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

-- Page arrows, at the bottom of the screen.
local function footer(shell, cw, h, pages)
    local arrow = function(text, enabled, cb)
        return UI.tap(UI.center(UI.px(90), h,
            UI.text{ text = text, size = 22, color = enabled and UI.C.ink or UI.C.line }),
            enabled and cb or function() end)
    end
    return UI.center(cw, h, HorizontalGroup:new{
        align = "center",
        arrow("‹", shell.lib.page > 1, function() Library.turn(shell, -1) end),
        UI.tap(UI.center(UI.px(140), h, UI.text{ text = string.format("%d / %d", shell.lib.page, pages), size = 15, color = UI.C.text2 }),
            function() Library.jump(shell) end),
        arrow("›", shell.lib.page < pages, function() Library.turn(shell, 1) end),
    })
end

-- «28 дек», with the year when it is another one.
local function savedOn(t)
    if not t or t <= 0 then return nil end
    local d = os.date("*t", t)
    local text = string.format("%d %s", d.day, UI.MONTHS_SHORT[d.month])
    return d.year == tonumber(os.date("%Y")) and text or text .. " " .. d.year
end

-- An article's name, in two lines at most.
local function articleName(text, w, color)
    return UI.para{ text = text, family = "serif_bold", size = 18, width = w, max_lines = 2, line_height = 0.12, color = color }
end

-- One article: its cover and, beside it, the whole name, where it is from with the day it came, and how
-- far it is read. `h`: the same height for each, two lines of the name.
function Library.articleRow(shell, rec, cw, h, remote)
    Books:info(rec)
    Books:wantMeta(rec)
    local percent = remote and remote.percent or rec.percent
    local done = not remote and rec.status == "complete"
    local cover = Pages.cover(rec, Library.pageSize(cw))
    local gap = UI.px(14)
    local w = cw - cover:getSize().w - gap
    local about = {}
    if rec.site and rec.site ~= "" then about[#about + 1] = rec.site end
    about[#about + 1] = savedOn(rec.mtime)
    local text = VerticalGroup:new{ align = "left", articleName(rec.title or rec.name, w, done and UI.C.text2 or UI.C.ink), UI.vgap(UI.px(3)),
        UI.text{ text = table.concat(about, " · "), size = 14, color = UI.C.text2, max_width = w } }
    if done then
        table.insert(text, UI.vgap(UI.px(3)))
        table.insert(text, UI.text{ text = "Прочитано", size = 14, family = "sans_bold", color = UI.C.text3 })
    elseif remote or (percent and percent > 0) then
        local label = UI.text{ text = remote and Places.displayLabel(remote) or UI.percent(percent), size = 14, family = "sans_bold", max_width = math.floor(w * 0.6) }
        table.insert(text, UI.vgap(UI.px(3)))
        table.insert(text, HorizontalGroup:new{ align = "center",
            UI.bar(math.min(UI.px(160), w - label:getSize().w - UI.px(10)), UI.px(3), percent or 0), UI.hgap(UI.px(10)), label })
    end
    local body = HorizontalGroup:new{ align = "top", cover, UI.hgap(gap), text }
    local above = math.floor(UI.px(ROW_PAD) / 2)
    local row = VerticalGroup:new{ align = "left", UI.vgap(above), body,
        UI.vgap(math.max(0, h - above - body:getSize().h - UI.px(1))), UI.hline(cw) }
    return UI.tap(row, function() shell:openBook(rec.path) end, function() shell:bookActions(rec) end)
end

-- A cover that lies on its side: a fifth of the line.
function Library.pageSize(cw)
    local w = math.floor(cw * 0.2)
    return w, math.floor(w * 3 / 4)
end

function Library.articleHeight(cw)
    local _, page = Library.pageSize(cw)
    local line = UI.text{ text = "Ag", size = 14 }:getSize().h
    return math.max(page, articleName("Ag\nAg", UI.px(100)):getSize().h + 2 * (line + UI.px(3))) + UI.px(ROW_PAD) + UI.px(1)
end

local function articleList(shell, items, cw, room, add)
    if #items == 0 then
        shell.lib.pages = 1
        return add(emptyNote(shell, cw))
    end
    local footer_h = UI.px(52)
    local h = Library.articleHeight(cw)
    local per_page = math.max(1, math.floor((room - footer_h) / h))
    local pages = math.max(1, math.ceil(#items / per_page))
    shell.lib.pages = pages
    shell.lib.page = math.max(1, math.min(shell.lib.page, pages))
    local first = (shell.lib.page - 1) * per_page + 1
    local incoming = Places.displaySnapshot()
    local used = 0
    for i = first, math.min(first + per_page - 1, #items) do
        local row = Library.articleRow(shell, items[i], cw, h, incoming(items[i]))
        add(row)
        used = used + row:getSize().h
    end
    if pages > 1 then
        add(UI.vgap(math.max(0, room - used - footer_h)))
        add(footer(shell, cw, footer_h, pages))
    end
end

function Library.build(shell, W, H)
    local M = shell:margin()
    local cw = W - 2 * M
    local vg = VerticalGroup:new{ align = "left" }
    local used = 0
    local function add(w)
        table.insert(vg, w)
        used = used + w:getSize().h
    end

    local articles = shell.lib.articles
    local items = Books:libraryList(shell.lib)
    add(UI.vgap(UI.px(14)))
    if articles or (Books.articles or 0) > 0 then
        add(sections(shell, cw, items))
        add(UI.vgap(UI.px(12)))
    end
    -- (articles are in one folder as a rule: then there is nothing to choose from)
    if not articles or #Books.article_shelves > 1 then
        add(chipsRow(shell, cw))
        local parent = not articles and Books.shelfParent(shell.lib.shelf)
        if parent and #Books:childShelves(parent) > 0 then
            add(UI.vgap(UI.px(8)))
            add(chipsRow(shell, cw, parent))
        end
        add(UI.vgap(UI.px(12)))
    end

    local sort_label = sortsOf(shell)[1].label
    for _, s in ipairs(sortsOf(shell)) do
        if s.id == shell.lib.sort then sort_label = s.label end
    end
    for _, f in ipairs(Books.FILTERS or {}) do
        if f.id == shell.lib.filter and f.id ~= "all" then sort_label = f.label end
    end
    local sorter = UI.tap(UI.text{ text = sort_label .. "  ▾", size = 15, max_width = math.floor(cw * 0.50), family = "sans_bold", color = UI.C.text2 },
        function() sortDialog(shell) end)
    local right
    if shell.lib.query then
        right = UI.tap(UI.pill(UI.text{ text = "«" .. shell.lib.query .. "»   ✕", size = 14, max_width = math.max(UI.px(30), cw - sorter:getSize().w - UI.px(32)) },
            { hpad = UI.px(10), vpad = UI.px(3), radius = UI.px(12) }),
            function() shell:openLibrary{ query = "" } end)
    else
        right = UI.text{ text = articles and UI.articles(#items) or UI.books(#items), size = 15, color = UI.C.text2 }
    end
    add(UI.split(cw, sorter, right, UI.px(30)))
    if articles then
        add(UI.vgap(UI.px(4)))
        articleList(shell, items, cw, H - used, add)
        return UI.pad(vg, { left = M, right = M })
    end
    add(UI.vgap(UI.px(14)))

    local lay = Library.layout(shell)
    local cols, rows = lay.cols, lay.rows
    local per_page = cols * rows
    local pages = math.max(1, math.ceil(#items / per_page))
    shell.lib.pages = pages
    if shell.lib.page > pages then shell.lib.page = pages end
    if shell.lib.page < 1 then shell.lib.page = 1 end
    local first = (shell.lib.page - 1) * per_page + 1
    local incoming, shared, has_shared = Places.displaySnapshot(), {}, false
    for i = first, math.min(first + per_page - 1, #items) do
        shared[i] = incoming(items[i])
        if shared[i] then has_shared = true end
    end
    local origin_h = has_shared and UI.text{ text = "Ag", size = 11 }:getSize().h or 0
    local gap_x = UI.px(16)
    local gap_y = UI.px(16)
    local footer_h = UI.px(52)
    local cell_w = math.floor((cw - (cols - 1) * gap_x) / cols)
    local title_face_h = UI.text{ text = "Ag", size = 14 }:getSize().h
    local caption_h = UI.px(6) + UI.px(3) + UI.px(5) + title_face_h + origin_h
    local avail = H - used - footer_h
    local cover_h = math.floor((avail - (rows - 1) * gap_y) / rows) - caption_h
    cover_h = math.min(cover_h, math.floor(cell_w * 1.5))
    local cover_w = math.min(cell_w, math.floor(cover_h / 1.5 + 0.5))

    if #items == 0 then
        add(emptyNote(shell, cw))
        return UI.pad(vg, { left = M, right = M })
    end

    local grid = VerticalGroup:new{ align = "left" }
    for r = 1, rows do
        local row = HorizontalGroup:new{ align = "top" }
        for c = 1, cols do
            local idx = first + (r - 1) * cols + (c - 1)
            local rec = items[idx]
            local cell
            if rec then
                Books:info(rec) -- progress only for the books on this page
                local fw = Covers.fittedWidth(rec, cover_w, cover_h)
                local bar
                local remote = shared[idx]
                if remote then
                    bar = UI.bar(fw, UI.px(3), remote.percent)
                elseif rec.status == "complete" then
                    bar = UI.bar(fw, UI.px(3), 1, UI.C.mid)
                elseif rec.percent and rec.percent > 0 then
                    bar = UI.bar(fw, UI.px(3), rec.percent)
                else
                    bar = UI.vgap(UI.px(3))
                end
                cell = VerticalGroup:new{
                    align = "center",
                    UI.center(cell_w, cover_h, Covers.widget(rec, cover_w, cover_h)),
                    UI.vgap(UI.px(6)),
                    bar,
                    UI.vgap(UI.px(5)),
                    UI.text{ text = rec.title or rec.name, size = 14, max_width = math.max(fw + UI.px(40), math.floor(cell_w * 0.9)) },
                }
                if has_shared then
                    table.insert(cell, remote and UI.text{ text = Places.displayLabel(remote), size = 11,
                        color = UI.C.text2, max_width = cell_w } or UI.vgap(origin_h))
                end
                cell = UI.tap(cell, function() shell:openBook(rec.path) end, function() shell:bookActions(rec) end)
            else
                cell = UI.hgap(cell_w)
            end
            table.insert(row, cell)
            if c < cols then table.insert(row, UI.hgap(gap_x)) end
        end
        table.insert(grid, row)
        if r < rows then table.insert(grid, UI.vgap(gap_y)) end
    end
    add(grid)

    -- Warm the next page's covers while this one is being looked at.
    if shell.lib.page < pages then
        local upcoming = {}
        for i = first + per_page, math.min(#items, first + 2 * per_page - 1) do
            upcoming[#upcoming + 1] = items[i]
        end
        local i = 0
        shell:schedulePrefetch(function()
            i = i + 1
            if upcoming[i] then Covers.prefetch(upcoming[i], cover_w, cover_h) end
            return upcoming[i + 1] ~= nil
        end)
    end

    local spare = H - used - footer_h
    if spare > 0 then add(UI.vgap(spare)) end
    add(footer(shell, cw, footer_h, pages))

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
