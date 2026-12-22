local _, Q = ...
--[[
  Séance de test : /qloot test [nombre d'objets].
    seul        joueurs simulés (réponses, votes) : pour découvrir les fenêtres et régler les boutons ;
    en groupe   vraie séance chez tout le monde, sans rien remettre, annoncer ni noter (chef ou assistant seulement).
  Objets : épiques connus, sinon l'équipement porté.
]]
local ITEMS = { 18814, 17063, 18832, 16963, 17076, 18803, 17064, 18821, 16900, 17103, 18205, 18816 }
local PLAYERS = {
    { 'Aldric Test', 'WARRIOR', 'TANK', 'Officier', 1 }, { 'Brume Test', 'PRIEST', 'HEALER', 'Raideur', 3 }, { 'Corbin Test', 'ROGUE', 'DAMAGER', 'Raideur', 3 },
    { 'Doriane Test', 'MAGE', 'DAMAGER', 'Raideur', 3 }, { 'Elwin Test', 'PALADIN', 'HEALER', 'Officier', 1 }, { 'Fanette Test', 'HUNTER', 'DAMAGER', 'Membre', 4 },
    { 'Garance Test', 'WARLOCK', 'DAMAGER', 'Membre', 4 }, { 'Hadrien Test', 'DRUID', 'DAMAGER', 'Essai', 5 },
}
local NOTES = { 'Remplace mon vert', 'Pour le tank', 'Si personne n’en veut', 'Dernier emplacement à changer' }

local function pick(count, done)
    local list, waiting = {}, 0
    local over = false
    local function finish()
        if over then return end
        over = true
        for slot = 1, 18 do
            if #list >= count then break end
            local own = GetInventoryItemLink and Q.PlainText(Q.Ask(GetInventoryItemLink, 'player', slot))
            if own and Q.Item(own) and Q.Item(own).known then list[#list + 1] = own end
        end
        done(list)
    end
    local start = math.random(0, #ITEMS - 1)
    for n = 1, math.min(count + 3, #ITEMS) do
        waiting = waiting + 1
        local link = 'item:' .. ITEMS[(start + n - 1) % #ITEMS + 1]
        Q.WaitItem(link, function(info)
            waiting = waiting - 1
            if info and info.known and #list < count and not over then list[#list + 1] = info.link or link end
            if waiting == 0 or #list >= count then finish() end
        end)
    end
end

local function simulate(s)
    s.sim = true
    for n, p in ipairs(PLAYERS) do
        Q.Candidate(s, p[1], { class = p[2], role = p[3], rank = p[4], rankIndex = p[5], guild = true, online = n ~= #PLAYERS })
        if p[5] == 1 then s.council[Q.Key(p[1])] = { name = p[1], role = 'vote' } end
    end
    for n, p in ipairs(PLAYERS) do
        if n ~= #PLAYERS then
            Q.After(0.3 + math.random() * 1.5, 'joueur simulé', function()
                if Q.session ~= s then return end
                local gear, passed = {}, {}
                for i, item in ipairs(s.items) do
                    local info = Q.Item(item.l) or {}
                    local diff = math.random(-3, 14)
                    gear[i] = { d = info.ilvl and diff or nil }
                    if Q.ClassCanUse(item.l, p[2]) == false then passed[i] = 'autopass' end
                end
                Q.handlers.ack({ id = s.id, g = gear, a = passed, p = { c = p[2], k = p[4], ki = p[5], ro = p[3], il = 58 + math.random(0, 12), e = n == 2 and 300 or nil } }, p[1])
                for i in ipairs(s.items) do
                    if not passed[i] then
                        Q.After(1 + math.random() * 5, 'réponse simulée', function()
                            if Q.session ~= s or s.items[i].award then return end
                            local count = #Q.ButtonsFor(s.rules, Q.GroupOf(s, i))
                            local r = math.random() < 0.25 and 'pass' or ('b' .. math.random(1, count))
                            Q.handlers.resp({ id = s.id, i = { i }, r = r, n = math.random() < 0.3 and NOTES[math.random(#NOTES)] or nil }, p[1])
                        end)
                    end
                end
            end)
        end
    end
    for _, p in ipairs(PLAYERS) do
        if p[5] == 1 then
            for i in ipairs(s.items) do
                Q.After(7 + math.random() * 4, 'vote simulé', function()
                    if Q.session ~= s or s.items[i].award then return end
                    local rows = Q.Rows(s, i, { hide = { pass = true, autopass = true, quiet = true } })
                    local best = rows[math.random(1, math.max(1, math.min(2, #rows)))]
                    if best then Q.handlers.vote({ id = s.id, i = i, c = best.c.name, on = true }, p[1]) end
                end)
            end
        end
    end
end

function Q.StartTest(count)
    count = math.max(1, math.min(20, tonumber(count) or 4))
    if Q.session then return Q.Print('Une séance est déjà en cours.') end
    if Q.InGroup() and not (Q.Ask(UnitIsGroupLeader, 'player') or Q.Ask(UnitIsGroupAssistant, 'player')) then
        return Q.Print('En groupe, seul le chef ou un assistant lance une séance de test.')
    end
    pick(count, function(links)
        if #links == 0 then return Q.Print('Aucun objet connu du jeu pour le test, réessaie dans quelques secondes.') end
        local list = {}
        for _, link in ipairs(links) do list[#list + 1] = { link = link, boss = 'Boss de test', src = { kind = 'bag' } } end
        Q.SortItems(list)
        local ok, why = Q.StartSession(list, { test = true })
        if not ok then return Q.Print(why) end
        if not Q.InGroup() then simulate(Q.session) end
        Q.Print('Séance de test : rien n’est remis, annoncé ni noté.')
        Q.Changed()
    end)
end
