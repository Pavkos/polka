-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: library data.

Scans the books folder (two folder levels become shelves and sub-shelves), and merges what
KOReader already knows about each book: metadata and covers from the
CoverBrowser cache, progress and status from the book's sidecar, and
reading history. Nothing here writes to the books themselves.
]]

local DataStorage = require("datastorage")
local Device = require("device")
local DocSettings = require("docsettings")
local DocumentRegistry = require("document/documentregistry")
local ReadHistory = require("readhistory")
local RenderImage = require("ui/renderimage")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local ok_bl, BookList = pcall(require, "ui/widget/booklist")
if not ok_bl then BookList = nil end

local Books = {
    records = nil,      -- array of book records from the last scan
    by_path = {},       -- path -> record
    shelves = nil,      -- top-level array of { name, count, label }; books only
    articles = 0,       -- how many of the records are articles (saved pages)
    article_shelves = {}, -- the folders they are in, as shelves
    subshelves = {},   -- parent name -> second-level shelves
    root = nil,
    meta = nil,         -- path -> { title, authors, has_cover }
    cover_cache = {},   -- "path|WxH" -> bb or false
    cover_keys = {},    -- insertion order, for eviction
    pending = {},       -- path -> cover specs waiting for extraction
    requested = {},     -- path -> true once extraction was asked this session
    generation = 0,     -- bumped whenever books or their sidecars may have changed
}

local BOOK_EXT = {
    epub = true, fb2 = true, fbz = true, fb3 = true, mobi = true, azw = true, azw3 = true, prc = true,
    pdf = true, djvu = true, djv = true, cbz = true, cbr = true, cb7 = true, cbt = true,
    rtf = true, txt = true, md = true, docx = true, doc = true, odt = true, chm = true, pdb = true,
    xps = true, oxps = true, htm = true, html = true, htmlz = true,
}
-- Zipped single books KOReader opens directly ("name.fb2.zip").
local ZIPPED = { fb2 = true, epub = true, txt = true, rtf = true, md = true, htm = true, html = true }

-- Folders that never hold books on a Kindle/KOReader setup.
local SKIP_DIRS = {
    koreader = true, system = true, extensions = true, dictionaries = true, fonts = true,
    screensavers = true, linkss = true, linkfonts = true, mrpackages = true, kual = true,
    libkh = true, usbnet = true, backups = true, audible = true, ["lost+found"] = true,
    ["$recycle.bin"] = true, ["system volume information"] = true, voice = true,
}

-- A reader whose books lie among everything else it keeps, a phone above all: not looked into.
local SKIP_STORAGE = {
    android = true, dcim = true, pictures = true, movies = true, music = true, alarms = true, notifications = true,
    ringtones = true, podcasts = true, recordings = true, audiobooks = true, miui = true, whatsapp = true, screenshots = true,
}
-- What was downloaded is a book only when nobody keeps anything but books in such a file.
local DOWNLOADS = { download = true, downloads = true, ["загрузки"] = true }
local EBOOK = { epub = true, fb2 = true, fbz = true, fb3 = true, mobi = true, azw = true, azw3 = true, prc = true }

local function currentYear()
    return tonumber(os.date("%Y"))
end

-- Helpers -------------------------------------------------------------------

local function isDir(p)
    return p and lfs.attributes(p, "mode") == "directory"
end

-- util.stringLower appeared after KOReader 2025.04; the same thing by hand there.
local lower = util.stringLower or function(s)
    return require("ffi/utf8proc").lowercase(util.fixUtf8(s, "?"))
end

local function sortKey(s)
    s = lower(s or "") or ""
    return (s:gsub("ё", "е"))
end

function Books.sortKey(s) return sortKey(s) end

-- Saved pages stand apart from books. The folder is the only mark: «Статьи», where the site,
-- the phone and the bot send them, or Instapaper's, on either level of the shelves. So what was
-- saved long ago is told from books too, and moving a file to another shelf makes it a book.
local ARTICLES = { ["Статьи"] = true, ["статьи"] = true, ["instapaper"] = true }

function Books.isArticleShelf(shelf)
    for part in tostring(shelf or ""):gmatch("[^/]+") do
        if ARTICLES[part] or ARTICLES[lower(part)] then return true end
    end
    return false
end

-- The same for a file that is open, before any scan.
function Books.isArticlePath(path)
    local root = (Books.root or Books.getRoot()):gsub("/+$", "")
    if tostring(path):sub(1, #root + 1) ~= root .. "/" then return false end
    local rel = path:sub(#root + 2)
    return Books.isArticleShelf(rel:match("^([^/]+/[^/]+)/") or rel:match("^([^/]+)/"))
end

-- A book by its name alone (also used for files sent over Wi‑Fi or downloaded).
function Books.isBookName(name)
    local lname = tostring(name or ""):lower()
    local ext = lname:match("%.([%w]+)$")
    if not ext then return false end
    if ext == "zip" then
        local inner = lname:match("%.([%w]+)%.zip$")
        if not (inner and ZIPPED[inner]) then return false end
    elseif not BOOK_EXT[ext] then
        return false
    end
    return DocumentRegistry:hasProvider(lname)
end

local function isBookFile(name, path, only_books)
    if only_books then
        local lname = name:lower()
        if not EBOOK[lname:match("%.([%w]+)%.zip$") or lname:match("%.([%w]+)$") or ""] then return false end
    end
    return Books.isBookName(name) and DocumentRegistry:hasProvider(path)
end

-- Titles and authors as they come from books, the cover cache or the sidecar:
-- runs of spaces collapsed, ends trimmed («Лев  Толстой» from an FB2 with a
-- first and a last name → «Лев Толстой»). Authors keep their "\n" separators.
function Books.tidy(s)
    if type(s) ~= "string" then return s end
    -- (a no-break space, U+00A0, counts as a space too)
    s = s:gsub("\194\160", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return s
end

function Books.tidyAuthors(s)
    if type(s) ~= "string" then return s end
    local out = {}
    for line in (s .. "\n"):gmatch("([^\n]*)\n") do
        line = Books.tidy(line)
        if line ~= "" then out[#out + 1] = line end
    end
    return table.concat(out, "\n")
end

-- "Автор - Название.fb2.zip" -> "Автор", "Название"
local function parseFilename(name)
    -- "x.fb2.zip" loses both, "x.epub" one; "Толстой Л.Н. - …" keeps its dots
    local base = name:match("^(.-)%.[%w]+%.[zZ][iI][pP]$") or name:match("^(.*)%.[^%.]+$") or name
    base = base:gsub("_", " ")
    local author, title = base:match("^(.-)%s+[%-–—]%s+(.+)$")
    if author and title and #author > 0 then
        return title, author
    end
    return base, nil
end

-- Root folder ---------------------------------------------------------------

local function isStorageRoot(p)
    if not p then return true end
    p = p:gsub("/+$", "")
    return p == "" or p == "/mnt/us" or p == "/mnt/onboard" or p == "/mnt/ext1" or p == "/storage/emulated/0"
end

function Books.getRoot()
    local root = G_reader_settings:readSetting("polka_root")
    if isDir(root) then return root end
    local home = G_reader_settings:readSetting("home_dir")
    if isDir(home) and not isStorageRoot(home) then return home end
    for _, p in ipairs({ "/mnt/us/Books", "/mnt/us/books", "/mnt/us/documents", "/mnt/onboard/Books", "/mnt/ext1/Books", "/storage/emulated/0/Books" }) do
        if isDir(p) then return p end
    end
    if isDir(home) then return home end
    return Device.home_dir or lfs.currentdir()
end

-- Scanning ------------------------------------------------------------------

-- Directories walked by the last scan with their modification times. When
-- none changed, the previous walk is reused (adding or removing a file
-- changes its folder's time), which keeps reopening the shell cheap.
function Books:dirsUnchanged(root)
    if self._scan_root ~= root or not self._dirs or not self.records then return false end
    for dir, mtime in pairs(self._dirs) do
        if lfs.attributes(dir, "modification") ~= mtime then return false end
    end
    return true
end

function Books:scan()
    local root = Books.getRoot():gsub("/+$", "")
    self.root = root
    self.generation = self.generation + 1
    if self:dirsUnchanged(root) then
        for _, rec in pairs(self.by_path) do -- includes history books outside the root
            rec._info, rec._progress = nil, nil
        end
        self:loadMeta()
        self:loadHistory()
        return self.records
    end
    local records, by_path = {}, {}
    local counts, order, children = {}, {}, {}
    local articles, article_shelves, article_by_name = 0, {}, {}
    local dirs = {}
    local storage = isStorageRoot(root)

    local function walk(dir, mtime, shelf, depth)
        local ok, iter, dir_obj = pcall(lfs.dir, dir)
        if not ok or not iter then return end
        dirs[dir] = mtime
        local article = Books.isArticleShelf(shelf)
        local only_books = storage and shelf and DOWNLOADS[lower(shelf:match("^[^/]+"))]
        for name in iter, dir_obj do
            if name ~= "." and name ~= ".." and name:sub(1, 1) ~= "." then
                local path = dir .. "/" .. name
                local attr = lfs.attributes(path)
                if attr and attr.mode == "directory" then
                    if depth < 6 and not name:match("%.sdr$") and not SKIP_DIRS[name:lower()]
                            and not (storage and depth == 0 and SKIP_STORAGE[name:lower()]) then
                        local next_shelf = shelf
                        if depth == 0 then next_shelf = name
                        elseif depth == 1 then next_shelf = shelf .. "/" .. name end
                        walk(path, attr.modification, next_shelf, depth + 1)
                    end
                elseif attr and attr.mode == "file" and isBookFile(name, path, only_books) then
                    local rec = {
                        path = path, name = name, dir = dir, shelf = shelf,
                        mtime = attr.modification or 0, article = article,
                    }
                    records[#records + 1] = rec
                    by_path[path] = rec
                    if article then
                        articles = articles + 1
                        local s = article_by_name[shelf]
                        if not s then
                            s = { name = shelf, label = shelf:gsub("/", " · "), count = 0 }
                            article_by_name[shelf] = s
                            article_shelves[#article_shelves + 1] = s
                        end
                        s.count = s.count + 1
                    else
                        local key = shelf and shelf:match("^[^/]+") or ""
                        if shelf and shelf:find("/", 1, true) then
                            children[key] = children[key] or {}
                            children[key][shelf] = (children[key][shelf] or 0) + 1
                        end
                        if not counts[key] then
                            counts[key] = 0
                            order[#order + 1] = key
                        end
                        counts[key] = counts[key] + 1
                    end
                end
            end
        end
    end
    walk(root, lfs.attributes(root, "modification"), nil, 0)

    local shelves = {}
    for _, key in ipairs(order) do
        shelves[#shelves + 1] = {
            name = key ~= "" and key or nil,
            label = key ~= "" and key or "Без полки",
            count = counts[key],
        }
    end
    table.sort(shelves, function(a, b)
        if (a.name == nil) ~= (b.name == nil) then return a.name ~= nil end
        local ka, kb = sortKey(a.label), sortKey(b.label)
        if ka ~= kb then return ka < kb end
        return (a.name or "") < (b.name or "")
    end)

    local subshelves = {}
    for parent, entries in pairs(children) do
        local list = {}
        for name, count in pairs(entries) do
            list[#list + 1] = { name = name, label = name:match("^[^/]+/(.+)$"), count = count }
        end
        table.sort(list, function(a, b)
            local ka, kb = sortKey(a.label), sortKey(b.label)
            if ka ~= kb then return ka < kb end
            return a.name < b.name
        end)
        subshelves[parent] = list
    end
    table.sort(article_shelves, function(a, b)
        local ka, kb = sortKey(a.name), sortKey(b.name)
        if ka ~= kb then return ka < kb end
        return a.name < b.name
    end)
    self.records, self.by_path, self.shelves, self.subshelves = records, by_path, shelves, subshelves
    self.articles, self.article_shelves = articles, article_shelves
    self._scan_root, self._dirs = root, dirs
    self:loadMeta()
    self:loadHistory()
    return records
end

-- Metadata ------------------------------------------------------------------

function Books:bim()
    if self._bim == nil then
        local ok, BIM = pcall(require, "bookinfomanager")
        self._bim = ok and BIM or false
    end
    return self._bim or nil
end

-- One query for the whole cache instead of one per book. Rows of books whose
-- extraction was interrupted are remembered too (see requestExtraction).
function Books:loadMeta()
    local meta, tries = {}, {}
    local BIM = self:bim()
    if BIM then
        local ok, err = pcall(function()
            BIM:openDbConnection()
            local res, n = BIM.db_conn:exec(
                "SELECT directory, filename, title, authors, has_cover, ignore_meta, in_progress, series, series_index, language FROM bookinfo")
            if res and n and n > 0 then
                for i = 1, n do
                    local path = (res[1][i] or "") .. (res[2][i] or "")
                    local in_progress = tonumber(res[7][i]) or 0
                    if in_progress > 0 then
                        tries[path] = in_progress
                    elseif res[6][i] ~= "Y" then
                        -- (series and language are for the site sync, polka_websync)
                        meta[path] = { title = Books.tidy(res[3][i]), authors = Books.tidyAuthors(res[4][i]),
                                       has_cover = res[5][i] == "Y", series = Books.tidy(res[8][i]),
                                       series_index = tonumber(res[9][i]), lang = res[10][i] }
                    else
                        meta[path] = { has_cover = res[5][i] == "Y" }
                    end
                end
            end
        end)
        if not ok then logger.warn("Polka: cannot read cover cache:", err) end
    end
    self.meta, self.tries = meta, tries
end

function Books:loadHistory()
    pcall(ReadHistory.reload, ReadHistory)
    local last_read, hist = {}, {}
    for _, item in ipairs(ReadHistory.hist or {}) do
        if item.file and not item.dim and lfs.attributes(item.file, "mode") == "file" then
            if not last_read[item.file] then
                last_read[item.file] = item.time
                hist[#hist + 1] = item.file
            end
        end
    end
    self.last_read, self.hist = last_read, hist -- KOReader's own history, and it stays so
    self:orderByCard()
end

-- «Недавние» of the whole card: a book read on the Xteink or the iPhone today is the latest one
-- here too, opened here before or not. Nothing of this is written or sent anywhere.
function Books:orderByCard()
    local read_at, order, elsewhere = {}, {}, {}
    for path, t in pairs(self.last_read or {}) do read_at[path] = t end
    for path, r in pairs(require("polka_places").elsewhere()) do
        if r.t > (read_at[path] or 0) + 30 and lfs.attributes(path, "mode") == "file" then
            elsewhere[path], read_at[path] = r, r.t
        end
    end
    for path in pairs(read_at) do order[#order + 1] = path end
    table.sort(order, function(a, b)
        if read_at[a] ~= read_at[b] then return read_at[a] > read_at[b] end
        return a < b
    end)
    self.read_at, self.read_order, self.elsewhere = read_at, order, elsewhere
end

-- Returns a record for any path (even outside the books folder).
function Books:record(path)
    local rec = self.by_path[path]
    if not rec then
        local dir, name = util.splitFilePathName(path)
        rec = { path = path, name = name, dir = dir:gsub("/$", ""), mtime = lfs.attributes(path, "modification") or 0 }
        self.by_path[path] = rec
    end
    return rec
end

-- Title, authors and sort keys from the CoverBrowser cache or the file name.
-- Cheap: no file is opened.
function Books:brief(rec)
    if not rec._info then
        local m = self.meta and self.meta[rec.path]
        local title, authors = m and m.title, m and m.authors
        if not title or title == "" then
            local ftitle, fauthor = parseFilename(rec.name)
            title = ftitle
            authors = (authors and authors ~= "") and authors or fauthor
        end
        if authors then
            authors = Books.tidyAuthors(authors):gsub("\n", ", ")
        end
        rec.title, rec.authors = Books.tidy(title), authors
        if rec.article then
            -- Where the page is from: new files name the site as the series, old ones only whose it is.
            local site = m and m.series
            rec.site = site and site ~= "" and site or authors
            if rec.site and rec.site ~= authors then authors = rec.site .. " " .. (authors or "") end
        end
        rec.key_title = sortKey(title)
        rec.key_author = authors and authors ~= "" and sortKey(authors) or "\255"
        rec.key_name = sortKey(rec.name)
        rec.has_cover = m and m.has_cover
        rec.last_read = self.read_at and self.read_at[rec.path]
        rec._info = true
    end
    return rec
end

-- brief() plus status and progress from the book's sidecar. The sidecar is read
-- once per KOReader session (KOReader's own BookList cache, which KOReader
-- updates itself when a book is closed), so call it for books on screen.
function Books:info(rec)
    self:brief(rec)
    if not rec._progress then
        local status, percent = "new", nil
        if BookList then
            local ok, bi = pcall(BookList.getBookInfo, rec.path)
            if ok and bi and bi.been_opened then
                status = bi.status or "reading"
                percent = bi.percent_finished
            end
        elseif DocSettings:hasSidecarFile(rec.path) then
            local ds = DocSettings:open(rec.path)
            local summary = ds:readSetting("summary")
            status = summary and summary.status or "reading"
            percent = ds:readSetting("percent_finished")
        end
        if status == "complete" then percent = 1
        elseif status == "reading" and not percent then status = "new" end -- settings without a place: never opened here
        rec.status, rec.percent = status, percent
        rec._progress = true
    end
    return rec
end

-- Forget cached progress (after a status change, or when coming back from a book).
function Books:invalidate(path)
    self.generation = self.generation + 1
    -- FAT keeps file times to 2 s: a quick second change could look unchanged.
    if path and self._finish then self._finish[path] = nil end
    local rec = path and self.by_path[path]
    if rec then
        rec._progress = nil
    end
    if BookList and path then pcall(BookList.resetBookInfoCache, path) end
end

-- Current and recent books ----------------------------------------------------
-- (Books alone: an article opened last does not push the book off the first page.)

function Books:current()
    local last
    for _, path in ipairs(self.read_order or {}) do
        local rec = self:record(path)
        if not rec.article then
            self:info(rec)
            if rec.status ~= "complete" and rec.status ~= "abandoned" then return rec end
            last = last or (rec.status == "complete" and rec or nil)
        end
    end
    return last
end

-- The book that came last and was not opened anywhere yet: for three days it stands next to the one being
-- read. One, so that a whole library copied here does not push out what is being read.
local NEW_DAYS = 3
function Books:newcomer()
    local now, best = os.time(), nil
    for _, rec in ipairs(self.records or {}) do
        if not rec.article and not self.read_at[rec.path] and now - rec.mtime < NEW_DAYS * 86400
                and (not best or rec.mtime > best.mtime) then best = rec end
    end
    return best
end

function Books:recent(limit, exclude)
    -- what has just come stands first, next to the book being read: here one looks for what was just sent
    local new, out = self:newcomer(), {}
    if new and new.path ~= exclude and limit > 0 then out[1] = self:info(new) end
    for _, path in ipairs(self.read_order or {}) do
        if #out >= limit then break end
        local rec = path ~= exclude and self:record(path)
        if rec and not rec.article and self:info(rec).status ~= "abandoned" then out[#out + 1] = self:info(rec) end
    end
    return out
end

-- Articles still to read, the ones opened or saved last first.
function Books:unreadArticles(limit)
    local out = {}
    if self.articles == 0 then return out end
    local list = self:list("*", "title", nil, nil, true)
    local function when(rec) return math.max(rec.last_read or 0, rec.mtime) end
    table.sort(list, function(a, b)
        local ta, tb = when(a), when(b)
        if ta ~= tb then return ta > tb end
        return a.path < b.path
    end)
    for _, rec in ipairs(list) do
        self:info(rec)
        if rec.status ~= "complete" and rec.status ~= "abandoned" then
            out[#out + 1] = rec
            if #out >= limit then break end
        end
    end
    return out
end

-- Library listing -----------------------------------------------------------

Books.SORTS = {
    { id = "recent", label = "Недавние" },
    { id = "title", label = "Название" },
    { id = "author", label = "Автор" },
    { id = "added", label = "Сначала новые" },
    { id = "progress", label = "Прогресс" },
}
-- For articles «Сначала новые» comes first: the newest above, what is read below.
Books.ARTICLE_SORTS = {
    { id = "added", label = "Сначала новые" },
    { id = "recent", label = "Недавние" },
    { id = "title", label = "Название" },
    { id = "author", label = "Издание" },
    { id = "progress", label = "Прогресс" },
}

function Books.shelfParent(shelf)
    return type(shelf) == "string" and shelf ~= "*" and shelf:match("^[^/]+") or nil
end

function Books:childShelves(shelf)
    return self.subshelves[Books.shelfParent(shelf)] or {}
end

Books.FILTERS = {
    { id = "all", label = "Все" }, { id = "reading", label = "Читаю" }, { id = "new", label = "Не начаты" },
    { id = "complete", label = "Прочитано" }, { id = "almost", label = "Почти дочитал" }, { id = "abandoned", label = "Отложены" },
}

local function matches(rec, filter)
    local pct = tonumber(rec.percent) or 0
    if rec.status == "abandoned" then return filter == "abandoned" end
    if rec.status == "complete" then return filter == "complete" end
    if rec.status == "new" then return filter == "new" end
    return filter == "reading" or (filter == "almost" and pct >= 0.8)
end

-- Books, or with `articles` the saved pages: never both in one list.
function Books:list(shelf, sort_id, query, filter, articles)
    local out = {}
    local q = query and query ~= "" and sortKey(query) or nil
    articles = articles and true or false
    for _, rec in ipairs(self.records or {}) do
        if (rec.article or false) == articles and (shelf == nil or shelf == "*" or rec.shelf == shelf or (shelf == "" and rec.shelf == nil)
                or (shelf ~= "" and rec.shelf and rec.shelf:sub(1, #shelf + 1) == shelf .. "/")) then
            self:brief(rec)
            if not q or rec.key_title:find(q, 1, true) or rec.key_author:find(q, 1, true)
                    or rec.key_name:find(q, 1, true) then
                -- Default browsing must never open every book's sidecar.
                if not filter or filter == "all" or matches(self:info(rec), filter) then
                    out[#out + 1] = rec
                end
            end
        end
    end
    local function byTitle(a, b)
        if a.key_title ~= b.key_title then return a.key_title < b.key_title end
        return a.path < b.path
    end
    if sort_id == "title" then
        table.sort(out, byTitle)
    elseif sort_id == "author" then
        table.sort(out, function(a, b)
            if a.key_author ~= b.key_author then return a.key_author < b.key_author end
            return byTitle(a, b)
        end)
    elseif sort_id == "added" then
        -- An article that is read goes below (a page never opened has no sidecar to parse).
        if articles then for _, rec in ipairs(out) do self:info(rec) end end
        table.sort(out, function(a, b)
            if articles and (a.status == "complete") ~= (b.status == "complete") then return b.status == "complete" end
            if a.mtime ~= b.mtime then return a.mtime > b.mtime end
            return byTitle(a, b)
        end)
    elseif sort_id == "progress" then
        for _, rec in ipairs(out) do self:info(rec) end -- needs every sidecar (once per session)
        local rank = { reading = 1, abandoned = 2, new = 3, complete = 4 }
        table.sort(out, function(a, b)
            local ra, rb = rank[a.status] or 3, rank[b.status] or 3
            if ra ~= rb then return ra < rb end
            if ra == 1 and (a.percent or 0) ~= (b.percent or 0) then return (a.percent or 0) > (b.percent or 0) end
            return byTitle(a, b)
        end)
    else -- recent: by the last thing that happened to a book, it was read (on any device) or it came here
        local function when(rec) return math.max(rec.last_read or 0, rec.mtime or 0) end
        table.sort(out, function(a, b)
            local ta, tb = when(a), when(b)
            if ta ~= tb then return ta > tb end
            return byTitle(a, b) -- equal timestamps still need a total, deterministic order
        end)
    end
    return out
end

-- One browsing visit keeps its order, even when cover extraction discovers a
-- different metadata title. Covers/captions refresh in place; re-entering the
-- library, changing its filters, or rescanning files creates a fresh ordering.
function Books:libraryList(view)
    local order = view._order
    if not order or order.records ~= self.records or order.shelf ~= view.shelf or order.articles ~= view.articles
            or order.sort ~= view.sort or order.query ~= view.query or order.filter ~= view.filter
            or (view.filter and view.filter ~= "all" and order.generation ~= self.generation) then
        order = { records = self.records, shelf = view.shelf, sort = view.sort, query = view.query,
                  filter = view.filter, articles = view.articles, generation = self.generation,
                  items = self:list(view.shelf, view.sort, view.query, view.filter, view.articles) }
        view._order = order
    end
    return order.items
end

-- What the book's sidecar says about its status, when it was last set (for
-- finished books: the day it was finished), its language, size, checksum
-- and its highlights (for the quotes screen). Parsed once and kept until
-- the sidecar file changes.
function Books:finishInfo(path)
    self._finish = self._finish or {}
    local sidecar = DocSettings:findSidecarFile(path)
    local mtime = sidecar and lfs.attributes(sidecar, "modification")
    local c = self._finish[path]
    if not c or c.mtime ~= mtime then
        c = { mtime = mtime }
        if sidecar then
            local ok, ds = pcall(DocSettings.open, DocSettings, path)
            if ok and ds then
                local summary = ds:readSetting("summary")
                c.status = type(summary) == "table" and summary.status or nil
                c.percent = tonumber(ds:readSetting("percent_finished"))
                local modified = type(summary) == "table" and summary.modified
                c.date = type(modified) == "string" and modified:match("^%d%d%d%d%-%d%d%-%d%d") or nil
                c.year = c.date and tonumber(c.date:sub(1, 4))
                local props = ds:readSetting("doc_props")
                if type(props) == "table" then
                    c.lang = type(props.language) == "string" and props.language or nil
                    c.authors = type(props.authors) == "string" and Books.tidyAuthors(props.authors) or nil
                end
                local stats = ds:readSetting("stats")
                c.pages = tonumber(ds:readSetting("doc_pages")) or (type(stats) == "table" and tonumber(stats.pages)) or nil
                c.md5 = ds:readSetting("partial_md5_checksum")
                c.copy = ds:readSetting("polka_copy")
                c.quotes = Books.quotesFrom(ds:readSetting("annotations"))
                c.bookmarks = Books.bookmarksFrom(ds:readSetting("annotations"))
            end
        end
        self._finish[path] = c
    end
    return c
end

-- Highlights (with their notes) from a sidecar's "annotations"; page
-- bookmarks without text are not quotes.
function Books.quotesFrom(annotations)
    if type(annotations) ~= "table" then return nil end
    local out = {}
    for i, a in ipairs(annotations) do
        if type(a) == "table" and a.drawer and type(a.text) == "string" and a.text:match("%S") then
            out[#out + 1] = {
                text = a.text,
                note = type(a.note) == "string" and a.note:match("%S") and a.note or nil,
                chapter = type(a.chapter) == "string" and a.chapter or nil,
                datetime = type(a.datetime) == "string" and a.datetime or "",
                page = a.page, pos0 = a.pos0, pos1 = a.pos1, pageno = tonumber(a.pageno),
                order = i,
            }
        end
    end
    return out
end

-- Page bookmarks from the same list: the entries nothing is drawn for.
function Books.bookmarksFrom(annotations)
    if type(annotations) ~= "table" then return nil end
    local out = {}
    for i, a in ipairs(annotations) do
        if type(a) == "table" and not a.drawer and a.page then
            out[#out + 1] = {
                note = type(a.note) == "string" and a.note:match("%S") and a.note or nil,
                chapter = type(a.chapter) == "string" and a.chapter ~= "" and a.chapter or nil,
                datetime = type(a.datetime) == "string" and a.datetime or "",
                page = a.page, pageno = tonumber(a.pageno), order = i, bookmark = true,
            }
        end
    end
    return out
end

-- Every book from the reading history marked as finished, the most recently
-- finished first: { path, date = "YYYY-MM-DD" or nil, info = finishInfo }. Saved pages are
-- not books: the goal, the year and the card do not count them.
-- Checked again only when books may have changed (a new scan, a status change).
function Books:finished()
    if self._fin_list and self._fin_gen == self.generation then
        return self._fin_list
    end
    local out = {}
    for i, path in ipairs(self.hist or {}) do
        local f = self:finishInfo(path)
        if f.status == "complete" and not Books.isArticlePath(path) then
            out[#out + 1] = { path = path, date = f.date, info = f, order = i }
        end
    end
    table.sort(out, function(a, b)
        if a.date ~= b.date then
            if a.date and b.date then return a.date > b.date end
            return a.date ~= nil
        end
        return a.order < b.order -- same day: the one opened last first
    end)
    self._fin_list, self._fin_gen = out, self.generation
    self._warmed = true
    return out
end

-- Whether the sidecars of the whole history were read in this session. Reading them takes a second or so on
-- a reader with a hundred books behind it: too long to wait for at the start (polka_totals, polka_shell).
function Books:warmed()
    return self._warmed or #(self.hist or {}) <= 4
end

-- How many books were marked as read this year.
function Books:finishedThisYear()
    local n, year = 0, currentYear()
    for _, f in ipairs(self:finished()) do
        if f.info.year == year then n = n + 1 end
    end
    return n
end

-- Idle work: reads a few more history sidecars ahead of the statistics
-- screen. Returns true while some remain.
function Books:warmFinished(count)
    local hist = self.hist or {}
    if self._warm_gen ~= self.generation then
        self._warm_gen, self._warm_pos = self.generation, 1
    end
    local last = math.min(#hist, self._warm_pos + count - 1)
    for i = self._warm_pos, last do
        self:finishInfo(hist[i])
    end
    self._warm_pos = last + 1
    if self._warm_pos <= #hist then return true end
    self._warmed = true
    return false
end

-- Statistics for one book (reading time and pages from the statistics plugin).
function Books:readingStats(rec)
    local db = DataStorage:getSettingsDir() .. "/statistics.sqlite3"
    if lfs.attributes(db, "mode") ~= "file" then return nil end
    self._md5 = self._md5 or {}
    local md5 = self._md5[rec.path]
    if not md5 then
        md5 = util.partialMD5(rec.path)
        if not md5 then return nil end
        self._md5[rec.path] = md5
    end
    local ok, res = pcall(function()
        local SQ3 = require("lua-ljsqlite3/init")
        local conn = SQ3.open(db, "ro")
        local stmt = conn:prepare("SELECT total_read_time, total_read_pages, pages FROM book WHERE md5 = ? ORDER BY last_open DESC LIMIT 1")
        local row = stmt:bind(md5):step()
        local r
        if row then
            r = { time = tonumber(row[1]) or 0, pages_read = tonumber(row[2]) or 0, pages = tonumber(row[3]) or 0 }
        end
        stmt:close()
        conn:close()
        return r
    end)
    if ok then return res end
end

-- Estimated time to finish, from this book's own reading pace.
function Books:timeLeft(rec)
    local pct = rec.percent
    if not pct or pct <= 0 or pct >= 1 then return nil end
    local s = self:readingStats(rec)
    if not s or s.pages_read < 5 or s.time <= 0 or s.pages <= 0 then return nil end
    local per_page = s.time / s.pages_read
    return math.max(60, (1 - pct) * s.pages * per_page)
end

-- Covers --------------------------------------------------------------------

local MAX_COVERS = 48

-- Least-recently-used order of cache keys (at most MAX_COVERS, so linear scans are fine).
local function touch(self, key)
    local keys = self.cover_keys
    for i = #keys, 1, -1 do
        if keys[i] == key then
            table.remove(keys, i)
            break
        end
    end
    keys[#keys + 1] = key
end

-- Cached covers are only forgotten here, never freed: a widget on screen may
-- still be drawing one. Their GC finalizer frees them; freeCovers() frees the
-- rest once the shell (and every widget using them) is gone.
function Books:cacheCover(key, bb)
    self.cover_cache[key] = bb
    touch(self, key)
    while #self.cover_keys > MAX_COVERS do
        local old = table.remove(self.cover_keys, 1)
        self.cover_cache[old] = nil
    end
end

function Books:dropCovers(path)
    local prefix = path .. "|"
    local keys = self.cover_keys
    for i = #keys, 1, -1 do
        if keys[i]:sub(1, #prefix) == prefix then
            self.cover_cache[keys[i]] = nil
            table.remove(keys, i)
        end
    end
end

-- Returns a blitbuffer that fits w x h (aspect kept), or nil (use a placeholder).
-- A cached thumbnail smaller than w x h is simply scaled up: re-extracting it
-- in the background could be interrupted when the book is opened.
function Books:cover(path, w, h)
    local key = path .. "|" .. w .. "x" .. h
    local cached = self.cover_cache[key]
    if cached ~= nil then
        touch(self, key)
        return cached or nil
    end
    local BIM = self:bim()
    if not BIM then return nil end
    local ok, info = pcall(BIM.getBookInfo, BIM, path, true)
    if not ok then
        logger.warn("Polka: getBookInfo failed for", path, info)
        return nil
    end
    if not info then
        self:requestExtraction(path, w, h)
        return nil
    end
    if info.cover_bb and info.ignore_cover ~= "Y" then
        local cw, ch = BIM.getCachedCoverSize(info.cover_w, info.cover_h, w, h)
        local bb = RenderImage:scaleBlitBuffer(info.cover_bb, cw, ch, true)
        self:cacheCover(key, bb)
        return bb
    end
    if info.cover_bb then info.cover_bb:free() end
    self:cacheCover(key, false)
    return nil
end

-- CoverBrowser gives up on a book after 3 interrupted attempts (opening a
-- book stops its background job). Polka leaves the last attempt to it.
function Books:requestExtraction(path, w, h)
    if self.requested[path] then return end
    if self.tries and (self.tries[path] or 0) >= 2 then return end
    local cur = self.pending[path]
    if not cur or cur.max_cover_w < w then
        self.pending[path] = { max_cover_w = w, max_cover_h = h }
    end
end

-- A list without covers still wants the names from inside the files, not the files' own.
function Books:wantMeta(rec)
    if self:bim() and not (self.meta and self.meta[rec.path]) then self:requestExtraction(rec.path, 240, 360) end
end

-- Hands queued books to CoverBrowser's background extractor, then polls the
-- cache and calls on_update() when new covers arrive.
function Books:flushExtraction(on_update)
    local BIM = self:bim()
    if not BIM or not next(self.pending) then return end
    -- Never interrupt an extraction already running (CoverBrowser's or ours):
    -- books interrupted three times end up marked as unreadable.
    if BIM:isExtractingInBackground() then
        if not self._retry then
            self._retry = function()
                self._retry = nil
                local ok_retry, err = pcall(self.flushExtraction, self, on_update)
                if not ok_retry then logger.warn("Polka: cover extraction:", err) end
            end
            UIManager:scheduleIn(3, self._retry)
        end
        return
    end
    local files = {}
    for path, specs in pairs(self.pending) do
        files[#files + 1] = { filepath = path, cover_specs = specs }
        self.requested[path] = true
    end
    self.pending = {}
    if #files == 0 then return end
    local ok, started = pcall(BIM.extractInBackground, BIM, files)
    if not ok or started == false then -- error, or the subprocess could not be forked
        for _, f in ipairs(files) do self.requested[f.filepath] = nil end
        return
    end
    local waiting = {}
    for _, f in ipairs(files) do waiting[f.filepath] = true end
    self._polls = self._polls or {}
    local tries = 0
    local poll
    local step
    poll = function()
        local ok_poll, err = pcall(step)
        if not ok_poll then logger.warn("Polka: cover poll:", err) end
    end
    step = function()
        self._polls[poll] = nil
        tries = tries + 1
        local got = false
        for p in pairs(waiting) do
            local ok2, info = pcall(BIM.getBookInfo, BIM, p, false)
            if ok2 and info then
                waiting[p] = nil
                got = true
                self:dropCovers(p)
                if self.meta then
                    self.meta[p] = { title = info.title, authors = info.authors, has_cover = info.has_cover == "Y",
                                     series = info.series, series_index = tonumber(info.series_index), lang = info.language }
                end
                local rec = self.by_path[p]
                if rec then rec._info = nil end
            end
        end
        if got and on_update then
            local ok3, err3 = pcall(on_update)
            if not ok3 then logger.warn("Polka: cover update:", err3) end
        end
        if next(waiting) then
            if tries < 40 then
                self._polls[poll] = true
                UIManager:scheduleIn(1.5, poll)
            else
                -- Gave up (interrupted or very slow): allow asking again later.
                for p in pairs(waiting) do self.requested[p] = nil end
            end
        end
    end
    self._polls[poll] = true
    UIManager:scheduleIn(1.5, poll)
end

function Books:stopPolling()
    for poll in pairs(self._polls or {}) do
        UIManager:unschedule(poll)
    end
    self._polls = {}
    if self._retry then
        UIManager:unschedule(self._retry)
        self._retry = nil
    end
    -- Books still being extracted may be asked for again next time.
    self.requested = {}
end

-- Only call once nothing on screen uses the covers any more.
function Books:freeCovers()
    for k, bb in pairs(self.cover_cache) do
        if bb then bb:free() end
        self.cover_cache[k] = nil
    end
    self.cover_keys = {}
end

return Books
