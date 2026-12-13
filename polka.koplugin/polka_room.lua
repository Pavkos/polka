-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: «Читальный зал» — a stretch of quiet reading.

Started from the book's menu (Полка → Читальный зал): 25 minutes with the book, counted
only while the Kindle is awake. At the end a sheet says how much was read and offers
another stretch; the day gets a mark ("polka_room": day -> stretches finished that day).
]]

local UIManager = require("ui/uimanager")

local Room = {
    MINUTES = 25,
    state = nil, -- { ui, left (seconds still to read), since (os.time the count runs from), page }
}

local KEY = "polka_room"

local function currentPage(ui)
    local page
    pcall(function()
        if ui.rolling then page = ui.rolling.current_page or ui.document:getCurrentPage()
        elseif ui.paging then page = ui.paging.current_page end
    end)
    return tonumber(page)
end

function Room.active()
    return Room.state ~= nil
end

--- Seconds still to read (0 when none is running).
function Room.left(now)
    local s = Room.state
    if not s then return 0 end
    if not s.since then return s.left end -- asleep: the count stands still
    return math.max(0, s.left - ((now or os.time()) - s.since))
end

--- «ещё 17 мин», for the menu.
function Room.leftText(now)
    local m = math.ceil(Room.left(now) / 60)
    return string.format("ещё %d мин", math.max(1, m))
end

local function arm()
    UIManager:unschedule(Room._ring)
    local left = Room.left()
    if Room.state then UIManager:scheduleIn(math.max(1, left), Room._ring) end
end

--- How many stretches were finished on a day ("YYYY-MM-DD", today by default).
function Room.count(day)
    local t = G_reader_settings:readSetting(KEY)
    return type(t) == "table" and tonumber(t[day or os.date("%Y-%m-%d")]) or 0
end

local function noteDay()
    local t = G_reader_settings:readSetting(KEY)
    if type(t) ~= "table" then t = {} end
    local day = os.date("%Y-%m-%d")
    t[day] = (tonumber(t[day]) or 0) + 1
    G_reader_settings:saveSetting(KEY, t)
    return t[day]
end

function Room.start(ui, minutes, now)
    Room.state = { ui = ui, left = (minutes or Room.MINUTES) * 60, since = now or os.time(), page = currentPage(ui),
                   minutes = minutes or Room.MINUTES }
    arm()
end

function Room.stop()
    UIManager:unschedule(Room._ring)
    Room.state = nil
end

-- The cover is closed: the count waits.
function Room.onSuspend(now)
    local s = Room.state
    if not s or not s.since then return end
    s.left = Room.left(now)
    s.since = nil
    UIManager:unschedule(Room._ring)
end

function Room.onResume(now)
    local s = Room.state
    if not s or s.since then return end
    s.since = now or os.time()
    arm()
end

--- The stretch is over: what was read, and whether to go on.
function Room.finish()
    local s = Room.state
    if not s then return nil end
    Room.state = nil
    UIManager:unschedule(Room._ring)
    local pages
    local now_page = s.ui and s.ui.document and currentPage(s.ui)
    if now_page and s.page then pages = math.abs(now_page - s.page) end
    return { minutes = s.minutes, pages = pages, today = noteDay(), ui = s.ui }
end

function Room._ring()
    if not Room.state then return end
    if Room.left() > 1 then return arm() end
    local r = Room.finish()
    if not r or not (r.ui and r.ui.document) then return end
    local UI = require("polka_ui")
    UI.safely(function()
        local body
        if r.pages and r.pages > 0 then
            body = string.format("Вы прочитали %d %s.", r.pages, UI.plural(r.pages, "страницу", "страницы", "страниц"))
        else
            body = "Время вышло."
        end
        if r.today > 1 then
            body = body .. string.format(" Сегодня это %d‑й заход.", r.today)
        end
        require("polka_sheet"):new{
            title = string.format("%d минут тишины", r.minutes),
            body = body,
            small = "Отметка «Читальный зал» поставлена на сегодняшний день.",
            buttons = {
                { text = string.format("Ещё %d минут", r.minutes), primary = true, callback = function()
                    if r.ui.document then Room.start(r.ui, r.minutes) end
                end },
                { text = "Хватит" },
            },
        }:show()
    end)
end

return Room
