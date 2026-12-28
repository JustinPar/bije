# bije-relay : le relais des notifications

Un seul service envoie à Apple (APNs : iPhone, Mac) et à Google (FCM : Android) les notifications de **tous** les
serveurs Bije : lui seul a les clés de l'éditeur de l'app. Chaque serveur lui confie des notifications déjà chiffrées
pour l'appareil (libsodium `crypto_box_seal`) : le relais ne lit ni nom, ni conversation, ni texte. Sans base de
données, sans volume. Spec : `docs/superpowers/specs/2026-12-27-push-relay-design.md` (#13).

Le code d'envoi APNs et FCM est dans `push-core/` (crate `bije-push`), partagé avec le serveur.

## API

Erreurs : `{"error": "<code>", "message": "<texte>"}`.

- `POST /v1/servers` `{"public_url": "https://bije.example.org", "nonce": "<16 à 128 caractères A-Z a-z 0-9 - _>"}` :
  le relais appelle `<public_url>/.well-known/bije-relay/<nonce>` (sans suivre de redirection, 10 s au plus), qui doit
  répondre 200 avec le nonce. Puis 200 `{"token", "server", "issued_at"}` : un jeton de serveur signé (HMAC-SHA256 avec
  `RELAY_SECRET`, contenant `server` = `public_url` normalisée et la date), valable `RELAY_TOKEN_MAX_AGE_DAYS`.
  Rien n'est stocké. `public_url` : `https://<hôte>` seulement, port 443, sans chemin (un « / » final est toléré) ;
  l'hôte est gardé en minuscules, sans point final. Erreurs : 400 `bad_request` (autre adresse, nonce invalide), 403
  `challenge_failed` (message générique : la raison n'est que dans les journaux du relais), 403 `server_denied`, 429
  `rate_limited` (10 par minute et par adresse IP de l'appelant, puis 120 en tout, puis 6 par serveur).
- **Le défi n'appelle que des adresses publiques** : un résolveur DNS propre au relais écarte, au moment de la
  connexion, les adresses de bouclage, privées, link-local (dont 169.254.169.254), ULA (`fc00::/7`), partagées
  (CGNAT, `100.64.0.0/10`), multicast, de documentation et réservées, y compris une IPv4 dans une IPv6 (`::ffff:…`,
  NAT64, 6to4) ; une adresse IP écrite telle quelle dans `public_url` est vérifiée de même. Aucun proxy n'est utilisé.
- `POST /v1/push`, `Authorization: Bearer <jeton de serveur>` :
  `{"platform": "apns"|"apns_sandbox"|"fcm", "token": "<jeton de l'appareil>", "key_id": "<1 à 32 caractères>",
  "payload": "<boîte scellée, base64, 3072 caractères au plus>", "kind": "message"|"silent", "collapse_id": "<64 octets au plus>",
  "priority": "high"|"normal"}` (`kind` par défaut `message` ; `collapse_id` et `priority` facultatifs, priorité par
  défaut `high` pour un message, `normal` pour un silencieux). 204 si Apple ou Google a accepté. Erreurs : 401
  `invalid_server_token` (le serveur se réenregistre), 403 `server_denied`, 400 `bad_request`, 413 `payload_too_large`,
  429 `rate_limited`, 410 `invalid_device_token` (Apple `Unregistered` ou `BadDeviceToken`, Google `UNREGISTERED` : le
  serveur oublie le jeton), 502 `push_failed` (autre refus d'Apple ou de Google, raison dans `message`), 503
  `platform_unavailable` (pas de clés pour cette plateforme). `token` : 64 à 200 caractères hexadécimaux pour APNs,
  1 à 512 caractères ASCII visibles pour FCM (sinon 400). 429 `rate_limited` aussi au-delà de
  `RELAY_DEVICE_RATE_PER_MINUTE` notifications par minute pour un même jeton d'appareil.
- `GET /health` : `{"status": "ok", "apns": bool, "apns_sandbox": bool, "fcm": bool, "version"}`.

Ce que le relais construit :

- APNs, `message` (`apns-push-type: alert`) :
  `{"aps": {"alert": {"body": "Nouveau message"}, "mutable-content": 1, "sound": "default", "content-available": 1}, "key_id", "p"}`,
  `p` = `payload`. L'extension de notification de l'app déchiffre `p` et affiche le vrai texte.
- APNs, `silent` (`apns-push-type: background`, priorité 5) : `{"aps": {"content-available": 1}, "key_id", "p"}`.
- FCM : un message *data* `{"key_id", "p", "kind"}`, `android.priority` selon `priority`, `collapse_key` = `collapse_id`.

Les journaux ne gardent que le serveur, la plateforme et le résultat : jamais un jeton d'appareil ni un contenu.

## Variables

| Variable | Rôle |
|---|---|
| `RELAY_SECRET` | **Obligatoire**, 32 caractères au moins (`openssl rand -hex 32`). Signe les jetons de serveur : le changer oblige chaque serveur à se réenregistrer (automatique). |
| `APNS_KEY` | Le contenu de la clé `.p8` d'Apple (ou `APNS_KEY_PATH` : son chemin). Les retours à la ligne peuvent s'écrire `\n`. |
| `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_BUNDLE_ID` | L'id de la clé, l'équipe, l'identifiant de l'app. Le relais sert la production et le bac à sable (`apns_sandbox`). |
| `FCM_SERVICE_ACCOUNT` | Le JSON du compte de service Firebase (ou `FCM_SERVICE_ACCOUNT_PATH` : son chemin). |
| `RELAY_DENY` | Serveurs refusés, séparés par des virgules : un hôte (`spam.example.org`) ou une adresse (`https://spam.example.org`, dont seul l'hôte compte). Comparé à l'hôte normalisé (minuscules, sans point final) ; ses sous-domaines sont refusés aussi. |
| `RELAY_RATE_PER_MINUTE` | Notifications par minute et par serveur, compté par hôte normalisé (défaut 600, autant d'un coup). |
| `RELAY_DEVICE_RATE_PER_MINUTE` | Notifications par minute pour un même jeton d'appareil, tous serveurs confondus (défaut 60). |
| `RELAY_TRUST_PROXY` | `1` derrière un proxy (Railway) : l'adresse de l'appelant, pour la limite d'enregistrement, est le dernier saut de `X-Forwarded-For`. Sinon, l'adresse de la connexion TCP. |
| `RELAY_TOKEN_MAX_AGE_DAYS` | Durée de validité d'un jeton de serveur (défaut 180). |
| `PORT` | Port d'écoute (défaut 8080 ; Railway le donne). |
| `RELAY_ALLOW_HTTP` | Essais en local et tests seulement : accepte des serveurs en `http://`, sur tout port, et à une adresse privée ou de bouclage. Jamais en production. |
| `RUST_LOG` | Niveau des journaux (défaut `info`). |

Sans clés APNs ou FCM, le relais démarre quand même et répond 503 `platform_unavailable` pour cette plateforme.
Les clés ne vont jamais dans le dépôt.

## Déploiement

Image Docker à part, construite depuis la racine du dépôt :

    docker build -f Dockerfile.relay -t bije-relay .
    docker run -p 8080:8080 -e RELAY_SECRET=… -e APNS_KEY="$(cat AuthKey_XXXX.p8)" … bije-relay

Sur **Railway** : dans un projet (celui des serveurs ou un autre), « + New » › « GitHub Repo » › ce dépôt. Dans les
« Settings » du service : « Root Directory » vide (la racine du dépôt : l'image a besoin de `push-core/`), et
« Config-as-code » › « Railway Config File » = `/relay/railway.json`. Sans ce réglage, Railway lit le `railway.json` de
la racine et construit le serveur au lieu du relais. `relay/railway.json` donne `Dockerfile.relay`, le contrôle `/health`
et une seule instance, et ne reconstruit le relais que si `relay/`, `push-core/` ou `Dockerfile.relay` changent.
Ajouter les variables ci-dessus (avec `RELAY_TRUST_PROXY=1`), puis un domaine stable (« Networking » › domaine
personnalisé `push.bije.dev` pour le relais du projet ; chez Cloudflare, le CNAME en « DNS only ») : cette adresse est
écrite dans chaque serveur comme valeur par défaut de `PUSH_RELAY_URL` (`DEFAULT_PUSH_RELAY_URL`, `server/src/config.rs`),
la changer plus tard demande une mise à jour des serveurs. Un seul exemplaire suffit : la limite de débit est en mémoire, par instance.

## Tests

    cargo test                   # le relais (faux Apple et Google, faux serveur Bije pour le défi)
    cargo test -p bije-push      # le code d'envoi partagé
