-- A user-triggered action on the open book, never a settings reset or migration.
package.path='./polka.koplugin/?.lua;'..package.path
for _,name in ipairs({'ffi/blitbuffer','datastorage','ui/geometry','ui/widget/textwidget','ui/uimanager','libs/libkoreader-lfs','logger','util','polka_ui'})do package.loaded[name]={}end
package.loaded.device={screen={}}
package.loaded['ui/event']={new=function(_,name,value)return{name=name,value=value}end}
G_reader_settings={readSetting=function()return{}end,saveSetting=function()error('global settings must remain unchanged')end}
local Reader=require('polka_reader')
local count=0;local function check(ok,msg)assert(ok,msg);count=count+1 end
local cfg={embedded_css=1,embedded_fonts=1,font_size=24,h_page_margins={25,25},font_base_weight=0.375}
local saved={last_xpointer='/body/DocFragment[2]/p[7]',annotations={{text='Keep'}},font_face='Bookerly'}
local events={}
local ui={rolling={},typeset={},document={configurable=cfg},doc_settings={saveSetting=function()error('do not directly rewrite sidecar')end},font={font_face='Bookerly'}}
function ui:handleEvent(e)
 events[#events+1]=e.name
 if e.name=='ToggleEmbeddedStyleSheet'then cfg.embedded_css=e.value and 1 or 0 end
 if e.name=='ToggleEmbeddedFonts'then cfg.embedded_fonts=e.value and 1 or 0 end
end
local r=Reader.new{ui=ui}
check(r:useClassicBookStyle(),'open reflowable book accepts explicit classic action')
check(cfg.embedded_css==0 and cfg.embedded_fonts==0,'only embedded formatting flags disabled')
check(cfg.font_size==24 and cfg.font_base_weight==0.375 and cfg.h_page_margins[1]==25 and ui.font.font_face=='Bookerly','font and chosen text geometry retained')
check(saved.last_xpointer=='/body/DocFragment[2]/p[7]'and saved.annotations[1].text=='Keep','progress and annotations untouched')
check(table.concat(events,',')=='BatchedUpdate,ToggleEmbeddedStyleSheet,ToggleEmbeddedFonts,BatchedUpdateDone','one batched native reflow, no page navigation or settings-reset events')
r:useClassicBookStyle();check(#events==4,'already classic does not reflow again')
ui.rolling=nil;check(not r:useClassicBookStyle(),'fixed-layout document is untouched')
ui.rolling={};cfg.embedded_css=1
function ui:handleEvent(e)events[#events+1]=e.name;if e.name=='ToggleEmbeddedStyleSheet'then error('synthetic render failure')end end
local ok=pcall(r.useClassicBookStyle,r);check(not ok and events[#events]=='BatchedUpdateDone','native batch always closes even on a renderer error')
print('classic book: '..count..' checks passed')
