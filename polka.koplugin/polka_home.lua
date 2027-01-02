-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: Главная.

On a grey band, the book being read (big) and the ones before it; under it, how far it is read
and «Читать»; three numbers, the same as on every device of the card; the articles still to
read. The shelves are in «Библиотека».
]]

local HorizontalGroup = require("ui/widget/horizontalgroup")
local VerticalGroup = require("ui/widget/verticalgroup")

local Books = require("polka_books")
local Covers = require("polka_covers")
local Pages = require("polka_pages")
local Places = require("polka_places")
local Totals = require("polka_totals")
local UI = require("polka_ui")

local Home = {}

-- «31 % · осталось ≈ 5 ч», or what there is to say instead. `remote`: a later place from elsewhere;
-- it moves the place, «Прочитано» stays until a hand takes it off.
function Home.progressLine(rec, remote)
    if remote and rec.status ~= "complete" then return Places.displayLabel(remote) end
    if rec.status == "complete" then
        local day = Books:finishInfo(rec.path).date
        local text = day and require("polka_achievements").formatDate(day)
        return text and "Прочитано · " .. text or "Прочитано"
    end
    if not rec.percent or rec.percent <= 0 then return "Ещё не начата" end
    local text = UI.percent(rec.percent)
    local left = Books:timeLeft(rec)
    return left and text .. " · осталось " .. UI.timeLeft(left) or text
end

-- What stands on the cover, and the part that is read.
local function share(rec, remote)
    if rec.status == "complete" then return UI.percent(1, true), 1 end
    if remote then return UI.percent(remote.percent), remote.percent end
    local p = tonumber(rec.percent) or 0
    return p > 0 and UI.percent(p) or nil, p
end

local function bookTap(shell, rec, widget)
    return UI.tap(widget, function() shell:openBook(rec.path) end, function() shell:bookActions(rec) end)
end

-- The band: one big cover, what has just come («Новая»), and the ones read before.
local function band(shell, W, M, max_h, books, incoming)
    local new = Books:newcomer()
    local cw, gap = W - 2 * M, UI.px(16)
    local small = cw >= UI.px(430) and 3 or 2
    -- the sizes of the drawings: 168 and three of 109 in a line of 544, 136 and two of 99 on a phone
    local big = small == 3 and 168 / 544 or 136 / 354
    local big_w = math.floor(cw * big)
    local small_w = math.floor((cw - big_w - small * gap) / small)
    if big_w * 1.5 > max_h then
        small_w = math.floor(small_w * max_h / (big_w * 1.5))
        big_w = math.floor(max_h / 1.5)
    end
    local big_h, small_h = math.floor(big_w * 1.5), math.floor(small_w * 1.5)
    local row = HorizontalGroup:new{ align = "bottom" }
    for i = 1, math.min(#books, small + 1) do
        local rec = books[i]
        if i > 1 then table.insert(row, UI.hgap(gap)) end
        local label = share(rec, incoming(rec))
        if not label and new and new.path == rec.path then label = "Новая" end
        table.insert(row, bookTap(shell, rec, Covers.badged(rec, i == 1 and big_w or small_w, i == 1 and big_h or small_h, label)))
    end
    return UI.FrameContainer:new{
        bordersize = 0, padding = 0, margin = 0, background = UI.C.tint, width = W,
        padding_left = M, padding_right = M, padding_top = UI.px(18), padding_bottom = UI.px(18), row,
    }
end

-- The name of the book, how far it is read, and «Читать».
local function current(shell, rec, cw, remote)
    local button = UI.primary("Читать", UI.px(150), function() shell:openBook(rec.path) end)
    local w = cw - button:getSize().w - UI.px(14)
    local _, p = share(rec, remote)
    local text = VerticalGroup:new{ align = "left",
        UI.text{ text = rec.title or rec.name, family = "serif_bold", size = 25, max_width = w } }
    if rec.authors and rec.authors ~= "" then
        table.insert(text, UI.text{ text = rec.authors, size = 15, color = UI.C.text2, max_width = w })
    end
    table.insert(text, UI.vgap(UI.px(7)))
    table.insert(text, UI.bar(w, UI.px(5), p))
    table.insert(text, UI.vgap(UI.px(5)))
    table.insert(text, UI.text{ text = Home.progressLine(rec, remote), size = 15, color = UI.C.text2, max_width = w })
    return HorizontalGroup:new{ align = "bottom", bookTap(shell, rec, text), UI.hgap(UI.px(14)), button }
end

local function empty(shell, cw)
    return VerticalGroup:new{
        align = "left",
        UI.para{ text = "Здесь будет книга, которую вы читаете", family = "serif_bold", size = 25, width = cw },
        UI.vgap(UI.px(8)),
        UI.para{ text = "Выберите её в библиотеке. Полка запомнит, где вы остановились.", size = 17, color = UI.C.text2, width = cw },
        UI.vgap(UI.px(16)),
        UI.primary("Открыть библиотеку", nil, function() shell:openLibrary{ shelf = "*", articles = false } end),
    }
end

--- Whether the three numbers on the screen are not the ones they should be by now.
function Home.outdated()
    local s, t = Home.shown, Totals.now()
    return s ~= nil and (s[1] ~= t.today or s[2] ~= t.streak or s[3] ~= t.finished)
end

--- «8 мин сегодня | 27 дней подряд | 1 из 24 книг за год»
function Home.numbers(shell, cw, t)
    return UI.numbers(cw, {
        { UI.duration(t.today), "сегодня" },
        { string.format("%d %s", t.streak, UI.plural(t.streak, "день", "дня", "дней")), "подряд" },
        { string.format("%d из %d", t.finished, t.goal), "книг за год", function() require("polka_statspage").editGoal(shell) end },
    })
end

-- An article: its cover, its name in two lines at most, where it is from and how far it is read.
local function article(shell, rec, cw, remote)
    Books:wantMeta(rec)
    local cover_w = UI.px(88)
    local cover = Pages.cover(rec, cover_w, math.floor(cover_w * 0.75))
    local w = cw - cover_w - UI.px(18)
    local percent, about = remote and remote.percent or rec.percent, {}
    if rec.site and rec.site ~= "" then about[1] = rec.site end
    if percent and percent > 0 then about[#about + 1] = UI.percent(percent) end
    local text = VerticalGroup:new{ align = "left",
        UI.para{ text = rec.title or rec.name, family = "serif_bold", size = 20, width = w, max_lines = 2, line_height = 0.12 } }
    if #about > 0 then table.insert(text, UI.text{ text = table.concat(about, " · "), size = 15, color = UI.C.text2, max_width = w }) end
    return bookTap(shell, rec, UI.pad(HorizontalGroup:new{ align = "top", cover, UI.hgap(UI.px(18)), text }, { top = UI.px(8), bottom = UI.px(8) }))
end

function Home.build(shell, W, H)
    local incoming = Places.displaySnapshot()
    local M = shell:margin()
    local cw = W - 2 * M
    local vg, used = VerticalGroup:new{ align = "left" }, 0
    local function add(w, pad)
        w = pad and UI.pad(w, { left = M, right = M }) or w
        table.insert(vg, w)
        used = used + w:getSize().h
    end
    local cur = Books:current()
    add(UI.vgap(UI.px(8)))
    if cur then
        local books = { cur }
        for _, rec in ipairs(Books:recent(3, cur.path)) do books[#books + 1] = rec end
        add(band(shell, W, M, math.floor(H * 0.42), books, incoming))
        add(UI.vgap(UI.px(14)))
        add(current(shell, cur, cw, incoming(cur)), true)
    else
        add(UI.vgap(UI.px(16)))
        add(empty(shell, cw), true)
        add(UI.vgap(UI.px(16)))
    end
    add(UI.vgap(UI.px(13)))
    local totals = Totals.now()
    Home.shown = { totals.today, totals.streak, totals.finished }
    add(Home.numbers(shell, cw, totals), true)

    -- the articles: as many as there is room for
    local unread = Books:unreadArticles(3)
    if #unread > 0 then
        local head = UI.h2(cw, "Статьи", UI.link("Все", function() shell:openLibrary{ shelf = "*", articles = true } end))
        local first = article(shell, unread[1], cw, incoming(unread[1]))
        if used + UI.px(10) + head:getSize().h + first:getSize().h <= H then
            add(UI.vgap(UI.px(10)))
            add(head, true)
            add(first, true)
            for i = 2, #unread do
                local w = article(shell, unread[i], cw, incoming(unread[i]))
                if used + w:getSize().h + UI.px(1) > H then
                    w:free()
                    break
                end
                add(UI.hline(cw), true)
                add(w, true)
            end
        else
            head:free()
            first:free()
        end
    end
    return vg
end

return Home
