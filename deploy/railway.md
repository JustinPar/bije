# Héberger un serveur Bije sur Railway

Une communauté peut avoir son propre serveur Bije, avec sa base et ses comptes, sans rien installer : [Railway](https://railway.com)
construit l'image depuis le `Dockerfile` du dépôt et la fait tourner. Le serveur sert aussi le site web : on s'y connecte
depuis un navigateur, ou depuis l'app (iPhone, Mac, Android) : un lien d'invitation collé sur l'écran d'accueil
remplit l'adresse du serveur, et pour un compte existant on tape cette adresse.

Compter un abonnement Railway (le serveur et Postgres tournent en continu) et une dizaine de minutes la première fois.

Le plus simple : le bouton [« Deploy on Railway »](https://railway.com/deploy/_aT9gZ?referralCode=t3ZYlw) (aussi sur la page
[Héberger ton serveur](https://chat.bije.dev/heberger.html)), qui prépare tout ce qui suit et ne demande que
`OPERATOR_NAME` et `OPERATOR_CONTACT`. Cette page décrit aussi l'installation à la main, et comment publier le modèle
(dernière section).

## Ce qu'il faut

Dans un projet Railway :

1. **Postgres** : « + New » › « Database » › « PostgreSQL ».
2. **Le serveur** : « + New » › « GitHub Repo » › ce dépôt. Railway lit `railway.json` : il construit le `Dockerfile` et
   vérifie `/health` avant de basculer sur une nouvelle version.
3. **Ses variables** (onglet « Variables » du serveur) :

   | Variable | Valeur |
   |---|---|
   | `DATABASE_URL` | `${{Postgres.DATABASE_URL}}` (référence à la base du projet) |
   | `OPERATOR_NAME` | qui exploite le serveur (personne ou association), sans guillemets dans Railway |
   | `OPERATOR_CONTACT` | une adresse e-mail ou `https://…` pour vous joindre |
   | `SETUP_CODE` | le code d'installation : 16 caractères hexadécimaux aléatoires (`0-9`, `a-f`), par exemple `openssl rand -hex 8` (section suivante) |

   Seule `DATABASE_URL` est obligatoire pour démarrer. `OPERATOR_NAME` et `OPERATOR_CONTACT` remplissent les pages Confidentialité,
   Assistance et Conditions d'utilisation que le serveur sert et que les apps ouvrent : sans elles, ces pages disent
   « l'exploitant de ce serveur », sans contact. `SETUP_CODE` sert au premier compte (section suivante). L'adresse publique (`PUBLIC_URL`) est déduite du domaine Railway ; la donner seulement
   pour un domaine à soi.
4. **Un volume** (clic droit sur le serveur › « Attach Volume ») monté sur **`/data`**. Les photos, vidéos, vocaux et
   fichiers y sont gardés, ainsi que la clé Web Push. Sans volume, tout disparaît au déploiement suivant.
5. **Un domaine** : onglet « Settings » › « Networking » › « Generate Domain ».

Le premier déploiement prend quelques minutes (compilation du serveur en Rust, puis du site).

## Le premier compte

Un serveur neuf n'a aucun compte, et on ne crée un compte qu'avec une invitation. Deux façons d'avoir la première :

- **Le code d'installation** (`SETUP_CODE`, le modèle Railway le génère) : ouvrir l'adresse du serveur dans un
  navigateur. Le site voit que le serveur est neuf et propose « Ce serveur est neuf : crée le premier compte » : y
  coller le code (onglet « Variables » du serveur), choisir un nom et un mot de passe. Le code ne sert que tant
  qu'aucun compte n'existe ; ensuite il ne vaut plus rien. Une fois le compte créé, vider `SETUP_CODE` (ou supprimer
  la variable) : il n'a plus d'usage. Les apps n'acceptent qu'un code de 16 caractères hexadécimaux (le format de
  leurs invitations) : un autre code ne marche que dans le navigateur, et le serveur le signale dans ses logs au
  démarrage. Plus court que 12 caractères, il est ignoré (avertissement dans les logs). La casse et les espaces autour
  ne comptent pas.
- **Sans code d'installation** (et seulement sans : avec un code, rien n'est écrit), le serveur écrit au démarrage, dans ses logs (onglet « Deployments » › « View Logs ») :

      no account yet: open this first invitation to create one (1 use, 7 days)  link=https://….up.railway.app/invite/…

  Ouvrir ce lien (ou le coller dans l'app, après avoir choisi ce serveur) et créer son compte. Le même lien revient à
  chaque redémarrage tant qu'il n'a pas servi ; il disparaît des logs dès qu'un compte existe.

Le premier compte se crée plus facilement depuis un navigateur, mais l'app accepte aussi le code d'installation (s'il
fait 16 caractères hexadécimaux), collé avec l'adresse du serveur.

## L'apparence du serveur

Dans les apps, chaque serveur a une pastille : son logo, sinon l'initiale de son nom court sur sa couleur. Le premier
compte est **l'administrateur du serveur** : il les choisit dans l'app, Réglages › « Mon serveur » (nom, nom court,
couleur, logo). C'est la façon simple ; rien à régler ici.

Les variables `SERVER_NAME`, `SERVER_SHORT_NAME` et `SERVER_COLOR` sont facultatives : elles donnent seulement les
valeurs de départ, tant que l'administrateur n'a rien choisi (par défaut : `OPERATOR_NAME`, sinon le domaine ; le
premier mot du nom, 12 caractères au plus ; aucune couleur). `SERVER_COLOR` est l'une des 8 couleurs de la palette :
`#2450ff`, `#0f9f6e`, `#e8710a`, `#7c3aed`, `#db2777`, `#0891b2`, `#ca8a04`, `#475569`.

Pour donner ou retirer le rôle d'administrateur, dans un terminal du serveur (section « Inviter les autres » : `railway ssh`) :

    /app/server admin 'Nom de la personne' on     # off pour le retirer ; sans on/off : l'état

Pour quelqu'un qui a oublié son mot de passe (affiché une seule fois, à lui transmettre en privé ; ses appareils
déjà connectés le restent) :

    /app/server reset-password 'Nom de la personne'

## Le groupe de modération

Un message signalé dans l'app est posté par bije_app dans le groupe de modération, à examiner sous 24 h. Il est **créé
tout seul** avec le premier compte : un groupe « Modération » dont ce compte est le seul membre et l'administrateur, où
bije_app explique son rôle. Ses membres lisent les messages signalés : n'y ajouter que des personnes de confiance.

Pour en choisir un autre, dans un terminal du serveur (section suivante) :

    /app/server moderation-group 'Nom du groupe'

Pour agir sur un signalement : `/app/server reports` (qui dit aussi qui a invité l'auteur signalé),
`/app/server delete-message <id>`, `/app/server remove-user '<nom>'` (`deploy/README.md`, « Signalements et
exclusions »).

## Inviter les autres

Dans l'app ou sur le site : Réglages › « Inviter quelqu'un ». Une personne (1 inscription) ou plusieurs (10), valable
7 jours ; le lien part par la feuille de partage (sur le site : copié). Les invitations en cours se retirent au même
endroit. Chaque compte peut inviter, au plus 20 invitations en cours à la fois ; le serveur retient qui a invité qui.

`server invite` reste possible pour l'exploitant. Avec la [CLI Railway](https://docs.railway.com/guides/cli), ouvrir
un terminal dans le serveur (`railway link` dans le projet, puis `railway ssh`) et y taper :

    /app/server invite 5 7      # 5 inscriptions, valables 7 jours

La commande affiche le lien `https://…/invite/<code>` à partager.

## Options

Toutes les variables sont décrites dans `server/README.md`. Celles qu'une communauté voudra souvent :

| Variable | Pour |
|---|---|
| Aucune : Réglages › **Mon serveur** sur le web | Brancher une IA avec la clé d'un fournisseur (Anthropic, OpenAI, Google, Mistral, OpenRouter, Vercel AI Gateway) : l'administrateur la colle, l'essaie et l'enregistre, sans redéployer. Chaque groupe doit ensuite l'autoriser. Sans IA (le défaut), tout marche sauf les résumés, `@ia` et les traductions. |
| `AI_PROVIDER`, `AI_API_KEY`, `AI_MODEL` | La même chose par des variables ; ce qui est choisi dans « Mon serveur » l'emporte. |
| `AI_PROVIDER=ollama`, `AI_URL`, `AI_MODEL` | Brancher un Ollama joignable depuis Railway, ou sur une machine de son tailnet (section suivante). |
| `AI_DAILY_REQUESTS` | Demandes par jour à un fournisseur (défaut 1000). Régler aussi un plafond de dépense chez lui. |
| `AI_TOKEN` | Le secret d'une porte filtrante devant cet Ollama (`deploy/README.md`). |
| `WHISPER_URL` | Transcrire les vocaux. Sans elle, les vocaux marchent, sans transcription. |
| `KLIPY_API_KEY` | La recherche de GIF. |
| `DISK_ALERT_GB` | Prévenir avant que le volume soit plein (défaut 12 Go : le baisser sous la taille du volume). |
| `VOICE_AUDIO_RETENTION_DAYS` | Effacer les fichiers audio des vocaux après N jours (transcriptions gardées). |

**Notifications mobiles : aucune pour l'instant.** Celles de l'iPhone, du Mac et d'Android passeront par le relais
des notifications de Bije (#13), mais aucun relais public n'est encore en service et le serveur n'en a pas d'adresse
par défaut : sans `PUSH_RELAY_URL`, `GET /health` dit `push: "off"` et les apps ne reçoivent aucune notification (elles
voient les nouveaux messages en s'ouvrant). Les notifications du navigateur (Web Push, le site web) marchent, elles,
sans relais. Quand un relais existera, ce sera sans rien configurer : le serveur s'enregistrera seul au démarrage (son
adresse publique doit être joignable, ce que donne le domaine Railway), le relais ne verra pas le contenu, chiffré pour
chaque appareil, et `GET /health` dira `push: "relay"`. D'ici là, un relais qu'on héberge soi-même (`relay/README.md`)
se donne avec `PUSH_RELAY_URL` ; `PUSH_RELAY_URL=off` coupe le relais.

## Une IA sur une machine de son tailnet

L'image sait rejoindre un tailnet [Tailscale](https://tailscale.com) : `tailscaled` tourne
en mode *userspace* (sans droits réseau particuliers) et ouvre un proxy HTTP sur `127.0.0.1:8301`, par lequel passent
les appels à l'IA et à la transcription (`AI_PROXY`). Le reste (navigateurs, apps, push) ne passe pas par Tailscale.

1. Dans l'admin Tailscale, créer une **clé d'authentification tagguée** (« Settings » › « Keys », tag `tag:llm`,
   réutilisable ou non). Le tag applique la politique de `deploy/tailscale/policy.sh` : ce nœud ne joint que la porte
   Ollama de la machine (port 11435), pas le reste du tailnet.
2. Variables du serveur sur Railway :

   | Variable | Valeur |
   |---|---|
   | `TS_AUTHKEY` | la clé (secret) |
   | `TS_TAGS` | `tag:llm` |
   | `TS_HOSTNAME` | facultatif, `bije-railway` par défaut |
   | `AI_PROVIDER` | `ollama` |
   | `AI_URL` | `http://<ip-tailscale-de-la-machine>:11435` (la porte, `tailscale ip -4` sur la machine) |
   | `AI_TOKEN` | le secret de la porte (`deploy/README.md`, « Porte Ollama ») |
   | `AI_MODEL` | le modèle, par exemple `gemma4:31b` |
   | `WHISPER_URL` | facultatif : `http://<ip-tailscale>:11435/whisper/inference` |

   `AI_PROXY` se règle tout seul sur `http://127.0.0.1:8301` dès que `TS_AUTHKEY` est là.
3. Redéployer. Les logs montrent le nœud rejoindre le tailnet, puis `/health` répond `"ai":"ok"`.

L'identité du nœud est gardée dans le volume (`/data/tailscale`) : un redéploiement ne crée pas de nouvel appareil
dans l'admin, et la clé ne sert qu'à la première connexion (ou après suppression du nœud).

## Un serveur de démonstration

Pour montrer Bije (par exemple aux relecteurs de l'App Store) sans ouvrir un vrai serveur : un projet Railway à part,
réglé comme ci-dessus, puis dans un terminal du serveur :

    /app/server demo-seed

La commande crée des comptes fictifs (« Apple Review », « Camille », « Hugo »), un groupe avec l'IA, des messages et un
sondage, et affiche les mots de passe. Relancée, elle ne recrée rien ; `--reset-passwords` en génère d'autres. Jamais
sur un serveur où de vraies personnes ont un compte (`deploy/README.md`, « Serveur de démonstration »).

## Mettre à jour

Railway redéploie à chaque push sur la branche suivie (« Settings » › « Source »). Les migrations de la base tournent au
démarrage, toutes par ajout ; `/health` montre la `version` qui tourne.

## Sans Railway

L'image tourne partout où Docker tourne :

    docker build -t bije .
    docker run -p 8080:8080 -v bije-data:/data -e DATABASE_URL=postgres://… -e PUBLIC_URL=https://… bije

## Publier le modèle Railway

Pour l'exploitant du dépôt : le bouton « Deploy on Railway » de `site/heberger.html` ouvre un modèle Railway, publié
depuis un projet qui marche.

1. Avoir un projet réglé comme ci-dessus (Postgres, serveur depuis ce dépôt, volume, domaine) qui tourne, et vérifier
   le premier compte avec le code d'installation.
2. Dans le projet : « Settings » › « Generate Template from Project ». Railway reprend les services, leurs variables,
   le volume et le domaine.
3. Dans l'éditeur du modèle, pour le service du serveur :
   - `DATABASE_URL` : la référence `${{Postgres.DATABASE_URL}}` (jamais une valeur copiée) ;
   - `OPERATOR_NAME` et `OPERATOR_CONTACT` : sans valeur, marquées obligatoires, avec une description (« Ton nom ou
     celui de ton association », « Une adresse e-mail ou un site pour te joindre ») : ce sont les deux champs que
     remplit la personne qui déploie ;
   - `SETUP_CODE` : `${{secret(16, "0123456789abcdef")}}` (16 caractères hexadécimaux aléatoires, générés à chaque
     déploiement : le seul format que les apps acceptent ; syntaxe vérifiée le 2026-12-27 dans la documentation
     Railway, « Template Variable Functions » : `secret(length?, alphabet?)`, à revérifier avant de publier) ;
   - le volume monté sur `/data` ;
   - un domaine généré, et « Healthcheck Path » : `/health` ;
   - une description pour chaque variable, celles de Postgres comprises (« Ne pas modifier ») : la marketplace les
     demande ;
   - retirer toute autre variable propre au projet d'origine (clés, `TS_AUTHKEY`, `AI_*`…).
4. Publier le modèle, puis reporter son adresse dans `site/heberger.html`, `README.md` et le début de ce guide. Le
   site se met à jour au prochain push sur `main` touchant `site/`. Modèle publié le 2026-12-27 :
   `https://railway.com/deploy/_aT9gZ?referralCode=t3ZYlw` (le `referralCode` est celui du compte qui l'a publié).
5. Essayer le bouton depuis un autre compte Railway : deux champs, puis le premier compte depuis le navigateur.
