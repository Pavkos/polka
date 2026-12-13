-- Synthetic settings only. A book that stays open: when its place is noted, what time it
-- carries, and what a sync that starts with the book open sends.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(v, label) assert(v, label); checks = checks + 1 end

-- Places ---------------------------------------------------------------------------
local id = string.rep('b', 32)
local data = { mine = {}, pending = {}, remote = {}, declined = {} }
local flushes = 0
package.loaded.datastorage = { getSettingsDir = function() return '/settings' end }
package.loaded.docsettings = { findSidecarFile = function() return nil end }
package.loaded.luasettings = { open = function()
  return { readSetting = function(_, k) return data[k] end, saveSetting = function(_, k, v) data[k] = v end,
           flush = function() flushes = flushes + 1 end }
end }
package.loaded['ui/event'] = { new = function() return {} end }
package.loaded['ui/uimanager'] = {}
package.loaded.logger = { warn = function() end, dbg = function() end, info = function() end, err = function() end }
package.loaded.util = { partialMD5 = function() return id end }
package.loaded['libs/libkoreader-lfs'] = { attributes = function() return nil end }
local real_time = os.time
local now = 1000000
os.time = function(t) if t then return real_time(t) end; return now end

local Places = require('polka_places')
local percent = 0.10
local ui = { document = { file = '/books/b.epub', getPageCount = function() return 200 end },
             paging = { getLastPercent = function() return percent end, current_page = 20 },
             doc_settings = { readSetting = function() return id end } }
Places.opened(ui)
check(not Places.record(ui) and data.mine[id] == nil, 'nothing is noted while the reader has not moved')
percent = 0.20; now = now + 600; Places.moved(ui)          -- a page turned ten minutes in
now = now + 8 * 3600                                        -- the Kindle slept with the book open
check(Places.record(ui) == true, 'the place is noted with the book still open')
check(data.mine[id].t == 1000600 and data.pending[id], 'with the time of the last page turned, not of the note')
check(math.abs(data.mine[id].percent - 0.20) < 1e-9, 'and where the reader is')
local writes = flushes
now = now + 60
check(not Places.record(ui) and flushes == writes and data.mine[id].t == 1000600, 'noting again without reading changes nothing')
percent = 0.25; now = now + 30; Places.moved(ui)
check(Places.record(ui) == true and data.mine[id].t == now, 'reading on is noted again')
ui._polka_place.moved_at = now + 9999
percent = 0.30
Places.record(ui)
check(data.mine[id].t == now, 'a time in the future is not kept')
os.time = real_time

-- The sync that starts with a book open ----------------------------------------------
local posted, state = {}, { stats_from = 50, sent_max = 40, books_hash = 'h' }
local replies
for _, name in ipairs { 'device', 'ffi/util', 'polka_net', 'version', 'document/documentregistry', 'readhistory', 'ui/renderimage' } do
  package.loaded[name] = package.loaded[name] or {}
end
package.loaded.device = { model = 'test' }
package.loaded.version = { getCurrentRevision = function() return 'v-test' end }
package.loaded['ffi/sha2'] = { sha1 = function(s) return 'hash:' .. s end }
package.loaded.polka_books = { getRoot = function() return '/books' end }
G_reader_settings = { readSetting = function() return nil end, saveSetting = function() end, flush = function() end }
package.loaded.luasettings = { open = function(_, path)
  return { readSetting = function(_, k) if path == '/places' then return ({ mine = { [id] = { t = 77, percent = 0.3 } }, pending = { [id] = true } })[k] end; return state[k] end,
           saveSetting = function(_, k, v) state[k] = v end, delSetting = function(_, k) state[k] = nil end, flush = function() end }
end }
package.loaded['libs/libkoreader-lfs'] = { attributes = function(p, key) if p == '/places' then return key and 'file' or { mode = 'file' } end; return nil end,
                                           dir = function() return function() return nil end end }
local Sync = require('polka_websync')
local source = assert(io.open('polka.koplugin/polka_websync.lua')):read('*a')
check(source:find('if cfg.light then', 1, true), 'the light branch is in Sync.run')
local run, post_i
for i = 1, 80 do
  local name = debug.getupvalue(Sync.run, i)
  if not name then break end
  if name == 'postJSON' then post_i = i end
end
assert(post_i, 'Sync.run posts through postJSON')
debug.setupvalue(Sync.run, post_i, function(_, path, payload)
  posted[#posted + 1] = { path = path, payload = payload }
  local r = table.remove(replies, 1)
  if r == false then return nil, 'нет связи', 0 end
  return r
end)
for i = 1, 80 do
  local name = debug.getupvalue(Sync.run, i)
  if not name then break end
  if name == 'progress' then debug.setupvalue(Sync.run, i, function() end) end
end
local scanned = false
Sync.scan = function() scanned = true; return {} end
Sync.sessions = function(from)
  check(from == 50, 'reading time since the last one sent')
  return { { b = id, s = 100, e = 160, sec = 60, fp = 1, lp = 3, tp = 200, p = 3 } }, { { id = id, title = 'B' } }, 161
end

replies = { { ok = true, card = 7, time = 500, positions = { { id = id, t = 400, percent = 0.6, kind = 'iphone' } } }, { ok = true } }
local result = Sync.run({ url = 'https://site.test', token = 'k', version = '1.9.4', places = '/places', light = true })
check(result.ok and result.light, 'a light sync finishes')
check(#posted == 2 and posted[1].payload.positions[1].id == id and posted[1].payload.positions[1].t == 77, 'the hello carries the place of the open book')
check(posted[2].payload.sessions and #posted[2].payload.sessions == 1 and posted[2].payload.books == nil and posted[2].payload.highlights == nil, 'then only the reading time: no book list, no quotes')
check(not scanned, 'the library is not scanned while a book is open')
check(state.stats_from == 161 and state.sent_max == 100, 'sent sessions are not sent again')
check(result.positions and result.positions[1].kind == 'iphone' and result.positions_sent[id] == 77, 'places of the other readers come back for the parent')
check(result.downloaded == nil and state.books_hash == 'h', 'books and the list wait for the full sync')

posted, state.stats_from, state.sent_max = {}, 50, 40
replies = { { ok = true, card = 7, time = 600 }, false }
result = Sync.run({ url = 'https://site.test', token = 'k', version = '1.9.4', places = '/places', light = true })
check(not result.ok and result.light and state.stats_from == 50 and state.sent_max == 40, 'a failed post keeps the reading time for the next sync')

check(state.positions_since == 499, 'one second overlap and no checkpoint on missing positions')
local cfg = { url = 'https://site.test', token = 'k', places = '/places', light = true }
local one = { ok = true, card = 7, time = 700, positions_next = 'more', positions = {{id=id,t=603}} }
replies = { one, false }
check(not Sync.run(cfg).ok and state.positions_since == 499, 'interrupted page replays the same window')
replies = { one, one }
check(not Sync.run(cfg).ok and state.positions_since == 499, 'repeated cursor terminates')
posted, replies = {}, { one, {ok=true,time=710,positions={{id='other',t=602}}}, {ok=true} }
result = Sync.run(cfg)
check(result.ok and #result.positions == 2 and state.positions_since == 699, 'complete pages retain the first response time')
check(posted[2].payload.positions_after == 'more' and posted[2].payload.positions_since == 499, 'page uses original cutoff')

state.stats_from, state.sent_max = 50, 40
posted, replies = {}, { {ok=true, time=720, positions={}, ybx_positions={
   {id=id,t=now+3,percent=.3725,kind='ybx',spine=9,xp='invalid'},
   {id='wrong',t=888,percent=1.1,kind='ybx'},
}}, {ok=true} }
result=Sync.run(cfg)
check(result.ok and posted[1].payload.ybx and result.ybx_snapshot,'reader advertises support and receives a complete snapshot')
check(#result.positions==1 and result.positions[1].percent==.3725 and result.positions[1].spine==nil and result.positions[1].xp==nil,'a YBX place uses only a valid percentage')
Places.merge(result)
check(data.remote[id] and data.remote[id].kind=='ybx','offer saved for next open')
Places.merge({positions={}})
check(data.remote[id]~=nil,'ordinary or interrupted sync does not clear an offer')
Places.merge({ybx_snapshot=true,positions={}})
check(not data.remote[id],'authoritative unlink cancels pending offer')

print(string.format('light sync: %d checks passed', checks))
