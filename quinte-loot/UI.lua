local _, Q = ...
--[[
  Page Quinteloot du conteneur : onglets Séance et Qui a l'addon, plus ceux de HistoryUI.lua et SettingsUI.lua, l'accueil
  et les commandes /qloot. Les fenêtres de séance (réponse, conseil, préparation) sont à part : ResponseUI, CouncilUI, PrepUI.
]]
local Core = Quintessence
local S, W = Core.Style, Q.W
local WIDTH, HEIGHT, TOP = 1078, 658, -44
local panel, current

--- Les réglages du conseil se montrent à qui dirige le butin, aux officiers et à qui le demande.
function Q.SeesLeaderPages()
    return Q.Mine().leaderTabs or Q.active or (Q.InGroup() and Q.IsLootLeader()) or (Core.Announce and Core.Announce.IsOfficer and Core.Announce.IsOfficer()) or false
end

local function left(till)
    if not till then return '' end
    local s = till - Q.Now()
    if s <= 0 then return S.Color('Trop tard', 'danger') end
    local text = s >= 3600 and (math.floor(s / 3600) .. ' h ' .. math.floor(s % 3600 / 60)) or (math.ceil(s / 60) .. ' min')
    return S.Color(text, s < 1200 and 'warning' or 'muted')
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Séance
-- ---------------------------------------------------------------------------------------------------------------------
local function sessionPage(p)
    local box = S.Box(p, S.colors.panel, S.colors.line); box:SetPoint('TOPLEFT', 0, 0); box:SetSize(WIDTH, 112)
    p.title = W.Text(box, 16, -14, 700, S.size.xl)
    p.text = W.Text(box, 16, -38, 1040, S.size.md, S.colors.muted)
    local function on(fn) return function() p.message:SetText(''); local ok, why = fn(); if ok == false and why then p.message:SetText(S.Color(why, 'red')) end end end
    p.buttons = {
        { b = W.Button(box, 'Rouvrir ma réponse', 0, 0, 160, on(function() Q.ShowResponse(true) end), 'primary', 28), show = function() return #Q.OpenGroups() > 0 end },
        { b = W.Button(box, 'Tableau du conseil', 0, 0, 160, on(Q.ShowCouncil), 'primary', 28), show = function() return (Q.session and Q.SessionRole()) or (not Q.session and Q.lastSession and Q.SessionRole(Q.lastSession)) end },
        { b = W.Button(box, 'Préparer une séance', 0, 0, 170, on(Q.ShowPrep), 'primary', 28), show = function() return Q.active end },
        { b = W.Button(box, 'Diriger le butin de ce groupe', 0, 0, 220, on(function() Q.Activate(true) end), 'primary', 28), show = function() return not Q.active and Q.InGroup() and Q.IsLootLeader() end },
        { b = W.Button(box, 'Passer en maître du butin', 0, 0, 190, on(function() if not Q.SetMasterLoot() then return false, 'Le jeu a refusé.' end end), 'ghost', 28),
            show = function() return Q.active and Q.LootMethod() ~= 'master' and Q.Ask(UnitIsGroupLeader, 'player') end },
        { b = W.Button(box, 'Ne plus diriger', 0, 0, 130, on(function() Q.Activate(false) end), 'ghost', 28), show = function() return Q.active and not Q.session end },
        { b = W.Button(box, 'Séance de test', 0, 0, 130, on(function() Q.StartTest() end), 'ghost', 28), show = function() return not Q.session end },
        { b = W.Button(box, 'Fermer la séance de test', 0, 0, 180, on(Q.EndSession), 'ghost', 28), show = function() return Q.session and Q.session.test end },
    }
    p.message = W.Text(box, 16, -94, 1040, S.size.sm)
    -- Objets de la séance
    W.Heading(p, 0, -128, 'Objets de la séance')
    p.items = W.List(p, 0, -148, 528, 13 * 34, 34, function(row)
        row.icon = W.ItemIcon(row, 28); row.icon:SetPoint('LEFT', 6, 0)
        row.name = S.Text(row, S.size.md); row.name:SetPoint('TOPLEFT', 42, -3); row.name:SetWidth(280)
        row.info = S.Text(row, S.size.sm, S.colors.muted); row.info:SetPoint('TOPLEFT', 42, -18); row.info:SetWidth(280)
        row.state = S.Text(row, S.size.md, S.colors.text, 'RIGHT'); row.state:SetPoint('RIGHT', -8, 0); row.state:SetWidth(180)
        row:SetScript('OnClick', function(self) if Q.SessionRole() then Q.tab = self.item; Q.ShowCouncil() end end)
    end, function(row, i)
        local s = Q.session
        local item = s.items[i]
        row.icon:SetItem(item.l)
        row.name:SetText(Q.ItemText(item.l))
        row.info:SetText(Q.ItemType(item.l) .. (item.b and (' · ' .. Q.Safe(item.b)) or ''))
        local mine = s.cand[Q.Key(Q.Me())]
        local text, color = Q.Response(s.rules, Q.GroupOf(s, i), mine and Q.Shown(mine, i) or 'none')
        row.state:SetText(item.award and (S.Color('Pour ', 'muted') .. Q.Name(item.award.w)) or item.later and S.Color('Plus tard', 'warning') or Q.Paint(Q.Safe(text), color))
    end)
    p.noItems = S.Empty(p, 440, 'Interface\\Icons\\INV_Misc_Bag_10', 'Pas de séance en cours', 'La fenêtre de réponse s’ouvre toute seule quand le maître du butin ouvre une séance.')
    p.noItems:SetPoint('TOPLEFT', 40, -260)
    -- À échanger
    W.Heading(p, 550, -128, 'À échanger')
    p.trades = W.List(p, 550, -148, 528, 6 * 34, 34, function(row)
        row.icon = W.ItemIcon(row, 28); row.icon:SetPoint('LEFT', 6, 0)
        row.name = S.Text(row, S.size.md); row.name:SetPoint('TOPLEFT', 42, -3); row.name:SetWidth(260)
        row.info = S.Text(row, S.size.sm); row.info:SetPoint('TOPLEFT', 42, -18); row.info:SetWidth(260)
        row.trade = W.Button(row, 'Échanger', 318, -4, 90, function() p.message:SetText(''); local ok, why = Q.StartTrade(row.item.t.to); if not ok then p.message:SetText(S.Color(why, 'red')) end end, 'ghost', 24)
        row.remove = W.Button(row, 'Retirer', 414, -4, 90, function() Q.RemoveTrade(row.item.n) end, 'ghost', 24)
    end, function(row, e)
        row.icon:SetItem(e.t.link)
        row.name:SetText(Q.ItemText(e.t.link))
        local near = Q.TradeRange(e.t.to)
        row.info:SetText(S.ClassText(Q.Name(e.t.to), e.t.class) .. (near and S.Color(' · à portée', 'success') or '') .. '  ' .. left(e.t.till))
    end)
    p.noTrades = W.Note(p, 550, -152, 520, 'Aucun échange à faire.')
    -- Plus tard
    W.Heading(p, 550, -368, 'Gardés pour plus tard')
    p.later = W.List(p, 550, -388, 528, 5 * 34, 34, function(row)
        row.icon = W.ItemIcon(row, 28); row.icon:SetPoint('LEFT', 6, 0)
        row.name = S.Text(row, S.size.md); row.name:SetPoint('TOPLEFT', 42, -3); row.name:SetWidth(260)
        row.info = S.Text(row, S.size.sm, S.colors.muted); row.info:SetPoint('TOPLEFT', 42, -18); row.info:SetWidth(260)
        row.recall = W.Button(row, 'Reprendre', 318, -4, 90, function() Q.RecallLater(row.item.n) end, 'ghost', 24)
        row.remove = W.Button(row, 'Retirer', 414, -4, 90, function() Q.RemoveLater(row.item.n) end, 'ghost', 24)
    end, function(row, e)
        row.icon:SetItem(e.e.link)
        row.name:SetText(Q.ItemText(e.e.link))
        row.info:SetText(Q.Safe(e.e.boss or e.e.zone or '') .. '  ' .. left(e.e.till))
    end)
    p.noLater = W.Note(p, 550, -392, 520, 'Aucun objet gardé.')
    p.all = W.Button(p, 'Tout reprendre', 550, -568, 140, function() Q.RecallLater() end)
    return function()
        local s = Q.session
        local method = Q.LootMethod()
        local leader = Q.LootLeader()
        if s then
            local given = 0
            for _, item in ipairs(s.items) do if item.award then given = given + 1 end end
            p.title:SetText((s.test and 'Séance de test' or 'Séance') .. ' de ' .. Q.Name(s.ml))
            local role = Q.SessionRole()
            p.text:SetText(Q.Plural(#s.items, 'objet') .. ', ' .. Q.Plural(given, 'attribué') .. '. ' .. (Q.IsMine(s) and 'Tu diriges cette séance.' or role and ('Ton rôle au conseil : ' .. Q.CouncilRoleLabel(role) .. '.') or 'Tu réponds pour les objets qui t’intéressent.'))
        elseif not Q.InGroup() then
            p.title:SetText('Tu n’es pas en groupe')
            p.text:SetText('Essaie « Séance de test » : des joueurs simulés répondent et votent, rien n’est noté.')
        else
            p.title:SetText(Q.active and 'Tu diriges le butin de ce groupe' or leader and ('Butin dirigé par ' .. Q.Name(leader)) or 'Personne ne dirige le butin')
            p.text:SetText('Mode de butin : ' .. (Q.METHOD_LABELS[method] or 'inconnu') .. '.' .. (Q.active and #Q.prep > 0 and (' ' .. Q.Plural(#Q.prep, 'objet') .. ' en préparation.') or ''))
        end
        local x = 16
        for _, def in ipairs(p.buttons) do
            local ok = def.show() and true or false
            def.b:SetShown(ok)
            if ok then def.b:ClearAllPoints(); def.b:SetPoint('TOPLEFT', x, -60); x = x + def.b:GetWidth() + 8 end
        end
        local items, trades, later = {}, {}, {}
        for i in ipairs(s and s.items or {}) do items[i] = i end
        for n, t in ipairs(QuinteLootDB.trades) do trades[n] = { n = n, t = t } end
        for n, e in ipairs(QuinteLootDB.later) do later[n] = { n = n, e = e } end
        p.items:SetData(items); p.trades:SetData(trades); p.later:SetData(later)
        p.noItems:SetShown(#items == 0); p.noTrades:SetShown(#trades == 0); p.noLater:SetShown(#later == 0)
        p.all:SetShown(#later > 0)
    end
end
table.insert(Q.pages, 1, { id = 'session', label = 'Séance', w = 80, create = sessionPage })

-- ---------------------------------------------------------------------------------------------------------------------
-- Qui a l'addon
-- ---------------------------------------------------------------------------------------------------------------------
local STATE = { ok = { 'À jour', 'success' }, old = { 'Version plus ancienne', 'warning' }, off = { 'Addon coupé', 'warning' }, none = { 'Pas de réponse', 'danger' },
    offline = { 'Déconnecté', 'muted' }, wait = { 'Question envoyée…', 'muted' } }
table.insert(Q.pages, 3, { id = 'versions', label = 'Qui a l’addon', w = 120, create = function(p)
    p.count = W.Text(p, 0, -6, 700, S.size.lg)
    W.Button(p, 'Demander au groupe', 898, 0, 180, function() Q.AskVersions() end, 'primary', 28)
    p.list = W.List(p, 0, -44, WIDTH, 18 * 28, 28, function(row)
        row.name = S.Text(row, S.size.md); row.name:SetPoint('LEFT', 8, 0); row.name:SetWidth(260)
        row.rank = S.Text(row, S.size.md, S.colors.muted); row.rank:SetPoint('LEFT', 280, 0); row.rank:SetWidth(200)
        row.v = S.Text(row, S.size.md); row.v:SetPoint('LEFT', 490, 0); row.v:SetWidth(100)
        row.state = S.Text(row, S.size.md); row.state:SetPoint('LEFT', 600, 0); row.state:SetWidth(300)
    end, function(row, r)
        row.name:SetText(S.ClassText(Q.Name(r.name), r.class))
        row.rank:SetText(Q.Safe(r.rank or ''))
        row.v:SetText(Q.Safe(r.v or ''))
        row.state:SetText(S.Color(STATE[r.state][1], STATE[r.state][2]))
    end)
    p.empty = S.Empty(p, 480, 'Interface\\Icons\\INV_Misc_Spyglass_02', 'Tu n’es pas en groupe', 'En groupe, cette page dit qui peut répondre dans la fenêtre de Quinteloot.')
    p.empty:SetPoint('TOPLEFT', 300, -200)
    W.Note(p, 0, -560, WIDTH, 'Un joueur sans l’addon répond par chuchotement au maître du butin. Pour les versions de toute la guilde : /quinte versions.')
    return function()
        local rows, newest = Q.VersionRows()
        local ready = 0
        for _, r in ipairs(rows) do if r.state == 'ok' or r.state == 'old' then ready = ready + 1 end end
        p.list:SetData(rows)
        p.empty:SetShown(#rows == 0)
        p.count:SetText(#rows > 0 and (Q.Plural(ready, 'joueur') .. ' sur ' .. #rows .. ' avec Quinteloot, dernière version ' .. Q.Safe(newest)) or '')
    end
end, open = function() if Q.InGroup() and (not Q.askedAt or Q.Clock() - Q.askedAt > 30) then Q.AskVersions() end end })

-- ---------------------------------------------------------------------------------------------------------------------
-- Fenêtre du conteneur
-- ---------------------------------------------------------------------------------------------------------------------
local refreshers, frames = {}, {}
local function draw()
    if not panel or not panel:IsVisible() then return end
    local leader = Q.SeesLeaderPages()
    for _, def in ipairs(Q.pages) do
        if def.leader then
            panel.tabs.buttons[def.id]:SetShown(leader and true or false)
            if not leader and current == def.id then return panel.tabs:Select('session') end
        end
    end
    panel.tabs:SetBadge('session', #Q.OpenGroups() + #QuinteLootDB.trades)
    if refreshers[current] then Q.Run('page ' .. current, refreshers[current]) end
end
local function show(id)
    current = id
    for _, def in ipairs(Q.pages) do
        if def.id == id and not frames[id] then
            local f = CreateFrame('Frame', nil, panel)
            f:SetPoint('TOPLEFT', 0, TOP); f:SetSize(WIDTH, HEIGHT + TOP)
            frames[id] = f
            Q.Run('page ' .. id, function() refreshers[id] = def.create(f) end)
        end
        if frames[def.id] then frames[def.id]:SetShown(def.id == id) end
        if def.id == id and def.open then Q.Run('page ' .. id, def.open) end
    end
    draw()
end
local function create(parent)
    panel = CreateFrame('Frame', nil, parent)
    panel:SetSize(WIDTH, HEIGHT)
    panel.tabs = S.Tabs(panel, Q.pages, show, { module = 'loot' })
    panel.tabs:Select('session')
    return panel
end
--- Ouvre la page de l'addon sur un onglet.
function Q.OpenPage(id)
    Core.UI.Open('loot')
    if panel and id and panel.tabs.buttons[id] and panel.tabs.buttons[id]:IsShown() then panel.tabs:Select(id) end
end
Q.OnView('page', draw)
Core:RegisterModule({
    id = 'loot', title = 'Quinteloot', order = 42, icon = 'Interface\\Icons\\INV_Misc_Bag_10', version = Q.version, width = WIDTH, height = HEIGHT, section = 'guilde',
    create = create,
    refresh = function() if Q.ready then draw() end end,
    summary = function()
        if not Q.ready then return nil end
        local n = #QuinteLootDB.trades
        if Q.session then return 'Séance de ' .. Q.Name(Q.session.ml) .. ' en cours' end
        return n > 0 and (Q.Plural(n, 'objet') .. ' à échanger') or 'Conseil de butin'
    end,
    home = function()
        if not Q.ready then return nil end
        local out, todo = {}, {}
        local open = #Q.OpenGroups()
        if open > 0 then
            out.alert = { text = 'Conseil de butin : ' .. Q.Plural(open, 'objet attend ta réponse', 'objets attendent ta réponse'), button = 'Répondre', action = function() Q.ShowResponse(true) end }
        end
        for _, t in ipairs(QuinteLootDB.trades) do
            if #todo < 3 then todo[#todo + 1] = { text = 'Échanger ' .. Q.ItemText(t.link) .. ' avec ' .. Q.Name(t.to), tone = 'warning', order = 12, action = function() Q.OpenPage('session') end } end
        end
        if #todo > 0 then out.todo = todo end
        return next(out) and out or nil
    end,
})

-- ---------------------------------------------------------------------------------------------------------------------
-- Commandes
-- ---------------------------------------------------------------------------------------------------------------------
local function tell(ok, why) if ok == false and why then Q.Print(why) end end
Q.Command({ 'conseil', 'council', 'open' }, 'conseil : tableau du conseil', function() tell(Q.ShowCouncil()) end)
Q.Command({ 'reponse', 'réponse' }, 'reponse : rouvrir ma fenêtre de réponse', function() if not Q.ShowResponse(true) then Q.Print('Aucun objet n’attend ta réponse.') end end)
Q.Command({ 'ajouter', 'add' }, 'ajouter [objets] : préparer une séance (« tout » = objets échangeables du sac)', function(rest)
    if not Q.InGroup() or not Q.IsLootLeader() then return Q.Print('Réservé à celui qui dirige le butin. Pour proposer un objet : /qloot proposer.') end
    if rest ~= '' and Q.AddByHand(rest) == 0 then Q.Print('Aucun objet à ajouter.') end
    Q.ShowPrep()
end)
Q.Command({ 'proposer' }, 'proposer [objets] : proposer un objet au conseil', function(rest)
    local ok, why = Q.Offer(rest)
    Q.Print(ok and 'Proposé à celui qui dirige le butin.' or why)
end)
Q.Command({ 'historique', 'history' }, 'historique [texte] : historique du butin', function(rest) Q.SearchHistory(rest); Q.OpenPage('history'); Q.SearchHistory(rest) end)
Q.Command({ 'versions', 'version' }, 'versions : qui a l’addon dans le groupe', function() Q.OpenPage('versions') end)
Q.Command({ 'reglages', 'réglages', 'config', 'options' }, 'reglages : réglages du conseil', function() Q.OpenPage(Q.SeesLeaderPages() and 'council' or 'mine') end)
Q.Command({ 'test' }, 'test [nombre] : séance de test', function(rest) Q.StartTest(rest) end)
Q.Command({ 'diriger', 'start' }, 'diriger : utiliser Quinteloot pour le butin de ce groupe', function()
    if not Q.InGroup() or not Q.IsLootLeader() then return Q.Print('Tu ne diriges pas le butin de ce groupe.') end
    Q.Activate(true)
end)
Q.Command({ 'arreter', 'arrêter', 'stop' }, 'arreter : ne plus diriger le butin de ce groupe', function()
    if Q.session and Q.IsMine() then return Q.Print('Termine d’abord la séance en cours.') end
    Q.Activate(false); Q.Print('Quinteloot ne dirige plus le butin de ce groupe.')
end)
Q.Command({ 'finir', 'end' }, 'finir : terminer la séance', function()
    if not Q.session then return Q.Print('Aucune séance en cours.') end
    if not Q.CanLead(Q.session) then return Q.Print('Réservé au maître du butin et à ses adjoints.') end
    tell(Q.Order({ k = 'close' }))
end)
Q.Command({ 'fenetres', 'fenêtres' }, 'fenetres : remettre les fenêtres au centre', function() W.ResetWindows() end)
Q.Command({ 'accepter' }, 'accepter : accepter l’envoi proposé', function() if Q.windows.share then Q.windows.share:Hide() end; Q.AnswerOffer(true) end)
Q.Command({ 'refuser' }, 'refuser : refuser l’envoi proposé', function() if Q.windows.share then Q.windows.share:Hide() end; Q.AnswerOffer(false) end)
