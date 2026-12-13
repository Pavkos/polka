-- Timers only. The radio, device and server are all stand-ins.
package.path = './polka.koplugin/?.lua;' .. package.path
for _, name in ipairs{'polka_device','device','ffi/util','libs/libkoreader-lfs','logger','polka_net','polka_websync'} do
    package.loaded[name] = {}
end
local timer, seconds, connected, calls = nil, nil, true, 0
package.loaded['ui/uimanager'] = {
  scheduleIn = function(_, delay, f) assert(not timer); timer, seconds = f, delay end,
  unschedule = function(_, f) assert(timer==f); timer = nil end,
}
package.loaded['ui/network/manager'] = { isConnected = function() return connected end }
os.time = function() return 5000 end
local web = require('polka_web')
web.cfg = {token='demo'}
web.start = function() calls=calls+1 end
local function tick()
    local run=timer
    timer=nil
    run()
end
web.request(2)
assert(timer and seconds==2)
web.onSuspend()
assert(not timer)
web.onNetworkConnected()
assert(not timer)
web.onResume()
assert(timer and seconds==8)
web.onNetworkConnected()
assert(seconds==6)
connected=false
tick()
assert(calls==0)
web.onResume()
assert(not timer)
connected=true
web.last_try=4999
web.onResume()
assert(seconds==179)
web.last={later=true,retry_at=5600}
web.request(2,true)
assert(seconds==600)
tick()
assert(calls==1)
print('sleep scheduling: 10 checks passed')
