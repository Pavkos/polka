-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: Главная.

What you're reading (big), what you read recently (a row of covers), the
articles still to read and your shelves (the folders of the books directory).
Sized to the screen: shelves take whatever room is left.
]]

local BottomContainer = require("ui/widget/container/bottomcontainer")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local OverlapGroup = require("ui/widget/overlapgroup")
local TopContainer = require("ui/widget/container/topcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")

local Books = require("polka_books")
local Covers = require("polka_covers")
local Pages = require("polka_pages")
local Places = require("polka_places")
local UI = require("polka_ui")

local Home = {}

local function progressLine(rec, remote)
    if remote then return Places.displayLabel(remote) end
    if rec.status == "complete" then
        return "Прочитано"
    end
    if not rec.percent or rec.percent <= 0 then
        return "Ещё не начата"
    end
    local text = UI.percent(rec.percent)
    local left = Books:timeLeft(rec)
    if left then
        text = text .. " · осталось ≈ " .. UI.duration(left)
    end
    return text
end

local function currentCard(shell, rec, cw, max_h, incoming)
    local remote = incoming(rec)
    local cover_w = math.floor(cw * 0.27)
    local cover_h = math.floor(cover_w * 1.5)
    if max_h and cover_h > max_h then
        cover_h = max_h
        cover_w = math.floor(cover_h / 1.5)
    end
    local gap = UI.px(18)
    local tw = cw - cover_w - gap

    local top = VerticalGroup:new{
        align = "left",
        UI.para{ text = rec.title or rec.name, family = "serif_bold", size = 22, width = tw, max_lines = 3, line_height = 0.12 },
        UI.vgap(UI.px(8)),
    }
    if rec.authors and rec.authors ~= "" then
        table.insert(top, UI.text{ text = rec.authors, size = 16, color = UI.C.text2, max_width = tw })
    end

    local button = UI.pill(UI.text{ text = "Читать", family = "sans_bold", size = 16 },
        { border = UI.px(2), border_color = UI.C.ink, hpad = UI.px(26), vpad = UI.px(7), radius = UI.px(8) })
    local bottom = VerticalGroup:new{
        align = "left",
        UI.bar(tw, UI.px(5), remote and remote.percent or rec.percent or 0),
        UI.vgap(UI.px(8)),
        UI.text{ text = progressLine(rec, remote), size = 15, color = UI.C.text2, max_width = tw },
        UI.vgap(UI.px(16)),
        button,
    }
    local right = OverlapGroup:new{
        dimen = Geom:new{ w = tw, h = cover_h },
        TopContainer:new{ dimen = Geom:new{ w = tw, h = cover_h }, top },
        BottomContainer:new{ dimen = Geom:new{ w = tw, h = cover_h }, UI.left(tw, bottom) },
    }
    local row = HorizontalGroup:new{
        align = "top",
        Covers.widget(rec, cover_w, cover_h),
        UI.hgap(gap),
        right,
    }
    return UI.tap(row, function() shell:openBook(rec.path) end, function() shell:bookActions(rec) end)
end

local function emptyCard(shell, cw)
    local group = VerticalGroup:new{
        align = "left",
        UI.para{ text = "Здесь будет книга, которую вы читаете", family = "serif_bold", size = 22, width = cw },
        UI.vgap(UI.px(8)),
        UI.para{ text = "Выберите что-нибудь в библиотеке — Полка запомнит, где вы остановились.",
                 size = 16, color = UI.C.text2, width = cw },
        UI.vgap(UI.px(18)),
        UI.tap(UI.pill(UI.text{ text = "Открыть библиотеку", family = "sans_bold", size = 16 },
            { border = UI.px(2), border_color = UI.C.ink, hpad = UI.px(22), vpad = UI.px(7), radius = UI.px(8) }),
            function() shell:openLibrary{ shelf = "*", articles = false } end),
    }
    return group
end

local function coverRow(shell, recs, cw, n, max_h, incoming)
    local gap = UI.px(16)
    local w = math.floor((cw - (n - 1) * gap) / n)
    local h = math.floor(w * 1.5)
    if max_h and h > max_h then
        h = max_h
    end
    local row = HorizontalGroup:new{ align = "top" }
    local captions, has_shared, shared = {}, false, {}
    local new = Books:newcomer()
    for i, rec in ipairs(recs) do
        shared[i] = incoming(rec)
        captions[i] = shared[i] and Places.displayLabel(shared[i]) or rec == new and "Новая" or nil
        if captions[i] then has_shared = true end
    end
    local origin_h = has_shared and UI.text{ text = "Ag", size = 11 }:getSize().h or 0
    h = h - origin_h
    for i, rec in ipairs(recs) do
        local col = VerticalGroup:new{ align = "center", Covers.widget(rec, w, h), UI.vgap(UI.px(6)) }
        local fw = Covers.fittedWidth(rec, w, h)
        local remote = shared[i]
        if remote then
            table.insert(col, UI.bar(fw, UI.px(3), remote.percent))
        elseif rec.status == "complete" then
            table.insert(col, UI.bar(fw, UI.px(3), 1, UI.C.mid))
        elseif rec.percent and rec.percent > 0 then
            table.insert(col, UI.bar(fw, UI.px(3), rec.percent))
        else
            table.insert(col, UI.vgap(UI.px(3)))
        end
        if has_shared then
            table.insert(col, captions[i] and UI.text{ text = captions[i], size = 11,
                color = UI.C.text2, max_width = w } or UI.vgap(origin_h))
        end
        table.insert(row, UI.tap(col, function() shell:openBook(rec.path) end, function() shell:bookActions(rec) end))
        if i < #recs then table.insert(row, UI.hgap(gap)) end
    end
    return row
end

local function shelfCell(shell, shelf, w, row_h)
    local count = UI.text{ text = tostring(shelf.count), size = 15, color = UI.C.text3 }
    local name = UI.text{ text = shelf.label, size = 17, max_width = w - count:getSize().w - UI.px(18) }
    local line = UI.split(w, name, count, row_h)
    return UI.tap(VerticalGroup:new{ align = "left", line, UI.hline(w) },
        function() shell:openLibrary{ shelf = shelf.name or "", articles = false } end)
end

-- Shelves in two columns, filled top to bottom like a book index.
local function shelfGrid(shell, shelves, cw, row_h, rows)
    local gap = UI.px(28)
    local w = math.floor((cw - gap) / 2)
    local grid = VerticalGroup:new{ align = "left" }
    for r = 1, rows do
        local row = HorizontalGroup:new{ align = "top" }
        local a, b = shelves[r], shelves[r + rows]
        table.insert(row, a and shelfCell(shell, a, w, row_h) or UI.hgap(w))
        table.insert(row, UI.hgap(gap))
        if b then table.insert(row, shelfCell(shell, b, w, row_h)) end
        table.insert(grid, row)
    end
    return grid
end

-- An article: its cover, its name and, under it, where it is from and how far it is read.
local ARTICLE_H = 58

local function articleLine(shell, rec, w, row_h, remote)
    Books:wantMeta(rec)
    local percent = remote and remote.percent or rec.percent
    local about = {}
    if rec.site and rec.site ~= "" then about[1] = rec.site end
    if percent and percent > 0 then about[#about + 1] = UI.percent(percent) end
    local h = row_h - UI.px(10)
    local cover = Pages.cover(rec, math.floor(h * 4 / 3), h)
    local room = w - cover:getSize().w - UI.px(12)
    local text = VerticalGroup:new{ align = "left", UI.text{ text = rec.title or rec.name, size = 17, max_width = room } }
    if #about > 0 then
        table.insert(text, UI.vgap(UI.px(3)))
        table.insert(text, UI.text{ text = table.concat(about, " · "), size = 14, color = UI.C.text2, max_width = room })
    end
    local line = UI.split(w, HorizontalGroup:new{ align = "center", cover, UI.hgap(UI.px(12)), text }, nil, row_h)
    return UI.tap(VerticalGroup:new{ align = "left", line, UI.hline(w) },
        function() shell:openBook(rec.path) end, function() shell:bookActions(rec) end)
end

function Home.build(shell, W, H)
    local incoming = Places.displaySnapshot()
    local M = shell:margin()
    local cw = W - 2 * M
    local vg = VerticalGroup:new{ align = "left" }
    local used = 0
    local function add(w)
        table.insert(vg, w)
        used = used + w:getSize().h
    end

    local unread = Books:unreadArticles(3)
    local gap = UI.px(#unread > 0 and 16 or 24) -- one section more: all a little closer together

    add(UI.vgap(UI.px(16)))
    local cur = Books:current()
    if cur then
        add(UI.sectionHeader(cw, "Продолжить чтение"))
        add(UI.vgap(UI.px(10)))
        add(currentCard(shell, cur, cw, math.floor(H * (#unread > 0 and 0.3 or 0.36)), incoming))
    else
        add(emptyCard(shell, cw))
    end

    local n = cw > UI.px(520) and 5 or 4
    local recent = Books:recent(n, cur and cur.path)
    if #recent > 0 then
        add(UI.vgap(gap))
        add(UI.sectionHeader(cw, "Недавние", "Все", function() shell:openLibrary{ shelf = "*", sort = "recent", articles = false } end))
        add(UI.vgap(UI.px(8)))
        add(coverRow(shell, recent, cw, n, math.floor(H * 0.25), incoming))
    end

    local shelves = Books.shelves or {}
    local row_h = UI.px(40)

    -- Articles to read: as many as leave the shelves two rows of theirs.
    if #unread > 0 then
        local header = UI.sectionHeader(cw, "Статьи", "Все", function() shell:openLibrary{ shelf = "*", articles = true } end)
        local head_h = gap + header:getSize().h + UI.px(2)
        local article_h = UI.px(ARTICLE_H)
        local room = H - used - UI.px(10) - head_h * (#shelves > 0 and 2 or 1)
        local for_shelves = math.min(2, math.ceil(#shelves / 2)) * (row_h + UI.px(1))
        local n = math.min(#unread, math.max(1, math.floor((room - for_shelves) / (article_h + UI.px(1)))))
        if room >= n * (article_h + UI.px(1)) then
            add(UI.vgap(gap))
            add(header)
            add(UI.vgap(UI.px(2)))
            for i = 1, n do add(articleLine(shell, unread[i], cw, article_h, incoming(unread[i]))) end
        end
    end

    if #shelves > 0 then
        add(UI.vgap(gap))
        add(UI.sectionHeader(cw, "Полки", "Все книги", function() shell:openLibrary{ shelf = "*", articles = false } end))
        add(UI.vgap(UI.px(2)))
        local room = H - used - UI.px(10)
        local rows_fit = math.floor(room / (row_h + UI.px(1)))
        local rows_needed = math.ceil(#shelves / 2)
        if rows_fit >= rows_needed then
            add(shelfGrid(shell, shelves, cw, row_h, rows_needed))
        elseif rows_fit > 0 then
            -- Not everything fits: show what does, the last cell leads to the library.
            local visible = {}
            local cells = rows_fit * 2 - 1
            for i = 1, cells do visible[i] = shelves[i] end
            local rest = #shelves - cells
            visible[#visible + 1] = {
                label = string.format("Ещё %d %s", rest, UI.plural(rest, "полка", "полки", "полок")),
                count = "›", name = "*",
            }
            add(shelfGrid(shell, visible, cw, row_h, rows_fit))
        end
    end

    return UI.pad(vg, { left = M, right = M })
end

return Home
