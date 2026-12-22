local _, Q = ...
--[[
  Historique : QuinteLootDB.history = { { id, time, item (lien), itemID, winner, class, response, color, answer (bouton) ou
  award = true (motif), note, votes, boss, zone, instance, owner, ml, size, gear = { « item:… » }, all = { { n, r, v } … } } … }
  5 000 lignes au plus, les plus anciennes partent. Reste en jeu : le site lit le butin par Gestion Raid et Événements
  (Q.TellSuite), pour qu'un objet n'y soit jamais noté deux fois.
]]
local MAX = 5000
Q.HISTORY_MAX = MAX

local function number(v, low, high)
    v = tonumber(v)
    if v and v == v and v >= low and v <= high then return math.floor(v) end
end
--- Ligne sûre à partir d'une table quelconque (message, import), ou nil.
function Q.CleanHistory(h)
    if type(h) ~= 'table' then return nil end
    local id, winner = Q.CleanText(h.id, 60), Q.CleanText(h.winner, 60)
    local time, itemID = number(h.time, 1000000000, 4000000000), number(h.itemID, 1, 99999999)
    local item = type(h.item) == 'string' and #h.item <= 400 and not h.item:find('[%z\1-\31]') and h.item or nil
    if not id or id == '' or not winner or winner == '' or not time or not itemID or not item then return nil end
    if time > Q.Now() + 86400 then return nil end
    local out = { id = id, time = time, item = item, itemID = itemID, winner = winner, response = Q.CleanText(h.response, 60) or '',
        color = type(h.color) == 'string' and h.color:match('^%x%x%x%x%x%x$') or nil, answer = Q.IsAnswer(h.answer) and h.answer or nil,
        award = h.award == true or nil, note = Q.CleanText(h.note, 120), votes = number(h.votes, 0, 100), boss = Q.CleanText(h.boss, 80),
        zone = Q.CleanText(h.zone, 80), instance = number(h.instance, 0, 99999), owner = Q.CleanText(h.owner, 60), ml = Q.CleanText(h.ml, 60),
        size = number(h.size, 0, 40), class = type(h.class) == 'string' and h.class:match('^%u+$') or nil }
    if out.note == '' then out.note = nil end
    for _, g in ipairs(type(h.gear) == 'table' and h.gear or {}) do
        if type(g) == 'string' and #g < 200 and Q.ItemString(g) and #(out.gear or {}) < 2 then out.gear = out.gear or {}; table.insert(out.gear, Q.ItemString(g)) end
    end
    for _, a in ipairs(type(h.all) == 'table' and h.all or {}) do
        local n = type(a) == 'table' and Q.CleanText(a.n, 60)
        if n and #(out.all or {}) < 40 then out.all = out.all or {}; table.insert(out.all, { n = n, r = Q.CleanText(a.r, 60) or '', v = number(a.v, 0, 100) }) end
    end
    return out
end

local index -- [id] = true, refait quand la liste change hors d'ici
local function known()
    if not index or index.list ~= QuinteLootDB.history then
        index = { list = QuinteLootDB.history, id = {} }
        for _, h in ipairs(index.list) do if type(h) == 'table' and h.id then index.id[h.id] = true end end
    end
    return index.id
end
--- Ajoute une ligne (déjà nettoyée) à sa place dans le temps ; false si elle y est déjà.
function Q.AddHistory(h, quiet)
    local ids, list = known(), QuinteLootDB.history
    if not h or ids[h.id] then return false end
    ids[h.id] = true
    local at = #list + 1
    while at > 1 and (tonumber(list[at - 1].time) or 0) > h.time do at = at - 1 end
    table.insert(list, at, h)
    while #list > MAX do ids[list[1].id or 0] = nil; table.remove(list, 1) end
    if not quiet then Q.Refresh('history') end
    return true
end
function Q.FindHistory(id)
    for n, h in ipairs(QuinteLootDB.history) do if h.id == id then return h, n end end
end
function Q.DeleteHistory(id, quiet)
    local _, n = Q.FindHistory(id)
    if not n then return false end
    table.remove(QuinteLootDB.history, n)
    known()[id] = nil
    if not quiet then Q.Refresh('history') end
    return true
end
--- Corrige une ligne chez soi : winner, response, note.
function Q.EditHistory(id, changes)
    local h = Q.FindHistory(id)
    if not h then return false end
    if changes.winner then
        local name = Q.CleanText(changes.winner, 60)
        if not name or name == '' then return false end
        if not Q.Same(name, h.winner) then
            h.winner, h.class = Quintessence.DisplayName(name), nil
            local p = Q.FindInGroup(name)
            if p then h.class = p.class else for _, m in ipairs(Q.GuildMembers()) do if Q.Same(m.name, name) then h.class = m.class; break end end end
        end
    end
    if changes.response then h.response, h.color, h.answer = Q.CleanText(changes.response, 60) or h.response, changes.color or h.color, changes.answer end
    if changes.note then h.note = Q.CleanText(changes.note, 120); if h.note == '' then h.note = nil end end
    Q.Refresh('history')
    return true
end
local function dayStart(time)
    local d = date('*t', time)
    return time - d.hour * 3600 - d.min * 60 - d.sec
end
Q.DayStart = dayStart
--- filter = { text, winner, class, response, since, before, itemID, zone } ; du plus récent au plus ancien.
function Q.HistoryList(filter)
    filter = filter or {}
    local out, text = {}, filter.text and filter.text ~= '' and Q.Fold(filter.text) or nil
    for n = #QuinteLootDB.history, 1, -1 do
        local h = QuinteLootDB.history[n]
        local ok = type(h) == 'table' and type(h.time) == 'number' and type(h.winner) == 'string'
        ok = ok and (not filter.winner or Q.Same(h.winner, filter.winner)) and (not filter.class or h.class == filter.class)
            and (not filter.response or h.response == filter.response) and (not filter.since or h.time >= filter.since)
            and (not filter.before or h.time < filter.before) and (not filter.itemID or h.itemID == filter.itemID)
            and (not filter.zone or h.zone == filter.zone)
        if ok and text then
            ok = Q.Fold(table.concat({ h.winner, Q.LinkName(h.item) or '', h.response or '', h.boss or '', h.zone or '', h.note or '' }, ' ')):find(text, 1, true) ~= nil
        end
        if ok then out[#out + 1] = h end
    end
    return out
end
--- Suppression en masse de tout ce que montre un filtre ; rend le nombre de lignes supprimées.
function Q.DeleteHistoryList(filter)
    local gone, kept = {}, {}
    for _, h in ipairs(Q.HistoryList(filter)) do gone[h] = true end
    for _, h in ipairs(QuinteLootDB.history) do if not gone[h] then kept[#kept + 1] = h end end
    local n = #QuinteLootDB.history - #kept
    QuinteLootDB.history = kept
    Q.Refresh('history')
    return n
end
--- Valeurs présentes dans l'historique pour les listes déroulantes : réponses, lieux, joueurs.
function Q.HistoryValues(field)
    local seen, out = {}, {}
    for _, h in ipairs(QuinteLootDB.history) do
        local v = type(h) == 'table' and h[field]
        if type(v) == 'string' and v ~= '' and not seen[v] then seen[v] = true; out[#out + 1] = v end
    end
    table.sort(out)
    return out
end

--- (raids et nombre d'objets listés : Mes options ; « même objet » regarde toujours tous les raids)
--- Résumé d'un joueur pour le conseil : { total, last = { lignes }, by = { { text, color, n } … }, nights, same = { lignes du même objet } }.
function Q.PlayerSummary(name, itemID)
    local out, by, nights = { total = 0, last = {}, by = {}, nights = 0, same = {} }, {}, {}
    local zones, max = Q.Mine().detailZones, Q.Mine().detailLast
    for _, h in ipairs(Q.HistoryList({ winner = name })) do
        if itemID and h.itemID == itemID then out.same[#out.same + 1] = h end
        if next(zones) == nil or zones[h.zone or ''] then
            out.total = out.total + 1
            if #out.last < max then out.last[#out.last + 1] = h end
            local key = h.response or ''
            if not by[key] then by[key] = { text = key, color = h.color, n = 0 }; out.by[#out.by + 1] = by[key] end
            by[key].n = by[key].n + 1
            local night = dayStart(h.time)
            if not nights[night] then nights[night] = true; out.nights = out.nights + 1 end
        end
    end
    table.sort(out.by, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.text < b.text end)
    return out
end
--- Qui a déjà reçu cet objet (10 noms au plus, du plus récent au plus ancien).
function Q.WhoHas(itemID)
    local out = {}
    for _, h in ipairs(Q.HistoryList({ itemID = itemID })) do if #out < 10 then out[#out + 1] = h end end
    return out
end
--- Présence aux raids notée par Gestion Raid : soirées vues et soirées du joueur, ou nil.
function Q.RaidCount(name)
    local list = type(QuinteRaidMgrDB) == 'table' and QuinteRaidMgrDB.attendance
    if type(list) ~= 'table' then return nil end
    local all, his = 0, 0
    for _, night in pairs(list) do
        if type(night) == 'table' and type(night.encounters) == 'table' then
            local there, players = false, 0
            for _, e in ipairs(night.encounters) do
                local n = 0
                for who in pairs(type(e) == 'table' and type(e.players) == 'table' and e.players or {}) do
                    n = n + 1
                    if type(who) == 'string' and Q.Same(who, name) then there = true end
                end
                players = math.max(players, n)
            end
            if players > 5 then all = all + 1; if there then his = his + 1 end end
        end
    end
    if all > 0 then return his, all end
end
--- Ceux qui ont réservé l'objet dans Gestion Raid (réserves de moins de 7 jours) : [clé] = true.
function Q.Reserved(itemID)
    local out = {}
    for _, zone in pairs(type(QuinteRaidMgrDB) == 'table' and type(QuinteRaidMgrDB.softReserves) == 'table' and QuinteRaidMgrDB.softReserves or {}) do
        for who, r in pairs(type(zone) == 'table' and zone or {}) do
            if type(r) == 'table' and tonumber(r.item) == itemID and Q.Now() - (tonumber(r.time) or 0) < 7 * 86400 then
                out[Q.Key(type(r.player) == 'string' and r.player or who)] = true
            end
        end
    end
    return out
end

--- Attribution d'un raid reçue par la guilde (règle « Historique envoyé à : la guilde »).
Q.handlers.hist = function(d, sender, isLocal)
    if isLocal or not Q.Mine().saveHistory then return end
    if type(d.old) == 'string' then
        local before = Q.FindHistory(d.old)
        if before and Q.Same(before.ml, sender) then Q.DeleteHistory(d.old) end
    end
    local h = Q.CleanHistory(d.h)
    if h and Q.Same(h.ml, sender) and math.abs(Q.Now() - h.time) < 86400 then Q.AddHistory(h) end
end
