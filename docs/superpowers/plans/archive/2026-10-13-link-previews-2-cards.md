# Aperçu des liens Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Sous un message qui contient un lien, une carte (image, site, titre, description) générée par le serveur à partir des balises OpenGraph de la page, identique sur iPhone/Mac, web et Android (#121, partie 2).

**Architecture:** Après l'envoi ou l'édition d'un message `text`, le serveur extrait la première URL (mêmes règles que les clients), consulte le cache `link_previews`, sinon va chercher la page avec un client HTTP protégé contre le SSRF, lit les métadonnées, passe l'image dans le pipeline médias (propriétaire : l'utilisateur IA `BOT_USER_ID`), rattache l'aperçu au message (`messages.link_preview_id`) et émet `message.updated`. Le message expose un champ optionnel `link_preview` calculé en SQL par une sous-requête ajoutée à `MESSAGE_COLUMNS`, donc présent partout (envoi, édition, historique, sync, snapshot). Les clients stockent ce champ et dessinent la carte sous le texte.

**Tech Stack:** Rust (axum 0.8, sqlx 0.8, reqwest 0.12, `scraper`), Swift (BijeKit, GRDB, SwiftUI, Nuke), Svelte 5 + TypeScript, Kotlin (Compose, SQLiteOpenHelper, Coil 3).

**Spec:** `docs/superpowers/specs/2026-10-13-link-previews-design.md` et l'issue #121 (décisions).

## Global Constraints

- Worktree `../bijesender-previews`, branche `feat/link-previews`, partie de `feat/bare-links` (partie 1, qui apporte `contract/cases/links.json`). Rebaser sur `origin/develop` quand la partie 1 est fusionnée.
- API par ajout : migration `server/migrations/0011_link_previews.sql` (après `0010_voice_messages.sql` ; `0009` est réservé aux personnalités de l'IA, #115) ; nouveau champ de message `link_preview` (objet ou `null`), documenté dans `docs/superpowers/research/2026-09-30-server-api.md` (§3, MessageDto) et présent dans **les quatre** fixtures qui contiennent des messages (`message.json` avec un objet, `messages_page.json`, `sync_events.json`, `sync_snapshot.json`), car `server/tests/contract/mod.rs` exige les mêmes clés.
- Forme exacte de `link_preview` (clés toujours présentes, `null` si inconnu) :
  ```json
  { "url": "https://www.exemple.fr/article", "site_name": "Exemple", "title": "Titre de la page",
    "description": "Début de la description.", "image_media_id": "d0000000-0000-4000-8000-000000000007",
    "image_width": 1200, "image_height": 630 }
  ```
  `link_preview` n'est non nul que si l'aperçu a le statut `ok` (au moins un titre). `image_*` sont `null` sans image. Les dimensions sont celles de l'image `full` stockée.
- Config : `LINK_PREVIEWS_ENABLED` (défaut `true`), `LINK_PREVIEWS_ALLOW_PRIVATE` (défaut `false`, **tests seulement** : lève le filtre d'IP et de port pour viser un faux site sur `127.0.0.1`). Ajoutés à `Config`, `Config::for_tests` (enabled `true`, allow_private `false`), `server/.env.example`, `deploy/deploy.env.example`.
- Limites : délai total 5 s par requête, connexion 3 s ; HTML lu jusqu'à `</head>`, 2 Mio au plus ; image 5 Mio, décodée avec `Purpose::LinkPreview` (4096 px de côté, 64 Mio d'allocation) ; 3 redirections ; 4 récupérations simultanées (sémaphore) ; titre 200 caractères, description 300, nom du site 100 (tronqués avec `…`). User-Agent `BijeBot/1.0 (+https://bije.pariente.org)`. Pas de cookies, `no_proxy()`.
- Cache : statut `ok` ou `empty` réutilisé 7 jours, `failed` 1 heure.
- Charge : `MAX_PENDING_FETCHES = 32` récupérations en cours ou en attente du sémaphore, sur tout le serveur ; `FETCHES_PER_AUTHOR_PER_MINUTE = 20` nouvelles récupérations (URL absente du cache) par auteur, en mémoire. Au-delà : pas de carte, log `debug`, pas de file d'attente. Les tests passent des limites réduites par `Previewer::with_limits`.
- Rafraîchissement : un échec ne remplace jamais une ligne `ok` (données gardées, nouvel essai après 1 heure) ; quand `image_media_id` change, l'ancienne image (ligne `media` et fichiers `full`/`thumb`) est supprimée si plus rien n'y renvoie.
- SSRF : en plus des plages privées, refus de 6to4 (`2002::/16`), Teredo (`2001::/32`), NAT64 local (`64:ff9b:1::/48`) et des préfixes de documentation (`2001:db8::/32`, `3fff::/20`).
- Clients : une carte ne s'affiche et ne s'ouvre que si son `url` commence par `http://` ou `https://` (casse indifférente). Règle dans BijeKit (`LinkPreviewDTO.webURL`), le kit Android (`LinkPreviewDto.webUrl`) et le web (`lib/logic/linkPreview.ts`).
- Code, commentaires, commits en anglais ; docs en français (U+00A0 avant `:` `;` `?` `!` dans `docs/fonctionnalites.md`). Commits terminés par `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- Vérifications : `cd server && cargo test && cargo clippy --all-targets -- -D warnings` ; `cd ios/BijeKit && swift test`, puis `cd ios && xcodegen generate && xcodebuild build -project Bije.xcodeproj -scheme Bije -destination 'generic/platform=iOS Simulator'` et `-scheme BijeMac -destination 'platform=macOS'` ; `cd web && npm test && npm run check` ; `cd android && ./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest :app:lintDebug`.
- **Tests UI Mac** : prennent la souris de Jérémy, ne pas les lancer sans son accord.

## Review Focus

- Page qui redirige vers `http://127.0.0.1`, `http://169.254.169.254` ou un nom qui résout vers une IP privée : aucune requête vers cette IP, pas de carte.
- Page énorme, lente, ou qui n'est pas du HTML (PDF, vidéo) : abandon dans les limites, pas de carte, le message reste intact.
- Message édité ou supprimé pendant la récupération : la carte ne s'attache pas à un texte qui ne contient plus l'URL, ni à un message supprimé.
- Image `og:image` absente, relative, en WebP ou cassée : carte sans image, jamais d'échec de la carte entière.
- Page en `windows-1252` / `iso-8859-1` (sites français anciens) : accents corrects dans le titre.

---

### Task 1: Extraction de la première URL (serveur)

**Files:**
- Create: `server/src/link_preview/mod.rs` (déclare les sous-modules), `server/src/link_preview/extract.rs`
- Modify: `server/src/lib.rs` (`pub mod link_preview;`)

**Interfaces:**
- Produces: `pub fn first_url(body: &str) -> Option<String>` (URL complète, `https://` ajouté aux liens sans schéma).

- [ ] Test unitaire dans `extract.rs` qui lit `../contract/cases/links.json` (chemin `concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/cases/links.json")`) et vérifie, pour chaque cas, `first_url(input) == links.first().url`. Plus des cas propres au serveur : bloc de code délimité par une ligne ```` ``` ```` ignoré ; `first_url("")` est `None`.
- [ ] Implémentation : lignes hors blocs ```` ``` ````, spans de code `` `…` `` ignorés (bornes de mot comme les clients), puis dans l'ordre d'apparition : lien markdown `[texte](http(s)://…)`, URL nue `http(s)://`, lien sans schéma (règles exactes de la spec §2, liste de TLD incluse). Retrait final de `.,;:!?'"`, d'une `)` non équilibrée, **et** de `*`, `_`, `~` (le serveur n'analyse pas les délimiteurs). Validation par `reqwest::Url::parse` avec un hôte.
- [ ] `cargo test link_preview::extract` vert, clippy propre, commit.

### Task 2: Récupération protégée et lecture des métadonnées (serveur)

**Files:**
- Create: `server/src/link_preview/fetch.rs`, `server/src/link_preview/parse.rs`, `server/tests/fixtures/link_preview/*.html` (ou constantes dans les tests)
- Modify: `server/Cargo.toml` (`scraper`)

**Interfaces:**
- Produces:
  - `pub fn is_public_ip(ip: IpAddr) -> bool`
  - `pub struct Fetcher` avec `pub fn new(allow_private: bool) -> Fetcher`, `pub async fn page(&self, url: &Url) -> Result<Page, FetchError>` (`Page { final_url: Url, html: String }`), `pub async fn image(&self, url: &Url) -> Result<Vec<u8>, FetchError>`.
  - `pub struct Meta { pub title: Option<String>, pub description: Option<String>, pub site_name: Option<String>, pub image_url: Option<Url> }` et `pub fn parse(html: &str, base: &Url) -> Meta`.

- [ ] Tests `is_public_ip` : refusés `127.0.0.1`, `10.1.2.3`, `172.16.0.1`, `192.168.1.1`, `169.254.169.254`, `100.64.0.1`, `0.0.0.0`, `224.0.0.1`, `255.255.255.255`, `::1`, `fc00::1`, `fe80::1`, `::ffff:127.0.0.1`, `::` ; acceptés `93.184.216.34`, `2606:4700::1111`.
- [ ] `Fetcher` : `reqwest::Client` avec `dns_resolver` maison (implémente `reqwest::dns::Resolve` via `tokio::net::lookup_host`, garde seulement les IP publiques, erreur si aucune ; reqwest se connecte aux adresses filtrées, ce qui couvre le DNS rebinding) ; URL avec hôte littéral IP vérifiée avant l'envoi ; `redirect::Policy::custom` (3 max, schéma `http`/`https`, port 80/443/aucun, IP littérale vérifiée) ; `timeout(5 s)`, `connect_timeout(3 s)`, `no_proxy()`, User-Agent. `allow_private = true` désactive les contrôles d'IP et de port. Lecture par `response.chunk()` jusqu'au plafond (au-delà : on garde ce qui est lu pour le HTML, échec pour l'image). `Content-Type` exigé : `text/html` ou `application/xhtml+xml` pour la page, `image/*` pour l'image. Décodage : `charset` de l'en-tête, sinon `<meta charset>` / `http-equiv` dans les 2 premiers Kio ; `windows-1252` et `iso-8859-1` décodés octet par octet (latin-1, plus la table 0x80-0x9F de windows-1252 pour `’` `€` `…` `œ`), sinon UTF-8 avec pertes.
- [ ] Tests `Fetcher` avec un faux site axum sur `127.0.0.1:0` : `Fetcher::new(false)` refuse ; `Fetcher::new(true)` lit la page ; page trop longue tronquée ; `Content-Type: application/pdf` refusé ; redirection vers `http://127.0.0.1` refusée avec `allow_private = false` (tester la politique sur une URL littérale) ; page en windows-1252 décodée.
- [ ] `parse` : `og:title` > `twitter:title` > `<title>` ; `og:description` > `twitter:description` > `meta[name=description]` ; `og:site_name` sinon hôte sans `www.` ; `og:image` (ou `og:image:secure_url`, `twitter:image`) rendu absolu par `base.join`, gardé seulement en `http(s)`. Espaces normalisés, troncature (200/300/100 + `…`). Tests sur trois pages HTML : complète OpenGraph, sans OpenGraph (repli), image relative.
- [ ] `cargo test` + clippy verts, commit.

### Task 3: Stockage, déclenchement, API (serveur)

**Files:**
- Create: `server/migrations/0011_link_previews.sql`, `server/tests/link_preview_test.rs`
- Modify: `server/src/link_preview/mod.rs`, `server/src/dto.rs`, `server/src/messages.rs`, `server/src/media/routes.rs`, `server/src/config.rs`, `server/src/state.rs` (+ construction dans `main.rs`/`app.rs` et `tests/common/mod.rs`), `server/.env.example`, `deploy/deploy.env.example`, `docs/superpowers/research/2026-09-30-server-api.md`, `contract/fixtures/{message,messages_page,sync_events,sync_snapshot}.json`, `server/README.md` (variables)

**Interfaces:**
- Consumes: `first_url`, `Fetcher`, `parse`, `Meta` (tâches 1-2).
- Produces: `MessageDto.link_preview: Option<sqlx::types::Json<LinkPreviewDto>>` (sérialisé comme l'objet ou `null`), `pub struct LinkPreviewDto { url, site_name, title, description, image_media_id: Option<Uuid>, image_width: Option<i32>, image_height: Option<i32> }`, `pub fn maybe_spawn(state: &AppState, message: &MessageDto)`.

- [ ] Migration :
  ```sql
  CREATE TABLE link_previews (
      id UUID PRIMARY KEY,
      url TEXT NOT NULL UNIQUE,
      status TEXT NOT NULL CHECK (status IN ('ok', 'empty', 'failed')),
      site_name TEXT,
      title TEXT,
      description TEXT,
      image_media_id UUID REFERENCES media(id) ON DELETE SET NULL,
      fetched_at TIMESTAMPTZ NOT NULL DEFAULT now()
  );
  ALTER TABLE messages ADD COLUMN link_preview_id UUID REFERENCES link_previews(id) ON DELETE SET NULL;
  ```
- [ ] `MESSAGE_COLUMNS` gagne une sous-requête corrélée (valable dans les `RETURNING` et les sous-requêtes `SELECT *` de `history` et `sync.rs`) :
  ```sql
  (SELECT json_build_object('url', lp.url, 'site_name', lp.site_name, 'title', lp.title,
          'description', lp.description, 'image_media_id', lp.image_media_id,
          'image_width', md.width, 'image_height', md.height)
     FROM link_previews lp LEFT JOIN media md ON md.id = lp.image_media_id
    WHERE lp.id = link_preview_id AND lp.status = 'ok') AS link_preview
  ```
  Vérifier chaque usage de `MESSAGE_COLUMNS` (liste : `messages.rs` 64, 72, 99, 202, 296, 310, 454 ; `sync.rs` 128) ; dans `sync.rs`, la sous-requête `m.*` expose bien `link_preview_id`.
- [ ] Suppression d'un message : `link_preview_id = NULL` en plus de `body = ''`, `media_id = NULL`.
- [ ] `authorize` des médias : ajouter `OR EXISTS (SELECT 1 FROM link_previews lp JOIN messages m ON m.link_preview_id = lp.id JOIN members mb ON mb.conversation_id = m.conversation_id WHERE lp.image_media_id = md.id AND mb.user_id = $2)`.
- [ ] `AppState` gagne `link_previews: Arc<link_preview::Previewer>` (`Fetcher` + `Semaphore::new(4)`), construit depuis la config.
- [ ] `maybe_spawn` (via `tasks::spawn_background("link_preview", …)`), appelé dans `post_message` après le commit quand `created` et `kind == "text"` (couvre humains et IA, pas les lignes `system`), et dans `edit` après `update_and_emit`. Ne fait rien si `LINK_PREVIEWS_ENABLED` est faux. Déroulé :
  1. `url = first_url(&message.body)`.
  2. `None` : si le message a un aperçu, `UPDATE messages SET link_preview_id = NULL WHERE id = $1 AND link_preview_id IS NOT NULL RETURNING …` puis `message.updated` ; sinon rien.
  3. `Some(url)` : ligne `link_previews` fraîche (règles de cache) réutilisée ; sinon, sous le sémaphore, `page` + `parse` (+ `image` puis `process_image(…, Purpose::Message)` en `spawn_blocking`, stockage `state.media.put`, `INSERT INTO media` avec `owner_id = BOT_USER_ID`) ; statut `ok` si un titre, `empty` sinon, `failed` sur erreur ; `INSERT … ON CONFLICT (url) DO UPDATE` (nouvel `id` seulement à la création). Échec d'image : statut `ok` sans image.
  4. `preview_id = Some(id)` si `ok`, sinon `None` ; `UPDATE messages SET link_preview_id = $2 WHERE id = $1 AND body = $3 AND deleted_at IS NULL AND link_preview_id IS DISTINCT FROM $2 RETURNING {MESSAGE_COLUMNS}` ; si une ligne revient, `message.updated` + `poke_conversation` (même forme que `update_and_emit`).
  Erreurs : `tracing::warn!` avec l'URL, jamais de panique, jamais d'erreur renvoyée au client.
- [ ] Tests d'intégration (`TestApp::spawn_with` avec `link_previews_allow_private = true`, faux site axum local) : envoi d'un message avec l'URL du faux site → `message.updated` dont `link_preview` a titre, description, site, image (attendre comme `wait_bot_messages`) ; l'image est lisible par un membre (`/media/{id}/thumb` 200) et refusée à un non-membre (403) ; deuxième message avec la même URL → aucune nouvelle requête au faux site (compteur) ; page sans titre → pas de carte ; édition qui retire l'URL → `link_preview` `null` ; suppression → `link_preview` `null` ; `allow_private = false` → pas de carte ; `LINK_PREVIEWS_ENABLED = false` → aucune requête ; message `system` jamais traité.
- [ ] Contrat : doc §3 (MessageDto + paragraphe « Aperçu des liens » : asynchrone, arrive par `message.updated`, image servie par `/media`), fixtures (objet de la forme ci-dessus dans `message.json`, `null` ailleurs), `cargo test` (dont `contract_test`) et clippy verts, commit.

### Task 4: iPhone/Mac

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Models/DTOs.swift`, `Store/Records.swift`, `Store/Schema.swift` (migration `v9-link-preview`, après `v8-voice` : colonne `linkPreview` texte JSON, puis `DELETE FROM meta WHERE key = cursor` comme les migrations précédentes), `ios/Bije/Design/MessageBubble.swift`
- Create: `ios/Bije/Design/LinkPreviewCard.swift`
- Test: `ContractFixturesTests.swift`, `DTODecodingTests.swift`, `SchemaMigrationTests.swift`, `StoreEventsTests.swift`

- [ ] `public struct LinkPreviewDTO: Codable, Equatable, Sendable { url: String; siteName, title, description: String?; imageMediaId: UUID?; imageWidth, imageHeight: Int? }` ; `MessageDTO.linkPreview: LinkPreviewDTO?` ; `MessageRecord.linkPreview` stocké en JSON (même mécanisme que `quickReactions`). Tests : décodage de `message.json` (valeurs exactes), message sans le champ → `nil`, migration, `message.updated` qui ajoute puis retire l'aperçu.
- [ ] `LinkPreviewCard` sous `MarkdownText` dans `MessageBubble.content` si le message n'est pas supprimé : image (`MediaImage(mediaId:, thumbnail: true, contentMode: .fill)`, rapport largeur/hauteur de l'image, hauteur max 180), puis nom du site (caption, secondaire), titre (subheadline semibold, 2 lignes), description (caption, 2 lignes, secondaire). Fond légèrement contrasté avec la bulle, coins arrondis, toucher → `openURL`. Accessibilité : un seul élément « Lien : {titre}, {site} ». Même vue sur Mac.
- [ ] `swift test`, builds iOS et Mac verts ; captures (simulateur iPhone ; Mac par captures de fixtures ou après accord de Jérémy) relues avec un œil de designer ; commit.

### Task 5: Web

**Files:**
- Modify: `web/src/lib/api/types.ts`, `web/src/ui/Bubble.svelte`, `web/src/lib/api/fixtures.test.ts`, `web/src/lib/sync/data.test.ts`
- Create: `web/src/ui/LinkPreviewCard.svelte`

- [ ] `export interface LinkPreview { url: string; site_name: string | null; title: string | null; description: string | null; image_media_id: string | null; image_width: number | null; image_height: number | null }`, `Message.link_preview?: LinkPreview | null`. Tests : la fixture a les champs ; `message.updated` remplace l'aperçu dans `Data`.
- [ ] Carte sous `<MarkdownView>` (même hiérarchie que l'iPhone), `<a href={url} target="_blank" rel="noopener noreferrer">` englobant, image `<img src="/media/{id}/thumb" loading="lazy" alt="">` avec `aspect-ratio`. Couleurs par les jetons existants (clair et sombre).
- [ ] `npm test && npm run check` verts ; capture Playwright du rendu relue ; commit.

### Task 6: Android

**Files:**
- Modify: `android/kit/.../model/Dtos.kt`, `store/Records.kt`, `store/Db.kt` (`VERSION = 5`, nouveau bloc `if (oldVersion < 5)` après celui des vocaux : `ALTER TABLE messages ADD COLUMN linkPreview TEXT` puis reset du curseur ; `SCHEMA` mis à jour, la table `messages` finit par `voice TEXT, linkPreview TEXT`), `app/.../ui/conversation/MessageBubble.kt`
- Create: `app/.../ui/conversation/LinkPreviewCard.kt`
- Test: `ContractFixturesTest.kt`, `DbMigrationTest.kt`, test du store sur `message.updated`

- [ ] `@Serializable data class LinkPreviewDto(val url: String, val siteName: String? = null, val title: String? = null, val description: String? = null, val imageMediaId: String? = null, val imageWidth: Int? = null, val imageHeight: Int? = null)`, `MessageDto.linkPreview: LinkPreviewDto? = null`, colonne JSON avec `BijeJson` (comme `quickReactions`).
- [ ] Composable `LinkPreviewCard` sous `MarkdownText` dans `Content` : `MediaImage(mediaId, thumbnail = true, contentScale = ContentScale.Crop)`, même hiérarchie que l'iPhone, clic → `LocalUriHandler.current.openUri(url)`, `testTag("linkPreview")`.
- [ ] `./gradlew :kit:testDebugUnitTest :app:testDebugUnitTest :app:lintDebug` vert ; capture émulateur (`Bije_API_36`) relue ; commit.

### Task 7: Vérification d'ensemble, docs, PR

- [ ] Serveur local avec `LINK_PREVIEWS_ENABLED=true`, envoi de vrais liens (un article de presse, YouTube, Wikipédia, un site sans OpenGraph, une page en windows-1252) : cartes vues sur les trois clients, captures relues.
- [ ] `docs/fonctionnalites.md` : ligne « Aperçu des liens : carte (image, site, titre, description) sous un message qui contient un lien », ✅ serveur, iPhone, Mac, web, Android.
- [ ] `server/README.md` : les deux variables. `CLAUDE.md` : ligne d'état (spec + plans #121).
- [ ] PR vers `develop` (« Closes #121 »), avec une phrase BIJE ; revue de branche complète avant de la proposer.
