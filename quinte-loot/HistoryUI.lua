local _, Q = ...
--[[
  Page Historique : recherche et filtres, détail d'une ligne (toutes les réponses si elles sont gardées), corrections,
  suppression, exports, imports et envoi à un joueur.
]]
local Core = Quintessence
local S, W = Core.Style, Q.W
local LIST_W, DETAIL_X, DETAIL_W = 700, 716, 362
local DAY = 86400
local CLASSES = { { 'WARRIOR', 'Guerrier' }, { 'PALADIN', 'Paladin' }, { 'HUNTER', 'Chasseur' }, { 'ROGUE', 'Voleur' }, { 'PRIEST', 'Prêtre' },
    { 'SHAMAN', 'Chaman' }, { 'MAGE', 'Mage' }, { 'WARLOCK', 'Démoniste' }, { 'DRUID', 'Druide' } }
local PERIODS = { { 0, 'Toutes les dates' }, { 1, 'Aujourd’hui' }, { 7, '7 jours' }, { 30, '30 jours' }, { 90, '90 jours' } }
local filter = { period = 0 }
local page, selected

local function query()
    local f = { text = filter.text, class = filter.class, response = filter.response, zone = filter.zone }
    if filter.period > 0 then f.since = Q.DayStart(Q.Now()) - (filter.period - 1) * DAY end
    return f
end
--- Montre la page filtrée sur un texte (« /qloot historique Nom »).
function Q.SearchHistory(text)
    filter = { period = 0, text = text ~= '' and text or nil }
    if page then page.search:SetText(text or '') end
end

local function exportMenu(owner)
    Core.PopupMenu.OpenContextMenu(owner, function(_, root)
        root:CreateTitle('Exporter les lignes affichées')
        for _, e in ipairs(Q.EXPORTS) do
            root:CreateButton(e[2], function()
                local list = Q.HistoryList(query())
                W.TextWindow('text', 'Export · ' .. e[2], Q.Plural(#list, 'ligne') .. '. Ctrl+C pour copier le texte sélectionné.', Q.Export(e[1], list))
            end)
        end
    end)
end
local function import()
    local f
    f = W.TextWindow('text', 'Importer un historique', 'Colle un export de Quinteloot (à réimporter, CSV, tableur) ou le CSV de RCLootCouncil. Les lignes déjà connues ne sont pas doublées.', '',
        { 'Importer', function(text)
            local list, bad = Q.ReadImport(text)
            if not list then return f.message:SetText(S.Color(bad, 'red')) end
            local new, known = Q.ImportHistory(list)
            f.message:SetText(Q.Plural(new, 'ligne ajoutée', 'lignes ajoutées') .. ', ' .. known .. ' déjà là' .. (bad > 0 and (', ' .. bad .. ' illisible(s)') or '') .. '.')
        end })
end
--- Liste de joueurs connectés de la guilde et du groupe (envois, corrections).
local function playerMenu(root, all, fn)
    local seen, list = {}, {}
    for _, p in ipairs(Q.Group()) do if p.online or all then seen[p.key] = true; list[#list + 1] = p end end
    for _, m in ipairs(Q.GuildMembers()) do if (m.online or all) and not seen[m.key] then list[#list + 1] = m end end
    table.sort(list, function(a, b) return a.name < b.name end)
    if root.SetScrollMode and #list > 18 then root:SetScrollMode(420) end
    local n = 0
    for _, p in ipairs(list) do if not Q.Same(p.name, Q.Me()) or all then n = n + 1; root:CreateButton(S.ClassText(Q.Name(p.name), p.class), function() fn(p.name) end) end end
    if n == 0 then root:CreateButton('Personne'):SetEnabled(false) end
end
Q.PlayerMenu = playerMenu
function Q.ShareMenu(owner, kind)
    Core.PopupMenu.OpenContextMenu(owner, function(_, root)
        root:CreateTitle(kind == 'history' and 'Envoyer l’historique à' or 'Envoyer mes réglages à')
        playerMenu(root, false, function(name) local ok, why = Q.OfferTo(name, kind); if not ok then Q.Print(why) end end)
    end)
end
local function winnerMenu(owner, h)
    Core.PopupMenu.OpenContextMenu(owner, function(_, root)
        root:CreateTitle('Vrai gagnant')
        playerMenu(root, true, function(name) Q.EditHistory(h.id, { winner = name }) end)
    end)
end
local function responseMenu(owner, h)
    Core.PopupMenu.OpenContextMenu(owner, function(_, root)
        root:CreateTitle('Réponse')
        for n, b in ipairs(Q.ButtonsFor(Q.Settings(), Q.ButtonGroup(Q.Settings(), h.item))) do
            root:CreateButton(Q.Paint(Q.Safe(b.text), b.color), function() Q.EditHistory(h.id, { response = b.text, color = b.color, answer = 'b' .. n }) end)
        end
        root:CreateDivider()
        for _, r in ipairs(Q.Settings().reasons) do root:CreateButton(Q.Paint(Q.Safe(r.text), r.color), function() Q.EditHistory(h.id, { response = r.text, color = r.color }) end) end
    end)
end

local function detail(h)
    local lines = {}
    local function add(label, value) if value and value ~= '' then lines[#lines + 1] = S.Color(label .. ' : ', 'muted') .. value end end
    add('Gagnant', S.ClassText(Q.Name(h.winner), h.class))
    add('Réponse', Q.Paint(Q.Safe(h.response), h.color or 'e8ebf2'))
    add('Date', date('%d/%m/%Y à %H:%M', h.time))
    add('Lieu', Q.Safe((h.zone or '') .. (h.boss and (' · ' .. h.boss) or '')))
    add('Votes', h.votes and tostring(h.votes))
    add('Note', h.note and Q.Safe(h.note))
    add('Apporté par', h.owner and Q.Name(h.owner))
    add('Maître du butin', h.ml and Q.Name(h.ml))
    for _, a in ipairs(h.all or {}) do
        if _ == 1 then lines[#lines + 1] = ' '; lines[#lines + 1] = S.Color('Toutes les réponses', 'gold') end
        if _ <= 14 then lines[#lines + 1] = Q.Name(a.n) .. ' : ' .. Q.Safe(a.r) .. ((a.v or 0) > 0 and (' (' .. Q.Plural(a.v, 'vote') .. ')') or '') end
    end
    return table.concat(lines, '\n')
end

local function values(field, all)
    return function()
        local list = { { false, all } }
        for _, v in ipairs(Q.HistoryValues(field)) do list[#list + 1] = { v, Q.Safe(v) } end
        return list
    end
end
local function refresh()
    local rows = Q.HistoryList(query())
    page.list:SetData(rows)
    page.count:SetText(Q.Plural(#rows, 'objet') .. (#rows < #QuinteLootDB.history and (' sur ' .. #QuinteLootDB.history) or ''))
    page.empty:SetShown(#rows == 0)
    page.empty:Set(#QuinteLootDB.history == 0 and 'Historique vide' or 'Aucun résultat',
        #QuinteLootDB.history == 0 and 'Les objets attribués par un conseil s’inscrivent ici.' or 'Élargis la recherche ou les filtres.')
    for _, w in ipairs(page.choices) do w:refresh() end
    page.clean:SetEnabled(#rows > 0)
    page.export:SetEnabled(#rows > 0)
    local h = selected and Q.FindHistory(selected)
    if not h then selected = nil end
    page.icon:SetItem(h and h.item)
    page.item:SetText(h and Q.ItemText(h.item) or 'Choisis une ligne')
    page.detail:SetText(h and detail(h) or 'Le détail, les réponses du raid et les corrections s’affichent ici.')
    for _, b in ipairs(page.actions) do b:SetShown(h ~= nil) end
end

local function create(p)
    page = p
    p.search = S.Input(p, 230, 'Joueur, objet, boss, note'); p.search:SetPoint('TOPLEFT', 0, 0)
    S.OnText(p.search, function(box) local t = box:GetText() or ''; filter.text = t ~= '' and t or nil; refresh() end)
    local function pick(field) return function(v) filter[field] = v or nil; p.list.offset = 0; refresh() end end
    local classes = { { false, 'Toutes les classes' } }
    for _, c in ipairs(CLASSES) do classes[#classes + 1] = { c[1], S.ClassText(c[2], c[1]) } end
    p.choices = {
        W.Choice(p, 240, 0, 150, classes, function() return filter.class or false end, pick('class')),
        W.Choice(p, 398, 0, 170, values('response', 'Toutes les réponses'), function() return filter.response or false end, pick('response')),
        W.Choice(p, 576, 0, 170, values('zone', 'Tous les lieux'), function() return filter.zone or false end, pick('zone')),
        W.Choice(p, 754, 0, 150, PERIODS, function() return filter.period end, function(v) filter.period = v; p.list.offset = 0; refresh() end),
    }
    p.count = W.Text(p, 914, -6, 164, S.size.sm, S.colors.muted, 'RIGHT')
    p.list = W.List(p, 0, -38, LIST_W, 18 * 29, 29, function(row)
        row.date = S.Text(row, S.size.sm, S.colors.muted); row.date:SetPoint('LEFT', 8, 0); row.date:SetWidth(78)
        row.icon = W.ItemIcon(row, 22); row.icon:SetPoint('LEFT', 90, 0)
        row.item_ = S.Text(row, S.size.md); row.item_:SetPoint('LEFT', 120, 0); row.item_:SetWidth(236)
        row.winner = S.Text(row, S.size.md); row.winner:SetPoint('LEFT', 362, 0); row.winner:SetWidth(140)
        row.response = S.Text(row, S.size.md); row.response:SetPoint('LEFT', 508, 0); row.response:SetWidth(176)
        row:SetScript('OnClick', function(self) selected = self.item.id; refresh() end)
    end, function(row, h)
        row:SetSelected(selected == h.id)
        row.date:SetText(date('%d/%m/%y', h.time))
        row.icon:SetItem(h.item)
        row.item_:SetText(Q.ItemText(h.item))
        row.winner:SetText(S.ClassText(Q.Name(h.winner), h.class))
        row.response:SetText(Q.Paint(Q.Safe(h.response), h.color or '94a1b8'))
    end)
    p.empty = S.Empty(p, 400, 'Interface\\Icons\\INV_Scroll_03'); p.empty:SetPoint('TOPLEFT', 150, -200)
    local box = S.Box(p, S.colors.panel, S.colors.line); box:SetPoint('TOPLEFT', DETAIL_X, -38); box:SetSize(DETAIL_W, 522)
    p.icon = W.ItemIcon(box, 36); p.icon:SetPoint('TOPLEFT', 12, -12)
    p.item = W.Text(box, 56, -21, DETAIL_W - 66, S.size.lg)
    p.detail = W.Text(box, 12, -58, DETAIL_W - 24, S.size.md); p.detail:SetHeight(368); p.detail:SetWordWrap(true)
    S.Call(p.detail, 'SetJustifyV', 'TOP'); S.Call(p.detail, 'SetSpacing', 4)
    local function on(fn) return function(b) local h = selected and Q.FindHistory(selected); if h then fn(h, b) end end end
    p.note = W.Field(box, 12, -434, DETAIL_W - 24, 'Corriger la note, puis Entrée', 120)
    p.note.onEnter = function(text) local h = selected and Q.FindHistory(selected); if h then Q.EditHistory(h.id, { note = text }); p.note:Set('') end end
    p.actions = {
        W.Button(box, 'Changer le gagnant', 12, -466, 165, on(function(h, b) winnerMenu(b, h) end)),
        W.Button(box, 'Changer la réponse', 185, -466, 165, on(function(h, b) responseMenu(b, h) end)),
        W.Button(box, 'Supprimer la ligne', 185, -494, 165, on(function(h)
            W.Ask('delete', 'Supprimer la ligne', Q.ItemText(h.item) .. ' pour ' .. Q.Name(h.winner) .. '. Seulement chez toi, définitif.', { { 'Supprimer', function() Q.DeleteHistory(h.id) end, 'danger' }, { 'Annuler' } })
        end), 'danger'),
        W.Button(box, 'Mettre dans le chat', 12, -494, 165, on(function(h) Core.LinkItem(Q.ChatLink(h.item)) end)),
        p.note,
    }
    p.export = W.Button(p, 'Exporter', 0, -574, 120, function() exportMenu(p.export) end, 'primary', 28)
    W.Button(p, 'Importer', 128, -574, 120, import, 'ghost', 28)
    p.send = W.Button(p, 'Envoyer à un joueur', 256, -574, 170, function() Q.ShareMenu(p.send, 'history') end, 'ghost', 28)
    p.clean = W.Button(p, 'Supprimer les lignes affichées', 716, -574, 230, function()
        local f = query()
        local n = #Q.HistoryList(f)
        W.Ask('delete', 'Supprimer des lignes', Q.Plural(n, 'ligne affichée sera supprimée', 'lignes affichées seront supprimées') .. ' de ton historique, définitivement.',
            { { 'Supprimer', function() Q.DeleteHistoryList(f) end }, { 'Annuler' } })
    end, 'danger', 28)
    return refresh
end
Q.AddPage({ id = 'history', label = 'Historique', w = 100, create = create })
