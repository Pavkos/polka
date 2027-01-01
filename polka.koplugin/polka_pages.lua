-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: the covers of articles.

An article's cover lies on its side, 4:3: the picture of its page, cut from the middle, or the
name of the place it is from. Pictures are decoded in a process of their own and kept small in
KOReader's cache folder: the library opens at once, and the next time they are there already.
]]

local Blitbuffer = require("ffi/blitbuffer")
local CenterContainer = require("ui/widget/container/centercontainer")
local DataStorage = require("datastorage")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local ImageWidget = require("ui/widget/imagewidget")
local RenderImage = require("ui/renderimage")
local UIManager = require("ui/uimanager")
local ffiutil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local util = require("util")

local Books = require("polka_books")
local Picture = require("polka_picture")
local UI = require("polka_ui")

local Pages = { wanted = {} }

local DIR = DataStorage:getDataDir() .. "/cache/polka-pages"
local KEEP = 400              -- small pictures on the disk; the oldest go first
local MAX_PIXELS = 12000000   -- a bigger picture is not decoded (memory)

-- The small picture of this very file at this size; an empty one: there is no picture in it.
local function fileOf(path, w, h)
    local a = lfs.attributes(path) or {}
    return string.format("%s/%s-%dx%d.png", DIR, require("ffi/sha2").md5(path .. "|" .. (a.size or 0) .. "|" .. (a.modification or 0)), w, h)
end

-- Cut to w x h from the middle.
local function small(data, w, h)
    if Picture.type(data) == "image/jpeg" then
        local iw, ih = Picture.jpegSize(data)
        if not iw or iw * ih > MAX_PIXELS then return nil end
    end
    local bb = RenderImage:renderImageData(data, #data)
    if not bb then return nil end
    local bw, bh = bb:getWidth(), bb:getHeight()
    local scale = math.max(w / bw, h / bh)
    local cw, ch = math.min(bw, math.max(1, math.floor(w / scale + 0.5))), math.min(bh, math.max(1, math.floor(h / scale + 0.5)))
    if cw < bw or ch < bh then
        local cut = Blitbuffer.new(cw, ch, bb:getType())
        cut:blitFrom(bb, 0, 0, math.floor((bw - cw) / 2), math.floor((bh - ch) / 2), cw, ch)
        bb:free()
        bb = cut
    end
    return RenderImage:scaleBlitBuffer(bb, w, h, true)
end

local function make(job)
    local data = job.path:lower():match("%.epub$") and Picture.ofEpub(job.path, true)
    local bb = data and small(data, job.w, job.h)
    local part = job.file .. ".part"
    if bb then
        bb:writePNG(part)
        bb:free()
    else
        local f = io.open(part, "wb")
        if f then f:close() end
    end
    os.rename(part, job.file)
end

local function prune()
    local files = {}
    for name in lfs.dir(DIR) do
        local file = DIR .. "/" .. name
        if lfs.attributes(file, "mode") == "file" then files[#files + 1] = { file, lfs.attributes(file, "modification") or 0 } end
    end
    if #files <= KEEP then return end
    table.sort(files, function(a, b) return a[2] < b[2] end)
    for i = 1, #files - KEEP * 3 / 4 do os.remove(files[i][1]) end
end

-- The picture of an article as a blitbuffer of exactly w x h, or nil: none, or not made yet.
function Pages.picture(path, w, h)
    local key = path .. "|page" .. w .. "x" .. h
    local bb = Books.cover_cache[key]
    if bb == nil then
        local file = fileOf(path, w, h)
        local size = lfs.attributes(file, "size")
        if not size then
            if not (Pages.failed and Pages.failed[path]) then
                Pages.wanted[#Pages.wanted + 1] = { path = path, w = w, h = h, file = file }
            end
            return nil
        end
        bb = size > 0 and RenderImage:renderImageFile(file) or false
    end
    Books:cacheCover(key, bb)
    return bb or nil
end

-- The cover of an article, w x h with its hairline frame.
function Pages.cover(rec, w, h)
    local border = UI.px(1)
    local iw, ih = w - 2 * border, h - 2 * border
    local bb = Pages.picture(rec.path, iw, ih)
    local content, tint
    if bb then
        content = ImageWidget:new{ image = bb, image_disposable = false, width = iw, height = ih }
    else
        -- The same shade for the same place, every time.
        local name = rec.site and rec.site ~= "" and rec.site or rec.title or rec.name
        local sum = 0
        for i = 1, #name do sum = sum + name:byte(i) end
        local dark = sum % 2 == 1
        tint = dark and Blitbuffer.Color8(0x3B) or UI.C.tint
        local inner = iw - 2 * UI.px(4)
        local size = math.max(8, math.min(20, math.floor(w / UI.px(#name > 30 and 9 or 7))))
        -- A long word is set smaller rather than broken in two.
        for word in name:gmatch("%S+") do
            while size > 6 and UI.text{ text = word, family = "serif_bold", size = size }:getSize().w > inner do size = size - 1 end
        end
        content = CenterContainer:new{ dimen = Geom:new{ w = iw, h = ih },
            UI.para{ text = name, family = "serif_bold", size = size, width = inner, align = "center", max_lines = 3, line_height = 0.1,
                     color = dark and UI.C.paper or UI.C.ink, bgcolor = tint } }
    end
    return FrameContainer:new{ bordersize = border, color = UI.C.line, background = tint, padding = 0, width = w, height = h, content }
end

-- Makes what was missing on the page just drawn; on_update() when some of it has come.
function Pages.flush(on_update)
    if Pages.pid or #Pages.wanted == 0 then return end
    local jobs, seen = {}, {}
    for _, job in ipairs(Pages.wanted) do
        if not seen[job.file] then
            seen[job.file] = true
            jobs[#jobs + 1] = job
        end
    end
    Pages.wanted = {}
    util.makePath(DIR)
    local pid = ffiutil.runInSubProcess(function()
        for _, job in ipairs(jobs) do
            local ok, err = pcall(make, job)
            if not ok then logger.warn("Polka: the picture of", job.path, err) end
        end
        pcall(prune)
    end)
    Pages.failed = Pages.failed or {}
    if not pid then -- no memory for another process: the names will do
        for _, job in ipairs(jobs) do Pages.failed[job.path] = true end
        return
    end
    Pages.pid = pid
    local function poll()
        Pages.poll = nil
        local over = ffiutil.isSubProcessDone(pid)
        local came = false
        for _, job in ipairs(jobs) do
            if not job.made and lfs.attributes(job.file, "size") then
                job.made = true
                came = true
            elseif over and not job.made then
                Pages.failed[job.path] = true
            end
        end
        if over then Pages.pid = nil end
        if came then
            local ok, err = pcall(on_update)
            if not ok then logger.warn("Polka: pictures of articles:", err) end
        end
        if over then return Pages.flush(on_update) end
        Pages.poll = poll
        UIManager:scheduleIn(1, poll)
    end
    Pages.poll = poll
    UIManager:scheduleIn(0.5, poll)
end

-- The library is closed, or a book opens: no more work behind its back.
function Pages.stop()
    Pages.wanted, Pages.failed = {}, nil
    if Pages.poll then
        UIManager:unschedule(Pages.poll)
        Pages.poll = nil
    end
    local pid = Pages.pid
    if pid then
        Pages.pid = nil
        ffiutil.terminateSubProcess(pid)
        UIManager:scheduleIn(1, function() ffiutil.isSubProcessDone(pid) end)
    end
end

return Pages
