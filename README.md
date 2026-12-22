# Quintessence pour CurseForge

Édition membres uniquement : conteneur, Craft, Fiches, BiS, Donjons & Quêtes, Carte/SOS, Liste noire/blanche (quinte-ban), Ride the Bus (quinte-ride, depuis 1.52.2) et Événements (quinte-event, depuis 1.52.35 : raids, inscrits et sa propre inscription, en lecture ; la vue « Composer » n'apparaît qu'avec « RL » dans la note d'officier) et Quinteloot (quinte-loot, depuis 1.52.38 : conseil de butin en raid). Les fonctions de guilde exigent l’appartenance à Quintessence. Description prête à copier et création du projet : [PROJET-CURSEFORGE.md](PROJET-CURSEFORGE.md).

Ce dépôt est généré lors de la **promotion d’une Bêta validée en Release**, par `Quintessence/scripts/build_suite.py --channel release --promote-beta --validated-sha256 <empreinte>`. Ne pas modifier les dossiers d’addons à la main. La construction Bêta ne touche jamais ce dépôt.

Le générateur retire Announce.lua, Officers.lua, GuildLog.lua et PvPLog.lua et leurs entrées .toc. Members.lua garde seulement le repérage des destinataires officiers pour l’envoi des observations personnelles des membres. Aucun panneau officier, recrutement ou Gestion Raid n’est distribué. Crédits, sources et licences sont conservés.

Pousser un nouveau pack.json Release sur main déclenche Pack CurseForge, environnement `release`. Configurer le secret CF_API_KEY et la variable CF_PROJECT_ID dans **ce dépôt GitHub**. CF_GAME_VERSIONS permet de préciser le nom exact du client. L’envoi refuse une bêta, une composition différente et les fichiers officiers ; il échoue si les réglages manquent. Aucun envoi n’est lancé par une construction locale.

T83 : projet CurseForge 1786751, variable GitHub CF_PROJECT_ID. Le workflow accepte le secret existant CURSEFORGE en repli de CF_API_KEY ; aucune valeur de clé lue ni manipulée. Ancienne variable PROJECT (786751) ignorée.

Déploiement vérifié le 12 novembre 2026 : [Pack CurseForge #44](https://github.com/halfire/Curseforge/actions/runs/43320808953) réussi (commit 178c476). Release 1.44.3 reçue par le projet 1786751, fichier 9582601, client Forever 1.60.1. Statut initial CurseForge « Processing » ; approbation de modération distincte. Les futurs changements de pack.json Release sur main déclenchent le même envoi.

Édition 1.52.39 (T340, 22 décembre 2026) : Quinteloot dit pourquoi le bouton « Ouvrir la séance » est gris, montre les objets
laissés de côté par les règles et les ajoute d'un clic ; Maj+clic ou glisser un objet l'ajoute. Tous les addons déclarent WoW
Forever 1.60.2. Mêmes dix addons membres.

Édition 1.52.38 (T339, 22 décembre 2026) : **Quinteloot** rejoint l'édition (dix addons membres) : en raid, chacun répond
aux objets du boss, le conseil vote et le maître du butin attribue ; historique et rappel des échanges. `/qloot`.

Édition 1.52.36 (T334, 19 décembre 2026) : dans Événements, les raids prévus pour 10 joueurs ou moins ont leur onglet
« Facultatifs », entre Raids et Activités. Mêmes neuf addons membres.

Édition 1.52.35 (T332, 15 décembre 2026) : **Événements** rejoint l'édition (neuf addons membres) : raids, activités,
inscrits et sa propre inscription, en lecture ; inscription sur Discord ou sur le site. Sur l'accueil, « Raids de la
semaine » ouvre les raids. « Composer » n'apparaît qu'avec « RL » dans la note d'officier.

Édition 1.52.28 (T313, 7 décembre 2026) : une seule catégorie française par pièce dans Craft (clients anglais compris),
notifications limitées aux commandes d'artisanat (et aux raids, absents de cette édition). Mêmes huit addons membres,
toujours sans Événements.

Édition 1.52.23 (T301, 3 décembre 2026) : chat de WoW laissé intact (Chuchoter et Maj+clic écrivent un lien), menus de
l'addon dans le Cherche-groupe et le moteur de voyage (PopupMenu.lua), fenêtre rouverte sur la même page, quêtes en commun
dans l'accueil. Mêmes huit addons membres.

Édition 1.52.13 (T255, 24 novembre 2026) : synchro des fiches et du craft réparée sur le client Forever 71037, qui cache
le royaume ; fiche et craft en double réunis, un seul nom par métier, Poisons retiré ; fenêtre `/quinte debug`. Mêmes huit
addons membres.

Édition 1.52.2 (T230, 19 novembre 2026) : Ride the Bus (quinte-ride 0.7.1) ajouté à la demande du GM ; l’uploader accepte les huit addons membres.

Correctif de publication 1.52.1 (T229, 18 novembre 2026) : l’uploader accepte les sept addons membres, dont quinte-ban 0.6.0. Test de construction sur le manifeste réel ; exclusions des fichiers officiers conservées.
