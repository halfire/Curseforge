local _, Q = ...
--[[
  Exports et imports de l'historique (texte à copier ou à coller).
    quinte   texte compact « QLOOT1:… » relu par Quinteloot (LibSerialize + LibDeflate du conteneur)
    csv, tsv colonnes de Q.COLUMNS ; json ; bbcode ; discord ; eqdkp (XML)
  Import : « QLOOT1: », nos CSV et TSV, et le CSV de RCLootCouncil (mêmes noms de colonnes usuels). Rien n'est exécuté :
  le texte est découpé, chaque ligne repasse par Q.CleanHistory.
]]
Q.EXPORTS = {
    { 'quinte', 'À réimporter' }, { 'csv', 'CSV' }, { 'tsv', 'Tableur (TSV)' }, { 'json', 'JSON' }, { 'bbcode', 'BBCode (forum)' },
    { 'smf', 'BBCode par joueur (SMF)' }, { 'discord', 'Discord' }, { 'eqdkp', 'EQdkp (XML)' }, { 'biscouncil', 'BisCouncil' },
}
local COLUMNS = { 'player', 'date', 'time', 'id', 'item', 'itemID', 'itemString', 'response', 'votes', 'class', 'instance', 'boss', 'mapID',
    'groupSize', 'gear1', 'gear2', 'responseID', 'isAwardReason', 'note', 'owner', 'lootMaster' }

local function row(h)
    return { player = h.winner, date = date('%Y/%m/%d', h.time), time = date('%H:%M:%S', h.time), id = h.id, item = Q.LinkName(h.item) or '',
        itemID = h.itemID, itemString = Q.ItemString(h.item) or ('item:' .. h.itemID), response = h.response, votes = h.votes or 0, class = h.class or '',
        instance = h.zone or '', boss = h.boss or '', mapID = h.instance or '', groupSize = h.size or '', gear1 = h.gear and h.gear[1] or '',
        gear2 = h.gear and h.gear[2] or '', responseID = h.answer or '', isAwardReason = h.award and 'true' or 'false', note = h.note or '',
        owner = h.owner or '', lootMaster = h.ml or '' }
end
-- Un tableur lit « =… », « +… », « -… » ou « @… » comme une formule : une apostrophe l'en empêche
local function inert(v)
    v = tostring(v)
    if v:match('^[=+@%-]') and not tonumber(v) then v = "'" .. v end
    return v
end
local function csvCell(v)
    v = inert(v)
    if v:find('[",\r\n]') then v = '"' .. v:gsub('"', '""') .. '"' end
    return v
end
local function tsvCell(v) return (inert(v):gsub('[\t\r\n]', ' ')) end
local function jsonText(v)
    return '"' .. tostring(v):gsub('[%z\1-\31\\"]', function(c)
        if c == '\\' or c == '"' then return '\\' .. c end
        return ('\\u%04x'):format(c:byte())
    end) .. '"'
end
local function xml(v) return (tostring(v or ''):gsub('[&<>"\']', { ['&'] = '&amp;', ['<'] = '&lt;', ['>'] = '&gt;', ['"'] = '&quot;', ["'"] = '&apos;' })) end
local WOWHEAD = 'https://www.wowhead.com/forever/fr/item='

local function table_(list, separator, cell)
    local lines = { table.concat(COLUMNS, separator) }
    for _, h in ipairs(list) do
        local r, out = row(h), {}
        for i, column in ipairs(COLUMNS) do out[i] = cell(r[column]) end
        lines[#lines + 1] = table.concat(out, separator)
    end
    return table.concat(lines, '\n')
end
local FORMATS = {
    csv = function(list) return table_(list, ',', csvCell) end,
    tsv = function(list) return table_(list, '\t', tsvCell) end,
    json = function(list)
        local lines = {}
        for _, h in ipairs(list) do
            local r, out = row(h), {}
            for _, column in ipairs(COLUMNS) do
                local v = r[column]
                local plain = type(v) == 'number' and tostring(v) or (column == 'isAwardReason' and v) or jsonText(v)
                out[#out + 1] = jsonText(column) .. ':' .. plain
            end
            lines[#lines + 1] = '{' .. table.concat(out, ',') .. '}'
        end
        return '[' .. table.concat(lines, ',\n') .. ']'
    end,
    bbcode = function(list)
        local lines, day = {}, nil
        for _, h in ipairs(list) do
            local d = date('%d/%m/%Y', h.time)
            if d ~= day then lines[#lines + 1] = (day and '\n' or '') .. '[b]' .. d .. (h.zone and (' - ' .. h.zone) or '') .. '[/b]'; day = d end
            lines[#lines + 1] = '[url=' .. WOWHEAD .. h.itemID .. '][' .. (Q.LinkName(h.item) or h.itemID) .. '][/url] : [b]' .. h.winner .. '[/b] (' .. (h.response or '') .. ')'
        end
        return table.concat(lines, '\n')
    end,
    smf = function(list) -- une liste à puces par joueur, dans l'ordre des noms
        local by, names, lines = {}, {}, {}
        for _, h in ipairs(list) do
            if not by[h.winner] then by[h.winner] = {}; names[#names + 1] = h.winner end
            table.insert(by[h.winner], '[li][url=' .. WOWHEAD .. h.itemID .. ']' .. (Q.LinkName(h.item) or h.itemID) .. '[/url] : ' .. (h.response or '')
                .. ', ' .. date('%d/%m/%Y', h.time) .. '[/li]')
        end
        table.sort(names)
        for _, name in ipairs(names) do lines[#lines + 1] = '[b]' .. name .. '[/b]\n[list]\n' .. table.concat(by[name], '\n') .. '\n[/list]' end
        return table.concat(lines, '\n\n')
    end,
    biscouncil = function(list) -- colonnes lues par le site BisCouncil
        local lines = { 'player,date,itemID,response,class,id' }
        for _, h in ipairs(list) do
            local r, out = row(h), {}
            for n, column in ipairs({ 'player', 'date', 'itemID', 'response', 'class', 'id' }) do out[n] = csvCell(r[column] or '') end
            lines[#lines + 1] = table.concat(out, ',')
        end
        return table.concat(lines, '\n')
    end,
    discord = function(list)
        local lines, day = {}, nil
        for _, h in ipairs(list) do
            local d = date('%d/%m/%Y', h.time)
            if d ~= day then lines[#lines + 1] = (day and '\n' or '') .. '**' .. d .. (h.zone and (' · ' .. h.zone) or '') .. '**'; day = d end
            lines[#lines + 1] = '- [' .. (Q.LinkName(h.item) or h.itemID) .. '](<' .. WOWHEAD .. h.itemID .. '>) : **' .. h.winner .. '** (' .. (h.response or '') .. ')'
        end
        return table.concat(lines, '\n')
    end,
    eqdkp = function(list)
        local players, items, first, last = {}, {}, nil, nil
        local seen = {}
        for _, h in ipairs(list) do
            first, last = math.min(first or h.time, h.time), math.max(last or h.time, h.time)
            if not seen[h.winner] then seen[h.winner] = true; players[#players + 1] = '<Member><Name>' .. xml(h.winner) .. '</Name><Class>' .. xml(h.class) .. '</Class></Member>' end
            items[#items + 1] = '<Item><ItemID>' .. h.itemID .. '</ItemID><Name>' .. xml(Q.LinkName(h.item)) .. '</Name><Member>' .. xml(h.winner)
                .. '</Member><Time>' .. h.time .. '</Time><Count>1</Count><Cost>0</Cost><Note>' .. xml(h.response) .. '</Note><Boss>' .. xml(h.boss) .. '</Boss></Item>'
        end
        return '<?xml version="1.0" encoding="utf-8"?>\n<Request><Head><Export><Name>EQdkp Plus XML</Name><Version>1.0</Version></Export>'
            .. '<Tracker><Name>Quinteloot</Name><Version>' .. Q.version .. '</Version></Tracker><Gameinfo><Game>World of Warcraft</Game><Language>fr_fr</Language></Gameinfo></Head>'
            .. '<RaidData><Zones><Zone><Enter>' .. (first or 0) .. '</Enter><Leave>' .. (last or 0) .. '</Leave><Name>' .. xml(list[1] and list[1].zone) .. '</Name></Zone></Zones>'
            .. '<Members>' .. table.concat(players) .. '</Members><Items>' .. table.concat(items, '\n') .. '</Items></RaidData></Request>'
    end,
    quinte = function(list)
        local Ser, Def = LibStub and LibStub('LibSerialize', true), LibStub and LibStub('LibDeflate', true)
        if not Ser or not Def then return '' end
        return 'QLOOT1:' .. Def:EncodeForPrint(Def:CompressDeflate(Ser:Serialize(list), { level = 5 }))
    end,
}
--- Texte exporté d'une liste (du plus ancien au plus récent).
function Q.Export(format, list)
    local ordered = {}
    for _, h in ipairs(list) do ordered[#ordered + 1] = h end
    table.sort(ordered, function(a, b) if a.time ~= b.time then return a.time < b.time end return a.id < b.id end)
    return FORMATS[format] and FORMATS[format](ordered) or ''
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Import
-- ---------------------------------------------------------------------------------------------------------------------
--- Lignes et cellules d'un texte CSV ou TSV (guillemets doublés, retours à la ligne dans une cellule).
function Q.ParseTable(text, separator)
    local rows, cells, cell, quoted, i = {}, {}, {}, false, 1
    local function endCell() cells[#cells + 1] = table.concat(cell); cell = {} end
    local function endRow() endCell(); if #cells > 1 or cells[1] ~= '' then rows[#rows + 1] = cells end; cells = {} end
    while i <= #text do
        if quoted then
            local s = text:find('"', i, true)
            if not s then cell[#cell + 1] = text:sub(i); break end
            cell[#cell + 1] = text:sub(i, s - 1)
            if text:sub(s + 1, s + 1) == '"' then cell[#cell + 1] = '"'; i = s + 2 else quoted = false; i = s + 1 end
        else
            local s = text:find('["' .. separator .. '\r\n]', i)
            if not s then cell[#cell + 1] = text:sub(i); break end
            cell[#cell + 1] = text:sub(i, s - 1)
            local c = text:sub(s, s)
            if c == '"' then
                if table.concat(cell) == '' then quoted = true else cell[#cell + 1] = '"' end
            elseif c == separator then endCell()
            elseif c == '\n' then endRow() end
            i = s + 1
        end
    end
    endRow()
    return rows
end
local function parseTime(d, t, id)
    local stamp = tonumber(tostring(id or ''):match('^(%d%d%d%d%d%d%d%d%d%d?)%-'))
    if stamp then return stamp end
    d = tostring(d or '')
    local y, m, day = d:match('^(%d%d%d%d)[/%-](%d%d?)[/%-](%d%d?)$')
    if not y then
        day, m, y = d:match('^(%d%d?)[/%-](%d%d?)[/%-](%d%d%d?%d?)$')
        if y and #y == 2 then y = '20' .. y end
    end
    if not y or tonumber(m) > 12 or tonumber(day) > 31 then return nil end
    local h, mn, s = tostring(t or ''):match('^(%d%d?):(%d%d):?(%d*)$')
    return time({ year = tonumber(y), month = tonumber(m), day = tonumber(day), hour = tonumber(h) or 12, min = tonumber(mn) or 0, sec = tonumber(s) or 0 })
end
local function clean(v) return (tostring(v or ''):gsub("^'([=+@%-])", '%1')) end
local function fromRow(cells, columns)
    local r = {}
    for i, name in ipairs(columns) do r[name] = clean(cells[i]) end
    local itemID = tonumber(r.itemid) or Q.ItemID(r.itemstring or '') or Q.ItemID(r.item or '')
    local time = parseTime(r.date, r.time, r.id)
    if not itemID or not time or not r.player or r.player == '' then return nil end
    local name = (r.item or ''):match('%[(.-)%]') or r.item
    if not name or name == '' then name = 'Objet ' .. itemID end
    local str = r.itemstring and r.itemstring:match('item:[%-%d:]+') or ('item:' .. itemID)
    local info = Q.Item('item:' .. itemID)
    local link = '|c' .. Quintessence.Style.QualityHex(info and info.quality or 4) .. '|H' .. str .. '|h[' .. name:gsub('[|%[%]]', '') .. ']|h|r'
    local gear = {}
    for _, g in ipairs({ r.gear1 or '', r.gear2 or '' }) do if Q.ItemString(g) then gear[#gear + 1] = g end end
    local player = r.player
    if Quintessence.IsRegional and Quintessence.IsRegional() then player = player:match('^([^%-]+)') or player end
    return Q.CleanHistory({ id = (r.id and r.id ~= '' and r.id) or (time .. '-' .. itemID .. '-' .. Q.Key(player)), time = time, item = link, itemID = itemID, winner = player,
        class = (r.class or ''):upper(), response = r.response, votes = tonumber(r.votes), zone = r.instance, boss = r.boss, instance = tonumber(r.mapid),
        size = tonumber(r.groupsize), gear = gear, note = r.note, owner = r.owner, ml = r.lootmaster, award = r.isawardreason == 'true',
        answer = r.responseid })
end
--- Lit un texte : liste de lignes propres, nombre de lignes illisibles ; nil et la raison si rien n'est lisible.
function Q.ReadImport(text)
    text = tostring(text or ''):gsub('^\239\187\191', ''):gsub('^%s+', '')
    if text == '' then return nil, 'Colle d’abord un texte.' end
    if #text > 4000000 then return nil, 'Texte trop long.' end
    local good, bad = {}, 0
    if text:sub(1, 7) == 'QLOOT1:' then
        local Ser, Def = LibStub and LibStub('LibSerialize', true), LibStub and LibStub('LibDeflate', true)
        local packed = Def and Def:DecodeForPrint((text:sub(8):gsub('%s+', '')))
        local raw = packed and Def:DecompressDeflate(packed)
        local ok, list = false, nil
        if raw then ok, list = Ser:Deserialize(raw) end
        if not ok or type(list) ~= 'table' then return nil, 'Texte incomplet ou abîmé.' end
        for _, h in ipairs(list) do
            local c = Q.CleanHistory(h)
            if c then good[#good + 1] = c else bad = bad + 1 end
        end
        return good, bad
    end
    local head = text:match('^[^\r\n]*')
    local rows = Q.ParseTable(text, head:find('\t', 1, true) and '\t' or ',')
    local columns, has = {}, {}
    for i, name in ipairs(rows[1] or {}) do columns[i] = name:lower():gsub('[^%a%d]', ''); has[columns[i]] = true end
    if not has.player or not (has.itemid or has.item or has.itemstring) then return nil, 'Format inconnu : première ligne « player,date,time… » attendue, ou un texte QLOOT1.' end
    for n = 2, #rows do
        local h = fromRow(rows[n], columns)
        if h then good[#good + 1] = h else bad = bad + 1 end
    end
    return good, bad
end
--- Ajoute les lignes lues ; rend le nombre de nouvelles et de déjà connues.
function Q.ImportHistory(list)
    local new = 0
    for _, h in ipairs(list) do if Q.AddHistory(h, true) then new = new + 1 end end
    Q.Refresh('history')
    return new, #list - new
end
