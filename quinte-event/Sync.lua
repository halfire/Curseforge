local _, Q = ...
--[[
  Synchro de guilde via le conteneur Quintessence (module « raid »). Deux sortes d'enregistrements :
    « r:<id> »            un raid (reçu du site par l'officier qui a le flux, puis relayé par tous)
    « s:<id>:<Nom-Royaume> » une inscription (faite en jeu, sur le site ou sur Discord)
    « g:<id>:<Nom-Royaume> » le groupe (sous-événement) de cet inscrit, choisi sur le site ou en jeu par un Raid Leader
    « x:<id> »            la suppression de ce raid sur le site (0.15.0), vue par l'officier qui a le flux
  Seuls les raids à venir et leurs inscriptions circulent. La donnée la plus récente gagne. Un raid supprimé n'est plus
  redemandé ni repris à un joueur qui l'a encore (sauf version plus récente que la suppression), ni ses inscriptions.
  Un ancien addon (avant 0.15.0) demande les « x: » sans les comprendre : il les ignore.
]]
local BATCH, PART = 30, 10

local function integer(n, lo, hi) return type(n) == 'number' and n == n and n % 1 == 0 and n >= lo and n <= hi end
local function bounded(t, maximum)
    if type(t) ~= 'table' then return false end
    local n = 0
    for _ in pairs(t) do n = n + 1; if n > maximum then return false end end
    return true
end
local function list(t, maximum)
    if not bounded(t, maximum) then return false end
    local n = 0
    for k in pairs(t) do n = n + 1; if not integer(k, 1, maximum) then return false end end
    return n == #t
end

local function records(db, now)
    local out = {}
    for id, raid in pairs(db.raids) do
        if type(raid) == 'table' and raid.startsAt and raid.startsAt >= now - 3 * 3600 then out['r:' .. id] = raid end
    end
    for key, s in pairs(db.signups) do
        local raid = type(s) == 'table' and db.raids[s.raid]
        if raid and raid.startsAt >= now - 3 * 3600 then out['s:' .. key] = s end
    end
    for key, g in pairs(db.raidGroups or {}) do
        local raid = type(g) == 'table' and db.raids[g.raid]
        if raid and raid.startsAt >= now - 3 * 3600 then out['g:' .. key] = g end
    end
    for id, t in pairs(db.removed or {}) do
        if type(t) == 'table' and t.startsAt and t.startsAt >= now - 3 * 3600 then out['x:' .. id] = t end
    end
    return out
end

-- Enregistrement d'un raid supprimé qu'on ne demande plus : le raid lui-même s'il n'est pas plus récent que la
-- suppression, ses inscriptions et ses groupes.
local function gone(db, key, updated)
    local kind, id = key:match('^([rsg]):(%d+)')
    local t = id and db.removed and db.removed[tonumber(id)]
    if type(t) ~= 'table' then return false end
    return kind ~= 'r' or (t.updated or 0) >= updated
end

local function manifest(db)
    local batches, current = {}, {}
    for key, record in pairs(records(db, Q.Now())) do
        current[#current + 1] = { k = key, u = record.updated }
        if #current == BATCH then batches[#batches + 1] = current; current = {} end
    end
    if #current > 0 then batches[#batches + 1] = current end
    return batches
end

local function need(db, remote)
    if not list(remote, BATCH) then return {} end
    local known, wanted = records(db, Q.Now()), {}
    for _, row in ipairs(remote) do
        if type(row) ~= 'table' or type(row.k) ~= 'string' or #row.k > 100 or not integer(row.u, 0, Q.Now() + 300) then return {} end
        local mine = known[row.k]
        if (not mine or (mine.updated or 0) < row.u) and not gone(db, row.k, row.u) then wanted[#wanted + 1] = row.k end
    end
    return #wanted > 0 and { { keys = wanted } } or {}
end

local function export(db, request)
    if type(request) ~= 'table' or not list(request.keys, BATCH) then return {} end
    local known, parts, current = records(db, Q.Now()), {}, {}
    for _, key in ipairs(request.keys) do
        local record = type(key) == 'string' and known[key]
        if record then
            current[#current + 1] = { k = key, d = record }
            if #current == PART then parts[#parts + 1] = { records = current }; current = {} end
        end
    end
    if #current > 0 then parts[#parts + 1] = { records = current } end
    return parts
end

local function merge(db, part, sender, now, request)
    if type(part) ~= 'table' or not list(part.records, PART) or type(request) ~= 'table' or not list(request.keys, BATCH) then return false end
    local asked = {}
    for _, key in ipairs(request.keys) do asked[key] = true end
    local changed = false
    for _, row in ipairs(part.records) do
        if type(row) ~= 'table' or not asked[row.k] then return changed end
        if row.k:sub(1, 2) == 'r:' then
            local raid = Q.ValidRaid(row.d, now)
            if raid and row.k == 'r:' .. raid.id then changed = Q.PutRaid(raid) or changed end
        elseif row.k:sub(1, 2) == 's:' then
            local s = Q.ValidSignup(row.d, now)
            -- l'inscription doit correspondre à sa clé et à un personnage de la guilde
            if s and row.k == 's:' .. Q.SignupKey(s.raid, Q.CharKeyOf(s)) and Q.sync:Member(Q.CharKeyOf(s)) then
                changed = Q.PutSignup(s) or changed
            end
        elseif row.k:sub(1, 2) == 'g:' then
            local g = Q.ValidAssign(row.d, now)
            -- groupe choisi par le site ou par un Raid Leader, pour un personnage de la guilde, sous sa propre clé
            if g and row.k == 'g:' .. Q.SignupKey(g.raid, Q.CharKeyOf(g)) and Q.sync:Member(Q.CharKeyOf(g)) and Q.ByAllowed(g.by) then
                changed = Q.PutAssign(g) or changed
            end
        elseif row.k:sub(1, 2) == 'x:' then
            local t = Q.ValidRemoved(row.d, now)
            if t and row.k == 'x:' .. t.id then changed = Q.PutRemoved(t) or changed end
        end
    end
    return changed
end

-- Le conteneur appelle le nettoyage à chaque relecture de la liste de guilde et toutes les 30 s, en raid compris ;
-- les raids n'expirent que 24 h après leur début : un passage toutes les 10 min suffit (avant : jusqu'à ~480 par heure,
-- chacun parcourant raids, inscriptions et 180 jours de loots).
local PRUNE_EVERY, lastPrune = 600, nil
local function cleanup(_, _, now)
    if lastPrune and now >= lastPrune and now - lastPrune < PRUNE_EVERY then return end
    lastPrune = now
    Q.Prune(now)
end

function Q.SyncInit()
    -- La synchro de guilde est gérée par le conteneur Quintessence (canal unique pour tous les modules)
    Q.sync = Quintessence:RegisterSync('event', QuinteEventDB, { Manifest = manifest, Need = need, Export = export,
        Merge = merge, Cleanup = cleanup, Changed = Q.Changed })
end
Q.SyncAdapter = { Manifest = manifest, Need = need, Export = export, Merge = merge }
