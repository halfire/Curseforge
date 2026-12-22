local _, Q = ...
--[[
  Chat : annonces des objets et des attributions, réponses par chuchotement pour ceux qui n'ont pas l'addon.
  Jamais vers la guilde ni un canal public : le jeu y bloque l'envoi par un addon. Un refus du jeu ne casse rien.
  Mots remplacés dans les textes : {joueur} {objet} {motif} {note} {ilvl} {type} {ancien} {maitre} {boss} {n} {numero}.
]]
local CHAT_MAX = 255
Q.CHAT_WORDS = '{joueur} {objet} {motif} {note} {ilvl} {type} {ancien} {maitre} {boss} {n} {numero}'

--- Coupe un message en lignes de 255 octets, sans couper un lien ni un mot ; couleurs retirées hors des liens.
function Q.ChatLines(message)
    local links = {}
    local function keep(link) links[#links + 1] = link; return '\1' .. #links .. '\2' end
    local text = tostring(message or ''):gsub('|c[^|]+|H.-|h.-|h|r', keep):gsub('|H.-|h.-|h', keep)
    text = text:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''):gsub('|', '')
    local lines, line, size = {}, {}, 0
    local function flush()
        if #line > 0 then lines[#lines + 1] = table.concat(line, ' ') end
        line, size = {}, 0
    end
    for word in text:gmatch('[^ \n]+') do
        word = word:gsub('\1(%d+)\2', function(n) return links[tonumber(n)] end)
        if not word:find('|H', 1, true) then word = Q.Clip(word, CHAT_MAX) end
        if size > 0 and size + 1 + #word > CHAT_MAX then flush() end
        line[#line + 1] = word
        size = size + #word + (size > 0 and 1 or 0)
    end
    flush()
    return lines
end

-- File d'envoi : une ligne tous les 0,25 s, le jeu coupe un joueur qui en envoie trop d'un coup
local queue, sending = {}, false
local function pump()
    local job = table.remove(queue, 1)
    if not job then sending = false; return end
    sending = true
    local fn = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
    local ok = type(fn) == 'function' and pcall(fn, job.text, job.channel, nil, job.target)
    if not ok and not job.quiet then Q.Print(job.text) end
    Q.After(0.25, 'envoi du chat', pump)
end
local function rightChannel(channel)
    if channel == 'PRINT' or channel == 'WHISPER' then return channel end
    if not Q.InGroup() then return 'PRINT' end
    if not Q.InRaid() then return 'PARTY' end
    if channel == 'PARTY' then return 'PARTY' end
    if channel == 'RAID_WARNING' and (Q.Ask(UnitIsGroupLeader, 'player') or Q.Ask(UnitIsGroupAssistant, 'player')) then return 'RAID_WARNING' end
    return 'RAID'
end
--- Écrit dans un canal de Q.CHANNELS ; name = destinataire d'un chuchotement.
function Q.Say(text, channel, name, quiet)
    if channel == 'NONE' or not text or text == '' then return end
    channel = rightChannel(channel)
    if channel == 'PRINT' then return Q.Print(text) end
    local target = channel == 'WHISPER' and name and Quintessence.WhisperTarget(name) or nil
    if channel == 'WHISPER' and not target then return end
    if target and Q.Same(name, Q.Me()) then return Q.Print(text) end
    for _, line in ipairs(Q.ChatLines(text)) do queue[#queue + 1] = { text = line, channel = channel, target = target, quiet = quiet } end
    if not sending then pump() end
end

--- Remplace les {mots} ; un mot sans valeur disparaît avec sa parenthèse ou sa virgule.
function Q.Fill(template, values)
    local text = tostring(template or ''):gsub('{(%a+)}', function(word)
        local v = values[word:lower()]
        return v ~= nil and tostring(v) or ''
    end)
    text = text:gsub('%( *, *', '('):gsub(', *%)', ')'):gsub(' *%( *%)', ''):gsub('  +', ' ')
    return text
end
local function itemValues(s, i)
    local item = s.items[i]
    local info = Q.Item(item.l) or {}
    return { objet = Q.ChatLink(item.l), ilvl = info.ilvl and ('niv. ' .. info.ilvl) or '', type = Q.ItemType(item.l), maitre = Quintessence.DisplayName(s.ml),
        boss = item.b or '', numero = i, n = Q.Plural(#s.items, 'objet') }
end
--- Annonce les objets de la séance à partir du numéro first ; objets identiques sur une seule ligne.
function Q.AnnounceItems(first)
    local s, set = Q.session, Q.Settings()
    if not s or not set.announceItems or set.itemsChannel == 'NONE' then return end
    first = first or 1
    if set.itemsHeader ~= '' then
        local v = itemValues(s, first)
        v.n = Q.Plural(#s.items - first + 1, 'objet')
        Q.Say(Q.Fill(set.itemsHeader, v), set.itemsChannel)
    end
    if set.itemsLine == '' then return end
    local i = first
    while i <= #s.items do
        local last = i
        while s.items[last + 1] and Q.ItemKey(s.items[last + 1].l) == Q.ItemKey(s.items[i].l) do last = last + 1 end
        Q.Say(Q.Fill(set.itemsLine, itemValues(s, i)) .. (last > i and (' x' .. (last - i + 1)) or ''), set.itemsChannel)
        i = last + 1
    end
end
function Q.AnnounceAward(s, i, c, r, reason, holder)
    local set = Q.Settings()
    if not set.announceAward then return end
    local v, e = itemValues(s, i), c.i[i] or {}
    local worn = {}
    for _, w in ipairs(e.g or {}) do local info = Q.Item(w.s); worn[#worn + 1] = info and (info.link or info.name) or nil end
    v.joueur, v.note, v.ancien = Quintessence.DisplayName(c.name), e.n or '', table.concat(worn, ' ')
    if holder then v.maitre = Quintessence.DisplayName(holder) end -- (l'objet est chez ce joueur : c'est avec lui que l'échange se fait)
    v.motif = reason and reason.text or (Q.Response(s.rules, Q.GroupOf(s, i), r))
    if s.test then return Q.Print('(test) ' .. Q.Fill(set.awardLine, v)) end
    Q.Say(Q.Fill(set.awardLine, v), set.awardChannel, c.name)
    Q.Say(Q.Fill(set.awardLine2, v), set.awardChannel2, c.name)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Réponses par chuchotement : « 1 besoin », « 2 3 petite pour mon arme », « 1 passe »
-- ---------------------------------------------------------------------------------------------------------------------
local FOLD = { ['à'] = 'a', ['â'] = 'a', ['ä'] = 'a', ['é'] = 'e', ['è'] = 'e', ['ê'] = 'e', ['ë'] = 'e', ['î'] = 'i', ['ï'] = 'i', ['ô'] = 'o', ['ö'] = 'o',
    ['ù'] = 'u', ['û'] = 'u', ['ü'] = 'u', ['ç'] = 'c', ['œ'] = 'oe', ['É'] = 'e', ['È'] = 'e', ['Ê'] = 'e', ['À'] = 'a', ['Â'] = 'a', ['Î'] = 'i', ['Ô'] = 'o', ['Ç'] = 'c' }
--- Texte comparable : minuscules sans accent.
function Q.Fold(text) return (tostring(text or ''):gsub('[\195\197][\128-\191]', FOLD):lower()) end

local function firstKey(b)
    local key = (b.keys or ''):match('^ *([^,]+)')
    return key and (key:gsub(' +$', '')) or Q.Fold(b.text)
end
function Q.WhisperChoices(rules, group)
    local out = {}
    for _, b in ipairs(Q.ButtonsFor(rules, group)) do out[#out + 1] = firstKey(b) end
    out[#out + 1] = 'passe'
    return table.concat(out, ', ')
end
local function reply(name, text) Q.Say('[Quinteloot] ' .. text, 'WHISPER', name, true) end
function Q.WhisperHelp(name)
    local s = Q.session
    if not s then return end
    local list = {}
    for i, item in ipairs(s.items) do if not item.award then list[#list + 1] = i .. ' ' .. Q.ChatLink(item.l) end end
    if #list == 0 then return end
    reply(name, 'Conseil de butin : ' .. table.concat(list, ' '))
    reply(name, 'Réponds-moi le numéro puis ton choix (' .. Q.WhisperChoices(s.rules, Q.GroupOf(s, 1)) .. '), par exemple « 1 ' .. firstKey(Q.ButtonsFor(s.rules, 'default')[1]) .. ' ».')
end
--- « 1 3 besoin ma note » → { 1, 3 }, « besoin ma note » ; nil si le message ne commence pas par un numéro.
function Q.ParseWhisper(text)
    local numbers, rest = {}, tostring(text or ''):gsub('^%s+', '')
    while true do
        local n, tail = rest:match('^(%d%d?)[%s,;:%.%-]+(.*)$')
        if not n then break end
        numbers[#numbers + 1], rest = tonumber(n), tail
    end
    if #numbers == 0 then return nil end
    return numbers, rest
end
--- Bouton voulu par un texte : son identifiant et ce qui reste (la note).
function Q.MatchChoice(rules, group, text)
    local folded, best, size = Q.Fold(text), nil, 0
    local function try(id, key)
        key = Q.Fold(key):gsub('^ +', ''):gsub(' +$', '')
        if key == '' or #key <= size or folded:sub(1, #key) ~= key then return end
        if folded:sub(#key + 1, #key + 1):match('[%w]') then return end
        best, size = id, #key
    end
    for n, b in ipairs(Q.ButtonsFor(rules, group)) do
        try('b' .. n, b.text)
        for key in (b.keys or ''):gmatch('[^,]+') do try('b' .. n, key) end
    end
    for _, key in ipairs({ 'passe', 'pass', 'non' }) do try('pass', key) end
    if not best then return nil end
    -- La note garde ses accents : le même nombre de lettres est sauté dans le texte d'origine
    local letters, note = 0, ''
    for pos, char in text:gmatch('()([%z\1-\127\194-\244][\128-\191]*)') do
        if letters >= size then note = text:sub(pos); break end
        letters = letters + #Q.Fold(char)
    end
    return best, Q.CleanText(note:gsub('^[%s,;:%.%-]+', ''), 120)
end
Q.On('CHAT_MSG_WHISPER', function(text, sender)
    local s = Q.session
    if not s or not Q.IsMine(s) or not Q.Settings().whispers or s.sim then return end
    text, sender = Q.PlainText(text), Q.PlainText(sender)
    if not text or not sender then return end
    local help = Q.Fold(text):match('^%s*!?butin%s*$')
    local numbers, rest = Q.ParseWhisper(text)
    if not numbers and not help then return end
    local p = Q.FindInGroup(sender)
    if not p then return end
    if help then return Q.WhisperHelp(p.name) end
    local done, asked = {}, nil
    Q.Candidate(s, p.name, p)
    for _, i in ipairs(numbers) do
        local item = s.items[i]
        if item and not item.award then
            local group = Q.GroupOf(s, i)
            local id, note = Q.MatchChoice(s.rules, group, rest)
            if id then
                local _, _, _, button = Q.Response(s.rules, group, id)
                if id ~= 'pass' and button.note and (not note or note == '') then
                    return reply(p.name, 'Ajoute une note après ton choix : « ' .. i .. ' ' .. firstKey(button) .. ' ma raison ».')
                end
                Q.Send({ t = 'set', id = s.id, i = i, c = p.name, r = id, n = note ~= '' and note or nil }, '@group')
                done[#done + 1] = Q.ChatLink(item.l) .. ' : ' .. (Q.Response(s.rules, group, id))
            else asked = i end
        end
    end
    if #done > 0 then reply(p.name, 'Noté. ' .. table.concat(done, ' · '))
    elseif asked then reply(p.name, 'Choix pas compris. Possibles : ' .. Q.WhisperChoices(s.rules, Q.GroupOf(s, asked)) .. '.')
    else reply(p.name, 'Pas d’objet à ce numéro. Écris « butin » pour revoir la liste.') end
end)
