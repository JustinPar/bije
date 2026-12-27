# Serveur en un clic : code d'installation, groupe de modération automatique, invitations dans l'app, page « Héberger ton serveur »

Date : 2026-12-27. Statut : décidé avec l'exploitant du repo. Suite de la PR #1 (Railway) et de #5.

## Objectif

Qu'une communauté ait son serveur Bije sans terminal ni logs : un bouton « Deploy on Railway » (modèle Railway publié
depuis le compte de l'exploitant du repo, adresse donnée plus tard), deux champs à remplir, puis le premier compte créé depuis le
navigateur, et les invitations envoyées depuis l'app. Aujourd'hui il faut lire le lien de première invitation dans
les logs, puis ouvrir un terminal pour choisir le groupe de modération et pour chaque invitation (`server invite`).

## Décisions

### 1. Code d'installation (`SETUP_CODE`)

- Nouvelle variable facultative `SETUP_CODE`. Le modèle Railway la génère (`${{secret(16, "0123456789abcdef")}}`) ;
  Railway l'affiche dans les variables du projet. Format : 16 caractères hexadécimaux en minuscules, celui des
  invitations, le seul que les apps acceptent (`InviteCode.parse`). Un autre code reste accepté par le serveur (il ne
  marche alors que depuis le navigateur), avec un `warn` au démarrage.
- **Tant qu'aucun compte humain n'existe**, `SETUP_CODE` vaut une invitation : `POST /auth/register` (et
  `/auth/web/register`) l'accepte comme `invite_code`. Dès qu'un compte humain existe, elle ne vaut plus rien (même
  réponse `invalid_invite` qu'un code inconnu). Comparaison en temps constant, après `trim` et mise en minuscules des deux côtés. Code trop court (moins de 12
  caractères) : ignoré, avec un `warn` au démarrage.
- La première invitation des logs (PR #1) reste, pour un serveur sans `SETUP_CODE` (Docker à la main) ; avec un
  `SETUP_CODE` valide, elle n'est pas écrite.
- Le code ne sert que tant qu'aucun compte n'existe : les docs conseillent de vider `SETUP_CODE` une fois le compte
  créé.
- `GET /auth/setup` (public, sans jeton) : `{ "needs_first_account": bool, "setup_code": bool }` — le serveur n'a
  encore aucun compte humain ; un code d'installation est réglé. Aucune autre information. Limité comme `/auth`.
- **Site web** : quand `needs_first_account`, l'écran de connexion devient « Ce serveur est neuf : crée le premier
  compte ». Avec `setup_code` : champ « Code d'installation » (« dans les variables de ton serveur, `SETUP_CODE` »),
  nom, mot de passe, case des conditions, bouton « Créer le compte ». Sans : « Ouvre le lien de première invitation
  écrit dans les logs du serveur. » Ensuite, connexion comme d'habitude. Le site web d'un téléphone (page qui renvoie
  vers l'app) affiche la même chose, puisque le premier compte se crée plus facilement d'un navigateur.
- Les apps n'ont rien à changer : un code seul (16 caractères hexadécimaux) + l'adresse du serveur fonctionne déjà.

### 2. Groupe de modération automatique

- À la création du **premier compte humain** du serveur, si aucun groupe de modération n'est choisi (ou si le groupe
  choisi n'existe plus ou n'a plus aucun membre humain actif), le serveur crée un
  groupe « Modération » dont ce compte est le seul membre (et l'administrateur), et le choisit comme groupe de
  modération. bije_app y poste : « Les messages signalés arrivent ici, à examiner sous 24 h. N'ajoute à ce groupe que
  des personnes de confiance : elles lisent les messages signalés. »
- Dans la même transaction que l'inscription si possible ; sinon juste après, avec un `warn` en cas d'échec (sans faire
  échouer l'inscription).
- `server moderation-group` garde la main pour changer.
- Un compte supprimé qui était le dernier membre humain du groupe de modération : `warn` dans les logs.
- La production a déjà des comptes : rien ne change pour elle.

### 3. Page « Héberger ton serveur »

- `site/heberger.html` : à qui ça sert (une famille, une asso, un groupe d'amis), ce que ça coûte (abonnement Railway),
  les étapes (bouton, deux champs, premier compte avec le code d'installation, inviter), les limites (pas de
  notifications push iPhone/Android sur un serveur auto-hébergé pour l'instant ; l'IA demande un Ollama), et Docker
  pour qui préfère. Le bouton « Deploy on Railway » est prêt dans la page, avec son image officielle hébergée dans
  `site/`, et désactivé tant que l'adresse du modèle n'est pas connue (un commentaire HTML dit où la mettre).
- Liens : depuis `site/index.html`, le README, `deploy/railway.md`.
- **Apps** (iPhone et Mac, Android) : sur l'écran d'accueil, sous le formulaire, un lien discret « Pas encore de
  serveur ? Héberger le tien » qui ouvre `https://justinpar.github.io/bije/heberger.html` dans le navigateur. Pas de
  lien direct vers Railway dans l'app.
- `deploy/railway.md` : `SETUP_CODE`, le premier compte depuis le navigateur, le groupe de modération créé tout seul, et
  comment publier le modèle Railway depuis un projet (pour l'exploitant du repo).

### 4. Inviter depuis l'app

Tout compte humain peut inviter, comme dans un groupe d'amis. `server invite` reste pour l'exploitant.

- **API** (avec jeton) :
  - `POST /invites` `{ "uses": int?, "days": int? }` → 201 `InviteDto` `{ "code", "link", "uses_left", "expires_at",
    "created_at" }`. `uses` de 1 à 20 (défaut 1), `days` de 1 à 30 (défaut 7) ; hors bornes : 400 `bad_request`. Au
    plus 20 invitations actives (non épuisées, non expirées) par personne : au-delà, 400 `bad_request` (« trop
    d'invitations en cours »). `link` = `<PUBLIC_URL>/invite/<code>`.
  - `GET /invites` → `{ "invites": [InviteDto] }` : mes invitations actives, de la plus récente à la plus ancienne.
  - `DELETE /invites/{code}` → 204 : retire une de mes invitations ; 404 `not_found` si elle n'est pas à moi ou
    n'existe pas.
- **Qui a invité qui** : `users.invited_by` (l'auteur de l'invitation utilisée, nul pour `server invite`, la première
  invitation et le code d'installation). `server reports` l'affiche à côté de l'auteur signalé (« invité par … »).
  Un compte supprimé : ses invitations actives sont retirées.
- **Apps** (iPhone et Mac, web, Android) : Réglages → « Inviter quelqu'un ».
  - Choix : « Une personne » (1 inscription) ou « Plusieurs personnes » (10 inscriptions) ; valable 7 jours.
  - Bouton « Créer le lien », puis la feuille de partage du système (web : copier le lien) avec le texte « Rejoins-moi
    sur Bije : <lien> ».
  - En dessous, « Invitations en cours » : pour chacune, les inscriptions restantes et la date d'expiration, « Copier »
    et « Retirer ».
- `deploy/railway.md` et `deploy/README.md` : les invitations se font dans l'app ; `server invite` reste possible.

## Écarts et précisions

Relevés pendant la réalisation :

- Web : « Créer le lien » copie le lien seul, sans le texte « Rejoins-moi sur Bije : ».
- Sur un serveur ancien (sans `/invites`), l'entrée « Inviter quelqu'un » reste visible ; l'écran dit « Ton serveur ne
  propose pas encore les invitations. »
- Date d'expiration affichée « 3 janvier », avec l'année si ce n'est pas l'année en cours.
- Groupe de modération : un groupe choisi qui n'existe plus ou n'a plus aucun membre humain actif compte comme aucun
  groupe ; le premier compte en reçoit un nouveau, choisi à sa place.
- La première invitation des logs n'est écrite que sans `SETUP_CODE` valide.
- `SETUP_CODE` : 16 caractères hexadécimaux en minuscules pour les apps ; comparé après `trim` et mise en minuscules.

## Hors sujet

- Relais des notifications push pour les serveurs auto-hébergés (issue à part).
- Le bouton lui-même, tant que le modèle n'est pas publié.
