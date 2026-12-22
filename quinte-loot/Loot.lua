local _, Q = ...
--[[
  Le butin du jeu, côté maître du butin :
    - fenêtre du butin ouverte : objets assez rares mis dans la préparation (Q.prep), attribution d'office des petits objets ;
    - remise d'un objet : depuis le cadavre (GiveMasterLoot) ou par échange (Trade.lua) ;
    - mode « Dans les sacs » : le maître du butin ramasse tout, puis échange ;
    - butin de groupe : le raid passe, le chef prend (réglage coupé par défaut) ;
    - « plus tard » : QuinteLootDB.later = { { link, boss, zone, at, till = fin du délai d'échange } … }.
  Q.prep = { { link, boss, owner, at, src = { kind = 'corpse' | 'bag' | 'player', key } } … }
]]
Q.prep = {}
local seen = {}            -- [clé du cadavre et de la case] = true : une fenêtre du butin rouverte n'ajoute rien deux fois
local lootOpen, handing = false, nil
local BOP_SECONDS, LATER_SECONDS = 2 * 3600, 6 * 3600

function Q.Zone()
    if GetInstanceInfo then
        local ok, name, kind, _, _, _, _, _, id = pcall(GetInstanceInfo)
        name = ok and Q.PlainText(name)
        if name and Q.Plain(kind) ~= 'none' then return name, tonumber(Q.Plain(id)) end
    end
    return Q.PlainText(Q.Ask(GetRealZoneText)) or 'Inconnu'
end
local function bossNow()
    local b = Q.lastBoss
    if b and Q.Now() - b.at < 900 then return b.name end
end
Q.On('ENCOUNTER_END', function(_, name, _, _, success)
    name = Q.PlainText(name)
    if name and Q.Plain(success) == 1 then Q.lastBoss = { name = name, at = Q.Now() } end
end)

local function call(name, ...)
    local fn = _G[name]
    return Q.Ask(fn, ...)
end
--- Je dirige le butin et l'addon est en service ?
function Q.Handling() return Q.active == true and Q.IsLootLeader() end

-- ---------------------------------------------------------------------------------------------------------------------
-- Préparation
-- ---------------------------------------------------------------------------------------------------------------------
function Q.AddPrep(link, src, extra)
    local info = Q.Item(link)
    if not info then return false end
    if #Q.prep >= 60 then return false end
    local e = { link = link, src = src, boss = bossNow(), at = Q.Now(), later = Q.Settings().laterFirst and not Q.Settings().autoStart or nil }
    for k, v in pairs(extra or {}) do e[k] = v end
    table.insert(Q.prep, e)
    if not info.known then Q.WaitItem(link, function() Q.Refresh('prep') end) end
    if Q.Settings().sortItems then Q.SortItems(Q.prep) end
    Q.Refresh('prep')
    return true
end
function Q.RemovePrep(entry)
    for n, e in ipairs(Q.prep) do if e == entry then table.remove(Q.prep, n); break end end
    Q.Refresh('prep')
end
function Q.ClearPrep() Q.prep = {}; Q.Refresh('prep') end
--- Ouvre la séance sur la préparation ; les objets cochés « plus tard » rejoignent la liste gardée.
function Q.StartPrep()
    local now, later = {}, {}
    for _, e in ipairs(Q.prep) do table.insert(e.later and later or now, e) end
    if #now == 0 and #later > 0 then
        for _, e in ipairs(later) do Q.AddLater({ l = e.link, b = e.boss, t = e.at, o = e.owner }) end
        Q.ClearPrep()
        return true
    end
    local ok, why = Q.StartSession(now)
    if not ok then return false, why end
    for _, e in ipairs(later) do Q.AddLater({ l = e.link, b = e.boss, t = e.at, o = e.owner }) end
    Q.ClearPrep()
    if Q.Settings().handout == 'bags' then Q.TakeAll() end
    return true
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Fenêtre du butin
-- ---------------------------------------------------------------------------------------------------------------------
local function slotKey(slot, link)
    local guid = Q.PlainText(call('GetLootSourceInfo', slot))
    return guid and (guid .. ':' .. slot) or nil
end
--- Objets du cadavre ouvert : { { slot, link, quality, locked } … }.
function Q.CorpseItems()
    local out = {}
    for slot = 1, tonumber(call('GetNumLootItems')) or 0 do
        if call('LootSlotHasItem', slot) ~= false then
            local link = Q.PlainText(call('GetLootSlotLink', slot))
            if link and link:find('item:', 1, true) then
                local ok, _, _, _, _, quality, locked = pcall(GetLootSlotInfo, slot)
                out[#out + 1] = { slot = slot, link = link, quality = ok and tonumber(Q.Plain(quality)) or (Q.Item(link) or {}).quality or 0,
                    locked = ok and Q.Plain(locked) == true, key = slotKey(slot, link) }
            end
        end
    end
    return out
end
local function threshold()
    local fn = (C_PartyInfo and C_PartyInfo.GetLootThreshold) or GetLootThreshold
    return tonumber((Q.Ask(fn))) or 0
end
local function names(text)
    local out = {}
    for name in tostring(text or ''):gmatch('[^,;]+') do
        name = name:gsub('^ +', ''):gsub(' +$', '')
        if name ~= '' then out[#out + 1] = name end
    end
    return out
end
--- À qui donner tout de suite un petit objet (ou un objet « toujours donné ») : premier de la liste présent et connecté.
function Q.AutoTarget(link, quality)
    local s, info = Q.Settings(), Q.Item(link)
    local always = info and s.always[info.id]
    if not always then
        if not s.autoAward or quality < s.autoMin or quality > s.autoMax then return nil end
        if not s.autoBoE and info and info.bind == 2 and info.group ~= 'OTHER' and info.group ~= 'RECIPE' then return nil end
    end
    for _, name in ipairs(names(s.autoTo)) do
        local p = Q.FindInGroup(name)
        if p and p.online then return p.name, s.reasons[s.autoReason] end
    end
end
local function wanted(link, quality)
    local s, info = Q.Settings(), Q.Item(link)
    if not info or s.ignore[info.id] or quality < math.max(s.minQuality, 2) then return false end
    if info.bind == 2 and not s.addBoE then return false end
    if info.bind == 4 or info.classID == 12 then return false end -- objet de quête : jamais distribué
    return true
end
--- Déjà dans ma séance ? Après un /reload ou un plantage, « seen » est vide : la case est reconnue par sa clé, et un objet
--- rendu par le conseil (qui ne sait pas où il est) retrouve son cadavre au lieu d'être proposé une seconde fois.
local function inSession(e)
    local s = Q.session
    if not s or not Q.IsMine(s) or s.test then return false end
    for _, item in ipairs(s.items) do if item.src and item.src.key == e.key then return true end end
    local key = Q.ItemKey(e.link)
    for _, item in ipairs(s.items) do
        if not item.src and not item.award and key and Q.ItemKey(item.l) == key and not Q.FindInBags(item.l) then
            item.src = { kind = 'corpse', key = e.key }
            return true
        end
    end
    return false
end
function Q.ScanCorpse()
    if not Q.Handling() then return end
    local method = Q.LootMethod()
    if method ~= 'master' then return end
    local floor, added = threshold(), 0
    for _, e in ipairs(Q.CorpseItems()) do
        if e.key and not seen[e.key] and inSession(e) then seen[e.key] = true end
        if e.key and not seen[e.key] and e.quality >= floor then
            local target, reason = Q.AutoTarget(e.link, e.quality)
            if target then
                seen[e.key] = true
                Q.GiveCorpse(e.link, target, function()
                    Q.Print(Q.ChatLink(e.link) .. ' donné d’office à ' .. Q.Name(target) .. (reason and (' (' .. Q.Safe(reason.text) .. ')') or '') .. '.')
                end, function(why) Q.Print(Q.ChatLink(e.link) .. ' pas donné d’office : ' .. why) end)
            elseif wanted(e.link, e.quality) then
                seen[e.key] = true
                if Q.AddPrep(e.link, { kind = 'corpse', key = e.key }) then added = added + 1 end
            end
        end
    end
    if added > 0 then Q.PrepReady() end
end
--- Nouveaux objets prêts : séance directe si la règle le dit, sinon la fenêtre de préparation s'ouvre.
function Q.PrepReady()
    if Q.Settings().autoStart and not Q.InCombat() then
        local tries = 0
        local function go()
            local ok, why = Q.StartPrep()
            tries = tries + 1
            if not ok and tries < 5 and #Q.prep > 0 then Q.After(0.6, 'séance directe', go)
            elseif not ok then Q.Print(why); if Q.ShowPrep then Q.ShowPrep() end end
        end
        return Q.After(0.3, 'séance directe', go)
    end
    if Q.ShowPrep then Q.ShowPrep() end
end

local function opened() lootOpen = true; Q.ScanCorpse() end
Q.On('LOOT_READY', opened)
Q.On('LOOT_OPENED', opened)
Q.On('LOOT_CLOSED', function()
    lootOpen = false
    if handing then handing.fail('la fenêtre du butin s’est fermée.') end
end)
function Q.LootIsOpen() return lootOpen end

-- ---------------------------------------------------------------------------------------------------------------------
-- Remettre un objet
-- ---------------------------------------------------------------------------------------------------------------------
local queue = {}
local function nextGive()
    if handing or #queue == 0 then return end
    local job = table.remove(queue, 1)
    handing = job
    local function over() if handing == job then handing = nil end; Q.After(0.1, 'remise suivante', nextGive) end
    function job.fail(why) if job.over then return end; job.over = true; over(); job.no(why) end
    function job.done() if job.over then return end; job.over = true; over(); job.yes('corpse') end
    if not lootOpen then return job.fail('ouvre la fenêtre du butin du cadavre.') end
    if Q.LootMethod() ~= 'master' then return job.fail('le groupe n’est pas en maître du butin.') end
    local wantedKey, found = Q.ItemKey(job.link), nil
    for _, e in ipairs(Q.CorpseItems()) do
        if (job.key and e.key == job.key) or (not job.key and Q.ItemKey(e.link) == wantedKey) then found = e; break end
    end
    if not found then return job.fail('l’objet n’est plus sur ce cadavre.') end
    if found.locked then return job.fail('un autre joueur a verrouillé l’objet.') end
    if found.quality < threshold() then return job.fail('sa qualité est sous le seuil du butin du groupe.') end
    local index
    for n = 1, 40 do
        local name = Q.PlainText(call('GetMasterLootCandidate', found.slot, n))
        if name and (Q.Same(name, job.to) or (not name:find('%s') and Q.OnlyFirstName(name, job.to))) then index = n; break end
    end
    if not index then
        local p = Q.FindInGroup(job.to)
        return job.fail(not p and 'il n’est plus dans le groupe.' or not p.online and 'il est déconnecté.' or 'le jeu ne le propose pas (hors de l’instance, ou pas présent à la mort du boss).')
    end
    job.slot = found.slot
    pcall(GiveMasterLoot, found.slot, index)
    Q.After(5, 'remise sans réponse', function() if handing == job then job.fail('le jeu n’a pas répondu (sacs pleins ?).') end end)
end
--- Client qui ne donnerait que le prénom : accepté si un seul joueur du groupe le porte.
function Q.OnlyFirstName(first, full)
    if full:match('^%S+') ~= first then return false end
    local n = 0
    for _, p in ipairs(Q.Group()) do if p.name:match('^%S+') == first then n = n + 1 end end
    return n == 1
end
function Q.GiveCorpse(link, to, yes, no, key)
    queue[#queue + 1] = { link = link, to = to, yes = yes, no = no, key = key }
    nextGive()
end
Q.On('LOOT_SLOT_CLEARED', function(slot) if handing and handing.slot == Q.Plain(slot) then handing.done() end end)
Q.On('UI_ERROR_MESSAGE', function(_, text)
    text = Q.PlainText(text)
    if handing and handing.slot and text and (text == ERR_INV_FULL or text == INVENTORY_FULL or text == ERR_LOOT_MASTER_INV_FULL
        or text == ERR_LOOT_MASTER_UNIQUE_ITEM or text == ERR_LOOT_MASTER_OTHER) then handing.fail(text) end
end)

--- Remet l'objet i de la séance : yes(how, holder) une fois fait ('corpse', 'self', 'trade', 'manual'), no(raison) sinon.
--- holder : le joueur, autre que moi, qui a l'objet dans ses sacs et doit l'échanger avec le gagnant.
function Q.HandOver(s, i, to, yes, no)
    local item = s.items[i]
    local before = item.award
    local src = item.src or { kind = item.o and not Q.Same(item.o, Q.Me()) and 'player' or 'bag' }
    local owner = src.kind == 'player' and not Q.Same(item.o, Q.Me()) and item.o or nil
    if before then
        -- Changement d'avis : l'objet est chez celui qui l'a dit (item.holder), chez son propriétaire tant qu'il ne l'a pas
        -- échangé, encore chez moi (échange pas fait), ou déjà chez l'ancien gagnant
        if Q.Same(before.w, to) then return yes('manual') end
        local holder = item.holder or owner or (Q.HasTrade(item.l, before.w) and Q.Me()) or before.w
        if Q.Same(holder, Q.Me()) then return yes(Q.Same(to, Q.Me()) and 'self' or 'trade') end
        item.holder = holder
        if Q.Same(holder, to) then return yes('manual') end
        if Q.Same(holder, before.w) then Q.Print(Q.Name(holder) .. ' a déjà ' .. Q.ChatLink(item.l) .. ' : à échanger directement avec ' .. Q.Name(to) .. '.')
        else Q.Print(Q.Name(holder) .. ' doit échanger ' .. Q.ChatLink(item.l) .. ' avec ' .. Q.Name(to) .. '.') end
        return yes('manual', holder)
    end
    if owner then
        if Q.Same(owner, to) then return yes('manual') end
        Q.Print(Q.Name(owner) .. ' doit échanger ' .. Q.ChatLink(item.l) .. ' avec ' .. Q.Name(to) .. '.')
        return yes('manual', owner)
    end
    -- Séance rendue par le conseil après un plantage : on ne sait plus où est l'objet
    if not item.src and not Q.FindInBags(item.l) then return no('il n’est pas dans tes sacs : rouvre le cadavre où il est resté') end
    if src.kind ~= 'corpse' then return yes(Q.Same(to, Q.Me()) and 'self' or 'trade') end
    Q.GiveCorpse(item.l, to, yes, function(why)
        -- Ramassé entre-temps par le maître du butin (« Dans les sacs », ou à la main) : ce sera un échange
        if Q.FindInBags(item.l) then item.src = { kind = 'bag' }; return yes(Q.Same(to, Q.Me()) and 'self' or 'trade') end
        no(why)
    end, src.key)
end
--- Mode « Dans les sacs » : tout ce qui est en séance passe dans mes sacs, puis s'échange.
function Q.TakeAll()
    local s = Q.session
    if not s or not Q.IsMine(s) then return end
    for _, item in ipairs(s.items) do
        if item.src and item.src.kind == 'corpse' then
            Q.GiveCorpse(item.l, Q.Me(), function() item.src = { kind = 'bag' } end, function(why)
                Q.Print(Q.ChatLink(item.l) .. ' pas ramassé : ' .. why)
            end, item.src.key)
        end
    end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Objets ramassés par le maître du butin (sans maître du butin, ou butin de groupe) et proposés par les joueurs
-- ---------------------------------------------------------------------------------------------------------------------
local function selfLoot(text)
    text = Q.PlainText(text)
    if not text then return nil end
    for _, format in ipairs({ LOOT_ITEM_SELF or '', LOOT_ITEM_PUSHED_SELF or '', LOOT_ROLL_YOU_WON or '' }) do
        local head = format:match('^(.-)%%')
        if head and head ~= '' and text:sub(1, #head) == head then return text:match('(|c[^|]*|Hitem:.-|h.-|h|r)') or text:match('(|Hitem:.-|h.-|h)') end
    end
end
local recent = {}
Q.On('CHAT_MSG_LOOT', function(text)
    if not (Q.Handling() and Q.Settings().autoAdd) or Q.LootMethod() == 'master' then return end
    local link = selfLoot(text)
    if not link then return end
    local info = Q.Item(link)
    local id = info and info.id
    if not id or (recent[id] and Q.Clock() - recent[id] < 3) then return end -- « a gagné » puis « reçoit » : le même objet
    recent[id] = Q.Clock()
    Q.WaitItem(link, function(known)
        if known and wanted(link, known.quality or 0) and Q.AddPrep(link, { kind = 'bag' }) then Q.PrepReady() end
    end)
end)
--- Ajoute un objet à la main : lien, identifiant, ou « tout » (objets échangeables du sac).
function Q.AddByHand(text)
    if type(text) ~= 'string' or text == '' then return 0 end
    if text:lower() == 'tout' or text:lower() == 'sacs' then
        local n = 0
        for _, b in ipairs(Q.TradableItems(math.max(3, Q.Settings().minQuality - 1))) do
            if Q.AddPrep(b.link, { kind = 'bag' }) then n = n + 1 end
        end
        return n
    end
    local n = 0
    for link in text:gmatch('|c[^|]*|Hitem:.-|h.-|h|r') do if Q.AddPrep(link, { kind = 'bag' }) then n = n + 1 end end
    if n == 0 then
        local id = Q.ItemID(text)
        if id and Q.AddPrep(text:match('item:[%-%d:]+') or ('item:' .. id), { kind = 'bag' }) then n = 1 end
    end
    return n
end
--- Un joueur propose ses objets échangeables à celui qui dirige le butin.
function Q.Offer(text)
    local leader = Q.LootLeader()
    if not leader then return false, 'Il faut être en groupe.' end
    if Q.Same(leader, Q.Me()) then return false, 'Tu diriges le butin : /qloot ajouter.' end
    local links = {}
    for link in tostring(text or ''):gmatch('|c[^|]*|Hitem:.-|h.-|h|r') do links[#links + 1] = link end
    if #links == 0 then return false, 'Écris /qloot proposer puis Maj+clic sur l’objet.' end
    Q.Send({ t = 'mine', i = links }, leader)
    return true
end
Q.handlers.mine = function(d, sender)
    if not Q.Handling() or type(d.i) ~= 'table' then return end
    local n = 0
    for k, link in ipairs(d.i) do
        if k <= 10 and type(link) == 'string' and #link < 400 and Q.AddPrep(link, { kind = 'player' }, { owner = sender }) then n = n + 1 end
    end
    if n > 0 then Q.Print(Q.Name(sender) .. ' propose ' .. Q.Plural(n, 'objet') .. '.'); if Q.ShowPrep then Q.ShowPrep() end end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Butin de groupe : le raid passe, le chef prend
-- ---------------------------------------------------------------------------------------------------------------------
Q.On('START_LOOT_ROLL', function(rollID)
    rollID = Q.Plain(rollID)
    if not rollID or not Q.InRaid() or type(RollOnLoot) ~= 'function' then return end
    local leading = Q.Handling()
    local rules = leading and Q.Rules() or (Q.remote and Q.Same(Q.remote.ml, Q.LootLeader()) and Q.remote.rules)
    if not rules or not rules.groupLoot or (not leading and not (Q.Mine().groupPass and Q.Mine().enabled)) then return end
    if rules.groupLootGuild then
        local mates, all = 0, 0
        for _, p in ipairs(Q.Group()) do all = all + 1; if p.guild then mates = mates + 1 end end
        if mates * 5 < all * 4 then return end -- au moins 80 % de la guilde
    end
    local ok, _, name, _, quality, _, canNeed, canGreed = pcall(GetLootRollItemInfo, rollID)
    quality = ok and tonumber(Q.Plain(quality))
    if not quality or quality >= 5 or quality < 2 then return end -- un légendaire reste au choix de chacun
    local link = Q.PlainText(call('GetLootRollItemLink', rollID))
    if leading then
        local choice = Q.Plain(canNeed) and 1 or (Q.Plain(canGreed) and 2) or nil
        if choice then pcall(RollOnLoot, rollID, choice); Q.groupRolls = Q.groupRolls or {}; Q.groupRolls[rollID] = choice end
    else
        pcall(RollOnLoot, rollID, 0)
        if not Q.Mine().quietPass then Q.Print((link or 'Un objet') .. ' : passe automatique, le conseil le distribue.') end
    end
end)
Q.On('CONFIRM_LOOT_ROLL', function(rollID, rollType)
    if Q.groupRolls and Q.groupRolls[Q.Plain(rollID) or 0] == Q.Plain(rollType) then pcall(ConfirmLootRoll, rollID, rollType) end
end)

-- ---------------------------------------------------------------------------------------------------------------------
-- Plus tard
-- ---------------------------------------------------------------------------------------------------------------------
function Q.AddLater(item)
    local info = Q.Item(item.l) or {}
    local bag = Q.FindInBags(item.l)
    local at = item.t or Q.Now()
    local till = bag and bag.seconds and (Q.Now() + bag.seconds) or (info.bind == 1 and at + BOP_SECONDS) or at + LATER_SECONDS
    table.insert(QuinteLootDB.later, { link = item.l, boss = item.b, owner = item.o, zone = (Q.Zone()), at = at, till = till })
    Q.Print(Q.ChatLink(item.l) .. ' gardé pour plus tard (page Quinteloot, onglet Séance).')
    Q.Refresh('prep')
end
function Q.RemoveLater(n)
    if not QuinteLootDB.later[n] then return false end
    table.remove(QuinteLootDB.later, n)
    Q.Refresh('prep')
    return true
end
function Q.ClearLater() QuinteLootDB.later = {}; Q.Refresh('prep') end
--- Remet dans la préparation un objet gardé (n) ou tous.
function Q.RecallLater(n)
    local list = QuinteLootDB.later
    for k = #list, 1, -1 do
        if not n or k == n then
            local e = table.remove(list, k)
            local mine = not e.owner or Q.Same(e.owner, Q.Me())
            Q.AddPrep(e.link, { kind = mine and 'bag' or 'player' }, { boss = e.boss, at = e.at, owner = e.owner, later = false })
        end
    end
    if Q.ShowPrep then Q.ShowPrep() end
end
--- Rappel : objets gardés ou à échanger dont le délai finit dans moins de 20 min.
function Q.CheckLater()
    local now, soon = Q.Now(), {}
    for k = #QuinteLootDB.later, 1, -1 do
        local e = QuinteLootDB.later[k]
        if type(e) ~= 'table' or not Q.ItemID(e.link) or now > (tonumber(e.till) or 0) + 86400 then table.remove(QuinteLootDB.later, k)
        elseif now < e.till and e.till - now < 1200 and not e.told then e.told = true; soon[#soon + 1] = Q.ChatLink(e.link) end
    end
    for _, t in ipairs(QuinteLootDB.trades) do
        if type(t) == 'table' and t.till and now < t.till and t.till - now < 1200 and not t.told then t.told = true; soon[#soon + 1] = Q.ChatLink(t.link) end
    end
    if #soon > 0 then Q.Print('Moins de 20 min pour échanger : ' .. table.concat(soon, ', ')) end
end
table.insert(Q.starters, function()
    local function loop() Q.CheckLater(); Q.After(300, 'rappel des échanges', loop) end
    Q.After(20, 'rappel des échanges', loop)
end)
