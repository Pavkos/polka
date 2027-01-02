-- Lua 5.1. What the reader is called on a Kindle, a Kobo, a PocketBook, an Android and
-- elsewhere (polka_device), and the model the site gets. No device files are accessed.
package.path = './polka.koplugin/?.lua;' .. package.path
local checks = 0
local function check(ok, label) assert(ok, label); checks = checks + 1 end
local function on(device)
  package.loaded.device = device
  package.loaded.polka_device = nil
  return require('polka_device')
end
local function dev(flag, model)
  local d = { model = model }
  for _, name in ipairs{ 'isKindle', 'isKobo', 'isPocketBook', 'isAndroid' } do
    d[name] = function() return name == flag end
  end
  return d
end

local D = on(dev('isKindle', 'KindlePaperWhite5'))
check(D.brand() == 'Kindle' and D.isKindle(), 'a Kindle is a Kindle')
check(D.t('не хватает места на Kindle') == 'не хватает места на Kindle', 'its words stay as written')
check(D.model() == nil, 'its model is named by polka_web')

D = on(dev('isKobo', 'Kobo_clara_2e'))
check(D.brand() == 'Kobo' and not D.isKindle(), 'a Kobo')
check(D.t('Отключить этот Kindle? Kindle подключится сам') == 'Отключить этот Kobo? Kobo подключится сам', 'every Kindle in a sentence becomes a Kobo')
check(D.model() == 'Kobo Clara 2e', 'Kobo_clara_2e reads «Kobo Clara 2e»')
check(on(dev('isKobo', 'Kobo_nova')).model() == 'Kobo Nova' and on(dev('isKobo', nil)).model() == 'Kobo', 'other Kobos, and one without a model')

D = on(dev('isPocketBook', 'PB740'))
check(D.brand() == 'PocketBook' and D.model() == 'PocketBook 740', 'PB740 reads «PocketBook 740»')
check(on(dev('isPocketBook', 'PBInkPad3')).model() == 'PocketBook InkPad3', 'PBInkPad3')
check(D.t('на Kindle ✓') == 'на PocketBook ✓', 'words on a page too')

D = on(dev('isAndroid', 'NoteAir3C'))
check(D.brand() == 'Android' and D.model() == 'Android NoteAir3C', 'an Android reader')

D = on(dev(nil, 'Cervantes4'))
check(D.brand() == 'KOReader' and D.model() == 'KOReader Cervantes4', 'a device KOReader has no brand check for')
check(D.t('Этот Kindle') == 'Этот KOReader', 'is called KOReader')
check(on(dev(nil, ('x'):rep(100))).model():len() <= 60, 'a long model is cut')

D = on({})
check(D.brand() == 'Kindle', 'a stand-in that cannot say what it is counts as a Kindle')
D = on({ isKindle = function() error('boom') end })
check(D.brand() == 'Kindle', 'a check that fails does not break the words')
check(D.t(nil) == nil and D.t(5) == 5, 'what is not a string comes back as it is')

-- the card's other devices, by what the site says
check(D.onName('iphone') == 'iPhone' and D.onName('web') == 'сайте' and D.onName('watch') == 'другом устройстве', 'after «на»')
check(D.onName('kindle', 'Kindle Paperwhite') == 'другом Kindle' and D.onName('kindle', 'Kobo Clara') == 'Kobo' and D.onName('xteink', 'Xteink X4 Pro') == 'Xteink X4 Pro', 'readers after «на»')
check(D.brandOf('xteink') == 'Xteink' and D.brandOf('iphone') == 'iPhone' and D.brandOf('other') == nil, 'other kinds')
check(D.brandOf('kindle') == 'Kindle' and D.brandOf('kindle', 'Kindle Paperwhite 5') == 'Kindle', 'a KOReader device is a Kindle unless its model says otherwise')
check(D.brandOf('kindle', 'Kobo Clara 2e') == 'Kobo' and D.brandOf('kindle', 'PocketBook 740') == 'PocketBook'
  and D.brandOf('kindle', 'Android NoteAir3C') == 'Android' and D.brandOf('kindle', 'KOReader Cervantes4') == 'KOReader', 'the model’s first word is the brand')

-- polka_web sends that model to the site
package.loaded.polka_device = nil
package.loaded.device = dev('isKobo', 'Kobo_libra_2')
for _, name in ipairs{ 'docsettings', 'luasettings', 'libs/libkoreader-lfs', 'logger', 'util', 'ui/uimanager', 'ffi/util', 'polka_net', 'polka_places' } do
  package.loaded[name] = package.loaded[name] or {}
end
package.loaded.logger = { warn = function() end, info = function() end }
package.loaded.datastorage = { getSettingsDir = function() return '/synthetic' end, getDataDir = function() return '/synthetic' end }
package.loaded['ffi/sha2'] = { sha1 = function(s) return 'hash:' .. s end }
G_reader_settings = { readSetting = function() end, saveSetting = function() end, flush = function() end }
local ok, Web = pcall(require, 'polka_web')
check(ok, 'polka_web loads on a Kobo: ' .. tostring(Web))
check(Web.model() == 'Kobo Libra 2', 'the site gets «Kobo Libra 2»')
package.loaded.polka_device = nil
package.loaded.polka_web = nil
package.loaded.device = dev('isKindle', 'KindleBasic4')
package.loaded.polka_websync = nil
Web = require('polka_web')
check(Web.model() == 'Kindle (2022)', 'a Kindle keeps its own names')
print(checks .. ' checks passed')
