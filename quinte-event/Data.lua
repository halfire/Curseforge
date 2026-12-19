local _, Q = ...
--[[
  Données : QuinteEventDB = {
      format = 1,
      feedGenerated = 1793043318,              -- date du dernier flux reçu du site (Feed.lua)
      raids = { [12] = { id, title, instance, instanceName, kind, startsAt, size, description, locked, updated } },
      signups = { ["12:Nom-Royaume"] = { raid, character, realm, class, role, status, comment, updated, source } },
      loots = { ... },                          -- loots de raid notés en jeu (voir Loot.lua)
      raidGroups = { ["12:Nom-Royaume"] = { raid, character, realm, group, updated, by } }, -- 0.8.0 : sous-événements
      removed = { [12] = { id, updated, startsAt } },  -- 0.15.0 : raids supprimés sur le site (updated = date du flux qui l'a vu)
  }
  Raid supprimé sur le site (0.15.0) : l'officier qui reçoit le flux le voit absent et garde une trace de la suppression
  (removed) jusqu'au lendemain du raid. La synchro la fait circuler (« x:<id> ») : les membres l'effacent aussi, et personne
  ne le reprend plus à un joueur qui l'a encore. Avant, l'addon l'effaçait sans trace et la synchro le ramenait aussitôt.
  Un raid plus récent que la suppression (recréé, ou restauré sur le site) l'emporte et efface la trace.
  Événement général et sous-événements (0.8.0) : les membres s'inscrivent à l'événement (signups) ; les Raid Leaders
  composent ensuite 1 à 3 rosters avec ses inscrits, le même soir (0.11.0 : « roster » = groupe ; le nombre de rosters est
  le plus grand roster occupé, raid.groups venu du site n'est plus qu'une proposition pour le remplissage automatique ;
  raidGroups = groupe de chaque inscrit, 0 = aucun, choisi sur le site (by = 'site') ou en jeu par un Raid Leader
  (by = sa clé). Le groupe a sa propre date (updated) : changer de statut ne change pas de groupe ; le choix le plus récent
  gagne, d'où qu'il vienne.
  kind : onglet du calendrier, "raid" (instance) ou "activity" (PvP, donjons, leveling, événement de guilde).
  Règle commune avec le site : pour un raid comme pour une inscription, la donnée la plus récente (updated) gagne.
  source : "game" (réponse du calendrier du jeu ; avant 0.18.0, inscription faite dans l'addon), "site" ou "discord" (reçues du site par le flux).
]]

Q.ROLES = { 'TANK', 'HEAL', 'DPS' }
Q.ROLE_LABELS = { TANK = 'Tank', HEAL = 'Soigneur', DPS = 'DPS' }
Q.STATUS_LABELS = { present = 'Présent', late = 'En retard', tentative = 'Incertain', absent = 'Absent', bench = 'Réserve' }
-- Rôles possibles par classe (jetons anglais de UnitClass) ; classe inconnue = tous les rôles.
Q.CLASS_ROLES = {
    WARRIOR = { TANK = true, DPS = true }, PALADIN = { TANK = true, HEAL = true, DPS = true },
    HUNTER = { DPS = true }, ROGUE = { DPS = true }, PRIEST = { HEAL = true, DPS = true }, MAGE = { DPS = true },
    WARLOCK = { DPS = true }, DRUID = { TANK = true, HEAL = true, DPS = true }, SHAMAN = { TANK = true, HEAL = true, DPS = true },
    DEATHKNIGHT = { TANK = true, DPS = true }, MONK = { TANK = true, HEAL = true, DPS = true },
    DEMONHUNTER = { TANK = true, DPS = true }, EVOKER = { HEAL = true, DPS = true },
}
local SOURCES = { game = true, site = true, discord = true }
-- Instances de raid connues du site ; tout le reste est une activité (même règle que event_kind() côté site)
Q.RAID_INSTANCES = { ONY = true, HYJAL = true, BARROW = true, MC = true, BWL = true, ZG = true, AQ20 = true, AQ40 = true, NAXX = true }
Q.MAX_GROUPS = 3

function Q.KindOf(raid)
    if raid.kind == 'raid' or raid.kind == 'activity' then return raid.kind end
    return Q.RAID_INSTANCES[raid.instance or ''] and 'raid' or 'activity'
end

-- Raid facultatif (0.19.0) : raid prévu pour 10 joueurs ou moins. Même règle que raid_is_optional() du site (game.php) :
-- les changer ensemble. Il reste un raid (calendrier du jeu, verrou) ; seul son onglet change.
Q.OPTIONAL_SIZE = 10
Q.TABS = { 'raid', 'optional', 'activity' }
Q.TAB_LABELS = { raid = 'Raids', optional = 'Facultatifs', activity = 'Activités' }
function Q.IsOptional(raid)
    local size = tonumber(raid.size) or 0
    return Q.KindOf(raid) == 'raid' and size > 0 and size <= Q.OPTIONAL_SIZE
end
--- Onglet du calendrier d'un événement : "raid", "optional" ou "activity".
function Q.TabOf(raid) return Q.IsOptional(raid) and 'optional' or Q.KindOf(raid) end
local MAX_DESCRIPTION = 2000

function Q.CanPlay(class, role)
    local roles = Q.CLASS_ROLES[class or '']
    return roles == nil or roles[role] == true
end

-- ---------------------------------------------------------------------------
-- Validation (flux du site et données reçues par la synchro)
-- ---------------------------------------------------------------------------

local function integer(n, lo, hi) return type(n) == 'number' and n == n and n % 1 == 0 and n >= lo and n <= hi end
local function str(s, max) return type(s) == 'string' and #s > 0 and #s <= max and not s:find('[%z\1-\8\11\12\14-\31]') end
local function optionalStr(s, max) if s == nil then return true end return str(s, max) end
-- (royaume vide permis : joueur dont le jeu cache le royaume, client Forever 71037, sans historique pour le retrouver)
local function realmStr(s) return s == '' or optionalStr(s, 64) end

function Q.ValidRaid(r, now)
    if type(r) ~= 'table' or not integer(r.id, 1, 2e9) or not str(r.title, 120) or not integer(r.startsAt, 0, 4e9)
        or not integer(r.size, 1, 80) or not integer(r.updated, 0, now + 300) then return nil end
    if not optionalStr(r.instance, 32) or not optionalStr(r.instanceName, 80) or not optionalStr(r.description, MAX_DESCRIPTION) then return nil end
    if r.kind ~= nil and r.kind ~= 'raid' and r.kind ~= 'activity' then return nil end
    if r.groups ~= nil and not integer(r.groups, 0, Q.MAX_GROUPS) then return nil end
    return { id = r.id, title = r.title, instance = r.instance, instanceName = r.instanceName, kind = r.kind, startsAt = r.startsAt,
        size = r.size, description = r.description, locked = r.locked == true, groups = (r.groups or 0) > 0 and r.groups or nil,
        updated = r.updated }
end

function Q.ValidSignup(s, now)
    -- (nom complet sur WoW Forever : « Prénom Nom », jusqu'à 25 lettres, accents sur 2 octets)
    if type(s) ~= 'table' or not integer(s.raid, 1, 2e9) or not str(s.character, 64) or not integer(s.updated, 0, now + 300) then return nil end
    if not realmStr(s.realm) or not optionalStr(s.comment, 200) then return nil end
    if s.class ~= nil and not (str(s.class, 20) and s.class:match('^[A-Z_]+$')) then return nil end
    if not Q.ROLE_LABELS[s.role] or not Q.STATUS_LABELS[s.status] or not SOURCES[s.source or 'game'] then return nil end
    return { raid = s.raid, character = s.character, realm = s.realm, class = s.class, role = s.role, status = s.status,
        comment = s.comment, updated = s.updated, source = s.source or 'game' }
end

--- Groupe d'un inscrit (sous-événement) : group 0 (aucun) à 3 ; by = 'site' ou clé « Nom-Royaume » de l'officier.
function Q.ValidAssign(g, now)
    if type(g) ~= 'table' or not integer(g.raid, 1, 2e9) or not str(g.character, 64) or not integer(g.updated, 1, now + 300)
        or not integer(g.group, 0, Q.MAX_GROUPS) or not realmStr(g.realm) or not str(g.by, 80) then return nil end
    return { raid = g.raid, character = g.character, realm = g.realm, group = g.group, updated = g.updated, by = g.by }
end

--- Raid supprimé sur le site (0.15.0) : updated = date du flux qui l'a vu absent, startsAt = début du raid (oubli au lendemain).
function Q.ValidRemoved(t, now)
    if type(t) ~= 'table' or not integer(t.id, 1, 2e9) or not integer(t.updated, 1, now + 300) or not integer(t.startsAt, 0, 4e9) then return nil end
    return { id = t.id, updated = t.updated, startsAt = t.startsAt }
end

-- ---------------------------------------------------------------------------
-- Écriture (la donnée la plus récente gagne)
-- ---------------------------------------------------------------------------

function Q.CharKeyOf(s) return s.character .. '-' .. ((s.realm or Q.RealmName()):gsub('%s', '')) end
function Q.SignupKey(raidId, charKey) return tostring(raidId) .. ':' .. charKey end

--- Trace de la suppression d'un raid sur le site, s'il y en a une.
function Q.Removed(id)
    local t = type(QuinteEventDB.removed) == 'table' and QuinteEventDB.removed[id]
    return type(t) == 'table' and t or nil
end

function Q.PutRaid(r)
    local gone = Q.Removed(r.id)
    if gone and (gone.updated or 0) >= r.updated then return false end -- supprimé sur le site après cette version
    local old = QuinteEventDB.raids[r.id]
    if old and (old.updated or 0) >= r.updated then return false end
    QuinteEventDB.raids[r.id] = r
    if gone then QuinteEventDB.removed[r.id] = nil end -- recréé ou restauré depuis la suppression
    return true
end

function Q.PutSignup(s)
    if Q.Removed(s.raid) then return false end
    local key = Q.SignupKey(s.raid, Q.CharKeyOf(s))
    local old = QuinteEventDB.signups[key]
    if old and (old.updated or 0) >= s.updated then return false end
    QuinteEventDB.signups[key] = s
    return true
end

function Q.PutAssign(g)
    if Q.Removed(g.raid) then return false end
    local key = Q.SignupKey(g.raid, Q.CharKeyOf(g))
    local old = QuinteEventDB.raidGroups[key]
    if old and (old.updated or 0) >= g.updated then return false end
    QuinteEventDB.raidGroups[key] = g
    return true
end

local function dropRaid(id)
    QuinteEventDB.raids[id] = nil
    for key, s in pairs(QuinteEventDB.signups) do if s.raid == id then QuinteEventDB.signups[key] = nil end end
    for key, g in pairs(QuinteEventDB.raidGroups) do if g.raid == id then QuinteEventDB.raidGroups[key] = nil end end
end

--- Note la suppression d'un raid et l'efface, sauf s'il a changé depuis (raid plus récent que la suppression).
function Q.PutRemoved(t)
    local old = Q.Removed(t.id)
    if old and (old.updated or 0) >= t.updated then return false end
    local raid = QuinteEventDB.raids[t.id]
    if raid and (raid.updated or 0) > t.updated then return false end
    if type(QuinteEventDB.removed) ~= 'table' then QuinteEventDB.removed = {} end
    QuinteEventDB.removed[t.id] = t
    dropRaid(t.id)
    return true
end

--- Intègre le flux du site (Feed.lua, écrit par le programme de synchro sur la machine d'un officier).
function Q.MergeFeed()
    local feed = QuinteEventFeed or QuinteRaidFeed
    if type(feed) ~= 'table' or feed.format ~= 1 or type(feed.raids) ~= 'table' or not integer(feed.generated, 0, 4e9) then return end
    if feed.generated <= (QuinteEventDB.feedGenerated or 0) then return end -- flux déjà intégré
    local now, changed, present = math.max(Q.Now(), feed.generated), false, {}
    for _, raw in ipairs(feed.raids) do
        -- (un raid du flux reste « présent » même illisible : jamais pris pour une suppression)
        if type(raw) == 'table' and integer(raw.id, 1, 2e9) then present[raw.id] = true end
        local raid = Q.ValidRaid(raw, now)
        if raid then
            -- Raid restauré sur le site après sa suppression : le flux, plus récent que la suppression, fait foi ; sa date
            -- passe celle de la suppression pour que la synchro le rende aussi aux joueurs qui ont la trace
            local gone = Q.Removed(raid.id)
            if gone and feed.generated > (gone.updated or 0) then raid.updated = math.max(raid.updated, gone.updated + 1) end
            changed = Q.PutRaid(raid) or changed
            for _, row in ipairs(type(raw.signups) == 'table' and raw.signups or {}) do
                if type(row) == 'table' then
                    local source = (row.source == 'web' or row.source == nil) and 'site' or row.source
                    local s = Q.ValidSignup({ raid = raid.id, character = row.character, realm = row.realm, class = row.class,
                        role = row.role, status = row.status, comment = row.comment, updated = row.updated, source = source }, now)
                    if s then changed = Q.PutSignup(s) or changed end
                    -- Groupe choisi sur le site (ou en jeu puis importé) : seulement s'il a été choisi un jour
                    if row.groupUpdated ~= nil then
                        local g = Q.ValidAssign({ raid = raid.id, character = row.character, realm = row.realm, group = row.group or 0,
                            updated = row.groupUpdated, by = 'site' }, now)
                        if g then changed = Q.PutAssign(g) or changed end
                    end
                end
            end
        end
    end
    -- Raid absent d'un flux plus récent que lui : supprimé sur le site. Le flux donne les raids qui commencent entre 6 h
    -- avant sa date et 60 jours après (raid_feed() du site) : seuls ceux de cette fenêtre (avec une marge) sont jugés ;
    -- avant 0.15.0, un raid déjà commencé n'était jamais effacé.
    for id, raid in pairs(QuinteEventDB.raids) do
        if not present[id] and raid.updated < feed.generated and raid.startsAt > feed.generated - 5 * 3600
            and raid.startsAt < feed.generated + 59 * 86400 then
            changed = Q.PutRemoved({ id = id, updated = feed.generated, startsAt = raid.startsAt }) or changed
        end
    end
    QuinteEventDB.feedGenerated = feed.generated
    if changed then Q.Changed(true) end
end

--- Oublie les raids passés (24 h après leur début) et les inscriptions orphelines anciennes.
function Q.Prune(now)
    local changed = false
    for id, raid in pairs(QuinteEventDB.raids) do
        if type(raid) ~= 'table' or (raid.startsAt or 0) < now - 86400 then dropRaid(id); changed = true end
    end
    for key, s in pairs(QuinteEventDB.signups) do
        if type(s) ~= 'table' or (not QuinteEventDB.raids[s.raid] and (s.updated or 0) < now - 7 * 86400) then
            QuinteEventDB.signups[key] = nil; changed = true
        end
    end
    for key, g in pairs(QuinteEventDB.raidGroups) do
        if type(g) ~= 'table' or (not QuinteEventDB.raids[g.raid] and (g.updated or 0) < now - 7 * 86400) then
            QuinteEventDB.raidGroups[key] = nil; changed = true
        end
    end
    -- trace d'une suppression : gardée comme le raid lui-même, jusqu'au lendemain de son début
    for id, t in pairs(type(QuinteEventDB.removed) == 'table' and QuinteEventDB.removed or {}) do
        if type(t) ~= 'table' or (t.startsAt or 0) < now - 86400 then QuinteEventDB.removed[id] = nil; changed = true end
    end
    Q.PruneLoots(now)
    if changed then Q.Changed(false) end
end

-- ---------------------------------------------------------------------------
-- Lecture et inscription en jeu
-- ---------------------------------------------------------------------------

function Q.IsClosed(raid) return raid.locked or raid.startsAt < Q.Now() - 3 * 3600 end

--- Événements à venir, tous ou d'un seul onglet ("raid", "optional" ou "activity").
function Q.UpcomingRaids(tab)
    local list, now = {}, Q.Now()
    for _, raid in pairs(QuinteEventDB.raids) do
        if raid.startsAt >= now - 3 * 3600 and (tab == nil or Q.TabOf(raid) == tab) then list[#list + 1] = raid end
    end
    table.sort(list, function(a, b) if a.startsAt ~= b.startsAt then return a.startsAt < b.startsAt end return a.id < b.id end)
    return list
end

-- Un même personnage peut arriver sous deux clés : WoW Forever cache le royaume depuis le client 71037 (novembre 2026)
-- et le site envoie celui de sa fiche (« Prénom Nom-Hyjal » contre « Prénom Nom- » en jeu). On compare donc par la clé
-- canonique (royaume ignoré sur Forever, gardé ailleurs) et la fiche la plus récente compte (0.11.1).
local function same(a, b) return Quintessence.CanonicalKey(a) == Quintessence.CanonicalKey(b) end
local function newest(list, raidId, charKey)
    local best, bestKey
    for key, row in pairs(list) do
        if type(row) == 'table' and row.raid == raidId and type(row.character) == 'string' and same(Q.CharKeyOf(row), charKey)
            and (not best or (row.updated or 0) > (best.updated or 0)) then best, bestKey = row, key end
    end
    return best, bestKey
end

--- Inscription d'un personnage à un raid (la plus récente s'il en a deux) et sa clé.
function Q.FindSignup(raidId, charKey) return newest(QuinteEventDB.signups, raidId, charKey) end
function Q.MySignup(raidId) return (Q.FindSignup(raidId, Q.Key())) end

--- Inscriptions d'un raid, une par personnage (la plus récente).
function Q.RaidSignups(raidId)
    local best, order = {}, {}
    for _, s in pairs(QuinteEventDB.signups) do
        if type(s) == 'table' and s.raid == raidId and type(s.character) == 'string' then
            local k = Quintessence.CanonicalKey(Q.CharKeyOf(s))
            if not best[k] then order[#order + 1] = k end
            if not best[k] or (s.updated or 0) > (best[k].updated or 0) then best[k] = s end
        end
    end
    local list = {}
    for i, k in ipairs(order) do list[i] = best[k] end
    return list
end

--- Inscriptions d'un raid : présents/en retard par rôle, puis réserve, incertains, absents.
function Q.Roster(raidId)
    local roster = { TANK = {}, HEAL = {}, DPS = {}, bench = {}, tentative = {}, absent = {}, confirmed = 0 }
    for _, s in ipairs(Q.RaidSignups(raidId)) do
        if s.status == 'present' or s.status == 'late' then
            roster[s.role][#roster[s.role] + 1] = s
            roster.confirmed = roster.confirmed + 1
        elseif roster[s.status] then
            roster[s.status][#roster[s.status] + 1] = s
        end
    end
    for _, list in pairs(roster) do
        if type(list) == 'table' then table.sort(list, function(a, b) return a.character < b.character end) end
    end
    return roster
end

-- ---------------------------------------------------------------------------
-- Sous-événements (groupes) de l'événement général
-- ---------------------------------------------------------------------------

local function secret(v) return type(issecretvalue) == 'function' and issecretvalue(v) end
--- Le joueur est-il officier (rangs 0 et 1, comme la section Officiers du conteneur) ?
function Q.IsOfficer()
    local A = Quintessence and Quintessence.Announce
    return A and A.IsOfficer and A.IsOfficer() == true or false
end

-- Raid Leader (0.18.0, T331, choix du GM) : « RL » écrit comme un mot dans la note d'officier du membre (« RL »,
-- « GM / RL », « rl hyjal »), quel que soit son grade. Le jeu ne donne cette note qu'aux grades qui ont le droit de la
-- lire (Contrôle de guilde) ; sinon elle arrive vide.
local function notesReadable()
    local fn = (C_GuildInfo and C_GuildInfo.CanViewOfficerNote) or CanViewOfficerNote
    if type(fn) ~= 'function' then return nil end
    local ok, allowed = pcall(fn)
    if not ok or secret(allowed) then return nil end
    return allowed == true
end
--- true : « RL » dans la note d'officier ; false : note lue, sans « RL » ; nil : note illisible ou membre pas dans la liste.
function Q.RaidLeaderState(name)
    if not (GetNumGuildMembers and GetGuildRosterInfo) then return nil end
    local wanted = Quintessence.CanonicalKey(name)
    for i = 1, GetNumGuildMembers() or 0 do
        local member, _, _, _, _, _, _, note = GetGuildRosterInfo(i)
        if type(member) == 'string' and not secret(member) and Quintessence.CanonicalKey(member) == wanted then
            if type(note) ~= 'string' or secret(note) then return nil end
            if (' ' .. note:upper() .. ' '):find('[^%a]RL[^%a]') then return true end
            if note == '' and notesReadable() ~= true then return nil end
            return false
        end
    end
    return nil
end
--- Le joueur connecté est-il Raid Leader ? Seul un Raid Leader monte les rosters et crée les événements du jeu.
function Q.IsRaidLeader() return Q.RaidLeaderState(Quintessence.PlayerName()) == true end
--- Officier ou Raid Leader : relit les réponses du calendrier du jeu et voit si un pseudo est dans la guilde.
function Q.IsStaff() return Q.IsOfficer() or Q.IsRaidLeader() end
Q.RL_ONLY = 'Réservé aux Raid Leaders (« RL » dans la note d\'officier).'

--- Un choix de groupe reçu par la synchro est-il acceptable ? 'site', un officier (addon d'avant 0.18.0) ou un Raid
--- Leader ; un auteur absent de la liste de guilde (liste partielle, hors ligne masqué) ou dont la note d'officier ne nous
--- est pas lisible est accepté : on ne refuse qu'un rang connu, non officier, dont la note lue ne dit pas « RL ».
--- (Le site, lui, n'importe les groupes que du fichier d'un officier.)
function Q.ByAllowed(by)
    if by == 'site' then return true end
    local A = Quintessence and Quintessence.Announce
    if A and A.SenderIsOfficer and A.SenderIsOfficer(by) then return true end
    if not (GetNumGuildMembers and GetGuildRosterInfo) then return true end
    for i = 1, GetNumGuildMembers() or 0 do
        local name, _, rank = GetGuildRosterInfo(i)
        if type(name) == 'string' and not secret(name) and Quintessence.SameName(name, by) then
            if type(rank) ~= 'number' or secret(rank) then return true end
            return Q.RaidLeaderState(by) ~= false
        end
    end
    return true
end

--- Roster d'un inscrit (0 = aucun) : le choix le plus récent, sous quelque clé qu'il soit rangé.
function Q.GroupOf(raidId, charKey)
    local g = newest(QuinteEventDB.raidGroups, raidId, charKey)
    return g and g.group or 0
end

--- Nombre de rosters (sous-événements) : le plus grand roster où quelqu'un est placé (0.11.0). Le nombre de groupes du
--- site (raid.groups) ne compte plus : il vaut au moins 2 sur le site, alors qu'un raid à 40 n'a souvent qu'un roster ;
--- il sert seulement de proposition au remplissage automatique (Q.SuggestedRosters).
function Q.GroupCount(raid)
    if type(raid) ~= 'table' then return 0 end
    local count = 0
    for _, s in ipairs(Q.RaidSignups(raid.id)) do
        local n = Q.GroupOf(raid.id, Q.CharKeyOf(s))
        if n > count then count = n end
    end
    return math.min(count, Q.MAX_GROUPS)
end

--- Composition d'un sous-événement : présents/en retard par rôle, puis les autres placés dans ce groupe (incertains…).
function Q.GroupRoster(raidId, n)
    local roster = { TANK = {}, HEAL = {}, DPS = {}, other = {}, confirmed = 0 }
    for _, s in ipairs(Q.RaidSignups(raidId)) do
        if Q.GroupOf(raidId, Q.CharKeyOf(s)) == n then
            if s.status == 'present' or s.status == 'late' then
                roster[s.role][#roster[s.role] + 1] = s
                roster.confirmed = roster.confirmed + 1
            else roster.other[#roster.other + 1] = s end
        end
    end
    for _, list in pairs(roster) do
        if type(list) == 'table' then table.sort(list, function(a, b) return a.character < b.character end) end
    end
    return roster
end

local ROLE_ORDER = { TANK = 1, HEAL = 2, DPS = 3 }
local STATUS_ORDER = { present = 1, late = 2, tentative = 3, bench = 4, absent = 5 }

-- Ordre des classes de la vue « Composer » (0.17.0) : celui du site et du jeu ; une classe inconnue passe à la fin
Q.CLASS_ORDER = { 'WARRIOR', 'PALADIN', 'HUNTER', 'ROGUE', 'PRIEST', 'SHAMAN', 'MAGE', 'WARLOCK', 'DRUID' }
local CLASS_RANK = {}
for i, class in ipairs(Q.CLASS_ORDER) do CLASS_RANK[class] = i end
local function classRank(s) return CLASS_RANK[s.class or ''] or #Q.CLASS_ORDER + 1 end

--- Inscrits d'un événement général sauf les absents (vue « Composer ») : rangés par classe (0.17.0), puis par rôle, statut
--- (présents d'abord) et nom. « Remplir » (Q.AutoFill) garde son propre ordre, celui du site.
function Q.SignupList(raidId)
    local list = {}
    for _, s in ipairs(Q.RaidSignups(raidId)) do
        if s.status ~= 'absent' then list[#list + 1] = s end
    end
    table.sort(list, function(a, b)
        if classRank(a) ~= classRank(b) then return classRank(a) < classRank(b) end
        if ROLE_ORDER[a.role] ~= ROLE_ORDER[b.role] then return (ROLE_ORDER[a.role] or 9) < (ROLE_ORDER[b.role] or 9) end
        if STATUS_ORDER[a.status] ~= STATUS_ORDER[b.status] then return (STATUS_ORDER[a.status] or 9) < (STATUS_ORDER[b.status] or 9) end
        return a.character < b.character
    end)
    return list
end

--- Lignes de la vue « Composer » : un titre par classe { header = true, class, count } suivi de ses inscrits { signup }.
--- list : Q.SignupList. Une classe que le site n'a pas donnée (ou inconnue) est rangée sous class = nil, à la fin.
function Q.ComposeRows(list)
    local rows, title, rank = {}, nil, nil
    for _, s in ipairs(list) do
        if classRank(s) ~= rank then
            rank = classRank(s)
            title = { header = true, class = Q.CLASS_ORDER[rank], count = 0 }
            rows[#rows + 1] = title
        end
        title.count = title.count + 1
        rows[#rows + 1] = { signup = s }
    end
    return rows
end

-- Écrit le roster d'un inscrit (sans prévenir la synchro : l'appelant appelle Q.Changed une fois). true si changé.
local function assign(raidId, s, n)
    local key = Q.SignupKey(raidId, Q.CharKeyOf(s))
    local old = newest(QuinteEventDB.raidGroups, raidId, Q.CharKeyOf(s)) -- (choix le plus récent, même sous une autre clé)
    if (old and old.group or 0) == n then return false end
    QuinteEventDB.raidGroups[key] = { raid = raidId, character = s.character, realm = s.realm, group = n,
        updated = Q.Tick(old and old.updated), by = Q.Key() }
    return true
end

--- Raid Leader : place un inscrit dans un roster (0 = aucun). Retourne true, ou false et la raison.
function Q.SetGroup(raidId, charKey, n)
    if not Q.IsRaidLeader() then return false, Q.RL_ONLY end
    local raid = QuinteEventDB.raids[raidId]
    if not raid then return false, 'Raid inconnu.' end
    local s = Q.FindSignup(raidId, charKey)
    if not s then return false, 'Ce joueur n\'est pas inscrit.' end
    if type(n) ~= 'number' or n < 0 or n > Q.MAX_GROUPS or n % 1 ~= 0 then return false, 'Roster invalide.' end
    if assign(raidId, s, n) then Q.Changed(true) end
    return true
end

--- Nombre de rosters pour « Remplir » : les rosters déjà commencés (l'officier en ajoute un en y plaçant quelqu'un) ;
--- sinon ceux du site, ou les présents divisés par la taille du raid, arrondi au plus proche (Onyxia 40 avec 45 présents :
--- 1, pas deux moitiés de raid ; Hyjal 20 avec 30 présents : 2 ; raid à 10 avec 25 présents : 3) ; de 1 à Q.MAX_GROUPS.
function Q.SuggestedRosters(raid)
    if type(raid) ~= 'table' then return 1 end
    local started = Q.GroupCount(raid)
    if started > 0 then return started end
    local needed = math.floor(Q.Roster(raid.id).confirmed / math.max(1, raid.size or 40) + 0.5)
    return math.max(1, math.min(Q.MAX_GROUPS, math.max(raid.groups or 0, needed)))
end

--- Raid Leader : place les présents et retardataires encore sans roster dans les rosters 1 à count (même règle que le site :
--- chaque rôle va au roster qui en a le moins, puis le moins rempli ; tanks, soigneurs puis DPS, présents avant
--- retardataires). Un roster plein (taille du raid) n'en reçoit plus ; les choix déjà faits ne bougent pas.
--- Retourne le nombre placé et le nombre resté sans place, ou false et la raison.
function Q.AutoFill(raidId, count)
    if not Q.IsRaidLeader() then return false, Q.RL_ONLY end
    local raid = QuinteEventDB.raids[raidId]
    if not raid then return false, 'Raid inconnu.' end
    count = count or Q.SuggestedRosters(raid)
    if type(count) ~= 'number' or count < 1 or count > Q.MAX_GROUPS or count % 1 ~= 0 then return false, 'Nombre de rosters invalide.' end
    local size, load = math.max(1, raid.size or 40), {}
    for n = 1, count do
        local r = Q.GroupRoster(raidId, n)
        load[n] = { total = r.confirmed, TANK = #r.TANK, HEAL = #r.HEAL, DPS = #r.DPS }
    end
    local waiting = {}
    for _, s in ipairs(Q.RaidSignups(raidId)) do
        if (s.status == 'present' or s.status == 'late') and Q.GroupOf(raidId, Q.CharKeyOf(s)) == 0 then
            waiting[#waiting + 1] = s
        end
    end
    table.sort(waiting, function(a, b)
        if ROLE_ORDER[a.role] ~= ROLE_ORDER[b.role] then return (ROLE_ORDER[a.role] or 9) < (ROLE_ORDER[b.role] or 9) end
        if STATUS_ORDER[a.status] ~= STATUS_ORDER[b.status] then return STATUS_ORDER[a.status] < STATUS_ORDER[b.status] end
        return a.character < b.character
    end)
    local placed, left = 0, 0
    for _, s in ipairs(waiting) do
        local best
        for n = 1, count do
            local l = load[n]
            if l.total < size and (not best or l[s.role] < load[best][s.role]
                or (l[s.role] == load[best][s.role] and l.total < load[best].total)) then best = n end
        end
        if best and assign(raidId, s, best) then
            load[best].total, load[best][s.role] = load[best].total + 1, load[best][s.role] + 1
            placed = placed + 1
        elseif not best then left = left + 1 end
    end
    if placed > 0 then Q.Changed(true) end
    return placed, left
end

--- Raid Leader : retire tout le monde du roster n (ou de tous les rosters si n est nil). Retourne le nombre retiré.
function Q.ClearGroups(raidId, n)
    if not Q.IsRaidLeader() then return false, Q.RL_ONLY end
    if not QuinteEventDB.raids[raidId] then return false, 'Raid inconnu.' end
    local cleared = 0
    for _, s in ipairs(Q.RaidSignups(raidId)) do
        local current = Q.GroupOf(raidId, Q.CharKeyOf(s))
        if current > 0 and (n == nil or current == n) and assign(raidId, s, 0) then cleared = cleared + 1 end
    end
    if cleared > 0 then Q.Changed(true) end
    return cleared
end

-- 0.18.0 (T331, choix du GM) : plus aucune inscription faite dans l'addon, officiers compris. Il montre les raids, les
-- inscrits et sa propre inscription ; les réponses se donnent sur Discord ou sur le site. (Les réponses données dans le
-- calendrier du jeu restent recopiées : GameCalendar.lua, G.ApplyInvites.)
Q.SIGNUP_ELSEWHERE = 'Inscription sur Discord (boutons de l\'annonce) ou sur le site de la guilde.'

-- ---------------------------------------------------------------------------
-- Résumé, rappel, diagnostic
-- ---------------------------------------------------------------------------

local DAYS = { 'dim.', 'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.' }
function Q.FormatDate(ts)
    return DAYS[tonumber(date('%w', ts)) + 1] .. ' ' .. date('%d/%m à %H:%M', ts)
end

function Q.Summary()
    local raids = Q.UpcomingRaids()
    Q.Print(#Q.UpcomingRaids('raid') .. ' raid(s), ' .. #Q.UpcomingRaids('optional') .. ' raid(s) facultatif(s) et ' .. #Q.UpcomingRaids('activity') .. ' activité(s) à venir.' .. (QuinteEventDB.feedGenerated and (' Liste du site du ' .. date('%d/%m à %H:%M', QuinteEventDB.feedGenerated) .. '.') or ' Aucune liste reçue du site pour l\'instant.'))
    for i = 1, math.min(5, #raids) do
        local raid, mine = raids[i], Q.MySignup(raids[i].id)
        Q.Print('· ' .. Q.FormatDate(raid.startsAt) .. ' — ' .. Q.Safe(raid.title) .. (Q.IsOptional(raid) and ' (facultatif)' or '') .. ' : ' .. Q.Roster(raid.id).confirmed .. '/' .. raid.size
            .. (mine and (' (toi : ' .. Q.STATUS_LABELS[mine.status] .. ')') or ' (non inscrit)'))
    end
    Q.Print(Q.SIGNUP_ELSEWHERE)
end

--- À la connexion : prochain raid dans les 48 h où le joueur n'est pas inscrit (un raid facultatif, rien d'obligatoire,
--- seulement s'il ne manque aucun autre raid ni activité, 0.19.0).
function Q.Reminder()
    local list = {}
    for _, optional in ipairs({ false, true }) do
        for _, raid in ipairs(Q.UpcomingRaids()) do if Q.IsOptional(raid) == optional then list[#list + 1] = raid end end
    end
    for _, raid in ipairs(list) do
        if raid.startsAt > Q.Now() and raid.startsAt < Q.Now() + 48 * 3600 and not Q.IsClosed(raid) and not Q.MySignup(raid.id) then
            Q.Print((Q.IsOptional(raid) and 'Prochain raid facultatif : ' or 'Prochain raid : ') .. Q.Safe(raid.title) .. ', ' .. Q.FormatDate(raid.startsAt) .. '. Tu n\'es pas inscrit : '
                .. 'Discord ou le site de la guilde.')
            return
        end
    end
end

function Q.Debug()
    local raids, signups, loots, groups = 0, 0, 0, 0
    for _ in pairs(QuinteEventDB.raidGroups or {}) do groups = groups + 1 end
    for _ in pairs(QuinteEventDB.raids) do raids = raids + 1 end
    for _ in pairs(QuinteEventDB.signups) do signups = signups + 1 end
    for _ in pairs(QuinteEventDB.loots) do loots = loots + 1 end
    Q.Print('Addon : dossier=' .. Q.Safe(Q.name) .. ', version=' .. Q.version .. ', raids=' .. raids .. ', inscriptions=' .. signups .. ', groupes=' .. groups .. ', loots=' .. loots
        .. ', flux=' .. tostring(QuinteEventDB.feedGenerated))
    local leader = Q.RaidLeaderState(Quintessence.PlayerName())
    Q.Print('Officier : ' .. (Q.IsOfficer() and 'oui' or 'non') .. ' · Raid Leader (« RL » dans ta note d\'officier) : '
        .. (leader == nil and 'note illisible (ton grade n\'a pas le droit de lire les notes d\'officier, ou liste de guilde pas encore lue)'
            or leader and 'oui' or 'non'))
    if Q.sync then
        local state = Q.sync:Status()
        Q.Print('Synchro : ' .. (state.enabled and 'on' or 'off') .. ', file=' .. state.queued .. ', réassemblages=' .. state.buffers
            .. ', report=' .. state.deferred .. ', refus=' .. state.rejected)
    else Q.Print('Synchro : non démarrée') end
    for context, ms in pairs(Q.debug.slow) do Q.Print('Traitement lent : ' .. Q.Safe(context) .. ' ' .. ms .. ' ms') end
    for _, errorText in ipairs(Q.debug.errors) do Q.Print(Q.Safe(errorText)) end
end
