local _, Q = ...
--[[
  Fenêtre « Préparer la séance » et questions : diriger ce groupe ?, objet pas remis, échange, réglages proposés.
]]
local S, W = Quintessence.Style, Q.W
local window
local said, count = '', 0 -- dernier message sous la liste, oublié quand la liste change

local function say(text)
    said = text or ''
    if window then window.message:SetText(said == '' and #Q.prep == 0 and 'Le bouton « Ouvrir la séance » s’allume dès qu’il y a un objet dans la liste.' or said) end
end
local function refresh()
    if not window or not window:IsShown() then return end
    if count ~= #Q.prep then count, said = #Q.prep, '' end
    window.list:SetData(Q.prep)
    window.empty:SetShown(#Q.prep == 0)
    window.empty:Set('Aucun objet', Q.PrepWhy())
    local _, more = Q.Skipped()
    window.more:SetShown(#more > 0)
    window.more:SetLabel('Ajouter aussi le reste (' .. #more .. ')')
    local later = 0
    for _, e in ipairs(Q.prep) do if e.later then later = later + 1 end end
    local running = Q.session and Q.IsMine()
    window.start:SetLabel(running and 'Ajouter à la séance' or 'Ouvrir la séance')
    window.start:SetEnabled(#Q.prep > 0)
    window.count:SetText(Q.Plural(#Q.prep - later, 'objet') .. ' à distribuer' .. (later > 0 and (' · ' .. later .. ' pour plus tard') or ''))
    say(said)
end
local function add(text, fromBags)
    if text == '' then return end
    local n = Q.AddByHand(text, fromBags)
    say(n > 0 and '' or 'Fais Maj+clic sur un objet, glisse-le ici, ou écris son numéro.')
    if n > 0 then window.field:Set('') end
end
--- Objet tenu par la souris, pris dans les sacs : lâché ou cliqué n'importe où dans la fenêtre, il va dans la liste.
local function drop()
    local kind, id, link = Q.Ask(GetCursorInfo)
    if kind ~= 'item' then return end
    Q.Ask(ClearCursor)
    add(Q.PlainText(link) or tostring(id or ''), true)
end
local function catch(frame)
    frame:HookScript('OnReceiveDrag', function() Q.Run('glisser', drop) end)
    frame:HookScript('OnMouseUp', function() Q.Run('glisser', drop) end)
end
--- Maj+clic sur un objet du jeu (sacs, cadavre, chat) pendant que la fenêtre est ouverte : il va dans la liste. Crochet après
--- coup : rien de Blizzard n'est réécrit. Pas si le joueur écrit ailleurs : son Maj+clic est pour le chat.
local lastLink, lastAt = nil, 0
local function onItemLink(link)
    link = Q.PlainText(link)
    if not link or not link:find('|Hitem:', 1, true) or not window:IsVisible() or not IsModifiedClick('CHATLINK') then return end
    local typing = Q.Ask(GetCurrentKeyBoardFocus)
    if typing and typing ~= window.field then return end
    local now = Q.Clock()
    if link == lastLink and now - lastAt < 0.3 then return end
    lastLink, lastAt = link, now
    add(link)
end
local function create()
    window = W.Window('prep', 'Préparer la séance', 520, 470)
    window.count = W.Text(window, 16, -42, 300, S.size.sm, S.colors.muted)
    window.more = W.Button(window, '', 320, -36, 184, function() Q.AddSkipped() end, 'ghost', 24)
    S.Tooltip(window.more, 'Laissés de côté par tes règles', function()
        local lines = {}
        for _, e in ipairs(select(2, Q.Skipped())) do lines[#lines + 1] = Q.ItemText(e.link) .. ' : ' .. Q.SkippedWhy(e) end
        lines[#lines + 1] = 'Pour les prendre à chaque fois : page Quinteloot, onglet Règles.'
        return lines
    end)
    window.list = W.List(window, 16, -64, 488, 288, 36, function(row)
        row.icon = W.ItemIcon(row, 28); row.icon:SetPoint('LEFT', 4, 0)
        row.name = S.Text(row, S.size.md); row.name:SetPoint('TOPLEFT', 40, -4); row.name:SetWidth(270)
        row.info = S.Text(row, S.size.sm, S.colors.muted); row.info:SetPoint('TOPLEFT', 40, -19); row.info:SetWidth(270)
        row.later = W.Button(row, 'Plus tard', 320, -5, 92, function() row.item.later = not row.item.later or nil; refresh() end, 'ghost', 24)
        row.remove = W.Button(row, 'Retirer', 416, -5, 58, function() Q.RemovePrep(row.item) end, 'ghost', 24)
        catch(row)
    end, function(row, e)
        local info = Q.Item(e.link) or {}
        row.icon:SetItem(e.link)
        row.name:SetText(Q.ItemText(e.link))
        row.info:SetText(Q.ItemType(e.link) .. (info.ilvl and (' · niv. ' .. info.ilvl) or '') .. (e.owner and (' · de ' .. Q.Name(e.owner)) or e.boss and (' · ' .. Q.Safe(e.boss)) or ''))
        row.later:SetActive(e.later)
    end)
    window.empty = S.Empty(window, 440, 'Interface\\Icons\\INV_Misc_Bag_10', 'Aucun objet')
    window.empty:SetPoint('TOPLEFT', 40, -130)
    window.empty.text:SetHeight(48)
    S.Call(window.empty.text, 'SetJustifyV', 'TOP')
    window.field = W.Field(window, 16, -364, 250, 'Maj+clic sur un objet, ou son numéro', 400)
    window.field.onEnter = function(text) add(text) end
    catch(window); catch(window.field)
    if type(hooksecurefunc) == 'function' and type(HandleModifiedItemClick) == 'function' then
        hooksecurefunc('HandleModifiedItemClick', function(link) Q.Run('Maj+clic', onItemLink, link) end)
    end
    window.add = W.Button(window, 'Ajouter', 272, -363, 90, function() add(window.field:GetText() or '') end)
    window.bags = W.Button(window, 'Objets du sac', 368, -363, 136, function()
        local n = Q.AddByHand('tout')
        say(n > 0 and (Q.Plural(n, 'objet échangeable ajouté', 'objets échangeables ajoutés') .. '.') or 'Aucun objet échangeable dans tes sacs.')
    end)
    window.message = W.Text(window, 16, -396, 488, S.size.sm, S.colors.muted)
    window.start = W.Button(window, 'Ouvrir la séance', 16, -424, 240, function()
        local ok, why = Q.StartPrep()
        if ok then window:Hide() else say(S.Color(why, 'red')) end
    end, 'primary', 30)
    window.clear = W.Button(window, 'Tout retirer', 264, -424, 116, function() Q.ClearPrep() end, 'ghost', 30)
    window.cancel = W.Button(window, 'Fermer', 388, -424, 116, function() window:Hide() end, 'ghost', 30)
    window:HookScript('OnShow', function() Q.Run('préparation', refresh) end) -- (rangée pendant un combat, elle revient à jour)
    return window
end
function Q.ShowPrep()
    if not window then create() end
    said = ''
    W.Show(window)
    Q.ScanCorpse(true) -- cadavre déjà ouvert, ou règles changées depuis
    refresh()
end
function Q.PrepShown() return window ~= nil and window:IsShown() and true or false end
Q.OnView('prep', refresh)
Q.OnView('session', refresh)

-- ---------------------------------------------------------------------------------------------------------------------
-- Questions
-- ---------------------------------------------------------------------------------------------------------------------
function Q.AskActivate()
    local method = Q.LootMethod()
    local choices = { { 'Oui', function() Q.Activate(true) end }, { 'Non', function() Q.Activate(false) end } }
    if method ~= 'master' and type(C_PartyInfo) == 'table' and C_PartyInfo.SetLootMethod and Q.Ask(UnitIsGroupLeader, 'player') then
        choices = { { 'Oui, en maître du butin', function() Q.Activate(true); Q.SetMasterLoot() end }, { 'Oui, tel quel', choices[1][2] }, choices[2] }
    end
    W.Ask('activate', 'Conseil de butin', 'Tu diriges le butin de ce groupe (' .. (Q.METHOD_LABELS[method] or 'mode de butin inconnu') .. '). Utiliser Quinteloot pour le distribuer ?', choices)
end
function Q.AskTrade(name, due)
    local list = {}
    for _, t in ipairs(due) do list[#list + 1] = Q.ItemText(t.link) end
    W.Ask('trade', 'Échange avec ' .. Quintessence.DisplayName(name), 'À remettre : ' .. table.concat(list, ', '), { { 'Mettre dans l’échange', Q.FillTrade }, { 'Non' } })
end
function Q.CloseTradeAsk() if Q.windows.trade then Q.windows.trade:Hide() end end
function Q.AskShare(name, kind, n)
    W.Ask('share', 'Envoi proposé', Q.Name(name) .. ' veut t’envoyer ' .. Q.SHARE_KINDS[kind] .. (n and (' (' .. Q.Plural(n, 'ligne') .. ')') or '') .. '.'
        .. (kind == 'settings' and ' Tes réglages actuels seront gardés dans un profil.' or ' Les lignes que tu as déjà ne sont pas doublées.'),
        { { 'Accepter', function() Q.AnswerOffer(true) end }, { 'Refuser', function() Q.AnswerOffer(false) end } }, 110)
end
function Q.OnAwardFailed(s, i)
    local item = s.items[i]
    local f = item.failed
    if not f then return end
    local opts = { reason = f.x }
    W.Ask('failed', 'Objet pas remis', Q.ItemText(item.l) .. ' pour ' .. Q.Name(f.w) .. ' : ' .. Q.Safe(f.why), {
        { 'Réessayer', function() Q.Award(i, f.w, opts) end },
        { 'Noter quand même', function() opts.force = true; Q.Award(i, f.w, opts) end },
        { 'Annuler' },
    })
end
