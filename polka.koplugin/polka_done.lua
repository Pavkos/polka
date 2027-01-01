-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: «Прочитано», one answer for all devices of the card (the site's docs/RULES.md).

It is set at the last page or by hand, and only a hand takes it off. Opening the book
elsewhere moves the place and leaves the mark, and the first day stays. KOReader keeps the
mark in the book's sidecar (summary: status, modified), so what was set or taken off on
another device is written there, in KOReader itself: the sync process only says what (adopt).

A book closed on its last page is finished too, without turning past the end for the page of
polka_end — if that page was reached by turning, not by a jump through the contents.
]]

local logger = require("logger")

local Done = {}

local function openReader()
    local ReaderUI = package.loaded["apps/reader/readerui"]
    local ui = ReaderUI and ReaderUI.instance
    return ui and ui.document and ui.doc_settings and ui or nil
end

-- What the summary becomes, or nil when it already says so.
function Done.change(summary, it)
    local s = type(summary) == "table" and summary or {}
    if not it.done then
        if s.status ~= "complete" then return nil end
        s.status = "reading"
        return s
    end
    if s.status == "complete" and (not it.day or s.modified == it.day) then return nil end
    s.status = "complete"
    -- (a day the card does not know stays unknown: today would be one book more this year)
    s.modified = it.day
    return s
end

--- What a sync brought: a list of { path, done, day }. Returns how many books changed.
function Done.adopt(list)
    if type(list) ~= "table" then return 0 end
    local lfs = require("libs/libkoreader-lfs")
    local n = 0
    for _, it in ipairs(list) do
        if type(it) == "table" and type(it.path) == "string" and lfs.attributes(it.path, "mode") == "file" then
            local ok, err = pcall(function()
                local ui = openReader()
                local open = ui and ui.document.file == it.path
                local ds = open and ui.doc_settings or require("docsettings"):open(it.path)
                local summary = Done.change(ds:readSetting("summary"), it)
                if not summary then return end
                ds:saveSetting("summary", summary)
                if not open then ds:flush() end
                require("polka_books"):invalidate(it.path)
                n = n + 1
            end)
            if not ok then logger.warn("Polka: «Прочитано» of", it.path, err) end
        end
    end
    return n
end

--- Another page is on screen. The last one counts when it was turned to from the page before it
-- (two of them with two pages side by side); `taken`: Polka went there by itself.
function Done.turned(ui, page, taken)
    page = tonumber(page)
    if not page or not ui or not ui.document then return end
    local was = not taken and ui._polka_page or nil
    if ui._polka_page == page then return end
    ui._polka_page = page
    local pages = ui.document:getPageCount()
    ui._polka_at_end = page == pages and was ~= nil and was < page and was >= page - 2 or nil
end

--- The book is being closed: on the last page it is finished.
function Done.closing(ui)
    if not ui or not ui._polka_at_end or ui._polka_unmarked then return false end
    local summary = ui.doc_settings and ui.doc_settings:readSetting("summary")
    if type(summary) ~= "table" or summary.status == "complete" or not ui.status then return false end
    ui.status:markBook(true)
    require("polka_books"):invalidate(ui.document.file)
    return true
end

return Done
