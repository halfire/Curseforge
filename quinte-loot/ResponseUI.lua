local _, Q = ...
--[[
  Fenêtre de réponse du joueur : un bloc par objet (cinq à la fois, objets identiques ensemble), un bouton par choix, une
  note, l'équipement porté et le temps restant. Fermée par la croix, elle revient par /qloot reponse ou la page Séance.
]]
local S, W = Quintessence.Style, Q.W
local WIDTH, BLOCKS, INNER = 640, 5, 616
local window

--- Objets qui attendent ma réponse, regroupés : { { items = { i… }, link, roll, till } … }.
function Q.OpenGroups()
    local s, out, by = Q.session, {}, {}
    if not s then return out end
    for i, item in ipairs(s.items) do
        local o = s.open[i]
        if o then
            local key = (Q.ItemKey(item.l) or i) .. (o.roll and ':jet' or '')
            if by[key] then
                table.insert(by[key].items, i)
                by[key].till = math.min(by[key].till or math.huge, o.till or math.huge)
            else
                by[key] = { items = { i }, key = key, link = item.l, roll = o.roll, till = o.till, boss = item.b, owner = item.o }
                out[#out + 1] = by[key]
            end
        end
    end
    for _, g in ipairs(out) do if g.till == math.huge then g.till = nil end end
    return out
end

local function choose(block, r)
    local g = block.group
    if not g then return end
    if g.roll then
        if r == 'pass' then return Q.SendRoll(g.items, 0) end
        return Q.RollFor(g.items)
    end
    local ok, why = Q.Respond(g.items, r, block.note:GetText())
    if not ok and why == 'note' then
        block.note:Hint('Écris d’abord une note pour ce choix')
        block.note.hint:SetTextColor(unpack(S.colors.red))
        block.note:SetFocus()
    end
end

local function block(parent)
    local b = S.Box(parent, S.colors.panel, S.colors.line)
    b:SetSize(INNER, 92)
    b.icon = W.ItemIcon(b, 40); b.icon:SetPoint('TOPLEFT', 8, -8)
    b.name = W.Text(b, 56, -9, 346, S.size.lg)
    b.info = W.Text(b, 56, -29, 346, S.size.sm, S.colors.muted)
    b.wornLabel = W.Text(b, 412, -37, 46, S.size.sm, S.colors.muted)
    b.worn = {}
    for n = 1, 2 do b.worn[n] = W.ItemIcon(b, 20); b.worn[n]:SetPoint('TOPLEFT', 460 + (n - 1) * 23, -34) end
    b.note = W.Field(b, 412, -8, 196, 'Note pour le conseil', 120)
    b.time = W.Text(b, 520, -37, 88, S.size.sm, S.colors.muted, 'RIGHT')
    b.buttons = {}
    for n = 1, Q.MAX_BUTTONS + 1 do
        b.buttons[n] = W.Button(b, '', 8, -56, 80, function() choose(b, b.buttons[n].answer) end)
    end
    b.barBack = S.Fill(b, 'BORDER', S.colors.shade or S.colors.line); b.barBack:SetPoint('BOTTOMLEFT', 1, 1); b.barBack:SetSize(INNER - 2, 3)
    b.bar = S.Fill(b, 'ARTWORK', S.colors.gold); b.bar:SetPoint('BOTTOMLEFT', 1, 1); b.bar:SetSize(INNER - 2, 3)
    return b
end

-- Place les boutons à la suite, à la ligne s'il le faut ; rend le nombre de lignes
local function layoutButtons(b, list)
    local x, line = 8, 0
    for n, button in ipairs(b.buttons) do
        local def = list[n]
        button:SetShown(def ~= nil)
        if def then
            button.answer = def.answer
            W.PaintLabel(button, def.text, def.color)
            local width = math.max(62, math.min(200, 22 + 7 * (select(2, def.text:gsub('[^\128-\191]', '')))))
            if x + width > INNER - 8 and x > 8 then x, line = 8, line + 1 end
            button:SetSize(width, 26)
            button:ClearAllPoints()
            button:SetPoint('TOPLEFT', x, -56 - line * 30)
            x = x + width + 6
        end
    end
    return line + 1
end

local function fill(b, g, s)
    local info = Q.Item(g.link) or {}
    if b.key ~= g.key .. s.id then
        b.key = g.key .. s.id
        b.note:Set('')
        b.note:Hint('Note pour le conseil')
        b.note.hint:SetTextColor(unpack(S.colors.muted))
    end
    b.group = g
    b.icon:SetItem(g.link)
    b.icon.count:SetText(#g.items > 1 and 'x' .. #g.items or '')
    b.name:SetText(Q.ItemText(g.link))
    local mine = s.cand[Q.Key(Q.Me())]
    local e = mine and mine.i[g.items[1]] or {}
    local parts = { Q.ItemType(g.link) }
    if info.ilvl then parts[#parts + 1] = 'niv. ' .. info.ilvl .. (e.d and (' (' .. W.Diff(e.d) .. ')') or '') end
    if g.owner then parts[#parts + 1] = 'de ' .. Q.Name(g.owner) elseif g.boss then parts[#parts + 1] = Q.Safe(g.boss) end
    b.info:SetText(table.concat(parts, ' · '))
    local worn = Q.WornFor(g.link)
    b.wornLabel:SetText(worn[1] and 'Équipé' or '')
    for n = 1, 2 do b.worn[n]:SetItem(worn[n] and worn[n].s) end
    b.note:SetShown(not g.roll)
    local list = {}
    if g.roll then
        list[1] = { answer = 'roll', text = 'Lancer 1-100', color = 'd9b35c' }
    else
        for n, def in ipairs(Q.ButtonsFor(s.rules, Q.GroupOf(s, g.items[1]))) do list[n] = { answer = 'b' .. n, text = def.text, color = def.color } end
    end
    list[#list + 1] = { answer = 'pass', text = 'Passer', color = '94a1b8' }
    local lines = layoutButtons(b, list)
    b:SetHeight(62 + lines * 30)
    return 62 + lines * 30
end

local function tick(self, dt)
    self.since = (self.since or 0) + (tonumber(dt) or 0)
    if self.since < 0.1 then return end
    self.since = 0
    local s, now = Q.session, Q.Clock()
    if not s then return self:Hide() end
    for _, b in ipairs(self.blocks) do
        local g = b:IsShown() and b.group
        local till = g and g.till
        b.bar:SetShown(till ~= nil)
        b.barBack:SetShown(till ~= nil)
        if till then
            local left = math.max(0, till - now)
            b.bar:SetWidth(math.max(1, (INNER - 2) * math.min(1, left / s.rules.timeout)))
            b.bar:SetColorTexture(unpack(left < 10 and S.colors.red or S.colors.gold))
            b.time:SetText(math.ceil(left) .. ' s')
            if left < 10 and left > 0 and self.hurried ~= s.id then self.hurried = s.id; W.Alert('hurry') end
        else b.time:SetText('') end
    end
end

local function create()
    window = W.Window('response', 'Quinteloot · ta réponse', WIDTH, 200)
    window.blocks = {}
    for n = 1, BLOCKS do window.blocks[n] = block(window) end
    window.more = W.Text(window, 12, -40, INNER, S.size.sm, S.colors.muted)
    window:SetScript('OnUpdate', tick)
    window.close:SetScript('OnClick', function()
        window:Hide()
        if #Q.OpenGroups() > 0 then Q.Print('Réponse en attente : /qloot reponse pour rouvrir la fenêtre.') end
    end)
    return window
end

--- Met la fenêtre à jour ; force = l'ouvrir même si le joueur l'avait fermée.
function Q.ShowResponse(force)
    local groups, s = Q.OpenGroups(), Q.session
    if #groups == 0 then
        if window then window.count = 0; window:Hide() end -- (une nouvelle demande la rouvrira)
        return false
    end
    local new = not window or window.session ~= s.id or #groups > (window.count or 0)
    if not window then create() end
    window.session, window.count = s.id, #groups
    window.title:SetText('Quinteloot · ta réponse' .. (s.test and ' (test)' or ''))
    local y = -40
    for n, b in ipairs(window.blocks) do
        b:SetShown(groups[n] ~= nil)
        if groups[n] then
            b:ClearAllPoints()
            b:SetPoint('TOPLEFT', 12, y)
            y = y - fill(b, groups[n], s) - 8
        else b.group = nil end
    end
    window.more:SetShown(#groups > BLOCKS)
    if #groups > BLOCKS then
        window.more:SetText('Et ' .. Q.Plural(#groups - BLOCKS, 'autre objet', 'autres objets') .. ' ensuite.')
        window.more:ClearAllPoints()
        window.more:SetPoint('TOPLEFT', 12, y)
        y = y - 20
    end
    window:SetHeight(4 - y)
    if new or force then
        W.Show(window)
        if new then W.Alert('open') end
    end
    return true
end
Q.OnView('response', function() Q.ShowResponse() end)
