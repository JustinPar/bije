# Plusieurs serveurs en même temps (multi-compte)

Date : 2026-12-27. Statut : décidé (maquettes validées : https://claude.ai/artifact/NrnEXPD3qf4uq2i72QDFv9, privées). Issue #4. Livré avec le relais des notifications (#13), dans la même release.
Hors sujet : les groupes entre serveurs (#16).

## Objectif

Une personne peut être membre de plusieurs serveurs Bije : celui de sa famille, celui de son association… Aujourd'hui,
l'app iPhone, Mac et Android ne garde qu'un compte, sur un seul serveur : en changer oblige à se déconnecter.

Principe d'expérience : **on pense en conversations, pas en serveurs.** L'app garde un compte par serveur, tous
connectés en même temps, et les montre ensemble. Avec un seul serveur, rien ne change à l'écran.

Le web n'est pas concerné : chaque serveur sert son propre site.

## Expérience

### La liste des conversations

- **Une seule liste**, toutes les conversations de tous les comptes, triée par activité comme aujourd'hui.
- Avec au moins deux comptes :
  - chaque ligne porte la **pastille du serveur** : un petit rond de sa couleur avec son initiale (ou son icône), posé
    sur le coin de l'avatar de la conversation ;
  - en haut de la liste, des **filtres** : « Tous » puis un filtre par serveur (nom court et pastille). Le filtre
    choisi est retenu jusqu'au prochain changement. Chaque filtre affiche le nombre de conversations non lues de son
    serveur.
- La **recherche** de la liste porte sur le filtre actif (tous les serveurs avec « Tous »), résultats groupés par
  serveur, sous un intertitre avec la pastille.

### Agir en tant que le bon compte

- **Nouvelle conversation, nouveau groupe** : si le filtre actif est un serveur, c'est lui. Avec « Tous », une
  première étape « Sur quel serveur ? » liste les comptes (le dernier utilisé en tête). Ensuite, les personnes de ce
  serveur seulement.
- **Dans une conversation** : la pastille du serveur et son nom court sous le titre, dans l'en-tête, dès qu'il y a
  deux comptes.
- **Bijoux** : un seul agenda, tous serveurs, chaque Bijou avec sa pastille. Créer un Bijou suit la même règle que
  « Nouveau groupe ».
- **Partager vers Bije** (extension de partage, feuille Android) : la liste unifiée, avec les pastilles ; le compte
  suit la conversation choisie.

### Ajouter un serveur

- **Par un lien d'invitation** (le cas courant) : ouvrir ou coller un lien d'un serveur où l'on n'a pas encore de
  compte ouvre la feuille **« Rejoindre *Asso du quartier* »** : nom et icône du serveur, puis nom, mot de passe et case
  des conditions (celles de ce serveur). Le compte s'ajoute aux autres, sans déconnexion. Le filtre passe sur ce
  serveur.
- Un lien d'un serveur où l'on a déjà un compte : « Tu as déjà un compte sur *Asso du quartier* » et le filtre passe
  sur ce serveur.
- **Par les Réglages** : « Comptes » › « Ajouter un serveur » : le formulaire de l'écran d'accueil (lien
  d'invitation, ou adresse du serveur pour un compte existant), dans une feuille.
- Limite : 8 comptes.

### Réglages

- En tête, **« Comptes »** : une ligne par compte (pastille, nom du serveur, mon nom, non-lus), puis « Ajouter un
  serveur ».
- Toucher un compte ouvre **ses réglages** : profil, appareils connectés, personnes bloquées, invitations, mes stats,
  notifications de ce serveur (on peut couper un serveur entier), « Se déconnecter », « Supprimer mon compte », pages
  Confidentialité, Assistance et Conditions de ce serveur.
- Le reste reste commun à l'app : apparence, sons, photothèque, réactions rapides, à propos.
- Avec un seul compte, l'écran Réglages reste tel qu'aujourd'hui, avec la ligne « Ajouter un serveur » en plus.

### La pastille d'un serveur

Chaque serveur a une pastille : son **logo**, sinon **sa lettre sur sa couleur**. Elle apparaît sur les
conversations, les filtres, les Bijoux, les comptes et les notifications.

- **L'apparence officielle, choisie par l'administrateur du serveur** : dans ses Réglages, section **« Mon
  serveur »** : nom (« Asso du quartier »), nom court (« Asso », 12 caractères au plus, celui des filtres et des
  notifications), couleur (palette de 8 couleurs lisibles en clair et en sombre), logo (choisi dans ses photos,
  recadré en carré). Les membres voient le changement à leur prochaine synchronisation.
- **Ma pastille, sur mon appareil seulement** : dans les réglages d'un compte, section « Sur cet appareil », je peux
  choisir un autre nom court, une couleur ou une image (photo) pour ce serveur. Rien n'est envoyé au serveur.
  « Rétablir » revient à l'apparence officielle.
- **Ordre** : mon image, sinon le logo du serveur, sinon la lettre (première lettre du nom court) sur la couleur
  (mienne, sinon celle du serveur, sinon une couleur stable tirée de l'adresse).
- **Pas de doublon** : si deux de mes serveurs ont la même couleur (ou la même lettre et la même couleur), l'app donne
  au plus récemment ajouté la prochaine couleur libre de la palette, tant que je n'ai rien choisi moi-même.

### Notifications et pastille de l'icône

- Avec plusieurs comptes, le titre de la notification commence par le nom court du serveur : « Asso · Léa ».
- Toucher une notification ouvre la conversation dans le bon compte.
- La pastille rouge de l'icône fait la **somme des non-lus de tous les comptes**. Elle n'est plus fixée par le serveur
  (chaque serveur écraserait les autres) : l'app la calcule.

### Se déconnecter d'un compte

- Efface les données de ce compte seulement. S'il n'en reste qu'un, l'app revient à l'affichage à un compte ; s'il
  n'en reste aucun, à l'écran d'accueil.

## Technique

### Serveur (ajouts seulement)

- **Administrateur du serveur** : `users.server_admin`. Le premier compte humain l'est (code d'installation ou
  première invitation) ; `server admin <nom> [on|off]` le donne ou le retire. `GET /users/me` ajoute
  `server_admin: bool`.
- `GET /server/info`, public : `{ "name": string, "short_name": string, "color": string | null,
  "icon_url": string | null, "updated_at": string }`. Valeurs enregistrées en base par l'administrateur ; à défaut,
  variables `SERVER_NAME` (défaut : `OPERATOR_NAME`, sinon le nom d'hôte de `PUBLIC_URL`), `SERVER_SHORT_NAME`
  (défaut : le premier mot du nom, 12 caractères au plus) et `SERVER_COLOR` (une des 8 couleurs de la palette ;
  défaut : aucune).
- `PATCH /server/info` (administrateur) : `name`, `short_name`, `color` (une des 8 couleurs, ou `null`).
- `PUT /server/icon` (administrateur, image envoyée comme un média : carrée, 512 px au plus côté serveur après
  redimensionnement par l'app) et `DELETE /server/icon`. `GET /server/icon` la sert (public, cache avec
  `updated_at`). `icon_url` pointe dessus.
- Un changement d'apparence émet un événement `server.updated` dans la synchronisation : les apps rechargent
  `/server/info`.
- Chaque notification (APNs, FCM, Web Push) porte `server` = `PUBLIC_URL`, pour que l'app trouve le compte.
- Le serveur n'envoie plus `badge` dans les notifications iOS dès que l'app annonce qu'elle le calcule (champ
  `computes_badge` à l'enregistrement du jeton de notification) : les anciennes apps gardent le comportement actuel.

### Apps (iPhone et Mac, Android)

- **Un compte = un serveur + un utilisateur**, identifié par l'adresse canonique du serveur et l'id de l'utilisateur.
- **Une base locale par compte** (fichiers séparés dans le conteneur de l'app, partagé avec l'extension de partage) :
  le code actuel, pensé pour un compte, tourne une fois par compte. Effacer un compte efface sa base.
- **Jetons** : un par compte, dans le trousseau (iOS, Mac) ou chiffrés avec le Keystore (Android), clé = compte.
- **Gestionnaire de comptes** : la liste des comptes (ordre, couleur, nom du serveur en cache), une session par compte
  (synchronisation, WebSocket, file d'envoi) qui tournent en parallèle, le filtre actif.
- **Vues agrégées** : liste des conversations, recherche, Bijoux, partage et compteurs combinent les observations des
  bases de tous les comptes (ou du compte filtré).
- **Migration** : à la première ouverture de la nouvelle version, la base, le jeton et le serveur actuels deviennent
  le compte n° 1, sans rien re-télécharger ni redemander.
- **Notifications** : le jeton de l'appareil est enregistré sur chaque serveur. À l'arrivée, `server` désigne le
  compte. La somme pour la pastille est calculée par l'extension de notification (iPhone, Mac ; nouvelle cible, qui
  servira aussi au déchiffrement du relais #13) et localement sur Android.
- **Liens** : un lien d'invitation est dirigé vers le compte de son serveur, ou vers « Rejoindre ». Les liens d'une
  conversation, d'un Bijou ou d'une notification portent leur serveur.
- **Pastille** : apparence officielle de `/server/info` (logo en cache local), personnalisation locale par compte
  (nom court, couleur, image) dans les réglages de l'app, et règle anti-doublon (section « La pastille d'un
  serveur »). La palette de 8 couleurs est la même côté serveur et côté apps.

### Hors sujet

- Groupes entre serveurs (#16).
- Une identité commune à plusieurs serveurs : un compte par serveur, avec son nom et sa photo.
- Le web.

## Ordre de livraison

1. Cette spec et les maquettes des écrans clés, validées.
2. Serveur : administrateur du serveur, `/server/info` et `/server/icon` (lecture et modification), `server.updated`,
   `server` dans les notifications, `computes_badge`.
3. Relais des notifications (#13), spec à part.
4. Apps iPhone et Mac, puis Android : gestionnaire de comptes, base par compte, migration, vues agrégées, filtres,
   « Rejoindre », Réglages par compte, notifications et pastille, partage, liens.
5. Relectures, captures App Store mises à jour, mise en production.

## Tests

- Serveur : `/server/info` (défauts, variables, valeurs enregistrées), `PATCH /server/info` et `/server/icon`
  réservés à l'administrateur, premier compte administrateur, `server admin`, `server.updated`, `server` dans chaque
  type de notification, `computes_badge`.
- Apps, logique pure : ordre et fusion de la liste unifiée, filtres et compteurs, choix du compte pour un lien ou une
  notification, pastille (ordre image, logo, lettre ; couleur dérivée ; anti-doublon), migration du compte unique.
- Tests d'interface : ajouter un serveur par un lien, filtrer, ouvrir une notification d'un second compte, se
  déconnecter d'un des deux comptes.

## Écarts et précisions (relecture)

- **Web** : pas de multi-compte (le site est servi par son serveur), mais « Mon serveur » pour l'administrateur, le nom
  et le logo du serveur dans l'en-tête, le titre de l'onglet et les pages de connexion, relus à `server.updated`.
- **Un seul compte par serveur** : ajouter un second compte sur un serveur déjà présent est refusé (« Tu as déjà un
  compte sur … »).
- **Adresse canonique** : schéma et hôte en minuscules, sans « / » final ni chemin, port par défaut retiré
  (`contract/cases/server_color.json`). Serveur ancien sans `/server/info` : nom = hôte, nom court = première étiquette
  de l'hôte.
- **Anti-doublon** : mes couleurs choisies d'abord, puis par ordre d'ajout (`contract/cases/server_badges.json`).
  Couleurs nommées pour les lecteurs d'écran : Bleu, Vert, Orange, Violet, Rose, Turquoise, Moutarde, Ardoise. « Mon
  serveur » propose aussi « Aucune ».
- **« Rejoindre »** : `GET /auth/invite/{code}` donne le prénom de la personne qui invite.
- **« Notifications de ce serveur »** : coupées, l'app retire son jeton de notification sur ce serveur.
- **Réglages** : ce qui est enregistré sur un serveur reste dans les réglages de ce compte ; ce qui ne vit que sur
  l'appareil est dans une section commune « L'app ».
- **Aucun compte n'est effacé sur une erreur passagère** (trousseau, Keystore, base) ; la migration du compte unique est
  idempotente et réessayée si elle n'a pas pu se faire.

