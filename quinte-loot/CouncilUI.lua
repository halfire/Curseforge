local _, Q = ...
--[[
  Tableau du conseil : les objets à gauche, les candidats au milieu (tri, filtres, vote), le détail du candidat à droite.
  Le maître du butin et ses adjoints attribuent d'ici ; les autres votent ou regardent, selon leur rôle.
  Une séance terminée reste lisible jusqu'à la fermeture de la fenêtre.
]]
local Core = Quintessence
local S, W = Core.Style, Q.W
local WIDTH, HEIGHT, ROWS, ICONS = 1060, 580, 15, 12
local TABLE_X, TABLE_W, INFO_X, INFO_W = 66, 744, 822, 226
local window, selected, shown -- fenêtre, clé du candidat choisi, séance affichée
local iconOffset = 0

local COLUMNS = {
    { 'name', 'Joueur', 26, 128 }, { 'rank', 'Grade', 156, 98 }, { 'role', 'Rôle', 256, 48 }, { 'answer', 'Réponse', 306, 128 },
    { 'il', 'iLvl', 436, 34, true }, { 'diff', 'Écart', 472, 40, true }, { nil, 'Équipé', 518, 48 }, { nil, 'Note', 570, 30 },
    { 'roll', 'Jet', 602, 30, true }, { 'votes', 'Votes', 634, 40, true },
}
local function view() return Q.Mine().view end
local function live() return shown ~= nil and shown == Q.session end
local function names(list) local out = {}; for n, name in ipairs(list) do out[n] = Q.Name(name) end; return table.concat(out, ', ') end
local function tell(ok, why) if ok == false and why and window then window.message:SetText(S.Color(why, 'red')) end end
local function say(text) window.message:SetText(text or '') end

-- ---------------------------------------------------------------------------------------------------------------------
-- Actions
-- ---------------------------------------------------------------------------------------------------------------------
local function order(o) say(''); tell(Q.Order(o)) end
local function askAward(i, c, reason, force)
    local item = shown.items[i]
    local r = Q.Shown(c, i)
    local def = reason and shown.rules.reasons[reason]
    local text = Q.ItemText(item.l) .. ' pour ' .. S.ClassText(Q.Name(c.name), c.class) .. ' ?\n'
        .. (def and ('Motif : ' .. Q.Paint(Q.Safe(def.text), def.color)) or ('Réponse : ' .. Q.Safe((Q.Response(shown.rules, Q.GroupOf(shown, i), r)))))
    if item.award then text = text .. '\n' .. S.Color('Déjà attribué à ' .. Q.Name(item.award.w) .. ' : ce choix sera remplacé.', 'warning') end
    if force then text = text .. '\n' .. S.Color('Noté sans remettre l’objet : à toi de le donner.', 'warning') end
    W.Ask('award', 'Attribuer l’objet', text, {
        { 'Attribuer', function() if live() then order({ k = 'award', i = i, c = c.name, x = reason, force = force }) end end }, { 'Annuler' } })
end
local function pending()
    local out = {}
    for i, item in ipairs(shown.items) do if not item.award then out[#out + 1] = i end end
    return out
end

local function candidateMenu(owner, c)
    local i, s = Q.tab, shown
    Core.PopupMenu.OpenContextMenu(owner, function(_, root)
        root:CreateTitle(S.ClassText(Q.Name(c.name), c.class))
        if live() and Q.CanLead(s) then
            root:CreateButton('Attribuer', function() askAward(i, c) end)
            if #s.rules.reasons > 0 then
                local with = root:CreateButton('Attribuer avec un motif')
                for n, r in ipairs(s.rules.reasons) do with:CreateButton(Q.Paint(Q.Safe(r.text), r.color), function() askAward(i, c, n) end) end
            end
            root:CreateButton('Noter sans remettre l’objet', function() askAward(i, c, nil, true) end)
            if not s.items[i].award then
                root:CreateDivider()
                local change = root:CreateButton('Changer sa réponse')
                for n, b in ipairs(Q.ButtonsFor(s.rules, Q.GroupOf(s, i))) do
                    change:CreateButton(Q.Paint(Q.Safe(b.text), b.color), function() order({ k = 'set', i = i, c = c.name, r = 'b' .. n }) end)
                end
                change:CreateButton('Passe', function() order({ k = 'set', i = i, c = c.name, r = 'pass' }) end)
                local again = root:CreateButton('Lui redemander')
                again:CreateButton('Pour cet objet', function() order({ k = 'ask', i = i, to = { c.name } }) end)
                again:CreateButton('Pour tous les objets restants', function() order({ k = 'ask', i = pending(), to = { c.name } }) end)
                root:CreateButton('Lui demander un jet', function() order({ k = 'ask', i = i, to = { c.name }, roll = true }) end)
                root:CreateButton('Demander au conseil de voter pour lui', function() order({ k = 'vreq', i = i, c = c.name }) end)
                root:CreateButton('Le retirer pour cet objet', function() order({ k = 'set', i = i, c = c.name, r = 'removed' }) end)
            end
            root:CreateDivider()
        end
        root:CreateButton('Lui chuchoter', function() Core.Whisper(c.name) end)
    end)
end
local function itemMenu(owner)
    local i, s = Q.tab, shown
    Core.PopupMenu.OpenContextMenu(owner, function(_, root)
        root:CreateTitle('Cet objet')
        root:CreateButton('Garder pour plus tard', function() order({ k = 'later', i = i }) end)
        root:CreateButton('Redemander à tout le raid', function() order({ k = 'ask', i = i }) end)
        root:CreateButton('Demander un jet à tout le raid', function() order({ k = 'ask', i = i, roll = true }) end)
        root:CreateButton('Tirer un jet pour chacun', function() order({ k = 'rolls', i = i }) end)
        root:CreateButton('Demander au conseil de voter', function() order({ k = 'vreq', i = i }) end)
        root:CreateDivider()
        root:CreateTitle('Séance')
        root:CreateButton('Redemander tous les objets restants', function() order({ k = 'ask', i = pending() }) end)
        if Q.IsMine(s) then root:CreateButton('Ajouter des objets', function() Q.ShowPrep() end) end
    end)
end
local function disenchantMenu(owner)
    local i, s, list = Q.tab, shown, {}
    local reason
    for n, r in ipairs(s.rules.reasons) do if r.disenchant then reason = n end end
    for _, c in pairs(s.cand) do if c.ench and c.online ~= false then list[#list + 1] = c end end
    table.sort(list, function(a, b) if a.ench ~= b.ench then return a.ench > b.ench end return a.name < b.name end)
    Core.PopupMenu.OpenContextMenu(owner, function(_, root)
        root:CreateTitle('Enchanteurs du groupe')
        for _, c in ipairs(list) do root:CreateButton(S.ClassText(Q.Name(c.name), c.class) .. ' (' .. c.ench .. ')', function() askAward(i, c, reason) end) end
        if #list == 0 then root:CreateButton('Aucun enchanteur connu'):SetEnabled(false) end
    end)
end
local function filterMenu(owner)
    local v, s = view(), shown
    Core.PopupMenu.OpenContextMenu(owner, function(_, root)
        root:CreateTitle('Montrer')
        local function box(parent, text, set, key)
            parent:CreateCheckbox(text, function() return not set[key] end, function() set[key] = not set[key] or nil; Q.Changed() end)
        end
        for n, b in ipairs(Q.ButtonsFor(s.rules, Q.GroupOf(s, Q.tab))) do box(root, Q.Paint(Q.Safe(b.text), b.color), v.hide, 'b' .. n) end
        box(root, 'Passe', v.hide, 'pass')
        box(root, 'Passe automatique', v.hide, 'autopass')
        box(root, 'Sans réponse ou déconnectés', v.hide, 'quiet')
        box(root, 'Classes qui ne peuvent pas s’en servir', v.hide, 'unusable')
        root:CreateCheckbox('Joueurs hors de la guilde', function() return not v.guildOnly end, function() v.guildOnly = not v.guildOnly or nil; Q.Changed() end)
        local ranks = root:CreateButton('Grades')
        local seen, list = {}, {}
        for _, c in pairs(s.cand) do if c.rankIndex and not seen[c.rankIndex] then seen[c.rankIndex] = true; list[#list + 1] = c end end
        table.sort(list, function(a, b) return a.rankIndex < b.rankIndex end)
        for _, c in ipairs(list) do box(ranks, Q.Safe(c.rank or ('Grade ' .. c.rankIndex)), v.hideRank, c.rankIndex) end
        if #list == 0 then ranks:CreateButton('Aucun grade connu'):SetEnabled(false) end
        root:CreateDivider()
        root:CreateButton('Tout montrer', function() v.hide, v.hideRank, v.guildOnly = {}, {}, nil; Q.Changed() end)
    end)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Affichage
-- ---------------------------------------------------------------------------------------------------------------------
local function fillRow(row, data)
    local s, i, c, e = shown, Q.tab, data.c, data.e
    local item = s.items[i]
    local won = item.award and Q.Same(item.award.w, c.name)
    row:SetSelected(selected == c.key)
    local coords = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[c.class or '']
    row.class:SetShown(coords ~= nil)
    if coords then row.class:SetTexCoord(unpack(coords)) end
    row.name:SetText(S.ClassText(Q.Name(c.name), c.class))
    row.rank:SetText(Q.Safe(c.rank or (c.guild == false and 'Hors guilde') or ''))
    row.role:SetText(Q.RoleLabel(c.role))
    local text, color = Q.Response(s.rules, Q.GroupOf(s, i), data.r)
    row.answer:SetText(won and S.Color('Gagnant', 'success') .. ' · ' .. Q.Paint(Q.Safe(text), color) or Q.Paint(Q.Safe(text), color))
    row.il:SetText(c.il and tostring(math.floor(c.il)) or '')
    row.diff:SetText(W.Diff(e.d))
    for n = 1, 2 do row.worn[n]:SetItem(e.g and e.g[n] and e.g[n].s) end
    row.note:SetShown(e.n ~= nil)
    row.roll:SetText(e.roll and tostring(e.roll) or '')
    row.votes:SetText(Q.VotesVisible(s, i) and tostring(Q.VoteCount(s, i, c.key)) or '?')
    local can = live() and Q.CanVote(s, i, c.key)
    local role = Q.SessionRole(s)
    row.vote:SetShown(role == 'vote' or role == 'lead')
    row.vote:SetEnabled(can and true or false)
    row.vote:SetActive(Q.MyVote(s, i, c.key))
    row.vote:SetLabel(Q.MyVote(s, i, c.key) and 'Voté' or 'Voter')
end
local function makeRow(row)
    row:RegisterForClicks('LeftButtonUp', 'RightButtonUp')
    row.class = row:CreateTexture(nil, 'ARTWORK'); row.class:SetTexture('Interface\\TargetingFrame\\UI-Classes-Circles')
    row.class:SetSize(18, 18); row.class:SetPoint('LEFT', 5, 0)
    local function cell(x, width, right, small)
        local t = S.Text(row, small and S.size.sm or S.size.md, small and S.colors.muted or S.colors.text, right and 'RIGHT' or 'LEFT')
        t:SetPoint('LEFT', x, 0); t:SetWidth(width)
        return t
    end
    for _, col in ipairs(COLUMNS) do
        if col[1] then row[col[1]] = cell(col[3], col[4], col[5], col[1] == 'rank' or col[1] == 'role') end
    end
    row.worn = {}
    for n = 1, 2 do row.worn[n] = W.ItemIcon(row, 20); row.worn[n]:SetPoint('LEFT', 518 + (n - 1) * 23, 0) end
    row.note = CreateFrame('Button', nil, row)
    row.note:SetSize(18, 18); row.note:SetPoint('LEFT', 574, 0)
    local icon = S.Icon(row.note, 18, 'Interface\\Icons\\INV_Misc_Note_01'); icon:SetPoint('CENTER')
    S.Tooltip(row.note, function() return Q.Name(row.item.c.name) end, function() return { Q.Safe(row.item.e.n or '') } end)
    row.votesHover = CreateFrame('Frame', nil, row)
    row.votesHover:SetSize(40, 24); row.votesHover:SetPoint('LEFT', 634, 0); row.votesHover:EnableMouse(true)
    S.Tooltip(row.votesHover, 'Votes', function()
        local s, i = shown, Q.tab
        if not Q.VotesVisible(s, i) then return { 'Vote d’abord pour voir le compte.' } end
        local who = s.votes[i] and s.votes[i].v and s.votes[i].v[row.item.c.key]
        if who and #who > 0 then return { names(who) } end
        return { Q.VoteCount(s, i, row.item.c.key) > 0 and 'Votes anonymes.' or 'Aucun vote.' }
    end)
    row.vote = S.Button(row, 'Voter', 50, 22, 'ghost'); row.vote:SetPoint('LEFT', 681, 0)
    row.vote:SetScript('OnClick', function() say(''); tell(Q.Vote(Q.tab, row.item.c.name)) end)
    row:SetScript('OnClick', function(self, mouse)
        selected = self.item.c.key
        Q.RefreshCouncil()
        if mouse == 'RightButton' then candidateMenu(self, self.item.c) end
    end)
end

local function infoLines(s, i, c)
    local id = Q.ItemID(s.items[i].l)
    local lines = {}
    local function add(text) lines[#lines + 1] = text end
    if c then
        local e = c.i[i] or {}
        add(S.ClassText(Q.Name(c.name), c.class) .. (c.rank and S.Color(' · ' .. Q.Safe(c.rank), 'muted') or ''))
        if e.n then add('« ' .. Q.Safe(e.n) .. ' »') end
        if c.ench then add(S.Color('Enchantement ' .. c.ench, 'muted')) end
        if id and Q.Reserved(id)[c.key] then add(S.Color('A réservé cet objet (Gestion Raid)', 'info')) end
        local his, all = Q.RaidCount(c.name)
        if his then add(S.Color('Présent à ' .. his .. ' soirée(s) de raid sur ' .. all, 'muted')) end
        local sum = Q.PlayerSummary(c.name, id)
        add(' ')
        add(S.Color(sum.total == 0 and 'Aucun objet reçu' or Q.Plural(sum.total, 'objet reçu', 'objets reçus') .. ' en ' .. Q.Plural(sum.nights, 'soirée'), 'gold'))
        for n, b in ipairs(sum.by) do if n <= 5 then add(Q.Paint(Q.Safe(b.text ~= '' and b.text or 'Sans réponse'), b.color) .. ' : ' .. b.n) end end
        if sum.same[1] then add(S.Color('A déjà reçu cet objet le ' .. date('%d/%m/%Y', sum.same[1].time), 'warning')) end
        if #sum.last > 0 then
            add(' ')
            add(S.Color('Derniers objets', 'gold'))
            for _, h in ipairs(sum.last) do add(S.Color(date('%d/%m', h.time), 'muted') .. ' ' .. Q.ItemText(h.item)) end
        end
    else
        add(S.Color(live() and 'Clique un joueur pour voir ce qu’il a déjà reçu.' or 'Séance terminée.', 'muted'))
    end
    local had = id and Q.WhoHas(id) or {}
    if #had > 0 then
        add(' ')
        add(S.Color('Ont déjà reçu cet objet', 'gold'))
        for n, h in ipairs(had) do if n <= 5 then add(S.Color(date('%d/%m/%y', h.time), 'muted') .. ' ' .. S.ClassText(Q.Name(h.winner), h.class)) end end
    end
    return lines
end

local function fillHeader(s, i)
    local item = s.items[i]
    local info = Q.Item(item.l) or {}
    window.icon:SetItem(item.l)
    window.item:SetText(Q.ItemText(item.l))
    local parts = { Q.ItemType(item.l) }
    if info.ilvl then parts[#parts + 1] = 'niv. ' .. info.ilvl end
    if item.b then parts[#parts + 1] = Q.Safe(item.b) end
    if item.o then parts[#parts + 1] = 'apporté par ' .. Q.Name(item.o) end
    window.sub:SetText(table.concat(parts, ' · '))
    local done, total, waiting = Q.AnswerCount(s, i)
    window.answers:SetText(done .. ' réponse' .. (done > 1 and 's' or '') .. ' sur ' .. total)
    window.answersHover.names = waiting
    local voted, missing = Q.Voters(s, i)
    window.voters:SetText(#voted .. ' vote' .. (#voted > 1 and 's' or '') .. ' sur ' .. (#voted + #missing))
    window.votersHover.voted, window.votersHover.missing = voted, missing
    local a = item.award
    local status = ''
    if a then
        local reason = a.x and s.rules.reasons[a.x]
        status = S.Color('Attribué à ', 'success') .. Q.Name(a.w) .. ' (' .. Q.Safe(reason and reason.text or (Q.Response(s.rules, Q.GroupOf(s, i), a.r))) .. ')'
    elseif item.later then status = S.Color('Gardé pour plus tard', 'warning')
    elseif item.busy then status = S.Color('Remise de l’objet en cours…', 'warning')
    elseif not live() then status = S.Color('Séance terminée, objet pas attribué', 'muted') end
    window.status:SetText(status)
end
local function fillIcons(s)
    iconOffset = math.max(0, math.min(iconOffset, #s.items - ICONS))
    for n, b in ipairs(window.icons) do
        local i = iconOffset + n
        local item = s.items[i]
        b.index = i
        b:SetItem(item and item.l, item and { item.award and ('Attribué à ' .. Q.Name(item.award.w)) or item.later and 'Gardé pour plus tard' or nil })
        if item then
            b.icon:SetAlpha((item.award or item.later) and 0.35 or 1)
            b.mark:SetShown(item.award ~= nil)
            b.current:SetShown(i == Q.tab)
        end
    end
    window.iconsMore:SetText(#s.items > ICONS and (iconOffset + 1) .. '-' .. math.min(#s.items, iconOffset + ICONS) .. '/' .. #s.items or '')
end

function Q.RefreshCouncil()
    if not window or not window:IsShown() then return end
    if Q.session and Q.SessionRole() then shown = Q.session end
    local s = shown
    if not s or #s.items == 0 then window:Hide(); return end
    if not s.items[Q.tab or 0] then Q.tab = 1 end
    local i = Q.tab
    window.title:SetText('Conseil de butin · ' .. Q.Name(s.ml) .. (s.test and ' (test)' or ''))
    fillIcons(s)
    fillHeader(s, i)
    local rows = Q.Rows(s, i, view())
    window.list:SetData(rows)
    window.empty:SetShown(#rows == 0)
    local total = Q.Count(s.cand)
    window.filter:SetLabel(#rows < total and ('Filtre (' .. (total - #rows) .. ' cachés)') or 'Filtre')
    window.filter:SetActive(#rows < total)
    for _, h in ipairs(window.heads) do
        if h.id then h.label:SetTextColor(unpack((view().sort or 'answer') == h.id and S.colors.gold or S.colors.muted)) end
    end
    local c = selected and s.cand[selected]
    window.info:SetText(table.concat(infoLines(s, i, c), '\n'))
    local lead = live() and Q.CanLead(s)
    for _, b in ipairs({ window.award, window.disenchant, window.more }) do b:SetShown(lead and true or false) end
    window.award:SetLabel(c and ('Attribuer à ' .. Q.OnlyFirst(c.name)) or 'Choisis un joueur')
    window.award:SetEnabled(c ~= nil and not s.items[i].busy)
    window.finish:SetLabel(not live() and 'Fermer' or lead and 'Terminer la séance' or 'Quitter')
end
--- Prénom seul, pour les boutons étroits.
function Q.OnlyFirst(name) return (Q.Name(name):match('^(%S+)')) or Q.Name(name) end

local function finish()
    if not live() then return window:Hide() end
    if not Q.CanLead(shown) then return window:Hide() end
    local left = 0
    for _, item in ipairs(shown.items) do if not item.award and not item.later then left = left + 1 end end
    if left == 0 or shown.test then return order({ k = 'close' }) end
    W.Ask('close', 'Terminer la séance', Q.Plural(left, 'objet n’est pas attribué', 'objets ne sont pas attribués') .. '. Terminer quand même ?',
        { { 'Terminer', function() if live() then order({ k = 'close' }) end end }, { 'Continuer la séance' } })
end

local function create()
    window = W.Window('council', 'Conseil de butin', WIDTH, HEIGHT)
    window:HookScript('OnShow', function() Q.Run('tableau', Q.RefreshCouncil) end) -- (rangé pendant un combat, il revient à jour)
    window.body = CreateFrame('Frame', nil, window)
    window.body:SetPoint('TOPLEFT', 0, 0); window.body:SetSize(WIDTH, HEIGHT)
    local p = window.body
    window.mini = W.Button(window, '_', WIDTH - 60, -6, 24, function()
        window.small = not window.small
        p:SetShown(not window.small)
        window:SetHeight(window.small and 40 or HEIGHT)
        if not window.small then Q.RefreshCouncil() end
    end, 'ghost', 24)
    -- Objets
    window.strip = CreateFrame('Frame', nil, p)
    window.strip:SetPoint('TOPLEFT', 12, -44); window.strip:SetSize(42, ICONS * 41)
    window.icons = {}
    for n = 1, ICONS do
        local b = W.ItemIcon(window.strip, 36)
        b:SetPoint('TOPLEFT', 5, -(n - 1) * 41)
        b.mark = b:CreateTexture(nil, 'OVERLAY'); b.mark:SetTexture('Interface\\Buttons\\UI-CheckBox-Check'); b.mark:SetSize(28, 28); b.mark:SetPoint('CENTER')
        b.current = S.Fill(b, 'OVERLAY', S.colors.gold); b.current:SetPoint('TOPLEFT', -5, 0); b.current:SetSize(3, 36)
        b.onClick = function(self) Q.tab = self.index; say(''); Q.RefreshCouncil() end
        window.icons[n] = b
    end
    window.strip:EnableMouseWheel(true)
    window.strip:SetScript('OnMouseWheel', function(_, delta) iconOffset = iconOffset - delta; if shown then fillIcons(shown) end end)
    window.iconsMore = W.Text(p, 8, -540, 54, S.size.xs, S.colors.muted, 'CENTER')
    -- Objet affiché
    window.icon = W.ItemIcon(p, 44); window.icon:SetPoint('TOPLEFT', TABLE_X, -44)
    window.item = W.Text(p, TABLE_X + 54, -45, 450, S.size.lg)
    window.sub = W.Text(p, TABLE_X + 54, -65, 450, S.size.sm, S.colors.muted)
    window.status = W.Text(p, TABLE_X + 54, -81, 480, S.size.sm)
    window.answers = W.Text(p, TABLE_X + 514, -46, 130, S.size.sm, S.colors.text, 'RIGHT')
    window.voters = W.Text(p, TABLE_X + 514, -64, 130, S.size.sm, S.colors.text, 'RIGHT')
    local function hover(y, title, lines)
        local f = CreateFrame('Frame', nil, p)
        f:SetPoint('TOPLEFT', TABLE_X + 514, y); f:SetSize(130, 17); f:EnableMouse(true)
        S.Tooltip(f, title, function() return lines(f) end)
        return f
    end
    window.answersHover = hover(-44, 'Choisissent encore', function(f) return { #f.names > 0 and names(f.names) or 'Personne.' } end)
    window.votersHover = hover(-62, 'Votes du conseil', function(f)
        return { 'Ont voté : ' .. (#f.voted > 0 and names(f.voted) or 'personne'), 'Pas encore : ' .. (#f.missing > 0 and names(f.missing) or 'personne') }
    end)
    window.filter = W.Button(p, 'Filtre', TABLE_X + 652, -46, 92, function() filterMenu(window.filter) end)
    -- Tableau
    window.heads = {}
    for _, col in ipairs(COLUMNS) do
        local h = CreateFrame('Button', nil, p)
        h:SetPoint('TOPLEFT', TABLE_X + col[3], -102); h:SetSize(col[4], 18)
        h.id = col[1]
        h.label = S.Text(h, S.size.sm, S.colors.muted, col[5] and 'RIGHT' or 'LEFT'); h.label:SetAllPoints(); h.label:SetText(col[2])
        if col[1] then
            h:SetScript('OnClick', function()
                local v = view()
                if (v.sort or 'answer') == col[1] then v.reverse = not v.reverse or nil else v.sort, v.reverse = col[1], nil end
                Q.RefreshCouncil()
            end)
        end
        window.heads[#window.heads + 1] = h
    end
    local class = CreateFrame('Button', nil, p)
    class:SetPoint('TOPLEFT', TABLE_X, -102); class:SetSize(24, 18); class.id = 'class'
    class.label = S.Text(class, S.size.sm, S.colors.muted); class.label:SetAllPoints(); class.label:SetText('Cl.')
    class:SetScript('OnClick', function() local v = view(); if v.sort == 'class' then v.reverse = not v.reverse or nil else v.sort, v.reverse = 'class', nil end; Q.RefreshCouncil() end)
    S.Tooltip(class, 'Trier par classe')
    window.heads[#window.heads + 1] = class
    window.list = W.List(p, TABLE_X, -122, TABLE_W, ROWS * 27, 27, makeRow, fillRow)
    window.empty = S.Empty(p, 400, 'Interface\\Icons\\INV_Misc_Spyglass_02', 'Personne à montrer', 'Le filtre cache tous les joueurs.')
    window.empty:SetPoint('TOPLEFT', TABLE_X + 160, -220)
    -- Détail du candidat
    local box = S.Box(p, S.colors.panel, S.colors.line)
    box:SetPoint('TOPLEFT', INFO_X, -44); box:SetSize(INFO_W, 482)
    window.info = W.Text(box, 10, -10, INFO_W - 20, S.size.md)
    window.info:SetHeight(462)
    window.info:SetWordWrap(true)
    S.Call(window.info, 'SetJustifyV', 'TOP')
    S.Call(window.info, 'SetSpacing', 3)
    -- Bas de la fenêtre
    window.award = W.Button(p, '', TABLE_X, -540, 200, function() local c = selected and shown.cand[selected]; if c then askAward(Q.tab, c) end end, 'primary', 28)
    window.disenchant = W.Button(p, 'Désenchanter', TABLE_X + 208, -540, 120, function() disenchantMenu(window.disenchant) end, 'ghost', 28)
    window.more = W.Button(p, 'Autres actions', TABLE_X + 336, -540, 126, function() itemMenu(window.more) end, 'ghost', 28)
    window.message = W.Text(p, TABLE_X + 474, -547, 270, S.size.sm, S.colors.muted)
    window.finish = W.Button(p, '', INFO_X, -540, INFO_W, finish, 'ghost', 28)
    window:HookScript('OnHide', function() if not live() then shown, selected = nil, nil end end)
end
--- Ouvre le tableau : la séance en cours si j'y ai un rôle, sinon la dernière que j'ai suivie.
function Q.ShowCouncil()
    local s = Q.session or shown or Q.lastSession
    if not s then return false, 'Aucune séance en cours.' end
    if not Q.SessionRole(s) then return false, 'Tu ne fais pas partie du conseil de cette séance.' end
    if not window then create() end
    if shown ~= s then selected, iconOffset = nil, 0 end
    shown = s
    say('')
    W.Show(window)
    Q.RefreshCouncil()
    return true
end

local followed -- séance pour laquelle le tableau s'est déjà ouvert tout seul
Q.OnView('session', function()
    local s = Q.session
    if s and Q.SessionRole(s) and followed ~= s.id then
        followed = s.id
        if Q.Mine().autoOpen then return Q.ShowCouncil() end
    end
    if window and window:IsShown() and not s and Q.Mine().autoClose then return window:Hide() end
    Q.RefreshCouncil()
end)
function Q.OnVoteAsked(_, _, name)
    if name then selected = Q.Key(name) end
    Q.ShowCouncil()
    W.Alert('open')
end
