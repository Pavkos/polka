-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: the icons of the sections and lists, one set of strokes for every device of Polka.

They are SVG files (icons/), drawn once for a size by KOReader and kept as masks, so the same
file is black on paper, grey in a list and white on a black button.
]]

local Blitbuffer = require("ffi/blitbuffer")
local RenderImage = require("ui/renderimage")
local logger = require("logger")

local UI = require("polka_ui")

local Glyphs = {}

local DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]+$") or "plugins/polka.koplugin") .. "/icons/"
local masks = {} -- "name|size" -> how much ink each dot takes, or false: no such file

local function mask(name, size)
    local key = name .. "|" .. size
    if masks[key] ~= nil then return masks[key] or nil end
    local m = false
    local ok, err = pcall(function()
        local bb = RenderImage:renderSVGImageFile(DIR .. name .. ".svg", size, size)
        if not bb then return end
        local out = Blitbuffer.new(size, size, Blitbuffer.TYPE_BB8)
        for y = 0, size - 1 do
            for x = 0, size - 1 do
                out:setPixel(x, y, Blitbuffer.Color8(bb:getPixel(x, y).alpha))
            end
        end
        bb:free()
        m = out
    end)
    if not ok then logger.warn("Polka: icon", name, err) end
    masks[key] = m
    return m or nil
end

--- An icon `size` px wide and high. `color`: ink unless said otherwise.
function Glyphs.widget(name, size, color)
    size = math.floor(size + 0.5)
    return UI.canvas(size, size, function(bb, x, y)
        local m = mask(name, size)
        if m then bb:colorblitFrom(m, x, y, 0, 0, size, size, color or UI.C.ink) end
    end)
end

return Glyphs
