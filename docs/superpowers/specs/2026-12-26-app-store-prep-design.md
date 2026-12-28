# App Store : site vitrine, pages légales par serveur, plus de serveur par défaut, serveur de démonstration

Date : 2026-12-26. Statut : décidé avec Justin. Issue #5. Dossier : `docs/app-store/README.md`.

## Objectif

Soumettre Bije à l'App Store sans rien montrer de l'instance de référence (le serveur d'un groupe d'amis) : ni dans
la fiche, ni dans l'app, ni aux relecteurs d'Apple. Depuis que le code est public et qu'un serveur s'auto-héberge,
l'app est un client pour n'importe quel serveur Bije, pas l'app d'un serveur.

## Décisions

### 1. Site vitrine (Cloudflare Pages, `chat.bije.dev`)

- Dossier `site/` du repo, HTML statique sans outil de build, publié sur GitHub Pages
  (`https://chat.bije.dev/` tant qu'il n'y a pas de domaine dédié) par un workflow
  `.github/workflows/pages.yml` (exécuteur hébergé par GitHub, `ubuntu-latest`, jamais un exécuteur auto-hébergé :
  le repo est public). Déclenché par un push sur `main` touchant `site/`, et à la main (`workflow_dispatch`).
- Pages :
  - `index.html` : ce qu'est Bije (messagerie privée sur invitation, IA participante, résumé des non-lus), les
    plateformes, « héberger son serveur » (lien vers le guide), lien vers le code.
  - `confidentialite.html` : la politique de confidentialité **de l'app**. Ce que l'utilisateur
    saisit va au serveur qu'il choisit, dont l'exploitant est le responsable du traitement et publie sa propre
    politique (`<serveur>/confidentialite.html`) ; l'éditeur de l'app n'en reçoit aucune copie, sauf s'il exploite
    lui-même ce serveur. Les notifications passent par Apple (APNs) et Google (FCM), avec un aperçu du message.
    Cohérent avec l'étiquette « App Privacy » du dossier App Store (l'app collecte, pour son fonctionnement). Ni publicité, ni pistage, ni outil
    d'analyse. L'IA intégrée tourne chez l'exploitant du serveur ; un agent IA connecté par l'utilisateur (MCP) relève
    de son fournisseur. Ce que l'app garde sur l'appareil (cache, jetons) et comment l'effacer. Suppression du compte
    depuis l'app.
  - `support.html` : contact (l'adresse du projet `bije@pariente.org`, et les issues GitHub), questions fréquentes (inscription sur invitation, choisir son serveur, supprimer son
    compte, signaler et bloquer).
  - `conditions.html` : renvoie aux conditions du serveur, avec le socle commun (zéro tolérance), pour l'utilisateur
    qui n'a pas encore choisi de serveur.
- Ce sont les URL de confidentialité et d'assistance de la fiche App Store.
- Même charte que l'app (logo `docs/brand/bije-logo.svg`), clair et sombre, lisible sur téléphone.

### 2. Pages légales du serveur configurables

`confidentialite.html`, `support.html` et `conditions.html` (dans `web/public/`) nomment aujourd'hui l'exploitant
de l'instance de référence. Un serveur auto-hébergé présenterait donc la politique de quelqu'un d'autre.

- Deux variables d'environnement : `OPERATOR_NAME` (personne ou association qui exploite le serveur) et
  `OPERATOR_CONTACT` (adresse e-mail ou URL de contact).
- Les trois pages deviennent des modèles avec `{{operator_name}}` et `{{operator_contact}}`. Le serveur les sert
  lui-même (routes dédiées avant le site web), avec les valeurs échappées pour le HTML. Le contact devient un lien
  `mailto:` ou un lien web selon sa forme.
- Sans `OPERATOR_NAME` : « l'exploitant de ce serveur ». Sans `OPERATOR_CONTACT` : la phrase de contact disparaît,
  et le serveur écrit un `warn` au démarrage (les deux variables font partie de l'installation).
- La production règle les deux variables : rien ne change pour ses utilisateurs.

### 3. Plus de serveur par défaut dans les apps

iPhone, Mac et Android. Le web est servi par son serveur : sans objet.

- Plus d'adresse de serveur intégrée à l'app (`BIJE_SERVER_URL` dans `ios/project.yml`, `DEFAULT_SERVER_URL` sur
  Android), ni comme valeur, ni comme exemple.
- **Inscription** : le lien d'invitation `https://<serveur>/invite/<code>` suffit. Le coller remplit le champ
  « Adresse du serveur », toujours visible : **le champ est la seule source du serveur**, l'utilisateur voit donc
  toujours où partent son nom et son mot de passe, et peut corriger. Un code seul demande l'adresse du serveur.
- **Adresse canonique** : `scheme://host[:port]`, http(s) seulement ; une adresse avec identifiant (`nom@hôte`), un
  chemin, une requête ou un fragment est refusée (un lien piégé comme `https://serveur-connu@pirate.example/…` ne
  remplit rien).
- **Connexion** (« J'ai déjà un compte ») : le champ « Adresse du serveur » est visible et obligatoire, exemple
  neutre « bije.exemple.fr ».
- Les installations existantes gardent l'adresse enregistrée. Après une déconnexion, l'app propose la dernière
  adresse utilisée.
- Avant qu'un serveur soit connu, les liens « Confidentialité », « Assistance » et « Conditions d'utilisation » de
  l'écran de connexion vont au site vitrine. Une fois connecté, ils vont aux pages du serveur, comme aujourd'hui.
- Les liens universels et App Links de l'instance de référence restent déclarés : un lien d'invitation de ce
  serveur continue d'ouvrir l'app. Les autres serveurs passent par le copier-coller du lien.
- Tests UI et tests unitaires : une adresse de test neutre.

### 4. Serveur de démonstration

- Un serveur déployé sur Railway (PR #1), avec ses propres `OPERATOR_NAME` et `OPERATOR_CONTACT`.
- Commande `server demo-seed` : crée, si besoin, trois comptes fictifs (« Apple Review », « Camille », « Hugo »),
  un groupe « Les copains » où l'IA est membre, une conversation à deux, quelques messages et réactions, un sondage,
  et laisse des non-lus à « Apple Review » pour le résumé. Elle affiche les noms et un mot de passe généré pour
  chaque compte. Relancée, elle ne recrée rien ; `--reset-passwords` régénère les mots de passe. Elle ne touche pas au groupe
  de modération : l'exploitant le crée avec son propre compte et le choisit avec `server moderation-group`.
- Mode d'emploi : `deploy/railway.md` (s'il existe) ou `deploy/README.md`, et le dossier App Store.

## Hors sujet

- Nom de domaine dédié (plus tard, le site vitrine passera dessus).
- Plusieurs serveurs en même temps dans l'app (#4).
- Migration de la production hors d'alwaysdata.

_Mise à jour du 2026-12-27 : le site est publié par Cloudflare Pages sur `https://chat.bije.dev` (domaine du projet) ; le workflow GitHub Pages est retiré._
