# bijsender — Design v1

Date : 2026-09-30
Statut : en relecture

## 1. Intention

Une messagerie type WhatsApp, auto-hébergée, pour un groupe d'amis. Conversations 1-à-1 et groupes. La raison d'être : une IA intégrée qui peut résumer ce qu'un utilisateur n'a pas lu, et qui participe aux groupes quand on la mentionne.

**Contraintes choisies**
- iPhone uniquement en v1, appli native SwiftUI. Compte Apple Developer disponible.
- Serveur en Rust. Le ressenti « très rapide » est un critère explicite.
- Pas de chiffrement de bout en bout. TLS pour le transport, chiffrement du disque au repos. Le serveur lit les messages en clair, c'est ce qui rend l'IA possible.
- IA locale d'abord (Ollama sur une machine GPU chez l'auteur), derrière une interface qui permet de changer de fournisseur sans toucher au reste.
- Hébergement : appli sur un VPS avec domaine existant, Ollama joint en privé. Développement en local avec la même topologie en tête.

**Dimensionnement**
Une dizaine d'utilisateurs aujourd'hui. Aucun plafond structurel : le modèle de données, le protocole de synchronisation et le client tiennent jusqu'à quelques milliers d'utilisateurs actifs sur un seul VPS. Les éléments dimensionnés petit sont isolés derrière des traits pour être remplacés sans réécriture (voir section 9).

**Succès**
- L'appli s'ouvre instantanément et fonctionne hors ligne en lecture.
- Un message envoyé apparaît chez les autres en moins d'une seconde quand ils sont connectés, et en notification sinon.
- « Résume-moi ce que j'ai raté » produit un résumé utile en moins d'une minute avec le modèle local.
- Un ami peut être invité par lien et installé via TestFlight en cinq minutes.

## 2. Périmètre v1

**Dedans**
- Inscription par lien d'invitation (pas de numéro de téléphone)
- Messages texte, 1-à-1 et groupes, édition et suppression de ses propres messages
- Photos dans les messages
- Réponse à un message (citation)
- Réactions emoji
- Accusés de lecture et indicateur « en train d'écrire »
- Notifications push APNs
- Cache local, ouverture instantanée, hors ligne en lecture, envoi différé
- IA participante via `@ia` dans les groupes, visible par tous
- Résumé privé des non-lus, visible par le seul demandeur
- Sourdine par conversation

**Dehors**
- Messages vocaux, vidéos, stickers, GIF, sondages
- Appels audio et vidéo
- Recherche plein texte
- Messages éphémères
- (Android est devenu un client le 2026-10-06, #33 ; le web aussi, #68)
- Streaming des réponses IA, IA dans les conversations directes, questions libres sur l'historique, mémoire longue de l'IA
- Fédération, multi-serveur

## 3. Architecture d'ensemble

Un seul dépôt, trois processus.

**`server`** (Rust, un binaire, `axum` + `tokio`). API HTTP pour le requête-réponse (auth, envoi, upload, résumé) et une connexion WebSocket par appareil pour signaler les changements en temps réel. Tourne sur le VPS derrière Caddy qui gère le TLS.

**Postgres**, dans Docker Compose à côté du serveur. Source de vérité. Volume chiffré au repos.

**`ios`** (SwiftUI, iOS 17+). Cache local GRDB qui est la seule chose que l'UI lit. L'appli affiche le cache puis se resynchronise par curseur. Le WebSocket ne fait que signaler « il y a du nouveau ».

**IA** : un module du serveur derrière le trait `AiProvider`. Première implémentation Ollama, jointe en HTTP via réseau privé. Si Ollama est injoignable, la messagerie fonctionne et l'IA répond « indisponible ».

**Push** : le serveur parle directement à APNs via le crate `a2` avec une clé `.p8`.

Pas de Redis, pas de file de messages externe, pas de fédération. L'état éphémère (connectés, en train d'écrire) vit dans le processus, derrière un trait.

**Dépendances Rust principales** : `axum`, `tokio`, `tower-http`, `tower_governor`, `sqlx` (Postgres), `serde`, `argon2`, `a2`, `reqwest`, `image`, `tracing`, `uuid`, `time`.

**Dépendances Swift** : `GRDB` (cache local), `Nuke` (images). Rien d'autre.

## 4. Modèle de données

Identifiants UUID générés côté serveur. Horodatages en UTC.

**`users`** : `id`, `display_name`, `avatar_media_id`, `password_hash` (argon2id), `kind` (`human` | `bot`), `created_at`. L'IA est un user `bot` : mentionnable, affichable comme membre, ses messages sont des messages normaux.

**`invites`** : `code`, `created_by`, `uses_left`, `expires_at`. Seul mode d'inscription.

**`devices`** : `id`, `user_id`, `apns_token` (nullable), `session_token_hash` (SHA-256 du jeton opaque), `last_seen_at`. Un user peut avoir plusieurs appareils. Révoquer un appareil = supprimer la ligne.

**`conversations`** : `id`, `kind` (`direct` | `group`), `title`, `avatar_media_id`, `description`, `ai_instructions` (texte facultatif, réglé par un admin, voir `2026-10-12-group-description-ai-instructions-design.md`), `created_at`. Unicité de la paire garantie pour les directs par une colonne `direct_key` (les deux ids triés, concaténés) avec contrainte unique.

**`members`** : `conversation_id`, `user_id`, `role` (`admin` | `member`), `joined_at`, **`last_read_seq`**, `muted_until`. `last_read_seq` est la position de lecture : elle alimente le badge et le résumé IA.

**`messages`** : `id`, `conversation_id`, **`seq`** (entier croissant par conversation, sans trou), `author_id`, `kind` (`text` | `image` | `system`), `body`, `media_id`, `reply_to_id`, `client_id` (idempotence, unique par auteur), `created_at`, `edited_at`, `deleted_at`. Édition et suppression sont des mises à jour en place, jamais des effacements physiques. Un message supprimé garde sa ligne avec `body` vidé et `deleted_at` renseigné.

Non lu pour un membre = `seq > last_read_seq`.

**`reactions`** : `message_id`, `user_id`, `emoji`, `created_at`. Unique sur le trio.

**`media`** : `id`, `owner_id`, `mime`, `size`, `width`, `height`, `path`, `thumb_path`, `created_at`. Fichiers sur disque, pas en base.

**`events`** : `id` (bigserial global), `conversation_id`, `type`, `payload` (JSON), `created_at`. Journal de tout changement visible. Types : `message.new`, `message.updated`, `reaction.set`, `reaction.unset`, `read.updated`, `conversation.updated`, `member.added`, `member.removed`. Rétention 90 jours.

**`ai_requests`** : `id`, `user_id`, `conversation_id`, `kind` (`mention` | `summary`), `from_seq`, `to_seq`, `model`, `prompt`, `response`, `status` (`pending` | `done` | `failed`), `error`, `duration_ms`, `created_at`. Traçabilité de chaque appel IA. Depuis #301 (migration `0039`), `prompt` reste vide et `response` nulle : le journal ne garde aucun texte, et ses lignes sont effacées après 30 jours.

**Chiffrement.** Volume disque chiffré côté VPS. Contenu des messages en clair en base pour permettre plus tard la recherche. Le chiffrement applicatif d'une colonne reste possible ultérieurement.

## 5. Protocole client-serveur

**Authentification.** Login par nom et mot de passe. Le serveur renvoie un jeton opaque de 256 bits aléatoires, stocké haché en base et lié à l'appareil. Envoyé dans `Authorization: Bearer` et dans la poignée de main WebSocket. Pas de JWT.

**Endpoints HTTP (JSON)**
- `POST /auth/register` (code d'invitation, nom, mot de passe) → jeton
- `POST /auth/login`, `POST /auth/logout`
- `POST /devices/push-token`
- `GET /sync?since=N` → `{ events: [...], cursor: M, has_more: bool }`. Lots de 500. `since=0` renvoie l'état complet (conversations, membres, derniers messages).
- `POST /conversations`, `PATCH /conversations/:id`, `POST /conversations/:id/members`, `DELETE /conversations/:id/members/:user_id`
- `POST /conversations/:id/messages` (`client_id`, `kind`, `body`, `media_id`, `reply_to_id`), `PATCH /messages/:id`, `DELETE /messages/:id`
- `PUT /conversations/:id/read` (`seq`)
- `PUT /messages/:id/reactions/:emoji`, `DELETE /messages/:id/reactions/:emoji`
- `POST /media` (multipart) → `{ id, width, height, size }` ; `GET /media/:id`, `GET /media/:id/thumb`
- `POST /conversations/:id/ai/summary` → `{ summary, from_seq, to_seq, model }`
- `GET /health`

**Idempotence.** Chaque envoi porte un `client_id` généré par le client. Si le serveur le reconnaît pour cet auteur, il renvoie le message existant sans le dupliquer.

**WebSocket**
- Serveur → client : `poke` (il y a du nouveau, fais un `sync`), `typing` (`conversation_id`, `user_id`), `presence` (`user_id`, `online`)
- Client → serveur : `typing` (`conversation_id`), `ping` toutes les 30 s

Les données persistantes passent uniquement par `/sync`, jamais par le WebSocket. Un seul chemin de vérité, pas de doublon ni d'événement manqué à la reconnexion.

**Erreurs.** Réponse JSON uniforme `{ error: { code, message } }` avec code stable : `invalid_invite`, `invalid_credentials`, `not_member`, `not_admin`, `not_author`, `media_invalid`, `media_too_large`, `ai_unavailable`, `ai_timeout`, `sync_reset`, `rate_limited`, `internal`.

## 6. Client iOS

Projet Xcode, SwiftUI, iOS 17 minimum.

**Quatre couches, dépendance à sens unique : UI → Store ← SyncEngine → Network.**

- **`Network`** : client HTTP typé sur `URLSession`, `SocketClient` sur `URLSessionWebSocketTask` avec reconnexion à backoff exponentiel. Derrière un protocole Swift pour être remplacé en test.
- **`Store`** : GRDB. Tables miroir (`conversations`, `members`, `messages`, `reactions`, `users`) plus `outbox` (envois en attente) et `meta` (curseur de sync, session).
- **`SyncEngine`** : à l'ouverture, à chaque `poke`, au retour du réseau, à chaque push reçu : `GET /sync?since=curseur`, application des événements en une transaction GRDB, avance du curseur. Vide l'outbox dans l'ordre. Sur `sync_reset`, purge et refait `since=0`.
- **`UI`** : vues SwiftUI qui observent le Store via `ValueObservation`. Aucune vue n'appelle le réseau.

**Envoi optimiste.** Le message est écrit dans GRDB avec statut `pending` et un `client_id`, affiché immédiatement, envoyé par l'outbox. Au retour, la ligne reçoit `seq` et id serveur. Échec définitif seulement sur 4xx, statut `failed` avec bouton réessayer. Les photos suivent le même chemin avec upload préalable et barre de progression.

**Liste de messages.** `ScrollView` + `LazyVStack` inversé, pagination vers le haut depuis GRDB par tranches de 50. Miniatures via Nuke, pleine résolution à l'ouverture. Repli `UICollectionView` uniquement si mesuré nécessaire.

**Écrans**
- Onboarding : lien d'invitation, nom, mot de passe
- Liste des conversations : dernier message, badge non-lus, avatar
- Conversation : messages, réponse par glissement, réactions par appui long, édition et suppression, typing, bouton « Résumer ce que j'ai raté » quand il y a au moins 10 non-lus
- Détails de conversation : membres, ajout, renommage, sourdine, quitter
- Nouvelle conversation
- Réglages : profil, avatar, appareils, déconnexion

**Push.** Affiche le texte fourni par le serveur. Si l'appli est ouverte, déclenche un `sync`. Pas de Notification Service Extension.

**Position de lecture.** Quand le dernier message est visible à l'écran, `PUT /read` avec le `seq`, regroupé (au plus un appel par seconde par conversation).

**Hors ligne.** Lecture complète du cache, outbox, bannière « hors ligne » après 5 s sans succès réseau.

## 7. IA

**Interface**

```rust
#[async_trait]
pub trait AiProvider: Send + Sync {
    async fn complete(&self, req: AiRequest) -> Result<AiResponse, AiError>;
    fn model_name(&self) -> &str;
}

pub struct AiRequest { system: String, messages: Vec<AiMessage>, max_tokens: u32 }
pub struct AiMessage { role: Role, content: String }
pub struct AiResponse { content: String }
pub enum AiError { Unavailable, Timeout, Malformed(String) }
```

Fournisseur choisi par configuration : `AI_PROVIDER=ollama`, `AI_URL`, `AI_MODEL`, `AI_CONCURRENCY`, `AI_TIMEOUT_SECS`. Ajouter Claude ou OpenAI = une nouvelle implémentation du trait et une variable d'environnement.

> Remplacé le 2026-12-28 : tous les fournisseurs passent par l'AI SDK, et une mention peut chercher sur internet et
> exécuter du code (`2026-12-28-ai-providers-design.md`).

**`OllamaProvider`** : appelle `/api/chat` via `reqwest`. Timeout 120 s. Concurrence limitée par sémaphore (`AI_CONCURRENCY`, 1 par défaut), les autres attendent. Injoignable → `Unavailable` immédiat.

**Chaque demande est une ligne `ai_requests`** créée en `pending`, puis `done` ou `failed`. Elle dit qui, quand, quel type, combien de temps et comment ça s'est terminé, jamais le texte envoyé ni la réponse (#301) : un prompt contient les messages des gens, qui ne doivent pas survivre à leur suppression. Effacée après 30 jours (`ai::REQUEST_RETENTION_DAYS`, rétention quotidienne).

**Mode 1 : participante.** Le user `ia` est membre des groupes où on l'a ajoutée. Sur un message contenant `@ia` dans un groupe où elle est membre, le serveur enregistre le message puis lance une tâche de fond :
1. Diffuse `typing` du bot
2. Contexte : les 40 derniers messages formatés `Nom: texte` avec date, liste des membres, message système décrivant le groupe et le ton
3. Appel `AiProvider`
4. Poste la réponse comme message ordinaire de `ia`, en `reply_to` du message déclencheur

Pas de mémoire au-delà des 40 messages, pas d'outils.

**Personnalités (2026-10-12).** En plus de `ia`, neuf comptes `bot` à personnalité marquée (`@iavener`, `@iada`…), ajoutés aux groupes comme des membres, suivent le même mode 1 avec leur propre consigne. Détails : `docs/superpowers/specs/2026-10-12-ai-personas-design.md`.

**Mode 2 : résumé privé.** `POST /conversations/:id/ai/summary` :
1. Lit `last_read_seq` du demandeur, prend les messages après, plafonnés à 300 (les plus récents)
2. Si plus de 300 non-lus : résumé par tranches de 300 puis fusion des résumés
3. Message système : résumé en français, deuxième personne, par sujets, cite qui a dit quoi, met en avant décisions et questions adressées au demandeur
4. Réponse dans le HTTP. Rien n'est posté dans la conversation.

Le résumé n'avance pas la position de lecture. Aucun résumé si zéro non-lu (`400`).

## 8. Push et médias

**APNs.** Crate `a2`, clé `.p8` (Key ID, Team ID, bundle id). À chaque nouveau message, tâche de fond :
1. Membres sauf l'auteur, sauf `muted_until` dans le futur, et leurs appareils
2. Ignore les appareils connectés en WebSocket
3. Une notification par appareil : titre = expéditeur (ou « Expéditeur dans Groupe »), corps = texte ou « 📷 Photo », `thread-id` = id de conversation, badge = total des non-lus
4. Sur `Unregistered` ou `BadDeviceToken`, suppression du token

Réactions et lectures ne notifient pas. Sur `PUT /read`, notification silencieuse (`content-available`) aux autres appareils du même user pour le badge.

**Médias.** Images uniquement. `POST /media` multipart :
1. Limite 20 Mo, JPEG, PNG, HEIC
2. Conversion en JPEG, suppression EXIF (GPS inclus), version plafonnée à 2048 px et miniature 400 px via `image`
3. Stockage disque dans un volume, chemin dérivé de l'UUID
4. Retour id, dimensions, taille

Lecture authentifiée, réservée aux membres de la conversation où le média est référencé (ou au propriétaire tant qu'il n'est pas référencé). `Cache-Control` long, contenu immuable. Avatars : même chemin, miniature carrée 200 px.

Stockage derrière un trait `MediaStore` (implémentation disque local) pour permettre S3 plus tard.

## 9. Sécurité, déploiement, dimensionnement

**Exposition.** Port 443 uniquement, tenu par Caddy (Let's Encrypt automatique). Postgres sur le réseau Docker interne. Serveur Rust sur `localhost`.

**Ollama.** Tailscale sur le VPS et la machine GPU, appel par adresse Tailscale. Rien d'exposé côté maison. Si Ollama passe derrière un domaine, seule `AI_URL` change.

**Auth.** argon2id pour les mots de passe. Jetons hachés en base. Limitation `tower_governor` sur `/auth/*` : 10 par minute par IP. Invitations à expiration et usages limités.

**Autorisation.** Vérification d'appartenance avant toute action sur une conversation. Admins seuls pour ajouter, retirer, renommer ; un propriétaire par groupe, que personne ne retire (voir `2026-10-14-group-owner-roles-design.md`). Édition et suppression réservées à l'auteur. Règles centralisées dans un module `authz`.

**Chiffrement au repos.** Disque ou volume chiffré côté hébergeur. Sauvegardes chiffrées avec `age` avant de quitter le VPS.

**Configuration.** Variables d'environnement, `.env` non commité, `.env.example` documenté : `DATABASE_URL`, `APNS_KEY_PATH`, `APNS_KEY_ID`, `APNS_TEAM_ID`, `APNS_BUNDLE_ID`, `APNS_SANDBOX`, `AI_PROVIDER`, `AI_URL`, `AI_MODEL`, `AI_CONCURRENCY`, `AI_TIMEOUT_SECS`, `MEDIA_DIR`, `PUBLIC_URL`.

**Déploiement.** `docker-compose.yml` : `caddy`, `server`, `postgres`. Image multi-stage, binaire release. Déployer = `git pull && docker compose up -d --build`. Migrations `sqlx` au démarrage. Pas de CI/CD en v1.

**Sauvegardes.** Cron nocturne : `pg_dump` compressé + archive du volume médias, chiffrés `age`, poussés vers un stockage externe. Rétention 30 jours. Une restauration testée avant de considérer que ça marche.

**Développement local.** Override Compose qui ne lance que Postgres. Serveur en `cargo run`. Ollama sur le réseau local. iOS en simulateur vers `localhost`. Push testé sur iPhone réel via TestFlight.

**Observabilité.** `tracing` en JSON. `GET /health` vérifie Postgres et Ollama.

**Dimensionnement.** Dimensionné petit aujourd'hui, isolé pour grandir :
- État éphémère en mémoire derrière `PresenceStore` (remplaçable par Redis pour du multi-instance)
- Concurrence IA par `AI_CONCURRENCY`
- Médias derrière `MediaStore`
- Un Postgres sans réplique

## 10. Tests et gestion des erreurs

**Serveur**
- Unitaires sur la logique pure : construction du contexte IA, plafond et découpage, calcul des non-lus, règles `authz`.
- Intégration sur Postgres jetable par test via `axum` en mémoire : inscription par invitation, idempotence `client_id`, `sync` exact après curseur, lecture et badge, suppression produisant `message.updated`.
- Doubles : `FakeAiProvider` (réponse fixe, enregistre l'entrée), `FakePushSender` (accumule). Vérifient que `@ia` déclenche et poste, que l'auteur n'est pas notifié, qu'un appareil connecté ne reçoit pas de push.

**Client**
- Unitaires sur `SyncEngine` et `Store` avec GRDB en mémoire et client HTTP factice : application d'événements, rejeu de l'outbox, `message.updated` sur message inconnu (ignoré), `sync_reset`.
- Un test UI de fumée : inscription, envoi, affichage.

**Erreurs**
- Réseau client : jamais bloquant. Backoff 1 s → 60 s. Bannière hors ligne après 5 s. Échec définitif d'un envoi seulement sur 4xx.
- Serveur : `AppError` typé → JSON avec code stable et statut HTTP. 5xx logués avec trace, 4xx en avertissement. Panique dans une tâche de fond capturée et loguée.
- IA : `Unavailable` → `ai_unavailable`, client affiche « L'IA est hors ligne ». `Timeout` → `ai_timeout`, client propose de réessayer. `Malformed` en mode participant → message « Je n'ai pas réussi à répondre » posté pour ne pas laisser un typing fantôme. Statut et erreur dans `ai_requests`.
- Push : échecs logués et ignorés, token invalide supprimé, pas de réessai.
- Médias : 4xx explicite avant traitement si trop gros ou type refusé ; `media_invalid` si décodage impossible.
- Sync : curseur plus ancien que la rétention → `sync_reset`, le client refait `since=0`.

**Non testé en v1** : charge, concurrence massive, performances du scroll (mesurées à la main avec Instruments sur quelques milliers de messages générés).

## 11. Structure du dépôt

```
bijsender/
  server/          # crate Rust
  ios/             # projet Xcode
  deploy/          # docker-compose.yml, Caddyfile, scripts de sauvegarde
  docs/superpowers/specs/
  docs/superpowers/plans/
```
