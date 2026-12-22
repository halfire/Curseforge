local _, Q = ...
--[[
  Loots de raid notés en jeu : QuinteEventDB.loots = { ["<heure>:<objet>:<Nom>"] = {
      time, item, name, quality, player, class, zone, instance, boss } }, et après un conseil de butin (quinte-loot, 0.20.0)
      from = qui l'avait ramassé, reason = motif, was = { gagnants d'avant un changement }.
  Noté seulement dans une instance de raid où au moins la moitié du groupe est de la guilde, pour les objets
  de qualité épique ou plus (Q.LOOT_MIN_QUALITY). Part sur le site avec quinte-event.lua (page Importer) ;
  le site enlève les doublons quand plusieurs joueurs envoient le même raid. Gardé 180 jours en jeu.
]]
Q.LOOT_MIN_QUALITY = 4
local KEEP_DAYS, BOSS_WINDOW = 180, 600
local QUALITY_BY_COLOR = { ['9d9d9d'] = 0, ffffff = 1, ['1eff00'] = 2, ['0070dd'] = 3, a335ee = 4, ff8000 = 5, e6cc80 = 6 }

-- Motifs tirés des phrases du client, donc valables dans toutes les langues (« %s reçoit le butin : %s. »)
local function toPattern(format)
    if type(format) ~= 'string' then return nil end
    format = format:gsub('%%%d?%$?s', '\1'):gsub('%%%d?%$?d', '\2')
    format = format:gsub('[%^%$%(%)%%%.%[%]%*%+%-%?]', '%%%0')
    return '^' .. format:gsub('\1', '(.-)'):gsub('\2', '(%%d+)') .. '$'
end
local patterns
local function lootPatterns()
    if patterns then return patterns end
    patterns = {}
    -- Les formes « x3 » d'abord, sinon le motif simple les avalerait
    for _, entry in ipairs({ { LOOT_ITEM_MULTIPLE, false }, { LOOT_ITEM, false }, { LOOT_ITEM_SELF_MULTIPLE, true }, { LOOT_ITEM_SELF, true } }) do
        local p = toPattern(entry[1])
        if p then patterns[#patterns + 1] = { pattern = p, self = entry[2] } end
    end
    return patterns
end

--- Découpe un message de butin. Retourne nom du joueur, lien de l'objet, ou nil.
function Q.ParseLootMessage(message)
    if type(message) ~= 'string' or (type(issecretvalue) == 'function' and issecretvalue(message)) then return nil end
    for _, p in ipairs(lootPatterns()) do
        local a, b = message:match(p.pattern)
        if a then
            if p.self then return Quintessence.PlayerName(), a end
            return a, b
        end
    end
end

local function groupInfo(player)
    local class, inGuild, members = nil, 0, 0
    local count = (GetNumGroupMembers and GetNumGroupMembers()) or 0
    for i = 1, count do
        local unit = 'raid' .. i
        local name = Quintessence.UnitFullName(unit)
        name = name and name:match('^[^%-]+')
        if name then
            members = members + 1
            if UnitIsInMyGuild and UnitIsInMyGuild(unit) then inGuild = inGuild + 1 end
            if name == player then class = select(2, UnitClass(unit)) end
        end
    end
    return class, members == 0 or type(UnitIsInMyGuild) ~= 'function' or inGuild * 2 >= members
end

local dropped = {} -- objets désenchantés par le conseil avant l'arrivée du message du chat : { item, player, at }
--- Même joueur ? (royaume ignoré, « Prénom » seul accepté contre « Prénom Nom »)
local function sameLooter(a, b)
    a, b = tostring(a):match('^[^%-]+') or '', tostring(b):match('^[^%-]+') or ''
    if Quintessence.SameName(a, b) then return true end
    local shortA, shortB = not a:find(' ', 1, true), not b:find(' ', 1, true)
    return shortA ~= shortB and Quintessence.SameName(a:match('^[^ ]+'), b:match('^[^ ]+'))
end
--- Conseil de butin (quinte-loot) : l'objet change de mains. Sa ligne passe au gagnant avec son heure d'origine, pour que
--- le site ne le compte qu'une fois. Champs de `a` : voir Quintessence.LootSinks dans quinte-loot/Votes.lua.
function Q.CouncilLoot(a, now)
    local item, winner = tonumber(a.itemID), type(a.winner) == 'string' and a.winner:match('^[^%-]+')
    if not item or not winner then return nil end
    local holder, limit = a.from or winner, math.min(tonumber(a.at) or now, now) - BOSS_WINDOW
    local best, bestKey
    for key, l in pairs(QuinteEventDB.loots) do
        if type(l) == 'table' and l.item == item and (l.time or 0) >= limit and sameLooter(l.player, holder)
            and (l.reason ~= nil) == (a.again and true or false) and (not best or l.time > best.time) then best, bestKey = l, key end
    end
    if not best then
        if a.drop and not a.from then dropped[#dropped + 1] = { item = item, player = winner, at = now } end
        return nil
    end
    QuinteEventDB.loots[bestKey] = nil
    if a.drop then return nil end
    if a.again then best.was = best.was or {}; best.was[#best.was + 1] = best.player end
    if not sameLooter(winner, holder) then best.from, best.player, best.class = best.from or best.player, winner, a.class end
    best.reason = a.reason
    local key = best.time .. ':' .. item .. ':' .. best.player
    if QuinteEventDB.loots[key] then key = key .. ':2' end -- (deux fois le même objet au même joueur)
    QuinteEventDB.loots[key] = best
    return key
end
Quintessence.LootSinks = type(Quintessence.LootSinks) == 'table' and Quintessence.LootSinks or {}
Quintessence.LootSinks['quinte-event'] = function(award)
    if Q.ready and type(award) == 'table' then Q.CouncilLoot(award, Q.Now()); Q.Changed(false) end
end

--- Note un message de butin si les conditions sont réunies. Retourne la clé enregistrée, ou nil.
function Q.RecordLoot(message, now)
    local _, kind = IsInInstance()
    if kind ~= 'raid' then return nil end
    if type(message) ~= 'string' or (type(issecretvalue) == 'function' and issecretvalue(message)) then return nil end
    -- Objet de qualité connue trop faible (couleur du lien) : écarté avant les motifs et GetItemInfo
    -- (la plupart des messages de butin d'un raid : tissus, compos, objets gris ou verts)
    local shown = message:match('|c%x%x(%x%x%x%x%x%x)|Hitem:')
    if shown and (QUALITY_BY_COLOR[shown:lower()] or Q.LOOT_MIN_QUALITY) < Q.LOOT_MIN_QUALITY then return nil end
    local player, link = Q.ParseLootMessage(message)
    local item = link and tonumber(link:match('|Hitem:(%d+)'))
    if not player or not item then return nil end
    player = player:match('^[^%-]+')
    local color = link:match('|c%x%x(%x%x%x%x%x%x)')
    -- Forever ne charge pas les anciennes fonctions (Blizzard_Deprecated) : GetItemInfo global absent
    local itemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    local quality = itemInfo and select(3, itemInfo(link)) or nil
    quality = quality or (color and QUALITY_BY_COLOR[color:lower()])
    if (quality or 0) < Q.LOOT_MIN_QUALITY then return nil end
    local class, guildRaid = groupInfo(player)
    if not guildRaid then return nil end
    if Quintessence.SameName(player, Quintessence.PlayerName()) then class = select(2, UnitClass('player')) end
    local zone, _, _, _, _, _, _, instanceID = GetInstanceInfo()
    local boss = Q.lastBoss and now - Q.lastBoss.time <= BOSS_WINDOW and Q.lastBoss.name or nil
    for i, d in ipairs(dropped) do -- (désenchanté par le conseil : ne compte pour personne)
        if d.item == item and now - d.at <= BOSS_WINDOW and sameLooter(d.player, player) then table.remove(dropped, i); return nil end
    end
    local key = now .. ':' .. item .. ':' .. player
    QuinteEventDB.loots[key] = { time = now, item = item, name = link:match('|h%[(.-)%]|h'), quality = quality, player = player,
        class = class, zone = zone, instance = instanceID, boss = boss }
    return key
end

function Q.PruneLoots(now)
    for key, loot in pairs(QuinteEventDB.loots) do
        if type(loot) ~= 'table' or (loot.time or 0) < now - KEEP_DAYS * 86400 then QuinteEventDB.loots[key] = nil end
    end
end

--- /qevent loots : les loots notés depuis 12 h.
function Q.LootSummary()
    local list, since = {}, Q.Now() - 12 * 3600
    for _, loot in pairs(QuinteEventDB.loots) do
        if loot.time >= since then list[#list + 1] = loot end
    end
    table.sort(list, function(a, b) return a.time < b.time end)
    if #list == 0 then return Q.Print('Aucun loot noté ces 12 dernières heures (seulement en raid de guilde, objets épiques et plus).') end
    Q.Print(#list .. ' loot(s) noté(s) ces 12 dernières heures :')
    for i = math.max(1, #list - 14), #list do
        local loot = list[i]
        Q.Print('· ' .. date('%H:%M', loot.time) .. ' ' .. Q.Safe(loot.name or ('objet ' .. loot.item)) .. ' -> ' .. Q.Safe(loot.player)
            .. (loot.boss and (' (' .. Q.Safe(loot.boss) .. ')') or ''))
    end
    Q.Print('Fais /reload puis envoie quinte-event.lua sur la page Importer du site.')
end

local frame = CreateFrame('Frame')
for _, event in ipairs({ 'CHAT_MSG_LOOT', 'ENCOUNTER_END', 'BOSS_KILL' }) do Q.Call(frame.RegisterEvent, frame, event) end
frame:SetScript('OnEvent', function(_, event, a, b, _, _, e)
    if not Q.ready then return end
    -- Un message par objet ramassé dans le groupe : hors instance de raid, rien à faire (ni fermeture ni pcall)
    if event == 'CHAT_MSG_LOOT' then
        local _, kind = IsInInstance()
        if kind ~= 'raid' then return end
    end
    Q.Run('loot', function()
        if event == 'CHAT_MSG_LOOT' then
            if Q.RecordLoot(a, Q.Now()) then Q.Changed(false) end
        elseif event == 'ENCOUNTER_END' then
            if e == 1 and type(b) == 'string' then Q.lastBoss = { name = b, time = Q.Now() } end
        elseif type(b) == 'string' then -- BOSS_KILL : id, nom
            Q.lastBoss = { name = b, time = Q.Now() }
        end
    end)
end)
