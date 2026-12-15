local addonName, Q = ...
-- quinte-event : calendrier des événements, raids et activités de la guilde, inscrits et rosters, butins (brique de la suite Quintessence).
Q.name, Q.version, Q.revision = addonName or 'quinte-event', '0.18.0', 0
Q.debug = { errors = {}, slow = {} }

function Q.Call(fn, ...)
    if type(fn) ~= 'function' then return false end
    return pcall(fn, ...)
end
function Q.Error(context, reason)
    local list = Q.debug.errors
    list[#list + 1] = context .. ': ' .. tostring(reason)
    if #list > 10 then table.remove(list, 1) end
    -- Historique de 10 jours du conteneur (page /quinte erreurs, T223)
    if Quintessence and Quintessence.LogError then pcall(Quintessence.LogError, Q.name or 'quinte-event', context, reason) end
end
local clock = debugprofilestop
function Q.Run(context, fn, ...)
    local started = clock and clock()
    local ok, result = Q.Call(fn, ...)
    if not ok then Q.Error(context, result) end
    if started then
        local elapsed = clock() - started
        if elapsed > 50 then Q.debug.slow[context] = math.max(Q.debug.slow[context] or 0, math.floor(elapsed)) end
    end
    return ok, result
end
function Q.Now() return (time or GetServerTime)() end
function Q.Tick(previous) return math.max(Q.Now(), (previous or 0) + 1) end
-- Royaume du jeu, ou celui que le conteneur a retrouvé quand le jeu le cache (client Forever 71037)
function Q.RealmName() return (Quintessence.RealmName or GetRealmName)() end
function Q.Realm() return (Q.RealmName():gsub('%s', '')) end
function Q.Key() return Quintessence.Key() end
function Q.Safe(text) return (tostring(text or ''):gsub('|', '||')) end
function Q.Print(text)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage((Quintessence and Quintessence.Style and Quintessence.Style.ChatText or tostring)('|cff70d5bfQuintessence|r ' .. text))
    end
end
function Q.Changed(localChange)
    Q.revision = Q.revision + 1
    if localChange and Q.sync then Q.sync:NotifyLocal() end
    if Q.UI then Q.UI.OnDataChanged() end
    if Q.GameCalendar then Q.GameCalendar.OnDataChanged() end -- officiers : statuts des groupes du jeu à remettre à jour
end

-- Initialisation unique : à ADDON_LOADED de cet addon, ou en secours à PLAYER_LOGIN.
function Q.Init()
    if Q.ready or Q.disabled then return end
    -- Migration / compatibilité depuis QuinteRaidDB
    if type(QuinteEventDB) ~= 'table' then
        QuinteEventDB = type(QuinteRaidDB) == 'table' and QuinteRaidDB or { format = 1, raids = {}, signups = {}, loots = {} }
    end
    if QuinteEventDB.format == nil and QuinteEventDB.raids == nil then QuinteEventDB.format, QuinteEventDB.raids, QuinteEventDB.signups = 1, {}, {} end
    if QuinteEventDB.format ~= 1 or type(QuinteEventDB.raids) ~= 'table' or type(QuinteEventDB.signups) ~= 'table' then
        Q.disabled = true; Q.Print('Format de sauvegarde inconnu : quinte-event suspendu pour préserver le fichier.'); return
    end
    if type(QuinteEventDB.loots) ~= 'table' then QuinteEventDB.loots = {} end
    if type(QuinteEventDB.raidGroups) ~= 'table' then QuinteEventDB.raidGroups = {} end -- 0.8.0 : sous-événements
    if type(QuinteEventDB.removed) ~= 'table' then QuinteEventDB.removed = {} end -- 0.15.0 : raids supprimés sur le site
    QuinteRaidDB = QuinteEventDB -- compatibilité site et anciennes sauvegardes

    -- WoW Forever : inscriptions faites avant 1.3.0 au seul prénom → nom complet « Prénom Nom »
    local legacy = {}
    for _, old in ipairs(Quintessence.LegacyKeys()) do legacy[old] = true end
    for key, s in pairs(QuinteEventDB.signups) do
        if type(s) == 'table' and s.source == 'game' and legacy[Q.CharKeyOf(s)] then
            QuinteEventDB.signups[key] = nil
            s.character = Quintessence.PlayerName()
            -- (inscription faite pendant que le jeu cachait le royaume : « Prénom Nom- » ; la plus récente reste)
            if s.realm == '' then s.realm = Q.RealmName() end
            local newKey = Q.SignupKey(s.raid, Q.Key())
            local current = QuinteEventDB.signups[newKey]
            if type(current) ~= 'table' or (tonumber(s.updated) or 0) > (tonumber(current.updated) or 0) then
                QuinteEventDB.signups[newKey] = s
            end
        end
    end
    Q.ready = true
    Q.Run('flux du site', Q.MergeFeed)
    Q.Run('nettoyage', Q.Prune, Q.Now())
    Q.Run('synchro', Q.SyncInit)
end

local frame = CreateFrame('Frame')
for _, event in ipairs({ 'ADDON_LOADED', 'PLAYER_LOGIN' }) do Q.Call(frame.RegisterEvent, frame, event) end
frame:SetScript('OnEvent', function(_, event, arg)
    Q.Run(event, function()
        if event == 'ADDON_LOADED' then
            if arg == Q.name then Q.Init() end
            return
        end
        Q.Init()
        if not Q.ready then return end
        if Q.sync then Q.sync:Start() end
        if C_Timer and C_Timer.After then C_Timer.After(20, function() Q.Run('rappel', Q.Reminder) end) end
    end)
end)

SLASH_QUINTEVENT1, SLASH_QUINTEVENT2 = '/qevent', '/quintevent'
SlashCmdList.QUINTEVENT = function(message)
    Q.Run('commande', function()
        if Q.disabled then return Q.Print('quinte-event suspendu : le fichier QuinteEventDB a un format inconnu.') end
        if not Q.ready then Q.Init() end
        if not Q.ready then return Q.Print('Addon pas encore initialisé : reconnecte-toi ou fais /reload.') end
        local command, value = (message or ''):match('^%s*(%S*)%s*(.-)%s*$')
        if command == '' then Q.UI.Toggle()
        elseif command == 'resume' then Q.Summary()
        elseif command == 'debug' then Q.Debug()
        elseif command == 'loots' then Q.LootSummary()
        elseif command == 'jeu' then
            if value == 'lire' then
                if not Q.GameCalendar.Scan(true) then Q.Print('Lecture du calendrier du jeu impossible maintenant (officier ou Raid Leader, hors combat, fenêtre du calendrier fermée).') end
            else Q.GameCalendar.Diagnose() end
        elseif command == 'sync' then
            if not Q.sync then return Q.Print('Synchro indisponible : voir /qevent debug.') end
            if value == 'off' then Q.sync:SetEnabled(false)
            elseif value == 'on' then Q.sync:SetEnabled(true)
            elseif value == 'now' then Q.sync:Announce()
            else return Q.Print('/qevent sync on|off|now') end
            Q.Print('Synchro : ' .. (Q.sync.enabled and 'activée' or 'désactivée'))
        else
            Q.Print('/qevent : ouvrir les événements · /qevent resume · /qevent loots · /qevent jeu (calendrier du jeu) · /qevent jeu lire · /qevent sync on|off|now · /qevent debug')
        end
    end)
end
