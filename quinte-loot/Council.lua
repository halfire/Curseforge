local _, Q = ...
--[[
  Le conseil, choisi par celui qui dirige le butin (onglet Conseil). QuinteLootDB.council :
    ranks   = { [index du grade, 0 = maître de guilde] = { role, name = nom du grade au moment du choix } }
    minRank = index : ce grade et tous ceux au-dessus (rôle minRole)
    rl      = rôle des membres dont la note d'officier dit « RL »
    players = { [clé] = { name, role } } : joueurs nommés, de la guilde ou du groupe
  Rôles : 'vote' (vote), 'observe' (voit sans voter), 'lead' (adjoint : vote et peut attribuer à la place du maître du butin).
  Un joueur nommé garde le rôle de sa ligne ; sinon le plus fort de ses grades. Le maître du butin siège toujours (adjoint).
  Seuls les présents du groupe siègent à une séance.
]]
Q.COUNCIL_ROLES = { { 'vote', 'Vote' }, { 'observe', 'Observe' }, { 'lead', 'Adjoint' } }
Q.ROLE_HELP = {
    vote = 'Voit les réponses et vote.', observe = 'Voit les réponses et les votes, sans voter.',
    lead = 'Vote, et peut attribuer, changer une réponse ou redemander à la place du maître du butin.',
}
local LABEL = {}
for _, r in ipairs(Q.COUNCIL_ROLES) do LABEL[r[1]] = r[2] end
function Q.CouncilRoleLabel(role) return LABEL[role] or '' end
local STRENGTH = { observe = 1, vote = 2, lead = 3 }
local function role(v) return LABEL[v] and v or nil end
local function stronger(a, b) if (STRENGTH[a] or 0) >= (STRENGTH[b] or 0) then return a end return b end

function Q.CleanCouncil(raw)
    raw = type(raw) == 'table' and raw or {}
    local out = { ranks = {}, players = {}, rl = role(raw.rl), minRole = role(raw.minRole) or 'vote' }
    local min = tonumber(raw.minRank)
    if min and min >= 0 and min <= 20 then out.minRank = math.floor(min) end
    for index, r in pairs(type(raw.ranks) == 'table' and raw.ranks or {}) do
        index = tonumber(index)
        if index and index >= 0 and index <= 20 and type(r) == 'table' and role(r.role) then
            out.ranks[index] = { role = r.role, name = Q.CleanText(r.name, 40) }
        end
    end
    local n = 0
    for _, p in pairs(type(raw.players) == 'table' and raw.players or {}) do
        local name = type(p) == 'table' and Q.CleanText(p.name, 60)
        if name and name ~= '' and role(p.role) and n < 60 then
            out.players[Q.Key(name)] = { name = name, role = p.role }
            n = n + 1
        end
    end
    return out
end
function Q.CouncilSettings() return QuinteLootDB.council end

--- Membres de la guilde connus : { { name, key, rank, rankIndex, class, level, online, rl } … }, dans l'ordre des grades.
function Q.GuildMembers()
    local list = {}
    local total = tonumber(Q.Ask(GetNumGuildMembers)) or 0
    for i = 1, math.min(total, 1200) do
        local ok, name, rank, rankIndex, level, _, _, _, officerNote, online, _, class = pcall(GetGuildRosterInfo, i)
        name = ok and Q.PlainText(name)
        if name then
            local note = Q.PlainText(officerNote)
            list[#list + 1] = { name = Quintessence.DisplayName(name), key = Q.Key(name), rank = Q.PlainText(rank) or '', rankIndex = tonumber(Q.Plain(rankIndex)) or 99,
                class = Q.PlainText(class), level = tonumber(Q.Plain(level)), online = Q.Plain(online) == true,
                rl = note and (' ' .. note:upper() .. ' '):find('[^%a]RL[^%a]') ~= nil or false }
        end
    end
    table.sort(list, function(a, b) if a.rankIndex ~= b.rankIndex then return a.rankIndex < b.rankIndex end return a.name < b.name end)
    return list
end
--- Grades de la guilde : { { index, name, count } … }, du plus haut au plus bas.
function Q.GuildRanks()
    local byIndex, list = {}, {}
    local n = tonumber(Q.Ask(GuildControlGetNumRanks)) or 0
    for i = 1, math.min(n, 20) do
        local name = Q.PlainText(Q.Ask(GuildControlGetRankName, i))
        if name then byIndex[i - 1] = { index = i - 1, name = name, count = 0 } end
    end
    for _, m in ipairs(Q.GuildMembers()) do
        if m.rankIndex < 99 then
            byIndex[m.rankIndex] = byIndex[m.rankIndex] or { index = m.rankIndex, name = m.rank, count = 0 }
            byIndex[m.rankIndex].count = byIndex[m.rankIndex].count + 1
            if byIndex[m.rankIndex].name == '' then byIndex[m.rankIndex].name = m.rank end
        end
    end
    for _, r in pairs(byIndex) do list[#list + 1] = r end
    table.sort(list, function(a, b) return a.index < b.index end)
    return list
end
--- Grades déplacés dans la guilde depuis le choix : le choix suit le nom du grade.
function Q.FollowRanks()
    local c = Q.CouncilSettings()
    local current = {}
    for _, r in ipairs(Q.GuildRanks()) do current[r.index] = r.name; current[r.name] = r.index end
    local moved, ranks = false, {}
    for index, r in pairs(c.ranks) do
        local now = r.name and r.name ~= '' and current[index] ~= r.name and tonumber(current[r.name])
        if now then moved = true end
        ranks[now or index] = r
        if not now and type(current[index]) == 'string' then r.name = current[index] end
    end
    if moved then c.ranks = ranks end
    return moved
end

local function changed() Q.RulesChanged(); Q.Refresh('council') end
function Q.SetCouncilRank(index, value, name)
    Q.CouncilSettings().ranks[index] = role(value) and { role = value, name = name } or nil
    changed()
end
function Q.SetCouncilMinRank(index, value)
    local c = Q.CouncilSettings()
    c.minRank = tonumber(index)
    c.minRole = role(value) or c.minRole
    changed()
end
function Q.SetCouncilRL(value) Q.CouncilSettings().rl = role(value); changed() end
function Q.SetCouncilPlayer(name, value)
    name = Q.CleanText(name, 60)
    if not name or name == '' then return end
    Q.CouncilSettings().players[Q.Key(name)] = role(value) and { name = Quintessence.DisplayName(name), role = value } or nil
    changed()
end
function Q.ClearCouncil()
    QuinteLootDB.council = Q.CleanCouncil(nil)
    changed()
end
function Q.CouncilIsEmpty()
    local c = Q.CouncilSettings()
    return not c.minRank and not c.rl and next(c.ranks) == nil and next(c.players) == nil
end

--- Rôle donné par les réglages à un joueur { name, rankIndex, guild, rl }, et d'où il vient ; nil s'il ne siège pas.
function Q.CouncilRoleFor(p)
    local c = Q.CouncilSettings()
    local named = c.players[Q.Key(p.name)]
    if named then return named.role, 'nommé' end
    local best, why
    if p.guild ~= false and p.rankIndex then
        local r = c.ranks[p.rankIndex]
        if r then best, why = r.role, 'grade' end
        if c.minRank and p.rankIndex <= c.minRank and stronger(best, c.minRole) ~= best then best, why = c.minRole, 'grade' end
    end
    if c.rl and p.rl and stronger(best, c.rl) ~= best then best, why = c.rl, 'RL' end
    return best, why
end
--- Conseil des présents : { { name, key, role, why, class, online } … }, le maître du butin (leader) en premier.
function Q.CouncilPresent(leader)
    Q.FollowRanks()
    local rl = {}
    if Q.CouncilSettings().rl then for _, m in ipairs(Q.GuildMembers()) do if m.rl then rl[m.key] = true end end end
    local list = {}
    for _, p in ipairs(Q.Group()) do
        p.rl = rl[p.key]
        local r, why = Q.CouncilRoleFor(p)
        if Q.Same(p.name, leader) then r, why = 'lead', 'maître du butin' end
        if r then list[#list + 1] = { name = p.name, key = p.key, role = r, why = why, class = p.class, online = p.online } end
    end
    table.sort(list, function(a, b)
        local x, y = Q.Same(a.name, leader), Q.Same(b.name, leader)
        if x ~= y then return x end
        if a.role ~= b.role then return STRENGTH[a.role] > STRENGTH[b.role] end
        return a.name < b.name
    end)
    return list
end
