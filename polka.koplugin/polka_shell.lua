-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: the shell.

A full-screen widget shown on top of KOReader's file manager. The same frame as on the iPhone
and an Xteink: the name of the section with Настройки on its right, and the four sections
(Главная · Библиотека · Статистика · Цитаты) with the search along the bottom. Everything else is
a page over them, with a cross that leads back. Opening a book closes the shell; closing the
book brings it back.
]]

local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Event = require("ui/event")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local InputContainer = require("ui/widget/container/inputcontainer")
local InputDialog = require("ui/widget/inputdialog")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local filemanagerutil = require("apps/filemanager/filemanagerutil")
local logger = require("logger")
local util = require("util")
local Screen = Device.screen

local Books = require("polka_books")
local UI = require("polka_ui")
local Home = require("polka_home")
local Library = require("polka_library")
local Pages = require("polka_pages")
local StatsPage = require("polka_statspage")
local Quotes = require("polka_quotes")

local Shell = InputContainer:extend{
    name = "polka_shell",
    covers_fullscreen = true,
    tab = "home",
    back = nil, -- the book that the page on screen was asked from
    plugin = nil,
}

Shell.TABS = {
    { id = "home", label = "Главная", icon = "home" },
    { id = "library", label = "Библиотека", icon = "books" },
    { id = "stats", label = "Статистика", icon = "stats" },
    { id = "quotes", label = "Цитаты", icon = "quote" },
}
-- Pages over a section, by the module that draws them: pageTitle(shell, id),
-- buildPage(shell, id, W, H) and, when there is need, leavePage, suspendPage, swipePage.
Shell.PAGES = {
    settings = "polka_settingspage", set_reading = "polka_settingspage", set_screen = "polka_settingspage",
    set_library = "polka_settingspage", set_koreader = "polka_settingspage",
    about = "polka_about", site = "polka_site", connect = "polka_site",
    add = "polka_tools", transfer = "polka_tools", opds = "polka_tools", instapaper = "polka_tools",
    filter = "polka_filterpage", book = "polka_bookpage",
    card = "polka_statspage", badges = "polka_statspage", quote = "polka_quotes",
}

function Shell:init()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ges_events = {
        PolkaSwipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    self.lib = {}
    self.pages = {}
    self:librarySection(self.tab == "articles")
    if self.tab == "articles" then self.tab = "library" end
    if Shell.PAGES[self.tab] then -- a page was asked for: it opens over «Главная»
        self:pushPage(self.tab)
        self.tab = "home"
    end
    Books:scan()
    self:build()
end

-- Layout --------------------------------------------------------------------

function Shell:margin()
    return UI.px(28)
end

function Shell:statusWidget()
    local W = self.dimen.w
    local M = self:margin()
    return UI.pad(UI.statusRow(W - 2 * M), { left = M, right = M, top = UI.px(4) })
end

-- A round place for the finger with an icon in it; `dot`: there is news behind it.
local function iconButton(name, cb, dot)
    local size, box = UI.px(27), UI.px(44)
    local picture = UI.glyph(name, 27)
    if dot then
        picture = UI.OverlapGroup:new{
            dimen = Geom:new{ w = size, h = size },
            picture,
            UI.canvas(size, size, function(bb, x, y, w)
                local r = UI.px(4)
                bb:paintCircle(x + w - r, y + r, r + UI.px(2), UI.C.paper)
                bb:paintCircle(x + w - r, y + r, r, UI.C.ink)
            end),
        }
    end
    return UI.tap(UI.center(box, box, picture), cb)
end

-- The name of the section and, on its right, what belongs to it: «+» in the library, Настройки.
function Shell:titleRow(title, buttons, back)
    local W, M = self.dimen.w, self:margin()
    local right = HorizontalGroup:new{ align = "center" }
    for i, b in ipairs(buttons) do
        if i > 1 then table.insert(right, UI.hgap(UI.px(4))) end
        table.insert(right, b)
    end
    local w = W - M - (M - UI.px(8))
    local room = w - right:getSize().w - UI.px(10)
    local left
    if back then -- a page opened from another page: back to that one
        left = UI.tap(UI.pad(HorizontalGroup:new{ align = "center", UI.glyph("left", 26), UI.hgap(UI.px(8)),
            UI.text{ text = title, family = "serif_bold", size = 26, max_width = room - UI.px(34) } }, { right = UI.px(20) }), back)
    else
        left = UI.text{ text = title, family = "serif_bold", size = 32, max_width = room }
    end
    return UI.pad(UI.split(w, left, right, UI.px(48)), { left = M, right = M - UI.px(8), top = UI.px(2) })
end

-- The sections along the bottom, and the search.
function Shell:navBar()
    local W, H = self.dimen.w, UI.px(78)
    local pad, gap, round = UI.px(18), UI.px(4), UI.px(56)
    local w = math.floor((W - 2 * pad - round - 4 * gap) / #Shell.TABS)
    local words = {}
    for i, t in ipairs(Shell.TABS) do words[i] = t.label end
    local size = UI.sizeFor(words, "sans_bold", w, 13, 8)
    local row = HorizontalGroup:new{ align = "center", UI.hgap(pad) }
    for _, t in ipairs(Shell.TABS) do
        local on = self.tab == t.id
        local color = on and UI.C.ink or UI.C.text2
        table.insert(row, UI.tap(UI.center(w, H, VerticalGroup:new{ align = "center",
            UI.glyph(on and t.icon .. "_on" or t.icon, 28, color), UI.vgap(UI.px(4)),
            UI.text{ text = t.label, size = size, family = on and "sans_bold" or "sans", color = color, max_width = w } }),
            function() self:switchTab(t.id) end))
        table.insert(row, UI.hgap(gap))
    end
    table.insert(row, UI.tap(FrameContainer:new{ bordersize = 0, padding = 0, margin = 0, background = UI.C.ink, radius = math.floor(round / 2),
        width = round, height = round, UI.center(round, round, UI.glyph("search", 28, UI.C.paper)) }, function() self:search() end))
    return VerticalGroup:new{ align = "left", UI.hline(W), row }
end

-- KOReader doesn't protect scheduled tasks and event handlers: an error
-- there would take it down. Log it instead.
local function guard(label, fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then logger.err("Polka:", label, err) end
    return ok
end

local function pageModule(id)
    local name = Shell.PAGES[id]
    if not name then return nil end
    local ok, mod = pcall(require, name)
    if not ok then
        logger.err("Polka: cannot load", name, mod)
        return nil
    end
    return mod
end

-- A page is asked to do something it may know nothing of.
function Shell:callPage(name, ...)
    local mod = self.page and pageModule(self.page.id)
    if not mod or not mod[name] then return nil end
    local ok, res = pcall(mod[name], self, self.page.id, ...)
    if not ok then logger.err("Polka:", self.page.id, name, res) end
    return ok and res
end

function Shell:buildTree(W, H)
    local status_holder = FrameContainer:new{ bordersize = 0, padding = 0, self:statusWidget() }
    local page_mod = self.page and pageModule(self.page.id)
    while self.page and not page_mod do
        self:popPage()
        page_mod = self.page and pageModule(self.page.id)
    end
    local title, nav
    if page_mod then
        local deeper = #self.pages > 1
        title = self:titleRow(page_mod.pageTitle(self, self.page.id),
            deeper and {} or { iconButton("close", function() self:closePage() end) },
            deeper and function() self:closePage() end or nil)
    else
        local buttons = {}
        if self.tab == "library" then buttons[1] = iconButton("plus", function() self:openPage("add") end) end
        -- a dot: there is a newer Polka («О Полке» in Настройки says which)
        buttons[#buttons + 1] = iconButton("gear", function() self:openPage("settings") end, require("polka_update").available() ~= nil)
        local label
        for _, t in ipairs(Shell.TABS) do if t.id == self.tab then label = t.label end end
        title = self:titleRow(label or "Полка", buttons)
        nav = self:navBar()
    end
    local header = VerticalGroup:new{ align = "left", status_holder, title }
    local content_h = H - header:getSize().h - (nav and nav:getSize().h or 0)
    local ok, content = pcall(function()
        if page_mod then
            return page_mod.buildPage(self, self.page.id, W, content_h)
        elseif self.tab == "library" then
            return Library.build(self, W, content_h)
        elseif self.tab == "stats" then
            return StatsPage.build(self, W, content_h)
        elseif self.tab == "quotes" then
            return Quotes.build(self, W, content_h)
        end
        return Home.build(self, W, content_h)
    end)
    if not ok then
        logger.err("Polka: failed to build", self.page and self.page.id or self.tab, content)
        content = UI.pad(UI.para{ text = "Не получилось показать этот экран.\n\n" .. tostring(content),
                                 width = W - 2 * self:margin(), size = 15, color = UI.C.text2 },
                         { left = self:margin(), right = self:margin(), top = UI.px(24) })
    end
    return FrameContainer:new{
        bordersize = 0,
        padding = 0,
        margin = 0,
        background = Blitbuffer.COLOR_WHITE,
        width = W,
        height = H,
        VerticalGroup:new{
            align = "left",
            header,
            -- (as high as the room there is, however little is in it: the sections stay at the foot)
            UI.OverlapGroup:new{ dimen = Geom:new{ w = W, h = content_h }, allow_mirroring = false, content },
            nav,
        },
    }, status_holder
end

-- Never leaves the shell without something to paint: the new tree is built
-- first, the old one freed only after.
function Shell:build()
    self:cancelPrefetch()
    local W, H = self.dimen.w, self.dimen.h
    local ok, tree, holder = pcall(self.buildTree, self, W, H)
    if not ok then
        logger.err("Polka: failed to build the shell:", tree)
        tree = FrameContainer:new{
            bordersize = 0, padding = 0, background = Blitbuffer.COLOR_WHITE, width = W, height = H,
            UI.pad(UI.para{ text = "Полка не смогла нарисовать экран. Подробности — в crash.log.",
                            width = W - 2 * self:margin(), size = 16 },
                   { left = self:margin(), right = self:margin(), top = UI.px(40) }),
        }
        holder = nil
    end
    if self[1] then self[1]:free() end
    self[1] = tree
    self.status_holder = holder
end

function Shell:onCoversArrived()
    if self.shown then
        self:build()
        UIManager:setDirty(self, "ui")
    end
end

function Shell:refresh(mode)
    self:build()
    UIManager:setDirty(self, mode or "ui")
    guard("pictures of articles", Pages.flush, function() self:onCoversArrived() end)
    if self._first_flush then return end -- the delayed first flush will pick this up
    guard("cover extraction", Books.flushExtraction, Books, function() self:onCoversArrived() end)
end

-- Lifecycle -------------------------------------------------------------------

function Shell:onShow()
    self.shown = true
    Shell.current = self
    self:scheduleClock()
    -- Let the file manager underneath start its own cover extraction first
    -- (if it uses CoverBrowser); ours waits for it instead of killing it.
    self._first_flush = function()
        self._first_flush = nil
        if not self.shown then return end
        guard("cover extraction", Books.flushExtraction, Books, function() self:onCoversArrived() end)
    end
    UIManager:scheduleIn(3, self._first_flush)
    guard("pictures of articles", Pages.flush, function() self:onCoversArrived() end)
    self:scheduleWarmup()
    UIManager:setDirty(self, "full")
    return true
end

-- Reads finished books' sidecars a few at a time while nothing else happens, so the statistics
-- open without that wait. «Главная» shows the numbers of the last time till then.
function Shell:scheduleWarmup()
    self:cancelWarmup()
    local step
    step = function()
        self._warm = nil
        if not self.shown then return end
        local ok, more = pcall(Books.warmFinished, Books, 8)
        if not ok then
            logger.warn("Polka: warm-up:", more)
        elseif more then
            self._warm = step
            UIManager:scheduleIn(0.25, step)
        elseif self.tab == "home" and not self.page then
            guard("numbers", function() if Home.outdated() then self:refresh("ui") end end)
        end
    end
    self._warm = step
    UIManager:scheduleIn(4, step)
end

function Shell:cancelWarmup()
    if self._warm then
        UIManager:unschedule(self._warm)
        self._warm = nil
    end
end

-- Idle work in small steps (cover prefetch): step() does one item and
-- returns true while more remain, so a tap is never kept waiting long.
-- Runs only while the shell is up; any rebuild cancels it.
function Shell:schedulePrefetch(step)
    self:cancelPrefetch()
    local run
    run = function()
        self._prefetch = nil
        if not self.shown then return end
        local ok, more = pcall(step)
        if not ok then
            logger.warn("Polka: prefetch:", more)
        elseif more then
            self._prefetch = run
            UIManager:scheduleIn(0.3, run)
        end
    end
    self._prefetch = run
    UIManager:scheduleIn(1.5, run)
end

function Shell:cancelPrefetch()
    if self._prefetch then
        UIManager:unschedule(self._prefetch)
        self._prefetch = nil
    end
end

function Shell:onCloseWidget()
    self:leaveView()
    self.shown = false
    if Shell.current == self then Shell.current = nil end
    self:cancelPrefetch()
    self:cancelWarmup()
    self:unscheduleClock()
    if self._first_flush then
        UIManager:unschedule(self._first_flush)
        self._first_flush = nil
    end
    Books:stopPolling()
    Pages.stop()
    if self[1] then
        self[1]:free()
        self[1] = nil
    end
    Books:freeCovers()
    -- Badge and stamp masks are small and kept (LRU) for the next time.
end

function Shell:close()
    UIManager:close(self, "full")
end

-- Opening a book from anywhere closes us together with the file manager.
function Shell:onShowingReader()
    self:leaveView()
    self.shown = false
    UIManager:close(self)
end

function Shell:onSetupShowReader()
    self:onShowingReader()
end

function Shell:scheduleClock()
    self:unscheduleClock()
    self._clock = function()
        if not self.shown then return end
        guard("clock", function()
            local holder = self.status_holder
            if holder and holder.dimen then
                local fresh = self:statusWidget()
                holder[1]:free()
                holder[1] = fresh
                UIManager:setDirty(self, "ui", holder.dimen)
            end
        end)
        self:scheduleClock()
    end
    local sec = tonumber(os.date("%S")) or 0
    UIManager:scheduleIn(60 - sec + 1, self._clock)
end

function Shell:unscheduleClock()
    if self._clock then
        UIManager:unschedule(self._clock)
        self._clock = nil
    end
end

function Shell:onResume()
    if not self.shown then return end
    guard("resume", function() Books:scan() end)
    self:refresh("full")
    self:scheduleClock()
end

function Shell:onSuspend()
    self:unscheduleClock()
    self:callPage("suspendPage")
end

function Shell:onNetworkConnected() if self.shown then self:refresh("ui") end end
function Shell:onNetworkDisconnected() if self.shown then self:refresh("ui") end end

function Shell:onSetDimensions(dimen)
    self.dimen = Geom:new{ x = 0, y = 0, w = dimen.w, h = dimen.h }
    self.ges_events.PolkaSwipe = { GestureRange:new{ ges = "swipe", range = self.dimen } }
    self:refresh("full") -- build() can't throw, flushExtraction is guarded
end

-- Navigation ------------------------------------------------------------------

-- What was new on the view being left (stamps, badges) counts as seen now.
function Shell:leaveView()
    if self.page then return self:callPage("leavePage") end
    if self.tab == "library" then
        self.lib._order = nil
    elseif self.tab == "stats" then
        guard("stats leave", StatsPage.leave, self)
    elseif self.tab == "quotes" then
        guard("quotes leave", Quotes.leave, self)
    end
end

function Shell:pushPage(id, opts)
    self.pages[#self.pages + 1] = { id = id, opts = opts or {} }
    self.page = self.pages[#self.pages]
end

function Shell:popPage()
    table.remove(self.pages)
    self.page = self.pages[#self.pages]
end

-- A page over the section, or over another page; closing it brings back what was under it.
function Shell:openPage(id, opts)
    if self.page then self:leaveView() end
    self:pushPage(id, opts)
    self:refresh("ui")
end

-- The same place, another page: the code has worked, and the card is shown.
function Shell:replacePage(id, opts)
    self:leaveView()
    self:popPage()
    self:pushPage(id, opts)
    self:refresh("ui")
end

function Shell:closePage()
    if not self.page then return end
    self:leaveView()
    self:popPage()
    local book = not self.page and self.back
    if book then -- the page was asked for from an open book: back to it
        self.back = nil
        if util.fileExists(book) then
            if G_reader_settings:isTrue("file_ask_to_open") then self:refresh("ui") end -- (the answer may be «no»)
            return self:openBook(book)
        end
    end
    self:refresh("ui")
end

function Shell:closePages()
    if self.page then self:leaveView() end
    self.pages, self.page, self.back = {}, nil, nil
end

function Shell:switchTab(id)
    if id == "articles" then return self:openLibrary{ articles = true } end
    if id == "tools" then id = "add" end -- what a gesture set up for an older Polka asks for
    if Shell.PAGES[id] then return self:openPage(id) end
    if self.page then
        self:closePages()
        if self.tab == id then return self:refresh("ui") end
    end
    if self.tab == id and id == "home" then return end
    if self.tab == id then
        -- The open section once more: back to its beginning.
        if id == "library" then
            if self.lib.articles then self:librarySection(false) end
            self.lib.shelf, self.lib.query, self.lib.filter, self.lib.page = "*", nil, "all", 1
        end
    end
    self:leaveView()
    self.tab = id
    self:refresh("ui") -- partial e-ink update: quick, no black flash
end

function Shell:closeTool()
    self:closePage()
end

function Shell:onPolkaShow(tab)
    self:switchTab(tab or "home")
    return true
end

-- Книги or Статьи: each section has its own order; what is searched for goes along.
function Shell:librarySection(articles)
    local lib = self.lib
    lib.articles = articles and true or false
    lib.shelf, lib.filter, lib.page = "*", "all", 1
    lib.sort = G_reader_settings:readSetting(lib.articles and "polka_sort_articles" or "polka_sort")
        or (lib.articles and "added" or "recent")
end

function Shell:openLibrary(opts)
    opts = opts or {}
    local articles = opts.articles
    -- A shelf says itself which section it is in.
    if articles == nil and opts.shelf and opts.shelf ~= "*" then articles = Books.isArticleShelf(opts.shelf) end
    if articles ~= nil and articles ~= self.lib.articles then self:librarySection(articles) end
    if opts.shelf ~= nil then self.lib.shelf = opts.shelf end
    if opts.sort then self.lib.sort = opts.sort end
    if opts.filter then self.lib.filter = opts.filter end
    if opts.query ~= nil then self.lib.query = opts.query ~= "" and opts.query or nil end
    self.lib.page = opts.page or 1
    self:closePages()
    if self.tab ~= "library" then self:leaveView() end
    self.tab = "library"
    self:refresh("ui") -- partial e-ink update: quick, no black flash
end

function Shell:onPolkaSwipe(_, ges)
    UI.safely(function() self:_swipe(ges) end)
    return true
end

function Shell:_swipe(ges)
    local Panel = require("polka_panel")
    if Panel.asked(ges) then return Panel.show{ shell = self } end
    local dir = ges and ges.direction
    if dir ~= "west" and dir ~= "east" then return true end
    local delta = dir == "west" and 1 or -1
    if self.page then
        self:callPage("swipePage", dir)
        return true
    end
    if self.tab == "library" then return Library.turn(self, delta) end
    if self.tab == "quotes" then return Quotes.swipe(self, dir) end
    for i, t in ipairs(Shell.TABS) do
        if t.id == self.tab then
            local beside = Shell.TABS[i + delta]
            if beside then self:switchTab(beside.id) end
            return true
        end
    end
    return true
end

function Shell:search()
    if self.tab == "quotes" and not self.page then return Quotes.search(self) end
    require("polka_keyboard").ready("ru")
    local dialog
    dialog = InputDialog:new{
        title = "Поиск в библиотеке",
        input = self.lib.query or "",
        input_hint = "Название, автор или сайт",
        buttons = {{
            {
                text = "Отмена",
                id = "close",
                callback = function() UIManager:close(dialog) end,
            },
            {
                text = "Найти",
                is_enter_default = true,
                callback = function()
                    local q = util.trim(dialog:getInputText() or "")
                    UIManager:close(dialog)
                    -- In the section on screen; in the other one when only that has it.
                    local articles = self.tab == "library" and self.lib.articles or false
                    if q ~= "" and #Books:list("*", "title", q, nil, articles) == 0
                            and #Books:list("*", "title", q, nil, not articles) > 0 then
                        articles = not articles
                    end
                    self:openLibrary{ query = q, shelf = "*", articles = articles }
                end,
            },
        }},
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Books -------------------------------------------------------------------------

function Shell:openBook(path)
    local fm = require("apps/filemanager/filemanager").instance
    if fm and filemanagerutil.openFile then
        filemanagerutil.openFile(fm, path) -- honours "ask before opening"
    elseif fm then
        fm:openFile(path) -- KOReader before 2026.03
    else
        require("apps/reader/readerui"):showReader(path)
    end
end

-- «Книга»: what can be done with a book, from any list of books.
function Shell:bookActions(rec)
    self:openPage("book", { path = rec.path })
end

-- System actions used by the settings page ---------------------------------------

function Shell:exitKOReader(restart)
    self:close()
    if restart then
        -- with the splash on screen, not the frozen file browser
        return require("polka_quiet").restart()
    end
    UIManager:nextTick(function()
        UIManager:broadcastEvent(Event:new("Exit"))
    end)
end

function Shell:openKOReaderMenu()
    local fm = require("apps/filemanager/filemanager").instance
    if fm and fm.menu then
        fm.menu:onShowMenu()
    end
end

return Shell
