local _, Q = ...
--[[
  Onglet « Calendrier » : trois listes (raids, raids facultatifs, activités) avec l'inscription du personnage connecté (lecture seule depuis
  0.18.0 : on s'inscrit sur Discord ou sur le site), composition par rôle, rosters (un onglet par roster, appelé groupe
  avant 0.11.0) ; Raid Leaders seulement (« RL » dans la note d'officier, Q.IsRaidLeader, 0.18.0) : vue « Composer »
  (rosters, décompte des rôles et des places, remplissage automatique) et calendrier du jeu (0.8.0, 0.11.0).
  Règle Retail 12+ : uniquement nos propres cadres, aucune écriture dans une table ou un cadre de Blizzard.
]]
local UI = {}
Q.UI = UI
-- Onglet de la grande fenêtre Quintessence (1.38.1+) : 1078 × 658 à l'échelle 1, textes de la même taille qu'avant
local W, H = 1078, 658
local LIST_H = 38
local LIST_ROWS = math.floor((H - 94) / LIST_H) -- 14 événements visibles
local LIST_W = 360
local DETAIL_X = LIST_W + 16
local DW = W - DETAIL_X - 32                     -- 670 : contenu du détail
local BTN_W = math.floor((DW - 16) / 3)
local EMPTY = {
    raid = 'Aucun raid à venir.\nIls sont créés sur le site et arrivent en jeu par la synchro.',
    optional = 'Aucun raid facultatif à venir.\nCe sont les raids prévus pour 10 joueurs ou moins : viens si tu veux, rien d\'obligatoire.',
    activity = 'Aucune activité à venir.\nSorties PvP, soirées donjons, leveling : créées sur le site.',
}
local ROSTER_LINES = 17

local function classHex(class)
    local color = (CUSTOM_CLASS_COLORS or RAID_CLASS_COLORS or {})[class or '']
    local hex = color and color.colorStr
    return (type(hex) == 'string' and hex:match('^%x%x%x%x%x%x%x%x$')) and hex or 'ffffffff'
end
local function className(class) return class and ((LOCALIZED_CLASS_NAMES_MALE or {})[class] or class) or 'Classe inconnue' end
-- Inscription du joueur connecté, dans la liste (0.18.0)
local MINE_TEXT = { present = 'Inscrit', late = 'Inscrit, en retard', tentative = 'Inscrit, incertain', absent = 'Absent', bench = 'En réserve' }
local OFFICER_NOTE = 'Rosters et calendrier du jeu : réservés aux Raid Leaders (« RL » dans la note d\'officier du membre).'
local UNREADABLE_NOTE = ' Ta note d\'officier n\'est pas lisible : ton grade doit avoir le droit de lire les notes d\'officier.'
local MEMBER_NOTE = 'Raids et inscrits viennent du site et de Discord : la liste se met à jour quand un officier est connecté au jeu.'
local STATUS_HEX = { present = 'ff3fb950', late = 'ffe8a33d', tentative = 'ff6fa8ff', absent = 'ffe5484d', bench = 'ff9aa4b8' }
-- Style moderne commun (Quintessence.Style) : les noms de police WoW sont traduits en tailles et couleurs
local S = Quintessence.Style
local FONTS = { GameFontNormalLarge = { 18, 'text' }, GameFontNormal = { 13, 'text' }, GameFontNormalSmall = { 10, 'gold' },
    GameFontHighlight = { 13, 'text' }, GameFontHighlightSmall = { 12, 'text' }, GameFontDisable = { 12, 'muted' }, GameFontDisableSmall = { 11, 'muted' } }
local function text(parent, font, justify)
    local spec = FONTS[font or 'GameFontHighlightSmall'] or FONTS.GameFontHighlightSmall
    return S.Text(parent, spec[1], S.colors[spec[2]], justify)
end
-- Icône du rôle devant chaque joueur (0.13.0 ; mêmes images que le Cherche-groupe de WoW Forever)
local ROLE_ATLAS = { TANK = 'groupfinder-icon-role-large-tank', HEAL = 'groupfinder-icon-role-large-heal', DPS = 'groupfinder-icon-role-large-dps' }
local function roleIcon(role)
    local atlas = ROLE_ATLAS[role or '']
    return atlas and ('|A:' .. atlas .. ':14:14|a ') or ''
end
Q.RoleIcon = roleIcon

-- Reconnaissance (officiers et Raid Leaders, 0.13.0) : inscrit dans la guilde sous ce nom exact (coche verte, et toujours pour une
-- inscription faite en jeu), écrit autrement dans la guilde (point d'interrogation), pas trouvé (croix rouge)
local READY, WAIT, NOT_READY = 'Interface\\RaidFrame\\ReadyCheck-Ready', 'Interface\\RaidFrame\\ReadyCheck-Waiting', 'Interface\\RaidFrame\\ReadyCheck-NotReady'
local MARK = { game = '|T' .. READY .. ':12:12|t', ok = '|T' .. READY .. ':12:12|t', spelling = '|T' .. WAIT .. ':12:12|t', missing = '|T' .. NOT_READY .. ':12:12|t' }
Q.RECOGNITION_MARKS = MARK

--- Pour un officier ou un Raid Leader dont la liste complète de la guilde est connue : fonction (inscription) → état, nom dans la guilde.
--- Sinon nil (rien d'affiché : un simple membre ne voit souvent que les membres connectés).
local function recognizer()
    local G = Q.GameCalendar
    if not (Q.IsStaff() and G and G.GuildMembers and G.Recognize) then return nil end
    local members, full = G.GuildMembers()
    if not full then return nil end
    return function(s) return G.Recognize(s, members, full) end
end

local function nameLine(s, recognize)
    local mark = recognize and MARK[(recognize(s))] or nil
    return roleIcon(s.role) .. '|c' .. classHex(s.class) .. Q.Safe(s.character) .. '|r' .. (mark and (' ' .. mark) or '')
end

local function legend()
    return MARK.ok .. ' pseudo reconnu dans la guilde   ' .. MARK.spelling .. ' écrit autrement dans la guilde   '
        .. MARK.missing .. ' pas trouvé dans la guilde (site ou Discord : pas invité dans le calendrier du jeu)'
end

local function names(listOfSignups, recognize)
    local out = {}
    for i, s in ipairs(listOfSignups) do
        if i > ROSTER_LINES then out[#out + 1] = '|c' .. Quintessence.Style.hex.muted .. '+' .. (#listOfSignups - ROSTER_LINES) .. ' autres|r'; break end
        out[#out + 1] = nameLine(s, recognize) .. (s.status == 'late' and ' |cffe8a33d(retard)|r' or '')
    end
    return #out > 0 and table.concat(out, '\n') or '|c' .. Quintessence.Style.hex.muted .. '—|r'
end

local frame
-- view : 'all' (tous les inscrits de l'événement général), 1 à 3 (un roster) ou 'assign' (vue « Composer », Raid Leaders)
local state = { tab = 'raid', selected = nil, offset = 0, raids = {}, view = 'all', assignOffset = 0 }
local refreshPending = false
local ASSIGN_ROWS = 13
local ASSIGN_TOP = 58 -- décompte des rosters et boutons au-dessus des lignes
local fillCount, clearArmedAt = 1, nil -- vue Composer : nombre de rosters proposé, 1er clic de « Tout retirer »
local calendarCache = { id = nil, at = 0, state = nil }

-- État du calendrier du jeu pour l'événement affiché (relu au plus toutes les 5 s : chaque lecture change de mois)
local function gameState(raid)
    local G = Q.GameCalendar
    if not G then return nil end
    if calendarCache.id ~= raid.id or GetTime() - calendarCache.at > 5 then
        calendarCache.id, calendarCache.at, calendarCache.state = raid.id, GetTime(), G.State(raid)
    end
    return calendarCache.state
end

local function renderCalendar(d, raid, count)
    local leader = Q.IsRaidLeader()
    d.calendarLabel:SetShown(leader)
    d.note:SetShown(not leader)
    for _, b in pairs(d.calendarButtons) do b:SetShown(false) end
    if not leader then
        -- un officier sans « RL » lit pourquoi il n'a plus ces boutons
        d.note:SetText(not Q.IsOfficer() and MEMBER_NOTE
            or OFFICER_NOTE .. (Q.RaidLeaderState(Quintessence.PlayerName()) == nil and UNREADABLE_NOTE or ''))
        return
    end
    local G = Q.GameCalendar
    local available, why = false, 'calendrier indisponible'
    if G then available, why = G.Available() end
    local gs = available and gameState(raid) or nil
    local busy = G and G.job
    local general = d.calendarButtons.general
    general:SetShown(true)
    -- (0.14.0) brouillon du général de cet événement : invitation en masse attendue, puis « Valider (N) »
    local draft = busy and busy.kind == 'draft' and busy.raid == raid.id and busy or nil
    if draft then
        general.mode = 'confirm'
        general:SetEnabled(draft.ready == true)
        general:SetLabel(draft.ready and ('Valider (' .. G.DraftCount() .. ')') or 'Liste des ' .. (draft.level or 60) .. '…')
    else
        -- (0.12.0) le général est sur invitation : « Mettre à jour » invite les nouveaux inscrits et règle les statuts
        general.mode = gs and gs.general and 'invite' or 'create'
        general:SetEnabled(available and not busy and gs ~= nil)
        general:SetLabel(gs and gs.general and 'Màj du général' or 'Créer le général') -- (129 px de large)
    end
    for n = 1, Q.MAX_GROUPS do
        local b = d.calendarButtons[n]
        local inGame = gs and gs.groups[n]
        -- un roster vidé après la création de son événement garde « Mettre à jour » (pour retirer ses invités)
        b:SetShown(n <= count or inGame == true)
        b.mode = inGame and 'invite' or 'create'
        b:SetLabel(inGame and ('Mettre à jour R' .. n) or ('Créer R' .. n))
        b:SetEnabled(available and not busy and gs ~= nil)
    end
    d.calendarButtons.read:SetShown(true)
    d.calendarButtons.read:SetEnabled(available and not busy)
    d.calendarLabel:SetText(not available and ('Calendrier du jeu : ' .. why)
        or draft and draft.ready and ('Calendrier du jeu : « ' .. draft.title .. ' » pas encore créé, clique « Valider » pour le créer avec les invités.')
        or busy and ('Calendrier du jeu : ' .. busy.label .. '…')
        or gs == nil and 'Calendrier du jeu : ferme sa fenêtre puis reviens ici' or 'Calendrier du jeu :')
end

-- Fiche d'un inscrit (0.17.0, module Fiches : Quintessence.FindSheet / ShowSheet, quinte-caract 0.21.0) : un pseudo du site
-- écrit autrement dans la guilde est cherché sous le nom de la guilde
local function sheetName(s)
    local recognize = recognizer()
    local found, guildName
    if recognize then found, guildName = recognize(s) end
    return found == 'spelling' and guildName or Q.CharKeyOf(s)
end

local NO_SHEET = 'Pas de fiche reçue : pas d\'addon, ou jamais connecté en même temps que toi.'
local function openSheet(s)
    if not Quintessence.ShowSheet then return Q.Print('Le module Fiches est absent ou trop ancien : mets à jour le pack de la guilde.') end
    -- Retour : la même vue, le même raid et la même position dans la liste (state n'est pas touché)
    local shown = Quintessence.ShowSheet(sheetName(s), { label = 'Retour à Composer', action = function() Quintessence.UI.Open('event') end })
    if not shown then Q.Print(Q.Safe(s.character) .. ' : ' .. NO_SHEET) end
end

local function sheetTooltip(self, s)
    if not (s and GameTooltip and Quintessence.FindSheet) then return end
    local key, sheet = Quintessence.FindSheet(sheetName(s))
    GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
    GameTooltip:SetText(Q.Safe(s.character))
    if key then
        GameTooltip:AddLine(className(sheet.class) .. ' niveau ' .. tostring(sheet.level or '?')
            .. (type(sheet.itemLevel) == 'number' and (' · iLvl ' .. string.format('%.1f', sheet.itemLevel)) or ''), 1, 1, 1)
        GameTooltip:AddLine('Clic : ouvrir sa fiche', 0.6, 0.6, 0.6)
    else GameTooltip:AddLine(NO_SHEET, 0.6, 0.6, 0.6, true) end
    GameTooltip:Show()
end

local ROLE_SHORT = { TANK = 'tank', HEAL = 'soigneur', DPS = 'DPS' }
local function rolePlural(n, word) return n .. ' ' .. word .. ((n > 1 and word ~= 'DPS') and 's' or '') end

local function renderAssign(d, raid)
    local list = Q.SignupList(raid.id)
    local count, size = Q.GroupCount(raid), raid.size or 40
    -- Décompte de chaque roster : places prises sur la taille du raid, rôles (présents et retardataires)
    local lines = {}
    for n = 1, math.max(count, 1) do
        local r = Q.GroupRoster(raid.id, n)
        local over = r.confirmed > size
        local hex = Quintessence.Style.hex
        lines[#lines + 1] = '|c' .. hex.gold .. 'Roster ' .. n .. '|r  |c' .. (over and hex.red or hex.text)
            .. r.confirmed .. '/' .. size .. '|r  ·  ' .. roleIcon('TANK') .. rolePlural(#r.TANK, ROLE_SHORT.TANK) .. '  ·  '
            .. roleIcon('HEAL') .. rolePlural(#r.HEAL, ROLE_SHORT.HEAL) .. '  ·  ' .. roleIcon('DPS') .. #r.DPS .. ' DPS' .. (#r.other > 0 and ('  ·  ' .. #r.other .. ' pas sûr(s)') or '')
            .. (over and (' |c' .. hex.red .. '(trop de monde)|r') or '')
    end
    d.assign.summary:SetText(table.concat(lines, '\n'))
    local waiting = 0
    for _, s in ipairs(list) do
        if (s.status == 'present' or s.status == 'late') and Q.GroupOf(raid.id, Q.CharKeyOf(s)) == 0 then waiting = waiting + 1 end
    end
    local suggested = Q.SuggestedRosters(raid)
    fillCount = suggested
    d.assign.fill:SetLabel('Remplir · ' .. suggested .. ' roster' .. (suggested > 1 and 's' or ''))
    d.assign.fill:SetEnabled(waiting > 0)
    if not (clearArmedAt and GetTime() - clearArmedAt < 5) then clearArmedAt = nil; d.assign.clear:SetLabel('Tout retirer') end
    d.assign.clear:SetEnabled(count > 0)
    local lineup = Q.ComposeRows(list) -- un titre par classe, puis ses inscrits (0.17.0)
    state.assignOffset = math.max(0, math.min(state.assignOffset, #lineup - ASSIGN_ROWS))
    local recognize = recognizer()
    for i = 1, ASSIGN_ROWS do
        local row, line = d.assign.rows[i], lineup[state.assignOffset + i]
        local s = line and line.signup
        row.signup = s
        row.open:SetShown(s ~= nil)
        for g = 0, Q.MAX_GROUPS do row.groups[g]:SetShown(s ~= nil) end
        if line and line.header then
            row.name:SetText('|c' .. classHex(line.class) .. Q.Safe(className(line.class)) .. '|r |c' .. Quintessence.Style.hex.muted .. '(' .. line.count .. ')|r')
            row.info:SetText('')
            row:Show()
        elseif s then
            local n = Q.GroupOf(raid.id, Q.CharKeyOf(s))
            row.name:SetText(nameLine(s, recognize))
            local found, guildName
            if recognize then found, guildName = recognize(s) end
            row.info:SetText('|c' .. (STATUS_HEX[s.status] or 'ffffffff') .. Q.STATUS_LABELS[s.status] .. '|r'
                .. (found == 'missing' and ' · |cffe5484dpas dans la guilde|r'
                    or found == 'spelling' and (' · guilde : ' .. Q.Safe(guildName)) or ''))
            for g = 0, Q.MAX_GROUPS do row.groups[g]:SetActive(n == g) end
            row:Show()
        else row:Hide() end
    end
    d.assign.hint:SetText(#list == 0 and 'Personne d\'inscrit pour l\'instant.'
        or (#list .. ' inscrit(s), absents masqués · ' .. waiting .. ' à placer · clic sur un pseudo : sa fiche · molette : défiler · '
            .. 'choix envoyé au site' .. (recognize and ('\n' .. legend()) or '')))
end

local function renderDetails()
    local d, raid = frame.details, state.selected and QuinteEventDB.raids[state.selected]
    if not raid then d:Hide(); frame.detailsEmpty:Show(); return end
    frame.detailsEmpty:Hide(); d:Show()
    local roster, mine = Q.Roster(raid.id), Q.MySignup(raid.id)
    local closed = Q.IsClosed(raid)
    local count = Q.GroupCount(raid)
    local leader = Q.IsRaidLeader()
    if state.view == 'assign' and not leader then state.view = 'all' end
    if type(state.view) == 'number' and state.view > count then state.view = 'all' end
    d.title:SetText(raid.title)
    d.meta:SetText((Q.IsOptional(raid) and ('|c' .. Quintessence.Style.hex.mint .. 'Raid facultatif|r · ') or '') .. (raid.instanceName or raid.instance or '') .. ' · ' .. Q.FormatDate(raid.startsAt) .. ' · '
        .. roster.confirmed .. '/' .. raid.size .. ' inscrits' .. (count > 0 and (' · ' .. count .. ' roster' .. (count > 1 and 's' or '')) or '')
        .. (closed and ' · |c' .. Quintessence.Style.hex.red .. 'fermé|r' or ''))
    d.description:SetText(raid.description or '')
    local myGroup = mine and Q.GroupOf(raid.id, Q.Key()) or 0
    d.mine:SetText(mine and ('Ton inscription : ' .. Q.ROLE_LABELS[mine.role] .. ' · |c' .. (STATUS_HEX[mine.status] or 'ffffffff')
        .. Q.STATUS_LABELS[mine.status] .. '|r' .. ((myGroup > 0 and myGroup <= count) and (' · |c' .. Quintessence.Style.hex.gold .. 'Roster ' .. myGroup .. '|r')
        or (count > 0 and ' · pas dans un roster pour l\'instant' or ''))) or ('|c' .. Quintessence.Style.hex.red .. 'Tu n\'es pas inscrit.|r'))
    -- Onglets de la composition : tous les inscrits, chaque roster, Composer (Raid Leaders)
    d.viewTabs.all:SetActive(state.view == 'all')
    for n = 1, Q.MAX_GROUPS do
        d.viewTabs[n]:SetShown(n <= count)
        d.viewTabs[n]:SetActive(state.view == n)
        if n <= count then d.viewTabs[n]:SetLabel('Roster ' .. n .. ' (' .. Q.GroupRoster(raid.id, n).confirmed .. '/' .. raid.size .. ')') end
    end
    d.viewTabs.assign:SetShown(leader)
    d.viewTabs.assign:SetActive(state.view == 'assign')
    renderCalendar(d, raid, count)
    d.elsewhere:SetText(closed and 'Les inscriptions sont fermées.'
        or 'Pour t\'inscrire ou changer ta réponse : Discord (boutons de l\'annonce) ou le site de la guilde.')
    local assigning = state.view == 'assign'
    d.assign:SetShown(assigning)
    for _, column in pairs(d.columns) do column.title:SetShown(not assigning); column.list:SetShown(not assigning) end
    d.others:SetShown(not assigning)
    if assigning then return renderAssign(d, raid) end
    local shown = type(state.view) == 'number' and Q.GroupRoster(raid.id, state.view) or roster
    local recognize = recognizer()
    for role, column in pairs(d.columns) do
        column.title:SetText(roleIcon(role) .. Q.ROLE_LABELS[role] .. ' (' .. #shown[role] .. ')')
        column.list:SetText(names(shown[role], recognize))
    end
    local others = {}
    if type(state.view) == 'number' then
        local parts = {}
        for _, s in ipairs(shown.other) do parts[#parts + 1] = nameLine(s, recognize) .. ' (' .. Q.STATUS_LABELS[s.status] .. ')' end
        if #parts > 0 then others[1] = 'Pas sûrs : ' .. table.concat(parts, ', ') end
        others[#others + 1] = shown.confirmed .. '/' .. raid.size .. ' dans ce roster, le même soir que l\'événement général.'
    else
        for _, key in ipairs({ 'bench', 'tentative', 'absent' }) do
            if #roster[key] > 0 then
                local parts = {}
                for _, s in ipairs(roster[key]) do parts[#parts + 1] = nameLine(s, recognize) end
                others[#others + 1] = Q.STATUS_LABELS[key] .. ' : ' .. table.concat(parts, ', ')
            end
        end
    end
    if recognize then others[#others + 1] = legend() end
    d.others:SetText(table.concat(others, '\n'))
end

local function renderList()
    local raids = state.raids
    state.offset = math.max(0, math.min(state.offset, #raids - LIST_ROWS))
    for i = 1, LIST_ROWS do
        local row, raid = frame.rows[i], raids[state.offset + i]
        row.raidId = raid and raid.id
        if raid then
            local mine = Q.MySignup(raid.id)
            row.date:SetText(Q.FormatDate(raid.startsAt) .. '  ·  |c' .. (mine and STATUS_HEX[mine.status] or Quintessence.Style.hex.red)
                .. (mine and MINE_TEXT[mine.status] or 'Pas inscrit') .. '|r')
            row.title:SetText(raid.title)
            row.count:SetText(Q.Roster(raid.id).confirmed .. '/' .. raid.size)
            row.dot:SetColorTexture(mine and (mine.status == 'absent' and 0.9 or mine.status == 'present' and 0.25 or 0.9) or 0.45,
                mine and (mine.status == 'absent' and 0.28 or mine.status == 'present' and 0.85 or 0.64) or 0.45,
                mine and (mine.status == 'absent' and 0.3 or mine.status == 'present' and 0.35 or 0.24) or 0.45, 1)
            row:SetSelected(state.selected == raid.id)
            row:Show()
        else row:Hide() end
    end
    frame.empty:SetText(EMPTY[state.tab])
    frame.empty:SetShown(#raids == 0)
    frame.feed:SetText(QuinteEventDB.feedGenerated and ('Liste du site du ' .. date('%d/%m à %H:%M', QuinteEventDB.feedGenerated))
        or 'Aucune liste reçue du site : elle arrive par un officier connecté.')
end

function UI.Refresh()
    if not frame or not frame:IsVisible() then return end
    state.raids = Q.UpcomingRaids(state.tab)
    for key, button in pairs(frame.tabs) do
        button:SetLabel(Q.TAB_LABELS[key] .. ' (' .. #Q.UpcomingRaids(key) .. ')')
        button:SetActive(state.tab == key)
    end
    local current = state.selected and QuinteEventDB.raids[state.selected]
    if not current or Q.TabOf(current) ~= state.tab then state.selected = nil end
    if not state.selected and state.raids[1] then state.selected = state.raids[1].id end
    renderList(); renderDetails()
end

function UI.OnDataChanged()
    calendarCache.at = 0
    if not frame or not frame:IsVisible() or refreshPending then return end
    refreshPending = true
    C_Timer.After(0.3, function() refreshPending = false; Q.Run('fenêtre', UI.Refresh) end)
end

local function create(parent)
    frame = CreateFrame('Frame', nil, parent)
    frame:SetAllPoints(parent)

    -- Trois onglets au-dessus de la liste (0.19.0 : raids facultatifs à part), sur sa largeur
    frame.tabs = {}
    local tabGap = 6
    local tabW = math.floor((LIST_W - (#Q.TABS - 1) * tabGap) / #Q.TABS)
    for i, key in ipairs(Q.TABS) do
        local button = S.Button(frame, Q.TAB_LABELS[key], tabW, 26, 'ghost')
        button:SetPoint('TOPLEFT', (i - 1) * (tabW + tabGap), 0)
        button:SetScript('OnClick', function()
            state.tab, state.selected, state.offset = key, nil, 0
            Q.Run('onglet', UI.Refresh)
        end)
        frame.tabs[key] = button
    end
    local listBg = S.Box(frame, S.colors.panel, S.colors.line)
    listBg:SetPoint('TOPLEFT', 0, -34); listBg:SetSize(LIST_W, LIST_ROWS * LIST_H + 10)
    frame.rows = {}
    for i = 1, LIST_ROWS do
        local row = S.Row(frame, LIST_W - 2, LIST_H - 2)
        row:SetPoint('TOPLEFT', 1, -39 - (i - 1) * LIST_H)
        row.dot = row:CreateTexture(nil, 'ARTWORK'); row.dot:SetSize(8, 8); row.dot:SetPoint('LEFT', 12, 0)
        row.date = text(row, 'GameFontDisableSmall'); row.date:SetPoint('TOPLEFT', 28, -4)
        row.title = text(row, 'GameFontHighlight'); row.title:SetPoint('TOPLEFT', 28, -19); row.title:SetPoint('RIGHT', -50, 0)
        row.count = S.Text(row, 12, S.colors.gold, 'RIGHT'); row.count:SetPoint('RIGHT', -12, 0)
        row:SetScript('OnClick', function(self)
            if self.raidId then state.selected = self.raidId; Q.Run('sélection', function() renderList(); renderDetails() end) end
        end)
        frame.rows[i] = row
    end
    frame:EnableMouseWheel(true)
    frame:SetScript('OnMouseWheel', function(_, delta)
        state.offset = state.offset - delta
        Q.Run('défilement', renderList)
    end)
    frame.empty = text(frame, 'GameFontDisable', 'CENTER')
    frame.empty:SetPoint('CENTER', listBg, 'CENTER'); frame.empty:SetWidth(LIST_W - 36); frame.empty:SetWordWrap(true)
    frame.feed = text(frame, 'GameFontDisableSmall')
    frame.feed:SetPoint('BOTTOMLEFT', 2, 4); frame.feed:SetWidth(LIST_W); frame.feed:SetWordWrap(true)

    -- Détail du raid choisi
    local detailsBg = S.Box(frame, S.colors.panel, S.colors.line)
    detailsBg:SetPoint('TOPLEFT', DETAIL_X, -34); detailsBg:SetSize(W - DETAIL_X, H - 34)
    local d = CreateFrame('Frame', nil, frame)
    d:SetPoint('TOPLEFT', DETAIL_X + 16, -48); d:SetSize(DW, H - 62)
    d.title = text(d, 'GameFontNormalLarge'); d.title:SetPoint('TOPLEFT', 0, 0); d.title:SetPoint('RIGHT', 0, 0)
    d.meta = text(d, 'GameFontDisableSmall'); d.meta:SetPoint('TOPLEFT', 0, -24); d.meta:SetPoint('RIGHT', 0, 0)
    d.description = text(d, 'GameFontHighlightSmall'); d.description:SetPoint('TOPLEFT', 0, -44); d.description:SetWidth(DW)
    d.description:SetWordWrap(true); d.description:SetHeight(42); d.description:SetJustifyV('TOP')
    d.mine = text(d, 'GameFontNormal'); d.mine:SetPoint('TOPLEFT', 0, -92)
    local function button(parent, label, x, y, width, onClick)
        local b = S.Button(parent, label, width, 28, 'ghost')
        b:SetPoint('TOPLEFT', x, y)
        b:SetScript('OnClick', onClick)
        return b
    end
    -- (0.18.0 : plus de boutons Tank / Soigneur / DPS ni En retard / Incertain / Absent, pour personne)
    d.elsewhere = text(d, 'GameFontDisableSmall'); d.elsewhere:SetPoint('TOPLEFT', 0, -112); d.elsewhere:SetWidth(DW)
    -- Onglets de la composition : tous les inscrits, chaque roster, vue « Composer » (Raid Leaders)
    local TAB_W = math.floor((DW - 4 * 6) / 5)
    local function view(key)
        return function()
            state.view, state.assignOffset = key, 0
            Q.Run('vue', renderDetails)
        end
    end
    d.viewTabs = { all = button(d, 'Tous les inscrits', 0, -138, TAB_W, view('all')) }
    for n = 1, Q.MAX_GROUPS do d.viewTabs[n] = button(d, 'Roster ' .. n, n * (TAB_W + 6), -138, TAB_W, view(n)) end
    d.viewTabs.assign = button(d, 'Composer', 4 * (TAB_W + 6), -138, TAB_W, view('assign'))
    d.columns = {}
    for i, role in ipairs(Q.ROLES) do
        local column = {}
        column.title = text(d, 'GameFontNormalSmall'); column.title:SetPoint('TOPLEFT', (i - 1) * (BTN_W + 8), -174)
        column.list = text(d, 'GameFontHighlightSmall'); column.list:SetPoint('TOPLEFT', (i - 1) * (BTN_W + 8), -192)
        column.list:SetWidth(BTN_W); column.list:SetWordWrap(true); column.list:SetJustifyV('TOP')
        d.columns[role] = column
    end
    -- Composer : décompte des rosters, remplissage automatique, puis une ligne par inscrit avec quatre boutons
    -- (aucun, R1, R2, R3) ; molette pour défiler
    local assign = CreateFrame('Frame', nil, d)
    assign:SetPoint('TOPLEFT', 0, -172); assign:SetSize(DW, ASSIGN_TOP + ASSIGN_ROWS * 22 + 24)
    assign.summary = text(assign, 'GameFontHighlightSmall'); assign.summary:SetPoint('TOPLEFT', 0, 0)
    assign.summary:SetWidth(DW - 176); assign.summary:SetWordWrap(true); assign.summary:SetJustifyV('TOP')
    assign.fill = S.Button(assign, 'Remplir', 166, 24, 'ghost')
    assign.fill:SetPoint('TOPRIGHT', 0, 0)
    assign.fill:SetScript('OnClick', function()
        local placed, left = Q.AutoFill(state.selected, fillCount)
        if placed == false then Q.Print(left)
        else Q.Print('Rosters : ' .. placed .. ' joueur(s) placé(s)' .. ((left or 0) > 0 and (', ' .. left .. ' sans place (rosters pleins)') or '') .. '.') end
        Q.Run('fenêtre', UI.Refresh)
    end)
    assign.clear = S.Button(assign, 'Tout retirer', 166, 24, 'ghost')
    assign.clear:SetPoint('TOPRIGHT', 0, -28)
    assign.clear:SetScript('OnClick', function(self)
        -- deux clics : le premier demande confirmation (5 s)
        if not (clearArmedAt and GetTime() - clearArmedAt < 5) then
            clearArmedAt = GetTime(); self:SetLabel('Confirmer : tout retirer')
            return
        end
        clearArmedAt = nil
        local cleared, why = Q.ClearGroups(state.selected)
        if cleared == false then Q.Print(why) else Q.Print('Rosters : ' .. cleared .. ' joueur(s) retiré(s).') end
        Q.Run('fenêtre', UI.Refresh)
    end)
    assign:EnableMouseWheel(true)
    assign:SetScript('OnMouseWheel', function(_, delta)
        state.assignOffset = state.assignOffset - delta * 3 -- (titres de classe en plus : trois lignes par cran, comme Fiches)
        if GameTooltip then GameTooltip:Hide() end -- (un autre joueur passe sous le curseur)
        Q.Run('défilement', renderDetails)
    end)
    assign.rows = {}
    local GROUP_LABELS = { [0] = 'Aucun', 'R1', 'R2', 'R3' }
    for i = 1, ASSIGN_ROWS do
        local row = CreateFrame('Frame', nil, assign)
        row:SetPoint('TOPLEFT', 0, -ASSIGN_TOP - (i - 1) * 22); row:SetSize(DW, 22)
        row.name = text(row, 'GameFontHighlightSmall'); row.name:SetPoint('LEFT', 0, 0); row.name:SetWidth(240)
        -- Clic sur le pseudo : sa fiche (bouton transparent posé sur le nom, éclairé au survol)
        row.open = CreateFrame('Button', nil, row); row.open:SetPoint('LEFT', 0, 0); row.open:SetSize(240, 20)
        row.open.hoverBg = S.Fill(row.open, 'HIGHLIGHT', S.colors.hover); row.open.hoverBg:SetAllPoints()
        row.open:SetScript('OnClick', function() if row.signup then Q.Run('fiche', openSheet, row.signup) end end)
        row.open:SetScript('OnEnter', function(self) Q.Run('infobulle', sheetTooltip, self, row.signup) end)
        row.open:SetScript('OnLeave', function() if GameTooltip then GameTooltip:Hide() end end)
        row.info = text(row, 'GameFontDisableSmall'); row.info:SetPoint('LEFT', 246, 0); row.info:SetWidth(170)
        row.groups = {}
        for g = 0, Q.MAX_GROUPS do
            local b = S.Button(row, GROUP_LABELS[g], 56, 20, 'ghost')
            b:SetPoint('LEFT', 424 + g * 60, 0)
            b:SetScript('OnClick', function()
                local s = row.signup
                if not s then return end
                local ok, reason = Q.SetGroup(state.selected, Q.CharKeyOf(s), g)
                if not ok and reason then Q.Print(reason) end
                Q.Run('fenêtre', UI.Refresh)
            end)
            row.groups[g] = b
        end
        assign.rows[i] = row
    end
    assign.hint = text(assign, 'GameFontDisableSmall'); assign.hint:SetPoint('BOTTOMLEFT', 0, 0); assign.hint:SetWidth(DW)
    assign:Hide()
    d.assign = assign
    d.others = text(d, 'GameFontDisableSmall'); d.others:SetPoint('BOTTOMLEFT', 0, 60); d.others:SetWidth(DW); d.others:SetWordWrap(true)
    -- Calendrier du jeu (Raid Leaders) : créer l'événement général et chaque roster (un clic : obligatoire pour le jeu),
    -- mettre l'événement d'un roster d'accord avec lui (inviter les nouveaux, retirer les sortis), relire les réponses
    d.calendarLabel = text(d, 'GameFontNormalSmall'); d.calendarLabel:SetPoint('BOTTOMLEFT', 0, 36); d.calendarLabel:SetWidth(DW)
    local CAL_W = math.floor((DW - 4 * 6) / 5)
    local function calendarAction(fn)
        local ok, reason = Q.Call(fn)
        if ok == false then Q.Print('Calendrier du jeu : erreur (' .. Q.Safe(reason) .. ').') end
        calendarCache.at = 0
        Q.Run('fenêtre', UI.Refresh)
    end
    local function calendarButton(label, x, onClick)
        local b = S.Button(d, label, CAL_W, 24, 'ghost')
        b:SetPoint('BOTTOMLEFT', x, 8)
        b:SetScript('OnClick', function(self) calendarAction(function() onClick(self) end) end)
        b:Hide()
        return b
    end
    d.calendarButtons = {
        general = calendarButton('Créer le général', 0, function(self)
            local G = Q.GameCalendar
            local ok, reason
            if self.mode == 'confirm' then ok, reason = G.Confirm()
            elseif self.mode == 'invite' then ok, reason = G.Invite(state.selected, nil) else ok, reason = G.Create(state.selected, nil) end
            if not ok then Q.Print(reason) end
        end),
        read = calendarButton('Synchroniser', 4 * (CAL_W + 6), function()
            if not Q.GameCalendar.Scan(true) then Q.Print('Lecture impossible maintenant : hors combat, fenêtre du calendrier du jeu fermée.') end
        end),
    }
    for n = 1, Q.MAX_GROUPS do
        d.calendarButtons[n] = calendarButton('Créer R' .. n, n * (CAL_W + 6), function(self)
            local G = Q.GameCalendar
            local ok, reason
            if self.mode == 'invite' then ok, reason = G.Invite(state.selected, n) else ok, reason = G.Create(state.selected, n) end
            if not ok then Q.Print(reason) end
        end)
    end
    -- (membres et officiers sans « RL » : à la place des boutons du calendrier du jeu)
    local note = text(d, 'GameFontDisableSmall'); note:SetPoint('BOTTOMLEFT', 0, 8); note:SetWidth(DW); note:SetWordWrap(true)
    d.note = note
    frame.details = d
    frame.detailsEmpty = text(frame, 'GameFontDisable', 'CENTER')
    frame.detailsEmpty:SetPoint('TOPLEFT', DETAIL_X + 16, -300); frame.detailsEmpty:SetWidth(DW)
    frame.detailsEmpty:SetText('Choisis un événement dans la liste.')
    frame:SetScript('OnShow', function() Q.Run('fenêtre', UI.Refresh) end)
    frame:Hide()
end

function UI.Open()
    if not Q.ready and Q.Init then Q.Init() end
    if not Q.ready then return Q.Print('Addon pas encore initialisé : reconnecte-toi ou fais /reload.') end
    Quintessence.UI.Open('event')
end

function UI.Toggle() Quintessence.UI.Toggle('event') end
--- Choisit l'événement et la vue affichés ('all', 1 à 3, 'assign' = Composer) : raccourci pour les commandes et les tests.
function UI.Show(raidId, viewKey)
    -- (0.18.0) l'onglet suit l'événement : une activité ouverte depuis l'accueil tombait sur le premier raid
    local raid = raidId and QuinteEventDB.raids[raidId]
    if raid then
        if state.tab ~= Q.TabOf(raid) then state.tab, state.offset = Q.TabOf(raid), 0 end
        state.selected = raidId
    end
    if viewKey then state.view, state.assignOffset = viewKey, 0 end
    Q.Run('fenêtre', UI.Refresh)
end

-- ---------------------------------------------------------------------------
-- Accueil de Quintessence (conteneur 1.49.0) : grande tuile Prochain événement et inscriptions manquantes
-- ---------------------------------------------------------------------------
local DAYS = { 'dim.', 'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.' }
local function hourText(ts)
    local h, m = tonumber(date('%H', ts)), date('%M', ts)
    return m == '00' and (h .. ' h') or (h .. ' h ' .. m)
end
--- « ce soir à 20 h 45 », « demain à 21 h », « jeu. 20/11 à 21 h » (heure du royaume).
function Q.WhenText(ts, now)
    now = now or Q.Now()
    local day, today, tomorrow = date('%Y%m%d', ts), date('%Y%m%d', now), date('%Y%m%d', now + 86400)
    if day == today then return (tonumber(date('%H', ts)) >= 17 and 'ce soir' or 'aujourd’hui') .. ' à ' .. hourText(ts) end
    if day == tomorrow then return 'demain à ' .. hourText(ts) end
    return DAYS[tonumber(date('%w', ts)) + 1] .. ' ' .. date('%d/%m', ts) .. ' à ' .. hourText(ts)
end
local function countdown(ts, now)
    local left = ts - now
    if left <= 0 then return 'en cours' end
    if left < 3600 then return 'dans ' .. math.max(1, math.floor(left / 60)) .. ' min' end
    if left < 86400 then
        local h, m = math.floor(left / 3600), math.floor(left % 3600 / 60)
        return 'dans ' .. h .. ' h' .. (m > 0 and (' ' .. string.format('%02d', m)) or '')
    end
    return 'dans ' .. math.floor(left / 86400 + 0.5) .. ' j'
end
--- Fin du verrou de raid du personnage connecté sur cette instance (relevé de quinte-caract), nil s'il n'y en a pas.
local function lockedUntil(raid, now)
    local db = type(QuinteCaractDB) == 'table' and type(QuinteCaractDB.characters) == 'table' and QuinteCaractDB.characters
    local mine = db and db[Q.Key()]
    local locks = type(mine) == 'table' and type(mine.lockouts) == 'table' and mine.lockouts
    local at = locks and raid.instance and tonumber(locks[raid.instance])
    return at and at > now and at or nil
end
-- Statuts en minuscules (string.lower abîme les lettres accentuées selon la langue du client)
local STATUS_WORDS = { present = 'présent', late = 'en retard', tentative = 'incertain', absent = 'absent', bench = 'en réserve' }
local function plural(n, word) return n .. ' ' .. word .. (n > 1 and 's' or '') end
local function openRaid(id) return function() Quintessence.UI.Open('event'); UI.Show(id) end end

function Q.Home(now)
    if not Q.ready then return nil end
    now = now or Q.Now()
    local raids, out = Q.UpcomingRaids(), { todo = {} }
    local raid = raids[1]
    if not raid then
        out.main = { kicker = 'Prochain événement', title = 'Aucun événement prévu',
            lines = { { 'Le calendrier de la guilde est vide pour l’instant.', 'muted' },
                { 'Les événements arrivent du site avec Quinte-sync (ou /reload après une mise à jour).', 'muted' } },
            hint = 'Clic : ouvrir le calendrier', action = function() Quintessence.UI.Open('event') end }
        return out
    end
    local lines, mine = {}, Q.MySignup(raid.id)
    lines[#lines + 1] = { Q.WhenText(raid.startsAt, now) .. '  ·  ' .. countdown(raid.startsAt, now), 'text' }
    if mine then
        local tone = mine.status == 'absent' and 'red' or ((mine.status == 'present') and 'mint' or 'gold')
        lines[#lines + 1] = { 'Tu es inscrit : ' .. (Q.ROLE_LABELS[mine.role] or mine.role) .. ', ' .. (STATUS_WORDS[mine.status] or mine.status), tone }
        if Q.GroupCount(raid) > 0 then
            local g = Q.GroupOf(raid.id, Q.Key())
            lines[#lines + 1] = { g > 0 and ('Ton roster : roster ' .. g) or 'Pas encore dans un roster', g > 0 and 'text' or 'muted' }
        end
    elseif Q.IsClosed(raid) then lines[#lines + 1] = { 'Inscriptions fermées', 'muted' }
    elseif Q.IsOptional(raid) then lines[#lines + 1] = { 'Tu n’es pas inscrit (raid facultatif, viens si tu veux)', 'muted' }
    else lines[#lines + 1] = { 'Tu n’es pas encore inscrit', 'red' } end
    local until_ = Q.KindOf(raid) == 'raid' and lockedUntil(raid, now)
    if until_ then
        lines[#lines + 1] = { 'Attention : ce personnage est déjà verrouillé sur ce raid jusqu’à ' .. DAYS[tonumber(date('%w', until_)) + 1] .. ' ' .. hourText(until_), 'red' }
    end
    local r = Q.Roster(raid.id)
    lines[#lines + 1] = { 'Inscrits : ' .. r.confirmed .. '/' .. (raid.size or 40) .. '  ·  ' .. plural(#r.TANK, 'tank') .. '  ·  '
        .. plural(#r.HEAL, 'soigneur') .. '  ·  ' .. #r.DPS .. ' DPS', 'text' }
    if #r.tentative + #r.absent > 0 then
        lines[#lines + 1] = { 'Incertains : ' .. #r.tentative .. '  ·  Absents : ' .. #r.absent, 'muted' }
    end
    if type(raid.description) == 'string' and raid.description ~= '' then
        local first = raid.description:gsub('[\r\n]+.*', '')
        if #first > 110 then first = first:sub(1, 107):gsub('[\128-\191]*$', ''):gsub('[\192-\255]$', '') .. '…' end
        lines[#lines + 1] = { Q.Safe(first), 'muted' }
    end
    for i = 2, math.min(3, #raids) do
        local nextRaid = raids[i]
        lines[#lines + 1] = { 'Ensuite : ' .. Q.Safe(nextRaid.title) .. (Q.IsOptional(nextRaid) and ' (facultatif)' or '') .. ', ' .. Q.WhenText(nextRaid.startsAt, now)
            .. (Q.MySignup(nextRaid.id) and ' (inscrit)' or ''), 'muted' }
    end
    out.main = { kicker = Q.IsOptional(raid) and 'Prochain raid facultatif' or Q.KindOf(raid) == 'raid' and 'Prochain raid' or 'Prochain événement', title = Q.Safe(raid.title),
        lines = lines, hint = 'Clic : voir l’événement · inscription sur Discord ou le site',
        action = openRaid(raid.id) }
    -- À faire : événements des 7 prochains jours sans inscription (rouge dans les 48 h, jamais pour un raid facultatif)
    for _, e in ipairs(raids) do
        if #out.todo >= 3 then break end
        if e.startsAt > now and e.startsAt < now + 7 * 86400 and not Q.IsClosed(e) and not Q.MySignup(e.id) then
            out.todo[#out.todo + 1] = { text = 'Pas inscrit : ' .. Q.Safe(e.title) .. (Q.IsOptional(e) and ' (facultatif)' or '') .. ', ' .. Q.WhenText(e.startsAt, now),
                tone = e.startsAt < now + 48 * 3600 and not Q.IsOptional(e) and 'red' or 'gold', order = 10, action = openRaid(e.id) }
        end
    end
    return out
end

-- Onglet « Calendrier » de la fenêtre Quintessence
Quintessence:RegisterModule({
    id = 'event', title = 'Événements', order = 30, icon = 'Interface\\Icons\\INV_Misc_Bone_HumanSkull_01', version = Q.version, width = W, height = H,
    create = function(parent) create(parent); return frame end,
    refresh = function() UI.Refresh() end,
    home = function() return Q.Home() end,
    summary = function()
        if not Q.ready then return nil end
        local raids = Q.UpcomingRaids()
        local nextRaid = raids[1]
        return #Q.UpcomingRaids('raid') .. ' raid(s), ' .. #Q.UpcomingRaids('optional') .. ' facultatif(s), ' .. #Q.UpcomingRaids('activity') .. ' activité(s)' .. (nextRaid and (' · prochain : ' .. Q.Safe(nextRaid.title) .. ', ' .. Q.FormatDate(nextRaid.startsAt)
            .. (Q.MySignup(nextRaid.id) and '' or ' |cffe8a33d(non inscrit)|r')) or '')
    end,
})
