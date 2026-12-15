local _, Q = ...
--[[
  Calendrier du jeu (C_Calendar de l'API Mainline, WoW Forever 1.60.1) — 0.8.0.

  - Créer (Raid Leaders, « RL » dans la note d'officier, depuis 0.18.0) : un clic sur « Calendrier du jeu » sur un événement. Depuis 0.12.0 l'événement général est lui aussi un
    événement sur invitation (avant : événement de guilde à inscriptions, où l'on ne peut ni inviter les inscrits du site
    ni changer leur statut) ; chaque roster (groupe) en est un, titre « (Rn) » depuis 0.11.0 (« (Gn) » avant, retrouvé).
  - Mettre à jour le général (0.12.0) : invite les inscrits (tous statuts), puis les membres de la guilde pas encore
    inscrits pour qu'ils répondent en jeu (tous ceux de niveau maximum, raid ou activité, hors ligne compris depuis
    0.12.1 ; en ligne d'abord ; 100 invités au plus). N'en retire jamais personne. Un ancien général « événement de
    guilde » est signalé.
    `C_Calendar.AddEvent` exige un vrai clic (documentation Blizzard : HasRestrictions ; wiki : #hwevent) : G.Create n'est
    appelé que depuis le OnClick d'un bouton, jamais d'un minuteur.
  - Invitation en masse (0.14.0) : « Créer le général » demande d'abord au jeu son « Invitation en masse »
    (C_Calendar.MassInviteGuild : tous les membres de niveau maximum, tous rangs, hors ligne compris), possible seulement
    avant la création (Blizzard_Calendar : « we're not able to mass invite after an event is created »). La liste arrive
    du serveur un peu après, et AddEvent exige un clic : l'événement est créé au même clic si la liste est déjà là, sinon
    le bouton devient « Valider (N) » (brouillon gardé 2 min, abandonné si la fenêtre du calendrier s'ouvre : elle ferme
    l'événement en cours). Liste refusée par le jeu (plus de 100 membres, par exemple) : création quand même, puis
    invitations une par une comme avant.
  - Mettre à jour (0.11.0) : les inscrits sortis du roster sont retirés de son événement (jamais un invité qui n'est pas
    inscrit au raid, ni le créateur), un par un, avant les invitations.
  - Inviter : après la création d'un roster (ou au clic « Mettre à jour »), ses joueurs sont invités un par un, une invitation
    toutes les 2 s, seulement quand le calendrier n'a plus d'action en attente ; arrêt à la première vraie erreur, à
    100 invités (limite du jeu), si la fenêtre du calendrier s'ouvre ou si le jeu bloque l'appel.
  - Lire (officiers et Raid Leaders) : les réponses des membres dans le calendrier du jeu (inscrit, incertain, absent) sont recopiées en
    inscriptions « game », qui partent au site et à Discord (seule source d'inscriptions en jeu depuis 0.18.0). Toujours hors combat,
    fenêtre du calendrier fermée, un événement ouvert à la fois. Une réponse ne remplace une inscription que si elle est
    plus récente (heure de réponse du jeu) ; sans heure lisible, elle ne crée qu'une inscription qui n'existait pas.
  - Appliquer (0.9.0, créateur ou modérateur de l'événement) : le statut de chaque invité suit tout seul son inscription du
    site, de Discord ou de l'addon. Roster : Présent / En retard → Confirmé, Réserve → Réserve, Absent → Absent, Incertain
    laissé au joueur. Général (0.12.0) : Présent / En retard → Accepté, Incertain → Provisoire, Absent → Refusé, Réserve →
    Réserve. Fait pendant la lecture et à la fin des invitations, une action à la fois, seulement si le jeu propose ce
    statut ; un invité déjà au bon statut n'est pas touché, et ce statut relu n'écrase jamais l'inscription (pas
    d'aller-retour « en retard » → « présent »).
  Un événement du jeu est retrouvé par son jour et son titre exact (G.Title). Rien n'est écrit dans un objet de Blizzard.
  Valeurs secrètes de Midnight : chaque nom et statut lu passe par issecretvalue.
]]
local G = {}
Q.GameCalendar = G

local TITLE_MAX, DESC_MAX, INVITE_MAX = 31, 255, 100      -- titre et description : limites de la fenêtre de Blizzard
local INVITE_EVERY, OPEN_TIMEOUT, THROTTLE_WAIT = 2, 3, 10 -- secondes
local SCAN_EVERY, SCAN_DAYS = 300, 62 -- le flux du site donne les événements des 60 prochains jours
-- Statuts du jeu (Enum.CalendarStatus) → statuts du site ; Invité (0), Réserve (5), Non inscrit (7) ne disent rien
local STATUS = { [1] = 'present', [3] = 'present', [6] = 'present', [8] = 'tentative', [2] = 'absent', [4] = 'absent' }
G.STATUS = STATUS
-- Statut de l'inscription (site, Discord, addon) → statut forcé dans l'événement d'un groupe (Enum.CalendarStatus)
local PUSH = { present = 3, late = 3, bench = 5, absent = 4 }
G.PUSH = PUSH
-- Événement général (0.12.0) : la réponse du joueur telle qu'il l'aurait donnée (Accepté, Provisoire, Refusé), Réserve
local MAIN_PUSH = { present = 1, late = 1, tentative = 8, absent = 2, bench = 5 }
G.MAIN_PUSH = MAIN_PUSH
local function pushMap(n) return n and PUSH or MAIN_PUSH end
local SCAN_DIRTY = 60 -- après un changement d'inscription ou de groupe, relecture possible au bout d'une minute

local function secret(v) return type(issecretvalue) == 'function' and issecretvalue(v) end
local function api() return type(C_Calendar) == 'table' and C_Calendar or nil end
--- Appel protégé d'une fonction de C_Calendar : ok, résultats.
local function call(name, ...)
    local c = api()
    local fn = c and c[name]
    if type(fn) ~= 'function' then return false, 'absente' end
    return pcall(fn, ...)
end
--- Valeur renvoyée (nil si l'appel échoue ou si elle est secrète).
local function value(name, ...)
    local ok, v = call(name, ...)
    if not ok or secret(v) then return nil end
    return v
end
local function later(delay, fn) if C_Timer and C_Timer.After then C_Timer.After(delay, function() Q.Run('calendrier du jeu', fn) end) end end
local function store()
    if type(QuinteEventDB.gameCalendar) ~= 'table' then QuinteEventDB.gameCalendar = {} end
    return QuinteEventDB.gameCalendar
end

-- ---------------------------------------------------------------------------
-- Disponibilité, heure du royaume, titres
-- ---------------------------------------------------------------------------

--- Le calendrier du jeu est-il utilisable ici ? true, ou false et la raison.
function G.Available()
    local c = api()
    if not (c and c.CreatePlayerEvent and c.GetNumDayEvents and c.OpenEvent) then return false, 'calendrier du jeu indisponible sur ce client' end
    local rules, rule = C_GameRules, Enum and Enum.GameRule and Enum.GameRule.IngameCalendarDisabled
    if rules and rules.IsGameRuleActive and rule then
        local ok, off = pcall(rules.IsGameRuleActive, rule)
        if ok and off == true then return false, 'le calendrier du jeu est désactivé' end
    end
    return true
end

--- La fenêtre du calendrier de Blizzard est-elle ouverte (on ne touche alors à rien) ?
function G.WindowOpen()
    local f = CalendarFrame
    return type(f) == 'table' and type(f.IsShown) == 'function' and f:IsShown() == true
end

--- Écart en secondes entre l'heure du royaume (calendrier du jeu) et l'horloge de l'ordinateur, arrondi à 5 min.
function G.Offset()
    local dt = C_DateAndTime
    if not (dt and dt.GetCurrentCalendarTime) then return 0 end
    local ok, ct = pcall(dt.GetCurrentCalendarTime)
    if not ok or type(ct) ~= 'table' or secret(ct.year) or not ct.year then return 0 end
    local server = time({ year = ct.year, month = ct.month, day = ct.monthDay, hour = ct.hour, min = ct.minute, sec = 0 })
    local here = date('*t', Q.Now()); here.sec = 0
    return math.floor((server - time(here)) / 300 + 0.5) * 300
end

--- Date d'un événement du site (horodatage) dans l'heure du calendrier du jeu.
function G.GameTime(ts)
    local t = date('*t', ts + G.Offset())
    return { year = t.year, month = t.month, day = t.day, hour = t.hour, minute = t.min - t.min % 5 }
end

--- Heure d'une réponse du calendrier du jeu (CalendarTime) → horodatage de l'ordinateur, ou nil.
function G.FromGame(ct)
    if type(ct) ~= 'table' or secret(ct.year) or type(ct.year) ~= 'number' or ct.year < 2000 then return nil end
    return time({ year = ct.year, month = ct.month, day = ct.monthDay, hour = ct.hour, min = ct.minute, sec = 0 }) - G.Offset()
end

-- Coupe un texte UTF-8 à max octets sans casser une lettre accentuée.
local function cut(text, max)
    if #text <= max then return text end
    local n = max
    while n > 0 do
        local b = text:byte(n + 1)
        if not b or b < 0x80 or b >= 0xC0 then break end
        n = n - 1
    end
    return text:sub(1, n)
end
G.Cut = cut

--- Titre de l'événement du jeu : celui du site (31 octets au plus), « (R2) » pour un roster (0.11.0 ; « (G2) » avant,
--- toujours retrouvé par G.Find). letter = 'G' pour l'ancien titre.
function G.Title(raid, n, letter)
    local suffix = n and (' (' .. (letter or 'R') .. n .. ')') or ''
    local base = (tostring(raid.title or ''):gsub('[|%c]', ''))
    return cut(base, TITLE_MAX - #suffix) .. suffix
end

function G.Description(raid, n)
    local head = '[Quintessence #' .. raid.id .. (n and (' roster ' .. n) or '') .. '] '
        .. (n and ('Roster ' .. n .. ' : invitation par les officiers. ') or 'Réponds ici (Accepter, Provisoire, Refuser), sur le site ou sur Discord. ')
    return cut(head .. (tostring(raid.description or ''):gsub('[|]', '')), DESC_MAX)
end

local function key(raidId, n) return tostring(raidId) .. ':' .. tostring(n or 0) end

-- ---------------------------------------------------------------------------
-- Retrouver un événement du jeu (jour + titre exact)
-- ---------------------------------------------------------------------------

local savedMonth -- mois affiché par le calendrier de Blizzard avant nos lectures, remis à la fin
local function viewMonth(gt)
    if not savedMonth then
        local info = value('GetMonthInfo', 0)
        savedMonth = type(info) == 'table' and info.month and { month = info.month, year = info.year } or false
    end
    call('SetAbsMonth', gt.month, gt.year)
end
local function restoreMonth()
    if savedMonth then call('SetAbsMonth', savedMonth.month, savedMonth.year) end
    savedMonth = nil
end
G.RestoreMonth = restoreMonth

local PLAYER_TYPES = { GUILD_EVENT = true, PLAYER = true, GUILD_ANNOUNCEMENT = true, COMMUNITY_EVENT = true }
--- Cherche l'événement du jeu d'un raid (n = roster, nil = événement général). Retourne jour, index, événement, ou nil.
--- Un roster créé avant 0.11.0 porte « (Gn) » : il est retrouvé aussi.
function G.Find(raid, n)
    local gt = G.GameTime(raid.startsAt)
    local title, legacy = G.Title(raid, n), n and G.Title(raid, n, 'G')
    viewMonth(gt)
    for i = 1, value('GetNumDayEvents', 0, gt.day) or 0 do
        local e = value('GetDayEvent', 0, gt.day, i)
        if type(e) == 'table' and not secret(e.title) and (e.title == title or e.title == legacy) and PLAYER_TYPES[e.calendarType or ''] then
            return gt.day, i, e
        end
    end
    return nil
end

-- ---------------------------------------------------------------------------
-- Création (clic d'un Raid Leader)
-- ---------------------------------------------------------------------------

-- Image de l'instance dans la liste du jeu, d'après son nom : numéro, ou nil si le jeu n'en a pas
local function findTexture(raid, kind)
    local list = value('EventGetTextures', kind)
    local name = tostring(raid.instanceName or raid.title or ''):lower()
    if type(list) ~= 'table' or name == '' then return nil end
    for i, t in ipairs(list) do
        if type(t) == 'table' and type(t.title) == 'string' and not secret(t.title) then
            local title = t.title:lower()
            if title ~= '' and (name:find(title, 1, true) or title:find(name, 1, true)) then return i end
        end
    end
    return nil
end

--- Type de l'événement du jeu et image de l'instance (ou nil). Raid ou Donjon seulement avec l'image : l'interface de
--- Blizzard ne pose jamais ces types sans elle et le jeu refuse l'événement. Sans image (« Raid Guilde », soirée
--- donjons, raid inconnu du calendrier du jeu) : type « Autre » (0.13.1).
local function eventType(raid)
    local types = Enum and Enum.CalendarEventType or {}
    local other, wanted = types.Other or 4, nil
    local instance = tostring(raid.instance or '')
    if Q.KindOf(raid) == 'raid' then wanted = types.Raid or 0
    elseif instance:find('^PVP') then return types.PvP or 2, nil
    elseif instance:find('DUNGEON') then wanted = types.Dungeon or 1
    else return other, nil end
    local texture = findTexture(raid, wanted)
    if texture then return wanted, texture end
    return other, nil
end

G.pending = nil -- événement dont les invitations partiront dès que le jeu confirmera la création (n = nil : le général)

-- Niveau maximum (60 sur Forever) : seuls ces membres sont invités au général (raid ou activité depuis 0.12.1)
local function maxLevel()
    local ok, v = pcall(type(GetMaxPlayerLevel) == 'function' and GetMaxPlayerLevel or function() return 60 end)
    return (ok and type(v) == 'number' and not secret(v) and v > 0) and v or 60
end

local DRAFT_WAIT, DRAFT_MAX = 5, 120 -- secondes : attente de la liste de l'invitation en masse, vie du brouillon

-- Rang le plus bas de la guilde (1 = maître de guilde) : l'invitation en masse prend tous les rangs
local function lowestRank()
    local ok, n = pcall(type(GuildControlGetNumRanks) == 'function' and GuildControlGetNumRanks or function() return nil end)
    if ok and type(n) == 'number' and not secret(n) and n > 0 then return n end
    return 10 -- (10 rangs au plus dans une guilde)
end

local function inviteCount() return value('GetNumInvites') or 0 end

-- Envoie au jeu l'événement préparé (au clic seulement : AddEvent l'exige). mass = membres invités en masse.
local function addEvent(raidId, n, title, mass)
    local added, err = call('AddEvent')
    if not added then return false, 'Création refusée par le jeu : ' .. Q.Safe(err) end
    store()[key(raidId, n)] = { at = Q.Now(), title = title }
    -- Général : relevé de la guilde relu tout de suite, membres hors ligne compris (prêt avant les invitations, 0.12.1)
    if not n and type(Quintessence.Officers) == 'table' and type(Quintessence.Officers.Scan) == 'function' then
        pcall(Quintessence.Officers.Scan)
    end
    G.pending = { raid = raidId, n = n, at = Q.Now() }
    G.lastAction = { label = title, at = Q.Now(), key = key(raidId, n), mass = mass }
    return true
end

local finish -- (plus bas)

--- Membres invités en masse dans le brouillon du général (0 sans brouillon).
function G.DraftCount()
    local job = G.job
    if not (job and job.kind == 'draft') then return 0 end
    return math.max(0, inviteCount() - job.before)
end

-- Liste de l'invitation en masse arrivée (ou attente finie) : le bouton devient « Valider (N) »
local function draftReady(job)
    if G.job ~= job or job.ready then return end
    job.ready = true
    local count = G.DraftCount()
    local title = '« ' .. Q.Safe(job.title) .. ' »'
    if count > 0 then
        Q.Print(title .. ' : ' .. count .. ' membre(s) de niveau ' .. job.level .. ' invité(s) par l\'invitation en masse du jeu. '
            .. 'Clique « Valider (' .. count .. ') » pour créer l\'événement.')
    else
        Q.Print(title .. ' : l\'invitation en masse du jeu n\'a ramené personne' .. (job.error and (' (' .. job.error .. ')') or '')
            .. '. Clique « Valider (0) » : l\'événement sera créé, puis les membres invités un par un.')
    end
    if Q.UI then Q.UI.OnDataChanged() end
end

-- Brouillon surveillé chaque seconde : liste attendue DRAFT_WAIT s, abandon après DRAFT_MAX s ou si la fenêtre du
-- calendrier s'ouvre (Blizzard ferme alors l'événement en cours : le brouillon est perdu)
local function draftWatch(job)
    later(1, function()
        if G.job ~= job then return end
        local title = '« ' .. Q.Safe(job.title) .. ' »'
        if G.WindowOpen() then
            return finish(title .. ' pas créé : la fenêtre du calendrier du jeu a été ouverte. Ferme-la et clique de nouveau « Créer le général ».')
        end
        if Q.Now() - job.at >= DRAFT_MAX then
            return finish(title .. ' pas créé : pas validé en ' .. math.floor(DRAFT_MAX / 60) .. ' minutes. Clique de nouveau « Créer le général ».')
        end
        if not job.ready and Q.Now() - job.at >= DRAFT_WAIT then draftReady(job) end
        draftWatch(job)
    end)
end

-- Général : invitation en masse du jeu avant la création (0.14.0). Retourne 'wait' (liste attendue : brouillon gardé),
-- 'now' (liste déjà là : création au même clic) ou nil (pas possible ici : création seule, invitations une par une).
local function massInvite(raidId, title)
    local c = api()
    if not (c and type(c.MassInviteGuild) == 'function') or value('CanSendInvite') == false then return nil end
    local before, top = inviteCount(), maxLevel()
    if not call('MassInviteGuild', top, top, lowestRank()) then return nil end
    if inviteCount() > before then return 'now', inviteCount() - before end
    local job = { kind = 'draft', label = title .. ' : invitation en masse', raid = raidId, title = title, before = before,
        level = top, at = Q.Now(), ready = false }
    G.job = job
    draftWatch(job)
    return 'wait'
end

--- Crée l'événement du jeu d'un raid (n = groupe, nil = événement général). À appeler depuis un clic uniquement.
--- Général (0.14.0) : invitation en masse d'abord ; si la liste du jeu n'est pas encore là, l'événement attend « Valider »
--- (G.Confirm). Retourne true, ou false et la raison (en français).
function G.Create(raidId, n)
    local ok, why = G.Available()
    if not ok then return false, 'Impossible : ' .. why .. '.' end
    if not Q.IsRaidLeader() then return false, Q.RL_ONLY end
    local raid = QuinteEventDB.raids[raidId]
    if not raid then return false, 'Événement inconnu.' end
    if raid.startsAt <= Q.Now() + 300 then return false, 'Cet événement est déjà commencé ou passé.' end
    if n and (n < 1 or n > Q.GroupCount(raid)) then return false, 'Ce roster n\'existe pas.' end
    if G.job then return false, 'Le calendrier du jeu est déjà en cours d\'utilisation (' .. G.job.label .. ').' end
    if G.WindowOpen() then return false, 'Ferme d\'abord la fenêtre du calendrier du jeu.' end
    if value('IsActionPending') then return false, 'Le calendrier du jeu est occupé : réessaie dans un instant.' end
    local title = G.Title(raid, n)
    if G.Find(raid, n) then restoreMonth(); return false, '« ' .. title .. ' » est déjà dans le calendrier du jeu.' end
    restoreMonth()
    local recent = store()[key(raidId, n)]
    if recent and Q.Now() - (recent.at or 0) < 600 then return false, '« ' .. title .. ' » vient d\'être créé : il apparaît dans le calendrier du jeu sous peu.' end
    local maxDate = value('GetMaxCreateDate')
    local gt = G.GameTime(raid.startsAt)
    if type(maxDate) == 'table' and maxDate.year and (gt.year * 10000 + gt.month * 100 + gt.day) > (maxDate.year * 10000 + maxDate.month * 100 + (maxDate.monthDay or 31)) then
        return false, 'Trop loin dans le temps pour le calendrier du jeu (jusqu\'au ' .. (maxDate.monthDay or '?') .. '/' .. maxDate.month .. ').'
    end
    call('CloseEvent')
    if not call('CreatePlayerEvent') then return false, 'Le jeu n\'a pas ouvert de nouvel événement.' end
    local kind, texture = eventType(raid)
    call('EventSetTitle', title)
    call('EventSetDescription', G.Description(raid, n))
    call('EventSetType', kind)
    if texture then call('EventSetTextureID', texture) end
    call('EventSetDate', gt.month, gt.day, gt.year)
    call('EventSetTime', gt.hour, gt.minute)
    if value('CanAddEvent') == false then
        call('CloseEvent')
        return false, 'Le jeu refuse cet événement (droits de guilde, date ou compte d\'essai).'
    end
    local mass, count
    if not n then mass, count = massInvite(raidId, title) end
    if mass == 'wait' then return true end
    return addEvent(raidId, n, title, count)
end

--- Crée le général préparé par « Créer le général » avec les membres invités en masse (clic sur « Valider »).
function G.Confirm()
    local job = G.job
    if not (job and job.kind == 'draft') then return false, 'Rien à valider : clique d\'abord « Créer le général ».' end
    if G.WindowOpen() then
        finish()
        return false, '« ' .. Q.Safe(job.title) .. ' » pas créé : la fenêtre du calendrier du jeu a été ouverte. Ferme-la et clique de nouveau « Créer le général ».'
    end
    if value('IsActionPending') then return false, 'Le calendrier du jeu est occupé : réessaie dans un instant.' end
    local count = G.DraftCount()
    G.job = nil
    if value('CanAddEvent') == false then
        call('CloseEvent')
        if Q.UI then Q.UI.OnDataChanged() end
        return false, 'Le jeu refuse cet événement (brouillon perdu, droits de guilde, date ou compte d\'essai) : clique de nouveau « Créer le général ».'
    end
    local ok, why = addEvent(job.raid, nil, job.title, count)
    if Q.UI then Q.UI.OnDataChanged() end
    return ok, why
end

-- ---------------------------------------------------------------------------
-- Travaux en tâche de fond : un seul à la fois (invitations d'un groupe, ou lecture des réponses)
-- ---------------------------------------------------------------------------

G.job = nil
function finish(message)
    local job = G.job
    if not job then return end
    G.job = nil
    call('CloseEvent')
    restoreMonth()
    if message then Q.Print(message) end
    if job.onDone then job.onDone() end
    if Q.UI then Q.UI.OnDataChanged() end
end
G.Finish = finish

local function errorText(reason, extra)
    local text = (type(reason) == 'string' and not secret(reason) and _G[reason]) or reason
    text = type(text) == 'string' and text or tostring(reason)
    if extra ~= nil and not secret(extra) and text:find('%%') then
        local ok, formatted = pcall(string.format, text, extra)
        if ok then text = formatted end
    end
    return Q.Safe(text)
end

-- Ouvre un événement et attend CALENDAR_OPEN_EVENT (OPEN_TIMEOUT s au plus)
local function openEvent(job, day, index, onOpen)
    job.waitOpen = { onOpen = onOpen, at = Q.Now() }
    local token = {}
    job.openToken = token
    if not call('OpenEvent', 0, day, index) then job.waitOpen = nil; return false end
    later(OPEN_TIMEOUT, function()
        if G.job == job and job.openToken == token and job.waitOpen then
            job.waitOpen = nil
            if job.onTimeout then job.onTimeout() end
        end
    end)
    return true
end

local DAY = 86400

--- Membres de la guilde par clé canonique : { name, level, online }, et true si la liste comprend les membres hors ligne
--- (relevé des officiers présent). La liste du jeu ne donne souvent que les membres connectés (case « membres hors
--- ligne » décochée, client Forever) ; elle est complétée par le relevé des officiers du conteneur
--- (QuintessenceDB.officers.roster, hors ligne compris, relu toutes les 5 min). Un membre de ce relevé qui n'y a pas été
--- revu depuis un jour, comparé au plus récent, a quitté la guilde : laissé de côté.
function G.GuildMembers()
    local own, list, full = Q.Realm(), {}, false
    local function add(name, level, online)
        if type(name) ~= 'string' or name == '' or secret(name) or secret(level) then return end
        level = type(level) == 'number' and level or 0
        local display = Quintessence.DisplayName(name)
        -- (hors Forever : « Nom-Royaume » de la liste de guilde, sans notre royaume comme dans le calendrier)
        if own ~= '' and display:sub(-#own - 1) == '-' .. own then display = display:sub(1, -#own - 2) end
        local k = Quintessence.CanonicalKey(display)
        local m = list[k]
        if m then m.online = m.online or online; if level > m.level then m.level = level end
        else list[k] = { name = display, level = level, online = online } end
    end
    if type(GetNumGuildMembers) == 'function' and type(GetGuildRosterInfo) == 'function' then
        for i = 1, GetNumGuildMembers() or 0 do
            local name, _, _, level, _, _, _, _, online = GetGuildRosterInfo(i)
            add(name, level, online == true and not secret(online))
        end
    end
    local officers = type(QuintessenceDB) == 'table' and QuintessenceDB.officers
    local roster = type(officers) == 'table' and type(officers.roster) == 'table' and officers.roster
    if roster then
        local newest = 0
        for _, e in pairs(roster) do
            if type(e) == 'table' and type(e.seen) == 'number' and e.seen > newest then newest = e.seen end
        end
        for _, e in pairs(roster) do
            if type(e) == 'table' and type(e.seen) == 'number' and e.seen >= newest - DAY then add(e.name, e.level, false); full = true end
        end
    end
    return list, full
end

--- Reconnaissance d'une inscription (0.13.0) : 'game' (faite en jeu ou réponse du calendrier du jeu : nom forcément
--- juste), 'ok' (site ou Discord, même nom exact dans la guilde), 'spelling' (dans la guilde mais écrit autrement ;
--- 2e valeur : le nom de la guilde), 'missing' (pas trouvé dans la guilde), nil (liste de la guilde incomplète).
function G.Recognize(s, members, full)
    if (s.source or 'game') == 'game' then return 'game' end
    if not (full and members) then return nil end
    local m = members[Quintessence.CanonicalKey(Q.CharKeyOf(s))]
    if not m then return 'missing' end
    if m.name ~= Quintessence.DisplayName(s.character) then return 'spelling', m.name end
    return 'ok'
end

-- Nom à inviter pour une inscription : celui de la guilde s'il est écrit autrement ; nil (pas invité) si le pseudo du
-- site ou de Discord n'est pas dans la guilde (le jeu refuserait, et deux refus arrêtent les invitations)
local function inviteName(s, members, full)
    local state, guildName = G.Recognize(s, members, full)
    if state == 'missing' then return nil end
    return state == 'spelling' and guildName or s.character
end

local function inviteNames(raid, n, members, full)
    local names, unknown = {}, {}
    for _, s in ipairs(Q.RaidSignups(raid.id)) do -- (une fois par personne, même sous deux royaumes)
        if Q.GroupOf(raid.id, Q.CharKeyOf(s)) == n and s.status ~= 'absent' and not Quintessence.SameName(Q.CharKeyOf(s), Q.Key()) then
            local name = inviteName(s, members, full)
            if name then names[#names + 1] = name else unknown[#unknown + 1] = s.character end
        end
    end
    table.sort(names)
    table.sort(unknown)
    return names, unknown
end

--- Général (0.12.0) : les inscrits (tous statuts, leur statut suit ensuite), puis les membres de la guilde pas encore
--- inscrits, pour qu'ils puissent répondre en jeu : tous ceux de niveau maximum, connectés ou non (G.GuildMembers), en
--- ligne d'abord. Rend aussi les pseudos du site ou de Discord pas trouvés dans la guilde (pas invités, 0.13.0).
local function mainNames(raid, members, full)
    local names, unknown, seen, top = {}, {}, { [Quintessence.CanonicalKey(Q.Key())] = true }, maxLevel()
    for _, s in ipairs(Q.RaidSignups(raid.id)) do
        local k = Quintessence.CanonicalKey(Q.CharKeyOf(s))
        if not seen[k] then
            seen[k] = true
            local name = inviteName(s, members, full)
            if name then names[#names + 1] = name else unknown[#unknown + 1] = s.character end
        end
    end
    table.sort(names)
    local others = {}
    for k, o in pairs(members) do
        if o.level >= top and not seen[k] then seen[k] = true; others[#others + 1] = o end
    end
    table.sort(others, function(a, b) if a.online ~= b.online then return a.online end return a.name < b.name end)
    for _, o in ipairs(others) do names[#names + 1] = o.name end
    table.sort(unknown)
    return names, unknown
end

--- Inscrits du raid qui ne sont pas dans le roster n (autre roster ou aucun), sauf soi-même : à retirer de l'événement
--- de ce roster s'ils y sont. Un invité qui n'est pas inscrit au raid (invité à la main) n'est jamais retiré.
local function outsiders(raid, n)
    local out = {}
    for _, s in ipairs(Q.RaidSignups(raid.id)) do
        if Q.GroupOf(raid.id, Q.CharKeyOf(s)) ~= n and not Quintessence.SameName(Q.CharKeyOf(s), Q.Key()) then
            out[Quintessence.CanonicalKey(s.character)] = s.character
        end
    end
    return out
end

-- Invités de l'événement ouvert : { [clé] = { name, creator } }
local function currentInvites()
    local seen = {}
    for i = 1, value('GetNumInvites') or 0 do
        local v = value('EventGetInvite', i)
        if type(v) == 'table' and type(v.name) == 'string' and not secret(v.name) then
            seen[Quintessence.CanonicalKey(v.name)] = { name = v.name, creator = v.modStatus == 'CREATOR' }
        end
    end
    return seen
end

-- Ligne actuelle d'un invité (l'ordre change après chaque retrait), sauf le créateur.
local function inviteRow(name)
    local wanted = Quintessence.CanonicalKey(name)
    for i = 1, value('GetNumInvites') or 0 do
        local v = value('EventGetInvite', i)
        if type(v) == 'table' and type(v.name) == 'string' and not secret(v.name) and Quintessence.CanonicalKey(v.name) == wanted then
            return v.modStatus ~= 'CREATOR' and i or nil
        end
    end
    return nil
end

-- Pseudos du site ou de Discord pas trouvés dans la guilde, donc pas invités (0.13.0)
local function unknownText(list)
    if not list or #list == 0 then return '' end
    local shown = {}
    for i = 1, math.min(#list, 5) do shown[i] = Q.Safe(list[i]) end
    return ' Pas trouvé(s) dans la guilde, pas invité(s) : ' .. table.concat(shown, ', ') .. (#list > 5 and (' et ' .. (#list - 5) .. ' autre(s)') or '')
        .. ' (pseudo du site ou de Discord à corriger).'
end

local function jobSummary(job)
    return job.sent .. ' invitation(s) envoyée(s)' .. (job.removed > 0 and (', ' .. job.removed .. ' retiré(s) du roster') or '')
        .. (job.skipped > 0 and (', ' .. job.skipped .. ' déjà invité(s)') or '')
        .. ((job.pushed or 0) > 0 and (', ' .. job.pushed .. ' statut(s) mis à jour') or '')
end

local pushStatuses -- (plus bas)

local function inviteTick(job)
    if G.job ~= job or job.step ~= 'send' then return end
    if G.WindowOpen() then return finish(job.label .. ' : arrêté, la fenêtre du calendrier du jeu a été ouverte (' .. jobSummary(job) .. ').') end
    if job.waitUntil and Q.Now() < job.waitUntil then return later(1, function() inviteTick(job) end) end
    if value('IsActionPending') then return later(1, function() inviteTick(job) end) end
    if #job.queue == 0 then
        if job.full and not job.fullSaid then job.fullSaid = true; job.label = job.label .. ' (100 invités au plus, limite du jeu)' end
        -- invitations faites : les statuts suivent tout de suite les inscriptions (sinon à la prochaine lecture)
        if not job.statusDone then
            job.statusDone = true
            local raid = QuinteEventDB.raids[job.raid]
            return pushStatuses(job, raid and G.PlannedStatuses(raid, job.n) or {}, function() finish(job.label .. ' : ' .. jobSummary(job) .. '.' .. unknownText(job.unknown)) end)
        end
        return finish(job.label .. ' : ' .. jobSummary(job) .. '.' .. unknownText(job.unknown))
    end
    local item = job.queue[1]
    if not item.remove and (value('GetNumInvites') or 0) >= INVITE_MAX then
        job.queue = {} -- (les statuts des invités sont tout de même mis à jour)
        job.full = true
        return inviteTick(job)
    end
    table.remove(job.queue, 1)
    job.current = item
    if item.remove then
        local row = inviteRow(item.name)
        if row then
            if not call('EventRemoveInvite', row) then return finish(job.label .. ' : le jeu a refusé de retirer ' .. Q.Safe(item.name) .. '.') end
            job.removed = job.removed + 1
        end
        return later(INVITE_EVERY, function() inviteTick(job) end)
    end
    local target = (Quintessence.WhisperTarget and Quintessence.WhisperTarget(item.name)) or item.name
    if not call('EventInvite', target) then return finish(job.label .. ' : le jeu a refusé l\'invitation de ' .. Q.Safe(item.name) .. '.') end
    job.sent = job.sent + 1
    later(INVITE_EVERY, function() inviteTick(job) end)
end

--- Met l'événement du jeu d'accord avec les inscriptions. Roster n : retire d'abord les inscrits sortis du roster, puis
--- invite ceux qui n'y sont pas encore. Général (n = nil, 0.12.0) : invite les inscrits puis les membres (mainNames), sans
--- retirer personne. Ensuite, les statuts. Peut partir d'un clic ou de la création. Une action à la fois, toutes les 2 s.
function G.Invite(raidId, n)
    local ok, why = G.Available()
    if not ok then return false, 'Impossible : ' .. why .. '.' end
    if not Q.IsRaidLeader() then return false, Q.RL_ONLY end
    local raid = QuinteEventDB.raids[raidId]
    if not raid then return false, n and 'Roster inconnu.' or 'Événement inconnu.' end
    if G.job then return false, 'Le calendrier du jeu est déjà en cours d\'utilisation (' .. G.job.label .. ').' end
    if G.WindowOpen() then return false, 'Ferme d\'abord la fenêtre du calendrier du jeu.' end
    if InCombatLockdown and InCombatLockdown() then return false, 'Pas en combat.' end
    local members, full = G.GuildMembers()
    local names, unknown
    if n then names, unknown = inviteNames(raid, n, members, full) else names, unknown = mainNames(raid, members, full) end
    local others = n and outsiders(raid, n) or {}
    if #names == 0 and next(others) == nil then
        return false, (n and ('Personne dans le roster ' .. n .. '.') or 'Personne à inviter.') .. unknownText(unknown)
    end
    local day, index, found = G.Find(raid, n)
    if not day then
        restoreMonth()
        return false, n and ('Crée d\'abord le roster ' .. n .. ' dans le calendrier du jeu.') or 'Crée d\'abord l\'événement général dans le calendrier du jeu.'
    end
    if not n and found.calendarType == 'GUILD_EVENT' then
        restoreMonth()
        return false, '« ' .. G.Title(raid) .. ' » est un événement de guilde (fait avant 0.12.0) : le jeu ne permet pas d\'y inviter. '
            .. 'Supprime-le dans le calendrier du jeu, puis clique « Créer le général ».'
    end
    local job = { kind = 'invite', label = G.Title(raid, n), raid = raidId, n = n, sent = 0, removed = 0, skipped = 0, pushed = 0, errors = 0,
        unknown = unknown }
    G.job = job
    job.onTimeout = function() finish(job.label .. ' : le jeu n\'a pas ouvert l\'événement.') end
    local opened = openEvent(job, day, index, function()
        if not value('EventCanEdit') then return finish(job.label .. ' : tu n\'es ni créateur ni modérateur de cet événement.') end
        local seen = currentInvites()
        job.queue = {}
        for k, name in pairs(others) do
            if seen[k] and not seen[k].creator then job.queue[#job.queue + 1] = { name = name, remove = true } end
        end
        table.sort(job.queue, function(a, b) return a.name < b.name end)
        for _, name in ipairs(names) do
            if seen[Quintessence.CanonicalKey(name)] then job.skipped = job.skipped + 1 else job.queue[#job.queue + 1] = { name = name } end
        end
        job.step = 'send'
        inviteTick(job)
    end)
    if not opened then finish(); return false, 'Le jeu n\'a pas ouvert l\'événement.' end
    return true
end

-- ---------------------------------------------------------------------------
-- Lecture des réponses (officiers et Raid Leaders) : calendrier du jeu → inscriptions « game »
-- ---------------------------------------------------------------------------

local function defaultRole(class)
    for _, role in ipairs({ 'DPS', 'HEAL', 'TANK' }) do if Q.CanPlay(class, role) then return role end end
    return 'DPS'
end

-- Inscription d'un nom lu dans le jeu (la plus récente s'il en a deux, voir Q.FindSignup) : clé, inscription.
local function findSignup(raidId, name)
    local wanted = Quintessence.CanonicalKey(name)
    local bestKey, best
    for k, s in pairs(QuinteEventDB.signups) do
        if type(s) == 'table' and s.raid == raidId and (Quintessence.CanonicalKey(Q.CharKeyOf(s)) == wanted or Quintessence.CanonicalKey(s.character) == wanted)
            and (not best or (s.updated or 0) > (best.updated or 0)) then bestKey, best = k, s end
    end
    return bestKey, best
end

--- Recopie les réponses de l'événement du jeu ouvert (n = roster, nil = général) dans les inscriptions du raid.
--- Retourne le nombre de changements.
function G.ApplyInvites(raid, n)
    local changed, now = 0, Q.Now()
    for i = 1, value('GetNumInvites') or 0 do
        local v = value('EventGetInvite', i)
        if type(v) == 'table' and type(v.name) == 'string' and not secret(v.name) and not secret(v.inviteStatus) and v.modStatus ~= 'CREATOR' then
            local status = STATUS[v.inviteStatus]
            local display = Quintessence.DisplayName(v.name)
            local _, existing = findSignup(raid.id, display)
            -- statut que l'addon a lui-même appliqué d'après l'inscription : déjà en accord, ne rien recopier
            if existing and pushMap(n)[existing.status] == v.inviteStatus then status = nil end
            local realm = existing and existing.realm or Q.RealmName()
            local charKey = Q.CharKeyOf({ character = display, realm = realm })
            if status and type(display) == 'string' and display ~= '' and (not Q.sync or Q.sync:Member(charKey)) then
                local at = G.FromGame(value('EventGetInviteResponseTime', i))
                if at and at > now + 300 then at = now end
                if (at and (not existing or (existing.updated or 0) < at)) or (not at and not existing) then
                    local class = (type(v.classFilename) == 'string' and not secret(v.classFilename) and v.classFilename:match('^[A-Z_]+$')) and v.classFilename
                        or (existing and existing.class)
                    local role = existing and existing.role or defaultRole(class)
                    if not (existing and existing.status == status and existing.role == role) then
                        local s = Q.ValidSignup({ raid = raid.id, character = display, realm = realm, class = class, role = role, status = status,
                            comment = existing and existing.comment or nil, updated = at or now, source = 'game' }, now)
                        if s and Q.PutSignup(s) then changed = changed + 1 end
                    end
                end
            end
        end
    end
    return changed
end

--- Événement ouvert (n = roster, nil = général) : invités dont le statut du jeu doit suivre l'inscription. { name, status }.
function G.PlannedStatuses(raid, n)
    local out = {}
    if G.statusBlocked or not value('EventCanEdit') then return out end
    for i = 1, value('GetNumInvites') or 0 do
        local v = value('EventGetInvite', i)
        if type(v) == 'table' and type(v.name) == 'string' and not secret(v.name) and not secret(v.inviteStatus) and v.modStatus ~= 'CREATOR' then
            local _, s = findSignup(raid.id, Quintessence.DisplayName(v.name))
            local wanted = s and pushMap(n)[s.status]
            if wanted and v.inviteStatus ~= wanted then
                -- le jeu dit quels statuts sont possibles pour cette ligne ; liste illisible = on essaie
                local options, allowed = value('EventGetStatusOptions', i), true
                if type(options) == 'table' and #options > 0 then
                    allowed = false
                    for _, o in ipairs(options) do if type(o) == 'table' and o.status == wanted then allowed = true end end
                end
                if allowed then out[#out + 1] = { name = v.name, status = wanted } end
            end
        end
    end
    return out
end

-- Applique les statuts un par un (le jeu n'accepte qu'une action à la fois), en retrouvant la ligne par son nom
-- à chaque fois : l'ordre des invités peut changer après un changement de statut.
function pushStatuses(job, list, done)
    if G.job ~= job then return end
    if #list == 0 or job.stopPush or G.statusBlocked then return done() end
    if value('IsActionPending') then return later(1, function() pushStatuses(job, list, done) end) end
    local p = table.remove(list, 1)
    local wanted = Quintessence.CanonicalKey(p.name)
    for i = 1, value('GetNumInvites') or 0 do
        local v = value('EventGetInvite', i)
        if type(v) == 'table' and type(v.name) == 'string' and not secret(v.name) and Quintessence.CanonicalKey(v.name) == wanted then
            if v.inviteStatus ~= p.status and call('EventSetInviteStatus', i, p.status) then job.pushed = job.pushed + 1 end
            break
        end
    end
    later(INVITE_EVERY, function() pushStatuses(job, list, done) end)
end

G.lastScan = nil
--- Lit, un par un, les événements du jeu des raids à venir (général et groupes) et recopie les réponses.
function G.Scan(force)
    if not (G.Available() and Q.IsStaff()) or G.job or G.WindowOpen() then return false end
    if InCombatLockdown and InCombatLockdown() then return false end
    if not force and G.lastScan then
        local wait = (G.dirty and SCAN_DIRTY or SCAN_EVERY) - (Q.Now() - G.lastScan)
        if wait > 0 then
            -- (0.12.0) changement venu moins d'une minute après une lecture : relecture reprogrammée (avant : oubliée
            -- jusqu'au changement suivant)
            if G.dirty and G.ScanSoon then G.ScanSoon(wait + 1) end
            return false
        end
    end
    if value('IsActionPending') then return false end
    G.lastScan, G.dirty = Q.Now(), false
    local targets = {}
    for _, raid in ipairs(Q.UpcomingRaids()) do
        if raid.startsAt < Q.Now() + SCAN_DAYS * 86400 then
            for n = 0, Q.GroupCount(raid) do
                local day, index = G.Find(raid, n > 0 and n or nil)
                if day then targets[#targets + 1] = { raid = raid, n = n > 0 and n or nil, day = day, index = index, gt = G.GameTime(raid.startsAt) } end
            end
        end
    end
    if #targets == 0 then restoreMonth(); G.lastRead = { at = Q.Now(), events = 0, changed = 0 }; return true end
    local job = { kind = 'read', label = 'lecture du calendrier du jeu', changed = 0, read = 0, pushed = 0, errors = 0 }
    G.job = job
    local nextTarget
    job.onTimeout = function() nextTarget() end
    function nextTarget()
        if G.job ~= job then return end
        local t = table.remove(targets, 1)
        if not t then
            G.lastRead = { at = Q.Now(), events = job.read, changed = job.changed, pushed = job.pushed }
            if job.changed > 0 then Q.Changed(true) end
            local parts = {}
            if job.changed > 0 then parts[#parts + 1] = job.changed .. ' réponse(s) recopiée(s) en inscriptions' end
            if job.pushed > 0 then parts[#parts + 1] = job.pushed .. ' statut(s) mis à jour dans le jeu' end
            return finish(#parts > 0 and ('Calendrier du jeu : ' .. table.concat(parts, ', ') .. '.') or nil)
        end
        if G.WindowOpen() or (InCombatLockdown and InCombatLockdown()) then return finish() end
        viewMonth(t.gt)
        if not openEvent(job, t.day, t.index, function()
            job.read = job.read + 1
            job.changed = job.changed + G.ApplyInvites(t.raid, t.n)
            -- général et rosters : les statuts suivent les inscriptions (site, Discord, addon)
            local planned = G.PlannedStatuses(t.raid, t.n)
            job.waitOpen = nil
            pushStatuses(job, planned, function()
                call('CloseEvent')
                later(0.5, nextTarget)
            end)
        end) then later(0.5, nextTarget) end
    end
    nextTarget()
    return true
end

-- ---------------------------------------------------------------------------
-- Événements du jeu
-- ---------------------------------------------------------------------------

local frame = CreateFrame('Frame')
for _, event in ipairs({ 'PLAYER_LOGIN', 'CALENDAR_UPDATE_EVENT_LIST', 'CALENDAR_OPEN_EVENT', 'CALENDAR_NEW_EVENT', 'CALENDAR_UPDATE_INVITE_LIST', 'CALENDAR_UPDATE_ERROR',
    'CALENDAR_UPDATE_ERROR_WITH_COUNT', 'CALENDAR_UPDATE_ERROR_WITH_PLAYER_NAME', 'ADDON_ACTION_BLOCKED', 'ADDON_ACTION_FORBIDDEN' }) do
    Q.Call(frame.RegisterEvent, frame, event)
end
local scanQueued = false
local function scanSoon(delay)
    if scanQueued then return end
    scanQueued = true
    later(delay or 3, function() scanQueued = false; G.Scan(false) end)
end
G.ScanSoon = scanSoon

--- Une inscription ou un groupe a changé (site, Discord, synchro, addon) : chez un officier ou un Raid Leader, relecture et application
--- des statuts au bout d'une minute au plus (pas pendant un travail en cours, qui provoque lui-même ces changements).
function G.OnDataChanged()
    if G.job or not G.loaded then return end
    G.dirty = true
    scanSoon(20)
end

local function onError(reason, extra)
    local job = G.job
    local text = errorText(reason, extra)
    G.lastError = { text = text, at = Q.Now() }
    if not job then return end
    if job.kind == 'draft' then -- (invitation en masse refusée : création possible quand même, invitations ensuite)
        job.error = text
        if not job.ready then draftReady(job) end
        return
    end
    if job.kind == 'read' then
        job.errors = job.errors + 1
        if job.errors >= 2 then job.stopPush = true end -- la lecture continue, plus de changement de statut
        return
    end
    local raw = type(reason) == 'string' and not secret(reason) and reason or ''
    if raw:find('ALREADY_INVITED') then job.skipped = job.skipped + 1; job.sent = math.max(0, job.sent - 1); return end
    if raw:find('THROTTLED') and job.current then
        table.insert(job.queue, 1, job.current)
        if job.current.remove then job.removed = math.max(0, job.removed - 1) else job.sent = math.max(0, job.sent - 1) end
        job.waitUntil = Q.Now() + THROTTLE_WAIT
        return
    end
    job.errors = job.errors + 1
    if job.errors >= 2 then finish(job.label .. ' : arrêté après deux refus du jeu (' .. text .. ').') end
end

frame:SetScript('OnEvent', function(_, event, a, b)
    Q.Run(event, function()
        if not Q.ready then return end
        if event == 'PLAYER_LOGIN' then
            -- officiers et Raid Leaders chargent le calendrier pour lire les réponses (rien pour les autres membres)
            later(30, function() if Q.IsStaff() and G.Available() then call('OpenCalendar') end end)
        elseif event == 'CALENDAR_UPDATE_EVENT_LIST' then
            G.loaded = true
            if not G.job then scanSoon(3) end
        elseif event == 'CALENDAR_OPEN_EVENT' then
            local job = G.job
            if job and job.waitOpen then
                local w = job.waitOpen
                job.waitOpen = nil
                w.onOpen()
            end
        elseif event == 'CALENDAR_UPDATE_INVITE_LIST' then
            -- brouillon du général : liste de l'invitation en masse reçue (une seconde de plus si elle arrive en plusieurs fois)
            local job = G.job
            if job and job.kind == 'draft' and not job.ready and G.DraftCount() > 0 then later(1, function() draftReady(job) end) end
        elseif event == 'CALENDAR_NEW_EVENT' then
            local p = G.pending
            G.pending = nil
            local action = G.lastAction
            G.lastAction = nil
            if action and Q.Now() - action.at < 60 then
                Q.Print('« ' .. Q.Safe(action.label) .. ' » créé dans le calendrier du jeu'
                    .. ((action.mass or 0) > 0 and (' avec ' .. action.mass .. ' membre(s) de niveau ' .. maxLevel() .. ' invité(s) en masse') or '') .. '.')
                if Q.UI then Q.UI.OnDataChanged() end
            end
            if p and Q.Now() - p.at < 60 then
                -- (invitations d'un autre événement en cours : on attend leur fin, deux minutes au plus)
                local tries = 0
                local function start()
                    if G.job and tries < 60 then tries = tries + 1; return later(2, start) end
                    local ok, why = G.Invite(p.raid, p.n)
                    if not ok and why then Q.Print(why) end
                end
                later(p.n and 3 or 7, start) -- (général : après la relecture de la guilde, 5 s après le clic)
            end
        elseif event == 'ADDON_ACTION_BLOCKED' or event == 'ADDON_ACTION_FORBIDDEN' then
            local fn = type(b) == 'string' and not secret(b) and b or ''
            if fn:find('Calendar') or fn:find('AddEvent') or fn:find('EventInvite') or fn:find('UpdateEvent') then
                G.lastError = { text = 'bloqué par le jeu : ' .. Q.Safe(fn), at = Q.Now() }
                -- création bloquée : rien n'a été créé, le bouton doit pouvoir resservir tout de suite
                if fn:find('AddEvent') and G.lastAction then store()[G.lastAction.key] = nil; G.lastAction, G.pending = nil, nil end
                if fn:find('EventSetInviteStatus') then G.statusBlocked = true end -- plus d'essai automatique jusqu'au /reload
                if G.job then finish(G.job.label .. ' : le jeu bloque cet appel automatique (' .. Q.Safe(fn) .. ').')
                else Q.Print('Le jeu a bloqué ' .. Q.Safe(fn) .. ' : refais l\'action en cliquant sur le bouton.') end
            end
        else
            onError(a, b)
        end
    end)
end)

-- ---------------------------------------------------------------------------
-- Diagnostic : /qevent jeu (tout ce qu'il faut savoir en une fois, sans rien modifier)
-- ---------------------------------------------------------------------------

function G.Diagnose()
    local ok, why = G.Available()
    Q.Print('Calendrier du jeu : ' .. (ok and 'disponible' or ('indisponible (' .. why .. ')')))
    if not ok then return end
    local yes = function(v) return v == nil and '?' or (v and 'oui' or 'non') end
    local guildEdit = type(CanEditGuildEvent) == 'function' and select(2, pcall(CanEditGuildEvent)) or nil
    Q.Print('Officier : ' .. yes(Q.IsOfficer()) .. ' · Raid Leader : ' .. yes(Q.IsRaidLeader()) .. ' · annonces de guilde : ' .. yes(guildEdit) .. ' · invitations : ' .. yes(value('CanSendInvite'))
        .. ' · décalage heure du jeu : ' .. math.floor(G.Offset() / 60) .. ' min · chargé : ' .. yes(G.loaded == true))
    Q.Print('Événements de guilde à venir dans le jeu : ' .. tostring(value('GetNumGuildEvents') or '?'))
    if G.WindowOpen() then Q.Print('Fenêtre du calendrier ouverte : ferme-la pour que l\'addon lise les événements.'); return end
    local shown = 0
    for _, raid in ipairs(Q.UpcomingRaids()) do
        if shown >= 6 then break end
        shown = shown + 1
        local parts = {}
        for n = 0, Q.GroupCount(raid) do
            parts[#parts + 1] = (n == 0 and 'général' or ('R' .. n)) .. ' ' .. (G.Find(raid, n > 0 and n or nil) and 'oui' or 'non')
        end
        Q.Print('· ' .. Q.Safe(raid.title) .. ' (' .. Q.FormatDate(raid.startsAt) .. ') : ' .. table.concat(parts, ', '))
    end
    restoreMonth()
    if G.lastRead then Q.Print('Dernière lecture : ' .. date('%H:%M', G.lastRead.at) .. ', ' .. G.lastRead.events .. ' événement(s), ' .. G.lastRead.changed
        .. ' réponse(s) recopiée(s), ' .. (G.lastRead.pushed or 0) .. ' statut(s) mis à jour dans le jeu.') end
    if G.statusBlocked then Q.Print('Statuts automatiques : bloqués par le jeu pendant cette session.') end
    if G.lastError then Q.Print('Dernière erreur du calendrier : ' .. G.lastError.text .. ' (' .. date('%H:%M', G.lastError.at) .. ')') end
    if G.job then Q.Print('En cours : ' .. G.job.label) end
end

--- État d'un raid pour l'interface : { general = bool, generalGuild = bool, groups = { [n] = bool } } (nil si indisponible).
--- generalGuild : général fait avant 0.12.0 en événement de guilde (on ne peut pas y inviter).
function G.State(raid)
    if not (G.Available() and G.loaded) or G.WindowOpen() or G.job then return nil end
    local day, _, e = G.Find(raid)
    local state = { general = day ~= nil, generalGuild = day ~= nil and type(e) == 'table' and e.calendarType == 'GUILD_EVENT', groups = {} }
    -- tous les rosters possibles : un roster vidé après la création de son événement garde son bouton « Mettre à jour »
    for n = 1, Q.MAX_GROUPS do state.groups[n] = G.Find(raid, n) ~= nil end
    restoreMonth()
    return state
end
