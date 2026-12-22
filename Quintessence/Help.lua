local _, Core = ...
--[[
  Help.lua : onglet « Aide », pour tous : ce que fait chaque partie de l'addon et comment s'en servir, en langage simple.
  Un sujet n'apparaît que si son module est installé (et visible pour le joueur).
]]
local H = {}
Core.Help = H
local S = Core.Style
local W, HEIGHT = 1078, 658 -- toute la zone de contenu (1.39.0), textes de la même taille
local ROWS = math.floor((HEIGHT - 4) / 33)

H.TOPICS = {
    { id = 'tour', title = 'Visite guidée', tour = true, text = 'Un tour d\'horizon de la fenêtre en une minute : chaque partie est entourée et expliquée, et chaque onglet installé s\'ouvre à son tour.\n\nClique sur « Recommencer la visite » en haut à droite (toujours là dans l\'Aide), ou tape /quinte visite. Tu peux l\'arrêter à tout moment.' },
    { id = 'start', title = 'Bien démarrer', text = 'Quintessence réunit les outils de la guilde dans une seule fenêtre. Tape /quinte ou clique sur le bouton près de la mini-carte, puis choisis un onglet à gauche. La taille de la fenêtre se règle sur l\'accueil (carte Interface, de 50 à 200 %) ou par /quinte taille 120.\n\nLe bouton Chemin, à côté de Carte pour les quêtes de donjon, les entrées, les feux de camp, les SOS et la Vendetta, calcule un itinéraire praticable et le montre sur la carte et la mini-carte avec le moteur intégré à Quintessence. En combat, la demande attend la fin du combat. Réglages > Voyages permet de choisir le démarrage manuel ou automatique sur un marqueur et chaque élément affiché (carte, minicarte, flèche, boussole, étapes, transports et sons), ou de tout désactiver. Par défaut, seuls les traits sont visibles et Chemin lance le trajet. /quinte chemin stop arrête le guidage.\n\nTout se partage seul avec les membres connectés qui ont l\'addon : tu n\'as rien à envoyer. Plus il y a de membres connectés, plus les listes sont complètes.\n\nLes addons ne marchent que dans la guilde Quintessence.\n\nToutes les 5 minutes, l\'addon lit aussi la liste de guilde (niveau et zone des membres connectés) pour les statistiques de pex du site.' },
    { id = 'craft', module = 'craft', title = 'Craft', text = 'Trouve qui peut fabriquer un objet dans la guilde.\n\n1. Ouvre chaque métier une fois en jeu : tes recettes sont alors enregistrées et partagées.\n2. Dans l\'onglet Craft, clique sur un métier à gauche, puis choisis une catégorie dans la liste déroulante, ou tape un nom dans la recherche.\n3. Clique sur une recette pour voir ses composants et les artisans, en ligne d\'abord.\n\nDans le chat : /qcraft suivi d\'un mot.' },
    { id = 'caract', module = 'caract', title = 'Fiches', text = 'La fiche de chaque personnage de la guilde : équipement, caractéristiques, talents, accès aux raids et métiers.\n\nTa fiche se met à jour toute seule. Elle est partagée à partir du niveau 10 : les personnages plus bas n\'apparaissent pas.\n\nLe bouton en haut à droite passe de la vue fiche à la vue liste. Une fiche non mise à jour depuis un mois disparaît, sauf au niveau 60.\n\nL\'addon note aussi la date et la zone de tes passages de niveau et le temps passé par zone, pour de futures statistiques de pex de la guilde.' },
    { id = 'bis', module = 'bis', title = 'BiS & donjons', text = 'Note les objets que tu vises, pour savoir quels donjons servent à qui.\n\nMa liste : une ligne par emplacement.\nButin donjon (/qbis butin) et Butin raid (/qbis raids) : clique sur la carte d\'une instance. Clic gauche sur un objet pour l\'ajouter à ta liste, clic droit pour l\'enlever.\nBesoins par donjon : les donjons classés selon le nombre de membres qui y cherchent quelque chose.\n\nSi tu ramasses un objet absent de la table d\'un boss, il y est ajouté et partagé à la guilde.' },
    { id = 'group', module = 'group', title = 'Donjons & Quêtes', text = 'Pour monter tes groupes et ne rater aucune quête.\n\nDonjons : choisis un donjon à gauche, puis « S\'inscrire » pour dire que tu cherches un groupe. Les inscrits s\'affichent à droite, avec un bouton pour les inviter.\nAfficher l\'entrée : place un repère sur la carte. Plan : carte intérieure du donjon, étages et icônes de boss ; un clic ouvre le butin. Les positions Classic sont indicatives sur Forever.\nQuêtes : la liste de celles du donjon, affichée d\'abord (niveau de la quête entre crochets, niveau requis dans l\'infobulle). Le bouton Carte place un repère sur le donneur, et « Lieux des quêtes » les écrit toutes dans le chat. Le bouton Butins montre les objets convoités.\nOfficiers : « Vider les inscriptions » retire celles du donjon affiché chez toute la guilde (Maj-clic : tous les donjons).\n\nL\'onglet Quêtes partagées montre qui a les mêmes quêtes que toi.' },
    { id = 'map', module = 'map', title = 'SOS et PvP', text = 'SOS : attaqué par un joueur ennemi ? Tape /qsos ou clique sur le bouton SOS. La guilde reçoit ta position et peut venir t\'aider. /qmap safe lève ton alerte.\n\nJournal PvP : tes coups fatals, tes morts face à des joueurs et tes champs de bataille sont notés tout seuls, envoyés aux officiers en ligne et visibles sur le site (page PvP, membres).' },
    { id = 'event', module = 'event', title = 'Événements', text = 'Le calendrier des raids et événements de la guilde. Clique sur un événement pour voir les inscrits, ton inscription et ton roster.\n\nPour t\'inscrire : les boutons de l\'annonce sur Discord, ou le site de la guilde (pas dans le jeu).\nRaid Leaders : la vue Composer et la création dans le calendrier du jeu sont réservées aux membres qui ont « RL » dans leur note d\'officier.' },
    { id = 'raid', module = 'raid', title = 'Raid', text = 'Pour les raids : vérification des buffs et consommables, composition du groupe, appel et butin.' },
    { id = 'loot', module = 'loot', title = 'Quinteloot', text = 'Le conseil de butin : la guilde décide ensemble à qui va chaque objet.\n\nEn raid, une fenêtre s\'ouvre quand un objet est proposé : choisis ta réponse, ajoute une note si tu veux. Le conseil voit les réponses, vote, puis le maître du butin attribue.\n\nQui siège au conseil se règle dans la page Conseil de Quinteloot, par grade ou par joueur. Chaque joueur du raid doit avoir l\'addon pour voir la fenêtre ; sinon il répond par chuchotement au maître du butin.\n\n/qloot ouvre la fenêtre, /qloot test essaie une séance sans rien distribuer.' },
    { id = 'layer', module = 'layer', title = 'Layers', text = 'Montre sur quel layer sont les membres et permet d\'en changer en un clic, avec le suivi des world buffs.' },
    { id = 'ride', module = 'ride', title = 'Ride the Bus', text = 'Le jeu de cartes de la guilde, de 2 à 8 joueurs connectés qui ont l\'addon.\n\n1. Clique des membres à gauche puis « Inviter la sélection » : ils acceptent dans leur fenêtre. L\'hôte lance la partie. « Démo locale » se joue seul contre deux joueurs automatiques.\n2. Quatre manches, chacun son tour : rouge ou noire, plus haute ou plus basse, dedans ou dehors, la famille. Bonne réponse : tu donnes 1 gorgée (5 pour la famille) avec le bouton Donner à côté d\'un joueur ; erreur : tu bois 1 gorgée.\n3. La pyramide : quand une carte de même valeur que l\'une des tiennes est retournée, ta carte brille ; clique-la pour la poser et donner 1 à 5 gorgées.\n4. Le bus : celui qui garde le plus de cartes refait les quatre questions jusqu\'à quatre bonnes réponses de suite.\n\nLe bouton Règles de l\'onglet donne le détail. Personne n\'est obligé de boire : les gorgées peuvent rester des points.' },
    { id = 'recrut', module = 'recrut', title = 'Recrutement', text = 'Aide à trouver des joueurs sans guilde et à préparer les messages. Chaque envoi demande un clic.' },
    { id = 'noire', module = 'noire', title = 'Listes de joueurs', text = 'Clic droit sur le portrait Alliance, puis Signaler à Quintessence : une petite fenêtre demande seulement ton commentaire et le bouton Envoyer. Pour un ajout manuel, ouvre la liste et clique Signaler un joueur. La revue des signalements est réservée aux officiers. Seul un officier peut valider son inscription sur la liste commune. Les demandes en attente restent privées entre leur auteur et les officiers. Une alerte apparaît en groupe ou raid pour les joueurs validés. Liste blanche : recommande une personne avec sa classe, sa spécialisation déclarée, une note de 1 à 5 étoiles et un commentaire. Un officier valide avant publication ; un avis modifiable par personnage auteur et une moyenne des avis validés. Les deux listes gardent la même navigation. Clic droit portrait : Signaler ouvre un commentaire ; Recommander ouvre les étoiles et le commentaire dans une petite fenêtre. Ajout manuel par les deux boutons fixes. Le module quinte-ban est nécessaire ; /qban ouvre sa fenêtre.' },
    { id = 'officers', module = 'annonces', title = 'Officiers', text = 'Réservé aux deux rangs les plus hauts de la guilde.\n\nAnnonces : messages automatiques en guilde.\nJoueurs : notes et vitesse de leveling. Le relevé a lieu toutes les 5 minutes chez chaque membre qui a l\'addon, et tous les relevés sont réunis.\nJournal : le journal de guilde du jeu (qui a invité qui, arrivées, départs d\'eux-mêmes, renvois et par qui, promotions et rétrogradations), lu chez les officiers et partagé entre eux (/quinte journal).\nChat : le canal officier du jeu.\nVersions : qui doit mettre à jour ses addons.\nPack complet : le lien de téléchargement.' },
    { id = 'update', title = 'Mises à jour', text = 'Quand une nouvelle version existe, un message te prévient dans le chat.\n\n1. Ferme le jeu.\n2. Télécharge le pack sur quintessence-community.fr, page Addons.\n3. Dézippe-le dans le dossier Interface/AddOns de WoW Forever, en remplaçant les anciens dossiers.\n\nUn souci ? Demande à un officier.' },
}
--- Sujets à montrer à ce joueur.
function H.Topics()
    local out = {}
    for _, topic in ipairs(H.TOPICS) do
        local m = topic.module and Core.modules[topic.module]
        if not topic.module or (m and (not m.visible or m.visible())) then out[#out + 1] = topic end
    end
    return out
end

local panel
local selected = 'start'
local function render()
    local topics = H.Topics()
    local current = topics[1]
    for _, topic in ipairs(topics) do if topic.id == selected then current = topic end end
    selected = current.id
    for i, row in ipairs(panel.rows) do
        local topic = topics[i]
        if topic then
            row.topic = topic.id
            row.label:SetText(topic.title)
            row:SetSelected(topic.id == selected)
            row:Show()
        else row.topic = nil; row:Hide() end
    end
    panel.title:SetText(current.title)
    panel.text:SetText(current.text)
    S.Call(panel.tourButton, 'SetShown', Core.Tour ~= nil) -- toujours visible dans l'Aide (T215)
end
function H.Refresh()
    if panel and panel:IsVisible() then Core.Run('aide', render) end
end
function H.TourButton() return panel and panel.tourButton end
function H.Select(id)
    selected = id
    H.Refresh()
end
local function create(parent)
    panel = CreateFrame('Frame', nil, parent); panel:SetAllPoints(parent)
    local box = S.Box(panel, S.colors.panel, S.colors.line); box:SetPoint('TOPLEFT', 0, 0); box:SetSize(260, HEIGHT)
    panel.rows = {}
    for i = 1, #H.TOPICS do
        local row = S.Row(box, 258, 32); row:SetPoint('TOPLEFT', 1, -2 - (i - 1) * 33)
        row.label = S.Text(row, 12); row.label:SetPoint('LEFT', 12, 0); row.label:SetWidth(238)
        row:SetScript('OnClick', function(self) if self.topic then H.Select(self.topic) end end)
        panel.rows[i] = row
    end
    local right = S.Box(panel, S.colors.panel, S.colors.line); right:SetPoint('TOPLEFT', 272, 0); right:SetSize(W - 272, HEIGHT)
    panel.title = S.Text(right, 16); panel.title:SetPoint('TOPLEFT', 20, -18)
    panel.text = S.Text(right, 13, S.colors.text); panel.text:SetPoint('TOPLEFT', 20, -50); panel.text:SetWidth(W - 312); panel.text:SetWordWrap(true)
    if panel.text.SetSpacing then panel.text:SetSpacing(3) end
    panel.tourButton = S.Button(right, 'Recommencer la visite', 200, 28, 'primary'); panel.tourButton:SetPoint('TOPRIGHT', -20, -12)
    panel.tourButton:SetScript('OnClick', function() if Core.Tour then Core.Run('visite guidée', Core.Tour.Start) end end)
    panel.tourButton:Hide()
    panel:SetScript('OnShow', function() Core.Run('aide', render) end)
    panel:Hide()
    return panel
end
Core:RegisterModule({
    id = 'aide', title = 'Aide', order = 950, icon = 'Interface\\Icons\\INV_Misc_QuestionMark', version = Core.version, width = W, height = HEIGHT,
    create = function(parent) return create(parent) end,
    refresh = function() H.Refresh() end,
    summary = function() return 'Comment fonctionne chaque onglet' end,
})
