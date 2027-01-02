-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: О Полке — what this is, what it stands on, where its source lives.

Opened from Настройки («О Полке»). Shows the version, the KOReader it runs
on, the licence (AGPL‑3.0: Polka is free software, as KOReader is), the
address of the source, «Проверить обновления» and «Сообщить об ошибке»
(a QR code of the page for reports, to open on a phone).
]]

local VerticalGroup = require("ui/widget/verticalgroup")

local Icons = require("polka_icons")
local UI = require("polka_ui")

local About = {
    -- Where Polka's source lives on GitHub: "owner/repo". The one place to change it.
    REPO = "Pavkos/polka",
}

function About.sourceUrl()
    return "https://github.com/" .. About.REPO
end

function About.issuesUrl()
    return About.sourceUrl() .. "/issues"
end

local function koreaderVersion()
    local ok, v = pcall(function() return require("version"):getShortVersion() end)
    v = ok and v or require("polka_web").koreader() or ""
    return (tostring(v):gsub("^v", ""):match("^[%d%.]+") or v)
end

local function value(text)
    return function(cw) return UI.text{ text = text, size = 16, color = UI.C.text2, max_width = math.floor(cw * 0.62) } end
end

function About.reportBug()
    local Sheet = require("polka_sheet")
    Sheet:new{
        title = "Сообщить об ошибке",
        body = "Наведите камеру телефона на код — откроется страница для ошибок.",
        qr = About.issuesUrl(),
        small = (About.issuesUrl():gsub("^https://", "")),
        buttons = { { text = "Готово" } },
    }:show()
end

function About.pageTitle()
    return "О Полке"
end

function About.buildPage(shell, id, W, H)
    local Update = require("polka_update")
    local M = shell:margin()
    local cw = W - 2 * M
    local vg = VerticalGroup:new{ align = "left" }
    local used = 0
    local function add(w)
        table.insert(vg, w)
        used = used + w:getSize().h
    end
    -- the sign, the name and what it is
    local head = VerticalGroup:new{
        align = "center",
        Icons.widget("shelf", UI.px(84), { height = UI.px(64), stroke = math.max(2, UI.px(2.8)), plain = true }),
        UI.vgap(UI.px(8)),
        UI.text{ text = "Полка " .. Update.short(Update.current()), family = "serif_bold", size = 38 },
        UI.vgap(UI.px(8)),
        UI.text{ text = "Оболочка для KOReader", size = 16, color = UI.C.text2 },
    }
    local air = W > H and 8 or 24
    add(UI.vgap(UI.px(air)))
    add(UI.center(W, nil, head))
    add(UI.vgap(UI.px(air)))
    add(UI.hline(W))

    local rows = {}
    local function row(o) rows[#rows + 1] = o end
    row{ title = "Основано на KOReader", right = value(koreaderVersion()) }
    row{ title = "Свободная программа", note = "Лицензия AGPL‑3.0", right = false }
    row{ title = "Исходники", note = "github.com/" .. About.REPO, right = false }
    row{ title = "Проверить обновления", note = Update.hint, cb = function()
        Update.checkNow(function()
            if shell.shown and shell.page and shell.page.id == "about" then shell:refresh("ui") end
        end)
    end }
    row{ title = "Сообщить об ошибке", note = "QR-код на страницу для ошибок", cb = About.reportBug }
    local Launcher = require("polka_launcher")
    if Launcher.possible() then
        local installed = Launcher.installed()
        row{ title = "Полка на экране Kindle", note = installed and "Значок «Полка» есть в библиотеке Kindle" or "Значок для запуска из библиотеки Kindle",
            right = UI.pillButton(installed and "Убрать" or "Добавить", function()
                if installed then Launcher.remove() else Launcher.install() end
                shell:refresh("ui")
            end) }
    end
    add(UI.pad(UI.list(cw, rows, H - used), { left = M, right = M }))

    local note = UI.para{ text = "Полка — независимый проект. Не связана с Amazon и командой KOReader.",
                          size = 13.5, color = UI.C.text2, width = cw, align = "center" }
    local spare = H - used - note:getSize().h - UI.px(28)
    if spare >= 0 then
        add(UI.vgap(spare))
        add(UI.pad(note, { left = M, right = M }))
    else
        note:free() -- no room (turned on its side): the rows matter more
    end
    return vg
end

return About
