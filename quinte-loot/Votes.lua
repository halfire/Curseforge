local _, Q = ...
--[[
  Votes, jets et attribution.
  Un membre du conseil chuchote son vote au maître du butin ; celui-ci vérifie qui vote et les règles (vote pour soi,
  plusieurs votes), puis diffuse le compte. En vote anonyme les noms ne partent pas : lui seul les a.
  Un adjoint envoie un « ordre » que le client du maître du butin exécute s'il est permis : une seule source de vérité.
]]

-- ---------------------------------------------------------------------------------------------------------------------
-- Votes
-- ---------------------------------------------------------------------------------------------------------------------
function Q.MyVote(s, i, key) return s.mine[i] and s.mine[i][key] == true or false end
--- Puis-je voter pour ce candidat ? Rend false et la raison sinon.
function Q.CanVote(s, i, key)
    local role = Q.SessionRole(s)
    if role ~= 'vote' and role ~= 'lead' then return false, 'Tu ne votes pas dans cette séance.' end
    if not s.items[i] or s.items[i].award then return false, 'Objet déjà attribué.' end
    if not s.rules.selfVote and key == Q.Key(Q.Me()) then return false, 'Le vote pour soi est coupé.' end
    return true
end
function Q.Vote(i, name, on)
    local s = Q.session
    if not s then return false end
    local key = Q.Key(name)
    local ok, why = Q.CanVote(s, i, key)
    if not ok then return false, why end
    if on == nil then on = not Q.MyVote(s, i, key) end
    if on and not s.rules.multiVote then s.mine[i] = {} end
    s.mine[i] = s.mine[i] or {}
    s.mine[i][key] = on or nil
    Q.Send({ t = 'vote', id = s.id, i = i, c = name, on = on and true or false }, s.ml)
    Q.Changed()
    return true
end
local function tally(s, i)
    local n, v, w = {}, {}, {}
    for _, b in pairs(s.ballots[i] or {}) do
        local any = false
        for cand in pairs(b.on) do
            n[cand] = (n[cand] or 0) + 1
            v[cand] = v[cand] or {}
            table.insert(v[cand], b.name)
            any = true
        end
        if any then w[#w + 1] = b.name end
    end
    for _, names in pairs(v) do table.sort(names) end
    table.sort(w)
    return n, v, w
end
function Q.SendVotes(s, i)
    local n, v, w = tally(s, i)
    Q.Send({ t = 'votes', id = s.id, i = i, n = n, v = not s.rules.anonymous and v or nil, w = w }, '@group')
    -- Vote anonyme : le maître du butin garde les noms pour lui, s'il a choisi de les voir
    if s.rules.anonymous and s.rules.leaderSees and s.votes[i] then s.votes[i].v = v; Q.Changed() end
end
Q.handlers.vote = function(d, sender)
    local s = Q.session
    if not s or d.id ~= s.id or not Q.IsMine(s) then return end
    local i, name = tonumber(d.i), Q.CleanText(d.c, 60)
    local item, key = s.items[i or 0], name and Q.Key(name)
    local role = Q.SessionRole(s, sender)
    if not item or item.award or not key or not s.cand[key] or (role ~= 'vote' and role ~= 'lead') then return end
    if d.on and not s.rules.selfVote and Q.Same(name, sender) then return end
    s.ballots[i] = s.ballots[i] or {}
    local voter = Q.Key(sender)
    local b = s.ballots[i][voter] or { name = Quintessence.DisplayName(sender), on = {} }
    if d.on and not s.rules.multiVote then b.on = {} end
    b.on[key] = d.on and true or nil
    s.ballots[i][voter] = b
    Q.SendVotes(s, i)
end
Q.handlers.votes = function(d, sender)
    local s = Q.FromLeader(d, sender)
    if not s or not s.items[d.i or 0] or type(d.n) ~= 'table' then return end
    s.votes[d.i] = { n = d.n, v = type(d.v) == 'table' and d.v or nil, w = type(d.w) == 'table' and d.w or {} }
    Q.Changed()
end
function Q.VoteCount(s, i, key) return s.votes[i] and tonumber(s.votes[i].n[key]) or 0 end
--- Les comptes sont-ils visibles ? (règle « votes cachés tant qu'on n'a pas voté »)
function Q.VotesVisible(s, i)
    if not s.rules.hideVotes or s.items[i].award or Q.SessionRole(s) == 'observe' then return true end
    return next(s.mine[i] or {}) ~= nil
end
--- Qui a voté, qui manque : deux listes de noms (membres du conseil qui votent).
function Q.Voters(s, i)
    local voted, missing, has = {}, {}, {}
    for _, name in ipairs(s.votes[i] and s.votes[i].w or {}) do has[Q.Key(name)] = true end
    for key, m in pairs(s.council) do
        if m.role ~= 'observe' then table.insert(has[key] and voted or missing, m.name) end
    end
    table.sort(voted); table.sort(missing)
    return voted, missing
end
--- Réponses reçues : nombre de joueurs qui ont répondu, total, noms de ceux qui choisissent encore.
function Q.AnswerCount(s, i)
    local done, total, waiting = 0, 0, {}
    for _, c in pairs(s.cand) do
        local r = Q.Shown(c, i)
        total = total + 1
        if Q.IsAnswer(r) or r == 'removed' or r == 'outside' then done = done + 1
        elseif r == 'wait' then waiting[#waiting + 1] = c.name end
    end
    table.sort(waiting)
    return done, total, waiting
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Tableau du conseil : tri et filtres
-- ---------------------------------------------------------------------------------------------------------------------
local CLASS_ORDER = { WARRIOR = 1, PALADIN = 2, HUNTER = 3, ROGUE = 4, PRIEST = 5, SHAMAN = 6, MAGE = 7, WARLOCK = 8, DRUID = 9 }
local function sortValue(s, i, row, column)
    local c, e = row.c, row.e
    if column == 'name' then return c.name:lower(), true
    elseif column == 'class' then return CLASS_ORDER[c.class] or 10, true
    elseif column == 'rank' then return c.rankIndex or 99, true
    elseif column == 'role' then return c.role or 'z', true
    elseif column == 'il' then return c.il or -1
    elseif column == 'diff' then return e.d or -999
    elseif column == 'votes' then return Q.VotesVisible(s, i) and Q.VoteCount(s, i, c.key) or 0
    elseif column == 'roll' then return e.roll or -1 end
    return row.sort, true
end
--- Lignes à afficher : { { c = candidat, e = sa réponse, r = état affiché, sort } … }.
--- view = { sort, reverse, hide = { pass, autopass, quiet, unusable, b1… }, hideRank = { [index] }, guildOnly }
function Q.Rows(s, i, view)
    view = view or {}
    local hide, rows = view.hide or {}, {}
    local group, item = Q.GroupOf(s, i), s.items[i]
    for _, c in pairs(s.cand) do
        local r, e = Q.Shown(c, i)
        local _, _, sort, def = Q.Response(s.rules, group, r)
        local skip = hide[r] or (def and def.quiet and hide.quiet) or (view.guildOnly and c.guild == false)
            or (view.hideRank and c.rankIndex and view.hideRank[c.rankIndex]) or (hide.unusable and Q.ClassCanUse(item.l, c.class) == false)
        if item.award and Q.Same(item.award.w, c.name) then skip = false end
        if not skip then rows[#rows + 1] = { c = c, e = e, r = r, sort = sort } end
    end
    local column = view.sort or 'answer'
    table.sort(rows, function(a, b)
        local x, ascending = sortValue(s, i, a, column)
        local y = sortValue(s, i, b, column)
        if x ~= y then
            local first = ascending and x < y or not ascending and x > y
            if view.reverse then return not first end
            return first
        end
        -- Égalité : réponse, votes, jet, puis nom, pour un ordre qui ne bouge pas
        if a.sort ~= b.sort then return a.sort < b.sort end
        local va, vb = sortValue(s, i, a, 'votes'), sortValue(s, i, b, 'votes')
        if va ~= vb then return va > vb end
        if (a.e.roll or -1) ~= (b.e.roll or -1) then return (a.e.roll or -1) > (b.e.roll or -1) end
        return a.c.name < b.c.name
    end)
    return rows
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Ordres : attribuer, remettre à plus tard, changer une réponse, redemander, jets, demande de vote, fin
-- ---------------------------------------------------------------------------------------------------------------------
function Q.CanLead(s) return Q.SessionRole(s) == 'lead' end
--- Lance un ordre { k = nom, … } : tout de suite chez le maître du butin, envoyé à lui chez un adjoint.
function Q.Order(order)
    local s = Q.session
    if not s or not Q.CanLead(s) then return false, 'Réservé au maître du butin et à ses adjoints.' end
    if Q.IsMine(s) then return Q.Execute(order, Q.Me()) end
    order.t, order.id = 'order', s.id
    Q.Send(order, s.ml)
    return true
end
Q.handlers.order = function(d, sender)
    local s = Q.session
    if not s or d.id ~= s.id or not Q.IsMine(s) or Q.SessionRole(s, sender) ~= 'lead' then return end
    local ok, why = Q.Execute(d, sender)
    if ok then Q.Print('Demandé par ' .. Q.Name(sender) .. '.')
    elseif why then Q.Print('Demande de ' .. Q.Name(sender) .. ' refusée : ' .. why) end
end
local EXEC = {}
function Q.Execute(o, by)
    local s = Q.session
    local fn = EXEC[o.k]
    if not s or not fn then return false end
    if o.i ~= nil and type(o.i) ~= 'table' and not s.items[o.i] then return false, 'Objet inconnu.' end
    return fn(s, o, by)
end
function EXEC.award(s, o)
    local name = Q.CleanText(o.c, 60)
    if not name or not s.cand[Q.Key(name)] then return false, 'Joueur inconnu.' end
    return Q.Award(o.i, s.cand[Q.Key(name)].name, { reason = tonumber(o.x), force = o.force == true })
end
function EXEC.later(s, o) return Q.AwardLater(o.i) end
function EXEC.set(s, o)
    local name = Q.CleanText(o.c, 60)
    if not name or not s.cand[Q.Key(name)] or not (Q.IsAnswer(o.r) or o.r == 'removed' or o.r == 'wait') then return false end
    Q.Send({ t = 'set', id = s.id, i = o.i, c = name, r = o.r }, '@group')
    return true
end
--- Redemander une réponse ou un jet : o.i = objet ou liste, o.to = noms (tous si absent), o.roll.
function EXEC.ask(s, o)
    local items = {}
    for _, i in ipairs(type(o.i) == 'table' and o.i or { o.i }) do
        if s.items[i] and not s.items[i].award then items[#items + 1] = i end
    end
    if #items == 0 then return false, 'Objet déjà attribué.' end
    Q.Send({ t = 'ask', id = s.id, i = items, to = type(o.to) == 'table' and o.to or nil, roll = o.roll and true or nil }, '@group')
    return true
end
function EXEC.vreq(s, o)
    Q.Send({ t = 'vreq', id = s.id, i = o.i, c = Q.CleanText(o.c, 60) }, '@group')
    return true
end
function EXEC.rolls(s, o) return Q.AddRolls(o.i, o.i) end
function EXEC.close() Q.EndSession(); return true end

Q.handlers.set = function(d, sender)
    local s = Q.FromLeader(d, sender)
    local name = Q.CleanText(d.c, 60)
    local c = s and name and s.cand[Q.Key(name)]
    local e = c and c.i[d.i or 0]
    if not e or not (Q.IsAnswer(d.r) or Q.STATES[d.r]) then return end
    e.r = d.r
    if d.n ~= nil then e.n = Q.CleanText(d.n, 120) end
    if Q.Same(name, Q.Me()) and d.r ~= 'wait' then s.open[d.i] = nil; Q.Refresh('response') end
    Q.Changed()
end
Q.handlers.ask = function(d, sender)
    local s = Q.FromLeader(d, sender)
    if not s or type(d.i) ~= 'table' then return end
    local forMe = type(d.to) ~= 'table'
    local targets = {}
    for _, name in ipairs(type(d.to) == 'table' and d.to or {}) do
        if type(name) == 'string' then targets[Q.Key(name)] = true; if Q.Same(name, Q.Me()) then forMe = true end end
    end
    for _, i in ipairs(d.i) do
        local item = s.items[i]
        if item and not item.award then
            if not d.roll then
                for key, c in pairs(s.cand) do
                    if (type(d.to) ~= 'table' or targets[key]) and c.i[i] and c.i[i].r ~= 'none' and c.i[i].r ~= 'off' then c.i[i].r = 'wait' end
                end
            end
            if forMe and Q.Mine().enabled then
                s.open[i] = { till = s.rules.timed and Q.Clock() + s.rules.timeout or nil, roll = d.roll and true or nil }
            end
        end
    end
    if forMe and s.rules.timed then Q.After(s.rules.timeout + 0.2, 'temps écoulé', function() Q.Expire(s) end) end
    Q.Refresh('response')
    Q.Changed()
end
Q.handlers.vreq = function(d, sender)
    local s = Q.FromLeader(d, sender)
    local role = s and Q.SessionRole(s)
    if not s or not s.items[d.i or 0] or (role ~= 'vote' and role ~= 'lead') or Q.IsMine(s) then return end
    Q.tab = d.i
    Q.Print('Vote demandé pour ' .. Q.ChatLink(s.items[d.i].l) .. (type(d.c) == 'string' and (' (' .. Q.Name(d.c) .. ')') or '') .. '.')
    if Q.OnVoteAsked then Q.OnVoteAsked(s, d.i, d.c) end
    Q.Changed()
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Jets
-- ---------------------------------------------------------------------------------------------------------------------
--- Jet tiré par l'addon du maître du butin pour chaque joueur : 1 à 100, tous différents pour un même objet ; deux
--- exemplaires du même objet ont les mêmes jets (le deuxième meilleur a donc le deuxième exemplaire).
function Q.AddRolls(from, to)
    local s = Q.session
    if not Q.IsMine(s) then return false end
    local names = {}
    for _, c in pairs(s.cand) do names[#names + 1] = c.name end
    table.sort(names)
    local done = {}
    for i = from or 1, to or #s.items do
        local key = Q.ItemKey(s.items[i].l) or i
        if not done[key] then
            local pool, m = {}, {}
            for n = 1, math.max(100, #names) do pool[n] = n end
            for _, name in ipairs(names) do m[#m + 1] = { n = name, v = table.remove(pool, math.random(1, #pool)) } end
            done[key] = { i = {}, m = m }
        end
        table.insert(done[key].i, i)
    end
    for _, r in pairs(done) do Q.Send({ t = 'rolls', id = s.id, i = r.i, m = r.m }, '@group') end
    return true
end
Q.handlers.rolls = function(d, sender)
    local s = Q.FromLeader(d, sender)
    if not s or type(d.i) ~= 'table' or type(d.m) ~= 'table' then return end
    for _, r in ipairs(d.m) do
        local c = type(r) == 'table' and type(r.n) == 'string' and s.cand[Q.Key(r.n)]
        if c then for _, i in ipairs(d.i) do if c.i[i] then c.i[i].roll = tonumber(r.v) end end end
    end
    Q.Changed()
end
function Q.SendRoll(list, value)
    local s = Q.session
    if not s then return end
    for _, i in ipairs(list) do s.open[i] = nil end
    Q.Send({ t = 'roll', id = s.id, i = list, v = value }, '@group')
    Q.Refresh('response')
end
Q.handlers.roll = function(d, sender)
    local s = Q.session
    local v = tonumber(d.v)
    if not s or d.id ~= s.id or type(d.i) ~= 'table' or not v or v < 0 or v > 100 then return end
    local c = Q.Candidate(s, sender)
    for _, i in ipairs(d.i) do if c.i[i] then c.i[i].roll = math.floor(v) end end
    Q.Changed()
end
-- Vrai jet du jeu (/rnd 100) demandé depuis la fenêtre de réponse : mon résultat est lu dans le message du jeu
local pending
function Q.RollFor(list)
    if pending or type(RandomRoll) ~= 'function' then return false end
    pending = { list = list }
    local mine = pending
    pcall(RandomRoll, 1, 100)
    Q.After(4, 'jet sans réponse', function()
        if pending == mine then pending = nil; Q.Print('Le jeu n’a pas donné ton jet, réessaie.'); Q.Refresh('response') end
    end)
    return true
end
function Q.ParseRoll(text)
    text = Q.PlainText(text)
    if not text then return nil end
    for _, format in ipairs({ RANDOM_ROLL_RESULT or '', '%s obtient un %d (%d-%d)', '%s rolls %d (%d-%d)' }) do
        if format ~= '' then
            local p = format:gsub('%%%d?%$?s', '\1'):gsub('%%%d?%$?d', '\2'):gsub('[%^%$%(%)%%%.%[%]%*%+%-%?]', '%%%0')
            local name, v, low, high = text:match('^' .. p:gsub('\1', '(.+)'):gsub('\2', '(%%d+)'))
            if name then return name, tonumber(v), tonumber(low), tonumber(high) end
        end
    end
end
Q.On('CHAT_MSG_SYSTEM', function(text)
    if not pending then return end
    local name, v, low, high = Q.ParseRoll(text)
    if not v or low ~= 1 or high ~= 100 then return end
    local first = Q.Me():match('^%S+')
    if not (Q.Same(name, Q.Me()) or name == first) then return end
    local list = pending.list
    pending = nil
    Q.SendRoll(list, v)
end)

-- ---------------------------------------------------------------------------------------------------------------------
-- Attribution (maître du butin)
-- ---------------------------------------------------------------------------------------------------------------------
local function historyLine(s, i, winner, r, reason)
    local item, c = s.items[i], s.cand[Q.Key(winner)]
    local e = c and c.i[i] or {}
    local group = Q.GroupOf(s, i)
    local text, color = Q.Response(s.rules, group, r)
    if reason then text, color = reason.text, reason.color end
    local info = Q.Item(item.l) or {}
    local zone, instance = Q.Zone()
    Q.serial = (Q.serial or 0) + 1
    local h = { id = Q.Now() .. '-' .. Q.serial .. '-' .. (info.id or 0), time = Q.Now(), item = Q.ChatLink(item.l), itemID = info.id, winner = winner,
        class = c and c.class, response = text, color = color, answer = not reason and r or nil, award = reason and true or nil, note = e.n,
        votes = Q.VoteCount(s, i, Q.Key(winner)), boss = item.b, zone = zone, instance = instance, owner = item.o or s.ml, ml = s.ml, size = #Q.Group() }
    if e.g then h.gear = {}; for n, w in ipairs(e.g) do h.gear[n] = w.s end end
    if Q.Settings().allResponses then
        h.all = {}
        for _, o in pairs(s.cand) do
            local x = o.i[i]
            if x and Q.IsAnswer(x.r) and x.r ~= 'autopass' then h.all[#h.all + 1] = { n = o.name, r = (Q.Response(s.rules, group, x.r)), v = Q.VoteCount(s, i, o.key) } end
        end
        table.sort(h.all, function(a, b) return a.n < b.n end)
    end
    return h
end
--- Attribue l'objet i à winner. opts = { reason = numéro du motif, force = noter sans remettre l'objet }.
function Q.Award(i, winner, opts)
    local s = Q.session
    opts = opts or {}
    if not s or not Q.IsMine(s) then return false, 'Seul le maître du butin attribue.' end
    local item, c = s.items[i], s.cand[Q.Key(winner)]
    if not item or not c then return false, 'Joueur ou objet inconnu.' end
    if item.busy then return false, 'Une remise est déjà en cours pour cet objet.' end
    local reason = opts.reason and s.rules.reasons[opts.reason] or nil
    local function commit(how, holder)
        item.busy, item.failed = nil, nil
        if Q.session ~= s then return end
        local r = c.i[i] and c.i[i].r or 'none'
        local before = item.award
        local h = (not reason or reason.log) and historyLine(s, i, c.name, r, reason) or nil
        Q.Send({ t = 'award', id = s.id, i = i, w = c.name, r = r, x = opts.reason, how = how, h = h, old = item.hist,
            from = before and before.w or (item.src and item.src.kind ~= 'corpse' and (item.o or s.ml)) or nil, again = before and true or nil, by = holder }, '@group')
        if not s.test and (h or item.hist) and s.rules.share == 'guild' then Q.Send({ t = 'hist', h = h, old = item.hist }, '@guild') end
        item.hist = h and h.id or nil
        if how == 'trade' then Q.AddTrade(item, c, h and h.id, Q.TradeKey(s, i)) end
        if before and Q.CancelTrade then Q.CancelTrade(item.l, before.w, c.name) end
        if Q.AnnounceAward then Q.Run('annonce de l’attribution', Q.AnnounceAward, s, i, c, r, reason, holder) end
        Q.NextItem(s, i)
    end
    item.busy = true
    if s.test or opts.force then commit(opts.force and 'manual' or 'test')
    else
        Q.HandOver(s, i, c.name, commit, function(why)
            item.busy = nil
            item.failed = { w = c.name, x = opts.reason, why = why }
            Q.Print(Q.ChatLink(item.l) .. ' pas remis à ' .. Q.Name(c.name) .. ' : ' .. why)
            Q.Changed()
            if Q.OnAwardFailed then Q.OnAwardFailed(s, i) end
        end)
    end
    Q.Changed()
    return true
end
--- Objet suivant pas encore attribué ; plus rien à attribuer : fin de séance si la règle le dit.
function Q.NextItem(s, i)
    for step = 1, #s.items do
        local n = (i + step - 1) % #s.items + 1
        if not s.items[n].award and not s.items[n].later then Q.tab = n; return Q.Changed() end
    end
    Q.Changed()
    if Q.Settings().autoEnd then
        Q.After(s.test and 3 or 1.5, 'fin de séance', function()
            if Q.session ~= s then return end
            for _, item in ipairs(s.items) do if not item.award and not item.later then return end end
            Q.EndSession()
        end)
    end
end
Q.handlers.award = function(d, sender, isLocal)
    local s = Q.FromLeader(d, sender)
    local item = s and s.items[d.i or 0]
    local winner = Q.CleanText(d.w, 60)
    if not item or not winner then return end
    local reason = tonumber(d.x) and s.rules.reasons[tonumber(d.x)] or nil
    local before, holder = item.award and item.award.w, Q.CleanText(d.by, 60)
    item.award, item.later = { w = winner, r = d.r, x = tonumber(d.x), at = Q.Now() }, nil
    s.open[d.i] = nil
    if d.old then Q.DeleteHistory(d.old, true) end
    if not s.test then
        local h = Q.CleanHistory(d.h)
        if h and Q.Mine().saveHistory and (isLocal or s.rules.share ~= 'none') then Q.AddHistory(h) end
        Q.TellSuite(s, item, winner, reason, h, Q.CleanText(d.from, 60), d.again == true)
        if not isLocal then Q.HolderTrade(s, d.i, holder, before, h and h.id) end
    end
    if Q.Same(winner, Q.Me()) and not isLocal then
        Q.Print('Tu reçois ' .. Q.ChatLink(item.l) .. ((d.how == 'trade' or holder) and (' : échange avec ' .. Q.Name(holder or s.ml) .. '.') or ' !'))
    end
    Q.Refresh('response')
    Q.Changed()
end
--- « Plus tard » : l'objet sort de la séance et rejoint la liste gardée.
function Q.AwardLater(i)
    local s = Q.session
    local item = s and s.items[i]
    if not item or not Q.IsMine(s) or item.award then return false, 'Objet déjà attribué.' end
    Q.Send({ t = 'later', id = s.id, i = i }, '@group')
    if not s.test then Q.AddLater(item) end
    Q.NextItem(s, i)
    return true
end
Q.handlers.later = function(d, sender)
    local s = Q.FromLeader(d, sender)
    local item = s and s.items[d.i or 0]
    if not item then return end
    item.later = true
    s.open[d.i] = nil
    Q.Refresh('response')
    Q.Changed()
end

--- Prévient les autres addons de la guilde (Gestion Raid, Événements) qu'un objet change de mains : chacun corrige sa
--- propre ligne au lieu d'en ajouter une deuxième. Quintessence.LootSinks = { [module] = fn(attribution) }.
--- { itemID, link, winner, class, from = qui l'avait (rien : remis depuis le cadavre), again = changement de gagnant,
--- at = ramassé à (depuis le cadavre : maintenant), reason, boss, quality, drop = ne compte pour personne }
function Q.TellSuite(s, item, winner, reason, h, from, again)
    local info = Q.Item(item.l) or {}
    local c = s.cand[Q.Key(winner)]
    local text = h and h.response or (reason and reason.text) or nil
    local award = { itemID = info.id, link = Q.ChatLink(item.l), winner = winner, class = c and c.class, from = from, again = again or nil,
        at = from and (item.t or s.at) or Q.Now(),
        reason = 'Conseil de butin' .. (text and (' · ' .. text) or ''), boss = item.b, quality = info.quality, drop = (reason and not reason.log) or nil }
    for id, fn in pairs(type(Quintessence.LootSinks) == 'table' and Quintessence.LootSinks or {}) do Q.Run('butin vers ' .. tostring(id), fn, Q.Copy(award)) end
end
