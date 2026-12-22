-- Lua 5.1. Synthetic data only; never opens reader settings or book sidecars.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(ok, label) assert(ok, label); checks = checks + 1 end
local function clone(t) if type(t) ~= 'table' then return t end; local r={}; for k,v in pairs(t) do r[k]=clone(v) end; return r end
local cfg = {url='https://example.invalid',token='synthetic-A'}
G_reader_settings = {readSetting=function() return cfg end,saveSetting=function() error('must not write settings') end}
package.loaded.datastorage = {getSettingsDir=function() return '/not-a-reader' end}
package.loaded['ffi/sha2'] = {sha1=function(s) return 'synthetic-scope:' .. s end}
local encoded, sequence = {}, 0
package.loaded.polka_net = {encode=function(t) sequence=sequence+1; local s='snapshot-'..sequence;encoded[s]=clone(t);return s end,
    decode=function(s) return clone(encoded[s]) end}
local Shared=require('polka_shared')
Shared.FILE="./tests/.shared-cache-fixture.json"; os.remove(Shared.FILE)
local days={};for i=1,31 do days[i]={date='2026-10-'..i,seconds=0} end
local summary={ok=true,card=7,time=100,timezone_minutes=300,reading={total_seconds=300,today_seconds=180,streak=2},days=days}
local function q(id,mine) return {id=id,book_id='book',title='Book',text_preview='preview',note_preview='',mine=mine,device_kind='xteink'} end
local first={ok=true,card=7,total=2,revision='abc',quotes={q('aaaaaaaa',true)},next='cursor2'}
local second={ok=true,card=7,total=2,revision='abc',quotes={q('bbbbbbbb',false)},next=''}
second.quotes[1].text_truncated=true
local full={ok=true,card=7,revision='abc',quote={id='bbbbbbbb',book_id='book',text=string.rep('long ',800),note='full note',device_kind='xteink'}}
local function get(path)
    if path:find('/reading',1,true) then return clone(summary),200 end
    if path:find('/quotes/bbbbbbbb',1,true) then return clone(full),200 end
    return clone(path:find('after=',1,true) and second or first),200
end
local s,err=Shared.fetch(get,7,300)
check(s and not err and #s.quotes==2,'all pages form one complete snapshot')
check(s.quotes[2].text==full.quote.text and s.quotes[2].note=='full note','full details preserve text and note beyond previews')
check(s.reading.total_seconds==300,'cloud totals stay absolute, never local plus cloud')
check(Shared.save(cfg,s),'first complete snapshot is atomically saved')
local a=Shared.load(cfg); check(a and a.revision=='abc','cached snapshot loads offline')
local foreign={url=cfg.url,token='synthetic-B'}
check(Shared.load(foreign)==nil,'another device key cannot display previous card cache')
check(Shared.load(cfg).card==7,'original card still has complete cache')
local bad,why=Shared.fetch(function() return nil,503 end,7,300)
check(not bad and why=='reading_unavailable' and Shared.load(cfg).revision=='abc','network failure preserves old cache')
local calls=0
s=Shared.fetch(function(path)
    if path:find('after=',1,true) then calls=calls+1;if calls==1 then return nil,409 end end
    return get(path)
end,7,300)
check(s and calls==2,'stale snapshot retries once from page one')
local attempts=0
bad,why=Shared.fetch(function(path)
    if path:find('after=',1,true) then attempts=attempts+1;return nil,409 end
    return get(path)
end,7,300)
check(not bad and why=='snapshot_changed' and attempts==2,'continuous changes stop after bounded retry')
bad,why=Shared.fetch(function(path)
    if path:find('after=',1,true) then local p=clone(second);p.quotes[1]=clone(first.quotes[1]);return p,200 end
    return get(path)
end,7,300)
check(not bad and why=='invalid_quote','duplicate quote IDs reject incomplete snapshot')
bad=Shared.fetch(get,8,300);check(not bad,'wrong card response rejected')
bad=Shared.fetch(function(path)
    local p,code=get(path);if p and p.quotes then p.total=5001 end;return p,code
end,7,300);check(not bad,'bounded cache rejects oversized collection without replacing old cache')
local huge=string.rep('x',8*1024*1024)
bad,why=Shared.fetch(function(path)
    if path:find('/quotes/bbbbbbbb',1,true)then local d=clone(full);d.quote.text=huge;return d,200 end
    return get(path)
end,7,300)
check(not bad and why=='cache_too_large' and Shared.load(cfg).revision=='abc','accumulated text budget preserves complete offline cache')
local rename=os.rename;os.rename=function() return nil,'synthetic failure' end
local ok=Shared.save(cfg,{reading={},days=days,quotes={},revision='new'})
os.rename=rename;Shared.invalidate()
check(not ok and Shared.load(cfg).revision=='abc','failed atomic rename keeps prior complete cache')
local localItem={q={text='local',datetime='2026-01-01',order=1},book={path='local',title='Book'}}
local list,books={localItem},{localItem.book}
Shared.appendQuotes(list,books,{quotes={s.quotes[1],s.quotes[2],s.quotes[2]}})
check(#list==2 and list[1]==localItem,'own-device snapshot never duplicates local annotations; remote IDs deduplicate')
check(list[2].q.shared and list[2].book.path=='shared:book','remote quote cannot be mistaken for a writable book path')
check(list[2].q.pos0==nil,'remote page never impersonates exact local anchor')
-- Load real Quotes with UI stubs, then exercise the sidecar guard and all-list.
local sidecars=0
for _,name in ipairs({'ui/widget/buttondialog','ui/widget/confirmbox','ui/widget/infomessage','device','ui/widget/horizontalgroup',
 'ui/widget/inputdialog','ui/widget/notification','ui/uimanager','ui/widget/verticalgroup','logger','util','polka_tools'}) do package.loaded[name]={} end
package.loaded.docsettings={open=function() sidecars=sidecars+1;error('no sidecar writes') end}
package.loaded.polka_books={generation=1,hist={'local'},finishInfo=function()return{quotes={localItem.q}}end,
 record=function()return{}end,brief=function()return{title='Book'}end,sortKey=function(x)return x end}
package.loaded.polka_ui={}
local Quotes=require('polka_quotes')
check(not Quotes.delete(list[2]) and sidecars==0,'delete shared quote cannot open or write a sidecar')
local all=Quotes.all();check(#all==2,'real quote list combines local annotations and cached other-device quotes once')
-- Real stats view uses only snapshot values on the shared branch; local stats
-- and achievements must not even be requested (they remain local elsewhere).
local texts={}
local function widget(t)
    t=t or {};function t:getSize()return{w=80,h=20}end;function t:free()end;return t
end
local factory={new=function(_,t)return widget(t)end};function factory:extend(t)return self end
for _,name in ipairs({'ui/geometry','ui/widget/horizontalgroup','ui/widget/overlapgroup','ui/widget/spinwidget',
 'ui/widget/verticalgroup','ui/widget/widget'})do package.loaded[name]=factory end
package.loaded.polka_achievements={compute=function()error('must not add local achievements')end,formatDate=function(k)return 'day '..k end}
local paired=true;package.loaded.polka_web={configured=function()return paired end}
package.loaded.polka_art={}
package.loaded.polka_stats={compute=function()error('must not add local statistics')end}
package.loaded.polka_ui={C={},px=function(n)return n end,duration=function(n)return tostring(n)..'sec'end,
 text=function(t)texts[#texts+1]=t.text;return widget(t)end,para=function(t)return widget(t)end,
 tap=function(w)return w end,center=function(_,_,w)return w end,left=function(_,w)return w end,
 split=function(_,a)return a end,canvas=function()return widget()end,vgap=function()return widget()end,
 pad=function(w)return w end,pill=function(w)return w end}
local Page=require('polka_statspage')
Page.build({stats_scope='shared',margin=function()return 20 end},600,800)
local found=false;for _,t in ipairs(texts)do if tostring(t):find('300sec',1,true)then found=true end end
check(found,'shared statistics displays exact cloud total with no local addition')
local function shows(s)for _,t in ipairs(texts)do if t==s then return true end end return false end
check(shows('Обновить Полку')and not shows('Подключить билет'),'with a card: update from it')
for _,t in ipairs(texts)do check(not tostring(t):match('^%d%d%d%d%-%d%d%-%d%d$'),'no machine dates on the screen')end
texts={};paired=false
Page.build({stats_scope='shared',margin=function()return 20 end},600,800)
check(shows('Подключить билет')and not shows('Обновить Полку'),'without a card: connect one, not a button that does nothing')
os.remove(Shared.FILE);os.remove(Shared.FILE..'.tmp')
print('shared cache: '..checks..' checks passed')
