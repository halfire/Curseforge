local _, Q = ...
--[[
  Échanges après attribution : QuinteLootDB.trades = { { link, to, class, at, till, hist, of } … } (of = séance/objet).
  La liste est chez celui qui a l'objet : le maître du butin, ou le joueur qui l'a proposé ou déjà reçu (Q.HolderTrade). Un
  échange fait par un joueur est dit au maître du butin (« gave »), qui sait alors où est l'objet s'il change d'avis.
  La fenêtre d'échange ouverte avec un gagnant reçoit ses objets toute seule (option), l'échange terminé vide la liste.
  Le nom du partenaire peut être secret : on prend alors le joueur choisi dans notre liste.
]]
local MAX_SLOTS = 6
local asked            -- nom choisi dans la liste (Q.StartTrade)
local trade            -- échange en cours : { name, given = { liens posés } }

function Q.TradeKey(s, i) return tostring(s.id) .. '/' .. i end
function Q.AddTrade(item, c, hist, of)
    local bag = Q.FindInBags(item.l)
    table.insert(QuinteLootDB.trades, { link = item.l, to = c.name, class = c.class, at = Q.Now(), hist = hist, of = of,
        till = bag and bag.seconds and Q.Now() + bag.seconds or nil })
    Q.Refresh('trades')
end
local function find(link, name)
    for n, t in ipairs(QuinteLootDB.trades) do
        if Q.ItemKey(t.link) == Q.ItemKey(link) and (not name or Q.Same(t.to, name)) then return n, t end
    end
end
function Q.HasTrade(link, name) return find(link, name) ~= nil end
--- Attribution changée : l'échange prévu avec l'ancien gagnant n'a plus lieu.
function Q.CancelTrade(link, name)
    local n = find(link, name)
    if n then table.remove(QuinteLootDB.trades, n); Q.Refresh('trades') end
end
--- L'objet i est chez un joueur, pas chez le maître du butin : ce joueur prépare l'échange avec le gagnant. before = gagnant
--- d'avant (l'échange prévu avec lui n'a plus lieu ; s'il est déjà fait, l'objet n'est plus ici).
function Q.HolderTrade(s, i, holder, before, hist)
    local item, of = s.items[i], Q.TradeKey(s, i)
    local winner, pending = item.award.w, false
    for n = #QuinteLootDB.trades, 1, -1 do
        if QuinteLootDB.trades[n].of == of then table.remove(QuinteLootDB.trades, n); pending = true end
    end
    Q.Refresh('trades')
    if not holder or not Q.Same(holder, Q.Me()) or Q.Same(winner, Q.Me()) then return end
    if before and not Q.Same(before, Q.Me()) and not pending and not Q.FindInBags(item.l) then return end
    local c = s.cand[Q.Key(winner)]
    Q.AddTrade(item, { name = winner, class = c and c.class }, hist, of)
    Q.Print('Le conseil donne ' .. Q.ChatLink(item.l) .. ' à ' .. Q.Name(winner) .. ' : c’est toi qui l’as, à toi de l’échanger (page Séance).')
end
--- Retour après une absence : une attribution manquée d'un objet que j'ai proposé et que j'ai encore.
function Q.MissedTrades(s, old)
    if s.test then return end
    for i, item in ipairs(s.items) do
        local known = old and old.id == s.id and old.items[i] and old.items[i].award
        if item.award and item.o and not known and Q.Same(item.o, Q.Me()) and Q.FindInBags(item.l) then Q.HolderTrade(s, i, item.o) end
    end
end
function Q.RemoveTrade(n) table.remove(QuinteLootDB.trades, n); Q.Refresh('trades') end
function Q.TradesFor(name)
    local out = {}
    for _, t in ipairs(QuinteLootDB.trades) do if Q.Same(t.to, name) then out[#out + 1] = t end end
    return out
end
--- Le gagnant est-il à portée d'échange ? true, false, ou nil si on ne sait pas.
function Q.TradeRange(name)
    local p = Q.FindInGroup(name)
    if not p then return false end
    if Q.InCombat() then return nil end -- (question refusée par le jeu en combat)
    return Q.Ask(CheckInteractDistance, p.unit, 2)
end
function Q.StartTrade(name)
    local p = Q.FindInGroup(name)
    if not p then return false, Q.Name(name) .. ' n’est pas dans le groupe.' end
    if Q.InCombat() then return false, 'Attends la fin du combat.' end
    asked = p.name
    if type(InitiateTrade) == 'function' then pcall(InitiateTrade, p.unit) end
    return true
end

--- Pose dans la fenêtre d'échange les objets dus à ce joueur, un tous les dixièmes de seconde.
function Q.FillTrade()
    if not trade or not trade.name then return 0 end
    local used, jobs = {}, {}
    for _, t in ipairs(Q.TradesFor(trade.name)) do
        local b = #jobs < MAX_SLOTS and Q.FindInBags(t.link, used)
        if b then used[b.bag .. ':' .. b.slot] = true; jobs[#jobs + 1] = b end
    end
    local mine = trade
    local function put(n)
        local b = jobs[n]
        if not b or trade ~= mine then return end
        if C_Container and C_Container.PickupContainerItem and type(ClickTradeButton) == 'function' and not Q.Ask(GetCursorInfo) then
            pcall(C_Container.PickupContainerItem, b.bag, b.slot)
            pcall(ClickTradeButton, n)
        end
        Q.After(0.1, 'objet échangé', function() put(n + 1) end)
    end
    put(1)
    return #jobs
end

Q.On('TRADE_SHOW', function()
    local name = Q.UnitName('NPC')
    trade = { name = name or asked, given = {} }
    asked = nil
    local due = trade.name and Q.TradesFor(trade.name) or {}
    local s = Q.session
    if #due == 0 then
        if s and Q.IsMine(s) and Q.Settings().blockTrades and not s.test and type(CancelTrade) == 'function' then
            pcall(CancelTrade)
            Q.Print('Échange refusé pendant la séance de butin (Règles).')
        end
        return
    end
    local mode = Q.Mine().autoTrade
    if mode == 'always' then Q.After(0.2, 'échange', Q.FillTrade)
    elseif mode == 'ask' and Q.AskTrade then Q.AskTrade(trade.name, due) end
end)
Q.On('TRADE_ACCEPT_UPDATE', function(mine, theirs)
    if not trade or (Q.Plain(mine) ~= 1 and Q.Plain(theirs) ~= 1) then return end
    trade.given = {}
    for n = 1, MAX_SLOTS do
        local link = Q.PlainText(Q.Ask(GetTradePlayerItemLink, n))
        if link then trade.given[#trade.given + 1] = link end
    end
end)
-- L'objet de la séance en cours a changé de sacs (of = Q.TradeKey) : le maître du butin retient chez qui il est.
local function moved(of, to, giver)
    local s = Q.session
    if not s or not of or not to or not Q.IsMine(s) then return end
    for i, item in ipairs(s.items) do
        if Q.TradeKey(s, i) == of and Q.Same(item.holder or item.o or s.ml, giver) then item.holder = to end
    end
end
local function tell(link, to, of, wanted)
    if Q.IsLootLeader() then return moved(of, to, Q.Me()) end
    local leader = Q.LootLeader()
    if leader and to then Q.Send({ t = 'gave', l = link, to = to, of = of, w = wanted }, leader) end
end
Q.handlers.gave = function(d, sender)
    local to, wanted = Q.CleanText(d.to, 60), Q.CleanText(d.w, 60)
    if not Q.IsLootLeader() or not to or to == '' or type(d.l) ~= 'string' or #d.l > 400 or not Q.ItemID(d.l) then return end
    moved(type(d.of) == 'string' and d.of or nil, to, sender)
    if wanted then Q.Print('Attention : ' .. Q.Name(sender) .. ' a donné ' .. Q.ChatLink(d.l) .. ' à ' .. Q.Name(to) .. ', mais c’était pour ' .. Q.Name(wanted) .. '.')
    elseif Q.Mine().tradeNews then Q.Print(Q.Name(sender) .. ' a remis ' .. Q.ChatLink(d.l) .. ' à ' .. Q.Name(to) .. '.') end
end
--- L'échange a abouti : les objets donnés quittent la liste, un objet donné au mauvais joueur est signalé.
function Q.TradeDone()
    local t = trade
    if not t then return end
    for _, link in ipairs(t.given) do
        local n = t.name and find(link, t.name)
        if n then
            local done = table.remove(QuinteLootDB.trades, n)
            Q.Print(Q.ChatLink(link) .. ' remis à ' .. Q.Name(t.name) .. '.')
            tell(link, t.name, done.of)
        else
            local _, other = find(link)
            if other then tell(link, t.name, other.of, other.to) end
            if other then Q.Print('Attention : ' .. Q.ChatLink(link) .. ' était pour ' .. Q.Name(other.to) .. ', pas pour ' .. Q.Name(t.name or 'ce joueur') .. '.') end
        end
    end
    t.given = {}
    Q.Refresh('trades')
end
Q.On('UI_INFO_MESSAGE', function(_, text)
    text = Q.PlainText(text)
    if text and trade and text == ERR_TRADE_COMPLETE then Q.TradeDone() end
end)
Q.On('TRADE_CLOSED', function()
    if Q.CloseTradeAsk then Q.CloseTradeAsk() end
    local mine = trade
    Q.After(1, 'fin d’échange', function() if trade == mine then trade = nil end end)
end)
