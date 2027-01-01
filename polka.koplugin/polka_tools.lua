-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: «Добавить» — the ways a book comes to this reader, and what they share.

The page behind «+» in the library: the site and the iPhone, Wi‑Fi, OPDS catalogs, Instapaper.
Each of the last three is a module of its own, loaded the first time it is opened, and a page of
the shell. A module may define:
  build(shell, W, H)   the page (required)
  summary()            one quiet line for «Добавить»
  leave(shell)         the page is closed (stop servers, forget state)
  suspend(shell)       the device goes to sleep while it is open
  swipe(shell, dir)    left/right swipes
]]

local Geom = require("ui/geometry")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Books = require("polka_books")
local UI = require("polka_ui")

local Tools = {}

Tools.ITEMS = {
    { id = "transfer", title = "По Wi‑Fi", page = "Книги по Wi‑Fi", icon = "wifi", module = "polka_transfer",
      hint = "С телефона или компьютера, без кабеля" },
    { id = "opds", title = "Каталоги OPDS", icon = "catalog", module = "polka_opds",
      hint = "Библиотеки в сети: поиск и скачивание" },
    { id = "instapaper", title = "Instapaper", icon = "link", module = "polka_instapaper",
      hint = "Отложенные статьи" },
}

local function item(id)
    for _, it in ipairs(Tools.ITEMS) do
        if it.id == id then return it end
    end
end

function Tools.module(id)
    local it = item(id)
    if not it then return nil end
    local ok, mod = pcall(require, it.module)
    if not ok then
        logger.err("Polka: cannot load", it.module, mod)
        return nil
    end
    return mod
end

-- What a page has on its right, under the title the shell has drawn.
function Tools.header(shell, cw, title, right)
    return right and UI.right(cw, right) or UI.vgap(UI.px(6))
end

-- Page arrows "‹ 2 / 5 ›" for tools with long lists.
function Tools.pager(cw, h, page, pages, on_turn)
    local arrow = function(text, enabled, delta)
        return UI.tap(UI.center(UI.px(90), h, UI.text{ text = text, size = 22, color = enabled and UI.C.ink or UI.C.line }),
            enabled and function() on_turn(delta) end or function() end)
    end
    return UI.center(cw, h, HorizontalGroup:new{
        align = "center",
        arrow("‹", page > 1, -1),
        UI.center(UI.px(140), h, UI.text{ text = string.format("%d / %d", page, pages), size = 15, color = UI.C.text2 }),
        arrow("›", page < pages, 1),
    })
end

-- "‹ label ›" with arrows that may be disabled (pages of unknown count).
function Tools.pagerBar(cw, h, label, can_back, can_next, on_turn)
    local arrow = function(text, enabled, delta)
        return UI.tap(UI.center(UI.px(90), h, UI.text{ text = text, size = 22, color = enabled and UI.C.ink or UI.C.line }),
            enabled and function() on_turn(delta) end or function() end)
    end
    return UI.center(cw, h, HorizontalGroup:new{
        align = "center",
        arrow("‹", can_back, -1),
        UI.center(UI.px(140), h, UI.text{ text = label, size = 15, color = UI.C.text2 }),
        arrow("›", can_next, 1),
    })
end

-- Exact paging: fills the room with real rows, from items[from] on, and
-- returns the rows' group and the index of the first row left for the next page.
function Tools.fillPage(items, from, room, make)
    local vg = VerticalGroup:new{ align = "left" }
    local height, i = 0, from
    while items[i] do
        local w = make(items[i], i)
        local h = w:getSize().h
        if height + h > room and i > from then
            w:free()
            break
        end
        table.insert(vg, w)
        height = height + h
        i = i + 1
    end
    return vg, i
end

-- «Добавить»: how a book gets here.
local function addPage(shell, W)
    local M = shell:margin()
    local cw = W - 2 * M
    local vg = VerticalGroup:new{ align = "left", UI.vgap(UI.px(8)) }
    local paired = require("polka_web").configured()
    table.insert(vg, UI.listRow(cw, { icon = "globe", title = "С сайта или iPhone",
        note = paired and "Придёт сама при синхронизации" or "Подключите сайт: книги придут сами",
        cb = function() require("polka_site").open(shell) end }))
    for i, it in ipairs(Tools.ITEMS) do
        local mod, note = package.loaded[it.module], nil
        if mod and mod.summary then
            local ok, s = pcall(mod.summary, true)
            note = ok and s or nil
        end
        table.insert(vg, UI.listRow(cw, { icon = it.icon, title = it.title, note = note or it.hint, last = i == #Tools.ITEMS,
            cb = function() shell:openPage(it.id) end }))
    end
    return UI.pad(vg, { left = M, right = M })
end

-- Page hooks (polka_shell) -------------------------------------------------------

function Tools.pageTitle(shell, id)
    local it = item(id)
    return it and (it.page or it.title) or "Добавить"
end

function Tools.buildPage(shell, id, W, H)
    local mod = Tools.module(id)
    if mod then return mod.build(shell, W, H) end
    return addPage(shell, W)
end

local function call(id, name, ...)
    local mod = package.loaded[(item(id) or {}).module or ""]
    if mod and mod[name] then return mod[name](...) end
end

function Tools.leavePage(shell, id) call(id, "leave", shell) end
function Tools.suspendPage(shell, id) call(id, "suspend", shell) end
function Tools.swipePage(shell, id, dir) call(id, "swipe", shell, dir) end

-- Files for the library (Wi‑Fi uploads, OPDS and Instapaper downloads) ---------

-- Cut a UTF-8 string to at most n bytes without splitting a character.
local function utf8Cut(s, n)
    if #s <= n then return s end
    local cut = n
    while cut > 0 do
        local b = s:byte(cut + 1)
        if not b or b < 0x80 or b >= 0xC0 then break end -- the next byte starts a character
        cut = cut - 1
    end
    return s:sub(1, cut)
end

Tools.utf8Cut = utf8Cut

-- A file or folder name that is safe on the Kindle's FAT storage and never
-- leaves its folder.
function Tools.cleanName(name)
    name = tostring(name or "")
    name = name:gsub("^.*[/\\]", "")              -- no folders
    name = name:gsub("[%c<>:\"|%?%*]", "_")       -- nothing FAT or the shell dislikes
    name = name:gsub("^[%s%.]+", ""):gsub("[%s%.]+$", "")
    if #name > 180 then
        local ext = name:match("(%.[%w]+%.[zZ][iI][pP])$") or name:match("(%.[%w]+)$") or ""
        name = utf8Cut(name:sub(1, #name - #ext), 180 - #ext):gsub("[%s%.]+$", "") .. ext
    end
    return name
end

-- dir/name, or dir/name (2).ext when that is taken.
function Tools.uniquePath(dir, name)
    local path = dir .. "/" .. name
    if not lfs.attributes(path) then return path end
    local base, ext = name:match("^(.-)(%.[%w]+%.[zZ][iI][pP])$")
    if not base then base, ext = name:match("^(.*)(%.[%w]+)$") end
    if not base then base, ext = name, "" end
    for i = 2, 99 do
        path = string.format("%s/%s (%d)%s", dir, base, i, ext)
        if not lfs.attributes(path) then return path end
    end
    return string.format("%s/%s %d%s", dir, base, os.time(), ext)
end

-- Names of the shelves and their second-level folders with books.
function Tools.shelves()
    local out = {}
    for _, s in ipairs(Books.shelves or {}) do
        if s.name then
            out[#out + 1] = s.name
            for _, child in ipairs(Books:childShelves(s.name)) do out[#out + 1] = child.name end
        end
    end
    for _, s in ipairs(Books.article_shelves or {}) do out[#out + 1] = s.name end
    return out
end

-- The folder of a shelf: an existing one, a new one (created), or the books
-- folder itself for "" ("Без полки"). Returns the folder and the shelf name used.
function Tools.shelfDir(shelf)
    local root = (Books.root or Books.getRoot()):gsub("/+$", "")
    local parts = {}
    for part in tostring(shelf or ""):gsub("\\", "/"):gmatch("[^/]+") do
        if part == "." or part == ".." then return root, "" end
        part = Tools.cleanName(part)
        if part == "" then return root, "" end
        parts[#parts + 1] = part
        if #parts == 2 then break end
    end
    local dir = root
    for _, part in ipairs(parts) do
        dir = dir .. "/" .. part
        if lfs.symlinkattributes and lfs.symlinkattributes(dir, "mode") == "link" then return root, "" end
        if lfs.attributes(dir, "mode") ~= "directory" and not lfs.mkdir(dir) then return root, "" end
    end
    return dir, table.concat(parts, "/")
end

-- "Полка для книг": the shelves, "Без полки" and "Новая полка…".
function Tools.pickShelf(current, on_pick)
    local ButtonDialog = require("ui/widget/buttondialog")
    local InputDialog = require("ui/widget/inputdialog")
    local UIManager = require("ui/uimanager")
    local dialog
    local function choice(text, value)
        return {{ text = text .. (value == (current or "") and "  ✓" or ""), callback = function()
            UIManager:close(dialog)
            on_pick(value)
        end }}
    end
    local buttons = {}
    for _, name in ipairs(Tools.shelves()) do buttons[#buttons + 1] = choice(name, name) end
    buttons[#buttons + 1] = choice("Без полки", "")
    buttons[#buttons + 1] = {{ text = "Новая полка…", callback = function()
        UIManager:close(dialog)
        local input
        input = InputDialog:new{
            title = "Новая полка",
            input_hint = "Название",
            buttons = {{
                { text = "Отмена", id = "close", callback = function() UIManager:close(input) end },
                { text = "Создать", is_enter_default = true, callback = function()
                    local name = Tools.cleanName(input:getInputText())
                    UIManager:close(input)
                    if name ~= "" then on_pick(name) end
                end },
            }},
        }
        UIManager:show(input)
        input:onShowKeyboard()
    end }}
    dialog = ButtonDialog:new{ title = "Полка для книг", title_align = "center", buttons = buttons }
    UIManager:show(dialog)
end

function Tools.sizeText(bytes)
    bytes = bytes or 0
    if bytes >= 1024 * 1024 then
        return (string.format("%.1f МБ", bytes / 1048576):gsub("%.", ","))
    end
    return string.format("%d КБ", math.max(1, math.floor(bytes / 1024 + 0.5)))
end

-- Waiting for the network -------------------------------------------------------
-- KOReader talks to the network in blocking calls; meanwhile a small card says
-- what is going on (updated by the caller, e.g. with bytes received) and is
-- painted at once. Taps made while waiting are dropped afterwards.

local Busy = nil

function Tools.busy(text)
    local UIManager = require("ui/uimanager")
    local Screen = require("device").screen
    local W, H = Screen:getWidth(), Screen:getHeight()
    local text_w = math.min(W - 2 * UI.px(60), UI.px(380))
    local card = UI.FrameContainer:new{
        bordersize = math.max(1, UI.px(1)), color = UI.C.ink, background = UI.C.paper,
        radius = UI.px(10), padding = UI.px(18), margin = 0,
        UI.para{ text = text, size = 17, width = text_w, align = "center" },
    }
    local size = card:getSize()
    local x, y = math.floor((W - size.w) / 2), math.floor((H - size.h) / 2)
    local widget = require("ui/widget/container/widgetcontainer"):new{
        dimen = Geom:new{ x = 0, y = 0, w = W, h = H },
        UI.OverlapGroup:new{ dimen = Geom:new{ w = W, h = H }, UI.pad(card, { left = x, top = y }) },
    }
    local region = Geom:new{ x = x, y = y, w = size.w, h = size.h }
    if Busy then
        -- the old card's area is repainted too, in case the new one is smaller
        region = region:combine(Busy.region)
        UIManager:close(Busy.widget)
    end
    Busy = { widget = widget, region = region }
    UIManager:show(widget, "ui", region)
    UIManager:forceRePaint()
end

function Tools.idle()
    if not Busy then return end
    local UIManager = require("ui/uimanager")
    UIManager:close(Busy.widget, "ui", Busy.region)
    Busy = nil
    local input = require("device").input
    if input and input.inhibitInputUntil then pcall(input.inhibitInputUntil, input, true) end
end

-- Geometry helper for tools drawing their own widgets.
Tools.Geom = Geom

return Tools
