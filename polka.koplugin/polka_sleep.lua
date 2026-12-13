-- SPDX-License-Identifier: AGPL-3.0-or-later
--[[--
Polka: a quote on the sleep screen.

With «Экран сна» → «Цитата» chosen in Polka's settings, the Kindle falls asleep on one of
the reader's own quotes (from this Kindle or the card's other readers), with its book and
author, and the book being read below. Any failure — no quotes yet, a KOReader that draws
its sleep screen differently — leaves KOReader's own sleep screen.
]]

local Sleep = {}

local KEY = "polka_sleep_quote"
local MIN_BYTES, MAX_BYTES = 40, 620 -- about 20…300 Cyrillic letters: fits the screen in a big face

function Sleep.isOn()
    return G_reader_settings:isTrue(KEY)
end

function Sleep.set(on)
    G_reader_settings:saveSetting(KEY, on and true or false)
end

--- One quote of a fitting length, or nil. `rand(n)` → 1…n (math.random by default).
function Sleep.pick(list, rand)
    local pool = {}
    for _, it in ipairs(type(list) == "table" and list or {}) do
        local text = type(it) == "table" and type(it.q) == "table" and it.q.text
        if type(text) == "string" and #text >= MIN_BYTES and #text <= MAX_BYTES then pool[#pool + 1] = it end
    end
    if #pool == 0 then return nil end
    return pool[(rand or math.random)(#pool)]
end

-- The screen: ПОЛКА, the quote, who wrote it and where; the current book at the bottom.
function Sleep.build(it, W, H)
    local UI = require("polka_ui")
    local VerticalGroup = require("ui/widget/verticalgroup")
    local M = math.floor(W * 0.1)
    local cw = W - 2 * M
    local text = it.q.text:gsub("^%s+", ""):gsub("%s+$", "")
    if not text:match("^[«\"„“]") then text = "«" .. text .. "»" end
    local size = #text > 420 and 19 or #text > 240 and 22 or 25
    local vg = VerticalGroup:new{ align = "left" }
    table.insert(vg, UI.spaced("ПОЛКА", { size = 12, family = "sans_bold" }))
    table.insert(vg, UI.vgap(UI.px(26)))
    table.insert(vg, UI.para{ text = text, family = "serif", size = size, width = cw, line_height = 0.3, max_lines = 14 })
    table.insert(vg, UI.vgap(UI.px(22)))
    if it.book and it.book.authors and it.book.authors ~= "" then
        table.insert(vg, UI.text{ text = it.book.authors, size = 16, family = "sans_bold", max_width = cw })
    end
    if it.book and it.book.title then
        table.insert(vg, UI.text{ text = it.book.title, size = 15, color = UI.C.text2, max_width = cw })
    end
    local foot
    pcall(function()
        local Books = require("polka_books")
        local cur = Books:current()
        if cur and cur.percent and cur.percent > 0 then
            foot = UI.text{ text = (cur.title or cur.name or "") .. " · " .. UI.percent(cur.percent), size = 13,
                            color = UI.C.text2, max_width = cw }
        end
    end)
    local body_h = vg:getSize().h
    local foot_h = foot and foot:getSize().h or 0
    local top = math.max(M, math.floor((H - body_h) / 2) - foot_h)
    local page = VerticalGroup:new{ align = "left", UI.vgap(top), vg }
    if foot then
        table.insert(page, UI.vgap(math.max(UI.px(10), H - top - body_h - foot_h - UI.px(30))))
        table.insert(page, foot)
    end
    return UI.FrameContainer:new{
        bordersize = 0, padding = 0, margin = 0, background = UI.C.paper, width = W, height = H,
        UI.pad(page, { left = M, right = M }),
    }
end

-- Shows the quote the way KOReader shows its own sleep screens; true when it did.
function Sleep.show(screensaver)
    local list = require("polka_quotes").all()
    local it = Sleep.pick(list)
    if not it then return false end
    local Device = require("device")
    local UIManager = require("ui/uimanager")
    local ScreenSaverWidget = require("ui/widget/screensaverwidget")
    local Blitbuffer = require("ffi/blitbuffer")
    local size = Device.screen:getSize()
    local content = Sleep.build(it, size.w, size.h)
    if screensaver.screensaver_widget then
        UIManager:close(screensaver.screensaver_widget)
        screensaver.screensaver_widget = nil
    end
    local widget = ScreenSaverWidget:new{ widget = content, background = Blitbuffer.COLOR_WHITE, covers_fullscreen = true }
    widget.modal = true
    widget.dithered = true
    screensaver.screensaver_widget = widget
    UIManager:show(widget, "full")
    return true
end

--- Once per KOReader: its sleep screen asks Polka first.
function Sleep.install()
    local ok, Screensaver = pcall(require, "ui/screensaver")
    if not ok or type(Screensaver) ~= "table" or type(Screensaver.show) ~= "function" or Screensaver._polka_quote then return false end
    local orig = Screensaver.show
    Screensaver._polka_quote = true
    Screensaver.show = function(self, ...)
        if Sleep.isOn() then
            local ok_show, shown = pcall(Sleep.show, self)
            if ok_show and shown then return end
            if not ok_show then require("logger").warn("Polka: quote on the sleep screen:", shown) end
        end
        return orig(self, ...)
    end
    return true
end

return Sleep
