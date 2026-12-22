local _, Q = ...
--[[
  La séance. Q.session (une à la fois), la même forme chez tout le monde :
    { id, ml, test, at, rules, council = { [clé] = { name, role } },
      items = { { l = lien, b = boss, o = apporté par, t = ramassé à, src = où il est (maître du butin seulement),
                  award = { w, r, x, at } | nil, later = true | nil } … },
      cand  = { [clé] = { name, key, class, rank, rankIndex, role, guild, online, ench, il,
                  i = { [objet] = { r = réponse, n = note, g = pièces portées, d = écart, roll } } } },
      votes = { [objet] = { n = { [clé] = nombre }, v = { [clé] = { noms } } | nil, w = { noms de ceux qui ont voté } } },
      ballots = { [objet] = { [clé du votant] = { [clé du candidat] = true } } }   (maître du butin seulement),
      mine  = { [objet] = { [clé du candidat] = true } }                            (mes votes),
      open  = { [objet] = { till, roll } }                                          (ce que je dois encore répondre) }
  Gardée dans QuinteLootDB.live : une séance survit à un /reload. Le maître du butin absent, les réponses attendent son
  retour (« back » les redemande) ; s'il a tout perdu (plantage du jeu), un membre du conseil lui rend sa copie.

  Messages du canal « qloot » (t) ; « ML » = seulement acceptés du maître du butin de la séance :
    hi, ver, verask, cfg (ML), start (ML), add (ML), end (ML), council (ML), state, late (ML), back (ML), nosession (ML)
    ack, resp, roll : réponses des joueurs · Votes.lua : vote, votes, set, rolls, ask, vreq, award, later, order · Trade.lua : gave
]]
local LIVE_HOURS = 4
local MAX_ITEMS = 60

local function pack(item) return { l = item.l, b = item.b, o = item.o, t = item.t, award = item.award, later = item.later } end
local function unpackItem(raw)
    if type(raw) ~= 'table' or not Q.ItemID(raw.l) or #tostring(raw.l) > 400 then return nil end
    local a = type(raw.award) == 'table' and Q.CleanText(raw.award.w, 60) and
        { w = Q.CleanText(raw.award.w, 60), r = raw.award.r, x = tonumber(raw.award.x), at = tonumber(raw.award.at) } or nil
    return { l = raw.l, b = Q.CleanText(raw.b, 80), o = Q.CleanText(raw.o, 60), t = tonumber(raw.t), award = a, later = raw.later == true or nil }
end
local function unpackCouncil(list)
    local out = {}
    for _, m in ipairs(type(list) == 'table' and list or {}) do
        local name = type(m) == 'table' and Q.CleanText(m.n, 60)
        if name and Q.CouncilRoleLabel(m.r) ~= '' then out[Q.Key(name)] = { name = name, role = m.r } end
    end
    return out
end
local function packCouncil(s)
    local out = {}
    for _, m in pairs(s.council) do out[#out + 1] = { n = m.name, r = m.role } end
    table.sort(out, function(a, b) return a.n < b.n end)
    return out
end

local function keep(s) Q.session = s; QuinteLootDB.live = s end
function Q.Changed() Q.Refresh('session') end

--- Fiche d'un joueur dans la séance, créée au besoin (joueur arrivé en cours de route, réponse par chuchotement).
function Q.Candidate(s, name, p)
    local key = Q.Key(name)
    local c = s.cand[key]
    if not c then
        c = { name = Quintessence.DisplayName(name), key = key, online = true, i = {} }
        s.cand[key] = c
    end
    if p then
        c.class, c.rank, c.rankIndex = p.class or c.class, p.rank or c.rank, p.rankIndex or c.rankIndex
        c.role, c.guild, c.online = p.role or c.role, p.guild, p.online ~= false
    end
    for i = 1, #s.items do c.i[i] = c.i[i] or { r = 'none' } end
    return c
end
local function fillGroup(s)
    for _, p in ipairs(Q.Group()) do Q.Candidate(s, p.name, p) end
end

--- Mon rôle dans la séance : 'lead', 'vote', 'observe' ou nil (simple joueur).
function Q.SessionRole(s, name)
    s = s or Q.session
    if not s then return nil end
    name = name or Q.Me()
    if Q.Same(s.ml, name) then return 'lead' end
    local m = s.council[Q.Key(name)]
    return (m and m.role) or (s.rules.observe and 'observe') or nil
end
function Q.IsMine(s) s = s or Q.session; return s ~= nil and Q.Same(s.ml, Q.Me()) end

--- Réponse à afficher : un joueur déconnecté qui n'a pas répondu est « Déconnecté ».
function Q.Shown(c, i)
    local e = c.i[i] or { r = 'none' }
    if (e.r == 'none' or e.r == 'wait') and c.online == false then return 'offline', e end
    return e.r, e
end
function Q.GroupOf(s, i) return Q.ButtonGroup(s.rules, s.items[i].l) end

-- ---------------------------------------------------------------------------------------------------------------------
-- Ouvrir, compléter, fermer (maître du butin)
-- ---------------------------------------------------------------------------------------------------------------------
--- Ouvre une séance, ou ajoute les objets à la séance en cours. list = { { link, boss, owner, at, src } … }.
function Q.StartSession(list, opts)
    opts = opts or {}
    if type(list) ~= 'table' or #list == 0 then return false, 'Aucun objet à distribuer.' end
    local running = Q.IsMine() and Q.session or nil
    if Q.session and not running then return false, 'Une séance de ' .. Q.Name(Q.session.ml) .. ' est déjà en cours.' end
    if running and #running.items + #list > MAX_ITEMS then return false, 'Pas plus de ' .. MAX_ITEMS .. ' objets par séance.' end
    if #list > MAX_ITEMS then return false, 'Pas plus de ' .. MAX_ITEMS .. ' objets par séance.' end
    if not opts.test then
        if not Q.InGroup() then return false, 'Il faut être en groupe. Seul, essaie /qloot test.' end
        if not Q.IsLootLeader() then return false, 'Seul celui qui dirige le butin ouvre une séance (maître du butin, sinon chef du groupe).' end
        if Q.InCombat() then return false, 'Attends la fin du combat.' end
    end
    for _, e in ipairs(list) do
        local info = Q.Item(e.link)
        if not info then return false, 'Objet illisible.' end
        if not info.known and not opts.force then return false, 'Le jeu charge encore ' .. info.name .. ', réessaie dans une seconde.' end
    end
    local items = {}
    for _, e in ipairs(list) do items[#items + 1] = { l = e.link, b = e.boss, o = e.owner, t = e.at or Q.Now() } end
    if running then
        local first = #running.items + 1
        Q.Send({ t = 'add', id = running.id, first = first, items = items }, '@group')
        for n, e in ipairs(list) do if running.items[first + n - 1] then running.items[first + n - 1].src = e.src end end
    else
        local council = {}
        for _, m in ipairs(opts.test and not Q.InGroup() and { { name = Q.Me(), role = 'lead' } } or Q.CouncilPresent(Q.Me())) do
            council[#council + 1] = { n = m.name, r = m.role }
        end
        Q.serial = (Q.serial or 0) + 1
        Q.Send({ t = 'start', ver = Q.version, id = Q.Now() .. '-' .. Q.serial .. '-' .. math.random(1, 9999), test = opts.test and true or nil,
            at = Q.Now(), rules = Q.Rules(), council = council, items = items }, '@group')
        if not Q.IsMine() then return false, 'La séance n’a pas pu s’ouvrir (voir /quinte erreurs).' end
        for n, e in ipairs(list) do Q.session.items[n].src = e.src end
        if #council == 1 and not opts.test then
            Q.Print('Tu es seul au conseil : choisis qui siège dans l’onglet Conseil.')
        end
    end
    if not opts.test then
        if Q.AnnounceItems then Q.Run('annonce des objets', Q.AnnounceItems, running and #running.items - #list + 1 or 1) end
    end
    if Q.Settings().autoRoll and Q.AddRolls then Q.AddRolls(running and #running.items - #list + 1 or 1) end
    Q.CheckSilent()
    return true
end

function Q.EndSession()
    local s = Q.session
    if not s then return end
    if Q.IsMine(s) then Q.Send({ t = 'end', id = s.id }, '@group') else Q.CloseLocal() end
end
--- Oublie la séance chez soi seulement.
function Q.CloseLocal(why)
    local s = Q.session
    keep(nil)
    Q.lastSession = s
    Q.Refresh('response')
    Q.Changed()
    if why then Q.Print(why) end
end

--- Joueurs sans l'addon : 12 s après l'ouverture, le maître du butin leur explique comment répondre par chuchotement.
function Q.CheckSilent()
    local s = Q.session
    if not s or s.test then return end
    Q.After(12, 'joueurs sans addon', function()
        if Q.session ~= s or not Q.IsMine(s) then return end
        local missing = {}
        for _, c in pairs(s.cand) do
            local none = c.online ~= false and #s.items > 0
            for i in ipairs(s.items) do if (c.i[i] or {}).r ~= 'none' then none = false end end
            if none and not c.told and not Q.Same(c.name, s.ml) then c.told = true; missing[#missing + 1] = c.name end
        end
        table.sort(missing)
        if #missing == 0 then return end
        Q.Print(Q.Plural(#missing, 'joueur n’a', 'joueurs n’ont') .. ' pas Quinteloot : ' .. Q.Safe(table.concat(missing, ', ')) .. '.')
        if Q.Settings().whispers and Q.WhisperHelp then for _, name in ipairs(missing) do Q.WhisperHelp(name) end end
    end)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Réception d'une séance
-- ---------------------------------------------------------------------------------------------------------------------
local function isAssist(name)
    local p = Q.FindInGroup(name)
    return p and ((Q.Ask(UnitIsGroupLeader, p.unit) or Q.Ask(UnitIsGroupAssistant, p.unit)) and true) or false
end
local function mayLead(sender, isLocal, test)
    if isLocal then return true end
    if test then return isAssist(sender) or Q.Same(sender, Q.LootLeader()) end
    return Q.Same(sender, Q.LootLeader())
end
local function fromLeader(d, sender)
    local s = Q.session
    return s and d.id == s.id and Q.Same(sender, s.ml) and s or nil
end
Q.FromLeader = fromLeader

local function build(d, sender)
    local s = { id = d.id, ml = sender, test = d.test == true or nil, at = tonumber(d.at) or Q.Now(), rules = Q.CleanRules(d.rules),
        council = unpackCouncil(d.council), items = {}, cand = {}, votes = {}, ballots = {}, mine = {}, open = {} }
    for n, raw in ipairs(type(d.items) == 'table' and d.items or {}) do
        local item = n <= MAX_ITEMS and unpackItem(raw)
        if not item then return nil end
        s.items[n] = item
    end
    return #s.items > 0 and s or nil
end

Q.handlers.start = function(d, sender, isLocal)
    if type(d.id) ~= 'string' or #d.id > 60 or not mayLead(sender, isLocal, d.test) then return end
    local s = build(d, sender)
    if not s then return end
    keep(s)
    fillGroup(s)
    Q.tab = 1
    Q.Open(1, #s.items)
    Q.Changed()
    if Q.OnSessionStart then Q.OnSessionStart(s) end
end
Q.handlers.add = function(d, sender)
    local s = fromLeader(d, sender)
    if not s or tonumber(d.first) ~= #s.items + 1 or type(d.items) ~= 'table' then
        -- (objets d'un ajout manqué : la séance complète est redemandée)
        if s then Q.Send({ t = 'hi', v = Q.version }, s.ml) end
        return
    end
    local first = #s.items + 1
    for _, raw in ipairs(d.items) do
        local item = #s.items < MAX_ITEMS and unpackItem(raw)
        if item then s.items[#s.items + 1] = item end
    end
    fillGroup(s)
    Q.Open(first, #s.items)
    Q.Changed()
end
Q.handlers['end'] = function(d, sender)
    local s = fromLeader(d, sender)
    if not s then return end
    Q.CloseLocal(s.test and 'Séance de test terminée.' or 'Séance de butin terminée.')
end
Q.handlers.council = function(d, sender)
    local s = fromLeader(d, sender)
    if not s then return end
    s.council = unpackCouncil(d.council)
    Q.Changed()
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Mes réponses
-- ---------------------------------------------------------------------------------------------------------------------
--- Accusé de réception des objets from…to : ma fiche, ce que je porte, les objets que je passe tout seul.
function Q.Open(from, to)
    local s = Q.session
    if not s then return end
    local mine = Q.Mine()
    if not mine.enabled then return Q.Send({ t = 'ack', id = s.id, off = true }, '@group') end
    local waiting, done = to - from + 1, false
    local function ready()
        if done or Q.session ~= s then return end
        done = true
        Q.SendAck(from, to, true)
    end
    for i = from, to do
        Q.WaitItem(s.items[i].l, function() waiting = waiting - 1; if waiting == 0 then ready() end end)
    end
end
local function outside(s)
    if not s.rules.outOfRaid or s.test or (tonumber(Q.Ask(GetNumGroupMembers)) or 0) < 8 then return false end
    return Q.Ask(IsInInstance) == false
end
function Q.SendAck(from, to, opening)
    local s = Q.session
    if not s then return end
    local mine, me = Q.Mine(), Q.FindInGroup(Q.Me()) or {}
    local gear, passed, reasons, isOut = {}, {}, {}, outside(s)
    local start = Q.Clock()
    for i = from, to do
        local item = s.items[i]
        if mine.sendGear then
            local worn, diff = Q.WornFor(item.l)
            gear[i] = { g = #worn > 0 and worn or nil, d = diff }
        else gear[i] = {} end
        if opening and not item.award then
            local why = not isOut and Q.ShouldPass(item.l)
            if isOut then passed[i] = 'outside'
            elseif why then
                passed[i] = 'autopass'
                if not mine.quietPass then reasons[#reasons + 1] = Q.ChatLink(item.l) .. ' (' .. why .. ')' end
            else
                s.open[i] = { till = s.rules.timed and start + s.rules.timeout or nil }
            end
        end
    end
    Q.Send({ t = 'ack', ver = Q.version, id = s.id, g = gear, a = next(passed) and passed or nil,
        p = { c = me.class or select(2, Q.Ask(UnitClass, 'player')), k = me.rank, ki = me.rankIndex, ro = me.role, e = Q.EnchantingSkill(), il = Q.WornLevel() } }, '@group')
    for _, text in ipairs(reasons) do Q.Print('Passe automatique : ' .. text) end
    if opening then
        if s.rules.timed then Q.After(s.rules.timeout + 0.2, 'temps écoulé', function() Q.Expire(s) end) end
        Q.Refresh('response')
    end
end
--- Temps écoulé : ce qui attend encore ma réponse part en « Temps écoulé ».
function Q.Expire(s)
    if Q.session ~= s then return end
    local late, rolls = {}, {}
    for i, o in pairs(s.open) do
        if o.till and Q.Clock() >= o.till then
            if o.roll then rolls[#rolls + 1] = i else late[#late + 1] = i end
        end
    end
    if #late > 0 then Q.Respond(late, 'timeout') end
    if #rolls > 0 then Q.SendRoll(rolls, 0) end
end
--- Répond pour un ou plusieurs objets. Rend false, 'note' si le bouton exige une note.
function Q.Respond(list, r, note)
    local s = Q.session
    if not s or not Q.IsAnswer(r) or #list == 0 then return false end
    note = Q.CleanText(note, 120)
    if note == '' then note = nil end
    local _, _, _, button = Q.Response(s.rules, Q.GroupOf(s, list[1]), r)
    if r:match('^b%d') and button and button.note and not note then return false, 'note' end
    table.sort(list)
    for _, i in ipairs(list) do s.open[i] = nil end
    Q.Send({ t = 'resp', id = s.id, i = list, r = r, n = note }, '@group')
    if Q.Mine().printResponse and r ~= 'timeout' then
        for _, i in ipairs(list) do Q.Print(Q.ChatLink(s.items[i].l) .. ' : ' .. (Q.Response(s.rules, Q.GroupOf(s, i), r))) end
    end
    Q.Refresh('response')
    return true
end

Q.handlers.ack = function(d, sender)
    local s = Q.session
    if not s or d.id ~= s.id then return end
    local c = Q.Candidate(s, sender)
    c.online = true
    if d.off then
        for i in ipairs(s.items) do if c.i[i].r == 'none' then c.i[i].r = 'off' end end
        return Q.Changed()
    end
    local p = type(d.p) == 'table' and d.p or {}
    if type(p.c) == 'string' and #p.c < 20 then c.class = p.c end
    c.rank, c.rankIndex = Q.CleanText(p.k, 40) or c.rank, tonumber(p.ki) or c.rankIndex
    if Q.RoleLabel(p.ro) ~= '' then c.role = p.ro end
    c.ench, c.il = tonumber(p.e), tonumber(p.il)
    for i, g in pairs(type(d.g) == 'table' and d.g or {}) do
        local e = type(g) == 'table' and c.i[i]
        if e then
            e.g = nil
            for _, w in ipairs(type(g.g) == 'table' and g.g or {}) do
                if type(w) == 'table' and type(w.s) == 'string' and #w.s < 200 and Q.ItemString(w.s) and #(e.g or {}) < 2 then
                    e.g = e.g or {}
                    e.g[#e.g + 1] = { s = Q.ItemString(w.s), l = tonumber(w.l) }
                end
            end
            e.d = tonumber(g.d)
            if e.r == 'none' or e.r == 'off' then e.r = 'wait' end
            local auto = type(d.a) == 'table' and d.a[i]
            if (auto == 'autopass' or auto == 'outside') and e.r == 'wait' then e.r = auto end
        end
    end
    Q.Changed()
end
Q.handlers.resp = function(d, sender)
    local s = Q.session
    if not s or d.id ~= s.id or not Q.IsAnswer(d.r) or type(d.i) ~= 'table' then return end
    local c = Q.Candidate(s, sender)
    c.online = true
    for _, i in ipairs(d.i) do
        local e = c.i[i]
        if e then e.r, e.n = d.r, Q.CleanText(d.n, 120) end
    end
    Q.Changed()
    if Q.OnAnswer then Q.OnAnswer(s) end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Arrivées, retours et règles du maître du butin
-- ---------------------------------------------------------------------------------------------------------------------
--- Copie de la séance pour quelqu'un qui arrive : tout pour le conseil, sa seule fiche pour un joueur.
function Q.Snapshot(s, name)
    local full = Q.SessionRole(s, name) ~= nil
    local out = { id = s.id, ml = s.ml, test = s.test, at = s.at, rules = s.rules, council = packCouncil(s), items = {}, cand = {} }
    for i, item in ipairs(s.items) do out.items[i] = pack(item) end
    for key, c in pairs(s.cand) do
        if full or key == Q.Key(name) then
            out.cand[#out.cand + 1] = { n = c.name, c = c.class, k = c.rank, ki = c.rankIndex, ro = c.role, g = c.guild, o = c.online, e = c.ench, il = c.il, i = c.i }
        end
    end
    if full then
        out.votes = {}
        for i, v in pairs(s.votes) do out.votes[i] = { n = v.n, v = not s.rules.anonymous and v.v or nil, w = v.w } end
    end
    return out
end
--- État de chaque case de la séance en texte court, pour voir ce qui a changé pendant l'envoi d'une copie.
local function marks(s, full)
    local out = { items = {}, cand = {}, votes = {} }
    for i, item in ipairs(s.items) do
        local w = item.award
        out.items[i] = w and table.concat({ w.w, tostring(w.r), tostring(w.x) }, '\1') or tostring(item.later)
        local v = full and s.votes[i]
        if v then
            local list = {}
            for key, n in pairs(v.n) do list[#list + 1] = key .. n end
            table.sort(list)
            out.votes[i] = table.concat(list, '\1') .. '\2' .. #v.w
        end
    end
    for key, c in pairs(full and s.cand or {}) do
        out.cand[key] = {}
        for i, e in pairs(c.i) do out.cand[key][i] = table.concat({ e.r, e.n or '', tostring(e.roll), tostring(e.d) }, '\1') end
    end
    return out
end
--- Envoie la copie, puis 6 s après ce qui a changé pendant qu'elle voyageait (réponse, vote ou attribution que la copie,
--- plus ancienne, aurait effacée chez celui qui revient).
local function sendState(s, name)
    local full = Q.SessionRole(s, name) ~= nil
    local before = marks(s, full)
    Q.Send({ t = 'state', s = Q.Snapshot(s, name) }, name)
    Q.After(6, 'rattrapage', function()
        if Q.session ~= s then return end
        local now, any = marks(s, full), false
        if #now.items ~= #before.items then return Q.Send({ t = 'state', s = Q.Snapshot(s, name) }, name) end
        local d = { t = 'late', id = s.id, items = {}, cand = {}, votes = {} }
        for i, mark in pairs(now.items) do if mark ~= before.items[i] then d.items[i], any = pack(s.items[i]), true end end
        for i, mark in pairs(now.votes) do
            if mark ~= before.votes[i] then local v = s.votes[i]; d.votes[i], any = { n = v.n, v = not s.rules.anonymous and v.v or nil, w = v.w }, true end
        end
        for key, list in pairs(now.cand) do
            for i, mark in pairs(list) do
                if mark ~= (before.cand[key] or {})[i] then
                    d.cand[key] = d.cand[key] or { n = s.cand[key].name, i = {} }
                    d.cand[key].i[i], any = s.cand[key].i[i], true
                end
            end
        end
        if any then Q.Send(d, name) end
    end)
end
local function readEntry(e)
    if type(e) ~= 'table' or not (Q.IsAnswer(e.r) or Q.STATES[e.r]) then return nil end
    return { r = e.r, n = Q.CleanText(e.n, 120), g = type(e.g) == 'table' and e.g or nil, d = tonumber(e.d), roll = tonumber(e.roll) }
end
local function readVotes(v)
    if type(v) ~= 'table' then return nil end
    return { n = type(v.n) == 'table' and v.n or {}, v = type(v.v) == 'table' and v.v or nil, w = type(v.w) == 'table' and v.w or {} }
end
Q.handlers.late = function(d, sender)
    local s = Q.FromLeader(d, sender)
    if not s or Q.IsMine(s) then return end
    for i, raw in pairs(type(d.items) == 'table' and d.items or {}) do
        local item, new = s.items[i], unpackItem(raw)
        if item and new then
            local known = item.award
            item.award, item.later = new.award, new.later
            if new.award and not known and not s.test and item.o and Q.Same(item.o, Q.Me()) and Q.FindInBags(item.l) then Q.HolderTrade(s, i, item.o) end
            if new.award or new.later then s.open[i] = nil end
        end
    end
    for _, raw in pairs(type(d.cand) == 'table' and d.cand or {}) do
        local name = type(raw) == 'table' and Q.CleanText(raw.n, 60)
        if name and name ~= '' then
            local c = Q.Candidate(s, name)
            for i, e in pairs(type(raw.i) == 'table' and raw.i or {}) do if c.i[i] then c.i[i] = readEntry(e) or c.i[i] end end
        end
    end
    for i, v in pairs(type(d.votes) == 'table' and d.votes or {}) do if s.items[i] then s.votes[i] = readVotes(v) or s.votes[i] end end
    Q.Refresh('response')
    Q.Changed()
end
local function readSnapshot(d, ml)
    local s = build({ id = d.id, test = d.test, at = d.at, rules = d.rules, council = d.council, items = d.items }, ml)
    if not s then return nil end
    for _, raw in ipairs(type(d.cand) == 'table' and d.cand or {}) do
        local name = type(raw) == 'table' and Q.CleanText(raw.n, 60)
        if name and name ~= '' then
            local c = Q.Candidate(s, name, { class = raw.c, rank = raw.k, rankIndex = tonumber(raw.ki), role = raw.ro, guild = raw.g, online = raw.o })
            c.ench, c.il = tonumber(raw.e), tonumber(raw.il)
            for i, e in pairs(type(raw.i) == 'table' and raw.i or {}) do
                if c.i[i] then c.i[i] = readEntry(e) or c.i[i] end
            end
        end
    end
    for i, v in pairs(type(d.votes) == 'table' and d.votes or {}) do
        if s.items[i] then s.votes[i] = readVotes(v) end
    end
    return s
end
--- Reprend une copie de séance : mes réponses déjà données restent, le reste m'est redemandé.
local function adopt(s, old)
    if old and old.id == s.id then s.mine = old.mine or {} end
    keep(s)
    fillGroup(s)
    Q.MissedTrades(s, old)
    local me = s.cand[Q.Key(Q.Me())]
    local todo = {}
    for i, item in ipairs(s.items) do
        local r = me and me.i[i] and me.i[i].r
        local answered = old and old.id == s.id and old.cand[Q.Key(Q.Me())] and (old.cand[Q.Key(Q.Me())].i[i] or {}).r
        if not item.award and not (r and Q.IsAnswer(r)) then
            if answered and Q.IsAnswer(answered) then
                Q.Send({ t = 'resp', id = s.id, i = { i }, r = answered, n = old.cand[Q.Key(Q.Me())].i[i].n }, '@group')
            else todo[#todo + 1] = i end
        end
    end
    if #todo > 0 then
        for i in ipairs(s.items) do s.open[i] = nil end
        local want = {}
        for _, i in ipairs(todo) do want[i] = true end
        Q.WaitItem(s.items[todo[1]].l, function()
            if Q.session ~= s then return end
            Q.SendAck(1, #s.items, false)
            for i in pairs(want) do
                if not Q.ShouldPass(s.items[i].l) then s.open[i] = { till = s.rules.timed and Q.Clock() + s.rules.timeout or nil }
                else Q.Respond({ i }, 'autopass') end
            end
            if s.rules.timed then Q.After(s.rules.timeout + 0.2, 'temps écoulé', function() Q.Expire(s) end) end
            Q.Refresh('response')
        end)
    end
    Q.tab = Q.tab and s.items[Q.tab] and Q.tab or 1
    Q.Refresh('response')
    Q.Changed()
end

Q.handlers.hi = function(d, sender, isLocal)
    if isLocal then return end
    Q.SeenAddon(sender, d.v, d.on ~= false)
    Q.Refresh('versions')
    local s = Q.session
    if Q.IsLootLeader() and Q.active then Q.Send({ t = 'cfg', rules = Q.Rules(), council = Q.PackPresent() }, sender) end
    if s and Q.IsMine(s) then
        local p = Q.FindInGroup(sender)
        if p then Q.Candidate(s, sender, p) end
        sendState(s, sender)
    elseif s and Q.Same(s.ml, sender) and d.lost and Q.SessionRole(s) and not s.test then
        -- Le maître du butin a perdu sa séance (plantage) : un membre du conseil la lui rend, le premier qui répond suffit
        Q.After(0.5 + math.random() * 2, 'copie de séance', function()
            if Q.session == s then Q.Send({ t = 'state', s = Q.Snapshot(s, sender), back = true }, sender) end
        end)
    elseif not s and d.has and Q.IsLootLeader() then
        Q.Send({ t = 'nosession', id = d.has }, sender)
    end
end
Q.handlers.state = function(d, sender, isLocal)
    if isLocal or type(d.s) ~= 'table' or type(d.s.id) ~= 'string' then return end
    if d.back then
        if Q.session or not Q.Same(d.s.ml, Q.Me()) or not Q.IsLootLeader() then return end
        local p = Q.FindInGroup(sender)
        if not p or not Q.CouncilRoleFor(p) then return end
        local s = readSnapshot(d.s, Q.Me())
        if not s then return end
        -- Bulletins refaits d'après les noms des votants, quand le vote n'est pas anonyme
        for i, v in pairs(s.votes) do
            for cand, voters in pairs(v.v or {}) do
                for _, voter in ipairs(type(voters) == 'table' and voters or {}) do
                    s.ballots[i] = s.ballots[i] or {}
                    local k = Q.Key(voter)
                    s.ballots[i][k] = s.ballots[i][k] or { name = voter, on = {} }
                    s.ballots[i][k].on[cand] = true
                end
            end
        end
        adopt(s)
        Q.active = true
        Q.Print('Séance retrouvée grâce à ' .. Q.Name(sender) .. '.')
        return Q.Send({ t = 'back', id = s.id }, '@group')
    end
    local old = Q.session
    if old and Q.IsMine(old) then return end
    if not mayLead(sender, false, d.s.test) or not Q.Same(d.s.ml, sender) then return end
    local s = readSnapshot(d.s, sender)
    if s then adopt(s, old) end
end
Q.handlers.nosession = function(d, sender)
    if Q.session and Q.session.id == d.id and Q.Same(sender, Q.session.ml) then Q.CloseLocal() end
end
--- Le maître du butin est revenu : chacun lui redonne ce qu'il a pu manquer.
Q.handlers.back = function(d, sender, isLocal)
    if isLocal then return end
    local s = Q.session
    if not s or s.id ~= d.id then return Q.Send({ t = 'hi', v = Q.version }, sender) end
    if not Q.Same(sender, s.ml) then return end
    Q.After(math.random() * 3, 'réponses redonnées', function()
        if Q.session ~= s then return end
        Q.SendAck(1, #s.items, false)
        local me = s.cand[Q.Key(Q.Me())]
        local groups = {}
        for i in ipairs(s.items) do
            local e = me and me.i[i]
            if e and Q.IsAnswer(e.r) then
                local k = e.r .. '\1' .. (e.n or '')
                groups[k] = groups[k] or { r = e.r, n = e.n, i = {} }
                table.insert(groups[k].i, i)
            end
        end
        -- (à tout le groupe : un membre du conseil déconnecté en même temps que lui les a manquées aussi)
        for _, g in pairs(groups) do Q.Send({ t = 'resp', id = s.id, i = g.i, r = g.r, n = g.n }, '@group') end
        for i, votes in pairs(s.mine) do
            for cand, on in pairs(votes) do if on and s.cand[cand] then Q.Send({ t = 'vote', id = s.id, i = i, c = s.cand[cand].name, on = true }, s.ml) end end
        end
    end)
end

function Q.PackPresent()
    local out = {}
    for _, m in ipairs(Q.CouncilPresent(Q.Me())) do out[#out + 1] = { n = m.name, r = m.role } end
    return out
end
--- Règles et conseil envoyés au raid, regroupés sur 2 s (un curseur déplacé ne fait qu'un message).
function Q.QueueRules()
    if not (Q.ready and Q.active) or Q.rulesQueued then return end
    Q.rulesQueued = true
    Q.After(2, 'règles', function()
        Q.rulesQueued = nil
        if not (Q.active and Q.IsLootLeader()) then return end
        local council = Q.PackPresent()
        Q.Send({ t = 'cfg', rules = Q.Rules(), council = council }, '@group')
        local s = Q.session
        if s and Q.IsMine(s) and not s.test then Q.Send({ t = 'council', id = s.id, council = council }, '@group') end
    end)
end
Q.handlers.cfg = function(d, sender, isLocal)
    if not isLocal and not Q.Same(sender, Q.LootLeader()) then return end
    Q.remote = { ml = sender, rules = Q.CleanRules(d.rules), council = unpackCouncil(d.council) }
    Q.Refresh('council')
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Diriger ou non le butin de ce groupe
-- ---------------------------------------------------------------------------------------------------------------------
function Q.Activate(on)
    Q.active, Q.declined = on and true or false, not on
    if on then
        Q.QueueRules()
        Q.Print('Quinteloot dirige le butin de ce groupe. Page : /qloot.')
        Q.ScanCorpse() -- un cadavre peut être déjà ouvert
    end
    Q.Refresh('session')
end
function Q.CheckRole()
    if not Q.InGroup() then
        Q.active, Q.declined, Q.asked, Q.remote = false, false, nil, nil
        Q.addons = {}
        if Q.session and not Q.session.test then Q.CloseLocal() end
        return Q.Refresh('session')
    end
    if not (Q.IsLootLeader() and (Q.InRaid() or not Q.Settings().onlyRaid) and Q.Mine().enabled) then
        if Q.active then Q.active = false; Q.Refresh('session') end
        Q.asked = nil
        return
    end
    if Q.active or Q.declined or Q.asked then return end
    local usage = Q.Settings().usage
    if usage == 'always' then Q.Activate(true)
    elseif usage == 'ask' then
        Q.asked = true
        if Q.AskActivate then Q.AskActivate() end
    end
end
function Q.SetMasterLoot()
    local set = C_PartyInfo and C_PartyInfo.SetLootMethod
    if type(set) ~= 'function' then return false end
    local code = Enum and Enum.LootMethod and Enum.LootMethod.Masterlooter or 2
    local ok = pcall(set, code, Q.Me())
    if ok and Q.Settings().minQuality and C_PartyInfo.SetLootThreshold then
        Q.After(1, 'seuil du butin', function() pcall(C_PartyInfo.SetLootThreshold, Q.Settings().minQuality) end)
    end
    return ok
end

local known = 0
Q.On('GROUP_ROSTER_UPDATE', function()
    local n = Q.InGroup() and (tonumber(Q.Ask(GetNumGroupMembers)) or 0) or 0
    if n > 0 and known == 0 then Q.After(1.5, 'bonjour', Q.Hello) end
    known = n
    if Q.rosterQueued then return end
    Q.rosterQueued = true
    Q.After(1, 'groupe', function()
        Q.rosterQueued = nil
        Q.CheckRole()
        local s = Q.session
        if s and not s.sim then
            local here = {}
            for _, p in ipairs(Q.Group()) do here[p.key] = true; Q.Candidate(s, p.name, p) end
            for key, c in pairs(s.cand) do if not here[key] then c.online = false end end
            if Q.IsMine(s) and not s.test then Q.QueueRules() end
        end
        Q.Changed()
        Q.Refresh('council')
    end)
end)
Q.On('PARTY_LOOT_METHOD_CHANGED', function() Q.After(0.5, 'mode de butin', Q.CheckRole) end)
Q.On('PARTY_LEADER_CHANGED', function() Q.After(0.5, 'chef du groupe', Q.CheckRole) end)

function Q.Hello()
    if not Q.InGroup() then return end
    known = tonumber(Q.Ask(GetNumGroupMembers)) or 0
    Q.Send({ t = 'hi', v = Q.version, on = Q.Mine().enabled, has = Q.session and Q.session.id or nil,
        lost = (not Q.session and Q.IsLootLeader()) or nil }, '@group')
end
--- Retour après un /reload ou une déconnexion : la séance gardée est reprise si elle est encore de ce groupe.
function Q.Resume(tries)
    local live = QuinteLootDB.live
    local fresh = type(live) == 'table' and type(live.items) == 'table' and type(live.cand) == 'table' and type(live.rules) == 'table'
        and Q.Now() - (tonumber(live.at) or 0) < LIVE_HOURS * 3600 and not live.test
    if not Q.InGroup() then
        if fresh and (tries or 0) < 5 then return Q.After(3, 'reprise', function() Q.Resume((tries or 0) + 1) end) end
        QuinteLootDB.live = nil
        return
    end
    if not fresh then QuinteLootDB.live = nil; live = nil end
    if live and not Q.session then
        live.rules = Q.CleanRules(live.rules)
        for _, k in ipairs({ 'council', 'votes', 'ballots', 'mine', 'open' }) do if type(live[k]) ~= 'table' then live[k] = {} end end
        for i, o in pairs(live.open) do live.open[i] = { roll = o.roll, till = live.rules.timed and Q.Clock() + live.rules.timeout or nil } end
        for _, item in ipairs(live.items) do item.busy = nil end
        keep(live)
        Q.tab = 1
        if Q.IsMine(live) then
            if Q.IsLootLeader() then
                Q.active = true
                Q.Print('Séance de butin reprise.')
                Q.Send({ t = 'back', id = live.id }, '@group')
            else Q.CloseLocal() end
        end
        if live.rules.timed then Q.After(live.rules.timeout + 0.2, 'temps écoulé', function() Q.Expire(live) end) end
        Q.Refresh('response')
        Q.Changed()
    end
    Q.CheckRole()
    Q.Hello()
end
Q.On('PLAYER_LOGIN', function() Q.After(3, 'reprise', Q.Resume) end)
