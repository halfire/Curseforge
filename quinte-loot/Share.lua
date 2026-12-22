local _, Q = ...
--[[
  Envoyer ses réglages (règles et conseil) ou son historique à un joueur, avec son accord :
    offer { id, k = 'settings' | 'history', n } → l'autre voit une question → offerok / offerno → part { id, k, p, last }.
  Une seule offre à la fois dans chaque sens, valable deux minutes. Avant de prendre des réglages, les anciens sont gardés
  dans le profil « Avant réception ».
]]
local CHUNK = 40
local out, incoming

Q.SHARE_KINDS = { settings = 'ses réglages et son conseil', history = 'son historique' }
function Q.OfferTo(name, kind)
    name = Q.CleanText(name, 60)
    if not name or name == '' or not Q.SHARE_KINDS[kind] then return false, 'Choisis un joueur.' end
    if Q.Same(name, Q.Me()) then return false, 'Choisis un autre joueur.' end
    if Quintessence.IsOnline(name) == false then return false, Q.Name(name) .. ' n’est pas connecté.' end
    if out and out.sending then return false, 'Un envoi est déjà en cours.' end
    out = { id = Q.Now() .. '-' .. math.random(1, 99999), name = name, kind = kind, at = Q.Clock() }
    Q.Send({ t = 'offer', id = out.id, k = kind, n = kind == 'history' and #QuinteLootDB.history or nil }, name)
    Q.Print('Proposé à ' .. Q.Name(name) .. ', en attente de son accord.')
    return true
end
Q.handlers.offer = function(d, sender, isLocal)
    if isLocal or type(d.id) ~= 'string' or #d.id > 40 or not Q.SHARE_KINDS[d.k] then return end
    if incoming and Q.Clock() - incoming.at < 120 then return Q.Send({ t = 'offerno', id = d.id }, sender) end
    incoming = { id = d.id, from = sender, kind = d.k, n = tonumber(d.n), at = Q.Clock(), list = {} }
    Q.Print(Q.Name(sender) .. ' veut t’envoyer ' .. Q.SHARE_KINDS[d.k] .. '. Accepter : /qloot accepter')
    if Q.AskShare then Q.AskShare(sender, d.k, incoming.n) end
end
function Q.AnswerOffer(yes)
    local o = incoming
    if not o or o.accepted then return false end
    if Q.Clock() - o.at > 120 then incoming = nil; Q.Print('Cette proposition a expiré.'); return false end
    o.accepted = yes or nil
    Q.Send({ t = yes and 'offerok' or 'offerno', id = o.id }, o.from)
    if not yes then incoming = nil end
    return true
end
Q.handlers.offerno = function(d, sender)
    if out and out.id == d.id and Q.Same(out.name, sender) then out = nil; Q.Print(Q.Name(sender) .. ' a refusé.') end
end
Q.handlers.offerok = function(d, sender)
    if not out or out.id ~= d.id or not Q.Same(out.name, sender) or out.sending then return end
    out.sending = true
    local mine = out
    if mine.kind == 'settings' then
        Q.Send({ t = 'part', id = mine.id, p = { settings = Q.Settings(), council = QuinteLootDB.council }, last = true }, mine.name)
        out = nil
        return Q.Print('Réglages envoyés à ' .. Q.Name(mine.name) .. '.')
    end
    local n, list = 1, {}
    for i, h in ipairs(QuinteLootDB.history) do list[i] = h end
    local function step()
        if out ~= mine then return end
        local part = {}
        while #part < CHUNK and list[n] do part[#part + 1] = list[n]; n = n + 1 end
        local last = not list[n]
        Q.Send({ t = 'part', id = mine.id, p = part, last = last }, mine.name)
        if last then out = nil; return Q.Print('Historique envoyé à ' .. Q.Name(mine.name) .. ' (' .. Q.Plural(#list, 'ligne') .. ').') end
        Q.After(3, 'envoi de l’historique', step)
    end
    step()
end
Q.handlers.part = function(d, sender)
    local o = incoming
    if not o or not o.accepted or o.id ~= d.id or not Q.Same(o.from, sender) or type(d.p) ~= 'table' then return end
    o.at = Q.Clock()
    if o.kind == 'settings' then
        incoming = nil
        Q.SaveProfile('Avant réception')
        QuinteLootDB.settings, QuinteLootDB.council = Q.CleanSettings(d.p.settings), Q.CleanCouncil(d.p.council)
        Q.RulesChanged()
        Q.Refresh('council')
        return Q.Print('Réglages de ' .. Q.Name(sender) .. ' en place. Les tiens sont dans le profil « Avant réception ».')
    end
    for _, raw in ipairs(d.p) do
        local h = #o.list < Q.HISTORY_MAX and Q.CleanHistory(raw)
        if h then o.list[#o.list + 1] = h end
    end
    if d.last then
        incoming = nil
        local new, old = Q.ImportHistory(o.list)
        Q.Print('Historique de ' .. Q.Name(sender) .. ' : ' .. Q.Plural(new, 'nouvelle ligne', 'nouvelles lignes') .. ', ' .. old .. ' déjà là.')
    end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Qui a l'addon dans le groupe
-- ---------------------------------------------------------------------------------------------------------------------
function Q.AskVersions()
    Q.askedAt = Q.Clock()
    Q.Send({ t = 'verask' }, '@group')
    Q.After(5, 'versions', function() Q.Refresh('versions') end)
    Q.Refresh('versions')
end
--- Lignes de la page : { { name, class, rank, online, v, state = 'ok' | 'old' | 'off' | 'none' | 'offline' | 'wait' } … }.
function Q.VersionRows()
    local rows, newest = {}, Q.version
    for _, p in ipairs(Q.Group()) do
        local e = Q.addons[p.key]
        local v = Q.Same(p.name, Q.Me()) and Q.version or (e and e.v)
        if v and Quintessence.Versions and Quintessence.Versions.Compare(v, newest) > 0 then newest = v end
        rows[#rows + 1] = { name = p.name, class = p.class, rank = p.rank, online = p.online, v = v, on = not e or e.on ~= false }
    end
    for _, r in ipairs(rows) do
        r.state = (r.v and not r.on and 'off') or (r.v and (r.v == newest and 'ok' or 'old')) or (not r.online and 'offline')
            or (Q.askedAt and Q.Clock() - Q.askedAt < 5 and 'wait') or 'none'
    end
    local order = { none = 1, off = 2, old = 3, wait = 4, offline = 5, ok = 6 }
    table.sort(rows, function(a, b) if order[a.state] ~= order[b.state] then return order[a.state] < order[b.state] end return a.name < b.name end)
    return rows, newest
end
