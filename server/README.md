# Bije (bijsender) — serveur

## Lancer en local

    cp .env.example .env
    createdb bijsender
    cargo run

Les migrations s'appliquent au démarrage. Le serveur écoute sur `IP` et `PORT` quand les deux sont donnés (hébergeurs qui fournissent les deux),
sinon sur `BIND_ADDR`, sinon sur `0.0.0.0:PORT` quand seul `PORT` est donné (Railway, Docker), sinon sur
`127.0.0.1:8080`. `PUBLIC_URL` vaut par défaut `https://` + `RAILWAY_PUBLIC_DOMAIN` sur Railway, sinon
`http://localhost:8080`. Image Docker et Railway : [`deploy/railway.md`](../deploy/railway.md).

## Site web

Le serveur sert aussi le client web (`web/dist`, construit par `npm run build` dans `web/`) : variable
`WEB_DIR`, ou par défaut un dossier `web/` à côté de l'exécutable (c'est là que le paquet de mise en ligne
le place). Sans ce dossier, pas de site, l'API répond comme avant. Les routes de l'API restent prioritaires ;
une navigation de navigateur (`Accept: text/html`) vers une autre adresse reçoit `index.html`.

Le site envoie les en-têtes de sécurité de `web::SECURITY_HEADERS` (#312) : CSP, `Referrer-Policy: no-referrer`,
`X-Content-Type-Options: nosniff`, `Permissions-Policy` (micro seulement, pour les messages vocaux) et HSTS (certains
proxys d'hébergeur forcent le HTTPS sans l'envoyer). Toutes les réponses, API comprise, portent `nosniff`.

## Documentation de l'API

`GET /openapi.json` : la description OpenAPI 3.1 de toute l'API, générée depuis le code par utoipa, avec
`PUBLIC_URL` comme adresse et les exemples de `contract/fixtures/` intégrés ; lisible par n'importe quel site
(`Access-Control-Allow-Origin: *`), pour un outil comme Swagger Editor, Scalar, Postman ou un générateur de client.
`GET /docs/api` : la même description en page web, rendue par le serveur (`src/openapi/render.rs`), sans
JavaScript ni ressource extérieure (CSP `default-src 'none'`). Les deux sont publics.

Une route s'ajoute avec `#[utoipa::path(...)]` sur son handler (résumé, description, tag, réponses, sécurité ; les
paramètres de chemin et le corps sont lus dans ses extracteurs, un `Query<T>` se déclare dans `params(T)`) et
`.routes(routes!(handler))` dans `app.rs` : une route ajoutée avec `.route(…)` ne serait pas décrite, un test
l'interdit. Les structures envoyées ou reçues dérivent `utoipa::ToSchema` ; dans une réponse, un champ `Option`
toujours envoyé porte `#[schema(required = true)]`, et un champ `Option` omis quand il vaut `None`
(`skip_serializing_if`) porte `#[schema(nullable = false)]` : il n'est jamais `null`, un test l'impose. Les textes de
la description sont en anglais, comme le code. Ensuite : `UPDATE_OPENAPI=1 cargo test --lib openapi` régénère
`contract/openapi.json`, puis `npm run api:types` dans `web/` les types du web. Les tests qui la gardent juste, et
ceux des clients : `contract/README.md`.

## Créer une invitation

    cargo run -- invite 5 14     # 5 inscriptions, valable 14 jours

Affiche le lien `PUBLIC_URL/invite/<code>`.

Tant qu'aucun compte n'existe (un serveur neuf), le serveur écrit au démarrage une première invitation dans ses logs
(`no account yet: open this first invitation…`, 1 inscription, 7 jours), la même à chaque redémarrage tant qu'elle n'a
pas servi. Pas avec un `SETUP_CODE` réglé : le code fait le premier compte.

Le code d'installation `SETUP_CODE` vaut une invitation tant qu'aucun compte humain n'existe : `POST /auth/register`
(et `/auth/web/register`) l'accepte comme `invite_code`, puis plus jamais. Format : 16 caractères hexadécimaux en
minuscules (par exemple `3f9a0c7e12b45d86`, `openssl rand -hex 8`), celui des invitations, le seul que les apps
acceptent (`InviteCode.parse`) ; un autre code ne marche que depuis le navigateur, avec un `warn` au démarrage. Plus
court que 12 caractères, il est ignoré (`warn`). Il est comparé sans les espaces autour et en minuscules. Avec un code
réglé, le serveur n'écrit pas de première invitation dans ses logs. `GET /auth/setup` dit au site si le serveur est neuf et si un code est réglé. Spec :
`docs/superpowers/specs/2026-12-27-one-click-server-design.md`.

Chaque compte invite aussi depuis l'app (`POST /invites`, `GET /invites`, `DELETE /invites/{code}` : 1 à 20
inscriptions, 1 à 30 jours, 20 invitations en cours au plus par personne). `users.invited_by` retient l'auteur de
l'invitation utilisée ; un compte supprimé perd ses invitations en cours. `GET /auth/invite/{code}` (public, limité
comme l'inscription) dit à l'écran « Rejoindre » si un code est encore valable et qui l'a créé (`inviter_name`, `null`
pour `server invite`, la première invitation et le code d'installation), sans rien consommer.

## Modération (signalements, blocages)

Spec : `docs/superpowers/specs/2026-12-26-report-block-design.md` (#3). Pas de rôle d'administrateur dans l'app :
l'exploitant agit par ces commandes. Le premier compte humain d'un serveur sans groupe de modération reçoit un groupe
« Modération » (lui seul, administrateur), choisi comme groupe de modération, où bije_app explique son rôle ; un
échec est seulement écrit dans les logs.

    cargo run -- moderation-group "Modération"   # groupe où bije_app poste les signalements (sans argument : l'actuel ; off)
    cargo run -- reports                          # signalements non traités, du plus ancien au plus récent (« invité par … »)
    cargo run -- delete-message <id>              # retire le message (« Message supprimé »), signalements traités
    cargo run -- remove-user <nom>                # supprime le compte comme DELETE /users/me, signalements traités
    cargo run -- reset-password <nom ou id>       # mot de passe oublié : en affiche un nouveau, appareils gardés

Choisir le groupe de modération fait partie de l'installation. Ses membres lisent les messages signalés : il ne
contient que l'exploitant (et ses éventuels modérateurs), jamais d'autres personnes. Aucun autre groupe ne le remplace
(pas même celui de l'alerte disque) : sans lui, les signalements sont seulement enregistrés (table `reports`) et écrits
dans les logs (`warn`), et le serveur le rappelle par un `warn` à chaque démarrage. `delete-message` et `remove-user`
confirment dans ce groupe (« ✅ … ») ; si la confirmation ne peut pas y être postée, la commande réussit quand même
(un `warn` dans les logs). Lancées à côté du serveur, ces deux commandes écrivent en base et
envoient les notifications push, mais ne réveillent pas les WebSocket du serveur en marche : les apps ouvertes voient
le changement à leur prochaine synchronisation (la notification de la confirmation en déclenche une chez les
modérateurs).

## Administrateur et apparence du serveur

Spec : `docs/superpowers/specs/2026-12-27-multi-server-design.md` (plusieurs serveurs dans une app). Chaque serveur a
une pastille dans les apps : son logo, sinon l'initiale de son nom court sur sa couleur. Son administrateur
(`users.server_admin`, `server_admin` de `GET /users/me`) les choisit dans l'app, section « Mon serveur »
(`PATCH /server/info`, `PUT` et `DELETE /server/icon`) ; `GET /server/info` et `GET /server/icon` sont publics, et
chaque changement émet `server.updated` pour tout le monde. Le premier compte humain d'un serveur en est
l'administrateur ; la migration a donné le rôle au plus ancien compte humain d'une instance existante.

    cargo run -- admin "Léa"        # l'état ; « admin "Léa" on » le donne, « off » le retire (plusieurs possibles)

Le compte est cherché d'abord par id (un UUID valide), sinon par nom (sans tenir compte de la casse) ; plusieurs
comptes trouvés : refus, donner l'id. `PATCH /server/info` avec `name`, `short_name` ou `color` à `null` revient à la
valeur des variables ci-dessous.

Variables facultatives, valeurs de départ tant que l'administrateur n'a rien choisi : `SERVER_NAME` (défaut :
`OPERATOR_NAME`, sinon l'hôte de `PUBLIC_URL`), `SERVER_SHORT_NAME` (défaut : le premier mot du nom, 12 caractères au
plus), `SERVER_COLOR` (une des 8 couleurs `#2450ff #0f9f6e #e8710a #7c3aed #db2777 #0891b2 #ca8a04 #475569` ; une
autre est ignorée, avec un avertissement). Chaque notification (APNs, FCM, Web Push) porte `server` = `PUBLIC_URL`
sans `/` final ; une app qui calcule son badge (`computes_badge: true` à `POST /devices/push-token`) ne reçoit plus
`badge` par APNs. Les alertes APNs envoyées en direct portent `mutable-content: 1`, pour l'extension de notification
de l'app (sans effet sur une ancienne app).

## Pages de l'exploitant (confidentialité, assistance, conditions)

`/confidentialite.html`, `/support.html` et `/conditions.html` sont des modèles (`server/legal/`), inclus dans le
binaire et servis par des routes du serveur, avant le site web et même sans lui (#5, spec
`docs/superpowers/specs/2026-12-26-app-store-prep-design.md`, section 2). Variables :

- `OPERATOR_NAME` : qui exploite le serveur (personne ou association). Absente : « l'exploitant de ce serveur ».
- `OPERATOR_CONTACT` : une adresse e-mail (lien `mailto:`) ou une adresse `https://…` (lien) ; autre chose s'affiche
  tel quel. Absente : la phrase de contact disparaît et le serveur écrit un `warn` au démarrage.

Dans `.env`, entre apostrophes droites : `OPERATOR_NAME='Prénom Nom'`. Les valeurs sont échappées pour le HTML.
Marqueurs des modèles : `{{operator_name}}`, `{{operator_contact}}`, `{{server_url}}` (`PUBLIC_URL`), et les blocs
`{{#name}}…{{/name}}`, `{{#contact}}…{{/contact}}` (gardés si la variable est réglée), `{{^contact}}…{{/contact}}`
(gardé sinon). Tests : `cargo test --lib legal` et `cargo test --test legal_pages_test`.

## Serveur de démonstration

    cargo run -- demo-seed                    # comptes « Apple Review », « Camille », « Hugo », groupe « Les copains »…
    cargo run -- demo-seed --reset-passwords  # nouveaux mots de passe pour les trois comptes

Pour un serveur dédié à la démonstration (relecture de l'App Store), jamais la production. Idempotente ; affiche les
mots de passe générés ; ne touche pas au groupe de modération. Mode d'emploi : `deploy/README.md`, section Serveur de
démonstration.

## Derrière un proxy

La limitation de `/auth/register` et `/auth/login` (10 essais, puis 1 toutes les 6 s) se fait par
adresse client. Le serveur attend un proxy local qui se connecte depuis 127.0.0.1 et AJOUTE l'adresse
réelle du client à la fin de `X-Forwarded-For` (`<valeur envoyée par le client>, <client réel>`) ;
`X-Real-IP` est ignoré. Seule la dernière entrée de `X-Forwarded-For` est retenue
(plusieurs lignes d'en-tête comptent comme une seule liste), et seulement si la connexion TCP vient
du proxy local (127.0.0.0/8 ou ::1) ; sinon tous les en-têtes sont ignorés et l'adresse TCP sert de
clé. Une dernière entrée illisible retombe sur l'adresse TCP. Les adresses IPv6 sont regroupées par /64.
Chaque 429 de ces routes journalise sa clé au niveau info (`rate_limited key=<ip>`) : `deploy/verify.sh`
s'en sert pour prouver en direct que la clé est bien le client et pas 127.0.0.1.

## Migrations

`db::migrate` tolère les migrations déjà appliquées par une release plus récente (`set_ignore_missing`),
pour que le retour arrière redémarre. Règle : migrations additives uniquement, pas de DROP/RENAME dans
la même release (voir `deploy/README.md`).

## Santé et version

- `GET /health` : base, IA, `version` (identifiant de build, `dev` en local), `started_at`
  (démarrage du processus) et `push` (`relay`, `direct` ou `off`, section Push). 503 si la base ne répond pas ; l'IA en panne donne `degraded`, pas une erreur.
  Il interroge Ollama (2 s de délai) : un health check doit attendre au moins 3 s.
- `GET /health/live` : répond dès que le processus sert, sans toucher la base ni l'IA
  (pour la surveillance de l'hébergeur).
- `server version` : affiche l'identifiant de build, sans `.env` ni base.
- Toutes les réponses JSON portent `Cache-Control: no-store` ; les médias gardent leur cache long `immutable`.

## Arrêt

SIGTERM, SIGHUP (envoyé par certains hébergeurs au redémarrage) et SIGINT arrêtent proprement :
plus de nouvelles connexions, les requêtes en cours et les tâches de fond (réponses `@ia`, push) se
terminent pendant au plus `SHUTDOWN_GRACE_SECS` secondes (30 par défaut), puis le processus sort avec
le code 0. Les WebSockets sont coupés ; les clients se reconnectent.

## Tests

    cargo test
    cargo clippy --all-targets -- -D warnings

Le relais et `push-core/` ont leurs tests à part : `cd ../relay && cargo test && cargo test -p bije-push`.

Chaque test d'intégration crée une base `bijsender_test_*` sur `TEST_DATABASE_URL`
(par défaut `postgres://localhost/postgres`). Nettoyage : `./scripts/drop-test-dbs.sh`.

## Smoke test

Serveur lancé (`cargo run`), puis `./scripts/smoke.sh`. Il a besoin de `curl`, `jq` et de `cargo`
dans le `PATH` (il crée les invitations via `cargo run -- invite`). Il se termine par `SMOKE OK`.

## Stats de réactions

- `GET /conversations/{id}/leaderboard` (groupes ; 403 `not_member`, 404 pour une conversation à deux) :
  `{"since", "entries": [{"user_id", "score"}], "king_user_id"}`. Score = réactions reçues depuis la
  création du groupe (`since`), hors réactions sur ses propres messages, messages supprimés ou `system`, et hors bot.
- La conversation porte `king_user_id` (roi courant, `null` sinon). Recalcul après chaque réaction et
  toutes les 15 minutes ; un nouveau roi est annoncé par une ligne `system` au plus une fois par 24 h, sans push.
- `GET /users/me/stats?period=week|month|all` (défaut `week`, mois civil à l'heure de Paris) : reçues,
  données, période précédente (sauf `all`), fans, coups de cœur, emojis préférés, message star, couronnes.

## Groupes publics

- Une conversation de groupe porte `visibility` : `private` (défaut, entrée sur ajout par un admin) ou `public`.
  Un message direct est toujours privé. Création avec `visibility`, changement par le propriétaire (`PATCH`), annoncé par
  une ligne `system` sans push.
- `GET /conversations/public` : tous les groupes publics (titre, photo, description, nombre de membres humains,
  `is_member`), pour tout utilisateur connecté. `POST /conversations/{id}/join` : y entrer, comme un ajout par un
  admin (404 si le groupe n'est pas public). On y entre avec le `new_member_role` du groupe ; qui rejoint un groupe sans propriétaire en devient propriétaire et admin.
- La liste dit aussi, pour chacun, s'il est nouveau pour moi (`is_new` : devenu public depuis ma dernière visite,
  enregistrée par `PUT /conversations/public/seen`), la date du dernier message, les messages de chacune des 8
  dernières semaines (`activity`) et leur moyenne par mois. Événement `public_groups.changed` quand un groupe devient
  public ou privé (pour tous) ou après une visite (pour moi seul).
- Specs : `docs/superpowers/specs/2026-10-14-public-groups-design.md`, `…/2026-10-20-public-groups-discovery-design.md`.

## Bijoux

Des événements avec leur propre discussion (spec `docs/superpowers/specs/2026-10-20-bijoux-design.md`, issue #228,
migration `0027_bijoux.sql`, code dans `server/src/bijoux/`). Contrat : section « Bijoux » de l'API écrite.

- **Rappels** (`reminders.rs`) : une tâche d'une minute envoie « Demain » (18 h, heure de Paris, la veille, aux
  invités sans réponse) et « Dans 2 h » (aux « Je participe » et « Peut-être »). Pas de rappel si le Bijou a été
  créé trop tard ; un rappel hors de sa fenêtre est marqué fait sans être envoyé ; déplacer le Bijou les réarme.
  L'heure de Paris (heure d'été de l'UE) est calculée à la main, sans crate de fuseaux.
- **Détection** (`detect.rs`, `suggestions.rs`) : après un message texte, un filtre sans IA repère une réponse
  courte positive (« chaud », « moi », ☝…) à une proposition, ou une réaction positive (👍, ❤️…) posée sur elle
  depuis une app (`messages::toggle_reaction`, pas par un agent) ; l'IA (`AI_PROVIDER`, priorité basse) lit alors les 20
  derniers messages et, si c'est une sortie, l'auteur de la proposition (lui seul) reçoit une suggestion. Sans IA,
  aucune suggestion. Un candidat que l'IA n'a pas pu lire est réessayé chaque minute pendant 30 minutes. Cas de
  test : `contract/cases/bijou_detection.json`.
- **Agenda** (`feed.rs`) : `GET /agenda/{jeton}.ics` sert un fichier iCalendar écrit à la main (pas de crate), sans
  connexion ; le jeton (64 caractères hexadécimaux, stocké en clair dans `users.calendar_feed_token`) se lit avec
  `GET /me/calendar-feed` et se change avec `POST /me/calendar-feed/reset`. Exemple : `contract/fixtures/bijou_feed.ics`.
- **Bannière** : `POST /media` avec `purpose=banner` (1600 px au plus, vignette carrée de 200 px).

## IA

Spec : `docs/superpowers/specs/2026-12-28-ai-providers-design.md`. Toutes les demandes d'IA passent par l'AI SDK de
Vercel, dans un processus Node que le serveur lance et relance seul (`ai/README.md`). Il faut **Node 22.13 ou plus**, et
en développement une construction : `cd ai && npm ci && npm run build`, avec `AI_DIR=../ai/dist` dans `.env`.
`server ai-check` dit si ce programme démarre.

L'administrateur du serveur choisit le fournisseur, le modèle et la clé dans **Réglages › Mon serveur** sur le web ; ce
choix l'emporte sur les variables ci-dessous et ne demande pas de redémarrage. Sans IA (`AI_PROVIDER=none`, le défaut), la
messagerie est complète et l'IA répond « indisponible » (résumé : 503).

| `AI_PROVIDER` | Clé | Internet | Code |
|---|---|---|---|
| `anthropic`, `openai`, `google`, `mistral` | `AI_API_KEY` | recherche | oui, dans le bac à sable du fournisseur |
| `openrouter`, `gateway` (Vercel AI Gateway) | `AI_API_KEY` | recherche | non |
| `ollama` | `AI_TOKEN`, facultatif | lit les pages dont on donne le lien | non |
| `openai-compatible` | `AI_API_KEY`, facultatif | lit les pages dont on donne le lien | non |

**Un service extérieur ne lit un groupe que si l'un de ses admins l'a autorisé**, dans les infos du groupe sur le web, et
jamais une conversation à deux. Un modèle sur une machine à soi (`ollama`, ou `openai-compatible` sur un réseau privé)
n'est pas concerné. Les modèles « cloud » d'Ollama sont un service extérieur.

- `AI_MODEL` (défaut : le premier modèle proposé pour le fournisseur ; `llama3.1:8b` avec Ollama, `gemma4:31b` en
  production) : avec Ollama, le modèle doit être déjà présent.
- `AI_URL` (défaut `http://localhost:11434`) : `ollama` et `openai-compatible` (avec son `/v1`). En production, la porte
  filtrante de tourllm (`http://100.64.0.10:11435`), jointe via Tailscale.
- `AI_PROXY` (vide par défaut) : proxy HTTP utilisé **seulement** vers `AI_URL`, jamais vers un service extérieur. En
  production, `http://127.0.0.1:8301`, le proxy du Service Tailscale. Les variables `HTTP_PROXY` / `ALL_PROXY` de
  l'environnement sont ignorées ; APNs ne passe jamais par un proxy.
- `AI_TOKEN` (vide par défaut) : secret de la porte devant Ollama (`deploy/home/`), envoyé en `Authorization: Bearer`.
  En production, `AI_URL` vise la porte (port 11435) et ce secret est obligatoire. Il n'apparaît jamais dans les logs.
- `AI_WEB`, `AI_CODE` (défaut `true`) : l'accès à internet et l'exécution de code de `@ia`.
- `AI_DAILY_REQUESTS` (défaut 1000, 0 : sans limite) : demandes par jour (UTC) à un service extérieur. Un garde-fou contre
  une boucle : régler aussi un plafond de dépense chez le fournisseur.
- `AI_SETTINGS_KEY_PATH` (défaut `secrets/ai-settings.key`) : le fichier, créé au premier besoin (droits 600), qui ouvre la
  clé enregistrée dans « Mon serveur ». À sauvegarder à part de la base ; perdu, il faut ressaisir la clé.
- `AI_DIR` (défaut `ai/` à côté du binaire), `AI_NODE` (défaut `node`) : le programme, et le Node qui le lance.
- `AI_NUM_CTX` (défaut 16384) : taille de contexte en tokens, pour Ollama. Son défaut (4096) tronque les prompts longs sans prévenir.
  Avec la mémoire de l'IA, 32 768 est recommandé : les 40 derniers messages tiennent à côté d'une mémoire pleine, et un
  bloc de mise à jour porte au plus 24 000 caractères de messages (moins si le contexte est plus petit). Mesuré le 2026-10-15 sur la 4090 :
  gemma4:31b occupe 23,8 Go à 32 768, 100 % sur le GPU. À vérifier de nouveau si le modèle change.
- `AI_TIMEOUT_SECS` (défaut 120) : à augmenter pour un gros modèle sur une machine lente.
- `AI_CONCURRENCY` (défaut 1) : nombre de requêtes IA simultanées ; au moins 4 vers un service extérieur.
- `AI_QUEUE_TIMEOUT_SECS` (défaut 60) : attente maximale d'une place quand toutes sont prises.
  Au-delà, une mention reçoit « Trop de demandes en même temps, réessaie plus tard. » et un résumé une erreur 504 `ai_timeout`.
- « Demander à l'IA » (`POST /search/ask`) fait deux appels, chacun jusqu'à `AI_QUEUE_TIMEOUT_SECS` + `AI_TIMEOUT_SECS`
  (360 s au pire avec les défauts), et les apps attendent la réponse 400 s. Relever ces deux variables au-delà de
  2 × (60 + 120) s fera abandonner les apps avant que le serveur réponde : relever aussi le délai des clients.

Avec Ollama, le raisonnement est coupé (`think: false`, réponse seule) et le modèle reste chargé 30 minutes
(`keep_alive`).

## Messages vocaux

Spec : `docs/superpowers/specs/2026-10-12-voice-messages-design.md` (#14).

- `POST /media` avec `purpose=voice` : `.m4a` (AAC), 5 Mio et 5:05 au plus, stocké tel quel.
- Transcription par une tâche de fond (`src/transcription/worker.rs`) qui appelle `whisper-server`
  sur la tour par la porte Ollama : `WHISPER_URL` (ex. `http://<ip-tailscale>:11435/whisper/inference`),
  même `AI_PROXY` et `AI_TOKEN`. Sans `WHISPER_URL`, les vocaux marchent sans transcription (`/health`
  répond `"transcription": "off"`).
- `WHISPER_TIMEOUT_SECS` (défaut 300) : environ 25 s par minute de vocal sur la tour.
- `VOICE_AUDIO_RETENTION_DAYS` : vide ou 0 (défaut), les fichiers audio sont gardés ; sinon la tâche
  quotidienne efface ceux des vocaux plus anciens (transcription et résumé gardés, `GET /media/{id}` → 410).
- Médias orphelins (#147) : la tâche quotidienne efface ceux qu'aucun message, profil, groupe ou aperçu de lien
  n'utilise, créés il y a plus de 24 h, puis journalise la taille de `media/` (aussi dans `/health`, `media_bytes`).
- Alerte disque (#187) : `server alert-group <nom du groupe>` choisit le groupe (sans argument : le groupe
  actuel ; `off` : plus d'alerte ; un id si plusieurs groupes portent ce nom). Au-dessus de `DISK_ALERT_GB`
  (défaut 12, 0 : pas d'alerte) pour `DISK_ALERT_DIR` (défaut `$HOME`) plus la base (certains hébergeurs comptent les deux), l'IA écrit dans ce groupe (notification
  push comme pour tout message), puis une fois par semaine tant que l'espace reste au-dessus.
- Fixture de test : `tests/fixtures/voice-2s.m4a` (et sa version fragmentée), générée par `say`,
  `afconvert -f m4af -d aac@44100 -b 48000 -c 1` et `ffmpeg -movflags frag_keyframe+empty_moov`.

## Aperçu des liens

Sous un message qui contient un lien, le serveur ajoute une carte (image, site, titre, description) lue
dans les balises OpenGraph de la page (#121). La page est récupérée en arrière-plan, avec un client protégé
contre le SSRF : adresses IP publiques seulement (vérifiées après la résolution DNS et à chaque
redirection ; 6to4, Teredo et NAT64 local refusés), ports 80 et 443, 3 redirections, 5 s, HTML lu
jusqu'à `</head>` (2 Mio au plus), 5 Mio d'image (4096 px de côté, 64 Mio décodés au plus), 4 récupérations
simultanées. Cache par URL dans `link_previews` : 7 jours, 1 heure après un échec. Un échec ne remplace
jamais une carte déjà obtenue (elle reste, nouvel essai dans 1 heure) ; une image remplacée est supprimée.

Charge bornée (constantes de `server/src/link_preview/mod.rs`) : au plus 32 récupérations en cours ou en
attente sur tout le serveur (`MAX_PENDING_FETCHES`) et 20 nouvelles récupérations (URL absente du cache)
par auteur et par minute (`FETCHES_PER_AUTHOR_PER_MINUTE`, en mémoire). Au-delà, le message n'a pas de
carte, sans file d'attente.

- `LINK_PREVIEWS_ENABLED` (défaut `true`) : `false` coupe la fonction (aucune requête sortante).
- Les tests lèvent le filtre d'IP et de port (`link_previews_allow_private`, réglé seulement dans
  `Config::for_tests`, #302) pour viser un faux site sur `127.0.0.1`. Aucune variable d'environnement.

## Agents IA (MCP)

Chacun peut brancher son propre agent (claude.ai, Claude Desktop, Claude Code, ChatGPT, Cursor…) sur son
compte : le serveur est un serveur MCP distant à `{PUBLIC_URL}/mcp` (spec
`docs/superpowers/specs/2026-10-14-mcp-agents-design.md`, contrat : section 10 de l'API).

- **Brancher** : dans l'agent, ajouter l'adresse `https://bije.pariente.org/mcp` (claude.ai : Réglages →
  Connecteurs → connecteur personnalisé ; Claude Code : `claude mcp add --transport http bije
  https://bije.pariente.org/mcp`, puis `/mcp` pour se connecter). L'agent ouvre une page du serveur qui
  demande le nom et le mot de passe Bije et propose l'écriture (case cochée). Ensuite, l'agent est un
  appareil « Agent IA · … » de « Appareils connectés » : le révoquer coupe son accès.
- **Outils** : lecture (`list_conversations`, `get_unread`, `read_messages`, `search_messages`, sans jamais
  marquer comme lu) et écriture (`send_message`, `react`, `mark_read`), au nom de l'utilisateur. Les messages d'un agent portent `via_agent` (« via l'IA de … » dans les apps).
  Limites pour tous les agents d'une personne, comptées en base (`agent_actions`, gardées un jour) : 3 messages
  par heure dans une conversation, 5 conversations par heure, 20 messages par jour, 30 réactions par heure.
  `@ia` répond à un message envoyé par un agent.
- **Autorisation** : OAuth 2.1 intégré (PKCE S256 obligatoire, document de métadonnées du client ou
  inscription dynamique, scopes `bije.read` et `bije.write`). Jeton d'accès `bije_at_…` d'une heure, jeton de
  rafraîchissement qui change à chaque usage (90 jours). L'API REST refuse les jetons d'agent, `/mcp` refuse
  ceux des apps.
- **Protocole** : MCP `2026-07-28` (sans état) et les versions d'avant (`2025-11-25`, `2025-06-18`,
  `2025-03-26`), réponses JSON seulement, sans SSE ni session.
- `MCP_ENABLED` (défaut `true`) : `false` retire `/mcp`, `/oauth/*` et `/.well-known/oauth-*` (404).
- Essayer en local : `PUBLIC_URL=http://localhost:8080 cargo run`, puis `npx @modelcontextprotocol/inspector`
  sur `http://localhost:8080/mcp` (flux OAuth complet), ou Claude Code comme ci-dessus avec l'URL locale.

## Recherche de GIF (Klipy, #13)

Spec : `docs/superpowers/specs/2026-10-15-gif-design.md`. Les apps cherchent par `GET /gifs/trending` et
`GET /gifs/search`, lisent les aperçus par `GET /gifs/preview/{id}` et envoient par `POST /media` `purpose=gif` :
tout passe par le serveur, Klipy ne voit jamais l'utilisateur. Aucun filtre de contenu (`content_filter=off`) ;
le serveur ne demande que du WebP (`format_filter=webp`), en français, 24 par page, sans `customer_id`.
Le serveur ne journalise ni les textes cherchés ni les id (seulement les erreurs, sans leur URL).

- `KLIPY_API_KEY` : la clé Klipy. Absente : `/gifs/*` et `purpose=gif` répondent 503 `gifs_unavailable`, le reste
  marche. La clé de test permet 100 appels à l'API par heure (tendances, recherches, `items`, `share`) ; au-delà, 503
  jusqu'à l'heure suivante, les pages en cache restent servies. La clé de production, gratuite et sans limite, se
  demande sur le Partner Panel de Klipy si la clé de test ne suffit plus.
- Les fichiers de Klipy (aperçus, GIF envoyés) ne sont lus que sur `KLIPY_FILE_HOST` (`static.klipy.com`), en HTTPS,
  sans suivre de redirection (une redirection donne 503 `gifs_unavailable`).
- Cache en mémoire (`server/src/gifs/cache.rs`) : tendances 10 min, recherches 1 h (texte replié en minuscules),
  aperçus 1 h et 50 Mo. Un redémarrage le vide.
- 60 recherches par minute et par utilisateur (`SEARCHES_PER_USER_PER_MINUTE`), 429 `rate_limited` au-delà.
- `KLIPY_API_URL`, `KLIPY_FILE_HOST`, `KLIPY_ALLOW_PRIVATE` : **tests et e2e seulement** (un faux Klipy sur
  `127.0.0.1`, voir `server/tests/common/klipy.rs`). Jamais en production : avec un `PUBLIC_URL` en `https`,
  `KLIPY_ALLOW_PRIVATE=true` (comme `WEB_PUSH_ALLOW_ANY_ENDPOINT=true`) empêche le serveur de démarrer (#302).

Les GIF et WebP animés envoyés par les apps (`purpose=message`) ne sont pas ré-encodés : 15 Mo (taille reçue),
1 024 px de côté, 500 images et 400 millions de pixels au plus (`AnimatedLimits` dans `server/src/media/process.rs`).
Le serveur retire leurs métadonnées sans toucher aux images : blocs EXIF et XMP d'un WebP, extensions de commentaire et
d'application d'un GIF (sauf la boucle `NETSCAPE2.0` / `ANIMEXTS1.0`).

## Push

### Par le relais (#13)

Les clés d'Apple et de Google ne sont que chez l'éditeur de l'app : un serveur passe par le **relais des
notifications** (`relay/`, spec `docs/superpowers/specs/2026-12-27-push-relay-design.md`, contrat section 7d). Une app
récente envoie avec son jeton une clé publique X25519 (`push_key`, `key_id`, `POST /devices/push-token`) : le serveur
scelle le contenu de chaque notification pour cette clé (libsodium `crypto_box_seal`, vecteurs partagés
`contract/cases/push_seal.json`) et le relais l'envoie à Apple ou Google sans pouvoir le lire.

- `PUSH_RELAY_URL` : l'adresse du relais. Sans elle, la valeur par défaut `DEFAULT_PUSH_RELAY_URL` (`src/config.rs`),
  `https://push.bije.dev`, le relais du projet. Tant qu'il ne répond pas, un serveur qui a ses propres clés envoie en direct. `PUSH_RELAY_URL=off` coupe le relais.
  Une adresse en `http://` est acceptée (essais en local) avec un avertissement au démarrage.
- Au démarrage, une fois qu'il écoute, le serveur s'enregistre auprès du relais (`POST /v1/servers`) : le relais
  rappelle `<PUBLIC_URL>/.well-known/bije-relay/<nonce>` pour vérifier que la demande vient de lui. `PUBLIC_URL` doit
  donc être joignable depuis Internet. Le jeton reçu est gardé en base (table `push_relay`) ; refusé plus tard, le
  serveur se réenregistre. Échec : nouvel essai après 60 s, puis de plus en plus espacés (jusqu'à 1 h), log
  « push relay registration failed » ; pendant la minute qui suit un échec, les envois ne retentent pas
  l'enregistrement (ils échouent tout de suite, voir le repli).
- **Repli** : si l'envoi par le relais échoue pour une autre raison qu'un jeton d'appareil invalide (relais injoignable,
  enregistrement raté, refus d'Apple ou de Google, limite), et que le serveur a ses propres clés pour cette plateforme
  (pour Apple : `APNS_SANDBOX` égal à l'environnement de l'appareil), il envoie cette notification en direct, en
  clair, comme à une ancienne app. Un refus d'Apple ou de Google à ce repli n'efface pas le jeton.
- Un appareil sans `push_key` (ancienne version de l'app) reçoit ses notifications en direct, comme ci-dessous,
  seulement si le serveur a ses propres clés. Le serveur écrit au plus une fois par heure combien il en a envoyé
  (log « direct push sends (devices without push_key) ») : deux semaines sans cette ligne, on peut retirer ses clés.
- `GET /health` dit `push: "relay"`, `"direct"` (ses clés seulement) ou `"off"`.

### En direct (transition)

Sans `APNS_KEY_PATH`, pas d'envoi direct à l'iPhone et au Mac. Variables : `APNS_KEY_PATH`, `APNS_KEY_ID`,
`APNS_TEAM_ID`, `APNS_BUNDLE_ID`, `APNS_SANDBOX`. Android : `FCM_SERVICE_ACCOUNT_PATH`. Le code d'envoi est dans
`push-core/` (crate `bije-push`), partagé avec le relais.

- La clé `.p8` reste hors du dépôt, par exemple `~/.config/bije/AuthKey_<KEYID>.p8`.
- `APNS_SANDBOX=true` pour une app lancée depuis Xcode, `false` pour TestFlight et l'App Store.
  Attention : un environnement qui ne correspond pas au build fait répondre APNs `BadDeviceToken`, et le
  serveur efface alors le token de l'appareil (log `warn` « clearing invalid apns token » avec l'id de
  l'appareil). Sans push, pas de notification : vérifier ce réglage en premier.
- Un appareil est considéré en ligne (donc sans push) seulement s'il a envoyé une trame WebSocket dans les
  40 dernières secondes ; les clients envoient un `ping` toutes les 30 s.
