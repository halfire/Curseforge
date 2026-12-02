local addonName, Core = ...
--[[
  Quintessence : conteneur des addons de la guilde. Il embarque les bibliothèques, gère seul la synchro de guilde
  (un seul canal d'addon, une seule file d'envoi bridée) et affiche une fenêtre à onglets. Les modules
  (quinte-craft, quinte-caract, quinte-raid, quinte-ride…) s'y enregistrent comme fonctionnalités :

    Quintessence:RegisterModule({ id = 'craft', title = 'Craft', order = 20, version = '0.5.0',
        width = 1078, height = 658, create = function(parent) return frame end, refresh = function() end,
        summary = function() return 'texte court pour l'accueil' end })
    local sync = Quintessence:RegisterSync('craft', QuinteCraftDB, adapter)      -- enregistrements partagés
    local comm = Quintessence:RegisterChannel('ride', function(data, sender, channel) end) -- messages temps réel

  Règle Retail 12+ : aucune écriture dans une table, une fonction ou un cadre de Blizzard.
]]
Quintessence = Core -- seule globale publique de la suite (nom propre, jamais une globale de Blizzard)
Core.name, Core.version = addonName or 'Quintessence', '1.52.23'
Core.modules, Core.syncModules, Core.channels, Core.debug = {}, {}, {}, { errors = {}, slow = {} }

function Core.Call(fn, ...)
    if type(fn) ~= 'function' then return false end
    return pcall(fn, ...)
end
-- Historique des erreurs sur 10 jours (T223) : QuintessenceDB.errorLog = { { at, last, n, src, v, text, stack } },
-- une même erreur regroupée (n fois, dernière à last), 200 au plus, textes bornés. Local, jamais synchronisé ni lu
-- par le site. Lu par la page secrète /quinte erreurs (ErrorLog.lua) ; lastErrors (20 dernières) reste pour l'ancien usage.
Core.ERROR_DAYS, Core.ERROR_MAX = 10, 200
local function clip(text, max)
    text = tostring(text or '')
    return #text > max and (text:sub(1, max) .. '…') or text
end
function Core.ErrorLog()
    if type(QuintessenceDB) ~= 'table' then return {} end
    local log = type(QuintessenceDB.errorLog) == 'table' and QuintessenceDB.errorLog or {}
    local limit = Core.Now() - Core.ERROR_DAYS * 86400
    local kept = {}
    for _, e in ipairs(log) do
        if type(e) == 'table' and type(e.text) == 'string' and (tonumber(e.last) or tonumber(e.at) or 0) >= limit then kept[#kept + 1] = e end
    end
    while #kept > Core.ERROR_MAX do table.remove(kept, 1) end
    QuintessenceDB.errorLog = kept
    return kept
end
--- Note une erreur dans l'historique ; src = addon (« Quintessence », « quinte-map »…), stack facultative.
function Core.LogError(src, context, reason, stack)
    if type(QuintessenceDB) ~= 'table' then return end
    local log = Core.ErrorLog()
    local text = clip(tostring(context or '?') .. ': ' .. tostring(reason), 1000)
    src = clip(src or Core.name, 40)
    local now = Core.Now()
    for i = #log, 1, -1 do
        local e = log[i]
        if e.text == text and e.src == src then
            e.n, e.last = (tonumber(e.n) or 1) + 1, now
            if stack and not e.stack then e.stack = clip(stack, 1500) end
            table.remove(log, i); log[#log + 1] = e -- remonte en dernière position
            return
        end
    end
    log[#log + 1] = { at = now, last = now, n = 1, src = src, v = Core.version, text = text, stack = stack and clip(stack, 1500) or nil }
    while #log > Core.ERROR_MAX do table.remove(log, 1) end
    if Core.ErrorPage and Core.ErrorPage.Refresh then pcall(Core.ErrorPage.Refresh) end
end
function Core.Error(context, reason, stack)
    local entry = context .. ': ' .. tostring(reason)
    local list = Core.debug.errors
    list[#list + 1] = entry
    if #list > 20 then table.remove(list, 1) end
    if type(QuintessenceDB) == 'table' then
        QuintessenceDB.lastErrors = QuintessenceDB.lastErrors or {}
        local saved = QuintessenceDB.lastErrors
        saved[#saved + 1] = date and (date('%H:%M:%S') .. ' ' .. entry) or entry
        while #saved > 20 do table.remove(saved, 1) end
    end
    Core.LogError(Core.name, context, reason, stack)
end
local clock = debugprofilestop
function Core.Run(context, fn, ...)
    local started = clock and clock()
    local ok, result
    if type(fn) ~= 'function' then ok, result = false, 'pas une fonction'
    else
        -- xpcall : la pile d'appels est gardée avec l'erreur (page /quinte erreurs)
        local n, args, stack = select('#', ...), { ... }, nil
        ok, result = xpcall(function() return fn(unpack(args, 1, n)) end, function(e)
            if type(debugstack) == 'function' then local okS, s = pcall(debugstack, 2, 12, 0); if okS then stack = s end end
            return e
        end)
        if not ok then Core.Error(context, result, stack) end
    end
    if started then
        local elapsed = clock() - started
        if elapsed > 50 then Core.debug.slow[context] = math.max(Core.debug.slow[context] or 0, math.floor(elapsed)) end
    end
    return ok, result
end
function Core.Now() return (time or GetServerTime)() end
--- Début de la semaine de jeu (dernier reset hebdomadaire), en secondes comme Core.Now() (tuiles PvP et raids de
--- l'accueil). Le jeu donne le temps restant avant le reset (C_DateAndTime.GetSecondsUntilWeeklyReset, API moderne) ;
--- sans réponse lisible, repli sur mercredi 04:00 UTC (reset européen supposé, à vérifier en jeu sur Forever).
function Core.WeekStart(now)
    now = now or Core.Now()
    local api = C_DateAndTime and C_DateAndTime.GetSecondsUntilWeeklyReset
    if type(api) == 'function' then
        local ok, left = pcall(api)
        if ok and type(left) == 'number' and not (type(issecretvalue) == 'function' and issecretvalue(left))
            and left > 0 and left <= 7 * 86400 then
            return math.floor(now + left - 7 * 86400 + 0.5)
        end
    end
    local day = math.floor((now - 4 * 3600) / 86400) -- jour 0 = jeudi 1er janvier 1970 ; mercredi = jour 6 (mod 7)
    return (day - (day - 6) % 7) * 86400 + 4 * 3600
end
-- Noms : tout passe par LibQuinteSync, qui connaît les noms de WoW Forever (« Prénom Nom », sans royaume, uniques dans
-- la région ; UnitName y renvoie le nom de famille en 2e valeur ; chuchotement refusé avec un royaume).
local Names = LibStub('LibQuinteSync-1.0')
function Core.Realm() return Names.Realm() end
--- Royaume des clés quand le jeu n'en donne plus (client Forever 1.60.1.71037, novembre 2026 : chaîne vide). On reprend
--- celui de ce personnage dans le registre du compte (QuintessenceDB.characterProfile), sinon le plus fréquent de nos
--- personnages : les clés « Prénom Nom-Royaume » restent celles d'avant la mise à jour du jeu, pour les autres membres
--- et pour le site. Sans personnage connu (nouvelle installation), la clé reste sans royaume (« Prénom Nom- »).
function Core.ResolveRealm()
    local game = Names.GameRealm()
    if game ~= '' then return game end
    local profile = type(QuintessenceDB) == 'table' and QuintessenceDB.characterProfile
    local own = type(profile) == 'table' and type(profile.own) == 'table' and profile.own or {}
    local name = Names.PlayerName()
    local me = type(name) == 'string' and name ~= '' and name ~= 'Unknown' and name ~= UNKNOWNOBJECT and Names.CanonicalKey(name)
    local counts, best, mine = {}, nil, nil
    for k, c in pairs(own) do
        local realm = type(c) == 'table' and c.realm
        if type(realm) == 'string' and realm ~= '' then
            counts[realm] = (counts[realm] or 0) + 1
            if me and k == me then mine = realm end
        end
    end
    for realm, n in pairs(counts) do
        if not best or n > counts[best] or (n == counts[best] and realm < best) then best = realm end
    end
    local chosen = mine or best
    if chosen and Names.SetRealm(chosen) then return chosen end
    return Core.Realm()
end
--- Royaume à écrire dans une fiche : celui du jeu tel quel (espaces comprises), sinon celui des clés (Core.Realm).
function Core.RealmName()
    local ok, name = pcall(GetRealmName)
    if ok and type(name) == 'string' and name ~= '' and not (issecretvalue and issecretvalue(name)) then return name end
    return Core.Realm()
end
--- Nom complet du joueur (« Prénom Nom » sur Forever, « Nom » ailleurs).
function Core.PlayerName() return Names.PlayerName() or UnitName('player') end
--- Clé de son personnage dans les données des modules : « Nom-Royaume » (Forever : « Prénom Nom-Royaume »).
function Core.Key() return Core.PlayerName() .. '-' .. Core.Realm() end
Core.PlayerKey = Core.Key
--- Nom complet d'une unité (groupe, raid, cible).
function Core.UnitFullName(unit) return Names.UnitFullName(unit) end
--- WoW Forever (noms « Prénom Nom » uniques dans la région, royaumes cachés) ?
function Core.IsRegional() return Names.Regional() end
--- Deux noms désignent-ils le même personnage (royaume et majuscules mis à part selon le client) ?
function Core.SameName(a, b) return Names.CanonicalKey(a) == Names.CanonicalKey(b) end
--- Nom à afficher (sans royaume sur Forever).
function Core.DisplayName(name) return Names.DisplayName(name) end
--- Clé de comparaison d'un nom (minuscules, sans espaces, royaume réglé selon le client) : à utiliser comme clé de
--- table pour tout ce qui vient du réseau. L'expéditeur d'un message n'a pas toujours la même forme que le nom écrit
--- par le joueur lui-même (« Prénom Nom » ou « Prénom Nom-Royaume » selon le canal) : une alerte rangée sous l'un
--- n'était jamais retrouvée avec l'autre (« Lever l'alerte » sans effet chez les autres).
function Core.CanonicalKey(name) return Names.CanonicalKey(name) end

-- ---------------------------------------------------------------------------------------------------------------------
-- Guilde : les addons ne servent qu'aux membres de Quintessence
-- ---------------------------------------------------------------------------------------------------------------------
Core.GUILD = 'Quintessence'
local function guildKey(name) return (name:gsub('^%s+', ''):gsub('%s+$', ''):lower()) end
--- 'ok' (membre de Quintessence), 'pending' (guilde pas encore donnée par le jeu), 'none' (sans guilde) ou 'other'
--- (autre guilde, nom en 2e valeur). Sans l'API (simulateur), rien à vérifier : 'ok'.
function Core.GuildStatus()
    if type(GetGuildInfo) ~= 'function' then return 'ok' end
    local ok, name = pcall(GetGuildInfo, 'player')
    if ok and type(name) == 'string' and name ~= '' and not (type(issecretvalue) == 'function' and issecretvalue(name)) then
        if guildKey(name) == guildKey(Core.GUILD) then return 'ok', name end
        return 'other', name
    end
    -- Le jeu ne donne la guilde que quelques secondes après la connexion : « sans guilde » seulement ensuite
    if not Core.guildSettled or (IsInGuild and IsInGuild()) then return 'pending' end
    return 'none'
end
--- Raison du blocage ('none' ou 'other', puis le nom de l'autre guilde), nil pour un membre (ou guilde pas encore lue).
--- Édition réduite : .toc avec « ## X-Quinte-Edition: curseforge » ou « site » (ajouté par scripts/build_suite.py).
--- Les membres n'y ont que Craft, Fiches, BiS, Donjons & Quêtes, SOS et PvP ; nil pour le pack complet des officiers.
function Core.Edition()
    local fn = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    if not fn then return nil end
    local ok, value = pcall(fn, 'Quintessence', 'X-Quinte-Edition')
    return ok and (value == 'curseforge' or value == 'site') and value or nil
end
function Core.IsCurseForge() return Core.Edition() == 'curseforge' end

function Core.GuildBlocked()
    local status, name = Core.GuildStatus()
    if status == 'none' or status == 'other' then return status, name end
    return nil
end
local guildWarned, guildWasOk
function Core.GuildChanged()
    local blocked, name = Core.GuildBlocked()
    if blocked and not guildWarned then
        guildWarned = true
        Core.Print('|cffff8040Addons réservés aux membres de la guilde ' .. Core.GUILD .. '|r'
            .. (blocked == 'other' and (' (tu es dans « ' .. Core.Safe(name) .. ' »)') or ' (tu n’es dans aucune guilde)')
            .. ' : synchro et outils de guilde désactivés.')
    elseif not blocked then guildWarned = nil end
    -- Guilde qui devient « Quintessence » (lue, ou rejointe) : la synchro reprend ce qu'elle retenait
    local ok = Core.GuildStatus() == 'ok'
    if ok and guildWasOk == false and Core.sync then Core.Call(Core.sync.Resume, Core.sync) end
    guildWasOk = ok
    if Core.UI and Core.UI.OnGuildChanged then Core.Run('guilde', Core.UI.OnGuildChanged) end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Présence : qui est connecté (SOS, layers et quêtes des déconnectés retirés tout de suite)
-- ---------------------------------------------------------------------------------------------------------------------
local presence = { on = {}, off = {}, handlers = {} }
local function moment() return GetTime and GetTime() or Core.Now() end
--- Le module est prévenu quand un membre se connecte ou se déconnecte : handler(nom, enLigne).
function Core:OnPresence(handler)
    if type(handler) == 'function' then presence.handlers[#presence.handlers + 1] = handler end
end
local function setPresence(name, online, quiet)
    if type(name) ~= 'string' or name == '' then return end
    local key = Names.CanonicalKey(name)
    if online then presence.on[key] = moment() else presence.off[key] = moment() end
    if quiet then return end
    for _, handler in ipairs(presence.handlers) do Core.Run('présence', handler, name, online) end
end
--- Un message reçu de ce membre prouve qu'il est connecté (plus récent que la liste de guilde).
function Core.Seen(name) setPresence(name, true, true) end
--- true si connecté, false si déconnecté, nil si on ne sait pas (liste de guilde pas encore lue, membre inconnu).
function Core.IsOnline(name)
    if type(name) ~= 'string' or name == '' then return nil end
    local key = Names.CanonicalKey(name)
    if key == Names.CanonicalKey(Core.PlayerName() or '') then return true end
    local on, off = presence.on[key], presence.off[key]
    if off and off >= (on or 0) then return false end
    local sync = Core.sync
    local rosterAt = sync and sync.rosterKnown and sync.rosterAt
    if on and (not rosterAt or on >= rosterAt) then return true end
    if not rosterAt then return nil end
    local member = sync.roster and sync.roster[key]
    if not member then return nil end
    if off and off >= rosterAt then return false end
    return member.online and true or false
end
-- « Prénom Nom s'est déconnecté(e). » / « [Prénom Nom] s'est connecté(e). » : modèles tirés des textes du jeu
local systemPattern = Names.SystemPattern
local offlinePattern, onlinePattern
function Core.OnSystemMessage(text)
    if type(text) ~= 'string' or (type(issecretvalue) == 'function' and issecretvalue(text)) then return end
    offlinePattern = offlinePattern or systemPattern(ERR_FRIEND_OFFLINE_S or '%s has gone offline.')
    onlinePattern = onlinePattern or systemPattern(ERR_FRIEND_ONLINE_SS or '|Hplayer:%s|h[%s]|h has come online.')
    local who = offlinePattern and text:match(offlinePattern)
    if who then return setPresence(who, false) end
    who = onlinePattern and text:match(onlinePattern)
    if who then setPresence(who, true) end
end
function Core.Count(t)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    return n
end
--- Nom à utiliser pour chuchoter ou inviter (Forever refuse « Prénom Nom-Royaume »).
function Core.WhisperTarget(name) return Names.WhisperTarget(name) end
--- JAMAIS la saisie du chat de WoW ouverte ou remplie depuis l'addon (ChatFrameUtil.SendTell, OpenChat, InsertLink,
--- ChatFrame_OpenChat…) : le chat garde alors la marque de l'addon jusqu'au /reload, et en donjon ou en combat, où son
--- texte est secret, le code de Blizzard plante à chaque touche (« attempt to compare a secret string value (execution
--- tainted by …) », message parfois pas envoyé ; T256). L'addon écrit une ligne dans le chat avec un lien : c'est le
--- clic du joueur sur ce lien qui fait agir le jeu, par son propre code, sans marque.

--- Lien de joueur pour le chat : clic gauche, le jeu ouvre le chuchotement ; clic droit, son menu (Inviter, Ignorer…).
--- Nil pour un nom illisible (secret en donjon ou en combat) ou qui casserait le lien.
function Core.PlayerLink(name)
    if type(name) ~= 'string' or (type(issecretvalue) == 'function' and issecretvalue(name)) then return nil end
    local target = Core.WhisperTarget(name)
    if type(target) ~= 'string' or target == '' or target:find('[|:%[%]]') then return nil end
    return '|Hplayer:' .. target .. '|h[' .. target .. ']|h'
end
--- Chuchoter à ce joueur : une ligne du chat donne son nom cliquable (voir plus haut). Vrai si la ligne est écrite.
function Core.Whisper(name)
    local link = Core.PlayerLink(name)
    if not link then return false end
    Core.Print('Clique sur |c' .. Core.Style.hex.gold .. link .. '|r pour lui chuchoter.')
    return true
end
-- Liens d'objets écrits par Core.LinkItem (lien → GetTime()) : la liste BiS ne prend pas pour elle le Maj+clic qui les
-- met ensuite dans la saisie.
local printedLinks = {}
--- Vrai si ce lien d'objet vient d'être écrit dans le chat par Core.LinkItem (5 minutes).
function Core.PrintedLink(link)
    local at = type(link) == 'string' and printedLinks[link]
    return at and GetTime and GetTime() - at < 300 or false
end
--- Maj+clic sur un objet de nos fenêtres : écrit son lien dans le chat ; Entrée puis Maj+clic sur ce lien le met dans la
--- saisie, par le code du jeu (voir plus haut). `item` : numéro ou lien d'objet. Renvoie vrai si le clic était un
--- Maj+clic : l'appelant ne fait alors rien d'autre.
function Core.LinkItem(item)
    if not (IsModifiedClick and IsModifiedClick('CHATLINK')) then return false end
    local link = type(item) == 'string' and item:find('|Hitem:', 1, true) and item or nil
    local id = not link and (tonumber(item) or (type(item) == 'string' and tonumber(item:match('item:(%d+)')))) or nil
    if id then
        local fn = (C_Item and C_Item.GetItemInfo) or GetItemInfo
        if fn then
            local ok, _, found = pcall(fn, id)
            if ok and type(found) == 'string' then link = found end
        end
    end
    if not link then
        if id and C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
        if id then Core.Print('Objet pas encore chargé par le jeu, refais Maj+clic dans une seconde.') end
        return true
    end
    local now = GetTime and GetTime() or 0
    for old, at in pairs(printedLinks) do
        if now - at >= 300 then printedLinks[old] = nil end
    end
    printedLinks[link] = now
    Core.Print('Entrée, puis Maj+clic sur ' .. link .. ' pour le mettre dans ton message.')
    return true
end

--- Anciennes clés possibles du joueur dans les données d'un module (avant 1.3.0, WoW Forever : « Prénom-Royaume »,
--- sans le nom de famille). Sur les autres clients, la liste est vide. records (facultatif) : les fiches du module,
--- dont toute autre clé du même personnage est reprise (même nom canonique : « Prénom Nom- », autre royaume).
function Core.LegacyKeys(records)
    local first = UnitName('player')
    local out = {}
    -- (au chargement le jeu donne « Unknown » : rien à déplacer, sinon la fiche partait sous « Unknown-Royaume »)
    if type(first) ~= 'string' or first == '' or first == UNKNOWNOBJECT or first == 'Unknown' then return out end
    local key = Core.Key()
    local candidates = { first .. '-' .. Core.Realm(), first .. '-' .. Names.GameRealm() }
    -- Clé sans royaume (« Prénom Nom- ») prise pendant que le jeu cachait le royaume, avant que le conteneur le retrouve
    if Core.Realm() ~= '' then candidates[#candidates + 1] = Core.PlayerName() .. '-' end
    if type(records) == 'table' then
        local me, found = Names.CanonicalKey(key), {}
        for k in pairs(records) do
            if type(k) == 'string' and k ~= key and Names.CanonicalKey(k) == me then found[#found + 1] = k end
        end
        table.sort(found) -- (ordre stable d'une session à l'autre)
        for _, k in ipairs(found) do candidates[#candidates + 1] = k end
    end
    for _, old in ipairs(candidates) do
        if old ~= key and not out[old] then out[old] = true; out[#out + 1] = old end
    end
    return out
end
--- Déplace la fiche du joueur rangée sous une ancienne clé vers la bonne clé ; rename(fiche) corrige ses champs.
--- Fiche déjà présente sous la bonne clé : merge(fiche, ancienne) les réunit, sinon la plus récente (updated) reste.
--- Appel gardé et refait à la connexion (Core.MigrateSelfAgain) : à l'ADDON_LOADED d'une connexion (pas d'un /reload),
--- le jeu donne « Unknown » pour le joueur, rien ne pouvait être déplacé et la fiche « Prénom Nom- » de la période du
--- royaume caché restait à côté de « Prénom Nom-Royaume » : fiche et craft en double (Bêta 1.52.12, rapport du GM).
local selfMigrations = {}
function Core.MigrateSelf(records, rename, merge)
    if type(records) ~= 'table' then return false end
    local remembered = false
    for _, m in ipairs(selfMigrations) do
        if m.records == records then m.rename, m.merge, remembered = rename, merge, true end
    end
    if not remembered then selfMigrations[#selfMigrations + 1] = { records = records, rename = rename, merge = merge } end
    local key, moved = Core.Key(), false
    local me = Names.CanonicalKey(key)
    for _, old in ipairs(Core.LegacyKeys(records)) do
        local record = records[old]
        -- (copie reçue de sa propre fiche sous une autre clé : jamais utile, la sienne fait foi)
        if type(record) == 'table' and record.source ~= 'self' and Names.CanonicalKey(old) == me then
            records[old] = nil; moved = true
        elseif type(record) == 'table' and record.source == 'self' then
            if record.realm == '' and Core.Realm() ~= '' then record.realm = Core.Realm() end
            local current = records[key]
            if type(current) ~= 'table' then records[key] = record; if rename then rename(record) end
            elseif merge then merge(current, record)
            elseif (tonumber(record.updated) or 0) > (tonumber(current.updated) or 0) then
                records[key] = record; if rename then rename(record) end
            end
            -- (fiche déplacée datée de maintenant : elle remplace chez les autres la copie gardée sous l'ancienne clé)
            if records[key] == record and type(record.updated) == 'number' then
                record.updated = math.max(Core.Now(), record.updated + 1)
            end
            records[old] = nil; moved = true
        end
    end
    return moved
end
--- Refait les déplacements des modules une fois le nom du joueur et son royaume sûrs (PLAYER_LOGIN, avant la synchro).
function Core.MigrateSelfAgain()
    local moved = false
    for _, m in ipairs(selfMigrations) do
        if Core.MigrateSelf(m.records, m.rename, m.merge) then moved = true end
    end
    return moved
end
--- Invite ce joueur dans le groupe.
function Core.Invite(name)
    local invite = (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
    if invite then Core.Call(invite, Core.WhisperTarget(name)) end
end
function Core.Safe(text) return (tostring(text or ''):gsub('|', '||')) end
function Core.Print(text)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage((Core.Style.ChatText or tostring)('|cff70d5bfQuintessence|r ' .. text))
    end
end

--- Déclare un module (fonctionnalité). Peut être appelé avant ou après l'initialisation du conteneur.
function Core:RegisterModule(def)
    assert(type(def) == 'table' and type(def.id) == 'string' and def.id:match('^[%w_]+$'), 'module invalide')
    def.title = def.title or def.id
    def.order = def.order or 100
    self.modules[def.id] = def
    if self.UI and self.UI.OnModulesChanged then self.UI.OnModulesChanged() end
    return def
end

function Core:ModuleList()
    local list = {}
    -- def.visible : onglet réservé à certains joueurs (ex. Annonces, pour les officiers)
    for _, m in pairs(self.modules) do if not m.visible or m.visible() then list[#list + 1] = m end end
    table.sort(list, function(a, b) if a.order ~= b.order then return a.order < b.order end return a.id < b.id end)
    return list
end

-- Initialisation à ADDON_LOADED du conteneur (avant celle des modules, qui en dépendent)
function Core.Init()
    if Core.ready then return end
    if type(QuintessenceDB) ~= 'table' then QuintessenceDB = {} end
    QuintessenceDB.format = QuintessenceDB.format or 1
    if QuintessenceDB.syncEnabled == nil then QuintessenceDB.syncEnabled = true end
    -- Dernier onglet gardé d'une session à l'autre jusqu'à la 1.52.19 : la fenêtre retient maintenant sa page en
    -- mémoire de session seulement (UI.lua, T287), l'ancien champ est effacé (jamais lu par le site)
    QuintessenceDB.lastTab = nil
    -- Interface choisie (moderne par défaut), fixée pour la session avant la création de toute fenêtre
    QuintessenceDB.theme = Core.Style.ThemeName(QuintessenceDB.theme) or 'modern'
    Core.Style.Apply(QuintessenceDB.theme)
    -- Royaume caché par le jeu : retrouvé avant que les modules calculent leurs clés (leur ADDON_LOADED vient après)
    Core.Run('royaume', Core.ResolveRealm)
    Core.ready = true
    Core.Run('synchro', Core.SyncInit)
    if Core.Versions then Core.Run('versions', Core.Versions.Init) end
end

-- Liste de guilde redemandée chaque minute (le jeu la bride à 10 s) : l'état « en ligne » des membres reste frais
local function rosterTicker()
    if IsInGuild and IsInGuild() and C_GuildInfo and C_GuildInfo.GuildRoster then Core.Call(C_GuildInfo.GuildRoster) end
    if C_Timer and C_Timer.After then C_Timer.After(60, rosterTicker) end
end

local frame = CreateFrame('Frame')
for _, event in ipairs({ 'ADDON_LOADED', 'PLAYER_LOGIN', 'ADDON_ACTION_FORBIDDEN', 'ADDON_ACTION_BLOCKED', 'PLAYER_GUILD_UPDATE', 'CHAT_MSG_SYSTEM' }) do
    Core.Call(frame.RegisterEvent, frame, event)
end
frame:SetScript('OnEvent', function(_, event, arg, arg2)
    Core.Run(event, function()
        if event == 'ADDON_ACTION_FORBIDDEN' or event == 'ADDON_ACTION_BLOCKED' then
            local who = tostring(arg or '?')
            local fn = tostring(arg2 or '?')
            if who:lower():find('quinte', 1, true) then
                -- Compté pendant l'appel : l'envoi en cours sait tout de suite que le jeu l'a bloqué (SecureSend.lua)
                if Core.SecureSend and Core.SecureSend.NoteBlocked then Core.SecureSend.NoteBlocked() end
                Core.Error(event, who .. ' -> ' .. fn, type(debugstack) == 'function' and select(2, pcall(debugstack, 3, 12, 0)) or nil)
                Core.Print('|c' .. Core.Style.hex.red .. '[' .. event .. ']|r ' .. Core.Safe(who) .. ' a tenté d’appeler ' .. Core.Safe(fn) .. ' (/quinte erreurs pour le détail).')
            end
            return
        end
        if event == 'ADDON_LOADED' then
            if arg == Core.name then Core.Init() end
            return
        end
        if event == 'CHAT_MSG_SYSTEM' then return Core.OnSystemMessage(arg) end
        if event == 'PLAYER_GUILD_UPDATE' then
            if Core.GuildStatus() ~= 'pending' then Core.guildSettled = true end
            return Core.GuildChanged()
        end
        Core.Init()
        -- (nom du joueur sûr à la connexion : royaume de ce personnage précis s'il était encore « Unknown » au chargement)
        Core.Run('royaume', Core.ResolveRealm)
        -- (fiches du joueur des modules réunies sous sa clé : à l'ADDON_LOADED, le nom pouvait encore être « Unknown »)
        Core.Run('fiches du joueur', Core.MigrateSelfAgain)
        Core.StartSync()
        Core.MinimapCreate()
        if not Core.loginDone then
            Core.loginDone = true
            -- Guilde considérée comme connue 15 s après la connexion (ou dès PLAYER_GUILD_UPDATE)
            if C_Timer and C_Timer.After then
                C_Timer.After(15, function() Core.guildSettled = true; Core.Run('guilde', Core.GuildChanged) end)
                C_Timer.After(20, rosterTicker)
            end
            if Core.GuildStatus() == 'ok' then Core.guildSettled = true end
        end
    end)
end)

SLASH_QUINTESSENCE1, SLASH_QUINTESSENCE2 = '/quinte', '/quintessence'
SlashCmdList.QUINTESSENCE = function(message)
    Core.Run('commande', function()
        local command, value = (message or ''):match('^%s*(%S*)%s*(.-)%s*$')
        if command == '' then Core.UI.Toggle()
        elseif command == 'sync' then
            if value == 'off' then Core:SetSyncEnabled(false)
            elseif value == 'on' then Core:SetSyncEnabled(true)
            elseif value == 'now' then if Core.sync then Core.sync:Announce() end
            elseif value == 'stats' then return Core.SyncStats()
            else return Core.Print('/quinte sync on|off|now|stats · /quinte test') end
            Core.Print('Synchro : ' .. (QuintessenceDB.syncEnabled and 'activée' or 'désactivée'))
        elseif command == 'profil' then Core.Profile.Open()
        elseif command == 'visite' or command == 'tour' then if Core.Tour then Core.Tour.Start() end
        -- (1.52.11, T252) fenêtre de diagnostic à copier ; « /quinte debug chat » : l'ancien résumé dans le chat
        elseif command == 'debug' then
            if value == 'chat' or not (Core.Diagnostic and Core.Diagnostic.Open) then Core.Debug() else Core.Diagnostic.Open() end
        elseif command == 'erreurs' or command == 'errors' or command == 'error' then Core.ShowErrors(value)
        elseif command == 'test' then Core.Test()
        elseif command == 'versions' or command == 'version' then
            if Core.Versions then Core.Versions.Check(); if Core.Officers then Core.Officers.Open('versions') end end
        elseif command == 'journal' then
            if not (Core.Officers and Core.Officers.Open('journal')) then Core.Print('Journal de guilde : réservé aux officiers (rangs 0 et 1).') end
        elseif command == 'chemin' then Core.Navigation.Command(value)
        elseif command == 'minimap' then Core.MinimapToggle()
        elseif command == 'taille' or command == 'size' or command == 'scale' then
            local pct = tonumber((value:gsub('%%', '')))
            if value == '+' then Core.UI.StepScale(1) elseif value == '-' then Core.UI.StepScale(-1)
            elseif pct then Core.UI.SetScalePercent(pct)
            elseif value ~= '' then return Core.Print('/quinte taille 50 à 200 (100 = taille normale) · /quinte taille + ou -') end
            Core.Print('Taille de la fenêtre : ' .. Core.UI.ScalePercent() .. ' % · /quinte taille 50 à 200, + ou -')
        elseif command == 'interface' or command == 'theme' then
            if value == '' then
                return Core.Print('Interface : ' .. Core.Style.THEMES[Core.Style.theme].label .. ' · /quinte interface moderne|classique|futuriste')
            end
            Core.SetTheme(value)
        elseif Core.modules[command] then Core.UI.Open(command)
        else
            Core.Print('/quinte : ouvrir la fenêtre · /quinte <module> · /quinte visite · /quinte versions · /quinte journal · /quinte sync on|off|now|stats · /quinte test · /quinte debug · /quinte minimap · /quinte taille 50-200 · /quinte interface moderne|classique|futuriste')
        end
    end)
end

--- /quinte sync stats (1.45.0) : messages et octets de la dernière heure, par sorte et module (envoyés, reçus), pour
--- mesurer la synchro en jeu avant et après un changement. Les plus lourds d'abord, 14 lignes au plus par sens.
function Core.SyncStats()
    if not (Core.sync and Core.sync.Traffic) then return Core.Print('Synchro non initialisée.') end
    local KIND = { S = 'résumé', H = 'bonjour', A = 'réponse au bonjour', W = 'demande de liste', M = 'liste', U = 'changement',
        R = 'demande', D = 'données', P = 'ping', O = 'réponse au ping', X = 'temps réel' }
    local rows = Core.sync:Traffic()
    local totals = { queued = { 0, 0 }, out = { 0, 0 }, ['in'] = { 0, 0 } }
    for _, row in ipairs(rows) do
        local t = totals[row.dir]
        if t then t[1] = t[1] + row.messages; t[2] = t[2] + row.bytes end
    end
    local status = Core.sync:Status()
    Core.Print(string.format('Synchro, dernière heure : %d message(s) préparé(s), %d envoyé(s) (acceptés par le jeu, %d Ko), %d reçu(s) (%d Ko) ; %d en file maintenant.',
        totals.queued[1], totals.out[1], math.floor(totals.out[2] / 1024), totals['in'][1], math.floor(totals['in'][2] / 1024), status.queued or 0))
    local LABEL = { out = 'envoyé', ['in'] = 'reçu' }
    for _, dir in ipairs({ 'out', 'in' }) do
        local shown = 0
        for _, row in ipairs(rows) do
            if row.dir == dir and shown < 14 then
                shown = shown + 1
                local kind, what = row.name:match('^(%u):?(.*)$')
                Core.Print(string.format('  %s %s%s · %s : %d message(s), %d Ko', LABEL[dir],
                    KIND[kind or ''] or row.name, (what and what ~= '') and (' ' .. Core.Safe(what)) or '', row.channel or '?',
                    row.messages, math.floor(row.bytes / 1024)))
            end
        end
    end
    if (status.lost or 0) > 0 or (status.full or 0) > 0 or (status.failed or 0) > 0 then
        Core.Print(string.format('  refusés par le jeu : %d · perdus pendant un combat : %d · file pleine : %d', status.failed or 0, status.lost or 0, status.full or 0))
    end
end

--- Change d'interface ('modern', 'classic' ou 'future', mots français acceptés) : enregistrée puis interface rechargée, car
--- toutes les fenêtres (conteneur et modules) sont construites avec le thème du chargement.
function Core.SetTheme(name)
    local theme = Core.Style.ThemeName(name)
    if not theme then return Core.Print('Interface inconnue : /quinte interface moderne|classique|futuriste') end
    QuintessenceDB.theme = theme
    if theme == Core.Style.theme then return Core.Print('Interface ' .. Core.Style.THEMES[theme].label .. ' déjà active.') end
    Core.Print('Interface ' .. Core.Style.THEMES[theme].label .. ' choisie : rechargement de l’interface…')
    local reload = (C_UI and C_UI.Reload) or ReloadUI
    if not (reload and Core.Call(reload)) then Core.Print('Tape /reload pour l’appliquer.') end
end

function Core.Debug()
    local names = {}
    for _, m in ipairs(Core:ModuleList()) do names[#names + 1] = m.id .. ' ' .. tostring(m.version or '?') end
    Core.Print('Conteneur ' .. Core.version .. ' (dossier ' .. Core.Safe(Core.name) .. ') · modules : ' .. (#names > 0 and table.concat(names, ', ') or 'aucun')
        .. ' · interface ' .. tostring(Core.Style and Core.Style.theme))
    local state = Core.sync and Core.sync:Status()
    if state then
        Core.Print('Synchro : ' .. (state.enabled and 'on' or 'off') .. ', file=' .. state.queued .. ', réassemblages=' .. state.buffers
            .. ', report=' .. state.deferred .. ', refus=' .. state.rejected)
        Core.Print('Envois ' .. state.sent .. ' (échecs ' .. state.failed .. ', nouveaux essais ' .. state.retries .. ', dernier code '
            .. Core.ResultName(state.lastResult) .. ') · reçus '
            .. state.received .. (state.lastFrom and (' (dernier : ' .. Core.Safe(state.lastFrom) .. ')') or '') .. ' · en attente ' .. state.waiting
            .. ' · inconnus ' .. state.strangers)
        Core.Print('Moi : ' .. Core.Safe(tostring(state.player)) .. (state.regional and ' (noms régionaux, WoW Forever)' or '')
            .. ' · demandes en cours ' .. state.pending .. ' · en attente ' .. state.wants)
        local gstatus, gname = Core.GuildStatus()
        Core.Print('Guilde du personnage : ' .. Core.Safe(gname or '?') .. ' (' .. ({ ok = 'membre de ' .. Core.GUILD, pending = 'en lecture', none = 'aucune', other = 'autre guilde : addons coupés' })[gstatus] .. ')')
        Core.Print('Guilde : ' .. state.roster .. ' membres lus' .. (state.rosterKnown and '' or ' (liste pas encore reçue)')
            .. ' · préfixe ' .. tostring(state.prefix) .. ' · ChatThrottleLib ' .. tostring(state.ctl) .. ' · moi ' .. Core.Safe(Core.Key()))
        local restricted = C_ChatInfo.AreOutgoingAddonChatMessagesRestricted
        if restricted then
            local ok, value = pcall(restricted)
            -- Indication seulement : sur WoW Forever elle répond « oui » alors que les messages partent
            Core.Print('Indicateur de restriction du jeu : ' .. (ok and tostring(value) or 'erreur') .. ' (ignoré, seul le code d’envoi compte)')
        end
    end
    if Core.Blacklist then Core.Print('Liste noire : clic droit portrait ' .. Core.Blacklist.menu .. ' · /quinte noire') end
    if Core.Versions then Core.Print('Versions : ' .. Core.Versions.Summary() .. ' · /quinte versions pour vérifier la guilde') end
    if Core.GuildLog then Core.Print('Journal de guilde : ' .. Core.GuildLog.Summary()) end
    for context, ms in pairs(Core.debug.slow) do Core.Print('Traitement lent : ' .. Core.Safe(context) .. ' ' .. ms .. ' ms') end
    for _, errorText in ipairs(Core.debug.errors) do Core.Print('|cffff6060Erreur session :|r ' .. Core.Safe(errorText)) end
    if QuintessenceDB and type(QuintessenceDB.lastErrors) == 'table' and #QuintessenceDB.lastErrors > 0 and #Core.debug.errors == 0 then
        Core.Print('Dernières erreurs enregistrées (' .. #QuintessenceDB.lastErrors .. ') : tape /quinte erreurs pour les afficher.')
    end
end

function Core.ShowErrors(arg)
    if arg == 'clear' or arg == 'vider' then
        Core.debug.errors = {}
        if QuintessenceDB then QuintessenceDB.lastErrors = {}; QuintessenceDB.errorLog = {} end
        if Core.ErrorPage and Core.ErrorPage.Refresh then pcall(Core.ErrorPage.Refresh) end
        return Core.Print('Journal des erreurs Quintessence vidé.')
    end
    -- Page secrète (pas dans la barre latérale) : historique de 10 jours, à copier-coller (ErrorLog.lua)
    if arg ~= 'chat' and Core.ErrorPage and Core.ErrorPage.Open then
        local ok = Core.Call(Core.ErrorPage.Open)
        if ok then return end
    end
    local log = Core.ErrorLog()
    Core.Print('=== Erreurs Quintessence (' .. Core.ERROR_DAYS .. ' derniers jours) ===')
    if #log == 0 then return Core.Print('|c' .. Core.Style.hex.mint .. 'Aucune erreur ni action bloquée enregistrée.|r') end
    for i, e in ipairs(log) do
        Core.Print(string.format('|cffff8040[%d]|r %s %s%s', i, Core.Safe(e.src or '?'), Core.Safe(e.text), (tonumber(e.n) or 1) > 1 and (' (x' .. e.n .. ')') or ''))
    end
    Core.Print('Tape |c' .. Core.Style.hex.gold .. '/quinte erreurs vider|r pour effacer cet historique.')
end

-- /quinte test : ping de guilde, chaque membre qui a le conteneur répond en privé avec ses versions.
-- m : texte lisible (lu par les versions ≤ 1.7.1) ; t : table { id = version } pour l'outil Versions (1.8.0+)
function Core.Info()
    local modules = {}
    for _, m in ipairs(Core:ModuleList()) do
        if m.id ~= 'versions' and m.id ~= 'annonces' then modules[#modules + 1] = m.id .. ' ' .. tostring(m.version or '?') end
    end
    return { v = Core.version, m = table.concat(modules, ', '):sub(1, 200), t = Core.Versions and Core.Versions.Mine().m or nil }
end
function Core.Pong(sender, info)
    -- Versions enregistrées pour l'onglet Versions ; pendant /quinte versions, pas une ligne par réponse
    if Core.Versions and Core.Versions.OnPong(sender, info) then return end
    Core.test = Core.test or {}
    Core.test[#Core.test + 1] = sender
    info = type(info) == 'table' and info or {}
    local mine = Core.version
    local version = type(info.v) == 'string' and info.v:sub(1, 20) or '?'
    Core.Print('Réponse de ' .. Core.Safe(sender) .. ' : conteneur ' .. Core.Safe(version)
        .. (type(info.m) == 'string' and (' · ' .. Core.Safe(info.m:sub(1, 200))) or '')
        .. (version ~= mine and ' |cffff8040(version différente de la tienne : ' .. mine .. ')|r' or ''))
end
function Core.Test()
    if not Core.sync then return Core.Print('Synchro non initialisée.') end
    if not IsInGuild() then return Core.Print('Tu n’es pas dans une guilde : la synchro ne fonctionne qu’entre membres.') end
    local blocked, guildName = Core.GuildBlocked()
    if blocked == 'other' then return Core.Print('Tu es dans « ' .. Core.Safe(guildName) .. ' » : la synchro est réservée à la guilde ' .. Core.GUILD .. '.') end
    local state = Core.sync:Status()
    if not state.enabled then return Core.Print('Synchro coupée : /quinte sync on') end
    if state.deferred ~= 'non' then Core.Print('Synchro en pause : ' .. state.deferred .. ' (le test partira dès que possible).') end
    Core.test = {}
    Core.sync:Ping(Core.Info())
    Core.Print('Test envoyé à la guilde, réponses dans les 15 secondes…')
    C_Timer.After(15, function()
        local n = #(Core.test or {})
        if n == 0 then
            Core.Print('Aucune réponse. Vérifie que l’autre joueur a le même conteneur Quintessence ' .. Core.version
                .. ' activé (pas « obsolète » dans la liste des addons) et la synchro active, puis /quinte debug.')
        else
            Core.Print(n .. ' membre(s) ont répondu : la synchro passe. Échange des données dans la minute.')
        end
    end)
end

-- Nom du code de retour de C_ChatInfo.SendAddonMessage (Enum.SendAddonMessageResult), pour les messages au joueur
function Core.ResultName(code)
    if code == nil then return 'aucun' end
    for name, value in pairs(Enum and Enum.SendAddonMessageResult or {}) do
        if value == code then return tostring(code) .. ' ' .. name end
    end
    return tostring(code)
end
-- Premier envoi refusé par le jeu dans la session : un seul message dans le chat, avec le code
function Core.Problem(code, channel)
    Core.Print('Le jeu a refusé un message de synchro (' .. Core.ResultName(code) .. ', canal ' .. tostring(channel or '?')
        .. '). La synchro continue d’essayer ; /quinte debug pour le détail.')
end
