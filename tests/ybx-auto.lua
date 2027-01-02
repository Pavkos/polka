-- Standalone Lua 5.1 lifecycle test with a fake reader, link, network and clock.
package.path = './polka.koplugin/?.lua;' .. package.path
for _, n in ipairs{'polka_device','device','ffi/util','libs/libkoreader-lfs','logger','polka_websync','ui/uimanager','docsettings'} do
    package.loaded[n] = {}
end
local strips = {}
package.loaded.polka_strip = {show=function(_, o) strips[#strips+1] = o.text .. " | " .. o.button end, drop=function() end}
package.loaded.polka_device.fromName = function(kind) return kind == "ybx" and "Яндекс Книг" or "?" end
package.loaded['ui/uimanager'] = { scheduleIn=function() end, unschedule=function() end }
local data, online, request, completed, sent = {}, true, nil, nil, 0
local id = string.rep("a",32)
package.loaded.datastorage = {getSettingsDir=function() return "/unused" end}
package.loaded.luasettings = {open=function()
    return {readSetting=function(_,k) return data[k] end, saveSetting=function(_,k,v) data[k]=v end, flush=function() end}
end}
package.loaded["ui/network/manager"] = {isConnected=function() return online end}
package.loaded["ui/event"] = {new=function(_,name,value) return { name, value } end}
package.loaded.util = {partialMD5=function() return id end}
package.loaded.polka_net = {
    async=function(work, done)
        completed=done
        work()
        return { cancel=function() end }
    end,
    call=function(req)
        request=req.json
        if request.positions then sent=sent+1 end
        return {status=200}
    end,
}
local Places, Web = require("polka_places"), require("polka_web")
Web.cfg={token="fixture"}
Web.server=function() return "https://fixture.invalid" end
local pct=.2
local ui={document={file="/books/test.epub",getPageCount=function() return 200 end},
    paging={getLastPercent=function() return pct end,current_page=40},
    handleEvent=function(_, ev) assert(ev[1]=="GotoPage");pct=ev[2]/200 end}
local function start()
    Places.opened(ui)
    Web.checkOpening(ui)
end
local function reply(p)
    completed({status=200,data={ok=true,ybx_books={id},ybx_positions={{id=id,t=500,base=100,percent=p,kind="ybx"}}}})
end
start();assert(not request)
Places.merge({ybx_books={id}})
start();assert(request.ybx_open==id and not request.positions);reply(.6)
assert(pct==.6 and not Places.record(ui) and not Places.outgoing(id))
assert(#strips==1 and strips[1]=="Продолжили с Яндекс Книг | Вернуться", strips[1]) -- and it says where the place is from
Web.onSuspend();Web.sendBeforeSleep(ui);assert(sent==0)
online=false;Web.onResume();online=true
data.declined={}
start();Places.moved(ui);reply(.8);assert(pct==.6)
start();Web.onSuspend();reply(.8);assert(pct==.6)
online=false;Web.onResume();online=true
start();reply(.1);assert(pct==.6)
start();reply(1.2);assert(pct==.6)
start();online=false;Web.onCloseDocument();online=true;reply(.8);assert(pct==.6)
pct=.7;Places.moved(ui);Places.record(ui);Web.onSuspend()
online=false;Web.sendBeforeSleep(ui);assert(sent==0 and Places.outgoing(id))
online=true;Web.sendBeforeSleep(ui)
assert(sent==1 and request.positions[1].percent==.7 and request.positions[1].id==id and request.ybx_sleep==id)
assert(Places.outgoing(id))
Places.merge({positions_sent={[id]=os.time()+1}});assert(not Places.outgoing(id))
Places.reset();assert(not Places.linked(ui))
print("PASS automatic YBX open, movement and close guards, no echo, linked-only sleep and offline queue")
