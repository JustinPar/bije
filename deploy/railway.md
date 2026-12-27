# Héberger un serveur Bije sur Railway

Une communauté peut avoir son propre serveur Bije, avec sa base et ses comptes, sans rien installer : [Railway](https://railway.com)
construit l'image depuis le `Dockerfile` du dépôt et la fait tourner. Le serveur sert aussi le site web : on s'y connecte
depuis un navigateur, ou depuis l'app (iPhone, Mac, Android) : un lien d'invitation collé sur l'écran d'accueil
remplit l'adresse du serveur, et pour un compte existant on tape cette adresse.

Compter un abonnement Railway (le serveur et Postgres tournent en continu) et une dizaine de minutes la première fois.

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

   Seule `DATABASE_URL` est obligatoire pour démarrer. Les deux autres remplissent les pages Confidentialité,
   Assistance et Conditions d'utilisation que le serveur sert et que les apps ouvrent : sans elles, ces pages disent
   « l'exploitant de ce serveur », sans contact. L'adresse publique (`PUBLIC_URL`) est déduite du domaine Railway ; la donner seulement
   pour un domaine à soi.
4. **Un volume** (clic droit sur le serveur › « Attach Volume ») monté sur **`/data`**. Les photos, vidéos, vocaux et
   fichiers y sont gardés, ainsi que la clé Web Push. Sans volume, tout disparaît au déploiement suivant.
5. **Un domaine** : onglet « Settings » › « Networking » › « Generate Domain ».

Le premier déploiement prend quelques minutes (compilation du serveur en Rust, puis du site).

## Le premier compte

Un serveur neuf n'a aucun compte, et on ne crée un compte qu'avec une invitation. Tant que personne ne s'est inscrit,
le serveur écrit au démarrage, dans ses logs (onglet « Deployments » › « View Logs ») :

    no account yet: open this first invitation to create one (1 use, 7 days)  link=https://….up.railway.app/invite/…

Ouvrir ce lien (ou le coller dans l'app, après avoir choisi ce serveur) et créer son compte. Le même lien revient à
chaque redémarrage tant qu'il n'a pas servi ; il disparaît des logs dès qu'un compte existe.

## Le groupe de modération

Un message signalé dans l'app est posté par bije_app dans le groupe de modération, à examiner sous 24 h. Une fois son
compte créé : dans l'app, créer un groupe dont on est le seul membre (« Modération »), puis dans un terminal du serveur
(section suivante) :

    /app/server moderation-group 'Modération'

Ses membres lisent les messages signalés : n'y mettre que les modérateurs. Pour agir : `/app/server reports`,
`/app/server delete-message <id>`, `/app/server remove-user '<nom>'` (`deploy/README.md`, « Signalements et
exclusions »).

## Inviter les autres

Il n'y a pas encore d'invitation depuis l'app. Avec la [CLI Railway](https://docs.railway.com/guides/cli), ouvrir un
terminal dans le serveur (`railway link` dans le projet, puis `railway ssh`) et y taper :

    /app/server invite 5 7      # 5 inscriptions, valables 7 jours

La commande affiche le lien `https://…/invite/<code>` à partager.

## Options

Toutes les variables sont décrites dans `server/README.md`. Celles qu'une communauté voudra souvent :

| Variable | Pour |
|---|---|
| `AI_PROVIDER=ollama`, `AI_URL`, `AI_MODEL` | Brancher une IA : un Ollama joignable depuis Railway, ou sur une machine de son tailnet (section suivante). Sans elle (`AI_PROVIDER=none`, le défaut de l'image), tout marche sauf l'IA : résumés, `@IA`, traductions. |
| `AI_TOKEN` | Le secret d'une porte filtrante devant cet Ollama (`deploy/README.md`). |
| `WHISPER_URL` | Transcrire les vocaux. Sans elle, les vocaux marchent, sans transcription. |
| `KLIPY_API_KEY` | La recherche de GIF. |
| `DISK_ALERT_GB` | Prévenir avant que le volume soit plein (défaut 12 Go : le baisser sous la taille du volume). |
| `VOICE_AUDIO_RETENTION_DAYS` | Effacer les fichiers audio des vocaux après N jours (transcriptions gardées). |

Les notifications push de l'iPhone (APNs) et d'Android (FCM) demandent les clés du compte développeur qui publie
l'app : un autre serveur ne peut pas les envoyer pour l'instant. Les notifications du site web (Web Push) marchent.

## Une IA sur une machine de son tailnet

L'image sait rejoindre un tailnet [Tailscale](https://tailscale.com), comme le serveur alwaysdata : `tailscaled` tourne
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
