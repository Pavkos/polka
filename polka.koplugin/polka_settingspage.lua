-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: Настройки.

The reader's card with «Синхронизировать» on top, and under it six lines: how Polka reads, the
screen, the library, Wi‑Fi, KOReader and Polka itself. Each opens a short page with the few
settings people change, in plain Russian. Everything else of KOReader is under «Все настройки».
]]

local Device = require("device")
local Event = require("ui/event")
local NetworkMgr = require("ui/network/manager")
local UIManager = require("ui/uimanager")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local VerticalGroup = require("ui/widget/verticalgroup")
local filemanagerutil = require("apps/filemanager/filemanagerutil")

local Books = require("polka_books")
local Dev = require("polka_device")
local UI = require("polka_ui")

local SettingsPage = {}

local SLEEP_SCREENS = {
    { id = "cover", label = "Обложка книги" },
    { id = "readingprogress", label = "Прогресс чтения" },
    { id = "bookstatus", label = "Карточка книги" },
    { id = "random_image", label = "Картинка из папки" },
    { id = "disable", label = "Оставить экран как есть" },
}
-- Polka's own sleep screen: not one of KOReader's types, kept in its own setting.
local SLEEP_QUOTE = "polka_quote"


-- KOReader's full refresh rate; -1 is its "Every chapter" (what a Kindle does).
local REFRESH = {
    { n = -1, label = "На новой главе" },
    { n = 1, label = "Каждую страницу" },
    { n = 6, label = "Каждые 6 страниц" },
    { n = 12, label = "Каждые 12 страниц" },
    { n = 20, label = "Каждые 20 страниц" },
    { n = 0, label = "Никогда" },
}

local GRID = { { n = 6, label = "6, крупно" }, { n = 8, label = "8" }, { n = 12, label = "12, плотно" } }

local function choose(title, options, current, on_pick)
    local items = {}
    for _, o in ipairs(options) do
        items[#items + 1] = { text = o.label, on = o.value == current, callback = function() on_pick(o.value) end }
    end
    require("polka_sheet"):new{ title = title, choices = { { items = items } } }:show()
end

local function labelFor(options, value, fallback)
    for _, o in ipairs(options) do
        if o.value == value then return o.short or o.label end
    end
    return fallback
end

local function shortPath(p)
    if not p then return "" end
    p = p:gsub("^/mnt/us", ""):gsub("^/mnt/onboard", "")
    if p == "" then p = "/" end
    if #p > 28 then p = "…" .. p:sub(-26) end
    return p
end

-- «Обложка книги ›»: what is chosen now.
local function chosen(text)
    return function(cw)
        return HorizontalGroup:new{ align = "center", UI.text{ text = text, size = 16, color = UI.C.text2, max_width = math.min(UI.px(230), math.floor(cw * 0.45)) },
            UI.hgap(UI.px(6)), UI.glyph("right", 20, UI.C.text2) }
    end
end

local function list(shell, W, H, rows)
    local M = shell:margin()
    return UI.pad(UI.list(W - 2 * M, rows, H - UI.px(8)), { left = M, right = M, top = UI.px(8) })
end

local function flip(shell, key, now)
    return function()
        G_reader_settings:saveSetting(key, not now)
        shell:refresh("ui")
    end
end

-- Чтение ---------------------------------------------------------------------------

local function readingPage(shell, W, H)
    local on = G_reader_settings:nilOrTrue("polka_reader")
    local rows = { {
        title = "Строка и меню Полки", note = "«Осталось в главе» внизу, меню по тапу сверху, «Аа»",
        right = UI.switch(on), cb = flip(shell, "polka_reader", on),
    } }
    if on then
        local sel = G_reader_settings:nilOrTrue("polka_selection_menu")
        rows[#rows + 1] = { title = "Меню выделения", note = "Выделить, заметка, копировать, словарь",
            right = UI.switch(sel), cb = flip(shell, "polka_selection_menu", sel) }
    end
    local goal = tonumber(G_reader_settings:readSetting("polka_goal")) or 24
    rows[#rows + 1] = { title = "Цель на год", note = "Одна на всех устройствах", right = chosen(UI.books(goal)),
        cb = function() require("polka_statspage").editGoal(shell) end }
    return list(shell, W, H, rows)
end

-- Экран ------------------------------------------------------------------------------

local function screenPage(shell, W, H)
    local rows = {}
    if Device:hasFrontlight() then
        rows[1] = { title = "Подсветка", note = "Открывается и свайпом вниз от верхнего края", cb = function()
            if Device.showLightDialog then
                Device:showLightDialog() -- a PocketBook has its own
            else
                require("polka_panel").show{ shell = shell }
            end
        end }
    end
    local night = G_reader_settings:isTrue("night_mode")
    rows[#rows + 1] = { title = "Ночной режим", note = "Белый текст на чёрном", right = UI.switch(night), cb = function()
        UIManager:broadcastEvent(Event:new("ToggleNightMode"))
        shell:refresh("full")
    end }
    -- Kindles with Special Offers keep their own sleep screen; KOReader hides
    -- this option there too.
    if not Device.supportsScreensaver or Device:supportsScreensaver() then
        local sleep_opts = { { value = SLEEP_QUOTE, label = "Цитата" } }
        local Sleep = require("polka_sleep")
        for _, o in ipairs(SLEEP_SCREENS) do sleep_opts[#sleep_opts + 1] = { value = o.id, label = o.label } end
        local sleep = Sleep.isOn() and SLEEP_QUOTE or G_reader_settings:readSetting("screensaver_type") or "disable"
        rows[#rows + 1] = { title = "Экран сна", note = "Что видно, когда читалка спит", right = chosen(labelFor(sleep_opts, sleep, "Другое")), cb = function()
            choose("Экран сна", sleep_opts, sleep, function(v)
                -- «Цитата» keeps KOReader's own choice underneath: it shows when there is no quote yet
                Sleep.set(v == SLEEP_QUOTE)
                if v ~= SLEEP_QUOTE then G_reader_settings:saveSetting("screensaver_type", v) end
                shell:refresh("ui")
            end)
        end }
    end
    local refresh_opts = {}
    for _, o in ipairs(REFRESH) do refresh_opts[#refresh_opts + 1] = { value = o.n, label = o.label, short = o.short } end
    -- Until a rate is picked, books with Polka's own line flash the Kindle way (polka_reader).
    local rate = G_reader_settings:readSetting("full_refresh_count")
    if rate == nil then
        local Reader = require("polka_reader")
        rate = Reader.isOn() and Reader.KINDLE_REFRESH or UIManager:getRefreshRate()
    end
    rows[#rows + 1] = { title = "Полное обновление", note = "Мигание, которое убирает следы букв", right = chosen(labelFor(refresh_opts, rate, "Каждые " .. tostring(rate))), cb = function()
        choose("Полное обновление экрана", refresh_opts, rate, function(v)
            UIManager:setRefreshRate(v) -- the night-mode rate stays as the user set it
            shell:refresh("ui")
        end)
    end }
    return list(shell, W, H, rows)
end

-- Библиотека ---------------------------------------------------------------------------

local function libraryPage(shell, W, H)
    local grid_opts = {}
    for _, o in ipairs(GRID) do grid_opts[#grid_opts + 1] = { value = o.n, label = o.label } end
    local grid = require("polka_library").layout().n
    local autostart = G_reader_settings:nilOrTrue("polka_autostart")
    return list(shell, W, H, {
        { title = "Папка с книгами", note = "Папки внутри неё становятся полками", right = chosen(shortPath(Books.root)), cb = function()
            filemanagerutil.showChooseDialog("Папка с книгами:", function(path)
                G_reader_settings:saveSetting("polka_root", path)
                shell.lib.shelf, shell.lib.page = "*", 1
                Books:scan()
                shell:refresh("ui")
            end, G_reader_settings:readSetting("polka_root") or Books.root, Books.root)
        end },
        { title = "Обложек на странице", right = chosen(tostring(grid)), cb = function()
            choose("Обложек на странице", grid_opts, grid, function(v)
                G_reader_settings:saveSetting("polka_grid", v)
                shell.lib.page = 1
                shell:refresh("ui")
            end)
        end },
        { title = "Открывать Полку при запуске", note = "Вместо файлов KOReader", right = UI.switch(autostart), cb = flip(shell, "polka_autostart", autostart) },
    })
end

-- KOReader -----------------------------------------------------------------------------

local function koreaderPage(shell, W, H)
    local rows = {
        { title = "Все настройки", note = "Меню KOReader: шрифты, словари, жесты, плагины", cb = function() shell:openKOReaderMenu() end },
        { title = "Файлы и папки", note = "Полка закроется, вернёт её значок дома", cb = function() shell:close() end },
    }
    if Device:canRestart() then
        rows[#rows + 1] = { title = "Перезапустить", right = false, cb = function() shell:exitKOReader(true) end }
    end
    rows[#rows + 1] = { title = Device:isKindle() and "Выйти в меню Kindle" or "Выйти", right = false, cb = function() shell:exitKOReader(false) end }
    return list(shell, W, H, rows)
end

-- Настройки ------------------------------------------------------------------------------

-- The reader's card: its number, when it was synced, and the button that does it now.
local function card(shell, cw)
    local Web = require("polka_web")
    local paired, busy = Web.configured(), Web.pid ~= nil
    local border, pad = math.max(1, UI.px(1.5)), UI.px(18)
    local label = not paired and "Подключить" or busy and "Синхронизирую…" or "Синхронизировать"
    local button = UI.primary(label, nil, function()
        if not paired then return require("polka_site").open(shell) end
        if busy then return end
        if Web.online() then
            Web.tap()
        else
            require("polka_wifi").run("Нужен, чтобы синхронизировать.", function() Web.tap() end)
        end
    end, { size = 17, height = 48, hpad = 16 })
    local room = cw - 2 * (border + pad) - button:getSize().w - UI.px(12)
    local number = Web.card()
    local text = VerticalGroup:new{ align = "left",
        UI.text{ text = "Читательский билет", size = 15, color = UI.C.text2, max_width = room },
        UI.text{ text = paired and "№ " .. (number and tostring(number) or "…") or "Не подключён", family = "serif_bold", size = paired and 32 or 24, max_width = room },
        UI.para{ text = paired and Web.summary(true) or "Статистика и цитаты со всех устройств", size = 15, color = UI.C.text2, width = room, max_lines = 3, line_height = 0.15 } }
    local inner = cw - 2 * (border + pad)
    return UI.tap(UI.FrameContainer:new{
        bordersize = border, color = UI.C.ink, background = UI.C.paper, radius = UI.px(10), margin = 0, padding = 0,
        padding_left = pad, padding_right = pad, padding_top = UI.px(13), padding_bottom = UI.px(13),
        UI.split(inner, text, button, math.max(text:getSize().h, button:getSize().h)),
    }, function() require("polka_site").open(shell) end)
end

-- The name of the network, or what is going on.
local function wifiNote(on)
    local Wifi = require("polka_wifi")
    if Wifi.connecting then return "Подключаюсь к знакомой сети…" end
    if not on then return "Выключен" end
    local ok, net = pcall(NetworkMgr.getCurrentNetwork, NetworkMgr)
    return ok and type(net) == "table" and type(net.ssid) == "string" and net.ssid or "Включён"
end

local function mainPage(shell, W, H)
    local M = shell:margin()
    local cw = W - 2 * M
    local vg = VerticalGroup:new{ align = "left", UI.vgap(UI.px(10)) }
    SettingsPage.card = card(shell, cw)
    table.insert(vg, SettingsPage.card)
    table.insert(vg, UI.vgap(UI.px(6)))
    local Update = require("polka_update")
    local newer = Update.available()
    local rows = {
        { icon = "text", title = "Чтение", note = "Меню при чтении и выделении, цель", cb = function() shell:openPage("set_reading") end },
        { icon = "screen", title = "Экран", note = "Подсветка, экран сна, обновление", cb = function() shell:openPage("set_screen") end },
        { icon = "books", title = "Библиотека", note = "Папка с книгами, размер обложек", cb = function() shell:openPage("set_library") end },
    }
    if Device:hasWifiToggle() then
        local Wifi = require("polka_wifi")
        local on = NetworkMgr:isWifiOn()
        rows[#rows + 1] = { icon = "wifi", title = "Wi‑Fi", note = wifiNote(on), right = UI.switch(on or Wifi.connecting), cb = function()
            if Wifi.connecting then return end
            Wifi.toggle(not on, function() if shell.shown then shell:refresh("ui") end end)
        end }
    end
    rows[#rows + 1] = { icon = "tool", title = "KOReader", note = "Все его настройки, файлы, выход", cb = function() shell:openPage("set_koreader") end }
    rows[#rows + 1] = { icon = "info", title = "О Полке",
        note = newer and "Есть новая версия: " .. Update.short(newer.version) or "Версия " .. Update.short(Update.current()) .. ", обновление, помощь",
        cb = function() if Update.available() then Update.showSheet() else shell:openPage("about") end end }
    local used = UI.px(10) + SettingsPage.card:getSize().h + UI.px(6)
    table.insert(vg, UI.list(cw, rows, H - used))
    return UI.pad(vg, { left = M, right = M })
end

-- Page hooks (polka_shell) -----------------------------------------------------------------

local PAGES = {
    settings = { "Настройки", mainPage }, set_reading = { "Чтение", readingPage }, set_screen = { "Экран", screenPage },
    set_library = { "Библиотека", libraryPage }, set_koreader = { "KOReader", koreaderPage },
}

function SettingsPage.pageTitle(shell, id) return PAGES[id][1] end
function SettingsPage.buildPage(shell, id, W, H) return PAGES[id][2](shell, W, H) end

return SettingsPage
