-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: the end of a book.

Instead of KOReader's «Вы достигли конца документа. Что требуется сделать
теперь?» — a page of its own, the same on every device of the card: the
«ПРОЧИТАНО» stamp with its day (the book is marked as read at once; «Снять
отметку» takes it back), how long the book took, where the year stands, the
rating and the line to oneself, and what to read next: the book opened before
this one and not finished, or the next one of the same folder.

The cross leads to «Главная», a swipe to the right back to the last page.
]]

local BookList = require("ui/widget/booklist")
local Device = require("device")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")
local Screen = Device.screen

local Art = require("polka_art")
local Books = require("polka_books")
local Covers = require("polka_covers")
local UI = require("polka_ui")

local End = InputContainer:extend{
    name = "polka_end",
    covers_fullscreen = true,
    plugin = nil,
}

-- Facts -----------------------------------------------------------------------------

-- Time spent in this book and when its first page was read (statistics).
local function bookTime(ui)
    local st = ui.statistics
    if not (st and st.settings and st.settings.is_enabled and st.id_curr_book) then return nil end
    pcall(st.insertDB, st) -- this session's pages too
    local DataStorage = require("datastorage")
    local db = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    if lfs.attributes(db, "mode") ~= "file" then return nil end
    local ok, secs, first = pcall(function()
        local SQ3 = require("lua-ljsqlite3/init")
        local conn = SQ3.open(db, "ro")
        local s, f = conn:rowexec(string.format(
            "SELECT coalesce(sum(duration), 0), min(start_time) FROM page_stat_data WHERE id_book = %d", tonumber(st.id_curr_book)))
        conn:close()
        return tonumber(s), tonumber(f)
    end)
    if not ok then
        logger.warn("Polka: end of book: statistics:", secs)
        return nil
    end
    return secs, first
end

local function midnight(t)
    local d = os.date("*t", t)
    d.hour, d.min, d.sec = 12, 0, 0
    return os.time(d)
end

local function daysSince(first)
    if not first then return nil end
    return math.max(1, math.floor((midnight(os.time()) - midnight(first)) / 86400 + 0.5))
end

-- Books finished this year, counting this one as it is marked now.
local function yearCount(path, marked)
    if not Books.hist then pcall(Books.loadHistory, Books) end
    local n, year = 0, tonumber(os.date("%Y"))
    local ok = pcall(function()
        for _, f in ipairs(Books:finished()) do
            if f.path ~= path and f.info.year == year then n = n + 1 end
        end
    end)
    if not ok then return nil end
    return n + (marked and 1 or 0)
end

-- The next book in the same folder that is not read yet (after this one, by name).
local function nextBook(path)
    local dir, name = util.splitFilePathName(path)
    dir = dir:gsub("/$", "")
    local names = {}
    local ok = pcall(function()
        for entry in lfs.dir(dir) do
            if entry:sub(1, 1) ~= "." and Books.isBookName(entry) and lfs.attributes(dir .. "/" .. entry, "mode") == "file" then
                names[#names + 1] = entry
            end
        end
    end)
    if not ok or #names < 2 then return nil end
    table.sort(names, function(a, b) return Books.sortKey(a) < Books.sortKey(b) end)
    local at = 1
    for i, n in ipairs(names) do
        if n == name then at = i end
    end
    if not Books.meta then pcall(Books.loadMeta, Books) end
    for k = 1, #names - 1 do
        local candidate = names[(at - 1 + k) % #names + 1]
        local p = dir .. "/" .. candidate
        local status, percent = "new", nil
        local okb, bi = pcall(BookList.getBookInfo, p)
        if okb and bi and bi.been_opened then
            status, percent = bi.status or "reading", bi.percent_finished
        end
        if status ~= "complete" then
            local rec = Books:brief(Books:record(p))
            rec.status, rec.percent = status, percent
            return rec
        end
    end
end

-- What is being read beside this one, the last opened first; if nothing is, the next of the folder.
-- After an article, an article.
local function whatNext(path)
    local article = Books.isArticlePath(path)
    if not Books.records then pcall(Books.scan, Books) end
    local ok, found = pcall(function()
        for _, p in ipairs(Books.read_order or {}) do
            local rec = p ~= path and Books:record(p)
            if rec and (rec.article or false) == article and lfs.attributes(p, "mode") == "file" then
                Books:info(rec)
                if rec.status == "reading" then return Books:brief(rec) end
            end
        end
    end)
    return ok and found or nextBook(path)
end

local function upper(s)
    local ok, u = pcall(function() return require("ffi/utf8proc").uppercase_dumb(s) end)
    return ok and type(u) == "string" and u or s
end

-- "ВиМ": the initials of a title, for a book without a cover (short words small).
local function initials(title)
    local out = {}
    for word in tostring(title or ""):gmatch("[^%s%p]+") do
        local ch = word:match("^[%z\1-\127\194-\244][\128-\191]*")
        local letters = #word:gsub("[\128-\191]", "")
        if ch then out[#out + 1] = (#out == 0 or letters > 2) and upper(ch) or ch end
        if #out >= 3 then break end
    end
    return table.concat(out)
end

-- The screen ----------------------------------------------------------------------------

function End:init()
    self.ui = self.plugin.ui
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self.ges_events = {
        AnyTap = { GestureRange:new{ ges = "tap", range = self.dimen } },
        AnySwipe = { GestureRange:new{ ges = "swipe", range = self.dimen } },
        AnyHold = { GestureRange:new{ ges = "hold", range = self.dimen } },
    }
    local ui = self.ui
    self.path = ui.document.file
    self.article = Books.isArticlePath(self.path)
    local props = ui.doc_props or {}
    self.title = Books.tidy(props.display_title or props.title)
    if not self.title or self.title == "" then
        self.title = Books:brief(Books:record(self.path)).title
    end
    self.authors = type(props.authors) == "string" and Books.tidyAuthors(props.authors):gsub("\n", ", ") or nil
    -- the stamp goes on now; an already finished book keeps its day
    local summary = ui.doc_settings:readSetting("summary") or {}
    self.before = { status = summary.status, modified = summary.modified }
    if summary.status ~= "complete" then
        self:mark()
    else
        self.marked = true
    end
    self.secs, self.first = bookTime(ui)
    local ok_id, id = pcall(function() return require("polka_places").bookId(ui) end)
    self.book_id = ok_id and type(id) == "string" and id ~= "" and id or nil
    self.next = whatNext(self.path)
    self:build()
end

function End:mark()
    local ui = self.ui
    ui.status:markBook(true)
    ui._polka_unmarked = nil
    self.marked = true
    Books:invalidate(self.path)
end

function End:unmark()
    local ui = self.ui
    local summary = ui.doc_settings:readSetting("summary") or {}
    summary.status = (self.before.status and self.before.status ~= "complete") and self.before.status or "reading"
    summary.modified = self.before.modified or os.date("%Y-%m-%d")
    ui.doc_settings:saveSetting("summary", summary)
    BookList.setBookInfoCacheProperty(self.path, "status", summary.status)
    ui._polka_unmarked = true -- a hand took it off: closing the book here does not put it back
    self.marked = false
    Books:invalidate(self.path)
end

-- «1 января 2027»: the day of the mark.
function End:day()
    local summary = self.ui.doc_settings:readSetting("summary") or {}
    local key = tostring(summary.modified or ""):match("^%d%d%d%d%-%d%d%-%d%d$") or os.date("%Y-%m-%d")
    return require("polka_achievements").formatDate(key, true) or key
end

-- The stamp, the book and its numbers. `tight`, a share of the air between the lines: with it the title is
-- smaller too, for a long one on a small screen.
function End:topBlock(cw, tight)
    local vg = VerticalGroup:new{ align = "center" }
    local function add(w) table.insert(vg, w) end
    local function gap(n) add(UI.vgap(UI.px(n * (tight or 1)))) end
    -- the stamp, tilted a little to the left; the page keeps its place when it is taken off
    local stamp = Art.stamp({ "ПРОЧИТАНО", self:day() }, { size = tight and 26 or 32, angle = -5, big = true, seed = Art.seed(self.path) })
    local box_h = stamp.box_h
    add(UI.OverlapGroup:new{ dimen = Geom:new{ w = cw, h = box_h }, self.marked and UI.center(cw, box_h, stamp) or UI.vgap(box_h) })
    gap(18)
    add(UI.para{ text = self.title or "", family = "serif_bold", size = tight and 25 or 30, width = cw, align = "center",
                 max_lines = tight and 2 or 3, line_height = 0.1 })
    if self.authors and self.authors ~= "" then
        gap(4)
        add(UI.text{ text = self.authors, size = 17, color = UI.C.text2, max_width = cw })
    end
    gap(20)
    local goal = tonumber(G_reader_settings:readSetting("polka_goal")) or 24
    local done, days = yearCount(self.path, self.marked), daysSince(self.first)
    local facts = {}
    if self.secs and self.secs >= 60 then facts[1] = { UI.duration(self.secs), self.article and "в статье" or "в книге" } end
    if days then facts[#facts + 1] = { string.format("%d %s", days, UI.plural(days, "день", "дня", "дней")), "с начала" } end
    if done and not self.article then facts[#facts + 1] = { string.format("%d из %d", done, goal), "за год" } end
    if #facts > 0 then add(UI.numbers(cw, facts)) end
    return vg
end

-- The rating (five stars, a tap on each) and the line to oneself.
function End:markBlock(cw, tight)
    local mark = require("polka_marks").get(self.book_id)
    local function again()
        self:build()
        UIManager:setDirty(self, "ui")
    end
    local vg = VerticalGroup:new{ align = "center" }
    if not tight then
        table.insert(vg, UI.text{ text = "Ваша оценка", size = 16, color = UI.C.text2 })
        table.insert(vg, UI.vgap(UI.px(6)))
    end
    table.insert(vg, require("polka_bookpage").stars(self.book_id, 34, 14, again))
    table.insert(vg, UI.vgap(UI.px(tight and 6 or 14)))
    if mark.line then
        table.insert(vg, UI.tap(UI.para{ text = "«" .. mark.line .. "»", family = "serif", size = 18, width = cw, align = "center", max_lines = tight and 2 or 3, line_height = 0.2 },
            function() self:editLine() end))
    else
        table.insert(vg, UI.secondary("Строчка себе на потом", cw, function() self:editLine() end, tight and { height = 42, size = 17 } or nil))
    end
    return vg
end

-- What to read next: its small cover, its name, how far it is, «Читать».
function End:nextBlock(cw)
    local rec = self.next
    local vg = VerticalGroup:new{ align = "left", UI.hline(cw), UI.vgap(UI.px(14)),
        UI.text{ text = "Дальше", size = 18, family = "sans_bold", max_width = cw }, UI.vgap(UI.px(10)) }
    local cover_w, cover_h = UI.px(50), UI.px(72)
    local cover
    if rec.article then
        cover_w, cover_h = UI.px(72), UI.px(54)
        cover = require("polka_pages").cover(rec, cover_w, cover_h)
    elseif rec.has_cover and Books:cover(rec.path, cover_w - 2, cover_h - 2) then
        cover = Covers.widget(rec, cover_w, cover_h)
    else
        local border = math.max(1, UI.px(1))
        cover = UI.FrameContainer:new{
            bordersize = border, color = UI.C.mid, background = UI.C.tint, padding = 0, margin = 0, width = cover_w, height = cover_h,
            UI.center(cover_w - 2 * border, cover_h - 2 * border, UI.text{ text = initials(rec.title), family = "serif_bold",
                size = 13, max_width = cover_w - 2 * border - UI.px(4), color = UI.C.ink }),
        }
    end
    local open = UI.primary("Читать", UI.px(112), function() self:openNext() end, { height = 48, size = 17 })
    local text_w = math.max(UI.px(40), cw - cover_w - UI.px(14) - open:getSize().w - UI.px(14))
    local state = rec.status == "reading" and (tonumber(rec.percent) or 0) > 0 and require("polka_home").progressLine(rec) or "Ещё не начата"
    local texts = VerticalGroup:new{
        align = "left",
        UI.text{ text = rec.title or rec.name, family = "sans_bold", size = 18, max_width = text_w },
        UI.vgap(UI.px(3)),
        UI.text{ text = state, size = 15, color = UI.C.text2, max_width = text_w },
    }
    local left = HorizontalGroup:new{ align = "center", cover, UI.hgap(UI.px(14)), texts }
    table.insert(vg, UI.split(cw, left, open, math.max(cover_h, open:getSize().h)))
    return vg
end

-- «Снять отметку», underlined: quiet, but within reach.
function End:stampLink(cw)
    local link = UI.text{ text = self.marked and "Снять отметку" or "Отметить прочитанной", size = 16, color = UI.C.text2 }
    local w = link:getSize().w
    return UI.center(cw, nil, UI.tap(UI.pad(VerticalGroup:new{ align = "left", link, UI.hline(w, UI.C.text2, math.max(1, UI.px(1))) },
        { left = UI.px(20), right = UI.px(20), top = UI.px(10), bottom = UI.px(10) }), function() self:toggleStamp() end))
end

function End:editLine()
    local Marks = require("polka_marks")
    local InputDialog = require("ui/widget/inputdialog")
    require("polka_keyboard").ready("ru")
    local dialog
    dialog = InputDialog:new{
        title = "Строчка себе",
        input = Marks.get(self.book_id).line or "",
        input_hint = "Одна строчка о книге",
        description = "Полка покажет её через год после того, как вы дочитали.",
        buttons = { {
            { text = "Отмена", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Сохранить", is_enter_default = true, callback = function()
                local text = dialog:getInputText()
                UIManager:close(dialog)
                Marks.write(self.book_id, text)
                G_reader_settings:flush()
                self:build()
                UIManager:setDirty(self, "ui")
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

function End:build()
    if self[1] then
        self[1]:free()
        self[1] = nil
    end
    local W, H, M = self.dimen.w, self.dimen.h, UI.px(28)
    local box = UI.px(44)
    local cross = UI.tap(UI.center(box, box, UI.glyph("close", 27)), function() self:leave() end)
    local head = VerticalGroup:new{ align = "left",
        UI.pad(UI.statusRow(W - 2 * M), { left = M, right = M, top = UI.px(4) }),
        UI.pad(UI.split(W - 2 * M + UI.px(8), UI.hgap(0), cross, box), { left = M }) }
    local room = H - head:getSize().h - UI.px(8)
    local body
    if H >= W then
        -- On one page whatever the screen is: first with less air, then without what is next.
        for _, try in ipairs{ {}, { 0.7 }, { 0.4 }, { 0.4, true } } do
            if body then body:free() end
            body = self:column(W - 2 * M, try[1], try[2])
            if body:getSize().h <= room then break end
        end
        body = UI.pad(body, { left = M, right = M })
    else
        -- turned on its side: the book on the left, what is to be done on the right
        local w = math.floor((W - 3 * M) / 2)
        local left, right
        for _, try in ipairs{ {}, { 0.4 }, { 0.4, true } } do
            if left then left:free(); right:free() end
            left = self:topBlock(w, try[1])
            right = self:column(w, try[1], try[2], true)
            if math.max(left:getSize().h, right:getSize().h) <= room then break end
        end
        body = HorizontalGroup:new{ align = "top", UI.hgap(M), left, UI.hgap(M), right }
    end
    self[1] = UI.FrameContainer:new{
        bordersize = 0, padding = 0, margin = 0, background = UI.C.paper, width = W, height = H,
        VerticalGroup:new{ align = "left", head, body },
    }
end

-- The parts under one another. `aside`: the book itself stands beside them.
function End:column(cw, tight, no_next, aside)
    local vg = VerticalGroup:new{ align = "center" }
    local function part(w, n)
        if #vg > 0 then table.insert(vg, UI.vgap(UI.px(n * (tight or 1)))) end
        table.insert(vg, w)
    end
    if not aside then part(self:topBlock(cw, tight), 0) end
    if self.book_id then part(self:markBlock(cw, tight), 20) end
    if self.next and not no_next then part(self:nextBlock(cw), 22) end
    part(self:stampLink(cw), 16)
    return vg
end

function End:toggleStamp()
    if self.marked then self:unmark() else self:mark() end
    self:build()
    UIManager:setDirty(self, "ui")
end

function End:close()
    UIManager:close(self, "full")
end

-- The book is read: to «Главная», or to the articles.
function End:leave()
    local plugin = self.plugin
    self:close()
    local tab = self.article and "articles" or "home"
    UIManager:nextTick(function() plugin:onPolkaShow(tab) end)
end

function End:openNext()
    local ui, path = self.ui, self.next and self.next.path
    if not path then return end
    self:close()
    UIManager:nextTick(function()
        if ui.document then require("apps/filemanager/filemanagerutil").openFile(ui, path) end
    end)
end

-- Taps between the buttons, swipes and holds stay here; a swipe to the right turns back to the last page.
function End:onAnyTap() return true end
function End:onAnySwipe(_, ges)
    if ges and ges.direction == "east" then self:close() end
    return true
end
function End:onAnyHold() return true end

function End:onCloseWidget()
    if self.plugin and self.plugin._end == self then self.plugin._end = nil end
    if self[1] then
        self[1]:free()
        self[1] = nil
    end
end

function End:onSetDimensions()
    self.dimen = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() }
    self:build()
    UIManager:setDirty(self, "full")
end

local M = {}

function M.show(plugin)
    if plugin._end then return end
    local w = End:new{ plugin = plugin }
    plugin._end = w
    UIManager:show(w, "full")
end

M.End = End

return M
