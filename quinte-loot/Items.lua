local _, Q = ...
--[[
  Objets : liens, emplacement, équipement porté, passe automatique, recherche dans les sacs, délai d'échange.
  Le jeu charge un objet inconnu à la demande : Q.Item rend alors ce que dit le lien et Q.WaitItem rappelle plus tard.
]]
local SLOTS = {
    INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 },
    INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 },
    INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 }, INVTYPE_WEAPON = { 16, 17 }, INVTYPE_2HWEAPON = { 16, 17 },
    INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17, 16 }, INVTYPE_SHIELD = { 17, 16 }, INVTYPE_HOLDABLE = { 17, 16 },
    INVTYPE_RANGED = { 18 }, INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 },
}
local GROUP_OF = {
    INVTYPE_HEAD = 'HEAD', INVTYPE_NECK = 'NECK', INVTYPE_SHOULDER = 'SHOULDER', INVTYPE_CHEST = 'CHEST', INVTYPE_ROBE = 'CHEST',
    INVTYPE_WAIST = 'WAIST', INVTYPE_LEGS = 'LEGS', INVTYPE_FEET = 'FEET', INVTYPE_WRIST = 'WRIST', INVTYPE_HAND = 'HAND',
    INVTYPE_FINGER = 'FINGER', INVTYPE_TRINKET = 'TRINKET', INVTYPE_CLOAK = 'BACK', INVTYPE_WEAPON = 'WEAPON', INVTYPE_2HWEAPON = 'WEAPON',
    INVTYPE_WEAPONMAINHAND = 'WEAPON', INVTYPE_WEAPONOFFHAND = 'WEAPON', INVTYPE_SHIELD = 'WEAPON', INVTYPE_HOLDABLE = 'WEAPON',
    INVTYPE_RANGED = 'RANGED', INVTYPE_RANGEDRIGHT = 'RANGED', INVTYPE_THROWN = 'RANGED', INVTYPE_RELIC = 'RELIC',
}
-- Ordre des emplacements dans une séance (armes d'abord)
local ORDER = { WEAPON = 1, RANGED = 2, RELIC = 3, HEAD = 4, NECK = 5, SHOULDER = 6, BACK = 7, CHEST = 8, WRIST = 9, HAND = 10, WAIST = 11,
    LEGS = 12, FEET = 13, FINGER = 14, TRINKET = 15, RECIPE = 16, OTHER = 17 }
local QUALITY_BY_COLOR = { ['9d9d9d'] = 0, ffffff = 1, ['1eff00'] = 2, ['0070dd'] = 3, a335ee = 4, ff8000 = 5, e6cc80 = 6 }

function Q.ItemString(link) return type(link) == 'string' and link:match('item:[%-%d:]+') or nil end
function Q.ItemID(link) return tonumber(type(link) == 'number' and link or (type(link) == 'string' and (link:match('item:(%d+)') or link:match('^%s*(%d+)%s*$')))) end
function Q.LinkName(link) return type(link) == 'string' and link:match('|h%[(.-)%]|h') or nil end
--- Même objet (identifiant, enchantement et suffixe ; le reste du lien change d'un joueur à l'autre).
function Q.ItemKey(link)
    local s = Q.ItemString(link)
    if not s then return nil end
    local f = {}
    for part in (s:sub(6) .. ':'):gmatch('([^:]*):') do f[#f + 1] = part end
    return f[1] .. ':' .. (f[7] or '')
end

local function rawInfo(link)
    local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not fn then return nil end
    local ok, r = pcall(function() return { fn(link) } end)
    if ok and r[1] and not Q.Secret(r[1]) then return r end
end

local cache = {}
--- { link, name, quality, ilvl, minLevel, typeText, subText, equip, icon, bind, setID, group, known } ; nil sans identifiant.
function Q.Item(link)
    local id = Q.ItemID(link)
    if not id then return nil end
    local key = type(link) == 'string' and Q.ItemString(link) or ('item:' .. id)
    if cache[key] then return cache[key] end
    local r = rawInfo(type(link) == 'string' and link:find('item:', 1, true) and link or ('item:' .. id))
    local colorCode = type(link) == 'string' and link:match('|c%x%x(%x%x%x%x%x%x)')
    local info = { id = id, name = Q.LinkName(link) or ('Objet ' .. id), link = type(link) == 'string' and link:find('|H', 1, true) and link or nil,
        quality = (colorCode and QUALITY_BY_COLOR[colorCode:lower()]) or tonumber(type(link) == 'string' and link:match('|cnIQ(%d)') or nil) }
    if not r then
        if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
        info.group = 'OTHER'
        return info
    end
    info.known = true
    info.name, info.link = r[1], info.link or Q.PlainText(r[2])
    info.quality = tonumber(Q.Plain(r[3])) or info.quality
    info.ilvl, info.minLevel = tonumber(Q.Plain(r[4])), tonumber(Q.Plain(r[5]))
    local detailed = C_Item and C_Item.GetDetailedItemLevelInfo or GetDetailedItemLevelInfo
    info.ilvl = tonumber((Q.Ask(detailed, info.link or link))) or info.ilvl
    info.typeText, info.subText = Q.PlainText(r[6]), Q.PlainText(r[7])
    info.equip = Q.PlainText(r[9]) or ''
    info.icon, info.classID, info.subID = Q.Plain(r[10]), tonumber(Q.Plain(r[12])), tonumber(Q.Plain(r[13]))
    info.bind, info.setID = tonumber(Q.Plain(r[14])), tonumber(Q.Plain(r[16]))
    info.group = GROUP_OF[info.equip] or (info.classID == 9 and 'RECIPE') or 'OTHER'
    cache[key] = info
    return info
end
function Q.ItemIcon(link)
    local info = Q.Item(link)
    if info and info.icon then return info.icon end
    local fn = C_Item and C_Item.GetItemIconByID or GetItemIcon
    return Q.Ask(fn, info and info.id) or 'Interface\\Icons\\INV_Misc_QuestionMark'
end
--- fn() une fois l'objet chargé par le jeu (5 essais, une demi-seconde d'écart).
function Q.WaitItem(link, fn, tries)
    local info = Q.Item(link)
    if not info or info.known or (tries or 0) >= 5 then return fn(info) end
    Q.After(0.5, 'objet', function() Q.WaitItem(link, fn, (tries or 0) + 1) end)
end
--- Groupe de boutons d'un objet pour des règles données : pièce d'ensemble d'abord, puis emplacement, sinon tous.
function Q.ButtonGroup(rules, link)
    local info = Q.Item(link)
    if not info or not rules.buttons then return 'default' end
    if info.setID and rules.buttons.SET then return 'SET' end
    return rules.buttons[info.group] and info.group or 'default'
end
local EQUIP_TEXT = { HEAD = 'Tête', NECK = 'Cou', SHOULDER = 'Épaules', BACK = 'Dos', CHEST = 'Torse', WRIST = 'Poignets', HAND = 'Mains', WAIST = 'Taille',
    LEGS = 'Jambes', FEET = 'Pieds', FINGER = 'Anneau', TRINKET = 'Bijou', RELIC = 'Relique', RECIPE = 'Recette', OTHER = 'Objet' }
function Q.ItemType(link)
    local info = Q.Item(link)
    if not info or not info.known then return 'Objet' end
    local place, sub = EQUIP_TEXT[info.group], info.subText
    if info.group == 'WEAPON' or info.group == 'RANGED' then return sub or info.typeText or 'Arme' end
    if info.classID == 4 and (info.subID or 0) >= 1 and info.subID <= 4 and sub then return place .. ' · ' .. sub end
    return info.group == 'OTHER' and (info.typeText or 'Objet') or place
end
--- Lien prêt pour le chat (coloré par le jeu), sinon le nom entre crochets.
function Q.ChatLink(link)
    local info = Q.Item(link)
    if type(link) == 'string' and link:find('|Hitem:', 1, true) then return link end
    return info and info.link or ('[' .. (info and info.name or tostring(link)) .. ']')
end
function Q.ItemText(link)
    local info = Q.Item(link)
    if not info then return '?' end
    return '|c' .. Quintessence.Style.QualityHex(info.quality or 1) .. Q.Safe(info.name) .. '|r'
end

local function before(a, b)
    local x, y = a.info or {}, b.info or {}
    local ox, oy = ORDER[x.group] or 18, ORDER[y.group] or 18
    if ox ~= oy then return ox < oy end
    if (x.ilvl or 0) ~= (y.ilvl or 0) then return (x.ilvl or 0) > (y.ilvl or 0) end
    if (x.name or '') ~= (y.name or '') then return (x.name or '') < (y.name or '') end
    return (a.rank or 0) < (b.rank or 0)
end
--- Trie des entrées { link } : emplacement, niveau d'objet, nom (objets identiques côte à côte).
function Q.SortItems(list)
    for i, e in ipairs(list) do e.info, e.rank = Q.Item(e.link), i end
    table.sort(list, before)
    for _, e in ipairs(list) do e.info, e.rank = nil, nil end
    return list
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Équipement porté
-- ---------------------------------------------------------------------------------------------------------------------
--- Pièces portées à comparer : liste de { s = « item:… », l = niveau } et l'écart avec la moins bonne.
function Q.WornFor(link)
    local info = Q.Item(link)
    local worn, lowest = {}, nil
    if not (info and GetInventoryItemLink) then return worn end
    local slots = SLOTS[info.equip or ''] or {}
    for _, slot in ipairs(slots) do
        local own = Q.PlainText(Q.Ask(GetInventoryItemLink, 'player', slot))
        -- (main gauche : la main droite ne sert de comparaison que si la main gauche est vide)
        if own and (#worn == 0 or slots[2] ~= 16) then
            local mine = Q.Item(own)
            local level = mine and mine.ilvl or 0
            worn[#worn + 1] = { s = Q.ItemString(own), l = level }
            lowest = math.min(lowest or level, level)
        end
    end
    -- Arme à deux mains portée : la main gauche vide ne compte pas comme un emplacement libre
    local empty = #slots == 2 and slots[2] ~= 16 and #worn == 1 and info.equip ~= 'INVTYPE_WEAPON' and info.equip ~= 'INVTYPE_2HWEAPON'
    if #slots > 0 and info.ilvl then return worn, info.ilvl - ((empty and 0) or lowest or 0) end
    return worn
end
function Q.WornLevel()
    local fn = GetAverageItemLevel
    local _, equipped = Q.Ask(fn)
    if type(equipped) == 'number' and equipped > 0 then return math.floor(equipped * 10 + 0.5) / 10 end
    local total, n = 0, 0
    for _, slot in ipairs({ 1, 2, 3, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18 }) do
        local own = GetInventoryItemLink and Q.PlainText(Q.Ask(GetInventoryItemLink, 'player', slot))
        local info = own and Q.Item(own)
        if info and info.ilvl then total, n = total + info.ilvl, n + 1 end
    end
    return n > 0 and math.floor(total / n * 10 + 0.5) / 10 or nil
end
--- Niveau d'enchantement du joueur, ou nil.
function Q.EnchantingSkill()
    local db = type(QuinteCraftDB) == 'table' and type(QuinteCraftDB.characters) == 'table' and QuinteCraftDB.characters[Quintessence.Key()]
    local p = type(db) == 'table' and type(db.professions) == 'table' and (db.professions.Enchantement or db.professions.Enchanting)
    if type(p) == 'table' and tonumber(p.skill) then return tonumber(p.skill) end
    if type(GetProfessions) ~= 'function' or type(GetProfessionInfo) ~= 'function' then return nil end
    local a, b = Q.Ask(GetProfessions)
    for _, index in ipairs({ a or false, b or false }) do
        if index then
            local ok, _, _, skill, _, _, _, line = pcall(GetProfessionInfo, index)
            if ok and Q.Plain(line) == 333 then return tonumber(Q.Plain(skill)) end
        end
    end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Passe automatique
-- ---------------------------------------------------------------------------------------------------------------------
local function classes(...) local t = {}; for _, c in ipairs({ ... }) do t[c] = true end; return t end
local ARMOR = { -- sous-classe d'armure : classes qui la portent au mieux ou en attendant
    [2] = classes('WARRIOR', 'PALADIN', 'HUNTER', 'ROGUE', 'SHAMAN', 'DRUID'), [3] = classes('WARRIOR', 'PALADIN', 'HUNTER', 'SHAMAN'),
    [4] = classes('WARRIOR', 'PALADIN'), [6] = classes('WARRIOR', 'PALADIN', 'SHAMAN'),
    [7] = classes('PALADIN'), [8] = classes('DRUID'), [9] = classes('SHAMAN'),
}
local BOWS = classes('WARRIOR', 'HUNTER', 'ROGUE')
local WEAPON = { -- sous-classe d'arme : classes qui peuvent l'apprendre
    [0] = classes('WARRIOR', 'PALADIN', 'HUNTER', 'SHAMAN', 'ROGUE'), [1] = classes('WARRIOR', 'PALADIN', 'HUNTER', 'SHAMAN'), [2] = BOWS, [3] = BOWS,
    [4] = classes('WARRIOR', 'PALADIN', 'ROGUE', 'PRIEST', 'SHAMAN', 'DRUID'), [5] = classes('WARRIOR', 'PALADIN', 'SHAMAN', 'DRUID'),
    [6] = classes('WARRIOR', 'PALADIN', 'HUNTER', 'SHAMAN'), [7] = classes('WARRIOR', 'PALADIN', 'HUNTER', 'ROGUE', 'MAGE', 'WARLOCK'),
    [8] = classes('WARRIOR', 'PALADIN', 'HUNTER'), [10] = classes('WARRIOR', 'HUNTER', 'PRIEST', 'SHAMAN', 'MAGE', 'WARLOCK', 'DRUID'),
    [13] = classes('WARRIOR', 'HUNTER', 'ROGUE', 'SHAMAN', 'DRUID'), [15] = classes('WARRIOR', 'HUNTER', 'ROGUE', 'PRIEST', 'SHAMAN', 'MAGE', 'WARLOCK', 'DRUID'),
    [16] = classes('WARRIOR', 'HUNTER', 'ROGUE'), [18] = BOWS, [19] = classes('PRIEST', 'MAGE', 'WARLOCK'),
}
--- Cette classe peut-elle se servir de l'objet ? true, false, ou nil si on ne sait pas.
function Q.ClassCanUse(link, class)
    local info = Q.Item(link)
    if not (info and info.known and class) then return nil end
    local allowed
    if info.classID == 4 and info.group ~= 'BACK' then allowed = ARMOR[info.subID]
    elseif info.classID == 2 then allowed = WEAPON[info.subID] end
    if allowed then return allowed[class] == true end
    return true
end
--- Faut-il passer tout seul sur cet objet ? Rend la raison, ou nil.
function Q.ShouldPass(link, always)
    local mine = Q.Mine()
    local info = Q.Item(link)
    if not info or not info.known then return nil end
    if mine.passSlots[info.group] or (info.setID and mine.passSlots.SET) then return 'emplacement choisi dans tes options' end
    if always or not mine.autopass then return nil end
    if info.bind == 2 and not mine.passBoE then return nil end
    local _, class = Q.Ask(UnitClass, 'player')
    if Q.ClassCanUse(link, class) == false then return 'ta classe ne le porte pas' end
    if mine.passUnusable and (info.group ~= 'OTHER' and info.group ~= 'RECIPE') then
        local fn = C_Item and C_Item.IsEquippableItem or IsEquippableItem
        if type(fn) == 'function' then
            local ok, can = pcall(fn, info.link or link)
            if ok and not Q.Secret(can) and can == false then return 'tu ne peux pas l’équiper' end
        end
    end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Sacs
-- ---------------------------------------------------------------------------------------------------------------------
local TRADE_TIME
local function tradeSeconds(bag, slot)
    -- « … pendant encore 1 heures 52 min. » : phrase du client, nombres lus avec l'unité qui suit
    if TRADE_TIME == nil then
        local f = type(BIND_TRADE_TIME_REMAINING) == 'string' and BIND_TRADE_TIME_REMAINING
        TRADE_TIME = f and ('^' .. f:gsub('[%^%$%(%)%.%[%]%*%+%-%?]', '%%%0'):gsub('%%s', '(.+)') .. '$') or false
    end
    if not TRADE_TIME or not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then return nil end
    local data = Q.Ask(C_TooltipInfo.GetBagItem, bag, slot)
    for _, line in ipairs(type(data) == 'table' and type(data.lines) == 'table' and data.lines or {}) do
        local text = Q.PlainText(line.leftText)
        local left = text and text:match(TRADE_TIME)
        if left then
            local total = 0
            for n, unit in left:gmatch('(%d+)%s*(%a)') do
                unit = unit:lower()
                total = total + tonumber(n) * (unit == 'h' and 3600 or unit == 'm' and 60 or unit == 's' and 1 or 0)
            end
            return total > 0 and total or 60
        end
    end
end
--- Objets des sacs : { { bag, slot, link, count, bound, seconds = temps d'échange restant } … }
function Q.BagItems(filter)
    local out = {}
    local C = C_Container
    if not (C and C.GetContainerNumSlots) then return out end
    for bag = 0, 4 do
        for slot = 1, tonumber(Q.Ask(C.GetContainerNumSlots, bag)) or 0 do
            local info = Q.Ask(C.GetContainerItemInfo, bag, slot)
            local link = type(info) == 'table' and Q.PlainText(info.hyperlink) or Q.PlainText(Q.Ask(C.GetContainerItemLink, bag, slot))
            if link and (not filter or filter(link)) then
                info = type(info) == 'table' and info or {}
                local bound = Q.Plain(info.isBound) == true
                out[#out + 1] = { bag = bag, slot = slot, link = link, count = tonumber(Q.Plain(info.stackCount)) or 1, bound = bound,
                    locked = Q.Plain(info.isLocked) == true, seconds = bound and tradeSeconds(bag, slot) or nil }
            end
        end
    end
    return out
end
--- Place de l'objet dans les sacs (même lien, sinon même objet), en sautant les places déjà prises.
function Q.FindInBags(link, used)
    local wanted, id = Q.ItemKey(link), Q.ItemID(link)
    local close
    for _, b in ipairs(Q.BagItems(function(l) return Q.ItemID(l) == id end)) do
        if not (used and used[b.bag .. ':' .. b.slot]) and not b.locked and (not b.bound or b.seconds) then
            if Q.ItemKey(b.link) == wanted then return b end
            close = close or b
        end
    end
    return close
end
--- Objets échangeables d'une qualité suffisante (non liés et équipables, ou encore dans le délai d'échange).
function Q.TradableItems(minQuality)
    local out = {}
    for _, b in ipairs(Q.BagItems()) do
        local info = Q.Item(b.link)
        if info and (info.quality or 0) >= (minQuality or 3) and (b.seconds or (not b.bound and info.group ~= 'OTHER')) then
            for _ = 1, b.seconds and 1 or b.count do out[#out + 1] = b end
        end
    end
    return out
end
