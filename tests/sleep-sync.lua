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
-- the Wi-Fi comes back a while after the Kindle has woken up, and nobody says so
web.onResume()
assert(timer and seconds==4)
tick()
tick()
assert(timer and seconds==4)
tick()
assert(seconds==6)
connected=true
tick()
assert(timer and seconds==2)
web.onSuspend()
assert(not timer)
-- it does not come back: a minute and a half, and no more
connected=false
web.onResume()
local looks=0
while timer do looks=looks+seconds; tick() end
assert(looks==86 and calls==0)
-- asleep again in the middle of it
web.onResume()
assert(timer)
web.onSuspend()
assert(not timer)
-- the «connected» event comes first after all
web.onResume()
connected=true
web.onNetworkConnected()
assert(timer and seconds==6)
web.onSuspend()
web.last_try=4999
web.onResume()
assert(seconds==179)
web.last={later=true,retry_at=5600}
web.request(2,true)
assert(seconds==600)
tick()
assert(calls==1)
print('sleep scheduling: 19 checks passed')
