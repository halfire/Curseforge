local _, Q = ...
--[[
  Réglages, tous dans QuinteLootDB (jamais importés par le site) :
    settings  règles du maître du butin : servent seulement quand on dirige le butin ; les joueurs reçoivent Q.Rules()
    council   qui siège : { ranks = { [index] = { role, name } }, minRank, minRole, rl, players = { [clé] = { name, role } } }
    mine      options personnelles (passe automatique, échanges, fenêtres)
    profiles  copies nommées de settings + council
  Tout ce qui est lu (sauvegarde, profil reçu, message) repasse par Clean : une valeur illisible reprend son défaut.
]]
local MAX_BUTTONS, MAX_REASONS = 10, 10
Q.MAX_BUTTONS, Q.MAX_REASONS = MAX_BUTTONS, MAX_REASONS

-- Couleurs proposées pour les boutons et les motifs
Q.QUALITY = { { 2, 'Inhabituel (vert)' }, { 3, 'Rare (bleu)' }, { 4, 'Épique (violet)' }, { 5, 'Légendaire' } }
function Q.QualityName(n) for _, q in ipairs(Q.QUALITY) do if q[1] == n then return (q[2]:gsub(' %(.*', '')) end end; return '?' end
Q.PALETTE = {
    { 'vert', '5cd1a8' }, { 'bleu', '5c8fed' }, { 'or', 'd9b35c' }, { 'orange', 'e8894a' }, { 'rouge', 'e5545c' },
    { 'violet', 'b07ae8' }, { 'rose', 'e87ab8' }, { 'turquoise', '4ac3d6' }, { 'gris', '94a1b8' }, { 'blanc', 'e8ebf2' },
}
local function color(v, default)
    if type(v) == 'string' and v:match('^%x%x%x%x%x%x$') then return v:lower() end
    return default or '94a1b8'
end
function Q.Paint(text, hex) return '|cff' .. color(hex) .. tostring(text or '') .. '|r' end

-- Groupes de boutons : « Tous les objets », ou des boutons à part pour un emplacement ou un type
Q.GROUPS = {
    { 'default', 'Tous les objets' }, { 'SET', 'Pièces d’ensemble' }, { 'WEAPON', 'Armes et main gauche' }, { 'RANGED', 'Armes à distance' },
    { 'RELIC', 'Reliques' }, { 'TRINKET', 'Bijoux' }, { 'FINGER', 'Anneaux' }, { 'NECK', 'Cous' }, { 'BACK', 'Dos' },
    { 'HEAD', 'Têtes' }, { 'SHOULDER', 'Épaules' }, { 'CHEST', 'Torses' }, { 'WRIST', 'Poignets' }, { 'HAND', 'Mains' },
    { 'WAIST', 'Tailles' }, { 'LEGS', 'Jambes' }, { 'FEET', 'Pieds' }, { 'RECIPE', 'Recettes' }, { 'OTHER', 'Objets non équipables' },
}
local GROUP_LABEL = {}
for _, g in ipairs(Q.GROUPS) do GROUP_LABEL[g[1]] = g[2] end
function Q.GroupLabel(id) return GROUP_LABEL[id] end

function Q.DefaultButtons()
    return {
        { text = 'Besoin', color = '5cd1a8', note = false, keys = 'besoin, bis, need' },
        { text = 'Petite amélioration', color = 'd9b35c', note = false, keys = 'petite, mineure, up' },
        { text = 'Spé secondaire', color = '5c8fed', note = false, keys = 'secondaire, os, spe2' },
    }
end
function Q.DefaultReasons()
    return {
        { text = 'Désenchantement', color = 'b07ae8', log = false, disenchant = true },
        { text = 'Banque de guilde', color = 'd9b35c', log = false },
        { text = 'Libre', color = '94a1b8', log = true },
    }
end

-- [nom] = { défaut, type ou liste des valeurs permises, min, max }
local RULES = {
    usage = { 'ask', { 'always', 'ask', 'never' } },
    onlyRaid = { true, 'boolean' },
    handout = { 'corpse', { 'corpse', 'bags' } },    -- remettre depuis le cadavre, ou ramasser puis échanger
    groupLoot = { false, 'boolean' },                -- butin de groupe : tout le raid passe, le chef ramasse
    groupLootGuild = { true, 'boolean' },
    minQuality = { 4, 'number', 2, 5 },
    autoStart = { false, 'boolean' }, sortItems = { true, 'boolean' }, laterFirst = { false, 'boolean' },
    autoAdd = { true, 'boolean' },                   -- objets échangeables ramassés par le maître du butin
    addBoE = { false, 'boolean' },
    outOfRaid = { false, 'boolean' },
    selfVote = { true, 'boolean' }, multiVote = { true, 'boolean' }, anonymous = { false, 'boolean' }, leaderSees = { true, 'boolean' },
    hideVotes = { false, 'boolean' }, observe = { false, 'boolean' }, autoRoll = { false, 'boolean' },
    timed = { true, 'boolean' }, timeout = { 90, 'number', 15, 300 },
    whispers = { true, 'boolean' }, blockTrades = { false, 'boolean' }, autoEnd = { true, 'boolean' },
    announceItems = { true, 'boolean' }, itemsChannel = { 'RAID', 'channel' },
    itemsHeader = { 'Conseil de butin : {n}. Répondez dans la fenêtre de Quinteloot.', 'text' }, itemsLine = { '{numero}. {objet} ({type}, {ilvl})', 'text' },
    announceAward = { true, 'boolean' }, awardChannel = { 'RAID', 'channel' }, awardLine = { '{objet} pour {joueur} ({motif}).', 'text' },
    awardChannel2 = { 'NONE', 'channel' }, awardLine2 = { 'Tu reçois {objet}. Viens l’échanger avec {maitre}.', 'text' },
    autoAward = { false, 'boolean' }, autoMin = { 2, 'number', 2, 5 }, autoMax = { 3, 'number', 2, 5 }, autoBoE = { false, 'boolean' },
    autoTo = { '', 'text' }, autoReason = { 1, 'number', 1, MAX_REASONS },
    share = { 'group', { 'group', 'guild', 'none' } }, allResponses = { false, 'boolean' },
}
local MINE = {
    enabled = { true, 'boolean' }, autopass = { true, 'boolean' }, passUnusable = { true, 'boolean' }, passBoE = { false, 'boolean' },
    quietPass = { false, 'boolean' }, printResponse = { true, 'boolean' }, groupPass = { true, 'boolean' },
    autoTrade = { 'ask', { 'always', 'ask', 'never' } }, sendGear = { true, 'boolean' }, saveHistory = { true, 'boolean' },
    autoOpen = { true, 'boolean' }, autoClose = { false, 'boolean' }, hideInCombat = { false, 'boolean' }, flash = { true, 'boolean' },
    sound = { true, 'boolean' }, escape = { true, 'boolean' }, scale = { 100, 'number', 60, 160 }, leaderTabs = { false, 'boolean' },
    tradeNews = { true, 'boolean' }, chatFrame = { 1, 'number', 1, 10 }, detailLast = { 5, 'number', 1, 10 },
}
Q.CHANNELS = {
    { 'NONE', 'Aucun' }, { 'GROUP', 'Groupe ou raid' }, { 'RAID', 'Raid' }, { 'RAID_WARNING', 'Avertissement de raid' }, { 'PARTY', 'Groupe' },
    { 'WHISPER', 'Chuchoté au gagnant' }, { 'PRINT', 'Pour moi seulement' },
}
local CHANNEL = {}
for _, c in ipairs(Q.CHANNELS) do CHANNEL[c[1]] = c[2] end
Q.CHANNEL_LABEL = CHANNEL

local function clip(text, bytes)
    if #text <= bytes then return text end
    text = text:sub(1, bytes)
    return (text:gsub('[\192-\255][\128-\191]*$', '')) -- pas de lettre accentuée coupée en deux
end
Q.Clip = clip
--- Texte reçu ou saisi : une ligne, sans caractère de contrôle, coupé en octets sans casser un accent.
function Q.CleanText(v, bytes)
    if type(v) ~= 'string' or Q.Secret(v) then return nil end
    v = v:gsub('[%z\1-\31]', ' '):gsub('^ +', ''):gsub(' +$', '')
    return clip(v, bytes or 120)
end

local function value(def, v)
    local kind = def[2]
    if type(kind) == 'table' then
        for _, allowed in ipairs(kind) do if v == allowed then return v end end
    elseif kind == 'boolean' then if type(v) == 'boolean' then return v end
    elseif kind == 'number' then
        v = tonumber(v)
        if v and v == v then return math.max(def[3], math.min(def[4], math.floor(v + 0.5))) end
    elseif kind == 'channel' then if CHANNEL[v] then return v end
    elseif kind == 'text' then return Q.CleanText(v, 200) or def[1] end
    return def[1]
end
local function buttons(list)
    local out = {}
    for _, b in ipairs(type(list) == 'table' and list or {}) do
        local text = type(b) == 'table' and Q.CleanText(b.text, 40)
        if text and text ~= '' and #out < MAX_BUTTONS then
            out[#out + 1] = { text = text, color = color(b.color), note = b.note == true, keys = Q.CleanText(b.keys, 120) or '' }
        end
    end
    return #out > 0 and out or nil
end
local function reasons(list)
    if type(list) ~= 'table' then return Q.DefaultReasons() end
    local out, disenchant = {}, false
    for _, r in ipairs(list) do
        local text = type(r) == 'table' and Q.CleanText(r.text, 40)
        if text and text ~= '' and #out < MAX_REASONS then
            local dis = r.disenchant == true and not disenchant
            disenchant = disenchant or dis
            out[#out + 1] = { text = text, color = color(r.color), log = r.log ~= false, disenchant = dis or nil }
        end
    end
    return out
end
local function idSet(t)
    local out, n = {}, 0
    for id, name in pairs(type(t) == 'table' and t or {}) do
        id = tonumber(id)
        if id and id > 0 and n < 300 then out[id] = Q.CleanText(name, 80) or true; n = n + 1 end
    end
    return out
end

--- Règles complètes et sûres à partir d'une table quelconque.
function Q.CleanSettings(raw)
    raw = type(raw) == 'table' and raw or {}
    local out = {}
    for key, def in pairs(RULES) do out[key] = value(def, raw[key]) end
    if out.autoMax < out.autoMin then out.autoMax = out.autoMin end
    local groups = type(raw.buttons) == 'table' and raw.buttons or {}
    out.buttons = { default = buttons(groups.default) or Q.DefaultButtons() }
    for id in pairs(GROUP_LABEL) do
        if id ~= 'default' then out.buttons[id] = buttons(groups[id]) end
    end
    out.reasons = reasons(raw.reasons)
    out.ignore, out.always = idSet(raw.ignore), idSet(raw.always)
    return out
end
function Q.CleanMine(raw)
    raw = type(raw) == 'table' and raw or {}
    local out = {}
    for key, def in pairs(MINE) do out[key] = value(def, raw[key]) end
    out.passSlots = {}
    for id in pairs(type(raw.passSlots) == 'table' and raw.passSlots or {}) do
        if GROUP_LABEL[id] and id ~= 'default' then out.passSlots[id] = true end
    end
    out.detailZones = {} -- raids comptés dans le détail d'un joueur (vide : tous)
    for zone in pairs(type(raw.detailZones) == 'table' and raw.detailZones or {}) do
        zone = Q.CleanText(zone, 80)
        if zone and zone ~= '' then out.detailZones[zone] = true end
    end
    -- Tri et filtres du tableau du conseil (Q.Rows)
    local v, view = type(raw.view) == 'table' and raw.view or {}, { hide = {}, hideRank = {} }
    view.sort = type(v.sort) == 'string' and v.sort:match('^%l+$') or nil
    view.reverse, view.guildOnly = v.reverse == true or nil, v.guildOnly == true or nil
    for key in pairs(type(v.hide) == 'table' and v.hide or {}) do if type(key) == 'string' and #key < 12 then view.hide[key] = true end end
    for index in pairs(type(v.hideRank) == 'table' and v.hideRank or {}) do if tonumber(index) then view.hideRank[tonumber(index)] = true end end
    out.view = view
    out.points = type(raw.points) == 'table' and raw.points or {} -- place des fenêtres : [fenêtre] = { point, x, y }
    return out
end

function Q.CleanDB()
    local db = QuinteLootDB
    db.settings = Q.CleanSettings(db.settings)
    db.mine = Q.CleanMine(db.mine)
    db.council = Q.CleanCouncil(db.council)
    for _, key in ipairs({ 'profiles', 'history', 'later', 'trades' }) do if type(db[key]) ~= 'table' then db[key] = {} end end
end
function Q.Settings() return QuinteLootDB.settings end
function Q.Mine() return QuinteLootDB.mine end

--- Change une règle (valeur vérifiée) et prévient le raid si l'on dirige le butin.
function Q.SetRule(key, v)
    if not RULES[key] then return end
    Q.Settings()[key] = value(RULES[key], v)
    if key == 'autoMin' or key == 'autoMax' then
        local s = Q.Settings()
        if s.autoMax < s.autoMin then if key == 'autoMin' then s.autoMax = s.autoMin else s.autoMin = s.autoMax end end
    end
    Q.RulesChanged()
    return Q.Settings()[key]
end
function Q.SetMine(key, v)
    if not MINE[key] then return end
    Q.Mine()[key] = value(MINE[key], v)
    Q.Refresh('mine')
    return Q.Mine()[key]
end
function Q.RulesChanged()
    Q.Refresh('settings')
    if Q.QueueRules then Q.QueueRules() end
end

--- Ce que les joueurs doivent savoir des règles : part avec la séance et à l'arrivée d'un joueur.
local SENT = { 'outOfRaid', 'groupLoot', 'groupLootGuild', 'selfVote', 'multiVote', 'anonymous', 'leaderSees', 'hideVotes', 'observe', 'timed', 'timeout', 'share' }
function Q.Rules()
    local s, out = Q.Settings(), {}
    for _, key in ipairs(SENT) do out[key] = s[key] end
    out.buttons, out.reasons = Q.Copy(s.buttons), Q.Copy(s.reasons)
    return out
end
function Q.CleanRules(raw)
    local all, out = Q.CleanSettings(raw), {}
    for _, key in ipairs(SENT) do out[key] = all[key] end
    out.buttons, out.reasons = all.buttons, all.reasons
    return out
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Réponses : 'b1'…'b10' = boutons du groupe de l'objet ; les autres sont des états
-- ---------------------------------------------------------------------------------------------------------------------
Q.STATES = {
    none     = { text = 'Sans l’addon', color = '94a1b8', sort = 90, quiet = true },
    wait     = { text = 'Choisit…', color = 'd9b35c', sort = 80, quiet = true },
    offline  = { text = 'Déconnecté', color = '94a1b8', sort = 95, quiet = true },
    timeout  = { text = 'Temps écoulé', color = 'e5545c', sort = 85, quiet = true },
    off      = { text = 'A coupé Quinteloot', color = '94a1b8', sort = 91, quiet = true },
    outside  = { text = 'Hors du raid', color = '94a1b8', sort = 92, quiet = true },
    pass     = { text = 'Passe', color = '94a1b8', sort = 96 },
    autopass = { text = 'Passe automatique', color = '94a1b8', sort = 98 },
    removed  = { text = 'Retiré', color = 'e5545c', sort = 99, quiet = true },
}
function Q.ButtonsFor(rules, group) return (rules.buttons and (rules.buttons[group] or rules.buttons.default)) or Q.DefaultButtons() end
--- Texte, couleur et rang d'une réponse pour un objet (rang plus petit = plus intéressé).
function Q.Response(rules, group, id)
    local n = type(id) == 'string' and tonumber(id:match('^b(%d+)$'))
    if n then
        local b = Q.ButtonsFor(rules, group)[n]
        if b then return b.text, b.color, n, b end
        return 'Réponse ' .. n, '94a1b8', n
    end
    local state = Q.STATES[id] or Q.STATES.none
    return state.text, state.color, state.sort, state
end
function Q.IsAnswer(id) return id == 'pass' or id == 'autopass' or id == 'timeout' or (type(id) == 'string' and id:match('^b%d+$') ~= nil) end

-- ---------------------------------------------------------------------------------------------------------------------
-- Profils : copies nommées (règles et conseil)
-- ---------------------------------------------------------------------------------------------------------------------
function Q.SaveProfile(name)
    name = Q.CleanText(name, 40)
    if not name or name == '' then return false end
    if not QuinteLootDB.profiles[name] and Q.Count(QuinteLootDB.profiles) >= 20 then return false end
    QuinteLootDB.profiles[name] = { settings = Q.Copy(Q.Settings()), council = Q.Copy(QuinteLootDB.council) }
    Q.Refresh('settings')
    return true
end
function Q.LoadProfile(name)
    local p = QuinteLootDB.profiles[name]
    if type(p) ~= 'table' then return false end
    QuinteLootDB.settings, QuinteLootDB.council = Q.CleanSettings(Q.Copy(p.settings)), Q.CleanCouncil(Q.Copy(p.council))
    Q.RulesChanged()
    return true
end
function Q.DeleteProfile(name) QuinteLootDB.profiles[name] = nil; Q.Refresh('settings') end
function Q.ResetSettings()
    QuinteLootDB.settings = Q.CleanSettings(nil)
    Q.RulesChanged()
end
