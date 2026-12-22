-- Quintessence, MIT. LibQuinteSync : synchro de guilde entre addons. Register(prefix, savedData, adapter).
-- v6 (protocole 2) :
--   * Résumés : chaque membre annonce ~30 octets par module (nombre d'entrées + deux empreintes du manifeste) au lieu du
--     manifeste complet ; le détail n'est échangé qu'en cas de différence, en privé, et un état déjà comparé n'est pas
--     redemandé.
--   * Changement local : seul le delta du manifeste part sur GUILD ('U').
--   * Demandes identiques reçues dans la même fenêtre de 2 s : une seule diffusion GUILD au lieu d'un envoi privé par
--     demandeur ; demandes réparties entre les membres qui ont la donnée, jamais deux fois la même.
--   * Deux voies parallèles : GUILD (bridée par le jeu à ~1 message/s par préfixe) et chuchotements (non bridés hors
--     instance) ; les messages temps réel (Ride, ping) passent devant.
--   * Nouveau venu : bonjour + résumé ; deux membres au plus lui envoient leur manifeste en privé, il répartit ses
--     demandes entre eux puis diffuse le delta de ce qu'il apporte.
--   * Noms WoW Forever (« Prénom Nom », sans royaume, uniques dans la région) : clés sans royaume, chuchotements sans
--     royaume, reconnaissance de soi par le GUID de la liste de guilde.
-- v9 : expéditeur « Prénom-Nom » / « Prénom Nom-Royaume » reconnu (clés sans espaces ni tirets, nom remis sous la
--   forme de la liste de guilde), Forever reconnu par l'interface du jeu et non par le seul nom de famille du joueur.
-- v10 : plus de chuchotement vers un membre déconnecté (« Aucun joueur nommé… » répété chez tous ceux qui lui envoyaient
--   encore des données) : file vidée à sa déconnexion, message du jeu masqué s'il répond à un envoi de la synchro.
-- v11 (protocole 3, préfixe QUINTE3, T137) : messages « 3:id:partie:total: » de 232 octets utiles, identifiant court ;
--   demande de manifeste W tôt, en tête de file, annulée si la diffusion a déjà commencé ; rattrapage complet une fois par
--   heure, ou tout de suite après une perte (combat long, raid) ; résumés recalculés seulement après un changement ;
--   NotifyLocal par groupe ; demandes R espacées puis abandonnées quand la diffusion D passe ; diffusion directe après un
--   changement local ; résumé périodique sauté si deux membres viennent d'annoncer le même ; canal du groupe ('@group') pour
--   les messages temps réel qui ne concernent que lui ; mémoire des membres avec départs ; compteurs par module (Traffic).
--   L'ancien préfixe (QUINTE2) n'est plus que écouté pour repérer les clients pas à jour (adapter.Legacy).
-- Leçons du vrai jeu : ne jamais conditionner un envoi à C_ChatInfo.AreOutgoingAddonChatMessagesRestricted (toujours
-- vrai sur Forever) ; un envoi réussi peut renvoyer nil ; la liste de guilde est vide à la connexion.
local Lib=LibStub:NewLibrary('LibQuinteSync-1.0',11)
if not Lib then return end
local Serializer,Deflate,Guard=LibStub('LibSerialize'),LibStub('LibDeflate'),LibStub('LibQuinteDeflateGuard-1.0')
local MAX_RAW,MAX_ENCODED,MAX_QUEUE=131072,65536,6000
local ROSTER_WAIT,RETRY_LIMIT=30,120 -- attente max de la liste de guilde ; durée max des nouveaux essais d'un message
local PERIOD=900                     -- résumé périodique (15 min, plus un décalage aléatoire)
local GATHER=2                       -- fenêtre de regroupement des demandes identiques
local BROADCAST_FROM=3               -- à partir de 3 demandeurs, une diffusion GUILD coûte moins que des envois privés
local MAX_PENDING,MAX_WANTS,MAX_PARTS=64,512,32
local REMEMBER=45*86400             -- un membre vu dans la liste reste membre 45 jours (hors ligne compris)
local PER_SOURCE=4                   -- demandes en cours par membre interrogé (les autres attendent leur tour)
local ASK_TIMEOUT,ASK_TRIES=90,3     -- sans progrès en 90 s, on redemande (autre membre si possible), 3 fois au plus
local GONE_MAX,SEEN_RECENT,HIDE_FOR=600,60,15 -- déconnexion retenue 10 min ; message reçu < 60 s = connecté ; masquage 15 s
local CHUNK=232                      -- octets utiles par message : en-tête « 3:id:ppp:ttt: » de 23 octets au plus
local CLEAN_EVERY,RESCAN,REPULL=300,300,3600 -- nettoyage des modules, recalcul de secours d'un résumé, rattrapage complet
local DEFER_MAX,DEFER_BYTES,DEFER_AGE=256,131072,300 -- messages gardés pendant un combat ou un raid chargé
local GROUP_CHANNELS={PARTY=true,RAID=true,INSTANCE_CHAT=true}
-- Raid hors combat (revue T137) : la synchro de fond n'est plus bloquée par une longue file (elle ne se vidait jamais),
-- elle part à débit réduit : un message toutes les RAID_GAP s (RAID_SLOW_GAP si moins de 30 images/s ou si
-- ChatThrottleLib fait déjà attendre d'autres addons), écart divisé par 1 + file / RAID_SPEEDUP, RAID_MIN_GAP au moins.
local RAID_GAP,RAID_SLOW_GAP,RAID_SPEEDUP,RAID_MIN_GAP=.25,1,100,.05
local B36='0123456789abcdefghijklmnopqrstuvwxyz'
local function base36(n) local out='';repeat local d=n%36;out=B36:sub(d+1,d+1)..out;n=(n-d)/36 until n<1;return out end
local Instance={};Instance.__index=Instance
local function clock() return GetTime() end
local function stamp() return (time or GetServerTime)() end
local function safe(fn,...) if type(fn)=='function' then local ok,a,b=pcall(fn,...);if ok then return a,b end end end
local function secret(v) return type(issecretvalue)=='function' and issecretvalue(v) or false end
local function count(t) local n=0;for _ in pairs(t) do n=n+1 end;return n end

-- ---------------------------------------------------------------------------------------------------------------------
-- Noms
-- ---------------------------------------------------------------------------------------------------------------------
-- WoW Forever : personnages « Prénom Nom », uniques dans la région, royaumes cachés ; UnitName y renvoie le nom de
-- famille en 2e valeur. Les noms n'y ont ni tiret ni apostrophe : un tiret marque toujours un royaume.
local regionalCache
-- Forever reconnu par le jeu lui-même (projet, ou interface 1.6x), pas par le nom du joueur : au chargement le jeu
-- donne « Unknown » sans nom de famille, et un personnage peut ne pas encore en avoir (il l'obtient à la connexion
-- suivante). Une réponse « non » tirée de ce nom-là était gardée toute la session : clés et chuchotements avec royaume,
-- refusés par Forever, et plus aucune donnée ne passait en privé.
local function foreverBuild()
    if WOW_PROJECT_CAMELOT and WOW_PROJECT_ID==WOW_PROJECT_CAMELOT then return true end
    if type(GetBuildInfo)~='function' then return false end
    local ok,_,_,_,toc=pcall(GetBuildInfo)
    return ok and type(toc)=='number' and toc>=16000 and toc<20000
end
local function regional()
    if regionalCache~=nil then return regionalCache end
    if foreverBuild() then regionalCache=true;return true end
    local ok,first,second=pcall(UnitName,'player')
    if not ok or type(first)~='string' or first=='' or first==UNKNOWNOBJECT or first=='Unknown' then return false end -- trop tôt
    regionalCache=type(second)=='string' and second~=''
    return regionalCache
end
-- Royaume au format des noms de la liste de guilde et des messages (sans espaces : « Kirin Tor » → « KirinTor »).
-- Le nom normalisé ne change pas de la session : gardé dès que le jeu le donne (il peut manquer avant la connexion).
-- Client Forever 1.60.1.71037 (novembre 2026) : GetRealmName et GetNormalizedRealmName renvoient une chaîne vide.
-- Le conteneur donne alors le royaume d'avant, retrouvé dans ses données (Lib.SetRealm) : les clés
-- « Prénom Nom-Royaume » ne changent pas. Sans lui, la clé devenait « Prénom Nom- », que les modules refusaient.
local realmCache,realmKnown
local function gameRealm()
    local normalized=GetNormalizedRealmName and safe(GetNormalizedRealmName)
    if type(normalized)=='string' and not secret(normalized) and normalized~='' then return normalized,true end
    local name=GetRealmName and safe(GetRealmName)
    if type(name)=='string' and not secret(name) then return (name:gsub('%s','')),false end
    return '',false
end
local function realm()
    if realmCache then return realmCache end
    local name,normalized=gameRealm()
    if normalized then realmCache=name;return name end
    if name~='' then return name end
    return realmKnown or ''
end
-- Nom Forever sans royaume. L'expéditeur d'un message peut arriver en « Prénom Nom », « Prénom Nom-Royaume » ou
-- « Prénom-Nom » (le jeu met parfois un tiret entre prénom et nom) : on retire notre royaume en fin de nom, puis ce
-- qui suit un tiret seulement si le nom a une espace. Couper au premier tiret faisait de « Prénom-Nom » le seul
-- prénom : membre inconnu, ses chuchotements (manifestes, données) étaient jetés.
local function plain(name)
    local r=realm()
    if r~='' and #name>#r+1 and name:sub(-#r-1)=='-'..r then name=name:sub(1,-#r-2) end
    if name:find(' ',1,true) then name=name:match('^([^%-]+)') or name end
    return name
end
-- Clé de comparaison : minuscules, sans espaces ; royaume ajouté (classique) ou retiré (Forever).
-- Appelée à chaque message reçu et par les modules pour chaque enregistrement (nettoyage, fusion) : résultat gardé
-- en mémoire dès qu'il ne peut plus changer (type de noms connu, et royaume connu hors Forever), 2048 noms au plus.
local keyCache,keyCount={},0
local function key(name)
    if type(name)~='string' then return '' end
    local cached=keyCache[name]
    if cached then return cached end
    local isRegional,result=regional(),name
    if isRegional then result=plain(name)
    elseif not name:find('-',1,true) then result=name..'-'..realm() end
    result=(result:gsub(isRegional and '[%s%-]' or '%s',''):gsub('[A-Z]',string.lower))
    if regionalCache~=nil and (isRegional or realmCache) then
        if keyCount>=2048 then keyCache,keyCount={},0 end
        keyCache[name]=result;keyCount=keyCount+1
    end
    return result
end
Lib.CanonicalKey=key
function Lib.Regional() return regional() end
function Lib.Realm() return realm() end
-- Royaume donné par le jeu seul (chaîne vide s'il le cache)
function Lib.GameRealm() return (gameRealm()) end
-- Royaume à utiliser quand le jeu n'en donne plus (sans espace ni tiret, comme ceux des clés)
function Lib.SetRealm(value)
    if type(value)~='string' or value=='' or #value>64 or value:find('[%s%-|%z\1-\31]') then return false end
    if realmKnown~=value then realmKnown=value;keyCache,keyCount={},0 end
    return true
end
-- Destinataire d'un chuchotement : Forever refuse « Prénom Nom-Royaume » (« aucun joueur nommé… »)
-- (nom écrit comme la liste de guilde quand on la connaît : « Prénom-Nom » reçu → « Prénom Nom »)
function Lib.WhisperTarget(name)
    if type(name)~='string' or not regional() then return name end
    local k=key(name)
    for _,instance in pairs(Lib.instances or {}) do
        local m=instance.roster and instance.roster[k]
        if m and type(m.name)=='string' then return plain(m.name) end
    end
    return plain(name)
end
-- Nom affichable : sans royaume sur Forever
function Lib.DisplayName(name)
    if type(name)~='string' then return '' end
    return regional() and Lib.WhisperTarget(name) or name
end
-- Nom complet d'une unité (Forever : « Prénom Nom » ; ailleurs « Nom » ou « Nom-Royaume » pour un autre royaume)
function Lib.UnitFullName(unit)
    local ok,first,second=pcall(UnitName,unit)
    if not ok or type(first)~='string' then return nil end
    if type(second)=='string' and second~='' then return regional() and (first..' '..second) or (first..'-'..second) end
    return first
end
-- Nom complet du joueur, tel que la liste de guilde l'écrit (le GUID de la liste fait foi, une fois lue)
function Lib.PlayerName()
    if Lib.playerName then return Lib.playerName end
    local ok,first,second=pcall(UnitName,'player')
    if not ok or type(first)~='string' then return nil end
    if regional() and type(second)=='string' and second~='' then return first..' '..second end
    return first
end
function Lib.PlayerKey()
    local name=Lib.PlayerName()
    return name and (name..'-'..realm()) or nil
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Empreintes : texte canonique d'une valeur (clés triées) et deux hachages polynomiaux indépendants
-- ---------------------------------------------------------------------------------------------------------------------
-- Ordre des clés (fonction unique au lieu d'une fermeture créée pour chaque table)
local function before(x,y)
    local tx,ty=type(x),type(y)
    if tx~=ty then return tx<ty end
    if tx=='number' or tx=='string' then return x<y end
    return tostring(x)<tostring(y)
end
local function canon(v,depth)
    local t=type(v)
    if t=='string' then return 's'..#v..':'..v
    elseif t=='number' then return 'n'..string.format('%.17g',v)
    elseif t=='boolean' then return v and 'T' or 'F'
    elseif t=='table' then
        depth=(depth or 0)+1
        if depth>10 then return 'X' end
        local keys={}
        for k in pairs(v) do keys[#keys+1]=k end
        table.sort(keys,before)
        local out={'{'}
        for _,k in ipairs(keys) do out[#out+1]=canon(k,depth);out[#out+1]='=';out[#out+1]=canon(v[k],depth);out[#out+1]=';' end
        out[#out+1]='}'
        return table.concat(out)
    end
    return '?'
end
local function hash(text)
    local h1,h2=5381,7
    for i=1,#text do
        local c=text:byte(i)
        h1=(h1*33+c)%2147483647;h2=(h2*131+c)%2147483629
    end
    return h1,h2
end
local function fingerprint(value) local a,b=hash(canon(value));return a..':'..b end
Lib.Fingerprint=fingerprint

-- ---------------------------------------------------------------------------------------------------------------------
-- Liste de guilde
-- ---------------------------------------------------------------------------------------------------------------------
function Instance:RefreshRoster(skipCleanup)
    local members,partial={},false
    local n=safe(GetNumGuildMembers) or 0
    local guid=UnitGUID and safe(UnitGUID,'player')
    for i=1,n do
        -- (valeurs lues directement : pas de table temporaire par membre à chaque relecture)
        local ok,name,_,_,level,_,_,_,_,online,_,class,_,_,mobile,_,_,rowGuid=pcall(GetGuildRosterInfo,i)
        -- Noms et GUID de la liste parfois secrets en combat (Forever) : ligne ignorée, relue au prochain passage
        if ok and type(name)=='string' and not secret(name) and not secret(rowGuid) and not secret(online) then
            if regionalCache==false and name:find(' ',1,true) then regionalCache=true;keyCache,keyCount={},0;return self:RefreshRoster() end
            members[key(name)]={name=name,online=(online and not mobile) or false,level=level,class=class}
            if guid and not secret(guid) and rowGuid==guid then Lib.playerName=plain(name) end
        elseif ok and name~=nil then partial=true end
    end
    -- Le jeu ne donne souvent que les membres connectés (case « membres hors ligne » décochée, client Forever) :
    -- sans mémoire, la fiche d'un membre déconnecté était effacée au nettoyage et plus jamais relayée.
    -- On se souvient de chaque membre vu (sauvegardé) ; il n'est oublié qu'au bout de 45 jours sans le revoir,
    -- ou tout de suite s'il manque d'une liste complète (membres hors ligne affichés).
    -- v11 : la mémoire est partagée entre les clients (groupe « members » du conteneur) ; un membre absent d'une liste
    -- complète n'est plus effacé mais marqué parti (gone), pour que ce départ se propage au lieu d'être réappris.
    local memory=safe(self.adapter.Memory)
    if type(memory)=='table' and n>0 then
        local now,seen,changed=stamp(),0,false
        local today=math.floor(now/86400)
        for who,m in pairs(members) do
            local saved=memory[who] -- fiche mise à jour sur place (pas une nouvelle table par membre à chaque relecture)
            if type(saved)=='table' then
                if saved.gone or math.floor((tonumber(saved.seen) or 0)/86400)~=today then changed=true end
                saved.name,saved.class,saved.level,saved.seen,saved.gone=m.name,m.class,m.level,now,nil
            else memory[who]={name=m.name,class=m.class,level=m.level,seen=now};changed=true end
            seen=seen+1
        end
        local complete=GetGuildRosterShowOffline and safe(GetGuildRosterShowOffline) and seen>=n
        for who,m in pairs(memory) do
            if type(m)~='table' or type(m.seen)~='number' or now-math.max(m.seen,tonumber(m.gone) or 0)>REMEMBER then memory[who]=nil
            elseif not members[who] and complete and not m.gone then m.gone=now;changed=true
            elseif not members[who] and not m.gone then members[who]={name=m.name,online=false,level=m.level,class=m.class,remembered=true} end
        end
        if changed then safe(self.adapter.MemoryChanged) end
    end
    self.roster=members;self.rosterAt=clock();self.rosterPartial=partial
    local known=n>0;local first=known and not self.rosterKnown;self.rosterKnown=known
    if known and (first or (not skipCleanup and clock()-(self.cleanedAt or -1e9)>=CLEAN_EVERY)) then self:Clean() end
    if first then self:Resume() end -- messages reçus avant la liste de guilde : on les traite maintenant
end
-- Nettoyage des modules (au plus toutes les 5 min) : il peut retirer des entrées, les résumés sont donc à recalculer
function Instance:Clean()
    if not self.roster then return end
    self.cleanedAt=clock()
    safe(self.adapter.Cleanup,self.data,self.roster,stamp())
    self.scans={}
end
-- GUILD_ROSTER_UPDATE arrive très souvent dans une grande guilde : relecture regroupée (10 s), sauf la première fois.
function Instance:RefreshRosterSoon()
    if not self.rosterKnown then self:RefreshRoster();return end
    if self.rosterPending then return end
    self.rosterPending=true
    self:Later(10,function() self.rosterPending=false;self:RefreshRoster(true) end)
end
-- Liste pas encore reçue : on garde les messages, mais pas plus de 30 s après le démarrage (si le jeu ne la donne
-- jamais, on traite quand même : le canal GUILD est sûr et les modules vérifient chaque enregistrement).
function Instance:WaitRoster()
    return not self.rosterKnown and clock()-(self.startedAt or self.createdAt)<ROSTER_WAIT
end
-- Membre de la guilde ? Un inconnu peut être un membre arrivé depuis la dernière lecture : on relit (au plus toutes les 5 s).
function Instance:Member(name)
    if self.roster[key(name)]~=nil then return true end
    -- (sans relancer le nettoyage de tous les modules : un manifeste plein de noms inconnus le faisait toutes les 5 s)
    if clock()-(self.rosterAt or -100)>5 then self:RefreshRoster(true) end
    return self.roster[key(name)]~=nil
end
-- Nos propres messages GUILD nous reviennent : on se reconnaît par notre nom complet (GUID de la liste sur Forever)
-- (nos deux clés gardées une fois notre nom lu dans la liste de guilde : chaque message reçu passe ici)
function Instance:IsSelf(sender)
    local who=key(sender)
    local name=Lib.playerName
    if not name or self.selfName~=name then
        local mine,player=key(self.adapter.SelfKey and safe(self.adapter.SelfKey) or ''),key(Lib.PlayerKey() or '')
        if not name then return who==mine or who==player end
        self.selfName,self.selfKey,self.selfPlayer=name,mine,player
    end
    return who==self.selfKey or who==self.selfPlayer
end
-- ---------------------------------------------------------------------------------------------------------------------
-- Membres déconnectés : chuchoter à un absent fait afficher « Aucun joueur nommé… » à chaque message.
-- ---------------------------------------------------------------------------------------------------------------------
local gone,alive,whispered={},{},{} -- par clé : déconnexion constatée, dernière preuve de présence, dernier chuchotement
-- Déconnecté à coup sûr ? Dans le doute (liste pas lue, membre inconnu, ligne illisible en combat) on envoie.
function Instance:Offline(who)
    local at=gone[who]
    if at then
        if clock()-at<GONE_MAX then return true end
        gone[who]=nil
    end
    if not self.rosterKnown then return false end
    local member=self.roster[who]
    if not member or member.online or (member.remembered and self.rosterPartial) then return false end
    -- Un message reçu vaut mieux qu'une liste en retard : un membre qui vient d'arriver a dit bonjour avant qu'elle change
    local seen=alive[who]
    return not (seen and (seen>=(self.rosterAt or 0) or clock()-seen<SEEN_RECENT))
end
local function drop(queue,who)
    local kept=0
    for i=1,#queue do
        local message=queue[i];queue[i]=nil
        if message.who~=who then kept=kept+1;queue[kept]=message end
    end
end
-- Membres qui nous ont écrit depuis 15 min (ils ont l'addon), compté au plus une fois toutes les 10 s
local heardCount,heardAt=0,-100
function Lib.Heard()
    if clock()-heardAt<10 then return heardCount end
    local n,now=0,clock()
    for _,at in pairs(alive) do if now-at<900 then n=n+1 end end
    heardCount,heardAt=n,now
    return n
end
function Lib.MarkGone(name)
    local who=key(name)
    if who=='' then return end
    gone[who]=clock();alive[who]=nil
    for _,object in pairs(Lib.instances or {}) do drop(object.lanes.W.queue,who);drop(object.lanes.W.urgent,who) end
end
function Lib.MarkAlive(name)
    local who=key(name)
    if who~='' then gone[who]=nil;alive[who]=clock() end
end
-- Texte du jeu → motif Lua, le nom étant la première capture
function Lib.SystemPattern(text)
    if type(text)~='string' or text=='' then return nil end
    text=text:gsub('%%%d?%$?s','\001')
    text=text:gsub('[%%%^%$%(%)%.%[%]%*%+%-%?]','%%%0')
    return '^'..text:gsub('\001','(.-)')..'$'
end
local notFound,offlineText,onlineText
local function matchNotFound(text)
    notFound=notFound or Lib.SystemPattern(ERR_CHAT_PLAYER_NOT_FOUND_S or "No player named '%s' is currently playing.")
    return notFound and text:match(notFound)
end
local function onSystem(text)
    if type(text)~='string' or secret(text) then return end
    offlineText=offlineText or Lib.SystemPattern(ERR_FRIEND_OFFLINE_S or '%s has gone offline.')
    onlineText=onlineText or Lib.SystemPattern(ERR_FRIEND_ONLINE_SS or '|Hplayer:%s|h[%s]|h has come online.')
    local who=offlineText and text:match(offlineText)
    if who then return Lib.MarkGone(who) end
    who=onlineText and text:match(onlineText)
    if who then return Lib.MarkAlive(who) end
    who=matchNotFound(text)
    if who and whispered[key(who)] then Lib.MarkGone(who) end
end
-- Masque le message seulement s'il suit de près un envoi de la synchro : un /w tapé à un absent reste signalé.
function Lib.HideNotFound(_,_,text)
    if type(text)~='string' or secret(text) then return false end
    local who=matchNotFound(text)
    local at=who and whispered[key(who)]
    return (at and clock()-at<=HIDE_FOR) and true or false
end
local function watchSystem()
    if Lib.systemFrame then return end
    local frame=CreateFrame('Frame');Lib.systemFrame=frame
    safe(frame.RegisterEvent,frame,'CHAT_MSG_SYSTEM')
    frame:SetScript('OnEvent',function(_,_,text) safe(onSystem,text) end)
    local addFilter=(ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
    if addFilter then safe(addFilter,'CHAT_MSG_SYSTEM',Lib.HideNotFound) end
end

-- urgent : messages temps réel (Ride, ping), petits, jamais retenus par un raid chargé (seule la grosse synchro l'est)
-- incoming : vérification à la réception (traiter maintenant ou garder) : en raid, seuls les images/s basses ou une file
-- ChatThrottleLib d'autres addons font attendre les gros messages reçus ; le débit d'envoi ne compte pas.
function Instance:Busy(urgent,incoming)
    if not self.enabled or not IsInGuild or not IsInGuild() then return true,'off/guilde' end
    -- Conteneur : guilde pas encore lue ou autre guilde (adapter.Blocked) : rien ne part
    local blocked=self.adapter.Blocked and safe(self.adapter.Blocked)
    if blocked then return true,blocked=='refuse' and 'hors guilde' or 'guilde en lecture' end
    -- En combat, seuls les messages temps réel (SOS, layers, ping) partent : un SOS PvP est lancé en plein combat
    if not urgent and InCombatLockdown and InCombatLockdown() then return true,'combat' end
    if not urgent and IsInRaid and IsInRaid() then
        local ctl=ChatThrottleLib
        local slow=(ctl.bQueueing and not (self.lanes.G.inflight or self.lanes.W.inflight)) or (GetFramerate and GetFramerate()<30)
        if incoming then return slow and true or false,slow and 'raid chargé' or '' end
        local gap=math.max(RAID_MIN_GAP,(slow and RAID_SLOW_GAP or RAID_GAP)/(1+self:Queued()/RAID_SPEEDUP))
        local wait=(self.bulkAt or -1e9)+gap-clock()
        if wait>0 then self.raidWait=wait;return true,'raid chargé' end
    end
    return false,''
end
function Instance:Later(delay,fn)
    if C_Timer and C_Timer.After then C_Timer.After(delay,function() safe(fn) end) end
end
function Instance:SetEnabled(value)
    self.enabled=value and true or false;self.epoch=self.epoch+1
    if not self.enabled then
        for _,lane in pairs(self.lanes) do lane.queue={};lane.urgent={} end
        -- (byId et load aussi : sinon les demandes effacées restaient comptées chez leur membre, qui pouvait ne plus
        -- jamais être choisi après « /quinte sync off » puis « on »)
        self.wants={};self.pending={};self.byId={};self.load={};self.serving={};self.buffers={};self.deferredInput={}
    else self:Announce();self:Pump() end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Transport : sérialisation, compression, découpage en messages de 255 octets, deux voies bridées par ChatThrottleLib
-- ---------------------------------------------------------------------------------------------------------------------
function Instance:Queued()
    local n=0
    for _,lane in pairs(self.lanes) do n=n+#lane.queue+#lane.urgent+(lane.inflight and 1 or 0) end
    return n
end
function Instance:Enqueue(kind,value,target,urgent)
    if not self.enabled then return end
    local ok,raw=pcall(Serializer.Serialize,Serializer,{v=3,k=kind,d=value})
    if not ok or #raw>MAX_RAW then self.rejected=self.rejected+1;return end
    local compressed=safe(Deflate.CompressDeflate,Deflate,raw,{level=5})
    local encoded=compressed and safe(Deflate.EncodeForWoWAddonChannel,Deflate,compressed)
    if not encoded or #encoded>MAX_ENCODED then return end
    local total=math.max(1,math.ceil(#encoded/CHUNK))
    if self:Queued()+total>MAX_QUEUE then self.stats.full=(self.stats.full or 0)+1;return end
    -- Canal du groupe ('@group') : raid de l'instance, raid ou groupe ; seul un message temps réel y passe
    local channel=target and 'WHISPER' or 'GUILD'
    if target=='@group' then
        if kind~='X' then return end
        local instance=LE_PARTY_CATEGORY_INSTANCE and IsInGroup and safe(IsInGroup,LE_PARTY_CATEGORY_INSTANCE)
        channel=instance and 'INSTANCE_CHAT' or (IsInRaid and safe(IsInRaid) and 'RAID') or (IsInGroup and safe(IsInGroup) and 'PARTY') or nil
        if not channel then return end
        target=nil
    end
    self.serial=self.serial+1
    local id=self.nonce..base36(self.serial)
    local lane=target and self.lanes.W or self.lanes.G
    local list=urgent and lane.urgent or lane.queue
    local who
    if target then
        target=Lib.WhisperTarget(target);who=key(target)
        if self:Offline(who) then self.stats.offline=self.stats.offline+1;return end
    end
    local trafficKey=Lib.TrafficKey(kind,value)
    for part=1,total do
        local text='3:'..id..':'..part..':'..total..':'..encoded:sub((part-1)*CHUNK+1,part*CHUNK)
        if #text>255 then self.rejected=self.rejected+1;return end
        list[#list+1]={text=text,target=target,who=who,channel=channel,epoch=self.epoch,urgent=urgent,key=trafficKey}
    end
    self.stats.messages[kind]=(self.stats.messages[kind] or 0)+total
    -- « préparé » : mis en file ; « envoyé » (callbackFn) : accepté par le jeu (revue T137 : tout comptait comme envoyé)
    self:Count('queued',trafficKey,channel,total,#encoded)
    self:Pump()
end
function Instance:Wake()
    if self.wakePending then return end
    self.wakePending=true
    self:Later(1,function() self.wakePending=false;self:Resume() end)
end
function Instance:Pump()
    for _,lane in pairs(self.lanes) do self:PumpLane(lane) end
end
function Instance:PumpLane(lane)
    if lane.inflight or not self.enabled then return end
    if #lane.urgent+#lane.queue==0 then return end
    local busy,reason=self:Busy(#lane.urgent>0)
    if busy then
        -- raid : relance dès que le prochain message de fond a le droit de partir (le réveil d'une seconde bridait à 1/s)
        if reason=='raid chargé' and self.raidWait and self.raidWait<1 then
            if not lane.paced then lane.paced=true;self:Later(self.raidWait+.01,function() lane.paced=false;self:PumpLane(lane) end) end
        else self:Wake() end
        return
    end
    local message
    repeat
        message=table.remove(lane.urgent,1) or table.remove(lane.queue,1)
        if not message then return end
        if message.who and self:Offline(message.who) then self.stats.offline=self.stats.offline+1;message=nil end
    until message
    local ctl=ChatThrottleLib
    if not ctl or type(ctl.Enqueue)~='function' or not ctl.Prio or not ctl.Prio.BULK then
        self.rejected=self.rejected+1;return
    end
    lane.inflight=message
    local results=Enum.SendAddonMessageResult or {}
    local SUCCESS,THROTTLE,ERROR=results.Success or 0,results.AddonMessageThrottle or 3,results.GeneralError or 9
    -- Bridage du préfixe ou du canal, verrou temporaire (rencontre de raid, M+) : on réessaie, comme CTL le fait pour 3
    local retry={[THROTTLE]=true,[results.ChannelThrottle or 8]=true,[results.AddOnMessageLockdown or 11]=true}
    local queued={self.prefix,message.text,message.channel,message.target}
    queued.n=message.target and 4 or 3;queued.nSize=#message.text+(ctl.MSG_OVERHEAD or 40)
    queued.f=function(...)
        if not self.enabled or message.epoch~=self.epoch then return SUCCESS end
        -- Occupé (combat, raid chargé) : le message revient dans notre file au lieu de bloquer CTL, pour qu'un message
        -- temps réel puisse passer devant ; il repartira à la reprise.
        if self:Busy(message.urgent) then message.returned=true;return SUCCESS end
        -- Parti de chez nous pendant l'attente chez CTL : rien à envoyer
        if message.who and self:Offline(message.who) then message.skipped=true;self.stats.offline=self.stats.offline+1;return SUCCESS end
        if message.who then whispered[message.who]=clock() end
        if not message.urgent then self.bulkAt=clock() end
        local ok,a,b=pcall(C_ChatInfo.SendAddonMessage,...)
        if not ok then return ERROR end
        -- Avant 11.0 le code était en 2e position ; sur Forever un envoi réussi peut ne rien renvoyer (nil)
        local value=b~=nil and b or a
        if value==nil or value==true or value==SUCCESS then return SUCCESS end
        if value==false then return ERROR end
        if retry[value] then
            message.firstTry=message.firstTry or clock();self.stats.retries=self.stats.retries+1;self.stats.lastResult=value
            if clock()-message.firstTry<RETRY_LIMIT then return THROTTLE end
        end
        return value
    end
    queued.callbackFn=function(_,sent,result)
        lane.inflight=nil
        if message.returned then
            message.returned=nil;table.insert(message.urgent and lane.urgent or lane.queue,1,message);self:Wake();return
        end
        local stats=self.stats;stats.lastResult=result
        if message.skipped then -- ni envoyé ni en échec
        elseif sent then stats.sent=stats.sent+1;self:Count('out',message.key or '?',message.channel,1,#message.text)
        else
            stats.failed=stats.failed+1;self.rejected=self.rejected+1
            -- Premier refus de la session : on prévient le joueur une fois (code du jeu), sans inonder le chat
            -- (joueur déconnecté : refus normal, pas d'avertissement)
            local offline=result==(results.TargetOffline or 12)
            if offline and message.who then gone[message.who]=clock();drop(lane.queue,message.who);drop(lane.urgent,message.who) end
            if not self.warned and not offline then self.warned=true;safe(self.adapter.Problem,result,message.channel) end
        end
        self:Later(.02,function() self:PumpLane(lane) end)
    end
    local ok=pcall(ctl.Enqueue,ctl,'BULK',self.prefix..':'..(message.target or message.channel),queued)
    if not ok then lane.inflight=nil;self.rejected=self.rejected+1 end
end

-- Compteurs de la dernière heure par sorte et module ou canal (/quinte sync stats) : 12 cases de 5 minutes
function Lib.TrafficKey(kind,value)
    if type(value)~='table' then return kind end
    if kind=='X' then return 'X:'..tostring(value.c) end
    if kind=='M' or kind=='U' then return kind..':'..tostring(value.m) end
    if kind=='D' and type(value.p)=='table' then return 'D:'..tostring(value.p.m) end
    if kind=='R' and type(value.q)=='table' then return 'R:'..tostring(value.q.m) end
    return kind
end
function Instance:Count(direction,name,channel,messages,bytes)
    local slot=math.floor(clock()/300)
    local t=self.traffic
    local row=t[direction..'|'..name..'|'..(channel or '')]
    if not row then row={slots={},dir=direction,name=name,channel=channel};t[direction..'|'..name..'|'..(channel or '')]=row end
    local cell=row.slots[slot%12]
    if not cell or cell.slot~=slot then cell={slot=slot,n=0,b=0};row.slots[slot%12]=cell end
    cell.n=cell.n+messages;cell.b=cell.b+bytes
end
--- Rangées { dir = 'queued' (préparé) | 'out' (accepté par le jeu) | 'in' (reçu), name, channel, messages, bytes } de la
--- dernière heure, les plus lourdes d'abord
function Instance:Traffic()
    local now,out=math.floor(clock()/300),{}
    for _,row in pairs(self.traffic) do
        local n,b=0,0
        for _,cell in pairs(row.slots) do if now-cell.slot<12 then n=n+cell.n;b=b+cell.b end end
        if n>0 then out[#out+1]={dir=row.dir,name=row.name,channel=row.channel,messages=n,bytes=b} end
    end
    table.sort(out,function(x,y) if x.messages~=y.messages then return x.messages>y.messages end return x.name<y.name end)
    return out
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Manifestes, résumés et deltas
-- ---------------------------------------------------------------------------------------------------------------------
function Instance:Groups()
    local groups=safe(self.adapter.Groups,self.data)
    return type(groups)=='table' and groups or {}
end
-- Lecture du manifeste d'un module : entrées (texte canonique → entrée), résumé, taille des lots du module
function Instance:Scan(group)
    -- (gardé jusqu'au prochain changement : fusion, changement local, nettoyage ; recalcul de secours toutes les 5 min)
    local cached=self.scans[group]
    if cached and clock()-cached.at<RESCAN then return cached end
    local batches=safe(self.adapter.Manifest,self.data,group)
    local set,n,a,b,size={},0,0,0,1
    for _,batch in ipairs(type(batches)=='table' and batches or {}) do
        if type(batch)=='table' then
            if #batch>size then size=#batch end
            for _,entry in ipairs(batch) do
                local text=canon(entry)
                if not set[text] then
                    set[text]=entry;n=n+1
                    local h1,h2=hash(text);a=(a+h1)%4294967296;b=(b+h2)%4294967296
                end
            end
        end
    end
    local scan={set=set,n=n,summary=n..':'..a..':'..b,size=size,at=clock()}
    self.scans[group]=scan
    return scan
end
function Instance:Summaries()
    local out={}
    for _,group in ipairs(self:Groups()) do out[group]=self:Scan(group).summary end
    return out
end
-- Entrées → lots de la taille habituelle du module (ses contrôles bornent la taille d'un lot reçu)
local function batches(entries,size)
    local out,current={},{}
    for _,entry in ipairs(entries) do
        current[#current+1]=entry
        if #current>=size then out[#out+1]=current;current={} end
    end
    if #current>0 then out[#out+1]=current end
    return out
end
function Instance:SendManifest(group,target)
    local scan=self:Scan(group)
    local entries={}
    for _,entry in pairs(scan.set) do entries[#entries+1]=entry end
    local list=batches(entries,scan.size)
    if #list==0 then list={{}} end
    for index,batch in ipairs(list) do self:Enqueue('M',{m=group,b=batch,s=scan.summary,i=index,n=#list},target) end
end
-- État de référence pour les deltas (ce que les autres ont déjà reçu de nous ou ne peuvent pas apprendre de nous)
function Instance:Rebase(group)
    -- un changement local attend son envoi : il ne doit pas disparaître du delta
    if self.localPending and (self.localAll or self.localGroups[group]) then return end
    self.scans[group]=nil
    self.baseline[group]=self:Scan(group).set
end
-- Diffuse ce qui a changé depuis l'état de référence (changement local, ou apport d'un nouveau venu)
function Instance:Push(group,reference)
    self.scans[group]=nil
    local scan=self:Scan(group)
    local old=reference or self.baseline[group] or {}
    local delta={}
    for text,entry in pairs(scan.set) do if not old[text] then delta[#delta+1]=entry end end
    self.baseline[group]=scan.set
    for _,batch in ipairs(batches(delta,scan.size)) do self:Enqueue('U',{m=group,b=batch}) end
    -- Tout le monde va demander ces données : la réponse partira en une diffusion, sans attendre trois demandes
    if #delta>0 then self.pushedAt[group]=clock() end
    return #delta
end
-- group : celui du module qui a changé (v11) ; sans groupe, tous (anciens appels)
function Instance:NotifyLocal(group)
    if not self.enabled then return end
    if group then self.localGroups[group]=true;self.scans[group]=nil else self.localAll=true;self.scans={} end
    if self.localPending then return end
    self.localPending=true
    -- quelques secondes pour regrouper plusieurs changements faits d'affilée
    self:Later(3,function()
        self.localPending=false
        local all,groups=self.localAll,self.localGroups
        self.localAll,self.localGroups=false,{}
        -- Avant notre bonjour, rien à diffuser : le bonjour porte déjà nos résumés à jour
        if not self.helloSent then return end
        for _,g in ipairs(self:Groups()) do if all or groups[g] then self:Push(g) end end
    end)
end
-- Résumé à la guilde (périodique, /quinte sync now, bouton Synchroniser)
function Instance:Announce()
    if not self.enabled then return end
    if self:Busy(false,true) then self.announcePending=true;self:Wake();return end
    self:RefreshRoster(true)
    self.scans={} -- notre propre résumé est toujours recalculé (une donnée a pu changer sans prévenir)
    self:Enqueue('S',{s=self:Summaries()})
end
-- Ping de guilde : chaque membre qui a l'addon répond en privé (diagnostic /quinte test).
function Instance:Ping(info)
    self.pingAt=clock();self:Enqueue('P',{t=stamp(),i=info},nil,true)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Demandes : regroupées, réparties, sans doublon
-- ---------------------------------------------------------------------------------------------------------------------
-- spread : la donnée vient d'être annoncée à toute la guilde (delta U) ; chacun attend 1 à 6 s avant de la demander, et
-- la diffusion D qui part après la première demande arrive chez les autres avant leur propre demande (v11).
function Instance:Want(request,sender,spread)
    if type(request)~='table' then return end
    local h=fingerprint(request)
    local pending=self.pending[h]
    if pending and clock()-pending.at<RETRY_LIMIT then pending.cands[sender]=true;return end
    local want=self.wants[h]
    if not want then
        if count(self.wants)>=MAX_WANTS then return end
        want={request=request,cands={},at=clock()};self.wants[h]=want
        -- (seulement à partir de 4 connectés : à deux ou trois, il n'y a pas de demandes en double à éviter)
        if spread and Lib.Heard()>=4 then
            local delay=1+math.random()*5
            want.after=clock()+delay
            self:Later(delay+.01,function() self:Dispatch() end)
            want.cands[sender]=true
            return
        end
    end
    want.cands[sender]=true
    -- une seconde pour réunir les membres qui ont la même donnée, puis on choisit le moins chargé
    if not self.dispatchPending then
        self.dispatchPending=true
        self:Later(1,function() self.dispatchPending=false;self:Dispatch() end)
    end
end
-- Membre le moins chargé parmi ceux qui ont annoncé la donnée (ils viennent de nous écrire : ils sont en ligne),
-- sans dépasser PER_SOURCE demandes en cours chez lui ; except : à éviter si un autre est disponible
function Instance:Choose(cands,except)
    local best,bestLoad,fallback
    for sender in pairs(cands) do
        local load=self.load[key(sender)] or 0
        if load<PER_SOURCE then
            if sender==except then fallback=sender
            elseif not best or load<bestLoad or (load==bestLoad and math.random()<.5) then best,bestLoad=sender,load end
        end
    end
    return best or fallback
end
function Instance:Ask(h,request,sender,cands,tries)
    self.requestSerial=self.requestSerial+1
    local id=self.nonce..'-r'..self.requestSerial
    local pending={h=h,id=id,request=request,sender=sender,senderKey=key(sender),cands=cands,at=clock(),received={},count=0,tries=(tries or 0)+1}
    self.pending[h]=pending;self.byId[id]=pending
    self.load[pending.senderKey]=(self.load[pending.senderKey] or 0)+1
    self:Enqueue('R',{id=id,q=request},sender)
end
function Instance:Dispatch()
    local active=count(self.pending) -- compté une fois (et non à chaque demande en attente)
    for h,want in pairs(self.wants) do
        if active>=MAX_PENDING then break end
        if self.pending[h] then self.wants[h]=nil -- déjà demandé à quelqu'un
        elseif want.after and want.after>clock() then -- pas encore son tour (voir Want)
        else
            local sender=self:Choose(want.cands,want.avoid)
            if sender then self.wants[h]=nil;self:Ask(h,want.request,sender,want.cands,want.tries);active=active+1
            elseif clock()-want.at>300 then self.wants[h]=nil end -- tous saturés depuis 5 min : le résumé périodique s'en chargera
        end
    end
    if next(self.wants) and not self.dispatchPending then
        self.dispatchPending=true
        self:Later(5,function() self.dispatchPending=false;self:Dispatch() end)
    end
end
function Instance:Finish(pending)
    self.pending[pending.h]=nil;self.byId[pending.id]=nil
    if not pending.adopted then self.load[pending.senderKey]=math.max(0,(self.load[pending.senderKey] or 1)-1) end
    if type(pending.request)=='table' and pending.request.m then self:Rebase(pending.request.m) end
    if next(self.wants) then self:Dispatch() end -- une place se libère chez ce membre
    if self.settle then self:Later(3,function() self:Settle() end) end
end
-- Réponse à une demande : les demandes identiques arrivées pendant la fenêtre partent en une seule diffusion GUILD
function Instance:Serve(request,sender,id)
    local h=fingerprint(request)
    local serving=self.serving[h]
    if not serving then
        if count(self.serving)>=64 then return end
        -- Donnée que nous venons d'annoncer à toute la guilde : diffusion directe, après une seconde de regroupement
        local pushed=type(request)=='table' and type(request.m)=='string' and self.pushedAt[request.m]
        serving={request=request,to={},n=0,eager=pushed and clock()-pushed<20};self.serving[h]=serving
        self:Later(serving.eager and 1 or GATHER,function()
            self.serving[h]=nil
            local parts=safe(self.adapter.Export,self.data,request) or {}
            if #parts==0 or #parts>MAX_PARTS then return end
            if serving.n>=BROADCAST_FROM or serving.eager then
                for index,part in ipairs(parts) do self:Enqueue('D',{h=h,p=part,i=index,n=#parts}) end
            else
                for target,requestId in pairs(serving.to) do
                    for index,part in ipairs(parts) do self:Enqueue('D',{id=requestId,p=part,i=index,n=#parts},target) end
                end
            end
        end)
    end
    if not serving.to[sender] then serving.n=serving.n+1 end
    serving.to[sender]=id
end
-- Manifeste demandé : même regroupement (diffusion GUILD à partir de 3 demandeurs)
function Instance:ServeManifest(group,sender)
    local serving=self.manifests[group]
    if not serving then
        serving={to={},n=0};self.manifests[group]=serving
        self:Later(GATHER,function()
            self.manifests[group]=nil
            if serving.n>=BROADCAST_FROM then self:SendManifest(group)
            else for target in pairs(serving.to) do self:SendManifest(group,target) end end
        end)
    end
    if not serving.to[sender] then serving.n=serving.n+1;serving.to[sender]=true end
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Nouveau venu : bonjour, réponses de deux membres au plus, puis diffusion de ce qu'il apporte
-- ---------------------------------------------------------------------------------------------------------------------
function Instance:Different(summaries)
    local groups={}
    if type(summaries)~='table' then return groups end
    for _,group in ipairs(self:Groups()) do
        if summaries[group]~=self:Scan(group).summary then groups[#groups+1]=group end
    end
    return groups
end
function Instance:AnswerHello(sender,groups)
    local who=key(sender)
    self.answers[who]=self.answers[who] or 0
    if self.answering[who] then return end
    self.answering[who]=true
    -- 1 à 5 s, sauf si deux membres ont déjà répondu (leurs manifestes suffisent : les données sont recopiées chez tous).
    -- Un membre encore en train de se mettre à jour ne répond qu'en secours (6 à 12 s) : son manifeste serait incomplet.
    local syncing=self.settle or next(self.pending) or next(self.wants)
    self:Later(syncing and 6+math.random()*6 or 1+math.random()*4,function()
        self.answering[who]=nil
        if (self.answers[who] or 0)>=2 then return end
        self:Enqueue('A',{to=sender},nil,true)
        for _,group in ipairs(groups) do self:SendManifest(group,sender) end
    end)
end
-- Après les demandes faites aux membres qui ont répondu : ce que nous avons et qu'ils n'avaient pas part en delta
function Instance:Settle()
    -- (aucune réponse encore : on attend ; sans réponse en 45 s, Hello abandonne de lui-même)
    if not self.settle or not next(self.settle.references) or next(self.pending) or next(self.wants) then return end
    if clock()-self.settle.at<4 then self:Later(3,function() self:Settle() end);return end
    local references=self.settle.references;self.settle=nil
    for group,reference in pairs(references) do self:Push(group,reference) end
    -- Second bonjour 20 s plus tard : s'il reste une différence (un membre qui a répondu n'était pas à jour), on la
    -- comble tout de suite au lieu d'attendre le résumé périodique ; sinon personne ne répond.
    if (self.helloRound or 1)<2 then
        self.helloRound=2
        self:Later(20,function() self:Hello() end)
    end
end
-- Messages perdus (long combat, raid chargé) : on redemande tout de suite au lieu d'attendre le rattrapage d'une heure
function Instance:Recover()
    if not self.helloSent or clock()-(self.recoveredAt or -1e9)<600 then return end
    self.recoveredAt=clock();self.exchanged={};self.known={}
    self:Hello()
end
function Instance:Hello()
    self.settle={at=clock(),references={}};self.helloSent=true
    self.scans={} -- résumés recalculés : le bonjour doit dire exactement ce que nous avons
    self:Enqueue('H',{s=self:Summaries()},nil,true)
    self:Later(45,function() if self.settle and not next(self.settle.references) then self.settle=nil end end)
end
function Instance:Start()
    if self.started then return end;self.started=true;self.startedAt=clock()
    safe((C_GuildInfo or {}).GuildRoster or GuildRoster)
    self:RefreshRoster()
    self:Later(ROSTER_WAIT+1,function() self:Resume() end)
    -- Bonjour avec nos résumés après quelques secondes (liste de guilde, données des modules relevées à la connexion)
    self:Later(math.random(5,10),function()
        for _,group in ipairs(self:Groups()) do self.baseline[group]=self:Scan(group).set end
        self:Hello()
    end)
    -- Résumé sauté (trois fois de suite au plus) si deux membres viennent d'annoncer exactement le même
    local function periodic()
        if (self.sameHeard or 0)>=2 and (self.skipped or 0)<3 then self.skipped=(self.skipped or 0)+1
        else self.skipped=0;self:Announce() end
        self.sameHeard=0
        self:Later(PERIOD+math.random(0,120),periodic)
    end
    self:Later(PERIOD+math.random(0,120),periodic)
    local function sweep()
        local now=clock()
        for id,b in pairs(self.buffers) do if now-b.at>60 then self.buffers[id]=nil end end
        -- demande sans progrès depuis 60 s : on la remet en attente pour un autre membre (3 essais), sinon on l'oublie
        for h,pending in pairs(self.pending) do
            if now-pending.at>ASK_TIMEOUT then
                self.pending[h]=nil;self.byId[pending.id]=nil
                self.load[pending.senderKey]=math.max(0,(self.load[pending.senderKey] or 1)-1)
                if pending.tries<ASK_TRIES and not self.wants[h] then
                    self.wants[h]={request=pending.request,cands=pending.cands,at=now,tries=pending.tries,avoid=pending.sender}
                end
            end
        end
        if next(self.wants) then self:Dispatch() end
        if self.settle then self:Settle() end
        -- rattrapage complet avec un même membre une fois par heure (les changements arrivent par les deltas)
        for who,at in pairs(self.exchanged) do if now-at>REPULL then self.exchanged[who]=nil end end
        for rateKey,rate in pairs(self.rates) do if now-rate.at>60 then self.rates[rateKey]=nil end end -- compteurs échus
        for heardKey,at in pairs(self.heardManifest) do if now-at>60 then self.heardManifest[heardKey]=nil end end
        if self.rosterKnown and now-(self.cleanedAt or -1e9)>=CLEAN_EVERY then self:Clean() end
        self:Resume();self:Later(30,sweep)
    end
    self:Later(30,sweep)
end

-- ---------------------------------------------------------------------------------------------------------------------
-- Réception
-- ---------------------------------------------------------------------------------------------------------------------
function Instance:Allow(sender,kind,limit)
    local rateKey=key(sender)..':'..kind
    local rate=self.rates[rateKey]
    if not rate or clock()-rate.at>60 then rate={at=clock(),n=0};self.rates[rateKey]=rate end
    rate.n=rate.n+1
    return rate.n<=limit
end
-- Lot de manifeste (ou delta) reçu : ce qui nous manque devient une demande
function Instance:Consider(wrapper,sender,spread)
    local requests=safe(self.adapter.Need,self.data,wrapper,sender) or {}
    for _,request in ipairs(requests) do self:Want(request,sender,spread) end
end
function Instance:Dispatch2(envelope,sender,channel)
    if type(envelope)~='table' or envelope.v~=3 or type(envelope.d)~='table' then return end
    local kind,data=envelope.k,envelope.d
    if GROUP_CHANNELS[channel] and kind~='X' then return end -- le canal du groupe ne porte que du temps réel
    local guild=channel=='GUILD'
    if kind=='H' and guild then
        -- Nouveau venu : réponse seulement si nos données diffèrent des siennes
        self.answers[key(sender)]=0
        local groups=self:Different(data.s)
        if #groups>0 then self:AnswerHello(sender,groups) end
    elseif kind=='A' and guild and type(data.to)=='string' then
        local who=key(data.to);self.answers[who]=(self.answers[who] or 0)+1
    elseif kind=='S' and guild then
        -- Résumé périodique : on ne demande le manifeste que pour un état pas encore comparé
        if type(data.s)~='table' then return end
        local wanted,same={},true
        for _,group in ipairs(self:Groups()) do
            local theirs=data.s[group]
            if theirs~=self:Scan(group).summary then same=false end
            if type(theirs)=='string' and theirs~=self:Scan(group).summary and self.known[key(sender)..'|'..group]~=theirs then wanted[#wanted+1]=group end
        end
        if same then self.sameHeard=(self.sameHeard or 0)+1 end
        local who=key(sender)
        if #wanted>0 and not self.exchanged[who] then
            self.exchanged[who]=clock()
            -- (v11) tôt et en tête de file, pour arriver dans la même fenêtre de 2 s que les demandes des autres ; groupe
            -- abandonné si sa diffusion a déjà commencé (sous la charge, la demande arrivait trop tard et l'expéditeur
            -- répondait en privé à chacun)
            self:Later(.2+math.random()*1.3,function()
                local still={}
                for _,group in ipairs(wanted) do
                    local heard=self.heardManifest[who..'|'..group]
                    if not heard or clock()-heard>15 then still[#still+1]=group end
                end
                if #still>0 then self:Enqueue('W',{g=still},sender,true) end
            end)
        end
    elseif kind=='W' and not guild then
        if type(data.g)~='table' or not self:Allow(sender,'W',20) then return end
        local valid={};for _,group in ipairs(self:Groups()) do valid[group]=true end
        for i,group in ipairs(data.g) do if i<=16 and valid[group] then self:ServeManifest(group,sender) end end
    elseif (kind=='M' or kind=='U') and type(data.m)=='string' and type(data.b)=='table' then
        if not self:Allow(sender,kind,600) then return end
        local wrapper={m=data.m,b=data.b}
        if kind=='M' then
            -- Manifeste complet : sert de référence pour le delta du nouveau venu, puis état comparé
            if self.settle and not guild then
                local reference=self.settle.references[data.m] or {}
                for _,entry in ipairs(data.b) do reference[canon(entry)]=true end
                self.settle.references[data.m]=reference;self.settle.at=clock()
                self:Later(5,function() self:Settle() end)
            end
            if data.i==data.n and type(data.s)=='string' then self.known[key(sender)..'|'..data.m]=data.s end
            if guild then self.heardManifest[key(sender)..'|'..data.m]=clock() end
        end
        self:Consider(wrapper,sender,kind=='U' and guild)
    elseif kind=='R' and not guild then
        if type(data.id)~='string' or #data.id>100 or type(data.q)~='table' or not self:Allow(sender,'R',64) then return end
        self:Serve(data.q,sender,data.id)
    elseif kind=='D' then
        local pending
        if guild then
            pending=type(data.h)=='string' and self.pending[data.h]
            if pending and pending.senderKey~=key(sender) and not pending.cands[sender] then pending=nil end
            -- Diffusion d'une donnée que nous allions demander (v11) : on la prend, sans envoyer notre demande
            local want=not pending and type(data.h)=='string' and self.wants[data.h]
            if want and want.cands[sender] then
                self.wants[data.h]=nil
                pending={h=data.h,id='',request=want.request,sender=sender,senderKey=key(sender),cands=want.cands,at=clock(),
                    received={},count=0,tries=1,adopted=true}
                self.pending[data.h]=pending
            end
        else
            pending=type(data.id)=='string' and self.byId[data.id]
            if pending and pending.senderKey~=key(sender) then pending=nil end
        end
        if not pending then return end
        if type(data.i)~='number' or type(data.n)~='number' or data.i%1~=0 or data.n%1~=0
            or data.i<1 or data.i>data.n or data.n>MAX_PARTS then return end
        if pending.total and pending.total~=data.n then return end
        pending.total=data.n
        if pending.received[data.i] then return end
        pending.received[data.i]=true;pending.count=pending.count+1;pending.at=clock()
        if safe(self.adapter.Merge,self.data,data.p,sender,stamp(),pending.request) then
            safe(self.adapter.Changed,false)
            if type(pending.request)=='table' and type(pending.request.m)=='string' then self.scans[pending.request.m]=nil end
        end
        if pending.count==data.n then self:Finish(pending) end
    elseif kind=='P' and guild then
        local who=key(sender);local last=self.pongs[who]
        if last and clock()-last<10 then return end
        self.pongs[who]=clock()
        self:Enqueue('O',{t=data.t,i=safe(self.adapter.Info)},sender,true)
    elseif kind=='O' and not guild then
        if self.pingAt and clock()-self.pingAt<30 then safe(self.adapter.Pong,sender,data.i) end
    elseif kind=='X' and type(data.c)=='string' then
        local handler=self.channels[data.c]
        if handler then safe(handler,data.d,sender,channel) end
    end
end
-- realtimeOnly : en combat ou en raid chargé, seul un message temps réel ('X') est traité ; renvoie false pour un autre (gardé pour après)
function Instance:Payload(encoded,sender,channel,realtimeOnly,parts)
    local compressed=safe(Deflate.DecodeForWoWAddonChannel,Deflate,encoded)
    if not compressed or #compressed>MAX_ENCODED or not Guard:Size(compressed,MAX_RAW) then self.rejected=self.rejected+1;return true end
    local raw=safe(Deflate.DecompressDeflate,Deflate,compressed)
    if not raw or #raw>MAX_RAW then self.rejected=self.rejected+1;return true end
    local ok,success,envelope=pcall(Serializer.Deserialize,Serializer,raw)
    if not ok or not success then self.rejected=self.rejected+1;return true end
    if realtimeOnly and (type(envelope)~='table' or envelope.k~='X') then return false end
    if type(envelope)=='table' then self:Count('in',Lib.TrafficKey(envelope.k,envelope.d),channel,parts or 1,#encoded) end
    -- Forever : expéditeur remis sous la forme de la liste de guilde (« Prénom-Nom » → « Prénom Nom ») pour les modules
    if regional() then sender=Lib.DisplayName(sender) end
    self:Dispatch2(envelope,sender,channel)
    return true
end
-- Ancien préfixe (QUINTE2, protocole 2) : jamais traité, seulement noté pour la liste des addons pas à jour. La version
-- est lue dans l'annonce Versions quand elle tient en un message (sinon nil).
-- (revue T137) Appelé après les mêmes contrôles qu'une réception (Receive) ; la taille décompressée est bornée par la
-- garde avant toute décompression.
function Instance:HeardLegacy(text,channel,sender)
    local who=key(sender)
    if not self.legacyAt then self.legacyAt={} end
    if self.legacyAt[who] and clock()-self.legacyAt[who]<30 then return end
    local version
    local chunk=text:match('^2:[%w%-]+:1:1:(.*)$')
    if chunk then
        local compressed=safe(Deflate.DecodeForWoWAddonChannel,Deflate,chunk)
        local raw=compressed and #compressed<=512 and Guard:Size(compressed,2048) and safe(Deflate.DecompressDeflate,Deflate,compressed)
        local ok,success,envelope=false
        if raw and #raw<=2048 then ok,success,envelope=pcall(Serializer.Deserialize,Serializer,raw) end
        local d=ok and success and type(envelope)=='table' and envelope.k=='X' and type(envelope.d)=='table' and envelope.d
        if d and d.c=='qver' and type(d.d)=='table' and type(d.d.v)=='string' and #d.d.v<=16 then version=d.d.v end
    end
    if not version and self.legacyAt[who] then return end -- rien de neuf à noter
    self.legacyAt[who]=clock()
    if regional() then sender=Lib.DisplayName(sender) end
    safe(self.adapter.Legacy,sender,version)
end
function Instance:Receive(prefix,text,channel,sender)
    if not self.enabled then return end
    local legacy=self.legacy and prefix==self.legacy
    if not legacy and prefix~=self.prefix then return end
    if channel~='GUILD' and channel~='WHISPER' and (legacy or not GROUP_CHANNELS[channel]) then return end
    if type(text)~='string' or #text>255 or type(sender)~='string' or #sender>100 then return end
    if self:IsSelf(sender) then return end
    -- Ancien protocole : seulement noté, après les contrôles de guilde et d'expéditeur d'une réception ordinaire
    if legacy then
        if self.adapter.Blocked and safe(self.adapter.Blocked) then return end
        if channel=='WHISPER' and (not self.rosterKnown or not self:Member(sender)) then self.stats.strangers=self.stats.strangers+1;return end
        return self:HeardLegacy(text,channel,sender)
    end
    -- Canal du groupe : n'importe quel joueur du groupe peut y écrire, il doit être de la guilde
    if GROUP_CHANNELS[channel] and not (self.rosterKnown and self:Member(sender)) then self.stats.strangers=self.stats.strangers+1;return end
    -- Autre guilde que celle de l'addon (conteneur) : rien n'est lu
    if self.adapter.Blocked and safe(self.adapter.Blocked)=='refuse' then return end
    -- Le canal GUILD n'arrive que des membres (le serveur s'en charge) ; un chuchotement doit venir d'un membre.
    if channel=='WHISPER' and self.rosterKnown and not self:Member(sender) then self.stats.strangers=self.stats.strangers+1;return end
    Lib.MarkAlive(sender)
    local id,part,total,chunk=text:match('^3:(%w+):(%d+):(%d+):(.*)$')
    if not id or #id>24 or #part>4 or #total>4 or #chunk>CHUNK then self.rejected=self.rejected+1;return end
    part,total=tonumber(part),tonumber(total)
    if part<1 or total<1 or part>total or total>320 then return end
    local bufferKey=key(sender)..':'..channel..':'..id
    local buffer=self.buffers[bufferKey]
    if not buffer then
        if count(self.buffers)>=24 then return end
        buffer={parts={},count=0,total=total,size=0,at=clock()};self.buffers[bufferKey]=buffer
        local current=buffer
        self:Later(60,function() if self.buffers[bufferKey]==current then self.buffers[bufferKey]=nil end end)
    end
    if clock()-buffer.at>60 or buffer.total~=total then self.buffers[bufferKey]=nil;return end
    if not buffer.parts[part] then buffer.parts[part]=chunk;buffer.count=buffer.count+1;buffer.size=buffer.size+#chunk end
    if buffer.size>MAX_ENCODED then self.buffers[bufferKey]=nil;return end
    if buffer.count==total then
        self.buffers[bufferKey]=nil
        local encoded=table.concat(buffer.parts)
        self.stats.received=self.stats.received+1;self.stats.lastFrom=sender
        if not self.rosterKnown then self:RefreshRoster() end
        -- Sans liste de guilde, les modules ne peuvent pas vérifier les membres : on garde le message pour plus tard.
        -- En raid chargé, seuls les gros messages de synchro (plusieurs parties) attendent ; un message court passe tout de suite.
        local busy,reason=self:Busy(false,true)
        if (busy and (reason~='raid chargé' or total>1)) or self:WaitRoster() then
            -- En combat ou en raid chargé, un message temps réel (SOS, layer, séance de butin) est livré tout de suite, même en
            -- plusieurs parties ; la synchro attend. (T335 : sous 30 images/s, il attendait que le jeu redevienne fluide.)
            if (reason=='combat' or reason=='raid chargé') and not self:WaitRoster() and self:Payload(encoded,sender,channel,true,total) then return end
            -- (v11 : 256 messages ou 128 Kio ; au-delà, perte notée et rattrapage dès la reprise)
            if #self.deferredInput<DEFER_MAX and (self.deferredBytes or 0)+#encoded<=DEFER_BYTES then
                self.deferredInput[#self.deferredInput+1]={encoded=encoded,sender=sender,channel=channel,at=clock(),parts=total}
                self.deferredBytes=(self.deferredBytes or 0)+#encoded
            else self.lost=true;self.stats.lost=(self.stats.lost or 0)+1 end
        else self:Payload(encoded,sender,channel,false,total) end
    end
end
function Instance:Resume()
    -- (le débit d'envoi en raid ne retient ni les messages reçus ni l'annonce : seulement l'envoi, dans PumpLane)
    if self:Busy(false,true) then
        -- Toujours occupé (combat, raid chargé) : on revérifie dans 1 s tant qu'il reste quelque chose à envoyer.
        -- Les messages temps réel passent quand même si seul le raid chargé retient la synchro.
        self:Pump()
        if self:Queued()>0 or self.announcePending then self:Wake() end
        return
    end
    if self.announcePending then self.announcePending=false;self:Announce() end
    local deferred=self.deferredInput;self.deferredInput={}
    if self:WaitRoster() then self.deferredInput=deferred;self:Pump();return end
    self.deferredBytes=0
    for _,entry in ipairs(deferred) do
        -- (liste toujours inconnue : même règle qu'à la réception directe, on accepte)
        if clock()-entry.at>DEFER_AGE then self.lost=true
        elseif entry.channel=='GUILD' or not self.rosterKnown or self:Member(entry.sender) then
            self:Payload(entry.encoded,entry.sender,entry.channel,false,entry.parts)
        end
    end
    if self.lost then self.lost=false;self:Recover() end
    self:Pump()
end
-- Message temps réel d'un module (ex. Ride) : priorité sur la synchro, livré au gestionnaire Listen(channel).
-- target : nom (chuchotement), '@group' (raid ou groupe, seulement des membres de la guilde l'écoutent) ou nil (guilde)
function Instance:Message(channel,data,target)
    if type(channel)~='string' or #channel>24 then return end
    self:Enqueue('X',{c=channel,d=data},target,true)
end
function Instance:Listen(channel,handler) self.channels[channel]=handler end
function Instance:Status()
    local busy,reason=self:Busy(false,true) -- état du raid ou du combat, pas l'attente entre deux messages de fond
    return {enabled=self.enabled,queued=self:Queued(),buffers=count(self.buffers),
        deferred=busy and reason or 'non',rejected=self.rejected,roster=count(self.roster),rosterKnown=self.rosterKnown,
        waiting=#self.deferredInput,sent=self.stats.sent,failed=self.stats.failed,lastResult=self.stats.lastResult,
        received=self.stats.received,lastFrom=self.stats.lastFrom,strangers=self.stats.strangers,prefix=self.prefixResult,
        retries=self.stats.retries,offline=self.stats.offline,pending=count(self.pending),wants=count(self.wants),messages=self.stats.messages,
        lost=self.stats.lost or 0,full=self.stats.full or 0,
        ctl=ChatThrottleLib and ChatThrottleLib.version,regional=regional(),player=Lib.PlayerName()}
end
function Lib:Register(prefix,data,adapter)
    assert(type(prefix)=='string' and #prefix>0 and #prefix<=16 and type(data)=='table' and type(adapter)=='table')
    self.instances=self.instances or {}
    if self.instances[prefix] then return self.instances[prefix] end
    local object=setmetatable({prefix=prefix,data=data,adapter=adapter,enabled=true,channels={},buffers={},roster={},rates={},
        lanes={G={queue={},urgent={}},W={queue={},urgent={}}},
        scans={},baseline={},known={},exchanged={},wants={},pending={},byId={},load={},serving={},manifests={},answers={},answering={},
        pongs={},stats={sent=0,failed=0,retries=0,offline=0,received=0,strangers=0,messages={}},createdAt=clock(),
        localGroups={},pushedAt={},heardManifest={},traffic={},legacy=adapter.LegacyPrefix,
        -- identifiant court (v11) : 4 caractères tirés au hasard à chaque chargement + numéro en base 36
        deferredInput={},serial=0,requestSerial=0,rejected=0,epoch=1,nonce=base36(math.random(46656,1679615))},Instance)
    self.instances[prefix]=object
    watchSystem()
    object.prefixResult=safe(C_ChatInfo.RegisterAddonMessagePrefix,prefix)
    if object.legacy then safe(C_ChatInfo.RegisterAddonMessagePrefix,object.legacy) end
    local frame=CreateFrame('Frame');object.frame=frame
    for _,event in ipairs({'CHAT_MSG_ADDON','PLAYER_REGEN_ENABLED','GUILD_ROSTER_UPDATE','GROUP_ROSTER_UPDATE','PLAYER_ENTERING_WORLD'}) do safe(frame.RegisterEvent,frame,event) end
    frame:SetScript('OnEvent',function(_,event,...)
        if event=='CHAT_MSG_ADDON' then safe(object.Receive,object,...)
        elseif event=='GUILD_ROSTER_UPDATE' then safe(object.RefreshRosterSoon,object)
        else safe(object.Resume,object) end
    end)
    return object
end
