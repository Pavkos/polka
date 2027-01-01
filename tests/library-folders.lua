-- Synthetic filesystem only; no reader settings/book/sidecar writes.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks=0
local function check(ok,label) checks=checks+1;assert(ok,label)end
local files={'/books/root.epub','/books/History/direct.epub','/books/History/Asia/a.epub',
 '/books/History/Asia/deeper/b.epub','/books/History/Europe/e.epub','/books/History2/Collision/c.epub','/books/Poetry/p.epub'}
local entries,dirs={}, {['/books']=true}
for _,path in ipairs(files)do
 local parent,name=path:match('^(.*)/([^/]+)$');entries[parent]=entries[parent]or{};entries[parent][name]=true
 while parent~='/books'do
  dirs[parent]=true;local p,n=parent:match('^(.*)/([^/]+)$');entries[p]=entries[p]or{};entries[p][n]=true;parent=p
 end
end
local nodes={}
for p in pairs(dirs)do nodes[p]={mode='directory',modification=1}end
for _,p in ipairs(files)do nodes[p]={mode='file',modification=1}end
local lfs={}
function lfs.attributes(p,k)local a=nodes[p];return k and a and a[k]or(not k and a or nil)end
function lfs.dir(p)
 local names={};for n in pairs(entries[p]or{})do names[#names+1]=n end;table.sort(names)
 local i=0;return function()i=i+1;return names[i]end
end
for _,n in ipairs{'datastorage','device','docsettings','readhistory','ui/renderimage','ui/uimanager','logger','ui/widget/booklist'}do package.loaded[n]={}end
package.loaded['libs/libkoreader-lfs']=lfs
package.loaded['document/documentregistry']={hasProvider=function()return true end}
package.loaded.util={stringLower=string.lower}
G_reader_settings={readSetting=function(_,k)if k=='polka_root'then return '/books'end end}
local Books=require('polka_books')
function Books:loadMeta()self.meta={}end
function Books:loadHistory()self.last_read={}end
Books:scan()
local function count(shelf,q)return #Books:list(shelf,'title',q)end
check(#Books.records==7,'all files remain visible')
check(#Books.shelves==4,'only parents and unfiled at first level')
check(Books.shelves[1].name=='History'and Books.shelves[1].count==4,'parent count includes descendants')
check(Books.shelves[4].name==nil and Books.shelves[4].count==1,'root books remain unfiled')
check(#Books:childShelves('History')==2,'second level enumerated')
check(Books:childShelves('History')[1].name=='History/Asia','full child identity')
check(Books:childShelves('History')[1].count==2,'deeper physical folders flattened')
check(Books.by_path['/books/History/Asia/deeper/b.epub'].shelf=='History/Asia','two visible levels maximum')
check(count('History')==4,'whole parent includes descendants')
check(count('History/Asia')==2,'child filter')
check(count('History2')==1,'parent prefix isolated')
check(count('')==1,'unfiled filter')
check(count('*')==7,'all books filter')
check(count('*','b.epub')==1,'global filename search finds nested book')
check(count('History/Europe','b.epub')==0,'folder search remains scoped')
check(#Books:childShelves('History/Asia')==2,'selected child keeps siblings')
check(#Books:childShelves('Poetry')==0,'flat shelf has no second row')
check(Books.shelfParent('History/Asia')=='History','back reaches parent')
local view={shelf='History/Asia',sort='title',page=1}
local old=Books:libraryList(view);check(#old==2,'nested view snapshot')
old[1].key_title='zzzz';view.page=2
check(Books:libraryList(view)==old,'cover change does not repaginate')
view.shelf='History/Europe'
check(#Books:libraryList(view)==1 and Books:libraryList(view)~=old,'child change invalidates snapshot')
view.shelf='*';view.query='b.epub'
check(#Books:libraryList(view)==1,'global search after child selection')
nodes['/books/History/Europe/e.epub']=nil;entries['/books/History/Europe']['e.epub']=nil
nodes['/books/History/Europe'].modification=2;Books:scan()
check(#Books.records==6 and #Books:childShelves('History')==1,'removed child disappears on rescan')
check(nodes['/books/History/Asia/deeper/b.epub'].mode=='file','original file paths unchanged')
-- Exercise actual navigation-row callbacks, with lightweight layout stubs.
local function widget(p)p=p or{};function p:getSize()return{w=self.w or #(self.text or'')*7+10,h=25}end;return p end
local ui={C={paper=1,ink=0,mid=0,text2=0},px=function(n)return n end}
function ui.text(p)return widget(p)end
function ui.pill(p)return p end
function ui.tap(p,cb)p.callback=cb;return p end
function ui.hgap(n)return widget{w=n}end
package.loaded.polka_ui=ui;package.loaded.polka_covers={};package.loaded.polka_pages={};package.loaded.polka_places={}
package.loaded['ui/widget/horizontalgroup']={new=function(_,p)return widget(p)end}
package.loaded['ui/widget/verticalgroup']={};package.loaded['ui/widget/buttondialog']={}
local Library=require('polka_library');local chips
for i=1,30 do local n,v=debug.getupvalue(Library.build,i);if not n then break end;if n=='chipsRow'then chips=v end end
check(type(chips)=='function','navigation rows available')
local shell={lib={shelf='History/Asia',query=nil,sort='title',page=2}}
function shell:openLibrary(opts)self.picked=opts end
local top=chips(shell,2000);local sub=chips(shell,2000,'History')
local function tap(row,label)
 for _,w in ipairs(row)do if w.text==label then w.callback();return true end end;return false
end
check(tap(top,'History')and shell.picked.shelf=='History','top chip opens whole parent')
check(tap(sub,'Asia')and shell.picked.shelf=='History/Asia','child chip opens exact second level')
check(tap(sub,'Вся полка')and shell.picked.shelf=='History','back chip preserves parent scope')
check(shell.picked.query=='','folder navigation clears stale search')
package.loaded['ui/geometry']={}
local Tools=require('polka_tools')
local made={}
function lfs.mkdir(p)
 if nodes[p]then return nil end
 made[#made+1]=p;nodes[p]={mode='directory',modification=1};return true
end
local d,n=Tools.shelfDir('History/Asia')
check(d=='/books/History/Asia'and n=='History/Asia','downloads preserve existing hierarchy')
check(#made==0,'existing folders not rewritten')
d,n=Tools.shelfDir('New/Child')
check(d=='/books/New/Child'and n=='New/Child'and #made==2,'new hierarchy made one level at a time')
d,n=Tools.shelfDir('New/Child/Deeper')
check(d=='/books/New/Child'and n=='New/Child','incoming hierarchy limited to two levels')
d,n=Tools.shelfDir('../Escape')
check(d=='/books'and n=='','traversal cannot leave book root')
d,n=Tools.shelfDir('History/../Escape')
check(d=='/books'and n=='','nested traversal refused')
d,n=Tools.shelfDir('root.epub/Child')
check(d=='/books'and n=='','existing file is not replaced by directory')
check(table.concat(Tools.shelves(),','):find('History/Asia',1,true)~=nil,'upload picker includes child shelves')
-- A reader whose books lie in the storage it keeps everything in: a phone, a PocketBook
do
    local root = '/storage/emulated/0'
    entries, nodes = {}, {}
    for _, p in ipairs{ root..'/Android/data/x/help.html', root..'/DCIM/list.txt', root..'/Download/ticket.pdf', root..'/Download/novel.epub',
            root..'/Download/old.fb2.zip', root..'/Download/sub/notes.txt', root..'/Novels/war.pdf', root..'/Novels/peace.epub' } do
        local parent, name = p:match('^(.*)/([^/]+)$'); entries[parent] = entries[parent] or {}; entries[parent][name] = true
        nodes[p] = { mode = 'file', modification = 1 }
        while parent ~= root do
            nodes[parent] = { mode = 'directory', modification = 1 }
            local up, n = parent:match('^(.*)/([^/]+)$'); entries[up] = entries[up] or {}; entries[up][n] = true; parent = up
        end
    end
    nodes[root] = { mode = 'directory', modification = 1 }
    local home = root
    G_reader_settings = { readSetting = function(_, k) if k == 'home_dir' then return home end end }
    check(Books.getRoot() == root, 'no folder of books: the storage itself')
    Books:scan()
    local have = {}
    for _, r in ipairs(Books.records) do have[r.name] = true end
    check(have['novel.epub'] and have['old.fb2.zip'] and have['war.pdf'] and have['peace.epub'] and #Books.records == 4, 'books of the phone, and not its papers')
    nodes[root..'/Books'] = { mode = 'directory', modification = 1 }; entries[root..'/Books'] = {}; entries[root]['Books'] = true
    check(Books.getRoot() == root..'/Books', 'a folder of books is taken first')
    home = '/mnt/ext1'; nodes[home] = { mode = 'directory', modification = 1 }; nodes['/mnt/ext1/Books'] = { mode = 'directory', modification = 1 }
    nodes[root..'/Books'] = nil
    check(Books.getRoot() == '/mnt/ext1/Books', 'a PocketBook too')
end
print('library folders: '..checks..' checks passed')
