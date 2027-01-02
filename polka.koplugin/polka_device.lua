-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: what this reader is called.

Polka grew up on a Kindle, and its words say «Kindle». KOReader also runs on
Kobo, PocketBook, Android and more, and Polka works there too: the same
screens, the same site. This module knows which of them it is on, so a
message says «не хватает места на Kobo», and the site lists the reader by
its real name.

Brand names do not decline in Russian («на Kindle», «этот Kobo», «другого
PocketBook»), so a sentence written for a Kindle stays grammatical with the
name swapped. A device KOReader has no name for is called «KOReader».

The server knows every KOReader plugin as kind "kindle" (the kind says how to
talk to the device, and that is the same). The model's first word tells them
apart: «Kobo Clara 2e», «PocketBook 740», «Android Leaf2».
]]

local Dev = {}

local BRANDS = { "Kindle", "Kobo", "PocketBook", "Android" }
local CHECKS = { Kindle = "isKindle", Kobo = "isKobo", PocketBook = "isPocketBook", Android = "isAndroid" }

local function device()
    local ok, d = pcall(require, "device")
    return ok and type(d) == "table" and d or {}
end

local function is(d, name)
    local f = d[name]
    if type(f) ~= "function" then return nil end
    local ok, yes = pcall(f, d)
    if not ok then return nil end
    return yes == true
end

--- "Kindle" | "Kobo" | "PocketBook" | "Android" | "KOReader".
function Dev.brand()
    if Dev._brand then return Dev._brand end
    local d = device()
    local brand
    for _, b in ipairs(BRANDS) do
        if is(d, CHECKS[b]) then brand = b break end
    end
    if not brand then
        -- A device that says it is no Kindle and nothing else we know: plain KOReader.
        -- One that cannot say (a test's stand-in): a Kindle, as Polka always assumed.
        brand = is(d, "isKindle") == false and "KOReader" or "Kindle"
    end
    Dev._brand = brand
    return brand
end

function Dev.isKindle()
    return Dev.brand() == "Kindle"
end

--- A sentence written about a Kindle, said about this reader.
function Dev.t(s)
    local b = Dev.brand()
    if b == "Kindle" or type(s) ~= "string" then return s end
    return (s:gsub("Kindle", b))
end

local function words(s)
    -- "clara_2e" → "Clara 2e"
    s = tostring(s or ""):gsub("[_%s]+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return (s:gsub("^%l", string.upper))
end

--- The model as the site shows it, for a reader that is not a Kindle: the brand first,
-- then KOReader's own name of the model. nil on a Kindle (polka_web names those).
function Dev.model()
    local b = Dev.brand()
    if b == "Kindle" then return nil end
    local m = device().model
    m = type(m) == "string" and m or ""
    if b == "Kobo" then
        m = m:gsub("^[Kk]obo[_%s]*", "")
    elseif b == "PocketBook" then
        m = m:gsub("^PocketBook[_%s]*", ""):gsub("^PB", "")
    elseif b == "Android" then
        m = m:gsub("^[Aa]ndroid[_%s]*", "")
    elseif m:lower():find("koreader", 1, true) then
        m = ""
    end
    m = words(m)
    local name = m ~= "" and (b .. " " .. m) or b
    return name:sub(1, 60)
end

--- The brand of another device of the card, from what the site says about it:
-- its kind and, when the site sends it, its model. nil when it cannot be told.
function Dev.brandOf(kind, model)
    if kind == "xteink" then return "Xteink" end
    if kind == "iphone" then return "iPhone" end
    if kind == "web" then return "сайте" end
    if kind ~= "kindle" then return nil end
    local first = type(model) == "string" and model:match("^(%a+)") or nil
    if first then
        local low = first:lower()
        if low == "kobo" then return "Kobo" end
        if low == "pocketbook" then return "PocketBook" end
        if low == "android" then return "Android" end
        if low == "koreader" then return "KOReader" end
    end
    return "Kindle"
end

--- Another device of the card after «с»: «iPhone», «Xteink X4 Pro», «сайта», «другого Kindle».
function Dev.fromName(kind, model)
    if kind == "web" then return "сайта" end
    if kind == "ybx" then return "Яндекс Книг" end
    if kind == "xteink" then -- an X4 Pro, an X3 or a Metalio: the card can have several
        local m = type(model) == "string" and model or ""
        return m ~= "" and #m <= 24 and m or "Xteink"
    end
    local name = Dev.brandOf(kind, model)
    if kind == "kindle" and name == Dev.brand() then return "другого " .. name end
    return name or "другого устройства"
end

--- The same after «на»: «iPhone», «Xteink X4 Pro», «сайте», «другом Kindle».
function Dev.onName(kind, model)
    if kind == "web" then return "сайте" end
    if kind == "xteink" then return Dev.fromName(kind, model) end
    local name = Dev.brandOf(kind, model)
    if kind == "kindle" and name == Dev.brand() then return "другом " .. name end
    return name or "другом устройстве"
end

return Dev
