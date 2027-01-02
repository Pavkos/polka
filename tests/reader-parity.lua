package.path = './polka.koplugin/?.lua;' .. package.path
for _, name in ipairs({'datastorage','device','docsettings','document/documentregistry','readhistory',
        'ui/renderimage','ui/uimanager','libs/libkoreader-lfs','logger','ui/widget/booklist'}) do package.loaded[name] = {} end
package.loaded.util = { stringLower = string.lower }
local books = require('polka_books')
local function book(name, shelf, status, pct)
    return { _info=true, _progress=true, path=name, key_title=name, key_name=name, key_author='',
             status=status, percent=pct, shelf=shelf }
end
local a,b,c,d,e = book('a','x','new'),book('b','x/y','reading',.8),book('c','x','reading',.79),
                  book('d','z','complete',.99),book('e','x','abandoned',.9)
books.records = {a,b,c,d,e}
local v = {sort='title',shelf='*'}
local function check(filter, n, first)
    v.filter = filter
    local rows = books:libraryList(v)
    assert(#rows == n and rows[1] == first,filter)
end
check('all',5,a); check('new',1,a); check('reading',2,b); check('almost',1,b)
check('complete',1,d); check('abandoned',1,e)
v.shelf='x'; check('complete',0); check('almost',1,b)
b.percent=.99; books.generation=books.generation+1; check('almost',1,b); check('complete',0) -- the last page is not yet «Прочитано»
b.status='complete'; books.generation=books.generation+1; check('almost',0); check('complete',1,b)
v.query='c'; check('reading',1,c); check('complete',0)
local stats = require('polka_stats')
local days = {[0]=60,[1]=60,[2]=120,[7]=240,[13]=120,[14]=180,[29]=480,[30]=100000}
local r = stats.periods(function(age) return days[age] end)
assert(r.week==240 and r.previous==360 and r.total==1260 and r.average==180 and r.active==7 and r.best==480)
r=stats.periods(function(age) return age==0 and 59 or 0 end)
assert(r.week==59 and r.active==0 and r.average==0)
local ui = package.loaded['ui/uimanager']
function ui:show(dialog) self.dialog=dialog end
function ui:close(dialog) assert(dialog==self.dialog) end
for _,name in ipairs({'ui/widget/container/bottomcontainer','ui/widget/container/centercontainer',
 'ui/font','ui/widget/container/framecontainer','ui/geometry','ui/gesturerange','ui/widget/horizontalgroup',
 'ui/widget/textwidget','ui/widget/verticalgroup','polka_icons','polka_ui'}) do package.loaded[name]={} end
package.loaded['ui/widget/container/inputcontainer']={extend=function(_,v) return v end}
-- The sheet with its chips: what is shown, and a tap on a chip closes it first.
package.loaded['polka_sheet']={new=function(_,v) function v:show() ui.sheet=self end return v end}
local function chips(title)
    assert(ui.sheet.title==title)
    local all={}
    for _,g in ipairs(ui.sheet.choices) do for _,it in ipairs(g.items) do all[#all+1]=it end end
    return all
end
local aa=require('polka_aa')
aa.reader={fontSize=function()return 20 end,lineSpacing=function() return 100 end,margins=function()return 0,0,0 end,
 setFontSize=function(self,n) self.size=n end,setLineSpacing=function(self,n)self.space=n end,
 setMargins=function(self,h,t,b)self.h=h end,classicBookStyle=function()return false end,
 useClassicBookStyle=function(self)self.classic=true end}
function aa:apply(fn)fn()end
for i=1,4 do aa:layouts();local all=chips('Оформление текста');assert(#all==4 and not all[i].on);all[i].callback()
 if i<=3 then assert(aa.reader.size==({18,22,28})[i] and aa.reader.h==({20,40,40})[i] and (aa.reader.space or 100)==({100,117,117})[i]) end
end
assert(aa.reader.classic)
-- The layout the page has now is marked.
aa.reader.fontSize=function()return 22 end;aa.reader.lineSpacing=function()return 117 end;aa.reader.margins=function()return 40,40,16 end;aa.reader.classicBookStyle=function()return true end
aa:layouts();local on={};for _,it in ipairs(chips('Оформление текста')) do if it.on then on[#on+1]=it.text end end
assert(table.concat(on,'|')=='Обычно|Классический вид')
print('PASS KOReader status filters, shelves, search, invalidation, day ranges, layout choices and marks')
