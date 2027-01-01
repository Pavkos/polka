-- Synthetic settings/files only. Exercise actual Places and Home/Library rendering.
package.path='./polka.koplugin/?.lua;'..package.path
local checks=0
local function check(v,label)assert(v,label);checks=checks+1 end
local id=string.rep('a',32)
local rec={path='/books/a.epub',name='A',title='A',percent=.2,status='reading',last_read=100}
local other={path='/books/b.epub',name='B',title='B',percent=.5,status='reading',last_read=90}
local paired=true
local data,ids,attrs,sidecar
local reads,writes,hashes,gotos=0,0,0,0
local function reset()
 paired=true
 data={remote={[id]={t=1000,percent=.7,kind='xteink'}},mine={[id]={t=100,percent=.2}},pending={},declined={}}
 ids={[rec.path]={s=12,m=42,h=id}}
 attrs={[rec.path]={mode='file',size=12,modification=42},['/sidecar']={mode='file',modification=100}}
 sidecar='/sidecar'
end
reset()
package.loaded.datastorage={getSettingsDir=function()return'/settings'end}
package.loaded.docsettings={findSidecarFile=function()return sidecar end}
package.loaded.luasettings={open=function(_,path)
 reads=reads+1
 return {readSetting=function(_,key)if path=='/sync'then if ids=='error'then error('damaged')end;return ids end;return data[key]end,
 saveSetting=function()writes=writes+1;error('display wrote settings')end,flush=function()writes=writes+1;error('display flushed')end}
end}
package.loaded['ui/event']={new=function()gotos=gotos+1;error('display sent event')end}
package.loaded['ui/uimanager']={}
package.loaded.logger={}
package.loaded.util={partialMD5=function()hashes=hashes+1;error('display hashed a file')end}
package.loaded['libs/libkoreader-lfs']={attributes=function(p,key)local a=attrs[p];return key and a and a[key]or(not key and a or nil)end}
package.loaded.polka_web={configured=function()return paired end}
package.loaded.polka_websync={STATE='/sync'}
local Places=require('polka_places')
local function result()return Places.displaySnapshot()(rec)end
check(result().percent==.7,'new remote percent displayed')
check(result().kind=='xteink','source retained')
for _,p in ipairs{0,1,.05}do data.remote[id].percent=p;check(result().percent==p,'valid endpoint/lower percent '..p)end
for _,p in ipairs{-.1,1.1,math.huge,-math.huge,'bad'}do data.remote[id].percent=p;check(result()==nil,'invalid percent rejected '..tostring(p))end
data.remote[id].percent=0/0;check(result()==nil,'NaN rejected')
reset();data.remote[id].t=0;check(result()==nil,'unknown remote clock')
data.remote[id].t=-1;check(result()==nil,'negative remote clock')
data.remote[id].t=math.huge;check(result()==nil,'infinite remote clock')
reset();data.mine[id].t=1000;check(result()==nil,'equal local timestamp wins')
data.mine[id].t=1001;check(result()==nil,'newer local timestamp wins')
data.mine[id].t=970;check(result()==nil,'30 second skew margin preserved')
data.mine[id].t=969;check(result().percent==.7,'remote beyond skew margin')
reset();data.pending[id]=true;data.mine[id].t=1100;check(result()==nil,'pending newer local wins')
data.mine[id].t=0;check(result()==nil,'pending unknown clock wins')
data.mine[id].t=nil;check(result()==nil,'pending missing clock wins')
data.mine[id]=nil;check(result()==nil,'pending missing place wins')
data.mine[id]={t=100};check(result().percent==.7,'older pending known place does not mask fresh remote')
reset();data.declined[id]=1000;check(result()==nil,'declined same place')
data.declined[id]=1001;check(result()==nil,'declined newer place')
data.declined[id]=999;check(result().percent==.7,'new incoming place after declined')
reset();attrs['/sidecar'].modification=999;data.mine[id].percent=.1;check(result()==nil,'sidecar recency protects local')
reset();attrs['/sidecar'].modification=999;check(result().percent==.7,'a book only opened and closed does not hide a later place')
reset();attrs['/sidecar'].modification=999;data.mine[id].t=990;check(result()==nil,'read here later, to the very place noted')
reset();attrs['/sidecar'].modification=999
attrs['/sidecar']=nil;check(result()==nil,'unreadable known sidecar fails closed')
sidecar=nil;check(result().percent==.7,'unopened book can show incoming percent')
reset();ids[rec.path].s=13;check(result()==nil,'changed file size')
reset();ids[rec.path].m=43;check(result()==nil,'changed file timestamp')
reset();ids[rec.path].h='not-an-id';check(result()==nil,'invalid cached identity')
reset();ids[rec.path]=nil;check(result()==nil,'missing cached identity')
reset();attrs[rec.path]=nil;check(result()==nil,'missing file')
reset();attrs[rec.path].mode='directory';check(result()==nil,'directory cannot match file')
reset();ids='error';check(result()==nil,'damaged sync cache')
reset();paired=false;check(result()==nil,'unpaired card has no incoming display')
reset();data.remote={};check(result()==nil,'card reset clears remote display')
reset();local before_reads=reads;local snapshot=Places.displaySnapshot();snapshot(rec);snapshot(rec)
check(reads-before_reads==1,'checksum cache read once per view, not per card')
check(rec.percent==.2 and rec.status=='reading' and rec.last_read==100,'record never overwritten')
check(writes==0 and hashes==0 and gotos==0,'no writes/hashes/reader events')
-- Actual UI builds. Layout-only stubs record progress bars and labels.
local bars,texts={},{}
local function widget(p)
 p=p or{};function p:getSize()return{w=self.w or(#(self.text or'')*6),h=self.h or self.size or 12}end;return p
end
local group={new=function(_,p)return widget(p)end}
for _,n in ipairs{'ui/widget/horizontalgroup','ui/widget/verticalgroup','ui/widget/overlapgroup','ui/widget/container/topcontainer','ui/widget/container/bottomcontainer','ui/geometry','ui/widget/buttondialog'}do package.loaded[n]=group end
local ui={C={paper=1,ink=0,mid=.5,text2=.4,text3=.6,line=.8},px=function(v)return v end,
 percent=function(v)return math.floor(v*100+.5)..'%'end,duration=function()return'LOCAL ESTIMATE'end,
 books=function(n)return tostring(n)end,plural=function()return'полки'end}
function ui.text(p)texts[#texts+1]=p.text;return widget(p)end
ui.para=ui.text
function ui.bar(w,h,p)bars[#bars+1]=p;return widget{w=w,h=h}end
function ui.vgap(h)return widget{h=h}end
function ui.hgap(w)return widget{w=w}end
function ui.tap(p)return p end
function ui.pill(p)return p end
function ui.center(w,h,p)return widget{w=w,h=h,p}end
function ui.left(w,p)return widget{w=w,p}end
function ui.pad(p)return p end
function ui.split(w,a,b,h)return widget{w=w,h=h,a,b}end
function ui.sectionHeader(w,t)return widget{w=w,text=t}end
function ui.hline(w)return widget{w=w,h=1}end
package.loaded.polka_ui=ui
local list={rec,other};local left_calls=0;local order_calls=0
package.loaded.polka_books={SORTS={{id='recent',label='Недавние'}},shelves={},records=list,newcomer=function()end,
 shelfParent=function()end,childShelves=function()return{}end,libraryList=function()order_calls=order_calls+1;return list end,
 info=function(_,r)return r end,current=function()return rec end,recent=function()return{other}end,
 articles=0,unreadArticles=function()return{}end,
 timeLeft=function()left_calls=left_calls+1;return 10 end}
package.loaded.polka_pages={}
package.loaded.polka_covers={widget=function(_,w,h)check(w>0 and h>0,'positive cover size');return widget{w=w,h=h}end,
 fittedWidth=function(_,w)return w end}
G_reader_settings={readSetting=function()return 9 end,saveSetting=function()writes=writes+1;error('render wrote setting')end}
local shell={lib={shelf='*',sort='recent',page=1},margin=function()return 20 end,schedulePrefetch=function()end,
 openBook=function()gotos=gotos+1;error('render opened book')end}
local Library=require('polka_library');local Home=require('polka_home')
reset();Library.build(shell,600,800)
check(bars[1]==.7 and bars[2]==.5,'library uses incoming bar, keeps other local bar')
check(table.concat(texts,'|'):find('На Xteink · 70%%')~=nil,'library source label visible')
check(list[1]==rec and list[2]==other and order_calls==1 and shell.lib.page==1,'render preserves list/order/page')
bars,texts={},{};Home.build(shell,600,800)
check(bars[1]==.7 and bars[2]==.5,'home current/recent bars display safely')
check(table.concat(texts,'|'):find('На Xteink · 70%%')~=nil and left_calls==0,'home incoming label has no stale local estimate')
reset();data.remote[id].percent=0;rec.status='complete';rec.percent=1;bars,texts={},{};Library.build(shell,600,800)
check(bars[1]==0 and rec.status=='complete' and rec.percent==1,'fresh zero can override completed presentation only')
reset();data.declined[id]=1000;bars,texts={},{};Home.build(shell,600,800)
check(bars[1]==1 and table.concat(texts,'|'):find('Прочитано')~=nil,'declining restores local complete display')
rec.status='reading';rec.percent=.2;reset();data.remote[id].percent=1;bars,texts={},{};Home.build(shell,600,800)
check(bars[1]==1 and rec.status=='reading' and rec.percent==.2,'remote 100 never changes local status')
reset();local other_id=string.rep('b',32)
data.declined[id]=1000;data.remote[other_id]={t=1100,percent=.9,kind='kindle'}
ids[other.path]={s=15,m=45,h=other_id};attrs[other.path]={mode='file',size=15,modification=45}
bars,texts={},{};Home.build(shell,600,800)
check(bars[1]==.2 and bars[2]==.9,'recent cover independently displays incoming percent')
check(table.concat(texts,'|'):find('На Kindle · 90%%')~=nil,'recent cover has source label')
check(writes==0 and hashes==0 and gotos==0,'all actual rendering is read-only')
print('PASS '..checks..' shared progress checks')
