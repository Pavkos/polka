-- Lua 5.1 regression: catalog metadata is not a saved reading preference.
package.path='./polka.koplugin/?.lua;'..package.path
for _,name in ipairs({'ffi/blitbuffer','datastorage','ui/event','ui/geometry','ui/widget/textwidget','ui/uimanager','libs/libkoreader-lfs','logger','util','polka_ui'}) do package.loaded[name]={} end
package.loaded.device={screen={}}
local prefs={font='Bookerly',size=24,spacing=110,margins={25,20,20},align='justify',weight=0.375}
G_reader_settings={readSetting=function()return prefs end}
local Reader=require('polka_reader')
local function apply(data,rolling)
 local ds={has=function(_,k)return data[k]~=nil end,saveSetting=function(_,k,v)data[k]=v end}
 local reader=Reader.new({ui={doc_settings=ds,rolling=rolling}});reader:applyNewBookDefaults();return data
end
local cached={doc_props={title='Cached title'},annotations={{text='Keep'}}};apply(cached,true)
assert(cached.font_face=='Bookerly' and cached.copt_font_size==24,'metadata-only book gets Aa defaults')
assert(cached.style_tweaks.font_family_all_inherit and cached.style_tweaks.text_align_most_justify,'selected font and alignment win over publisher styling')
assert(cached.copt_h_page_margins[1]==25 and cached.copt_t_page_margin==20,'classic margins inherited')
assert(cached.doc_props.title=='Cached title' and cached.annotations[1].text=='Keep','metadata and annotations untouched')
for _,key in ipairs({'last_xpointer','font_face','copt_font_size','copt_h_page_margins'}) do
 local data={[key]='saved'};apply(data,true);local n=0;for _ in pairs(data)do n=n+1 end;assert(n==1 and data[key]=='saved','existing per-book settings preserved: '..key)
end
local pdf={doc_props={title='PDF'}};apply(pdf,false);assert(pdf.font_face==nil,'fixed-layout documents untouched')
local empty=apply({},true);assert(empty.font_face=='Bookerly','first opening still works')
print('reader defaults: 10 checks passed')
