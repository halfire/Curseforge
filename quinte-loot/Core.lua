local addonName, Q = ...
--[[
  quinte-loot (« Quinteloot ») : conseil de butin de Quintessence.
  Le maître du butin ouvre une séance sur les objets d'un boss ; chaque joueur répond dans une petite fenêtre ; le conseil
  voit les réponses, l'équipement porté et vote ; le maître du butin attribue, l'addon remet l'objet (fenêtre du butin ou
  échange), l'annonce et le note dans l'historique.

  Fichiers : Settings (réglages), Items (objets), Council (qui siège), Session (séance et messages), Votes (votes, jets,
  attribution), Loot (butin du jeu), Trade (échanges), Chat (annonces, chuchotements), History et Export, Share (envoi de
  réglages), Test (séance simulée), puis les fenêtres (*UI.lua).
  Le client du maître du butin fait foi : lui seul ouvre, compte les votes, attribue et ferme (voir AGENTS.md).
  Inspiré des idées de RCLootCouncil (Potdisc / evil_morfar) ; aucun code, texte ni image repris (docs/FONCTIONS.md).
  Règles : uniquement nos propres cadres, aucune écriture dans les objets de Blizzard, valeurs secrètes jamais comparées.
]]
local Core = Quintessence
Q.name, Q.version = addonName or 'quinte-loot', '0.1.2'
Q.debug = { errors = {} }
Q.addons = {}   -- joueurs du groupe qui ont répondu : [clé] = { name, v = version, at, on = actif }

function Q.Call(fn, ...)
    if type(fn) ~= 'function' then return false end
    return pcall(fn, ...)
end
function Q.Error(context, reason)
    local list = Q.debug.errors
    list[#list + 1] = context .. ': ' .. tostring(reason)
    if #list > 20 then table.remove(list, 1) end
    if Core.LogError then pcall(Core.LogError, Q.name, context, reason) end
end
function Q.Run(context, fn, ...)
    local ok, a, b, c = Q.Call(fn, ...)
    if not ok then Q.Error(context, a); return nil end
    return a, b, c
end
function Q.After(seconds, context, fn)
    if C_Timer and C_Timer.After then C_Timer.After(seconds, function() Q.Run(context, fn) end) end
end
function Q.Now() return (GetServerTime or time)() end
function Q.Clock() return GetTime and GetTime() or 0 end
function Q.Safe(text) return Core.Safe(text) end
--- Écrit dans la fenêtre de chat choisie (Mes options), sinon dans la principale.
function Q.Print(text)
    local mine = type(QuinteLootDB) == 'table' and type(QuinteLootDB.mine) == 'table' and tonumber(QuinteLootDB.mine.chatFrame) or 1
    local frame = mine > 1 and _G['ChatFrame' .. mine] or DEFAULT_CHAT_FRAME
    if frame and frame.AddMessage then
        frame:AddMessage(Core.Style.ChatText('|cff70d5bfQuinteloot|r ' .. tostring(text)))
    end
end
function Q.Copy(value, depth)
    if type(value) ~= 'table' then return value end
    depth = depth or 0
    if depth > 12 then return nil end
    local out = {}
    for k, v in pairs(value) do out[k] = Q.Copy(v, depth + 1) end
    return out
end
function Q.Count(t) local n = 0; for _ in pairs(t or {}) do n = n + 1 end; return n end
function Q.Plural(n, one, many) return n .. ' ' .. (n > 1 and (many or one .. 's') or one) end

-- Midnight : une valeur secrète ne se compare pas, ne sert pas de clé et ne se teste pas ; elle compte pour « inconnue ».
function Q.Secret(v) return type(issecretvalue) == 'function' and issecretvalue(v) or false end
function Q.Plain(v) if v == nil or Q.Secret(v) then return nil end; return v end
function Q.PlainText(v)
    v = Q.Plain(v)
    if type(v) == 'string' and v ~= '' then return v end
end
--- Appel d'une fonction du jeu : ses résultats en clair (6 au plus), ou nil si elle manque, échoue ou répond en secret.
function Q.Ask(fn, ...)
    if type(fn) ~= 'function' then return nil end
    local ok, a, b, c, d, e, f = pcall(fn, ...)
    if not ok then return nil end
    return Q.Plain(a), Q.Plain(b), Q.Plain(c), Q.Plain(d), Q.Plain(e), Q.Plain(f)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Noms : toute table remplie d'après un nom est rangée par Q.Key (clé canonique du conteneur)
-- ---------------------------------------------------------------------------------------------------------------------
function Q.Key(name) return Core.CanonicalKey(name) end
function Q.Same(a, b) return type(a) == 'string' and type(b) == 'string' and a ~= '' and Core.SameName(a, b) end
function Q.Me() return Core.PlayerName() end
function Q.Name(name) return Q.Safe(Core.DisplayName(name)) end
function Q.UnitName(unit) return Q.PlainText(Q.Ask(Core.UnitFullName, unit)) end

-- ---------------------------------------------------------------------------------------------------------------------
-- Groupe
-- ---------------------------------------------------------------------------------------------------------------------
function Q.InGroup() return (Q.Ask(IsInGroup) or Q.Ask(IsInRaid)) and true or false end
function Q.InRaid() return Q.Ask(IsInRaid) and true or false end
function Q.InCombat() return Q.Ask(InCombatLockdown) and true or false end
function Q.Units()
    local list = {}
    local n = tonumber(Q.Ask(GetNumGroupMembers)) or 0
    if Q.InRaid() then
        for i = 1, n do list[i] = 'raid' .. i end
    else
        list[1] = 'player'
        for i = 1, n - 1 do list[#list + 1] = 'party' .. i end
    end
    return list
end

local ROLES = { TANK = 'Tank', HEALER = 'Soigneur', DAMAGER = 'Dégâts' }
function Q.RoleLabel(role) return ROLES[role] or '' end

local function unitPlayer(unit)
    local name = Q.UnitName(unit)
    if unit == 'player' or (name and Q.Same(name, Q.Me())) then name = Q.Me() end
    return name
end
local function person(unit, name)
    local _, class = Q.Ask(UnitClass, unit)
    local guild, rank, rankIndex = Q.Ask(GetGuildInfo, unit)
    local role = Q.Ask(UnitGroupRolesAssigned, unit)
    return { unit = unit, name = name, key = Q.Key(name), class = class,
        guild = type(guild) == 'string' and guild:lower() == Core.GUILD:lower() or false,
        rank = rank, rankIndex = tonumber(rankIndex), role = ROLES[role] and role or nil, online = Q.Ask(UnitIsConnected, unit) ~= false }
end
--- Joueurs du groupe : { { unit, name, key, class, rank, rankIndex, guild, role, online } … }, soi-même compris.
function Q.Group()
    local list, seen = {}, {}
    for _, unit in ipairs(Q.Units()) do
        local name = unitPlayer(unit)
        local key = name and Q.Key(name)
        if key and key ~= '' and not seen[key] then
            seen[key] = true
            list[#list + 1] = person(unit, name)
        end
    end
    return list
end
function Q.FindInGroup(name)
    for _, unit in ipairs(Q.Units()) do
        local found = unitPlayer(unit)
        if found and Q.Same(found, name) then return person(unit, found) end
    end
end

local METHOD_BY_ENUM = { [0] = 'freeforall', [1] = 'roundrobin', [2] = 'master', [3] = 'group', [4] = 'needbeforegreed', [5] = 'personalloot' }
Q.METHOD_LABELS = { freeforall = 'Chacun pour soi', roundrobin = 'Chacun son tour', master = 'Maître du butin', group = 'Butin de groupe',
    needbeforegreed = 'Le besoin avant la cupidité', personalloot = 'Butin personnel' }
--- Mode de butin du groupe et nom du maître du butin s'il y en a un.
function Q.LootMethod()
    local method, partyIndex, raidIndex = Q.Ask((C_PartyInfo and C_PartyInfo.GetLootMethod) or GetLootMethod)
    if type(method) == 'number' then method = METHOD_BY_ENUM[method] end
    if method ~= 'master' then return method end
    local name
    if type(raidIndex) == 'number' and raidIndex > 0 then name = Q.UnitName('raid' .. raidIndex)
    elseif partyIndex == 0 then name = Q.Me()
    elseif type(partyIndex) == 'number' and partyIndex > 0 then name = Q.UnitName('party' .. partyIndex) end
    if not name and type(GetRaidRosterInfo) == 'function' then
        for i = 1, tonumber(Q.Ask(GetNumGroupMembers)) or 0 do
            local ok, _, _, _, _, _, _, _, _, _, _, isML = pcall(GetRaidRosterInfo, i)
            if ok and Q.Plain(isML) then name = Q.UnitName('raid' .. i); break end
        end
    end
    return 'master', name
end
function Q.LeaderName()
    for _, unit in ipairs(Q.Units()) do
        if Q.Ask(UnitIsGroupLeader, unit) then return unit == 'player' and Q.Me() or Q.UnitName(unit) end
    end
end
--- Celui qui dirige le butin : le maître du butin, sinon le chef du groupe. Second résultat : 'master' ou 'leader'.
function Q.LootLeader()
    if not Q.InGroup() then return nil end
    local method, name = Q.LootMethod()
    if method == 'master' and name then return name, 'master' end
    return Q.LeaderName(), 'leader'
end
function Q.IsLootLeader() return Q.Same(Q.LootLeader(), Q.Me()) end

-- ---------------------------------------------------------------------------------------------------------------------
-- Réseau : canal « qloot » du conteneur. Seuls des membres de la guilde reçoivent, l'expéditeur est donné par le jeu.
-- ---------------------------------------------------------------------------------------------------------------------
--- target : '@group' (tout le groupe, soi-même compris), '@guild' (les connectés de la guilde) ou un nom (soi-même :
--- traité sur place).
function Q.Send(data, target)
    if target == '@group' then
        if Q.comm and Q.InGroup() then Q.comm:Send(data, '@group') end
        return Q.Run('message ' .. tostring(data.t), Q.OnMessage, Q.Copy(data), Q.Me(), true)
    end
    if target == '@guild' then if Q.comm then Q.comm:Send(data) end; return end
    if Q.Same(target, Q.Me()) then return Q.Run('message ' .. tostring(data.t), Q.OnMessage, Q.Copy(data), Q.Me(), true) end
    if Q.comm and type(target) == 'string' then Q.comm:Send(data, target) end
end

Q.handlers = {} -- [type de message] = fn(data, sender, isLocal), remplie par Session, Votes, Share…
function Q.OnMessage(data, sender, isLocal)
    if type(data) ~= 'table' or type(data.t) ~= 'string' or type(sender) ~= 'string' then return end
    if not isLocal then
        if Q.Same(sender, Q.Me()) then return end -- (écho éventuel : déjà traité sur place)
        if not Q.FindInGroup(sender) and not Q.OUTSIDE_GROUP[data.t] then return end
        Q.SeenAddon(sender, data.ver)
    end
    local handler = Q.handlers[data.t]
    if handler then return handler(data, sender, isLocal) end
end
-- Messages acceptés d'un membre de la guilde hors de mon groupe (envoi de réglages, historique de la guilde)
Q.OUTSIDE_GROUP = { offer = true, offerok = true, offerno = true, part = true, hist = true }

function Q.SeenAddon(name, version, on)
    local key = Q.Key(name)
    local e = Q.addons[key] or {}
    e.name, e.at = name, Q.Now()
    if type(version) == 'string' and #version <= 20 then e.v = version end
    if on ~= nil then e.on = on and true or false end
    Q.addons[key] = e
    return e
end
Q.handlers.ver = function(data, sender) Q.SeenAddon(sender, data.v, data.on ~= false); Q.Refresh('versions') end
Q.handlers.verask = function(_, sender, isLocal)
    if isLocal then return end
    Q.Send({ t = 'ver', v = Q.version, on = Q.Mine().enabled }, sender)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Affichage : chaque fenêtre s'inscrit et se redessine quand sa partie change
-- ---------------------------------------------------------------------------------------------------------------------
Q.views = {}
function Q.OnView(part, fn) Q.views[part] = Q.views[part] or {}; table.insert(Q.views[part], fn) end
function Q.Refresh(part)
    for _, fn in ipairs(Q.views[part] or {}) do Q.Run('affichage ' .. part, fn) end
    if part ~= 'page' then for _, fn in ipairs(Q.views.page or {}) do Q.Run('affichage page', fn) end end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Démarrage
-- ---------------------------------------------------------------------------------------------------------------------
Q.starters = {} -- fonctions lancées une fois les SavedVariables lues
function Q.Init()
    if Q.ready then return end
    if type(QuinteLootDB) ~= 'table' then QuinteLootDB = {} end
    QuinteLootDB.format = 1
    Q.CleanDB()
    Q.ready = true
    Q.comm = Core:RegisterChannel('qloot', function(data, sender) Q.Run('réseau', Q.OnMessage, data, sender) end)
    for _, fn in ipairs(Q.starters) do Q.Run('démarrage', fn) end
end

Q.events = {} -- [événement] = { fn… }
local frame = CreateFrame('Frame')
function Q.On(event, fn)
    if not Q.events[event] then Q.events[event] = {}; Q.Call(frame.RegisterEvent, frame, event) end
    table.insert(Q.events[event], fn)
end
frame:SetScript('OnEvent', function(_, event, ...)
    if event == 'ADDON_LOADED' then
        if (...) == Q.name then Q.Run('chargement', Q.Init) end
        return
    end
    if event == 'PLAYER_LOGIN' then Q.Run('chargement', Q.Init) end
    if not Q.ready then return end
    for _, fn in ipairs(Q.events[event] or {}) do Q.Run(event, fn, ...) end
end)
Q.Call(frame.RegisterEvent, frame, 'ADDON_LOADED')
Q.On('PLAYER_LOGIN', function() end)

-- ---------------------------------------------------------------------------------------------------------------------
-- Commande /qloot
-- ---------------------------------------------------------------------------------------------------------------------
Q.commands = {} -- [mot] = { fn(reste), aide, ordre }
function Q.Command(words, help, fn)
    for i, word in ipairs(words) do Q.commands[word] = { fn = fn, help = i == 1 and help or nil, word = word } end
    Q.commandOrder = Q.commandOrder or {}
    table.insert(Q.commandOrder, words[1])
end
SLASH_QUINTELOOT1, SLASH_QUINTELOOT2 = '/qloot', '/quinteloot'
SlashCmdList.QUINTELOOT = function(message)
    Q.Run('commande', function()
        if not Q.ready then Q.Init() end
        local word, rest = tostring(message or ''):match('^%s*(%S*)%s*(.-)%s*$')
        word = word:lower()
        if word == '' then return Core.UI.Toggle('loot') end
        local command = Q.commands[word]
        if command then return command.fn(rest) end
        Q.Print('/qloot : ouvrir la page.')
        for _, w in ipairs(Q.commandOrder or {}) do Q.Print('· /qloot ' .. Q.commands[w].help) end
    end)
end
