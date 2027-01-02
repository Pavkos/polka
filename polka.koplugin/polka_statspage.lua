-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: Статистика.

One screen: three numbers, the last seven days, a few facts and the days of the last months. With
a card it speaks of the whole Polka, the same numbers as on the iPhone and the site, and «Этот
Kindle» is the other side of the switch. Two pages open from it:
  Формуляр  the reader's library card: rank, and every finished book with its «ПРОЧИТАНО» stamp;
  Значки    thirty badges of this reader, one theme per row.
]]

local Dev = require("polka_device")
local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local SpinWidget = require("ui/widget/spinwidget")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local Widget = require("ui/widget/widget")
local logger = require("logger")

local A = require("polka_achievements")
local Art = require("polka_art")
local Books = require("polka_books")
local Stats = require("polka_stats")
local Totals = require("polka_totals")
local UI = require("polka_ui")

local StatsPage = {}

local floor = math.floor

local function thisYear()
    return os.date("%Y")
end

local function goal()
    return tonumber(G_reader_settings:readSetting("polka_goal")) or 24
end

function StatsPage.editGoal(shell)
    UIManager:show(SpinWidget:new{
        title_text = "Цель на " .. thisYear() .. " год",
        info_text = "Сколько книг хотите прочитать за год",
        value = goal(),
        value_min = 1,
        value_max = 365,
        value_step = 1,
        value_hold_step = 10,
        ok_text = "Сохранить",
        cancel_text = "Отмена",
        callback = function(spin)
            G_reader_settings:saveSetting("polka_goal", spin.value)
            -- When it changed here: the card keeps the newest goal of all its devices.
            local previous = tonumber(G_reader_settings:readSetting("polka_goal_t")) or 0
            G_reader_settings:saveSetting("polka_goal_t", math.max(os.time(), previous + 1))
            shell:refresh("ui")
        end,
    })
end

-- Shared pieces ------------------------------------------------------------------

-- Section title on the left, a quiet summary on the right.
local function header(cw, title, summary)
    local left = UI.text{ text = title, family = "sans_bold", size = 14, color = UI.C.text2 }
    local right = summary and UI.text{ text = summary, size = 14, color = UI.C.text2,
                                       max_width = cw - left:getSize().w - UI.px(20) }
    return UI.split(cw, left, right)
end

local function dot(color)
    local d = UI.px(7)
    return UI.canvas(d, d, function(bb, x, y, w) bb:paintCircle(x + floor(w / 2), y + floor(w / 2), floor(w / 2), color) end)
end

-- The week and the month -------------------------------------------------------------

-- «За 30 дней ›»: how the days went, this week by the one before.
local function monthSheet(t)
    local n = #t.days
    local r = Stats.periods(function(age) local d = t.days[n - age]; return d and d.seconds or 0 end)
    local rows = {
        { "Последние 7 дней", UI.duration(r.week) },
        { "Предыдущие 7 дней", UI.duration(r.previous) },
        "-",
        { "Последние 30 дней", UI.duration(r.total) },
        { "Дней с чтением", tostring(r.active) },
        { "В среднем за день чтения", UI.duration(r.average) },
    }
    if t.stats then
        rows[#rows + 1] = "-"
        rows[#rows + 1] = { "Самая длинная серия за год", string.format("%d %s", t.stats.best_streak, UI.plural(t.stats.best_streak, "день", "дня", "дней")) }
        rows[#rows + 1] = { "Страниц в час", string.format("≈\194\160%d", floor(t.stats.pages_per_hour + 0.5)) }
    end
    require("polka_sheet"):new{ title = "7 и 30 дней", rows = rows, small = "День чтения засчитывается с одной минуты.",
        buttons = { { text = "Закрыть" } } }:show()
end

-- Minutes of the last seven days, today the last and black.
local function weekBars(days, cw, chart_h)
    local n, gap = #days, UI.px(16)
    local w = floor((cw - 6 * gap) / 7)
    local top = 1
    for i = math.max(1, n - 6), n do top = math.max(top, days[i].seconds) end
    top = math.max(top, 20 * 60) -- a few minutes do not fill the whole height
    local row = HorizontalGroup:new{ align = "bottom" }
    for age = 6, 0, -1 do
        local d = days[n - age] or { seconds = 0 }
        local today = age == 0
        local h = d.seconds >= 60 and math.max(UI.px(3), floor(chart_h * d.seconds / top + 0.5)) or UI.px(1)
        local y, m, day = tostring(d.date or ""):match("^(%d+)-(%d+)-(%d+)$")
        local wday = y and (os.date("*t", os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(day), hour = 12 }).wday + 5) % 7 + 1
        local family, color = today and "sans_bold" or "sans", today and UI.C.ink or UI.C.text2
        local bar = UI.canvas(w, h, function(bb, x, yy, ww, hh) bb:paintRect(x, yy, ww, hh, today and UI.C.ink or UI.C.mid) end)
        if age < 6 then table.insert(row, UI.hgap(gap)) end
        table.insert(row, VerticalGroup:new{ align = "center",
            UI.text{ text = tostring(floor(d.seconds / 60)), size = 13.5, family = family, color = color }, UI.vgap(UI.px(3)), bar, UI.vgap(UI.px(4)),
            UI.center(w, nil, UI.text{ text = wday and UI.WEEKDAYS[wday] or "", size = 13.5, family = family, color = color }) })
    end
    return row
end

local function heatColor(secs)
    if secs < 60 then return UI.C.tint end
    if secs < 15 * 60 then return UI.C.line end
    if secs < 30 * 60 then return UI.C.mid end
    if secs < 60 * 60 then return UI.C.text2 end
    return UI.C.ink
end

-- The days of the last months, a column for a week (Monday on top), as many weeks as fit the room.
local function calendar(days, cw, room)
    local n = #days
    if n == 0 then return nil end
    local y, m, d = days[n].date:match("^(%d+)-(%d+)-(%d+)$")
    local today = os.time{ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 }
    local row = (os.date("*t", today).wday + 5) % 7 -- of today: 0 is Monday
    local have = math.ceil((n - row - 1) / 7) + 1    -- whole weeks the days cover
    local step = math.min(floor(room / 7), floor(cw / math.min(have, 26)))
    if step < UI.px(8) then return nil end
    local weeks = math.min(have, floor(cw / step))
    local wide = cw / weeks -- the line is filled to its end
    local gap = math.max(1, floor(step * 0.15))
    local first -- the day of the top left corner
    local map = UI.canvas(cw, step * 7 - gap, function(bb, x, yy)
        for w = 1, weeks do
            for r = 0, 6 do
                local i = n - (weeks - w) * 7 - row + r
                if i >= 1 and i <= n then
                    local left = floor((w - 1) * wide)
                    bb:paintRect(x + left, yy + r * step, floor(w * wide) - left - gap, step - gap, heatColor(days[i].seconds))
                end
            end
        end
    end)
    first = days[math.max(1, n - (weeks - 1) * 7 - row)]
    local month = tonumber(first.date:sub(6, 7))
    return map, "с " .. UI.MONTHS_GEN[month]
end

local function noStats(cw)
    local vg = VerticalGroup:new{ align = "left" }
    table.insert(vg, UI.vgap(UI.px(40)))
    table.insert(vg, UI.para{ text = "Здесь появится ваша статистика: минуты за день, серии, год по дням и прочитанные книги.",
                              family = "serif_bold", size = 20, width = cw, align = "center" })
    table.insert(vg, UI.vgap(UI.px(12)))
    table.insert(vg, UI.para{ text = "Она собирается сама — достаточно почитать несколько минут.",
                              size = 16, width = cw, color = UI.C.text2, align = "center" })
    return vg
end

local STAMP_COLOR = UI.C.ink -- the ink texture itself makes it look stamped

local function stampDate(key)
    local y, m, d = tostring(key or ""):match("^(%d%d%d%d)-(%d%d)-(%d%d)")
    if not y then return nil end
    return string.format("%s.%s.%s", d, m, y)
end

-- «4 из 5 дней», «выполнен · 3 недели подряд»: the challenge of the week in a line.
local function challengeText(ch)
    if ch.done then
        return ch.streak > 1 and string.format("выполнен · %d %s подряд", ch.streak, UI.plural(ch.streak, "неделя", "недели", "недель")) or "выполнен"
    end
    if ch.binary then return string.format("осталось %d %s", ch.days_left, UI.plural(ch.days_left, "день", "дня", "дней")) end
    if ch.unit == "time" then return UI.duration(ch.value) .. " из " .. UI.duration(ch.target) end
    local text = string.format("%d из %d", floor(ch.value), floor(ch.target))
    if ch.unit == "pages" then return text .. " стр." end
    return ch.days and text .. " " .. UI.plural(ch.target, "дня", "дней", "дней") or text
end

local function challengeSheet(ch)
    require("polka_sheet"):new{ title = "Вызов недели", body = ch.title .. (ch.hint and "\n" .. ch.hint or ""),
        rows = { { "Сейчас", challengeText(ch) } }, buttons = { { text = "Закрыть" } } }:show()
end

-- Формуляр -------------------------------------------------------------------------

-- "Ч И Т А Т Е Л Ь С К И Й": letters apart, like a printed form.
local function spaced(s)
    local out = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        out[#out + 1] = ch == " " and "   " or ch
    end
    return table.concat(out, "\226\128\137") -- thin space
end

local function vline(h)
    return UI.canvas(math.max(1, UI.px(1)), h, function(bb, x, y, w, hh) bb:paintRect(x, y, w, hh, UI.C.line) end)
end

-- Lays a stamp over its cell without growing the row: real stamps run over the rules.
local Overflow = Widget:extend{ w = 0, h = 0 }

function Overflow:getSize()
    return Geom:new{ w = self.w, h = self.h }
end

function Overflow:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.w, h = self.h }
    local child = self[1]
    local sz = child:getSize()
    child:paintTo(bb, x + floor((self.w - sz.w) / 2), y + floor((self.h - sz.h) / 2))
end

function Overflow:free()
    if self[1] and self[1].free then self[1]:free() end
end

local function rankBlock(model, cw)
    local vg = VerticalGroup:new{ align = "left" }
    local rank, nxt = model.rank, model.next_rank
    local seen = A.cardSeen()
    local promoted = seen ~= nil and A.rankFor(seen).n < rank.n
    local name = UI.text{ text = rank.name, family = "serif_bold", size = 26, max_width = cw - UI.px(150) }
    local line = HorizontalGroup:new{ align = "center", name }
    if promoted then
        table.insert(line, UI.hgap(UI.px(12)))
        table.insert(line, UI.pill(UI.text{ text = "новое звание", size = 12, family = "sans_bold", color = UI.C.paper },
            { background = UI.C.ink, border_color = UI.C.ink, hpad = UI.px(8), vpad = UI.px(2), radius = UI.px(10) }))
    end
    table.insert(vg, line)
    local facts = {}
    if model.since then
        facts[#facts + 1] = "читатель с " .. (A.formatDate(os.date("%Y-%m-%d", model.since), true) or "")
    end
    facts[#facts + 1] = UI.books(model.count)
    if model.total_pages > 0 then facts[#facts + 1] = UI.number(model.total_pages) .. " стр." end
    if model.total_secs >= 3600 then facts[#facts + 1] = UI.number(floor(model.total_secs / 3600)) .. " ч" end
    table.insert(vg, UI.vgap(UI.px(2)))
    table.insert(vg, UI.text{ text = table.concat(facts, " · "), size = 14, color = UI.C.text2, max_width = cw })
    if nxt then
        local left = nxt.n - model.count
        table.insert(vg, UI.vgap(UI.px(10)))
        table.insert(vg, UI.split(cw,
            UI.text{ text = string.format("до звания «%s»", nxt.name), size = 14, color = UI.C.text2, max_width = cw - UI.px(140) },
            UI.text{ text = string.format("ещё %s", UI.books(left)), size = 14, family = "sans_bold", color = UI.C.text2 }))
        table.insert(vg, UI.vgap(UI.px(6)))
        table.insert(vg, UI.bar(cw, UI.px(3), (model.count - model.rank.n) / math.max(1, nxt.n - model.rank.n)))
    end
    return vg
end

local function card(shell, model, cw, H)
    local vg = VerticalGroup:new{ align = "left" }
    local used = 0
    local function add(w)
        table.insert(vg, w)
        used = used + w:getSize().h
    end
    add(UI.vgap(UI.px(10)))
    add(rankBlock(model, cw))
    add(UI.vgap(UI.px(18)))

    -- The card: a ruled form with three columns.
    local border = math.max(1, UI.px(1))
    local inner = cw - 2 * border
    local num_w = UI.px(46)
    local stamp_size = 11
    local probe = Art.stamp({ "ПРОЧИТАНО", "00.00.0000" }, { size = stamp_size, angle = 0, seed = 7 })
    local stamp_w = probe:getSize().w + UI.px(22)
    local text_w = inner - num_w - stamp_w - 2 * border
    local pad = UI.px(10)
    local title_h = UI.text{ text = "Ag", family = "serif", size = 17 }:getSize().h
    local author_h = UI.text{ text = "Ag", size = 13 }:getSize().h
    local row_h = math.max(title_h + author_h + UI.px(12), probe:getSize().h)

    local head_text
    for size = 14, 9, -1 do -- a narrow phone: smaller letters rather than half of the words
        head_text = UI.text{ text = spaced("ЧИТАТЕЛЬСКИЙ ФОРМУЛЯР"), family = "serif_bold", size = size }
        if head_text:getSize().w <= inner - UI.px(8) or size == 9 then break end
        head_text:free()
    end
    local head = UI.center(inner, head_text:getSize().h + UI.px(20), head_text)
    local colhead_h = UI.text{ text = "Ag", size = 11 }:getSize().h + UI.px(8)
    local function colhead(text, w, align)
        local t = UI.text{ text = text, size = 11, family = "sans_bold", color = UI.C.text3, max_width = w - UI.px(8) }
        if align == "left" then return UI.left(w, UI.pad(t, { left = UI.px(10) })) end
        return UI.center(w, colhead_h, t)
    end
    local colheads = HorizontalGroup:new{
        align = "center",
        colhead("№", num_w), vline(colhead_h),
        UI.center(text_w, colhead_h, UI.left(text_w, UI.pad(UI.text{ text = "КНИГА", size = 11, family = "sans_bold", color = UI.C.text3 }, { left = pad }))),
        vline(colhead_h),
        colhead("ОТМЕТКА", stamp_w),
    }
    local fixed = head:getSize().h + colhead_h + 2 * border + UI.px(3) * 2
    local footer_h = UI.px(52)
    local avail = H - used - fixed - footer_h - UI.px(8)
    local per_page = math.max(1, floor(avail / (row_h + border)))
    local total = model.count
    local pages = math.max(1, math.ceil(total / per_page))
    shell.card_pages = pages
    shell.card_page = math.max(1, math.min(shell.card_page or 1, pages))
    local first = (shell.card_page - 1) * per_page + 1
    local unseen = A.cardSeen() and A.unseenStamps(model) or 0

    local body = VerticalGroup:new{ align = "left" }
    table.insert(body, head)
    table.insert(body, UI.hline(inner, UI.C.ink, border))
    table.insert(body, UI.vgap(UI.px(3)))
    table.insert(body, UI.hline(inner, UI.C.ink, border))
    table.insert(body, colheads)
    table.insert(body, UI.hline(inner, UI.C.line, border))

    if total == 0 then
        local msg = UI.para{
            text = "Здесь будут штампы о прочитанных книгах. Книга отмечается прочитанной в конце чтения или долгим нажатием на обложку → «Прочитано».",
            size = 15, color = UI.C.text2, width = text_w - 2 * pad, align = "center",
        }
        local rows_h = math.max(msg:getSize().h + 2 * pad, math.min(per_page, 3) * (row_h + border))
        table.insert(body, HorizontalGroup:new{
            align = "top",
            UI.hgap(num_w), vline(rows_h),
            UI.center(text_w, rows_h, msg),
            vline(rows_h), UI.hgap(stamp_w),
        })
        table.insert(body, UI.hline(inner, UI.C.line, border))
        for _ = 1, per_page - math.ceil(rows_h / (row_h + border)) do
            table.insert(body, HorizontalGroup:new{
                align = "top",
                UI.hgap(num_w), vline(row_h), UI.hgap(text_w), vline(row_h), UI.hgap(stamp_w),
            })
            table.insert(body, UI.hline(inner, UI.C.line, border))
        end
    else
        for i = first, math.min(total, first + per_page - 1) do
            local e = model.finished[i]
            local rec = Books:brief(Books:record(e.path))
            local number = total - i + 1
            local num = UI.text{ text = tostring(number), family = "serif", size = 15, color = UI.C.text2 }
            local num_cell = UI.center(num_w, row_h, num)
            if i <= unseen then
                num_cell = UI.center(num_w, row_h, HorizontalGroup:new{ align = "center", dot(UI.C.ink), UI.hgap(UI.px(4)), num })
            end
            local text = VerticalGroup:new{
                align = "left",
                UI.text{ text = rec.title or rec.name, family = "serif", size = 17, max_width = text_w - 2 * pad },
                UI.text{ text = (rec.authors and rec.authors ~= "") and rec.authors or "—", size = 13, color = UI.C.text2,
                         max_width = text_w - 2 * pad },
            }
            local lines = { "ПРОЧИТАНО" }
            local sd = stampDate(e.date)
            if sd then lines[2] = sd end
            local stamp = Art.stamp(lines, { size = stamp_size, seed = Art.seed(e.path), color = STAMP_COLOR })
            local row = HorizontalGroup:new{
                align = "center",
                num_cell, vline(row_h),
                UI.left(text_w, UI.pad(text, { left = pad })),
                vline(row_h),
                Overflow:new{ w = stamp_w, h = row_h, stamp },
            }
            table.insert(body, UI.tap(row, function() shell:bookActions(Books:info(Books:record(e.path))) end))
            table.insert(body, UI.hline(inner, UI.C.line, border))
        end
        for _ = math.min(total, first + per_page - 1) - first + 2, per_page do
            table.insert(body, HorizontalGroup:new{
                align = "top",
                UI.hgap(num_w), vline(row_h), UI.hgap(text_w), vline(row_h), UI.hgap(stamp_w),
            })
            table.insert(body, UI.hline(inner, UI.C.line, border))
        end
    end
    add(UI.FrameContainer:new{
        bordersize = border, color = UI.C.ink, padding = 0, margin = 0, background = UI.C.paper,
        body,
    })

    -- Pager, pinned to the bottom.
    local spare = H - used - footer_h
    if spare > 0 then add(UI.vgap(spare)) end
    if pages > 1 then
        local arrow = function(text, enabled, cb)
            return UI.tap(UI.center(UI.px(90), footer_h,
                UI.text{ text = text, size = 22, color = enabled and UI.C.ink or UI.C.line }),
                enabled and cb or function() end)
        end
        add(UI.center(cw, footer_h, HorizontalGroup:new{
            align = "center",
            arrow("‹", shell.card_page > 1, function() StatsPage.turn(shell, -1) end),
            UI.center(UI.px(140), footer_h, UI.text{ text = string.format("%d / %d", shell.card_page, pages), size = 15, color = UI.C.text2 }),
            arrow("›", shell.card_page < pages, function() StatsPage.turn(shell, 1) end),
        }))
    end
    return vg
end

function StatsPage.turn(shell, delta)
    local p = (shell.card_page or 1) + delta
    if p < 1 or p > (shell.card_pages or 1) then return true end
    shell.card_page = p
    shell:refresh("ui")
    return true
end

-- Значки ------------------------------------------------------------------------------

local function badgeCell(b, w, units, title_h, sub_h, fresh, size)
    local medal = Art.medallion{ units = units, earned = b.earned, progress = b.progress,
                                 num = b.num, cap = b.cap, icon = b.icon }
    local sub, sub_bold, sub_color
    if b.earned then
        if fresh then
            sub, sub_bold, sub_color = "новый", true, UI.C.ink
        else
            sub, sub_color = A.formatDate(b.date) or "получен", UI.C.text2
        end
    elseif b.num or b.id == "goal" or b.id == "author" or b.id == "shelves" or b.id == "marginalia" then
        local value = b.value
        if b.id == "pages1k" or b.id == "pages10k" then
            sub = string.format("%s из %s", UI.number(value), UI.number(b.target))
        else
            sub = string.format("%d из %d", math.min(value, b.target), b.target)
        end
        sub_color = UI.C.text3
    else
        sub, sub_color = b.hint, UI.C.text3
    end
    return VerticalGroup:new{
        align = "center",
        UI.center(w, medal:getSize().h, medal),
        UI.vgap(UI.px(6)),
        UI.center(w, title_h, UI.text{ text = b.title, size = size, family = b.earned and "sans_bold" or "sans",
                                       color = b.earned and UI.C.ink or UI.C.text2, max_width = w - UI.px(6) }),
        UI.center(w, sub_h, UI.text{ text = sub or "", size = size - 1, family = sub_bold and "sans_bold" or "sans",
                                     color = sub_color, max_width = w - UI.px(6) }),
    }
end

local function badges(shell, model, cw, H)
    local vg = VerticalGroup:new{ align = "left" }
    local used = 0
    local function add(w)
        table.insert(vg, w)
        used = used + w:getSize().h
    end
    add(UI.vgap(UI.px(8)))
    add(header(cw, string.format("Получено %d из %d", model.earned, #model.badges)))
    add(UI.vgap(UI.px(14)))

    -- New badges stay marked until the view is left.
    shell._fresh_badges = shell._fresh_badges or {}
    for _, b in ipairs(model.badges) do
        if b.earned and not b.seen and model.badges_viewed then shell._fresh_badges[b.id] = true end
    end

    local cols = A.ROW * (cw > H and 2 or 1) -- on its side: two themes in a row
    local rows = math.ceil(#model.badges / cols)
    local cell_w = floor(cw / cols)
    local names = {}
    for i, b in ipairs(model.badges) do names[i] = b.title end
    local size = UI.sizeFor(names, "sans_bold", cell_w - UI.px(6), 12, 8)
    local title_h = UI.text{ text = "Ag", size = 12 }:getSize().h
    local sub_h = UI.text{ text = "Ag", size = 11 }:getSize().h
    local row_gap = UI.px(12)
    local text_h = UI.px(6) + title_h + sub_h
    local avail = H - used - UI.px(6)
    local per_row = floor((avail - (rows - 1) * row_gap) / rows)
    local medal_px = math.max(UI.px(36), math.min(per_row - text_h, floor(cell_w * 0.46), UI.px(48)))
    local units = floor(medal_px * 100 / UI.px(100))
    local grid = VerticalGroup:new{ align = "left" }
    for r = 1, rows do
        local row = HorizontalGroup:new{ align = "top" }
        for c = 1, cols do
            local b = model.badges[(r - 1) * cols + c]
            if b then
                table.insert(row, badgeCell(b, cell_w, units, title_h, sub_h, shell._fresh_badges[b.id], size))
            end
        end
        table.insert(grid, row)
        if r < rows then table.insert(grid, UI.vgap(row_gap)) end
    end
    add(grid)
    return vg
end

-- The screen ------------------------------------------------------------------------------

local function modelOf(s)
    local ok, model = pcall(A.compute, s)
    if ok then return model end
    logger.warn("Polka: achievements failed:", model)
end

-- What the card has to say before its first numbers have come.
local function waiting(shell, cw)
    local paired = require("polka_web").configured()
    return VerticalGroup:new{ align = "left", UI.vgap(UI.px(36)),
        UI.para{ text = "Чтение на всех устройствах", family = "serif_bold", size = 24, width = cw }, UI.vgap(UI.px(10)),
        UI.para{ text = "Числа придут при следующей синхронизации и останутся здесь без Wi‑Fi.", size = 17, width = cw, color = UI.C.text2 },
        UI.vgap(UI.px(20)),
        UI.primary(paired and "Синхронизировать" or "Подключить сайт", nil, function()
            if paired then require("polka_web").tap() else require("polka_site").open(shell) end
        end) }
end

function StatsPage.build(shell, W, H)
    local M = shell:margin()
    local cw = W - 2 * M
    local vg, used = VerticalGroup:new{ align = "left" }, 0
    local function add(w)
        table.insert(vg, w)
        used = used + w:getSize().h
    end
    local done = function() return UI.pad(vg, { left = M, right = M }) end
    add(UI.vgap(UI.px(8)))
    local paired = require("polka_web").configured()
    local whole = paired and shell.stats_scope ~= "reader"
    if paired then
        add(UI.segments(cw, { { id = "card", label = "Вся Полка" }, { id = "reader", label = Dev.t("Этот Kindle") } },
            whole and "card" or "reader", function(id)
                if (id == "card") ~= whole then
                    shell.stats_scope = id
                    shell:refresh("ui")
                end
            end))
        add(UI.vgap(UI.px(12)))
    end
    local t
    if whole then t = Totals.card() else t = Totals.ofReader() end
    if not t then
        add(waiting(shell, cw))
        return done()
    end
    if not whole and (not t.stats or (t.stats.total_secs or 0) < 60) then
        add(noStats(cw))
        return done()
    end
    local p = Totals.periods(t.days)
    add(require("polka_home").numbers(shell, cw, t))

    local model = modelOf(t.stats or Stats.compute())
    local ch = model and model.challenge
    local facts = {
        { "За 30 дней", UI.duration(p.month), function() monthSheet(t) end },
        { "Лучший день", p.best >= 60 and UI.duration(p.best) .. " · " .. (A.formatDate(p.best_day) or p.best_day) or "ещё впереди" },
    }
    if ch then facts[#facts + 1] = { "Вызов недели", challengeText(ch), function() challengeSheet(ch) end } end
    facts[#facts + 1] = { "Прочитано в " .. thisYear(), UI.books(t.finished), function() shell:openPage("card") end }
    if model and not whole then
        facts[#facts + 1] = { "Значки", string.format("%d из %d", model.earned, #model.badges), function() shell:openPage("badges") end }
    end
    local list = VerticalGroup:new{ align = "left", UI.hline(cw) }
    for i, f in ipairs(facts) do table.insert(list, UI.factRow(cw, f[1], f[2], f[3], i == #facts)) end

    -- The bars give way first where the screen is low, then the calendar goes.
    local week = UI.h2(cw, "Последние 7 дней", UI.text{ text = UI.duration(p.week), size = 16, family = "sans_bold" })
    local labels = 2 * UI.text{ text = "Ag", size = 13.5 }:getSize().h + UI.px(7)
    local fixed = UI.px(12) + week:getSize().h + UI.px(8) + labels + UI.px(12) + list:getSize().h
    local days_h = UI.px(12) + UI.h2(cw, "Ag"):getSize().h + UI.px(8)
    local room = H - used - fixed
    local bars = math.max(UI.px(36), math.min(UI.px(84), room - days_h - 7 * UI.px(13)))
    add(UI.vgap(UI.px(12)))
    add(week)
    add(UI.vgap(UI.px(8)))
    add(weekBars(t.days, cw, bars))
    add(UI.vgap(UI.px(12)))
    add(list)
    local map, since = calendar(t.days, cw, H - used - days_h - UI.px(6))
    if map then
        add(UI.vgap(UI.px(12)))
        add(UI.h2(cw, "По дням", UI.text{ text = since, size = 15, color = UI.C.text2 }))
        add(UI.vgap(UI.px(8)))
        add(map)
    end
    return done()
end

-- Pages over it (polka_shell) ---------------------------------------------------------------

function StatsPage.pageTitle(shell, id) return id == "badges" and "Значки" or "Формуляр" end

function StatsPage.buildPage(shell, id, W, H)
    local M = shell:margin()
    local cw = W - 2 * M
    local model = modelOf(Stats.compute())
    shell._ach_model = model
    if not model then return UI.pad(noStats(cw), { left = M, right = M }) end
    return UI.pad((id == "badges" and badges or card)(shell, model, cw, H), { left = M, right = M })
end

function StatsPage.swipePage(shell, id, dir)
    if id == "card" then StatsPage.turn(shell, dir == "west" and 1 or -1) end
end

-- What was new on a page is seen once it is left.
function StatsPage.leavePage(shell, id)
    local model = shell._ach_model
    if not model then return end
    if id == "badges" then
        A.markBadgesSeen(model)
        shell._fresh_badges = nil
    else
        A.markCardSeen(model)
    end
end

function StatsPage.leave() end

return StatsPage
