-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: «Книга» — what can be done with a book, the same list everywhere after a long press.

«Прочитано» is set and taken off here, and «Отложить» takes the book out of what is being read.
«Убрать» removes the file alone: the place, the quotes and the time stay, in the book's settings on
this reader and with the card, and come back with the same file.
]]

local DocSettings = require("docsettings")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local filemanagerutil = require("apps/filemanager/filemanagerutil")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")

local Books = require("polka_books")
local Covers = require("polka_covers")
local Dev = require("polka_device")
local Marks = require("polka_marks")
local Pages = require("polka_pages")
local Places = require("polka_places")
local UI = require("polka_ui")

local Page = {}

function Page.pageTitle(shell)
    local o = shell.page.opts
    if o.view == "mark" then return "Оценка" end
    return Books.isArticlePath(o.path) and "Статья" or "Книга"
end

-- The book's id: what its settings remember, or the file's own.
local function bookId(path)
    local id = Books:finishInfo(path).md5
    return id or require("util").partialMD5(path)
end

--- Sets «Прочитано», «Отложена» or takes them off (status nil).
function Page.setStatus(path, status)
    local ds = DocSettings:open(path)
    local summary = ds:readSetting("summary")
    if type(summary) ~= "table" then summary = {} end
    summary.status = status or "reading"
    summary.modified = os.date("%Y-%m-%d")
    ds:saveSetting("summary", summary)
    ds:flush()
    Books:invalidate(path)
end

--- Removes the file; what was read, marked and written stays in its settings (`.sdr`).
function Page.remove(path)
    local ok, err = os.remove(path)
    if not ok then return false, err end
    pcall(function() require("readhistory"):fileDeleted(path) end)
    pcall(function() require("readcollection"):removeItem(path) end)
    Books.by_path[path] = nil
    Books:invalidate(path)
    Books:scan()
    return true
end

local function confirmRemove(shell, rec)
    local Sheet = require("polka_sheet")
    Sheet:new{
        title = Dev.t("Убрать с Kindle?"),
        body = "«" .. (rec.title or rec.name) .. "»\n\nМесто, цитаты и время чтения останутся. Если вернуть тот же файл, книга откроется там же.",
        buttons = {
            { text = "Убрать", primary = true, callback = function()
                local ok, err = Page.remove(rec.path)
                if ok then
                    shell:closePage()
                else
                    logger.warn("Polka: cannot remove", rec.path, err)
                    Sheet:new{ title = "Не получилось убрать книгу", body = "Файл защищён или занят. Его можно удалить с компьютера по USB.", buttons = { { text = "Понятно" } } }:show()
                end
            end },
            { text = "Отмена" },
        },
    }:show()
end

local function starsText(mark)
    if not mark.rating then return nil end
    return string.rep("★", mark.rating) .. string.rep("☆", 5 - mark.rating)
end

--- Five stars, a tap on each; the same one again takes the rating away.
function Page.stars(id, size, gap, on_change)
    local mark = Marks.get(id)
    local row = HorizontalGroup:new{ align = "center" }
    for n = 1, 5 do
        local star = UI.glyph((mark.rating or 0) >= n and "star_full" or "star_big", size)
        table.insert(row, UI.tap(UI.center(UI.px(size + gap), UI.px(size + 8), star), function()
            Marks.rate(id, mark.rating ~= n and n or nil)
            G_reader_settings:flush()
            on_change()
        end))
    end
    return row
end

--- The line to oneself, in KOReader's own editor.
function Page.editLine(id, on_change)
    local InputDialog = require("ui/widget/inputdialog")
    local dialog
    dialog = InputDialog:new{
        title = "Строчка себе",
        input = Marks.get(id).line or "",
        input_hint = "Одна строчка о книге",
        description = "Полка покажет её через год после того, как вы дочитали.",
        buttons = { {
            { text = "Отмена", id = "close", callback = function() UIManager:close(dialog) end },
            { text = "Сохранить", is_enter_default = true, callback = function()
                local text = dialog:getInputText()
                UIManager:close(dialog)
                Marks.write(id, text)
                G_reader_settings:flush()
                on_change()
            end },
        } },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

local function markView(shell, rec, cw)
    local id = bookId(rec.path)
    local function again() if shell.shown then shell:refresh("ui") end end
    local mark = Marks.get(id)
    local vg = VerticalGroup:new{ align = "center", UI.vgap(UI.px(30)),
        UI.para{ text = rec.title or rec.name, family = "serif_bold", size = 28, width = cw, align = "center", max_lines = 3, line_height = 0.1 } }
    if rec.authors and rec.authors ~= "" then table.insert(vg, UI.text{ text = rec.authors, size = 16, color = UI.C.text2, max_width = cw }) end
    table.insert(vg, UI.vgap(UI.px(28)))
    table.insert(vg, Page.stars(id, 44, 14, again))
    table.insert(vg, UI.vgap(UI.px(28)))
    if mark.line then
        table.insert(vg, UI.para{ text = "«" .. mark.line .. "»", family = "serif", size = 20, width = cw, align = "center", max_lines = 5, line_height = 0.25 })
        table.insert(vg, UI.vgap(UI.px(18)))
    end
    table.insert(vg, UI.secondary(mark.line and "Изменить строчку" or "Строчка себе на потом", cw, function() Page.editLine(id, again) end))
    return vg
end

-- «Описание и данные файла»: KOReader's own page about the book.
local function info(shell, path)
    local button = filemanagerutil.genBookInformationButton(DocSettings:hasSidecarFile(path) and DocSettings:open(path) or path, nil, function() end)
    if button and button.callback then button.callback() end
end

-- The cover, the name, how far it is read, «Читать».
local function head(shell, rec, cw)
    local path = rec.path
    local article = Books.isArticlePath(path)
    local remote = Places.displaySnapshot()(rec)
    local done = rec.status == "complete"
    local vg = VerticalGroup:new{ align = "left", UI.vgap(UI.px(10)) }
    local cover_w, cover_h = UI.px(128), UI.px(190)
    local cover
    if article then
        cover_w, cover_h = UI.px(160), UI.px(120)
        cover = Pages.cover(rec, cover_w, cover_h)
    else
        cover_w = Covers.fittedWidth(rec, cover_w, cover_h)
        cover = Covers.widget(rec, cover_w, cover_h)
    end
    local w = cw - cover_w - UI.px(22)
    local text = VerticalGroup:new{ align = "left",
        UI.para{ text = rec.title or rec.name, family = "serif_bold", size = 28, width = w, max_lines = 3, line_height = 0.08 } }
    local who = article and rec.site or rec.authors
    if who and who ~= "" then table.insert(text, UI.text{ text = who, size = 15, color = UI.C.text2, max_width = w }) end
    table.insert(text, UI.vgap(UI.px(8)))
    table.insert(text, UI.bar(w, UI.px(5), done and 1 or remote and remote.percent or rec.percent or 0))
    table.insert(text, UI.vgap(UI.px(4)))
    table.insert(text, UI.text{ text = require("polka_home").progressLine(rec, remote), size = 15, color = UI.C.text2, max_width = w })
    table.insert(vg, HorizontalGroup:new{ align = "bottom", cover, UI.hgap(UI.px(22)), text })
    table.insert(vg, UI.vgap(UI.px(16)))
    table.insert(vg, UI.primary("Читать", cw, function() shell:openBook(path) end))
    return vg
end

-- What can be done with it. `room`: as high as the list may be.
local function actions(shell, rec, cw, room)
    local path = rec.path
    local article = Books.isArticlePath(path)
    local done, later = rec.status == "complete", rec.status == "abandoned"
    local function change(status)
        return function()
            Page.setStatus(path, status)
            shell:refresh("ui")
        end
    end
    local mark, quotes = Marks.get(bookId(path)), Books:finishInfo(path).quotes or {}
    local all = {
        { icon = "info", title = article and "О статье" or "О книге", note = "Описание и данные файла", cb = function() info(shell, path) end },
        { icon = "check", title = done and "Снять отметку «Прочитано»" or "Отметить прочитанной", right = false,
          note = done and "Место в книге останется" or "Снять можно здесь же", cb = change(not done and "complete" or nil) },
        #quotes > 0 and { icon = "quote", title = "Цитаты", note = UI.quotes(#quotes), cb = function() require("polka_quotes").ofBook(shell, path) end },
        { icon = "star", title = "Оценка и строчка себе", note = starsText(mark) or mark.line or "Пока без оценки",
          cb = function() shell:openPage("book", { path = path, view = "mark" }) end },
        { icon = "later", title = later and "Вернуть в чтение" or "Отложить", right = false,
          note = later and "Сейчас книга среди отложенных" or "Уйдёт с главной, найдётся в фильтре", cb = change(not later and "abandoned" or nil) },
        { icon = "trash", title = Dev.t("Убрать с Kindle"), note = "Место, цитаты и время чтения останутся", right = false,
          cb = function() confirmRemove(shell, rec) end },
    }
    local rows = {}
    for _, r in ipairs(all) do if r then rows[#rows + 1] = r end end
    return UI.list(cw, rows, room)
end

local function bookView(shell, rec, W, H, M)
    if W > H then -- on its side: the book on the left, what to do with it on the right
        local w = math.floor((W - 3 * M) / 2)
        return HorizontalGroup:new{ align = "top", UI.hgap(M), head(shell, rec, w), UI.hgap(M), actions(shell, rec, w, H) }
    end
    local cw = W - 2 * M
    local top = head(shell, rec, cw)
    local gap = UI.px(6)
    return UI.pad(VerticalGroup:new{ align = "left", top, UI.vgap(gap), actions(shell, rec, cw, H - top:getSize().h - gap) }, { left = M, right = M })
end

function Page.buildPage(shell, id, W, H)
    local M = shell:margin()
    local o = shell.page.opts
    if lfs.attributes(o.path, "mode") ~= "file" then
        UIManager:nextTick(function() if shell.shown and shell.page and shell.page.opts == o then shell:closePage() end end)
        return UI.vgap(UI.px(10))
    end
    local rec = Books:info(Books:record(o.path))
    if o.view == "mark" then return UI.pad(markView(shell, rec, W - 2 * M), { left = M, right = M }) end
    return bookView(shell, rec, W, H, M)
end

return Page
