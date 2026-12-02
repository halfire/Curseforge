local _, Core = ...
local S = Core.Style

--[[
  MENUS FAITS DES CADRES DU CONTENEUR (T274, Quintessence.PopupMenu).

  Le système de menus de Blizzard (Menu, MenuUtil, DropdownButton, UnitPopup_OpenMenu) est UN SEUL gestionnaire pour
  tout le jeu : ses cadres de menu sont mis en réserve et réutilisés d'un menu à l'autre. Ouvert depuis le code d'un
  addon, il garde la marque de l'addon ; le menu suivant du jeu (le DPS meter, le clic droit sur un membre du groupe)
  tourne alors « marqué » et, en donjon où les valeurs sont secrètes, plante à chaque clic : « Menu.lua:2023 attempt to
  perform boolean test on a secret boolean value (execution tainted by 'quinte-group') », puis le DPS meter jusqu'au
  /reload (BugGrabber du GM, 27/11/2026, T273). Règle 17 de AGENTS.md.

  Ici, rien de Blizzard : des cadres créés par le conteneur, jamais prêtés au jeu. Même description que celle de
  Blizzard (CreateButton, CreateCheckbox, CreateRadio, CreateTitle, CreateDivider, sous-menus, SetEnabled,
  SetResponder, SetScrollMode, réponses MenuResponse), pour que les générateurs écrits pour MenuUtil.CreateContextMenu
  servent tels quels : c'est ce que fait le moteur de voyage (Navigation/Engine, par scripts/vendor_navigation.py).
  Même forme que quinte-group/PopupMenu.lua (T273), dont ce module est la version partagée.

    Quintessence.PopupMenu.OpenContextMenu(propriétaire, générateur)   menu du clic droit, au pointeur
    Quintessence.PopupMenu.CreateDropdown(parent) / .Attach(bouton)     liste déroulante (menu sous le bouton)
    Quintessence.PopupMenu.Close() / .IsOpen(propriétaire) / .Refresh()

  Un seul menu ouvert à la fois. Il se ferme après un choix, à l'appui d'un bouton de la souris hors du menu (le
  propriétaire compris pour un menu du clic droit : il s'ouvre au relâchement), ou quand son propriétaire se cache.
  Une erreur dans un générateur ou un choix est notée (/quinte erreurs) et ferme le menu, sans rien casser d'autre.
]]

local M = {}
Core.PopupMenu = M

-- Mêmes valeurs que MenuResponse de Blizzard (MenuConstants.lua), lues sans rien y écrire.
local Response = { Open = 1, Refresh = 2, Close = 3, CloseAll = 4 }
if type(MenuResponse) == 'table' then
    for key in pairs(Response) do
        if type(MenuResponse[key]) == 'number' then Response[key] = MenuResponse[key] end
    end
end
M.Response = Response

local ROW_HEIGHT, PAD, MARK, GAP, MIN_WIDTH = 20, 8, 14, 4, 120
local ARROW_WIDTH, DELETE_SIZE = 14, 14
local CHECK_BOX = 'Interface\\Buttons\\UI-CheckBox-Up'
local CHECK_MARK = 'Interface\\Buttons\\UI-CheckBox-Check'
local RADIO = 'Interface\\Buttons\\UI-RadioButton'
local SUBMENU_ARROW = 'Interface\\ChatFrame\\ChatFrameExpandArrow'
local DELETE_ICON = 'Interface\\Buttons\\UI-GroupLoot-Pass-Up'
local DROPDOWN_ARROW = 'Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up'
local SCROLL_UP, SCROLL_DOWN = 'Interface\\Buttons\\Arrow-Up-Up', 'Interface\\Buttons\\Arrow-Down-Up'

local function Call(frame, method, ...)
    if frame and frame[method] then return pcall(frame[method], frame, ...) end
end

--- La valeur seulement si le jeu la donne en clair : une réponse secrète (donjon, combat) compte pour rien.
local function Readable(value)
    if type(issecretvalue) == 'function' and issecretvalue(value) then return nil end
    return value
end

local function MouseOver(frame)
    if not frame or not frame.IsMouseOver then return false end
    local ok, over = pcall(frame.IsMouseOver, frame)
    return ok and Readable(over) == true
end

--- Lance fn sous Core.Run (erreur notée avec sa pile) ; rend ok et la première valeur rendue.
local function Run(context, fn, ...)
    if type(fn) ~= 'function' then return true, nil end
    if Core.Run then return Core.Run('menu : ' .. context, fn, ...) end
    return pcall(fn, ...)
end

-------------------------------------------------------
-- Description d'un menu (la nôtre, même forme que celle de Blizzard)
-------------------------------------------------------
local Item = {}
Item.__index = Item

local function NewItem(kind, text, first, second, data)
    return setmetatable({ kind = kind, text = text, first = first, second = second, data = data,
        children = {}, enabled = true }, Item)
end

function Item:SetTag(tag) self.tag = tag end
function Item:GetTag() return self.tag end
function Item:GetText() return self.text end
function Item:GetData() return self.data end
function Item:SetData(data) self.data = data end
function Item:SetEnabled(enabled) self.enabled = enabled end
function Item:SetResponder(fn) self.responder = fn end
function Item:SetTitleAndTextTooltip(title, text) self.tooltipTitle, self.tooltipText = title, text end
function Item:SetTooltip(fn) self.tooltipFunc = fn end
-- Rien de ce que Blizzard ajoute par initialiseur n'existe ici ; gardé pour qu'un appel oublié ne plante pas.
function Item:AddInitializer() end
--- Hauteur au plus (en pixels) des lignes de ce menu ; au-delà, la molette fait défiler (comme Blizzard_Menu).
function Item:SetScrollMode(extent) self.scrollExtent = tonumber(extent) end
--- La croix de suppression au bout de la ligne : fn(data) au clic, tooltip au survol.
function Item:SetDeleteButton(tooltip, fn) self.deleteTooltip, self.deleteFunc = tooltip, fn end
function Item:HasElements() return #self.children > 0 end
function Item:EnumerateElementDescriptions() return ipairs(self.children) end

function Item:IsEnabled()
    local enabled = self.enabled
    if type(enabled) == 'function' then
        local ok, value = Run('état', enabled, self)
        enabled = ok and value
    end
    return enabled ~= false and enabled ~= nil
end

function Item:IsSelected()
    if (self.kind ~= 'checkbox' and self.kind ~= 'radio') or type(self.first) ~= 'function' then return false end
    local ok, value = Run('case', self.first, self.data)
    return ok and Readable(value) and true or false
end

function Item:Insert(item, index)
    table.insert(self.children, index or (#self.children + 1), item)
    return item
end
function Item:CreateButton(text, callback, data) return self:Insert(NewItem('button', text, callback, nil, data)) end
function Item:CreateCheckbox(text, isSelected, setSelected, data)
    return self:Insert(NewItem('checkbox', text, isSelected, setSelected, data))
end
function Item:CreateRadio(text, isSelected, setSelected, data)
    return self:Insert(NewItem('radio', text, isSelected, setSelected, data))
end
function Item:CreateTitle(text) return self:Insert(NewItem('title', text)) end
function Item:CreateDivider() return self:Insert(NewItem('divider', '')) end
Item.QueueDivider = Item.CreateDivider
Item.QueueTitle = Item.CreateTitle

function M.NewRoot() return NewItem('root', '') end

local function Selectable(item)
    return item.kind == 'button' or item.kind == 'checkbox' or item.kind == 'radio'
end

--- Les textes des choix radio cochés, dans l'ordre du menu (le texte d'une liste déroulante, comme celui de Blizzard).
local function SelectedTexts(item, out)
    out = out or {}
    for _, child in ipairs(item.children) do
        if child.kind == 'radio' and child:IsSelected() then out[#out + 1] = child.text end
        SelectedTexts(child, out)
    end
    return out
end
M.SelectedTexts = SelectedTexts

-------------------------------------------------------
-- Les cadres
-------------------------------------------------------
local levels = {}      -- un cadre par niveau ouvert (1 = racine, 2 = sous-menu…)
local current          -- { owner, generator, root, anchor, dropdown }
local watcher          -- appui hors du menu, propriétaire caché

local Layout, OpenSubmenu, CloseFrom, Pick

local function ShowTooltip(row)
    local item = row.item
    if not item or not GameTooltip then return end
    if item.tooltipFunc then
        GameTooltip:SetOwner(row, 'ANCHOR_RIGHT')
        Run('infobulle', item.tooltipFunc, GameTooltip, item)
        GameTooltip:Show()
    elseif item.tooltipTitle then
        GameTooltip:SetOwner(row, 'ANCHOR_RIGHT')
        GameTooltip:SetText(item.tooltipTitle, 1, 1, 1)
        if item.tooltipText then GameTooltip:AddLine(item.tooltipText, nil, nil, nil, true) end
        GameTooltip:Show()
    end
end

local function HideTooltip()
    if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
end

local function RowEnter(row)
    local level = row.level
    CloseFrom(level.index + 1)
    if row.item and row.item:HasElements() and row.item:IsEnabled() then OpenSubmenu(row) end
    ShowTooltip(row)
end

local function RowClick(row, button)
    if row.item then Pick(row.level, row.item, button) end
end

local function NewRow(level)
    local row = CreateFrame('Button', nil, level)
    row.level = level
    row:SetHeight(ROW_HEIGHT)
    Call(row, 'RegisterForClicks', 'LeftButtonUp', 'RightButtonUp')
    row.highlight = S.Fill(row, 'HIGHLIGHT', S.colors.hover)
    row.highlight:SetAllPoints()
    row.box = row:CreateTexture(nil, 'ARTWORK')
    row.box:SetSize(MARK, MARK)
    row.box:SetPoint('LEFT', row, 'LEFT', PAD, 0)
    row.mark = row:CreateTexture(nil, 'OVERLAY')
    row.mark:SetSize(MARK, MARK)
    row.mark:SetPoint('LEFT', row, 'LEFT', PAD, 0)
    row.text = S.Text(row, 12, S.colors.text)
    row.arrow = row:CreateTexture(nil, 'ARTWORK')
    row.arrow:SetSize(12, 12)
    row.arrow:SetPoint('RIGHT', row, 'RIGHT', -2, 0)
    row.arrow:SetTexture(SUBMENU_ARROW)
    row.line = S.Fill(row, 'ARTWORK', S.colors.line)
    row.line:SetHeight(1)
    row.line:SetPoint('LEFT', row, 'LEFT', PAD, 0)
    row.line:SetPoint('RIGHT', row, 'RIGHT', -PAD, 0)
    local delete = CreateFrame('Button', nil, row)
    delete:SetSize(DELETE_SIZE, DELETE_SIZE)
    delete:SetPoint('RIGHT', row, 'RIGHT', -4, 0)
    delete.icon = delete:CreateTexture(nil, 'ARTWORK')
    delete.icon:SetAllPoints()
    delete.icon:SetTexture(DELETE_ICON)
    delete:SetScript('OnClick', function()
        local item = row.item
        if item and item.deleteFunc then Run('suppression', item.deleteFunc, item.data) end
    end)
    delete:SetScript('OnEnter', function(self)
        local item = row.item
        if item and item.deleteTooltip and GameTooltip then
            GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
            GameTooltip:SetText(item.deleteTooltip, 1, 1, 1)
            GameTooltip:Show()
        end
    end)
    delete:SetScript('OnLeave', HideTooltip)
    row.delete = delete
    row:SetScript('OnClick', RowClick)
    row:SetScript('OnEnter', RowEnter)
    row:SetScript('OnLeave', HideTooltip)
    return row
end

local function Scroll(level, delta)
    if not level.item or not level.visible then return end
    local maxOffset = math.max(0, #level.item.children - level.visible)
    local offset = math.min(maxOffset, math.max(0, (level.offset or 0) - (delta or 0)))
    if offset ~= level.offset then
        level.offset = offset
        CloseFrom(level.index + 1)
        Layout(level, level.item, level.minWidth)
    end
end

local function NewLevel(index)
    local level = S.Box(UIParent, S.colors.panel, S.colors.line)
    level.index = index
    level.rows = {}
    Call(level, 'SetFrameStrata', 'FULLSCREEN_DIALOG')
    Call(level, 'SetToplevel', true)
    Call(level, 'SetClampedToScreen', true)
    Call(level, 'EnableMouse', true)
    Call(level, 'EnableMouseWheel', true)
    level:SetScript('OnMouseWheel', Scroll)
    level.measure = S.Text(level, 12, S.colors.text)
    level.measure:Hide()
    level.up = level:CreateTexture(nil, 'OVERLAY')
    level.up:SetSize(12, 12)
    level.up:SetPoint('TOPRIGHT', level, 'TOPRIGHT', -2, -1)
    level.up:SetTexture(SCROLL_UP)
    level.down = level:CreateTexture(nil, 'OVERLAY')
    level.down:SetSize(12, 12)
    level.down:SetPoint('BOTTOMRIGHT', level, 'BOTTOMRIGHT', -2, 1)
    level.down:SetTexture(SCROLL_DOWN)
    level:Hide()
    return level
end

local function GetLevel(index)
    levels[index] = levels[index] or NewLevel(index)
    return levels[index]
end

local function TextWidth(level, text)
    level.measure:SetText(text or '')
    local width = level.measure.GetStringWidth and level.measure:GetStringWidth()
    width = Readable(width)
    return type(width) == 'number' and width or #(text or '') * 6
end

local function HasMarks(item)
    for _, child in ipairs(item.children) do
        if child.kind == 'checkbox' or child.kind == 'radio' then return true end
    end
    return false
end

local function SetupRow(row, item, marks, width)
    row.item = item
    local enabled = item:IsEnabled()
    row.box:Hide(); row.mark:Hide(); row.arrow:Hide(); row.line:Hide(); row.delete:Hide()
    row.highlight:SetShown(Selectable(item) and enabled)
    row.text:ClearAllPoints()
    local left = PAD + (marks and (MARK + GAP) or 0)
    if item.kind == 'title' then left = PAD end
    row.text:SetPoint('LEFT', row, 'LEFT', left, 0)
    row.text:SetPoint('RIGHT', row, 'RIGHT', -(PAD + (item:HasElements() and ARROW_WIDTH or 0)
        + (item.deleteFunc and DELETE_SIZE + GAP or 0)), 0)
    row.text:SetText(item.text or '')
    if item.kind == 'divider' then
        row.text:SetText('')
        row.line:Show()
    elseif item.kind == 'title' then
        row.text:SetTextColor(unpack(S.colors.gold))
    else
        row.text:SetTextColor(unpack(enabled and S.colors.text or S.colors.muted))
    end
    if item.kind == 'checkbox' then
        row.box:SetTexture(CHECK_BOX); row.box:SetTexCoord(0, 1, 0, 1); row.box:Show()
        row.mark:SetTexture(CHECK_MARK); row.mark:SetTexCoord(0, 1, 0, 1)
        row.mark:SetShown(item:IsSelected())
    elseif item.kind == 'radio' then
        row.box:SetTexture(RADIO); row.box:SetTexCoord(0, 0.25, 0, 1); row.box:Show()
        row.mark:SetTexture(RADIO); row.mark:SetTexCoord(0.25, 0.5, 0, 1)
        row.mark:SetShown(item:IsSelected())
    end
    row.box:SetAlpha(enabled and 1 or 0.5)
    row.mark:SetAlpha(enabled and 1 or 0.5)
    if item:HasElements() then row.arrow:Show() end
    if item.deleteFunc then row.delete:Show() end
    row:SetWidth(width - 4)
end

--- Dispose les lignes de `item` dans le cadre `level` : au plus 70 % de la hauteur de l'écran, ou la hauteur donnée
--- par SetScrollMode ; la molette fait défiler le reste.
function Layout(level, item, minWidth)
    level.item, level.minWidth = item, minWidth
    local children = item.children
    local screen = Readable(UIParent.GetHeight and UIParent:GetHeight())
    if type(screen) ~= 'number' or screen <= 0 then screen = 768 end
    local maxRows = math.max(5, math.floor(screen * 0.7 / ROW_HEIGHT))
    if item.scrollExtent and item.scrollExtent > 0 then
        maxRows = math.max(1, math.min(maxRows, math.floor(item.scrollExtent / ROW_HEIGHT)))
    end
    local visible = math.min(#children, maxRows)
    level.visible = visible
    level.offset = math.min(level.offset or 0, math.max(0, #children - visible))
    local marks = HasMarks(item)
    local width = math.max(MIN_WIDTH, minWidth or 0)
    for _, child in ipairs(children) do
        local extra = PAD * 2 + (marks and (MARK + GAP) or 0) + (child:HasElements() and ARROW_WIDTH or 0)
            + (child.deleteFunc and DELETE_SIZE + GAP or 0)
        width = math.max(width, math.ceil(TextWidth(level, child.text) + extra + 4))
    end
    for i = 1, visible do
        local row = level.rows[i] or NewRow(level)
        level.rows[i] = row
        row:ClearAllPoints()
        row:SetPoint('TOPLEFT', level, 'TOPLEFT', 2, -2 - (i - 1) * ROW_HEIGHT)
        SetupRow(row, children[level.offset + i], marks, width)
        row:Show()
    end
    for i = visible + 1, #level.rows do
        level.rows[i].item = nil
        level.rows[i]:Hide()
    end
    level.up:SetShown(level.offset > 0)
    level.down:SetShown(level.offset + visible < #children)
    level:SetSize(width, math.max(1, visible) * ROW_HEIGHT + 4)
end

--- Rafraîchit les cases et l'état des lignes déjà ouvertes, sans reconstruire le menu (réponse Refresh).
local function Refresh()
    for index = 1, #levels do
        local level = levels[index]
        if level:IsShown() and level.item then Layout(level, level.item, level.minWidth) end
    end
    if current and current.dropdown then current.dropdown:UpdateMenuText(current.root) end
end
M.Refresh = Refresh

function CloseFrom(index)
    for i = index, #levels do
        levels[i].item = nil
        levels[i].offset = 0
        levels[i]:Hide()
    end
end

local function EffectiveScale(frame)
    if not frame or not frame.GetEffectiveScale then return nil end
    local ok, scale = pcall(frame.GetEffectiveScale, frame)
    scale = ok and Readable(scale) or nil
    return type(scale) == 'number' and scale or nil
end

--- Liste déroulante : même taille à l'écran que son bouton (la fenêtre Quintessence peut être agrandie ou réduite).
--- Menu du clic droit : taille normale de l'interface, comme celui du jeu (un repère de la carte change d'échelle avec
--- le zoom, son menu non).
local function ScaleLike(level, owner)
    local ownerScale, parentScale = EffectiveScale(owner), EffectiveScale(UIParent)
    if owner and ownerScale and parentScale and parentScale > 0 then level:SetScale(ownerScale / parentScale)
    else level:SetScale(1) end
end

function OpenSubmenu(row)
    local level = GetLevel(row.level.index + 1)
    level:SetScale(row.level:GetScale())
    level:ClearAllPoints()
    level:SetPoint('TOPLEFT', row, 'TOPRIGHT', 2, 2)
    level.offset = 0
    Layout(level, row.item, 0)
    level:Show()
end

function Pick(level, item, button)
    if not Selectable(item) or not item:IsEnabled() then return end
    local dropdown, root = current and current.dropdown, current and current.root
    local ok, response
    if item.responder then
        ok, response = Run('choix', item.responder, item.data, button)
    elseif item.kind == 'button' then
        ok, response = Run('choix', item.first, item.data, button)
    else
        ok, response = Run('choix', item.second, item.data, button)
    end
    if not ok then M.Close(); return end
    if response == nil and item.kind == 'checkbox' then response = Response.Refresh end
    if response == Response.Refresh then
        Refresh()
    elseif response == Response.Open then
        return
    elseif response == Response.Close and level.index > 1 then
        CloseFrom(level.index)
        Refresh()
    else
        M.Close()
        -- Un choix radio change le texte de la liste déroulante (celui de Blizzard faisait de même).
        if dropdown then dropdown:UpdateMenuText(root) end
    end
end

local function EnsureWatcher()
    if watcher then return watcher end
    watcher = CreateFrame('Frame')
    watcher:SetScript('OnEvent', function()
        if not current then return end
        -- Une liste déroulante s'ouvre et se ferme à l'appui sur son bouton : elle seule l'ignore ici.
        if current.dropdown and MouseOver(current.owner) then return end
        for index = 1, #levels do
            if levels[index]:IsShown() and MouseOver(levels[index]) then return end
        end
        M.Close()
    end)
    return watcher
end

local function OwnerGone(owner)
    if not owner or not owner.IsVisible then return false end
    local ok, visible = pcall(owner.IsVisible, owner)
    return ok and Readable(visible) == false
end

local function Watch(on)
    local w = EnsureWatcher()
    if on then
        Call(w, 'RegisterEvent', 'GLOBAL_MOUSE_DOWN')
        w:SetScript('OnUpdate', function()
            if current and OwnerGone(current.owner) then M.Close() end
        end)
    else
        Call(w, 'UnregisterEvent', 'GLOBAL_MOUSE_DOWN')
        w:SetScript('OnUpdate', nil)
    end
end

--- Construit la description d'un générateur (owner, root) sans rien ouvrir. Rend nil si le générateur a échoué
--- (l'erreur est notée).
function M.Build(owner, generator)
    local root = M.NewRoot()
    if generator then
        local ok = Run('construction', generator, owner, root)
        if not ok then return nil end
    end
    return root
end

--- Ouvre le menu de `generator(owner, root)`. anchor : 'below' (sous le propriétaire, au moins aussi large) ou
--- 'cursor' (au pointeur, menu du clic droit). Rend la description construite, ou rien si elle est vide.
function M.Open(owner, generator, anchor, dropdown)
    M.Close()
    local root = M.Build(owner, generator)
    if not root or #root.children == 0 then return nil end
    current = { owner = owner, generator = generator, root = root, anchor = anchor, dropdown = dropdown }
    local level = GetLevel(1)
    ScaleLike(level, anchor == 'below' and owner or nil)
    level:ClearAllPoints()
    local minWidth = 0
    if anchor == 'below' and owner then
        level:SetPoint('TOPLEFT', owner, 'BOTTOMLEFT', 0, -2)
        minWidth = Readable(owner.GetWidth and owner:GetWidth())
        if type(minWidth) ~= 'number' then minWidth = 0 end
    else
        local x, y = nil, nil
        if GetCursorPosition then x, y = GetCursorPosition() end
        local scale = EffectiveScale(level)
        x, y = Readable(x), Readable(y)
        if type(x) == 'number' and type(y) == 'number' and scale and scale > 0 then
            level:SetPoint('TOPLEFT', UIParent, 'BOTTOMLEFT', x / scale, y / scale)
        elseif owner then
            level:SetPoint('TOPLEFT', owner, 'BOTTOMLEFT', 0, 0)
        else
            level:SetPoint('CENTER', UIParent, 'CENTER', 0, 0)
        end
    end
    level.offset = 0
    Layout(level, root, minWidth)
    level:Show()
    Watch(true)
    if dropdown then dropdown:UpdateMenuText(root) end
    return root
end

--- Menu du clic droit, au pointeur (remplace MenuUtil.CreateContextMenu, même générateur).
function M.OpenContextMenu(owner, generator) return M.Open(owner, generator, 'cursor') end

--- Reconstruit le menu ouvert depuis son générateur (après un changement venu d'ailleurs).
function M.Regenerate()
    if not current then return end
    local owner, generator, anchor, dropdown = current.owner, current.generator, current.anchor, current.dropdown
    return M.Open(owner, generator, anchor, dropdown)
end

function M.Close()
    if not current and not (levels[1] and levels[1]:IsShown()) then return end
    current = nil
    CloseFrom(1)
    Watch(false)
    HideTooltip()
end

function M.IsOpen(owner)
    return current ~= nil and (owner == nil or current.owner == owner)
end

--- Pour les tests et /quinte debug : le menu ouvert (propriétaire, description) et les lignes affichées du niveau.
function M.Current() return current end
function M.Rows(index)
    local level = levels[index or 1]
    local rows = {}
    if not level or not level:IsShown() then return rows end
    for _, row in ipairs(level.rows) do
        if row:IsShown() and row.item then rows[#rows + 1] = row end
    end
    return rows
end
M.Pick = function(row, button) RowClick(row, button or 'LeftButton') end
M.Enter = function(row) RowEnter(row) end

-------------------------------------------------------
-- Liste déroulante (remplace DropdownButton / WowStyle1DropdownTemplate)
-------------------------------------------------------
local DropdownMixin = {}

--- Comme celui de Blizzard : le générateur est gardé, et le menu construit tout de suite si la liste est affichée,
--- pour que son texte montre le choix radio coché (sinon à l'affichage, OnShow plus bas).
function DropdownMixin:SetupMenu(generator)
    self.menuGenerator = generator
    if not self.IsShown or self:IsShown() then self:UpdateMenuText(M.Build(self, generator)) end
end
function DropdownMixin:GenerateMenu()
    if M.IsOpen(self) then
        M.Open(self, self.menuGenerator, 'below', self)
    elseif self.menuGenerator then
        self:UpdateMenuText(M.Build(self, self.menuGenerator))
    end
end
function DropdownMixin:OpenMenu()
    if not self.menuGenerator or (self.IsEnabled and not self:IsEnabled()) then return end
    M.Open(self, self.menuGenerator, 'below', self)
end
function DropdownMixin:CloseMenu() if M.IsOpen(self) then M.Close() end end
function DropdownMixin:IsMenuOpen() return M.IsOpen(self) end
function DropdownMixin:SetDefaultText(text) self.defaultText = text; self:UpdateMenuText() end
function DropdownMixin:OverrideText(text) self.overrideText = text; self:UpdateMenuText() end
function DropdownMixin:SetTooltip(fn) self.tooltipFunc = fn end
--- Le texte : celui donné par OverrideText, sinon les choix radio cochés de `root` (le dernier menu construit),
--- sinon le texte par défaut.
function DropdownMixin:UpdateMenuText(root)
    if root then
        local selected = SelectedTexts(root)
        self.selectionText = #selected > 0 and table.concat(selected, ', ') or nil
    end
    if self.Text then self.Text:SetText(self.overrideText or self.selectionText or self.defaultText or '') end
end

--- Donne à `button` (un cadre de l'addon) le comportement d'une liste déroulante : menu sous lui, ouvert et fermé à
--- l'appui du bouton gauche. HookScript : les scripts du bouton restent.
function M.Attach(button)
    for name, fn in pairs(DropdownMixin) do button[name] = fn end
    local hook = button.HookScript and 'HookScript' or 'SetScript'
    button[hook](button, 'OnMouseDown', function(self, mouse)
        if mouse and mouse ~= 'LeftButton' then return end
        if M.IsOpen(self) then M.Close() else self:OpenMenu() end
    end)
    button[hook](button, 'OnEnter', function(self)
        if self.tooltipFunc and GameTooltip then
            GameTooltip:SetOwner(self, 'ANCHOR_RIGHT')
            Run('infobulle', self.tooltipFunc, GameTooltip, self)
            GameTooltip:Show()
        end
    end)
    button[hook](button, 'OnLeave', HideTooltip)
    button[hook](button, 'OnHide', function(self) self:CloseMenu() end)
    button[hook](button, 'OnShow', function(self)
        if self.menuGenerator then self:UpdateMenuText(M.Build(self, self.menuGenerator)) end
    end)
    return button
end

--- Liste déroulante encadrée, hauteur 26 : fond et bord du thème, texte à gauche, flèche à droite.
function M.CreateDropdown(parent)
    local dropdown = S.Box(parent, S.colors.raised, S.colors.line, 'Button')
    dropdown:SetSize(150, 26)
    dropdown.Text = S.Text(dropdown, 12, S.colors.text)
    dropdown.Text:SetPoint('LEFT', dropdown, 'LEFT', 9, 0)
    dropdown.Text:SetPoint('RIGHT', dropdown, 'RIGHT', -24, 0)
    dropdown.Arrow = dropdown:CreateTexture(nil, 'ARTWORK')
    dropdown.Arrow:SetSize(16, 16)
    dropdown.Arrow:SetPoint('RIGHT', dropdown, 'RIGHT', -5, 0)
    dropdown.Arrow:SetTexture(DROPDOWN_ARROW)
    local hover = S.Fill(dropdown, 'HIGHLIGHT', S.colors.hover)
    hover:SetAllPoints()
    M.Attach(dropdown)
    return dropdown
end
