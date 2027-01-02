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
-- The screens, on the real polka_ui: the lines of progress and the words of each.
local K=dofile('tests/koreader.lua')
K.install{w=600,h=800}
local UI=require('polka_ui')
local bars,texts={},''
local function look(page)
 bars={};for _,b in ipairs(K.all(page,function(w)return type(w.percent)=='number'and w.width end))do bars[#bars+1]=b.percent end
 texts=K.words(page)
end
local list={rec,other};local left_calls=0;local order_calls=0
package.loaded.polka_books={SORTS={{id='recent',label='Недавние'}},shelves={},records=list,newcomer=function()end,
 shelfParent=function()end,childShelves=function()return{}end,libraryList=function()order_calls=order_calls+1;return list end,
 info=function(_,r)return r end,current=function()return rec end,recent=function()return{other}end,
 articles=0,unreadArticles=function()return{}end,wantMeta=function()end,finishInfo=function()return{date='2026-12-30'}end,
 FILTERS={{id='all',label='Все'},{id='reading',label='Читаю'},{id='new',label='Не начаты'},{id='complete',label='Прочитано'}},
 timeLeft=function()left_calls=left_calls+1;return 10 end}
package.loaded.polka_pages={}
local function plainCover(_,w,h)check(w>0 and h>0,'positive cover size');return UI.canvas(w,h)end
package.loaded.polka_covers={widget=plainCover,badged=function(r,w,h,label)
  return UI.OverlapGroup:new{dimen={w=w,h=h},plainCover(r,w,h),UI.text{text=label or'-',size=12}}end,
 fittedWidth=function(_,w)return w end}
package.loaded.polka_totals={now=function()return{today=0,streak=0,finished=0,goal=24}end}
G_reader_settings={readSetting=function()return 9 end,saveSetting=function()writes=writes+1;error('render wrote setting')end}
local shell={lib={shelf='*',sort='recent',page=1},margin=function()return 20 end,schedulePrefetch=function()end,
 openBook=function()gotos=gotos+1;error('render opened book')end}
local Library=require('polka_library');local Home=require('polka_home')
reset();look(Library.build(shell,600,800))
check(bars[1]==.7 and bars[2]==.5,'library uses incoming bar, keeps other local bar')
check(list[1]==rec and list[2]==other and order_calls==1 and shell.lib.page==1,'render preserves list/order/page')
look(Home.build(shell,600,800))
check(bars[1]==.7 and texts:find('50 %',1,true),'the book being read has its line, the one before it its number: '..texts)
check(texts:find('На Xteink · 70 %',1,true)~=nil and left_calls==0,'home incoming label has no stale local estimate')
reset();data.remote[id].percent=0;rec.status='complete';rec.percent=1;look(Library.build(shell,600,800))
check(bars[1]==.5 and texts:find('ПРОЧИТАНО',1,true)and rec.status=='complete' and rec.percent==1,'the mark stays when the book is opened elsewhere again')
reset();data.declined[id]=1000;look(Home.build(shell,600,800))
check(bars[1]==1 and texts:find('Прочитано · 30 декабря',1,true)~=nil,'and the day it was finished')
reset();look(Home.build(shell,600,800))
check(bars[1]==1 and texts:find('Прочитано · 30 декабря',1,true)~=nil and not texts:find('На Xteink',1,true),'also at home')
rec.status='reading';rec.percent=.2;reset();data.remote[id].percent=1;look(Home.build(shell,600,800))
check(bars[1]==1 and rec.status=='reading' and rec.percent==.2,'remote 100 never changes local status')
check(texts:find('99 %',1,true)and not texts:find('100 %',1,true),'and 100 % is only for a book that is finished: '..texts)
reset();local other_id=string.rep('b',32)
data.declined[id]=1000;data.remote[other_id]={t=1100,percent=.9,kind='kindle'}
ids[other.path]={s=15,m=45,h=other_id};attrs[other.path]={mode='file',size=15,modification=45}
look(Home.build(shell,600,800))
check(bars[1]==.2 and texts:find('90 %',1,true),'a recent cover shows the place from elsewhere by itself')
check(writes==0 and hashes==0 and gotos==0,'all actual rendering is read-only')
print('PASS '..checks..' shared progress checks')
