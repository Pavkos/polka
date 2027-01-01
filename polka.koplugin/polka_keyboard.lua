-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: the letters to type with.

KOReader's keyboard changes its letters with the globe key, going through the layouts turned on
in KOReader's settings. Out of the box none is: one tap on the globe left a Russian reader with
English letters, kept for the next time too, and no tap brought the Russian ones back. So Russian
and English are turned on here, and a field of Polka says itself which of them it starts with.
]]

local Keyboard = {}

local WANTED = { "ru", "en" }
local MOST = 4 -- KOReader has room for four on the globe key

-- Adds what is missing to the layouts the globe goes through; the ones turned on by hand stay.
local function turnOn()
    local list = G_reader_settings:readSetting("keyboard_layouts")
    if type(list) ~= "table" then list = {} end
    local has, changed = {}, false
    for _, lang in ipairs(list) do has[lang] = true end
    for _, lang in ipairs(WANTED) do
        if not has[lang] and #list < MOST then
            list[#list + 1] = lang
            changed = true
        end
    end
    if changed then G_reader_settings:saveSetting("keyboard_layouts", list) end
end

--- Before a field is made. `lang`: "ru" for words, "en" for addresses, names of accounts and passwords.
function Keyboard.ready(lang)
    turnOn()
    G_reader_settings:saveSetting("keyboard_layout", lang or "ru")
end

--- Once, when Polka is there for the first time: the search in a book, notes and the dictionary
-- are KOReader's own fields, they start with the letters typed last.
function Keyboard.setUp()
    if G_reader_settings:isTrue("polka_keyboard") then return end
    G_reader_settings:saveSetting("polka_keyboard", true)
    local current = G_reader_settings:readSetting("keyboard_layout")
    turnOn()
    if current == nil or current == "en" then G_reader_settings:saveSetting("keyboard_layout", "ru") end
end

return Keyboard
