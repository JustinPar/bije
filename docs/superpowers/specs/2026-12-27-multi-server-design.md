# Plusieurs serveurs en même temps (multi-compte)

Date : 2026-12-27. Statut : proposé. Issue #4. Livré avec le relais des notifications (#13), dans la même release.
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

- `GET /server/info`, public : `{ "name": string, "short_name": string, "color": string | null, "icon_url": string | null }`.
  Variables `SERVER_NAME` (défaut : `OPERATOR_NAME`, sinon le nom d'hôte de `PUBLIC_URL`), `SERVER_SHORT_NAME`
  (défaut : le premier mot de `SERVER_NAME`, 12 caractères au plus), `SERVER_COLOR` (défaut : aucune, l'app en
  dérive une de l'adresse) et `SERVER_ICON_URL`.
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
- **Couleur du serveur** : celle de `/server/info`, sinon une couleur stable dérivée de l'adresse, parmi une palette
  qui reste lisible en clair et en sombre.

### Hors sujet

- Groupes entre serveurs (#16).
- Une identité commune à plusieurs serveurs : un compte par serveur, avec son nom et sa photo.
- Le web.

## Ordre de livraison

1. Cette spec et les maquettes des écrans clés, validées.
2. Serveur : `/server/info`, `server` dans les notifications, `computes_badge`.
3. Relais des notifications (#13), spec à part.
4. Apps iPhone et Mac, puis Android : gestionnaire de comptes, base par compte, migration, vues agrégées, filtres,
   « Rejoindre », Réglages par compte, notifications et pastille, partage, liens.
5. Relectures, captures App Store mises à jour, mise en production.

## Tests

- Serveur : `/server/info` (défauts et variables), `server` dans chaque type de notification, `computes_badge`.
- Apps, logique pure : ordre et fusion de la liste unifiée, filtres et compteurs, choix du compte pour un lien ou une
  notification, couleur dérivée, migration du compte unique.
- Tests d'interface : ajouter un serveur par un lien, filtrer, ouvrir une notification d'un second compte, se
  déconnecter d'un des deux comptes.
