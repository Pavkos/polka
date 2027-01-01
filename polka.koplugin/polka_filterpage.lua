-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: «Порядок и фильтр» — one page in place of three.

Behind «Недавние ⌄» of the library: the order, the shelf with its sub-shelves, and the two rarer
filters. A tap changes the list at once; the button says how many there are in it and leads back.
]]

local VerticalGroup = require("ui/widget/verticalgroup")

local Books = require("polka_books")
local UI = require("polka_ui")

local Page = {}

function Page.pageTitle() return "Порядок и фильтр" end

local function set(shell, changes)
    for k, v in pairs(changes) do shell.lib[k] = v end
    shell.lib.page = 1
    shell:refresh("ui")
end

local function shelfChips(shell)
    local lib = shell.lib
    local shelves = lib.articles and Books.article_shelves or Books.shelves or {}
    if lib.articles and #shelves < 2 then return nil end -- one folder: nothing to choose from
    local parent = not lib.articles and Books.shelfParent(lib.shelf) or nil
    local chips = { { text = "Все", on = lib.shelf == "*" or lib.shelf == nil, callback = function() set(shell, { shelf = "*" }) end } }
    for _, s in ipairs(shelves) do
        local id = s.name or ""
        chips[#chips + 1] = { text = string.format("%s · %d", s.label, s.count), on = id == (parent or lib.shelf),
            callback = function() set(shell, { shelf = id }) end }
    end
    local inner
    local children = parent and Books:childShelves(parent) or {}
    if #children > 0 then
        inner = { { text = "Вся полка", on = lib.shelf == parent, callback = function() set(shell, { shelf = parent }) end } }
        for _, s in ipairs(children) do
            inner[#inner + 1] = { text = string.format("%s · %d", s.label, s.count), on = s.name == lib.shelf,
                callback = function() set(shell, { shelf = s.name }) end }
        end
    end
    return chips, inner, parent
end

-- More shelves than the page has room for: the ones that fit, and the rest in a list that scrolls.
local function allShelves(shell)
    local ButtonDialog, UIManager = require("ui/widget/buttondialog"), require("ui/uimanager")
    local dialog
    local buttons = {}
    for _, c in ipairs((shelfChips(shell))) do
        buttons[#buttons + 1] = { { text = c.text .. (c.on and "  ✓" or ""), callback = function()
            UIManager:close(dialog)
            c.callback()
        end } }
    end
    dialog = ButtonDialog:new{ title = "Полка", title_align = "center", buttons = buttons }
    UIManager:show(dialog)
end

local function fitting(shell, chips, cw, max_h)
    local w = UI.chips(chips, cw)
    if w:getSize().h <= max_h then return w end
    local n = #chips
    while n > 2 do
        w:free()
        n = math.max(2, n - math.max(1, math.floor(n / 10)))
        local some = {}
        for i = 1, n do some[i] = chips[i] end
        for i = n + 1, #chips do if chips[i].on then some[n] = chips[i] end end -- the chosen one is always seen
        some[n + 1] = { text = string.format("Ещё %d", #chips - n), callback = function() allShelves(shell) end }
        w = UI.chips(some, cw)
        if w:getSize().h <= max_h then break end
    end
    return w
end

function Page.buildPage(shell, id, W, H)
    local M = shell:margin()
    local cw = W - 2 * M
    local lib = shell.lib
    local vg, used = VerticalGroup:new{ align = "left" }, 0
    local function add(w)
        table.insert(vg, w)
        used = used + w:getSize().h
    end
    local function group(title, chips)
        add(UI.h2(cw, title))
        add(UI.vgap(UI.px(11)))
        add(chips)
        add(UI.vgap(UI.px(24)))
    end
    add(UI.vgap(UI.px(14)))

    local sorts = {}
    for _, s in ipairs(require("polka_library").sorts(lib)) do
        sorts[#sorts + 1] = { text = s.label, on = lib.sort == s.id, callback = function()
            G_reader_settings:saveSetting(lib.articles and "polka_sort_articles" or "polka_sort", s.id)
            set(shell, { sort = s.id })
        end }
    end
    group("Порядок", UI.chips(sorts, cw))

    local rare = {}
    for _, f in ipairs(Books.FILTERS) do
        if f.id == "almost" or f.id == "abandoned" then
            local on = lib.filter == f.id
            rare[#rare + 1] = { text = f.label, on = on, callback = function() set(shell, { filter = on and "all" or f.id }) end }
        end
    end
    local rest = UI.chips(rare, cw)
    local button_h = UI.px(50 + 22)
    local below = UI.px(18 * 1.4 + 11 + 24) + rest:getSize().h + button_h
    local chips, inner, parent = shelfChips(shell)
    if chips then
        local room = H - used - below - UI.px(18 * 1.4 + 11 + 24)
        if inner then room = math.floor(room / 2) - UI.px(20) end
        group("Полка", fitting(shell, chips, cw, room))
        if inner then group(parent, fitting(shell, inner, cw, room)) end
    end
    group("Ещё", rest)

    local n = #Books:libraryList(lib)
    local label = n == 0 and "Ничего не нашлось" or "Показать " .. (lib.articles and UI.articles(n) or UI.books(n))
    add(UI.vgap(math.max(0, H - used - button_h)))
    add(UI.primary(label, cw, function() shell:closePage() end))
    return UI.pad(vg, { left = M, right = M })
end

return Page
