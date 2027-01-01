-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: pictures inside files. No screen, no settings: the site exchange uses it in a process of
its own.
]]

local Picture = {}

local MAX_ENTRY = 8 * 1024 * 1024
local ICON = 6000 -- a smaller picture is an icon, a dot or a counter
local EXT = { jpg = true, jpeg = true, png = true, gif = true, webp = true }

function Picture.type(data)
    if data:sub(1, 2) == "\255\216" then return "image/jpeg" end
    if data:sub(1, 8) == "\137PNG\r\n\26\n" then return "image/png" end
    if data:sub(1, 3) == "GIF" then return "image/gif" end
    if data:sub(1, 4) == "RIFF" and data:sub(9, 12) == "WEBP" then return "image/webp" end
end

-- Width and height of a JPEG from its frame header (no decoding).
function Picture.jpegSize(data)
    local i, n = 3, #data
    while i + 8 <= n do
        if data:byte(i) ~= 0xFF then return nil end
        local marker = data:byte(i + 1)
        if marker == 0xD8 or marker == 0x01 or (marker >= 0xD0 and marker <= 0xD7) then
            i = i + 2
        else
            local len = data:byte(i + 2) * 256 + data:byte(i + 3)
            if marker >= 0xC0 and marker <= 0xCF and marker ~= 0xC4 and marker ~= 0xC8 and marker ~= 0xCC then
                local h = data:byte(i + 5) * 256 + data:byte(i + 6)
                local w = data:byte(i + 7) * 256 + data:byte(i + 8)
                return w, h
            end
            i = i + 2 + len
        end
    end
end

local function resolve(base_dir, href)
    href = href:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
    local parts = {}
    for part in (base_dir .. href):gmatch("[^/]+") do
        if part == ".." then table.remove(parts)
        elseif part ~= "." then parts[#parts + 1] = part end
    end
    return table.concat(parts, "/")
end

-- An entry of an archive, unless it is too big to hold in memory.
local function extract(arc, key)
    local e = arc.entries and arc.entries[key]
    if not e or tonumber(e.size or 0) > MAX_ENTRY then return nil end
    return arc:extractToMemory(key)
end

-- The cover image the package names.
local function cover(arc)
    local container = extract(arc, "META-INF/container.xml")
    local opf_path = container and container:match('full%-path%s*=%s*"([^"]+)"')
    local opf = opf_path and extract(arc, opf_path)
    if not opf then return nil end
    local dir = opf_path:match("^(.*/)") or ""
    local items = {}
    for tag in opf:gmatch("<[%w:]*item%s[^>]*>") do
        items[#items + 1] = {
            id = tag:match('%sid%s*=%s*"([^"]*)"'), href = tag:match('href%s*=%s*"([^"]*)"'),
            media = tag:match('media%-type%s*=%s*"([^"]*)"') or "", props = tag:match('properties%s*=%s*"([^"]*)"') or "",
        }
    end
    local href
    for _, it in ipairs(items) do
        if (" " .. it.props .. " "):find(" cover%-image ") then href = it.href break end
    end
    if not href then
        local cover_id
        for tag in opf:gmatch("<[%w:]*meta%s[^>]*>") do
            if tag:match('name%s*=%s*"cover"') then cover_id = tag:match('content%s*=%s*"([^"]*)"') end
        end
        for _, it in ipairs(items) do
            if cover_id and it.id == cover_id then href = it.href break end
        end
    end
    if not href then
        for _, it in ipairs(items) do
            if it.media:match("^image/") and ((it.id or ""):lower():find("cover") or (it.href or ""):lower():find("cover")) then
                href = it.href
                break
            end
        end
    end
    if not href then return nil end
    return extract(arc, resolve(dir, href))
end

-- The picture of an EPUB as it is (in colour): its cover. `page`: an article, and when it names no
-- cover (they had none before), the first picture in the file that is not an icon: the same rule
-- as polkaFB2.picture on the site, so every device shows the same one.
function Picture.ofEpub(path, page)
    local Archiver = require("ffi/archiver")
    local arc = Archiver.Reader:new()
    if not arc:open(path) then return nil end
    local ok, data = pcall(function()
        local order = {}
        for entry in arc:iterate() do -- (this also indexes the entries)
            local ext = entry.mode == "file" and entry.path:lower():match("%.(%w+)$")
            if page and EXT[ext] and tonumber(entry.size or 0) >= ICON then order[#order + 1] = entry.path end
        end
        local found = cover(arc)
        if found and Picture.type(found) then return found end
        for _, key in ipairs(order) do
            found = extract(arc, key)
            if found and Picture.type(found) then return found end
        end
    end)
    arc:close()
    if ok then return data end
end

return Picture
