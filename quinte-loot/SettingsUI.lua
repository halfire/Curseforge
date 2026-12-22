local _, Q = ...
--[[
  Pages de réglages : Mes options (tout le monde), puis Conseil, Réponses, Règles et Annonces (qui dirige le butin).
  Chaque élément se relit au rafraîchissement ; un changement part au raid deux secondes après (Q.QueueRules).
]]
local Core = Quintessence
local S, W = Core.Style, Q.W

local heading = W.Heading
local function rule(key) return function() return Q.Settings()[key] end, function(v) Q.SetRule(key, v) end end
local function mine(key) return function() return Q.Mine()[key] end, function(v) Q.SetMine(key, v) end end

--- Suite d'éléments reliés à des réglages, posés de haut en bas dans une colonne.
local function column(p, x, width, bind)
    local col = { y = 0, items = {} }
    function col:title(text) if self.y < 0 then self.y = self.y - 12 end; heading(p, x, self.y, text); self.y = self.y - 22 end
    function col:check(key, text, help) local get, set = bind(key); table.insert(self.items, W.Check(p, x, self.y, width, text, get, set, help)); self.y = self.y - 25 end
    function col:choice(key, text, items)
        local get, set = bind(key)
        W.Text(p, x, self.y - 6, width - 170, S.size.md):SetText(text)
        table.insert(self.items, W.Choice(p, x + width - 166, self.y, 166, items, get, set)); self.y = self.y - 32
    end
    function col:stepper(key, text, step, format)
        local get, set = bind(key)
        W.Text(p, x, self.y - 6, width - 170, S.size.md):SetText(text)
        table.insert(self.items, W.Stepper(p, x + width - 166, self.y, 166, step, get, set, format)); self.y = self.y - 32
    end
    function col:field(key, hint, max)
        local get, set = bind(key)
        local f = W.Field(p, x, self.y, width, hint, max or 200, set)
        function f:refresh() self:Sync(get()) end
        table.insert(self.items, f); self.y = self.y - 32
        return f
    end
    function col:note(text, height) W.Note(p, x, self.y, width, text):SetHeight(height or 28); self.y = self.y - (height or 28) - 4 end
    function col:refresh() for _, item in ipairs(self.items) do item:refresh() end end
    return col
end
local QUALITY = { { 2, 'Inhabituel (vert)' }, { 3, 'Rare (bleu)' }, { 4, 'Épique (violet)' }, { 5, 'Légendaire' } }
local USAGE = { { 'always', 'Toujours' }, { 'ask', 'Demander' }, { 'never', 'Jamais' } }

-- ---------------------------------------------------------------------------------------------------------------------
-- Mes options
-- ---------------------------------------------------------------------------------------------------------------------
Q.AddPage({ id = 'mine', label = 'Mes options', w = 110, create = function(p)
    local a = column(p, 0, 340, mine)
    a:title('Mes réponses')
    a:check('enabled', 'Utiliser Quinteloot', 'Décoché : les fenêtres ne s’ouvrent plus et le conseil voit que tu as coupé l’addon.')
    a:check('autopass', 'Passer tout seul ce que ma classe ne porte pas', 'Armures et armes que ta classe ne peut pas équiper.')
    a:check('passUnusable', 'Passer aussi les objets réservés à d’autres classes')
    a:check('passBoE', 'Même pour les objets « lié quand équipé »')
    a:check('quietPass', 'Sans message dans le chat quand je passe tout seul')
    a:check('printResponse', 'Rappeler ma réponse dans le chat')
    a:check('sendGear', 'Montrer mon équipement porté au conseil')
    a:check('groupPass', 'Butin de groupe : passer si le chef l’a demandé')
    a:title('Attributions et échanges')
    a:check('saveHistory', 'Garder l’historique des attributions')
    a:choice('autoTrade', 'Échange automatique', USAGE)
    a:check('tradeNews', 'Me dire quand un joueur remet un objet au gagnant', 'Pour celui qui dirige le butin. Un objet donné au mauvais joueur est toujours signalé.')
    a:title('Officiers et chefs de raid')
    a:check('leaderTabs', 'Toujours montrer les réglages du conseil')
    local b = column(p, 369, 340, mine)
    b:title('Fenêtres')
    b:check('autoOpen', 'Ouvrir le tableau du conseil au début d’une séance')
    b:check('autoClose', 'Le fermer à la fin de la séance')
    b:check('hideInCombat', 'Ranger les fenêtres pendant un combat')
    b:check('escape', 'Fermer avec la touche Échap')
    b:check('sound', 'Son à l’ouverture et avant la fin du temps')
    b:check('flash', 'Faire clignoter le jeu quand il est en arrière-plan')
    b:stepper('scale', 'Taille des fenêtres', 5, function(v) return v .. ' %' end)
    b:choice('chatFrame', 'Messages dans', function()
        local out = {}
        for n = 1, 10 do
            local name = Q.PlainText(Q.Ask(GetChatWindowInfo, n))
            if n == 1 or (name and name ~= '' and _G['ChatFrame' .. n]) then out[#out + 1] = { n, name and name ~= '' and Q.Safe(name) or 'Chat principal' } end
        end
        return out
    end)
    W.Button(p, 'Remettre les fenêtres au centre', 369, b.y - 4, 250, function() W.ResetWindows() end)
    b.y = b.y - 40
    b:title('Détail d’un joueur (conseil)')
    b:stepper('detailLast', 'Derniers objets listés', 1, function(v) return Q.Plural(v, 'objet') end)
    W.Text(p, 369, b.y - 6, 170, S.size.md):SetText('Raids comptés')
    local zones
    zones = W.Button(p, '', 369 + 340 - 166, b.y, 166, function()
        Core.PopupMenu.OpenContextMenu(zones, function(_, root)
            local set = Q.Mine().detailZones
            root:CreateTitle('Raids comptés')
            root:CreateButton('Tous', function() Q.Mine().detailZones = {}; Q.Refresh('mine'); Q.Changed() end)
            local list = Q.HistoryValues('zone')
            for _, zone in ipairs(list) do
                root:CreateCheckbox(Q.Safe(zone), function() return set[zone] == true end, function() set[zone] = not set[zone] or nil; Q.Refresh('mine'); Q.Changed() end)
            end
            if #list == 0 then root:CreateButton('Historique vide'):SetEnabled(false) end
        end)
    end)
    heading(p, 738, 0, 'Toujours passer pour')
    local slots, n = {}, 0
    for _, g in ipairs(Q.GROUPS) do
        if g[1] ~= 'default' then
            local id = g[1]
            slots[#slots + 1] = W.Check(p, 738, -22 - n * 25, 330, g[2], function() return Q.Mine().passSlots[id] end,
                function(v) Q.Mine().passSlots[id] = v or nil; Q.Refresh('mine') end)
            n = n + 1
        end
    end
    return function()
        a:refresh(); b:refresh(); for _, c in ipairs(slots) do c:refresh() end
        local n = Q.Count(Q.Mine().detailZones)
        zones:SetLabel(n == 0 and 'Tous' or Q.Plural(n, 'raid'))
    end
end })

-- ---------------------------------------------------------------------------------------------------------------------
-- Conseil : grades, « RL », joueurs, et ce que cela donne dans le groupe
-- ---------------------------------------------------------------------------------------------------------------------
Q.AddPage({ id = 'council', label = 'Conseil', w = 90, leader = true, create = function(p)
    local show, text = 'group', ''
    heading(p, 0, 0, 'Par grade de la guilde')
    local ranks = W.List(p, 0, -22, 340, 11 * 28, 28, function(row)
        row.name = S.Text(row, S.size.sm); row.name:SetPoint('LEFT', 6, 0); row.name:SetWidth(108)
        row.role = W.Role(row, 116, -2, function() local r = Q.CouncilSettings().ranks[row.item.index]; return r and r.role end,
            function(v) Q.SetCouncilRank(row.item.index, v, row.item.name) end)
    end, function(row, r) row.name:SetText(Q.Safe(r.name) .. S.Color(' ' .. r.count, 'muted')); row.role:refresh() end)
    W.Text(p, 0, -346, 150, S.size.md):SetText('Ce grade et au-dessus')
    local function rankItems()
        local list = { { false, 'Aucun' } }
        for _, r in ipairs(Q.GuildRanks()) do list[#list + 1] = { r.index, Q.Safe(r.name) } end
        return list
    end
    local min = W.Choice(p, 156, -340, 178, rankItems, function() return Q.CouncilSettings().minRank or false end, function(v) Q.SetCouncilMinRank(v or nil) end)
    local minRole = W.Role(p, 116, -372, function() return Q.CouncilSettings().minRank and Q.CouncilSettings().minRole end,
        function(v) if v then Q.SetCouncilMinRank(Q.CouncilSettings().minRank, v) else Q.SetCouncilMinRank(nil) end end)
    W.Text(p, 0, -410, 114, S.size.md):SetText('Raid Leaders')
    local rl = W.Role(p, 116, -406, function() return Q.CouncilSettings().rl end, function(v) Q.SetCouncilRL(v) end)
    W.Note(p, 0, -434, 334, '« RL » dans la note d’officier (il faut pouvoir lire ces notes).')
    for n, r in ipairs({ 'observe', 'vote', 'lead' }) do
        W.Note(p, 0, -466 - (n - 1) * 30, 334, S.Color(Q.CouncilRoleLabel(r), 'gold') .. ' : ' .. Q.ROLE_HELP[r])
    end
    -- Joueurs
    heading(p, 362, 0, 'Par joueur')
    local search = S.Input(p, 220, 'Chercher ou écrire un nom'); search:SetPoint('TOPLEFT', 362, -20)
    local list, add, refresh
    local which = W.Choice(p, 590, -20, 168, { { 'group', 'Groupe actuel' }, { 'guild', 'Guilde' }, { 'named', 'Joueurs choisis' } },
        function() return show end, function(v) show = v; list.offset = 0; refresh() end)
    S.OnText(search, function(box) text = (box:GetText() or ''):gsub('^ +', ''):gsub(' +$', ''); list.offset = 0; refresh() end)
    list = W.List(p, 362, -54, 396, 17 * 28, 28, function(row)
        row.name = S.Text(row, S.size.md); row.name:SetPoint('LEFT', 6, 0); row.name:SetWidth(162)
        row.role = W.Role(row, 172, -2, function() local r = Q.CouncilSettings().players[Q.Key(row.item.name)]; return r and r.role end,
            function(v) Q.SetCouncilPlayer(row.item.name, v) end)
        S.Tooltip(row, function() return Q.Name(row.item.name) end, function() return { Q.Safe(row.item.rank and row.item.rank ~= '' and row.item.rank or 'Hors de la guilde') } end)
    end, function(row, m) row.name:SetText(S.ClassText(Q.Name(m.name), m.class)); row.role:refresh() end)
    local empty = S.Empty(p, 340, 'Interface\\Icons\\INV_Misc_Spyglass_02'); empty:SetPoint('TOPLEFT', 390, -200)
    add = W.Button(p, '', 362, -540, 396, function() Q.SetCouncilPlayer(text, 'vote'); show = 'named'; search:SetText(''); text = ''; refresh() end)
    -- Résultat
    heading(p, 780, 0, 'Conseil de ce groupe')
    local present = W.List(p, 780, -22, 298, 18 * 28, 28, function(row)
        row.name = S.Text(row, S.size.md); row.name:SetPoint('LEFT', 6, 0); row.name:SetWidth(132)
        row.info = S.Text(row, S.size.sm, S.colors.muted, 'RIGHT'); row.info:SetPoint('RIGHT', -8, 0); row.info:SetWidth(140)
    end, function(row, m)
        row.name:SetText(S.ClassText(Q.Name(m.name), m.class))
        row.info:SetText(S.Color(Q.CouncilRoleLabel(m.role), 'text') .. ' · ' .. m.why)
    end)
    local alone = W.Note(p, 780, -26, 290, '')
    W.Button(p, 'Tout retirer', 780, -540, 140, function()
        W.Ask('clear', 'Vider le conseil', 'Tous les grades et joueurs choisis seront retirés. Le maître du butin siège toujours.', { { 'Tout retirer', Q.ClearCouncil }, { 'Annuler' } })
    end, 'danger')
    W.Note(p, 0, -572, 1070, 'Seuls les présents siègent. Celui qui dirige le butin choisit son conseil et y siège toujours. Un joueur choisi ici garde son rôle, quel que soit son grade.')
    refresh = function()
        Q.FollowRanks()
        ranks:SetData(Q.GuildRanks())
        min:refresh(); minRole:refresh(); rl:refresh(); which:refresh()
        local c, rows, seen, fold = Q.CouncilSettings(), {}, {}, Q.Fold(text)
        local function take(m) local key = Q.Key(m.name); if not seen[key] and (fold == '' or Q.Fold(m.name):find(fold, 1, true)) then seen[key] = true; rows[#rows + 1] = m end end
        if show ~= 'guild' or fold ~= '' then for _, m in ipairs(show == 'named' and {} or Q.Group()) do take(m) end end
        local members = (show ~= 'group' or fold ~= '') and Q.GuildMembers() or {}
        for _, m in ipairs(members) do if show ~= 'named' or c.players[m.key] or fold ~= '' then take(m) end end
        for _, m in pairs(c.players) do if show == 'named' or fold ~= '' then take(m) end end
        list:SetData(rows)
        empty:SetShown(#rows == 0)
        empty:Set(show == 'named' and 'Aucun joueur choisi' or 'Personne', show == 'named' and 'Cherche un membre, puis choisis son rôle.' or show == 'group' and 'Tu n’es pas en groupe : choisis « Guilde ».' or 'Aucun membre à ce nom.')
        add:SetShown(#text > 1 and #rows == 0)
        add:SetLabel('Ajouter « ' .. Q.Safe(text) .. ' »')
        if text ~= '' and #rows == 0 then empty:Set('Inconnu', 'Vérifie le nom complet, puis ajoute-le.') end
        local now = Q.InGroup() and Q.CouncilPresent(Q.LootLeader() or Q.Me()) or {}
        present:SetData(now)
        alone:SetShown(#now == 0)
        alone:SetText('Tu n’es pas en groupe.')
    end
    return refresh
end })

-- ---------------------------------------------------------------------------------------------------------------------
-- Réponses et motifs
-- ---------------------------------------------------------------------------------------------------------------------
local function save()
    QuinteLootDB.settings = Q.CleanSettings(QuinteLootDB.settings)
    Q.RulesChanged()
end
local function swatch(parent, x, y, get, set)
    local b = CreateFrame('Button', nil, parent)
    b:SetSize(20, 20); b:SetPoint('TOPLEFT', x, y)
    b.edge = S.Fill(b, 'BACKGROUND', S.colors.line); b.edge:SetAllPoints()
    b.fill = S.Fill(b, 'ARTWORK', S.colors.gold); b.fill:SetPoint('TOPLEFT', 2, -2); b.fill:SetPoint('BOTTOMRIGHT', -2, 2)
    b:SetScript('OnClick', function()
        Core.PopupMenu.OpenContextMenu(b, function(_, root)
            for _, c in ipairs(Q.PALETTE) do root:CreateRadio(Q.Paint(c[1], c[2]), function() return get() == c[2] end, function() set(c[2]) end) end
        end)
    end)
    S.Tooltip(b, 'Couleur')
    function b:refresh() local h = get() or '94a1b8'; self.fill:SetColorTexture(tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255, 1) end
    return b
end
--- Dix lignes modifiables : list() → table éditée, extra(ligne, donnée()) ajoute les éléments propres.
local function editor(p, x, y, width, count, list, fields)
    local rows = {}
    for n = 1, count do
        local row = CreateFrame('Frame', nil, p)
        row:SetSize(width, 28); row:SetPoint('TOPLEFT', x, y - (n - 1) * 30)
        local function item() return list()[n] or {} end
        row.parts = { swatch(row, 0, -3, function() return item().color end, function(v) item().color = v; save() end) }
        row.text = W.Field(row, 26, -1, 150, 'Texte', 40, function(v) if v ~= '' and list()[n] and v ~= item().text then item().text = v; save() end end)
        function row.text:refresh() self:Sync(item().text) end
        table.insert(row.parts, row.text)
        for _, part in ipairs(fields(row, item)) do table.insert(row.parts, part) end
        row.up = W.Button(row, 'Monter', width - 88, -2, 58, function() local l = list(); l[n], l[n - 1] = l[n - 1], l[n]; save() end, 'ghost', 22)
        row.remove = W.Button(row, 'X', width - 26, -2, 24, function() table.remove(list(), n); save() end, 'ghost', 22)
        function row:refresh()
            local here = list()[n] ~= nil
            self:SetShown(here)
            if not here then return end
            for _, part in ipairs(self.parts) do part:refresh() end
            self.up:SetShown(n > 1)
        end
        rows[n] = row
    end
    return rows
end
Q.AddPage({ id = 'buttons', label = 'Réponses', w = 95, leader = true, create = function(p)
    local group = 'default'
    local refresh
    local function own() return Q.Settings().buttons[group] ~= nil end
    local function buttons() return Q.Settings().buttons[group] or Q.Settings().buttons.default end
    heading(p, 0, 0, 'Boutons de réponse')
    local items = {}
    for _, g in ipairs(Q.GROUPS) do items[#items + 1] = { g[1], g[2] } end
    local which = W.Choice(p, 0, -22, 220, items, function() return group end, function(v) group = v; refresh() end)
    local separate = W.Check(p, 234, -24, 380, 'Boutons à part pour ce type d’objet', own, function(v)
        Q.Settings().buttons[group] = v and Q.Copy(Q.Settings().buttons.default) or nil
        save()
    end)
    W.Text(p, 26, -58, 150, S.size.sm, S.colors.muted):SetText('Texte')
    W.Text(p, 186, -58, 80, S.size.sm, S.colors.muted):SetText('Note exigée')
    W.Text(p, 276, -58, 250, S.size.sm, S.colors.muted):SetText('Mots pour répondre par chuchotement')
    local rows = editor(p, 0, -76, 620, Q.MAX_BUTTONS, buttons, function(row, item)
        local note = W.Check(row, 206, -3, 40, '', function() return item().note end, function(v) item().note = v; save() end)
        local keys = W.Field(row, 270, -1, 256, 'besoin, bis', 120, function(v) if item().text and v ~= item().keys then item().keys = v; save() end end)
        function keys:refresh() self:Sync(item().keys) end
        return { note, keys }
    end)
    local more = W.Button(p, 'Ajouter un bouton', 0, -384, 160, function() table.insert(buttons(), { text = 'Nouveau choix', color = '94a1b8' }); save() end)
    W.Button(p, 'Boutons d’origine', 168, -384, 160, function() Q.Settings().buttons[group] = Q.DefaultButtons(); save() end)
    W.Note(p, 0, -422, 610, 'Le premier bouton passe en tête du tableau du conseil. « Passer » est toujours proposé en plus. Un changement vaut pour la prochaine séance.')
    local locked = W.Note(p, 0, -110, 600, 'Ce type d’objet utilise les boutons de « Tous les objets ». Coche la case ci-dessus pour lui en donner d’autres.', S.size.md)
    -- Motifs d'attribution
    heading(p, 650, 0, 'Motifs d’attribution')
    W.Note(p, 650, -22, 420, 'Pour donner un objet autrement qu’avec la réponse du joueur (clic droit > Attribuer avec un motif). « Compté » : noté dans l’historique.')
    W.Text(p, 676, -58, 150, S.size.sm, S.colors.muted):SetText('Texte')
    W.Text(p, 836, -58, 60, S.size.sm, S.colors.muted):SetText('Compté')
    W.Text(p, 896, -58, 90, S.size.sm, S.colors.muted):SetText('Désenchanter')
    local function reasons() return Q.Settings().reasons end
    local rrows = editor(p, 650, -76, 428, Q.MAX_REASONS, reasons, function(row, item)
        return {
            W.Check(row, 196, -3, 40, '', function() return item().log end, function(v) item().log = v; save() end),
            W.Check(row, 270, -3, 40, '', function() return item().disenchant end, function(v)
                for _, r in ipairs(reasons()) do r.disenchant = nil end
                item().disenchant = v or nil
                save()
            end, 'Motif utilisé par le bouton « Désenchanter » du tableau.'),
        }
    end)
    local moreReasons = W.Button(p, 'Ajouter un motif', 650, -384, 150, function() table.insert(reasons(), { text = 'Nouveau motif', color = '94a1b8', log = true }); save() end)
    W.Button(p, 'Motifs d’origine', 808, -384, 150, function() Q.Settings().reasons = Q.DefaultReasons(); save() end)
    refresh = function()
        which:refresh(); separate:refresh()
        separate:SetShown(group ~= 'default')
        for _, row in ipairs(rows) do row:refresh(); if not own() then row:Hide() end end
        for _, row in ipairs(rrows) do row:refresh() end
        locked:SetShown(not own())
        more:SetShown(own() and #buttons() < Q.MAX_BUTTONS)
        moreReasons:SetShown(#reasons() < Q.MAX_REASONS)
    end
    return refresh
end })

-- ---------------------------------------------------------------------------------------------------------------------
-- Règles
-- ---------------------------------------------------------------------------------------------------------------------
Q.AddPage({ id = 'rules', label = 'Règles', w = 80, leader = true, create = function(p)
    local W1 = 344
    local a = column(p, 0, W1, rule)
    a:title('Diriger le butin')
    a:choice('usage', 'Utiliser Quinteloot', USAGE)
    a:check('onlyRaid', 'Seulement en raid')
    a:choice('handout', 'Remise des objets', { { 'corpse', 'Depuis le cadavre' }, { 'bags', 'Ramassés, échangés' } })
    a:choice('minQuality', 'Qualité minimum', QUALITY)
    a:check('autoStart', 'Ouvrir la séance sans passer par la préparation')
    a:check('laterFirst', 'Cocher « Plus tard » d’office à la préparation')
    a:check('sortItems', 'Trier les objets par emplacement et niveau')
    a:check('autoAdd', 'Proposer les objets échangeables que je ramasse')
    a:check('addBoE', 'Compter aussi les objets « lié quand équipé »')
    a:check('outOfRaid', 'Joueurs restés hors du raid : « Hors du raid »')
    a:check('groupLoot', 'Butin de groupe : le raid passe, je ramasse', 'Les joueurs qui ont Quinteloot passent sur le jet du jeu ; tu prends l’objet puis le conseil l’attribue.')
    a:check('groupLootGuild', 'Seulement si 80 % du groupe est de la guilde')
    a:title('Objets à part')
    local kind = 'ignore'
    local which = W.Choice(p, 0, a.y, 172, { { 'ignore', 'Toujours ignorés' }, { 'always', 'Toujours proposés' } }, function() return kind end, function(v) kind = v; Q.Refresh('settings') end)
    local entry = W.Field(p, 180, a.y - 1, W1 - 180, 'Lien ou n°, puis Entrée', 400)
    entry.onEnter = function(text)
        local id = Q.ItemID(text)
        if not id then return end
        local info = Q.Item(text:match('item:[%-%d:]+') or ('item:' .. id))
        Q.Settings()[kind][id] = info and info.known and info.name or ('Objet ' .. id)
        entry:Set(''); save()
    end
    local special = W.List(p, 0, a.y - 32, W1, 4 * 24, 24, function(row)
        row.name = S.Text(row, S.size.sm); row.name:SetPoint('LEFT', 6, 0); row.name:SetWidth(W1 - 90)
        W.Button(row, 'Retirer', W1 - 78, -1, 62, function() Q.Settings()[kind][row.item.id] = nil; save() end, 'ghost', 20)
    end, function(row, e) row.name:SetText(Q.Safe(type(e.name) == 'string' and e.name or ('Objet ' .. e.id))) end)

    local b = column(p, 367, W1, rule)
    b:title('Réponses')
    b:check('timed', 'Temps de réponse limité')
    b:stepper('timeout', 'Temps de réponse', 15, function(v) return v .. ' s' end)
    b:check('whispers', 'Réponses par chuchotement sans l’addon', 'Les joueurs sans Quinteloot reçoivent l’aide par chuchotement et répondent « 1 besoin ».')
    b:check('blockTrades', 'Refuser les échanges pendant une séance')
    b:check('autoEnd', 'Terminer la séance quand tout est attribué')
    b:title('Votes')
    b:check('selfVote', 'Voter pour soi permis')
    b:check('multiVote', 'Plusieurs votes par objet')
    b:check('hideVotes', 'Votes cachés tant qu’on n’a pas voté')
    b:check('anonymous', 'Votes anonymes')
    b:check('leaderSees', 'Sauf pour le maître du butin')
    b:check('observe', 'Tout le raid peut regarder le tableau')
    b:check('autoRoll', 'Tirer un jet pour chacun (départage les égalités)')
    b:title('Historique')
    b:choice('share', 'Envoyé à', { { 'group', 'Le raid' }, { 'guild', 'La guilde' }, { 'none', 'Personne' } })
    b:check('allResponses', 'Garder les réponses de tout le monde')

    local c = column(p, 734, W1, rule)
    c:title('Attribution d’office')
    c:check('autoAward', 'Donner certains objets sans conseil', 'Depuis le cadavre, au premier joueur présent de la liste.')
    c:field('autoTo', 'Noms, séparés par des virgules')
    c:choice('autoMin', 'De', QUALITY)
    c:choice('autoMax', 'à', QUALITY)
    c:check('autoBoE', 'Aussi les objets « lié quand équipé »')
    c:choice('autoReason', 'Motif noté', function() local out = {}; for n, r in ipairs(Q.Settings().reasons) do out[n] = { n, Q.Paint(Q.Safe(r.text), r.color) } end; return out end)
    c:title('Profils de réglages')
    local name = W.Field(p, 734, c.y, 210, 'Nom du profil', 40)
    W.Button(p, 'Enregistrer', 952, c.y + 1, 126, function() if Q.SaveProfile(name:GetText() or '') then name:Set('') end end)
    local profiles = W.List(p, 734, c.y - 32, W1, 5 * 26, 26, function(row)
        row.name = S.Text(row, S.size.md); row.name:SetPoint('LEFT', 6, 0); row.name:SetWidth(160)
        W.Button(row, 'Reprendre', 172, -1, 84, function() Q.LoadProfile(row.item) end, 'ghost', 22)
        W.Button(row, 'Supprimer', 260, -1, 74, function() Q.DeleteProfile(row.item) end, 'ghost', 22)
    end, function(row, n) row.name:SetText(Q.Safe(n)) end)
    local none = W.Note(p, 734, c.y - 36, W1, 'Un profil garde les règles, les boutons et le conseil.')
    local y = c.y - 32 - 5 * 26 - 8
    local send
    send = W.Button(p, 'Envoyer mes réglages', 734, y, 168, function() Q.ShareMenu(send, 'settings') end)
    W.Button(p, 'Réglages d’origine', 910, y, 168, function()
        W.Ask('reset', 'Réglages d’origine', 'Règles, boutons, motifs et annonces reviennent à leur valeur d’origine. Le conseil et l’historique restent.', { { 'Remettre', Q.ResetSettings }, { 'Annuler' } })
    end)
    return function()
        a:refresh(); b:refresh(); c:refresh(); which:refresh()
        local list, names = {}, {}
        for id, n in pairs(Q.Settings()[kind]) do list[#list + 1] = { id = id, name = n } end
        table.sort(list, function(x, z) return x.id < z.id end)
        special:SetData(list)
        for n in pairs(QuinteLootDB.profiles) do names[#names + 1] = n end
        table.sort(names)
        profiles:SetData(names)
        none:SetShown(#names == 0)
    end
end })

-- ---------------------------------------------------------------------------------------------------------------------
-- Annonces
-- ---------------------------------------------------------------------------------------------------------------------
Q.AddPage({ id = 'announce', label = 'Annonces', w = 95, leader = true, create = function(p)
    local a = column(p, 0, 700, rule)
    a:title('À l’ouverture de la séance')
    a:check('announceItems', 'Annoncer les objets')
    a:choice('itemsChannel', 'Où', Q.CHANNELS)
    a:field('itemsHeader', 'Première ligne')
    a:field('itemsLine', 'Une ligne par objet')
    a:title('À l’attribution')
    a:check('announceAward', 'Annoncer le gagnant')
    a:choice('awardChannel', 'Où', Q.CHANNELS)
    a:field('awardLine', 'Texte')
    a:choice('awardChannel2', 'Et aussi', Q.CHANNELS)
    a:field('awardLine2', 'Texte')
    a:title('Mots remplacés dans les textes')
    a:note(Q.CHAT_WORDS, 20)
    a:note('{ancien} : l’objet porté par le gagnant. {maitre} : qui dirige le butin. {numero} : numéro de l’objet. Un texte vide n’est pas envoyé. Le jeu bloque les annonces d’un addon en guilde et chez les officiers : ces canaux ne sont pas proposés.', 44)
    heading(p, 738, 0, 'Aperçu')
    local box = S.Box(p, S.colors.panel, S.colors.line); box:SetPoint('TOPLEFT', 738, -22); box:SetSize(340, 220)
    local preview = W.Text(box, 12, -12, 316, S.size.md); preview:SetWordWrap(true); preview:SetHeight(196)
    S.Call(preview, 'SetJustifyV', 'TOP'); S.Call(preview, 'SetSpacing', 4)
    return function()
        a:refresh()
        local s = Q.Settings()
        local v = { n = '2 objets', numero = 1, objet = S.Color('[Lame d’exemple]', S.QualityColor(4)), type = 'Épée à une main', ilvl = 66, joueur = Q.Name(Q.Me()),
            motif = s.buttons.default[1].text, note = '', ancien = '', maitre = Q.Name(Q.Me()), boss = 'Onyxia' }
        local lines = {}
        local function add(on, channel, text) if on and channel ~= 'NONE' and text ~= '' then lines[#lines + 1] = S.Color(Q.CHANNEL_LABEL[channel] .. ' : ', 'gold') .. Q.Fill(Q.Safe(text), v) end end
        add(s.announceItems, s.itemsChannel, s.itemsHeader)
        add(s.announceItems, s.itemsChannel, s.itemsLine)
        add(s.announceAward, s.awardChannel, s.awardLine)
        add(s.announceAward, s.awardChannel2, s.awardLine2)
        preview:SetText(#lines > 0 and table.concat(lines, '\n') or 'Aucune annonce.')
    end
end })
