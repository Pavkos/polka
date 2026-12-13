-- Lua 5.1. Synthetic reader settings; no device files are accessed.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks, values, flushes = 0, {}, 0
local function check(ok, label) assert(ok, label); checks=checks+1 end
G_reader_settings = {
  readSetting=function(_,key) return values[key] end,
  saveSetting=function(_,key,value) values[key]=value end,
  flush=function() flushes=flushes+1 end,
}
package.loaded.datastorage={getSettingsDir=function() return '/synthetic' end}
for _,name in ipairs{'docsettings','luasettings','libs/libkoreader-lfs','logger','util','device','ui/uimanager','ffi/util','polka_net'} do package.loaded[name]={} end
package.loaded.logger={warn=function() end}
package.loaded['ffi/sha2']={sha1=function(s) return 'hash:'..s end}
package.loaded.polka_places={merge=function() end}
local Sync=require('polka_websync')
check(Sync.card().goal==24 and Sync.card().goal_t==nil,'legacy card has no edit timestamp')
check(Sync.adoptGoal({n=30,t=100}),'accept newer goal')
check(values.polka_goal==30 and values.polka_goal_t==100,'persist number and timestamp together')
check(Sync.card().goal==30 and Sync.card().goal_t==100,'send adopted timestamp next sync')
for _,g in ipairs{{n=20,t=99},{n=20,t=100},{n=0,t=200},{n=366,t=200},{n=1.5,t=200},{n=20,t=-1},{n=20,t=math.huge},{n=20,t=0/0},{n=0/0,t=200},{n=20,t=200.5}} do
 check(not Sync.adoptGoal(g),'ignore invalid/older/equal goal')
end
check(values.polka_goal==30,'rejected goals leave settings intact')
values.polka_goal,values.polka_goal_t=35,300
check(not Sync.adoptGoal({n=31,t=200}),'local edit during background sync wins')
local Web=require('polka_web')
-- Exercise the same result receiver used at completion and KOReader startup.
local remember
for i=1,50 do local name,fn=debug.getupvalue(Web.init,i); if not name then break end; if name=='remember' then remember=fn end end
assert(remember,'result receiver is connected to Web.init')
Web.cfg={token='current-card'}
remember({token_hash='hash:old-card',goal={n=50,t=400}})
check(values.polka_goal==35 and flushes==0,'result for old card cannot change goal')
local result={token_hash='hash:current-card',goal={n=50,t=400}}
remember(result)
check(values.polka_goal==50 and values.polka_goal_t==400 and flushes==1,'parent persists goal received from background process')
check(result.goal_updated,'parent requests screen refresh')
remember(result)
check(flushes==1,'repeated result does not write again')
local file=assert(io.open('polka.koplugin/polka_websync.lua'));local source=file:read('*a');file:close()
check(source:find('result.goal = hello.goal',1,true)~=nil,'child passes goal in its persisted sync result')
print(checks..' shared goal checks passed')
