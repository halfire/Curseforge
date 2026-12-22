local _, Q = ...
--[[
  Éléments communs aux fenêtres : champ simple, icône d'objet, liste défilante, fenêtre qui retient sa place, questions.
  Tout vient de Quintessence.Style (trois thèmes) ; aucune couleur en dur, sauf celles choisies pour les réponses.
]]
local Core = Quintessence
local S = Core.Style
local W = {}
Q.W = W

function W.Button(parent, label, x, y, width, fn, kind, height)
    local b = S.Button(parent, label, width, height or 26, kind or 'ghost')
    b:SetPoint('TOPLEFT', x, y)
    b:SetScript('OnClick', function(...) Q.Run('bouton ' .. tostring(label), fn, ...) end)
    return b
end
--- Libellé de bouton dans la couleur d'une réponse (le thème Futuriste met les libellés en capitales, codes de couleur compris).
function W.PaintLabel(button, text, hex)
    text = Q.Safe(text)
    button.label:SetText(Q.Paint(S.IsFuture() and S.Upper(text) or text, hex))
end
--- Titre de section ; les capitales du thème Moderne gardent leurs accents.
function W.Heading(parent, x, y, text)
    local h = S.Heading(parent, text)
    if not S.IsClassic() and not S.IsFuture() and S.Upper then h:SetText(S.Upper(text)) end
    h:SetPoint('TOPLEFT', x, y)
    return h
end
function W.Text(parent, x, y, width, size, color, justify)
    local t = S.Text(parent, size or S.size.md, color or S.colors.text, justify)
    t:SetPoint('TOPLEFT', x, y)
    if width then t:SetWidth(width) end
    return t
end
--- Texte sur plusieurs lignes.
function W.Note(parent, x, y, width, text, size)
    local t = W.Text(parent, x, y, width, size or S.size.sm, S.colors.muted)
    t:SetWordWrap(true)
    t:SetText(text or '')
    return t
end
--- Champ d'une ligne sans loupe. fn(texte) à la validation (Entrée ou sortie du champ).
function W.Field(parent, x, y, width, placeholder, maxLetters, fn)
    local box = S.Box(parent, S.colors.raised, S.colors.line, 'EditBox')
    box:SetSize(width, 24)
    box:SetPoint('TOPLEFT', x, y)
    box:SetAutoFocus(false)
    if ChatFontNormal and box.SetFontObject then box:SetFontObject(ChatFontNormal) end
    if box:SetFont(S.Font(), 12, '') == false then box:SetFont(STANDARD_TEXT_FONT or 'Fonts\\FRIZQT__.TTF', 12, '') end
    box:SetTextColor(unpack(S.colors.text))
    box:SetTextInsets(8, 6, 0, 0)
    box:SetMaxLetters(maxLetters or 120)
    box.hint = S.Text(box, 12, S.colors.muted)
    box.hint:SetPoint('LEFT', 8, 0)
    box.hint:SetWidth(width - 14)
    box.hint:SetText(placeholder or '')
    local function hint() box.hint:SetShown((box:GetText() or '') == '') end
    function box:Set(text) self:SetText(text or ''); hint() end
    --- Valeur enregistrée, sauf si le joueur est en train d'écrire.
    function box:Sync(text) if not S.Call(self, 'HasFocus') then self:Set(text) end end
    function box:Hint(text) self.hint:SetText(text or '') end
    box:SetScript('OnTextChanged', function() hint(); if box.onText then Q.Run('champ', box.onText, box:GetText() or '') end end)
    box:SetScript('OnEditFocusGained', function() box:SetBackdropBorderColor(unpack(S.colors.gold)) end)
    box:SetScript('OnEditFocusLost', function()
        box:SetBackdropBorderColor(unpack(S.colors.line))
        if fn then Q.Run('champ', fn, box:GetText() or '') end
    end)
    box:SetScript('OnEscapePressed', function() box:ClearFocus() end)
    box:SetScript('OnEnterPressed', function() if box.onEnter then Q.Run('champ', box.onEnter, box:GetText() or '') end; box:ClearFocus() end)
    return box
end

-- Pages de la fenêtre de l'addon : { id, label, w, leader = réservée à qui dirige, create(cadre) → refresh() }
Q.pages = {}
function Q.AddPage(def) Q.pages[#Q.pages + 1] = def end

--- Choix du rôle au conseil : Non, Observe, Vote, Adjoint (210 px). get() → rôle ou nil, set(rôle ou nil).
function W.Role(parent, x, y, get, set)
    local f = CreateFrame('Frame', nil, parent)
    f:SetSize(212, 22)
    f:SetPoint('TOPLEFT', x, y)
    f.buttons = {}
    local at = 0
    for n, def in ipairs({ { nil, 'Non', 38 }, { 'observe', 'Observe', 62 }, { 'vote', 'Vote', 44 }, { 'lead', 'Adjoint', 58 } }) do
        local b = W.Button(f, def[2], at, 0, def[3], function() set(def[1]) end, 'ghost', 22)
        b.role = def[1]
        if def[1] then S.Tooltip(b, def[2], { Q.ROLE_HELP[def[1]] }) end
        f.buttons[n] = b
        at = at + def[3] + 3
    end
    function f:refresh() local now = get(); for _, b in ipairs(self.buttons) do b:SetActive(b.role == now) end end
    return f
end

--- Case à cocher reliée à un réglage : get() et set(valeur). refresh() la remet à jour. help : phrase au survol.
function W.Check(parent, x, y, width, label, get, set, help)
    local c = S.Check(parent, label, function(v) Q.Run('case ' .. label, set, v) end)
    c:SetPoint('TOPLEFT', x, y)
    c:SetSize(width, 22)
    c.label:SetWidth(width - 26)
    if help then S.Tooltip(c, label, { help }) end
    function c:refresh() self:SetChecked(get()) end
    return c
end
--- Liste de choix reliée à un réglage. items = { { valeur, libellé } … } ou fonction qui la rend.
function W.Choice(parent, x, y, width, items, get, set)
    local d = Core.PopupMenu.CreateDropdown(parent)
    d:SetSize(width, 26)
    d:SetPoint('TOPLEFT', x, y)
    local function list() return type(items) == 'function' and items() or items end
    d:SetupMenu(function(_, root)
        local all = list()
        if #all > 18 and root.SetScrollMode then root:SetScrollMode(420) end
        for _, item in ipairs(all) do
            root:CreateRadio(item[2], function(v) return get() == v end, function(v) Q.Run('choix', set, v); d:refresh() end, item[1])
        end
    end)
    function d:refresh()
        local label = self.placeholder or 'Choisir'
        for _, item in ipairs(list()) do if item[1] == get() then label = item[2] end end
        self.Text:SetText(label)
    end
    return d
end
--- Réglage chiffré : − valeur +. format(v) rend le texte.
function W.Stepper(parent, x, y, width, step, get, set, format)
    local f = CreateFrame('Frame', nil, parent)
    f:SetSize(width, 26)
    f:SetPoint('TOPLEFT', x, y)
    f.value = S.Text(f, S.size.md, S.colors.text, 'CENTER')
    f.value:SetPoint('CENTER', 0, 0)
    f.value:SetWidth(width - 60)
    f.minus = W.Button(f, '-', 0, 0, 26, function() set(get() - step); f:refresh() end)
    f.plus = W.Button(f, '+', width - 26, 0, 26, function() set(get() + step); f:refresh() end)
    function f:refresh() self.value:SetText(format and format(get()) or tostring(get())) end
    return f
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Objets
-- ---------------------------------------------------------------------------------------------------------------------
function W.ItemTooltip(owner, link, extra)
    if not GameTooltip then return end
    GameTooltip:SetOwner(owner, 'ANCHOR_RIGHT')
    local text = Q.ItemString(link)
    if text then pcall(GameTooltip.SetHyperlink, GameTooltip, text) end
    for _, line in ipairs(extra or {}) do GameTooltip:AddLine(line, 1, 1, 1, true) end
    GameTooltip:Show()
end
local function hideTooltip() if GameTooltip then GameTooltip:Hide() end end
--- Icône d'objet : bordure de la qualité, infobulle du jeu, Maj+clic pour le chat. icon:SetItem(lien, extra), icon.onClick.
function W.ItemIcon(parent, size)
    local b = CreateFrame('Button', nil, parent)
    b:SetSize(size, size)
    b.edge = S.Fill(b, 'BACKGROUND', S.colors.line)
    b.edge:SetAllPoints()
    b.icon = S.Icon(b, size - 2)
    b.icon:SetPoint('CENTER', 0, 0)
    b.count = S.Text(b, S.size.md, S.colors.text, 'RIGHT', 'OUTLINE')
    b.count:SetPoint('BOTTOMRIGHT', -2, 2)
    function b:SetItem(link, extra)
        self.link, self.extra = link, extra
        self:SetShown(link ~= nil)
        if not link then return end
        self.icon:SetTexture(Q.ItemIcon(link))
        local info = Q.Item(link)
        self.edge:SetColorTexture(unpack(S.QualityColor(info and info.quality or 1)))
    end
    b:SetScript('OnEnter', function(self) if self.link then W.ItemTooltip(self, self.link, type(self.extra) == 'function' and self.extra() or self.extra) end end)
    b:SetScript('OnLeave', hideTooltip)
    b:SetScript('OnClick', function(self, mouse)
        if self.link and Core.LinkItem(Q.ChatLink(self.link)) then return end
        if self.onClick then Q.Run('objet', self.onClick, self, mouse) end
    end)
    return b
end
--- Texte d'un écart de niveau d'objet, vert si c'est mieux.
function W.Diff(d)
    if not d then return '' end
    d = math.floor(d + 0.5)
    return S.Color((d > 0 and '+' or '') .. d, d > 0 and 'mint' or d < 0 and 'red' or 'muted')
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Liste défilante
-- ---------------------------------------------------------------------------------------------------------------------
--- make(ligne) crée le contenu une fois, fill(ligne, donnée, rang) le remplit. list:SetData(table).
function W.List(parent, x, y, width, height, rowHeight, make, fill)
    local list = CreateFrame('Frame', nil, parent)
    list:SetSize(width, height)
    list:SetPoint('TOPLEFT', x, y)
    list.data, list.offset, list.rows = {}, 0, {}
    local visible = math.floor(height / rowHeight)
    for i = 1, visible do
        local row = S.Row(list, width - 10, rowHeight - 2)
        row:SetPoint('TOPLEFT', 0, -(i - 1) * rowHeight)
        Q.Run('ligne', make, row)
        row:Hide()
        list.rows[i] = row
    end
    function list:Refresh()
        local most = math.max(0, #self.data - visible)
        self.offset = math.max(0, math.min(self.offset, most))
        self.bar:SetMinMaxValues(0, most)
        self.bar:SetValue(self.offset)
        self.bar:SetShown(most > 0)
        for i, row in ipairs(self.rows) do
            local item = self.data[self.offset + i]
            row.item = item
            row:SetShown(item ~= nil)
            if item then Q.Run('ligne', fill, row, item, self.offset + i) end
        end
    end
    function list:SetData(data) self.data = data or {}; self:Refresh() end
    list.bar = S.Scrollbar(list, visible * rowHeight - 2, function(v) if v ~= list.offset then list.offset = v; list:Refresh() end end)
    list.bar:SetPoint('TOPLEFT', width - 6, 0)
    list:EnableMouseWheel(true)
    list:SetScript('OnMouseWheel', function(_, delta) list.offset = list.offset - delta * 2; list:Refresh() end)
    return list
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Fenêtres à part : place et taille retenues, Échap au choix, réduites en combat au choix
-- ---------------------------------------------------------------------------------------------------------------------
Q.windows = {}
function W.ApplyWindow(f)
    f:SetScale(Q.Mine().scale / 100)
    local p = Q.Mine().points[f.id]
    if type(p) == 'table' and type(p[1]) == 'string' and tonumber(p[3]) and tonumber(p[4]) then
        f:ClearAllPoints()
        if not pcall(f.SetPoint, f, p[1], UIParent, p[2] or p[1], p[3], p[4]) then f:SetPoint('CENTER') end
    end
end
function W.Window(id, title, width, height)
    local f = S.Dialog(title, width, height)
    f.id = id
    f.title:SetWidth(width - 60)
    Q.windows[id] = f
    f.drag:SetScript('OnDragStop', function()
        f:StopMovingOrSizing()
        local point, _, relative, x, y = f:GetPoint(1)
        if type(point) == 'string' and type(x) == 'number' then Q.Mine().points[id] = { point, relative, math.floor(x + 0.5), math.floor(y + 0.5) } end
    end)
    local key = f:GetScript('OnKeyDown')
    if key then f:SetScript('OnKeyDown', function(self, k) if k ~= 'ESCAPE' or Q.Mine().escape then key(self, k) end end) end
    W.ApplyWindow(f)
    return f
end
function W.ResetWindows()
    Q.Mine().points = {}
    for _, f in pairs(Q.windows) do f:ClearAllPoints(); f:SetPoint('CENTER') end
end
--- Montre une fenêtre, ou la garde pour la fin du combat si l'option le demande.
function W.Show(f)
    if Q.Mine().hideInCombat and Q.InCombat() then f.afterCombat = true; return end
    f:Show()
    S.Call(f, 'Raise')
end
Q.On('PLAYER_REGEN_DISABLED', function()
    if not Q.Mine().hideInCombat then return end
    for _, f in pairs(Q.windows) do if f:IsShown() then f:Hide(); f.afterCombat = true end end
end)
Q.On('PLAYER_REGEN_ENABLED', function()
    for _, f in pairs(Q.windows) do if f.afterCombat then f.afterCombat = nil; f:Show() end end
end)
Q.OnView('mine', function() for _, f in pairs(Q.windows) do f:SetScale(Q.Mine().scale / 100) end end)

--- Question avec deux ou trois boutons : choices = { { libellé, fn, genre } … }. Une seule fenêtre par id.
function W.Ask(id, title, text, choices, seconds)
    local f = Q.windows[id]
    if not f then
        f = W.Window(id, title, 420, 170)
        f.text = W.Note(f, 16, -44, 388, '', S.size.md)
        f.text:SetHeight(72)
        S.Call(f.text, 'SetJustifyV', 'TOP')
        f.text:SetTextColor(unpack(S.colors.text))
        f.buttons = {}
        for i = 1, 3 do f.buttons[i] = W.Button(f, '', 16, -128, 120, function() local c = f.choices[i]; f:Hide(); if c and c[2] then c[2]() end end, i == 1 and 'primary' or 'ghost') end
        f:SetScript('OnUpdate', function(self, dt)
            if not self.left then return end
            self.left = self.left - (tonumber(dt) or 0)
            if self.left <= 0 then self.left = nil; self:Hide() end
        end)
    end
    f.title:SetText(title)
    f.text:SetText(text)
    f.choices, f.left = choices, seconds
    local width = math.floor((388 - (#choices - 1) * 8) / #choices)
    for i, b in ipairs(f.buttons) do
        b:SetShown(choices[i] ~= nil)
        if choices[i] then
            b:SetLabel(choices[i][1])
            b:SetSize(width, 28)
            b:ClearAllPoints()
            b:SetPoint('TOPLEFT', 16 + (i - 1) * (width + 8), -128)
        end
    end
    W.Show(f)
    return f
end
--- Fenêtre de texte à copier ou à coller. button = { libellé, fn(texte) } facultatif.
function W.TextWindow(id, title, help, text, button)
    local f = Q.windows[id]
    if not f then
        f = W.Window(id, title, 620, 420)
        f.help = W.Note(f, 16, -42, 588)
        f.edit = S.TextArea(f, 588, 292, 0)
        f.edit.container:SetPoint('TOPLEFT', 16, -78)
        f.ok = W.Button(f, '', 16, -380, 200, function() if f.action then f.action(f.edit:GetText() or '') end end, 'primary')
        f.message = W.Text(f, 230, -386, 370, S.size.sm, S.colors.muted)
    end
    f.title:SetText(title)
    f.help:SetText(help or '')
    f.message:SetText('')
    f.edit:SetText(text or '')
    f.ok:SetShown(button ~= nil)
    if button then f.ok:SetLabel(button[1]); f.action = button[2] end
    W.Show(f)
    f.edit:SetFocus()
    if text and text ~= '' then S.Call(f.edit, 'HighlightText') end
    return f
end

--- Son et icône du jeu qui clignote (options). kind : 'open' ou 'hurry'.
function W.Alert(kind)
    local mine = Q.Mine()
    if mine.sound and type(PlaySound) == 'function' then
        pcall(PlaySound, kind == 'hurry' and (SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959) or (SOUNDKIT and SOUNDKIT.READY_CHECK or 8960), 'Master')
    end
    if mine.flash and type(FlashClientIcon) == 'function' then pcall(FlashClientIcon) end
end
