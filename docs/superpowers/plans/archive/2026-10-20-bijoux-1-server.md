# Bijoux, plan 1 : serveur. Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Le serveur gère les Bijoux (événements avec leur propre discussion) de bout en bout : création, fiche, réponses, invitations, cartes dans les conversations, partage, modification, annulation, rappels, suggestion « Qui est chaud ? » par filtre puis Gemma, agenda Bije abonnable (`.ics`), lecture par l'IA et les agents MCP ; l'API et le contrat sont prêts pour les quatre clients du plan 2.

**Architecture:** Un module `server/src/bijoux/` découpé par responsabilité : `rules.rs` et `text.rs` (règles et textes français, purs, testés par `contract/cases/bijoux.json`), `store.rs` (lignes, visibilité, réponses et appartenance à la discussion, événement `bijou.changed`), `discussion.rs` (le groupe dédié, branché dans `conversations.rs`), `cards.rs` (messages `kind: "bijou"`), `routes.rs` (routes `/bijoux`), `notify.rs` (notifications par utilisateur, nouvelle fonction publique de `push::fanout`), `reminders.rs` (tâche de la minute), `detect.rs` (filtre et prompt Gemma, purs, testés par `contract/cases/bijou_detection.json`), `suggestions.rs` (candidats, appel Gemma, routes) et `feed.rs` (agenda iCalendar écrit à la main). La carte d'un message est construite en SQL (`message_bijou`, comme `message_poll`) sous sa forme partagée, puis complétée pour le lecteur (`attach_for_reader`, comme `attach_my_votes`).

**Tech Stack:** Rust (axum 0.8, sqlx 0.8 / Postgres, tokio, serde_json, time 0.3), Ollama `/api/chat` (sortie JSON structurée, `AiRequest.format`), iCalendar RFC 5545.

**Spec:** `docs/superpowers/specs/2026-10-20-bijoux-design.md`

## Global Constraints

- **Avant de commencer** : `df -h /` (plus de 20 Go libres, sinon faire de la place ou prévenir), copie de travail sur une branche `feat/bijoux-server` partie de `origin/develop`. Avant d'ouvrir la PR : `git fetch origin && git merge origin/develop`, retester. La PR vise `develop` ; ne jamais pousser sur `develop` ni `main`, ne jamais fusionner sans demande explicite pour cette PR. La description de PR contient une phrase BIJE inventée pour les Bijoux.
- **Migration** : `server/migrations/0027_bijoux.sql`. `0026` appartient à #226, pas encore fusionnée. Tâche 1, étape 1 : vérifier les numéros sur `origin/develop` et prendre le suivant libre (renuméroter partout dans ce plan). Migration **additive** seulement (`deploy/README.md`, retour arrière).
- Aucune nouvelle crate (ni `regex`, ni fuseau horaire, ni iCalendar) : heure de Paris, filtre et `.ics` écrits à la main.
- Nom produit **Bijou** / **Bijoux** dans les textes ; `bijou`, `bijoux` dans le code.
- Champs : nom **1 à 80** caractères (après trim, `chars().count()`) ; début obligatoire, **entre maintenant et 2 ans** ; fin facultative, **après le début, 7 jours au plus après** ; lieu **200** au plus ; description **2000** au plus (blanc = absent) ; `visibility` `private` (défaut) ou `public` ; `guests_can_invite` (défaut `false`, sans effet pour un Bijou public) ; `client_id` 1 à 64.
- Statuts de réponse : `invited`, `going`, `maybe`, `declined`. Membres de la discussion = `going` + `maybe` (plus l'IA `ia`, voir tâche 5). Organisateurs = admins humains de la discussion ; propriétaire du Bijou = `owner_user_id` de la discussion, toujours synchronisés.
- Un Bijou est **passé** quand `ends_at` est passé, ou, sans fin, **6 h** après `starts_at`. Annulé ou passé : plus de réponse ni d'invitation ni de modification, **409 `bijou_closed`**.
- Voir un Bijou : public, ou une ligne de réponse existe pour moi (organisateurs compris, « Non » compris). Invisible ou inconnu : **404 `not_found`** sur toutes les routes `/bijoux/{id}` (choix de ce plan, voir « Décisions »).
- Textes écrits par le serveur à l'**heure de Paris** (heure d'été de l'UE : du dernier dimanche de mars 01:00 UTC au dernier dimanche d'octobre 01:00 UTC, `+02:00`, sinon `+01:00`).
- Texte de repli exact (trois lignes) : `💎 Bijou : <nom>` / `<Samedi 25 octobre à 21 h>[ · <lieu>]` / `(Mets Bije à jour pour répondre.)`.
- Notifications exactes (titre / corps) : invitation `💎 <invitant> t'invite : <nom>` / `<Samedi 25 oct. à 21 h>` ; veille `💎 Demain : <nom>` / `Tu n'as pas encore répondu` ; 2 h avant `💎 Dans 2 h : <nom>` / `<lieu>` (sans lieu : `<21 h>`) ; heure ou lieu changé `💎 <nom>` / `Nouvelle heure : <samedi 25 octobre, 22 h>` et/ou `Nouveau lieu : <lieu>` (joints par ` · `) ; annulation `💎 <nom> est annulé` / `<Samedi 25 oct. à 21 h>` ; suggestion `<nom de la conversation>` / `💎 3 personnes sont chaudes pour « <titre> ». Créer le Bijou ?` (une seule : `💎 1 personne est chaude pour …`) ; carte publiée ou partagée : comme un message, corps `💎 <nom>`.
- Veille : **18 h heure de Paris le jour d'avant**, pas d'envoi si le Bijou a été créé moins de **24 h** avant son début. 2 h avant : pas d'envoi si créé moins de **2 h** avant. Changement d'heure : les deux rappels sont réarmés. Une réponse ne notifie personne.
- Lignes système de la discussion (auteur : l'auteur du changement, jamais notifiées) : `<nom> a déplacé le Bijou à <samedi 25 octobre, 22 h>`, `<nom> a changé le lieu : <lieu>`, `<nom> a retiré le lieu`, `<nom> a annulé le Bijou`.
- Détection : réponse courte **6 mots** au plus (émojis comptés comme mots) ; réponse citée à un message d'un autre membre de moins de **24 h**, ou message qui suit d'au plus **30 min** et **15 messages** ; Gemma reçoit les **20** derniers messages ; « ce soir » sans heure = **20 h** ; candidat réessayé chaque minute pendant **30 min** au plus ; suggestion active **48 h** au plus, et pas après son heure prévue. Sans IA (`AI_PROVIDER=none`), aucune suggestion.
- Agenda : jeton de **32 octets** aléatoires (hex, 64 caractères) ; `GET /agenda/{token}.ics` sans authentification, `Content-Type: text/calendar; charset=utf-8`, `REFRESH-INTERVAL` et `X-PUBLISHED-TTL` à **15 minutes** ; Bijoux « Je participe » des **30** derniers jours et à venir ; annulé gardé **30 jours** (`STATUS:CANCELLED`) ; fin absente = début + **2 h** ; lignes repliées à **75 octets** ; titre `💎 <nom>` ; lien `<PUBLIC_URL>/b/<id>` en fin de description.
- Bannière : `POST /media` `purpose=banner`, photo fixe, **1600 px** au plus (côté le plus long), vignette carrée **200**.
- API par ajout uniquement ; contrat écrit (`docs/superpowers/research/2026-09-30-server-api.md`), `contract/fixtures/` et `contract/cases/` à jour dans la même PR. Les tests de fixtures des clients restent verts (tâche 15).
- `docs/fonctionnalites.md` : nouvelles lignes, colonnes clients « plan 2 » ; espace insécable (U+00A0) avant « : », comme le reste du fichier. `docs/notes-de-version.md` : une ligne sous `## Prochaine version`.
- Vérifications serveur : Postgres local, `cd server && TEST_DATABASE_URL=postgres://localhost/postgres cargo test` et `cargo clippy --all-targets -- -D warnings`. Un fichier : `cargo test --test bijoux_test` ; un test : `cargo test --test bijoux_test <nom>` ; unitaires : `cargo test --lib bijoux::rules`.
- Code, identifiants, commentaires et commits en anglais ; docs et textes vus par les gens en français, sans tiret cadratin. Chaque commit :
  ```bash
  git commit -m "<message> (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
  ```

## Décisions prises par ce plan (le spec ne tranche pas)

- **Carte d'un Bijou privé dans un événement partagé** : `message.new` et `message.updated` vont à tous les membres de la conversation, invités ou non. Ils portent donc la forme **réduite** (`visible:false` : `id`, `title`, `starts_at`, `banner`, `header`, `visibility`, `cancelled` ; le reste `null` ou vide), jamais le lieu ni les visages. Les réponses faites pour un lecteur (`history`, réponse d'envoi, `GET /sync` instantané, `share`) portent la forme complète s'il voit le Bijou. Règle client (contrat) : une carte `visible:false` reçue par événement déclenche `GET /bijoux/{id}` ; 200 complète la carte, 404 la laisse « Sur invitation ». Un Bijou public a toujours sa forme complète.
- **404 plutôt que 403** pour un Bijou invisible, y compris `PUT …/response` (le spec dit 403) : ne rien révéler de son existence. Le propriétaire qui répond `declined` : **403 `forbidden`**.
- **Destinataires des notifications « heure ou lieu changé » et « annulé »** : les personnes qui ont une réponse autre que `declined` (`invited`, `going`, `maybe`), sauf l'auteur. Pour un Bijou public, prendre « tous ceux qui le voient » au pied de la lettre notifierait toute l'app.
- **Date dans les lignes et notifications de changement** : `samedi 25 octobre, 22 h` (toujours la date), pas `samedi 22 h` (ambigu au-delà d'une semaine).
- **Rappels en retard** : la veille part entre 18 h et minuit (Paris) la veille ; « dans 2 h » entre `starts_at - 2 h` et `starts_at - 90 min`. Hors fenêtre (Bijou déplacé à dans 1 h, serveur arrêté), le rappel est marqué fait sans envoi.
- **Réponses suivantes à une proposition** : elles ne relancent ni Gemma ni la notification, mais ajoutent leur auteur à `yes_user_ids` d'une suggestion active (« Justin, Gabou et Rom1 sont chauds ») et émettent `bijou_suggestion.changed`. `yes_user_ids` = auteurs des `yes_seqs` de Gemma, plus l'auteur du déclencheur.
- **Filtre** : une réponse courte qui contient un mot de négation (`pas`, `non`, `jamais`, `nope`) n'est pas candidate. Messages `via_agent`, d'une IA ou de bije_app : ignorés.
- **L'IA lit la forme partagée** d'une carte (un Bijou privé y apparaît `[bijou] <nom>, <date>, sur invitation`) : sa réponse est lue par tous les membres. Dans la discussion du Bijou, elle reçoit la ligne complète en tête. Les agents MCP lisent pour leur utilisateur (forme complète s'il voit le Bijou).
- **L'IA `ia` est membre de la discussion** dès la création, pour que « @ia » y réponde comme dans un groupe ordinaire ; elle n'est jamais invitée ni comptée.
- **Carte d'origine** : elle est publiée après le commit du Bijou (deuxième transaction, par `post_message`), sans `client_id`. Un échec est journalisé, la création reste 201.
- **Forme de `banner`** : `{"id":uuid,"width":int,"height":int}` ou `null`. **Liste** : `GET /bijoux` répond `{"bijoux":[BijouDto],"next":string|null}`, curseur opaque.
- **Jeton d'agenda stocké en clair** (`users.calendar_feed_token`) : `GET /me/calendar-feed` doit pouvoir redonner l'adresse ; il ne donne que la lecture du fichier.

## Review Focus

- **Un invité d'un Bijou privé reçoit la carte par événement** (`message.new` partagé) : il ne doit jamais rester bloqué sur « Sur invitation », et un non-invité ne doit jamais recevoir le lieu ni les visages. Tests tâche 6, `a_private_card_never_leaks_in_shared_events` et `history_gives_the_invitee_the_full_card`.
- **Le propriétaire part par une autre porte** (quitter la discussion, répondre « Non », se faire retirer, supprimer son compte) : jamais de Bijou sans propriétaire ni organisateur, annulation s'il n'en reste aucun. Tests tâche 9, `the_owner_cannot_leave_by_any_door` et `a_deleted_owner_hands_over_or_cancels`.
- **Bijou déplacé dans une fenêtre de rappel déjà passée** (à dans 1 h) : pas de « Dans 2 h » mensonger, pas de « Demain » le jour même. Test tâche 10, `a_late_move_skips_the_reminders`.
- **Heure de Paris autour du changement d'heure** (nuit du 24 au 25 octobre 2026, dernier dimanche d'octobre) et 1er du mois : textes justes. Cas `contract/cases/bijoux.json` (tâche 2) et test `paris_time_follows_daylight_saving`.
- **Deux « chaud » au même instant, ou l'auteur qui répond à sa propre proposition** : un seul candidat, un seul appel Gemma, aucune suggestion pour soi-même. Tests tâche 12, `the_same_proposal_never_asks_twice` et `no_suggestion_from_your_own_reply`.

---

### Task 1: Schéma, types vides et champs nuls du contrat

**Files:**
- Create: `server/migrations/0027_bijoux.sql`
- Create: `server/src/bijoux/mod.rs` (module, DTO)
- Modify: `server/src/lib.rs`, `server/src/dto.rs` (`ConversationDto`, `MessageDto`, `CONVERSATION_COLUMNS`, `MESSAGE_COLUMNS`), `server/src/events.rs`, `server/src/error.rs`
- Modify: chaque littéral `MessageDto { … poll: None }` (`src/release_notes.rs:102`, `src/mcp/tools.rs:564`, `src/disk_alert.rs:75`, `src/ai/context.rs:299`, `src/ai/mention.rs:259`, `src/ai/memory/prompt.rs:344`) : ajouter `bijou: None`
- Modify: `contract/fixtures/*.json` (clé `bijou_id` dans chaque ConversationDto, `bijou` dans chaque MessageDto)
- Create: `server/tests/bijoux_test.rs`

**Interfaces:**
- Produces (SQL) : tables `bijoux(id, conversation_id UNIQUE → conversations ON DELETE CASCADE, origin_conversation_id → conversations ON DELETE SET NULL, owner_id → users, created_by → users, client_id TEXT, title, description, location, starts_at, ends_at, banner_media_id → media ON DELETE SET NULL, visibility CHECK private|public, guests_can_invite, cancelled_at, cancelled_by, eve_reminded_at, soon_reminded_at, sequence INT NOT NULL DEFAULT 0, created_at, updated_at, UNIQUE (created_by, client_id))`, `bijou_responses(bijou_id, user_id → users ON DELETE CASCADE, status CHECK invited|going|maybe|declined, invited_by → users ON DELETE SET NULL, created_at, updated_at, PRIMARY KEY (bijou_id, user_id))`, `bijou_cards(message_id PK → messages ON DELETE CASCADE, bijou_id → bijoux, header CHECK created|shared)`, `bijou_suggestions(id, conversation_id → conversations CASCADE, proposer_id → users CASCADE, source_message_id UNIQUE → messages CASCADE, trigger_message_id → messages CASCADE, title, starts_at, location, yes_user_ids UUID[] NOT NULL DEFAULT '{}', ready_at, abandoned_at, dismissed_at, used_at, created_at)` ; colonnes `users.calendar_feed_token TEXT UNIQUE`, `users.calendar_feed_offered_at TIMESTAMPTZ` ; `messages.kind` accepte `bijou` ; index : `bijoux (starts_at)`, `bijou_responses (user_id)`, `bijou_cards (bijou_id)`, `bijou_suggestions (proposer_id) WHERE ready_at IS NOT NULL AND dismissed_at IS NULL AND used_at IS NULL`.
- Produces (SQL) : `conversation_bijou(conv_id UUID) RETURNS UUID` ; `bijou_card(b_id UUID, header TEXT, full BOOLEAN) RETURNS JSONB` (clés `id, title, starts_at, ends_at, location, banner, visibility, cancelled, counts, going_preview, header, visible` ; `full = false` : `ends_at`, `location`, `counts` à `null`, `going_preview` `[]`, `visible` `false` ; `counts` = `{"going","maybe","invited"}` ; `going_preview` = 3 premiers `going` par `updated_at` ; `banner` = `{"id","width","height"}` lus dans `media` ou `null` ; dates par `poll_utc`) ; `message_bijou(msg_kind TEXT, msg_id UUID) RETURNS JSONB` = `bijou_card(bc.bijou_id, bc.header, b.visibility = 'public')`, `NULL` hors `kind = 'bijou'` ou sans ligne `bijou_cards`.
- Produces (Rust) : `ConversationDto.bijou_id: Option<Uuid>` (`conversation_bijou(id) AS bijou_id`) ; `MessageDto.bijou: Option<sqlx::types::Json<crate::bijoux::BijouCardDto>>` (`message_bijou(kind, id) AS bijou`, `#[serde(default)] #[sqlx(default)]`) ; `EventType::BijouChanged` (`bijou.changed`), `EventType::BijouSuggestionChanged` (`bijou_suggestion.changed`) ; `ErrorCode::BijouManaged` (400), `ErrorCode::BijouClosed` (409).
- Produces dans `bijoux/mod.rs` : `enum Status { Invited, Going, Maybe, Declined }` (`as_str`, `parse`, serde snake_case) ; `struct BannerDto { id: Uuid, width: i32, height: i32 }` ; `struct BijouCounts { going: i64, maybe: i64, invited: i64 }` ; `struct BijouCardDto { id, title, starts_at, ends_at: Option, location: Option, banner: Option<BannerDto>, visibility: String, cancelled: bool, counts: Option<BijouCounts>, going_preview: Vec<Uuid>, header: String, visible: bool, #[serde(default, deserialize_with = "crate::dto::double_option", skip_serializing_if = "Option::is_none")] my_status: Option<Option<Status>> }` (le double `Option` : absent des événements, `null` pour un lecteur non invité d'un Bijou public).

- [ ] **Step 1: Vérifier le numéro de migration**

Run: `git fetch origin && git ls-tree --name-only origin/develop server/migrations/ | tail -3`
Expected: la dernière est `0025_polls.sql` ou `0026_…` (#226). Si `0027` existe, prendre le suivant libre et remplacer `0027` partout.

- [ ] **Step 2: Écrire le test qui échoue**

`server/tests/bijoux_test.rs` (en-tête : `//! Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md).`, `mod common;`) :

```rust
#[tokio::test]
async fn conversations_and_messages_carry_empty_bijou_fields() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let sent = app.send_text(&lea, group, "salut").await;
    assert!(sent["bijou"].is_null());
    let snap = app.sync_from(&lea, 0).await;
    let conv = snap["snapshot"]["conversations"].as_array().unwrap().iter().find(|c| c["id"] == group.to_string()).unwrap().clone();
    assert!(conv.get("bijou_id").is_some_and(Value::is_null));
}
```

Unitaire dans `events.rs` : `assert_eq!(EventType::BijouChanged.as_str(), "bijou.changed"); assert_eq!(EventType::BijouSuggestionChanged.as_str(), "bijou_suggestion.changed");`.

- [ ] **Step 3: Lancer, vérifier l'échec**

Run: `cd server && cargo test --test bijoux_test conversations_and_messages_carry_empty_bijou_fields`
Expected: FAIL (`bijou` absent).

- [ ] **Step 4: Écrire la migration, les types et les colonnes**

Migration commentée comme `0025_polls.sql` (en-tête : additive, un binaire précédent ignore tables et fonctions). Ajouter la clé aux fixtures sans les reformater : `"bijou_id": null` juste après `"ai_memory_enabled": …` de chaque ConversationDto, `"bijou": null` juste après `"poll": …` de chaque MessageDto (`git diff --stat contract/` ne doit toucher que ces lignes).

- [ ] **Step 5: Lancer les tests**

Run: `cd server && cargo test --test bijoux_test && cargo test --test contract_test && cargo test --lib events`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add server/migrations/0027_bijoux.sql server/src contract/fixtures server/tests/bijoux_test.rs
git commit -m "feat(server): bijoux schema, empty fields and event types (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: Règles et textes purs, cas partagés `bijoux.json`

**Files:**
- Create: `server/src/bijoux/rules.rs`, `server/src/bijoux/text.rs`
- Create: `contract/cases/bijoux.json`

**Interfaces:**
- Produces (`rules.rs`) : `MAX_TITLE_CHARS = 80`, `MAX_LOCATION_CHARS = 200`, `MAX_DESCRIPTION_CHARS = 2000`, `MAX_AHEAD = 730 days`, `MAX_LENGTH = 7 days`, `PAST_AFTER = 6 hours` ; `struct BijouInput<'a> { title: &'a str, description: Option<&'a str>, location: Option<&'a str>, starts_at: Option<OffsetDateTime>, ends_at: Option<OffsetDateTime> }` ; `struct ValidBijou { title: String, description: Option<String>, location: Option<String>, starts_at: OffsetDateTime, ends_at: Option<OffsetDateTime> }` ; `fn validate(input: &BijouInput, now: OffsetDateTime) -> Result<ValidBijou, String>` ; `fn is_past(starts_at, ends_at: Option<OffsetDateTime>, now) -> bool` ; `struct Viewer { status: Option<Status>, organizer: bool, owner: bool }` ; `fn can_see(public: bool, v: &Viewer) -> bool` (public, ou `status.is_some()`, ou organisateur) ; `fn can_invite(public: bool, guests_can_invite: bool, v: &Viewer) -> bool` (public et `can_see` ; sinon organisateur, ou `status.is_some()` et `guests_can_invite`) ; partager = `can_invite`.
- Produces (`text.rs`) : `fn paris_offset(at: OffsetDateTime) -> UtcOffset` ; `fn to_paris(at) -> PrimitiveDateTime` ; `fn from_paris(local: PrimitiveDateTime) -> OffsetDateTime` ; `fn hour(local: PrimitiveDateTime) -> String` (`21 h`, `21 h 30`, `0 h`) ; `fn long_date(at) -> String` (`Samedi 24 octobre à 21 h`, `1er` pour le premier du mois) ; `fn short_date(at) -> String` (`Samedi 24 oct. à 21 h` ; mois `janv. févr. mars avr. mai juin juil. août sept. oct. nov. déc.`) ; `fn change_date(at) -> String` (`samedi 24 octobre, 22 h`) ; `fn fallback_body(title, starts_at, location: Option<&str>) -> String` ; `fn invitation_alert(inviter, title, starts_at) -> (String, String)` ; `fn eve_alert(title) -> (String, String)` ; `fn soon_alert(title, location: Option<&str>, starts_at) -> (String, String)` ; `fn changed_alert(title, new_start: Option<OffsetDateTime>, new_location: Option<Option<&str>>) -> (String, String)` (lieu retiré : `Lieu retiré`) ; `fn cancelled_alert(title, starts_at) -> (String, String)` ; `fn suggestion_body(yes: usize, title) -> String` ; `fn moved_line(actor, starts_at) -> String` ; `fn place_line(actor, location: Option<&str>) -> String` ; `fn cancelled_line(actor) -> String` ; `struct BijouBrief { title, starts_at, location: Option<String>, going: i64, maybe: i64, cancelled: bool, visible: bool }` ; `fn ai_line(b: &BijouBrief) -> String` (`[bijou] Les 30 ans de Rob, samedi 24 octobre 21 h, Le Perchoir, 8 participent, 3 peut-être`, `, annulé` en fin si annulé, `[bijou] <nom>, <date>, sur invitation` si `!visible` ; « 1 participe »).

- [ ] **Step 1: Écrire les cas partagés**

`contract/cases/bijoux.json`, une clé par règle. Les heures `*_local` sont naïves, dans le fuseau de l'appareil (les clients les lisent ainsi) ; les heures `*_at` sont UTC. `TITLE_n` = n fois « a ». Sections et au moins ces cas :

```json
{
  "validation": [
    {"now": "2026-10-20T10:00:00Z", "title": "  Les 30 ans de Rob ", "starts_at": "2026-10-24T19:00:00Z", "ok": true, "title_kept": "Les 30 ans de Rob"},
    {"now": "2026-10-20T10:00:00Z", "title": "", "starts_at": "2026-10-24T19:00:00Z", "ok": false},
    {"now": "2026-10-20T10:00:00Z", "title": "TITLE_80", "starts_at": "2026-10-24T19:00:00Z", "ok": true},
    {"now": "2026-10-20T10:00:00Z", "title": "TITLE_81", "starts_at": "2026-10-24T19:00:00Z", "ok": false},
    {"now": "2026-10-20T10:00:00Z", "title": "A", "starts_at": "2026-10-20T09:00:00Z", "ok": false},
    {"now": "2026-10-20T10:00:00Z", "title": "A", "starts_at": "2028-10-21T10:00:00Z", "ok": false},
    {"now": "2026-10-20T10:00:00Z", "title": "A", "starts_at": "2026-10-24T19:00:00Z", "ends_at": "2026-10-24T18:00:00Z", "ok": false},
    {"now": "2026-10-20T10:00:00Z", "title": "A", "starts_at": "2026-10-24T19:00:00Z", "ends_at": "2026-10-31T19:00:00Z", "ok": true},
    {"now": "2026-10-20T10:00:00Z", "title": "A", "starts_at": "2026-10-24T19:00:00Z", "ends_at": "2026-10-31T19:01:00Z", "ok": false},
    {"now": "2026-10-20T10:00:00Z", "title": "A", "starts_at": "2026-10-24T19:00:00Z", "location": "LOCATION_201", "ok": false},
    {"now": "2026-10-20T10:00:00Z", "title": "A", "starts_at": "2026-10-24T19:00:00Z", "description": "DESCRIPTION_2001", "ok": false}
  ],
  "past": [
    {"now": "2026-10-25T00:59:00Z", "starts_at": "2026-10-24T19:00:00Z", "ends_at": null, "past": false},
    {"now": "2026-10-25T01:00:00Z", "starts_at": "2026-10-24T19:00:00Z", "ends_at": null, "past": true},
    {"now": "2026-10-24T22:00:00Z", "starts_at": "2026-10-24T19:00:00Z", "ends_at": "2026-10-24T21:59:00Z", "past": true}
  ],
  "fallback": [
    {"title": "Les 30 ans de Rob", "starts_at": "2026-10-24T19:00:00Z", "location": "Le Perchoir", "body": "💎 Bijou : Les 30 ans de Rob\nSamedi 24 octobre à 21 h · Le Perchoir\n(Mets Bije à jour pour répondre.)"},
    {"title": "Brunch", "starts_at": "2026-11-01T10:30:00Z", "location": null, "body": "💎 Bijou : Brunch\nDimanche 1er novembre à 11 h 30\n(Mets Bije à jour pour répondre.)"}
  ],
  "server_dates": [
    {"at": "2026-10-24T19:00:00Z", "long": "Samedi 24 octobre à 21 h", "short": "Samedi 24 oct. à 21 h", "change": "samedi 24 octobre, 21 h"},
    {"at": "2026-10-25T20:00:00Z", "long": "Dimanche 25 octobre à 21 h", "short": "Dimanche 25 oct. à 21 h", "change": "dimanche 25 octobre, 21 h"},
    {"at": "2026-03-29T00:30:00Z", "long": "Dimanche 29 mars à 1 h 30", "short": "Dimanche 29 mars à 1 h 30", "change": "dimanche 29 mars, 1 h 30"},
    {"at": "2026-03-29T01:30:00Z", "long": "Dimanche 29 mars à 3 h 30", "short": "Dimanche 29 mars à 3 h 30", "change": "dimanche 29 mars, 3 h 30"}
  ],
  "row_label": [
    {"starts_local": "2026-10-24T21:00", "going": 8, "label": "Samedi, 21 h · 8 participent"},
    {"starts_local": "2026-10-24T21:30", "going": 1, "label": "Samedi, 21 h 30 · 1 participe"},
    {"starts_local": "2026-10-24T21:00", "going": 0, "label": "Samedi, 21 h"}
  ],
  "date_badge": [
    {"starts_local": "2026-10-24T21:00", "badge": "SAM 24"},
    {"starts_local": "2026-11-02T09:00", "badge": "LUN 2"}
  ],
  "detail_label": [
    {"starts_local": "2026-10-24T21:00", "ends_local": "2026-10-25T02:00", "label": "Samedi 24 octobre, 21 h – 2 h"},
    {"starts_local": "2026-10-24T21:00", "ends_local": null, "label": "Samedi 24 octobre, 21 h"},
    {"starts_local": "2026-10-24T21:00", "ends_local": "2026-10-26T14:00", "label": "Samedi 24 octobre, 21 h – lundi 26 octobre, 14 h"}
  ],
  "section": [
    {"now_local": "2026-10-20T10:00", "starts_local": "2026-10-20T21:00", "section": "Aujourd'hui"},
    {"now_local": "2026-10-20T10:00", "starts_local": "2026-10-25T21:00", "section": "Cette semaine"},
    {"now_local": "2026-10-20T10:00", "starts_local": "2026-10-26T21:00", "section": "Octobre"},
    {"now_local": "2026-10-20T10:00", "starts_local": "2026-11-03T21:00", "section": "Novembre"},
    {"now_local": "2026-10-20T10:00", "starts_local": "2027-01-08T21:00", "section": "Janvier 2027"}
  ]
}
```

Règles des sections clients (écrites aussi en tête de fichier, clé `"_rules"`) : `row_label` = jour de la semaine, heure, puis ` · n participe(nt)` si n > 0 ; `date_badge` = `LUN MAR MER JEU VEN SAM DIM` + jour ; `detail_label` : fin en heure seule si elle tombe moins de 24 h après le début, sinon jour et date ; `section` (à venir seulement) : `Aujourd'hui`, puis `Cette semaine` jusqu'au dimanche (semaine du lundi), puis le mois, avec l'année s'il n'est pas de l'année en cours ; passés : pas de section.

- [ ] **Step 2: Écrire les tests unitaires qui lisent les cas**

Dans `rules.rs` et `text.rs`, sur le modèle de `polls::tests` (lecture de `../contract/cases/bijoux.json`, expansion `TITLE_n`, `LOCATION_n`, `DESCRIPTION_n`) : `shared_validation_cases`, `shared_past_cases`, `shared_fallback_cases`, `shared_server_dates` (les trois formats) ; plus :

```rust
#[test]
fn paris_time_follows_daylight_saving() {
    assert_eq!(paris_offset(datetime!(2026-10-25 00:59 UTC)), offset!(+2));
    assert_eq!(paris_offset(datetime!(2026-10-25 01:00 UTC)), offset!(+1));
    assert_eq!(paris_offset(datetime!(2026-03-29 01:00 UTC)), offset!(+2));
    assert_eq!(from_paris(datetime!(2026-10-21 20:00)), datetime!(2026-10-21 18:00 UTC));
    assert_eq!(from_paris(datetime!(2026-12-21 20:00)), datetime!(2026-12-21 19:00 UTC));
}

#[test]
fn alerts_and_lines() {
    let at = datetime!(2026-10-24 19:00 UTC);
    assert_eq!(invitation_alert("Tony", "Les 30 ans de Rob", at), ("💎 Tony t'invite : Les 30 ans de Rob".into(), "Samedi 24 oct. à 21 h".into()));
    assert_eq!(eve_alert("Les 30 ans de Rob"), ("💎 Demain : Les 30 ans de Rob".into(), "Tu n'as pas encore répondu".into()));
    assert_eq!(soon_alert("Les 30 ans de Rob", Some("Le Perchoir"), at).1, "Le Perchoir");
    assert_eq!(soon_alert("X", None, at).1, "21 h");
    assert_eq!(changed_alert("X", Some(datetime!(2026-10-24 20:00 UTC)), Some(Some("Le Baron"))).1, "Nouvelle heure : samedi 24 octobre, 22 h · Nouveau lieu : Le Baron");
    assert_eq!(cancelled_alert("Les 30 ans de Rob", at).0, "💎 Les 30 ans de Rob est annulé");
    assert_eq!(suggestion_body(3, "Bière demain soir"), "💎 3 personnes sont chaudes pour « Bière demain soir ». Créer le Bijou ?");
    assert_eq!(suggestion_body(1, "Bière"), "💎 1 personne est chaude pour « Bière ». Créer le Bijou ?");
    assert_eq!(moved_line("Tony", datetime!(2026-10-24 20:00 UTC)), "Tony a déplacé le Bijou à samedi 24 octobre, 22 h");
    assert_eq!(place_line("Tony", Some("Le Baron")), "Tony a changé le lieu : Le Baron");
    assert_eq!(place_line("Tony", None), "Tony a retiré le lieu");
    assert_eq!(cancelled_line("Tony"), "Tony a annulé le Bijou");
}

#[test]
fn the_ai_line() {
    let b = BijouBrief { title: "Les 30 ans de Rob".into(), starts_at: datetime!(2026-10-24 19:00 UTC), location: Some("Le Perchoir".into()), going: 8, maybe: 3, cancelled: false, visible: true };
    assert_eq!(ai_line(&b), "[bijou] Les 30 ans de Rob, samedi 24 octobre 21 h, Le Perchoir, 8 participent, 3 peut-être");
    assert_eq!(ai_line(&BijouBrief { visible: false, ..b.clone() }), "[bijou] Les 30 ans de Rob, samedi 24 octobre 21 h, sur invitation");
}
```

Et `rights` : un invité `declined` d'un Bijou privé voit mais n'invite que si `guests_can_invite` ; un non-invité ne voit pas un Bijou privé ; tout le monde voit et invite un Bijou public.

- [ ] **Step 3: Lancer, vérifier l'échec**

Run: `cd server && cargo test --lib bijoux::`
Expected: FAIL (fonctions absentes).

- [ ] **Step 4: Implémenter `rules.rs` et `text.rs`**

`paris_offset` : dernier dimanche de mars et d'octobre de l'année de `at`, bascule à 01:00 UTC. `from_paris` : essayer `+01:00` puis `+02:00`, garder le premier dont `paris_offset` du résultat est l'offset essayé ; heure inexistante (saut de mars) : `+01:00`. Jours `Lundi … Dimanche`, mois en minuscules ; majuscule initiale pour `long_date` et `short_date`, minuscule pour `change_date`.

- [ ] **Step 5: Lancer les tests**

Run: `cd server && cargo test --lib bijoux::`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add server/src/bijoux contract/cases/bijoux.json
git commit -m "feat(server): bijou rules, Paris time and French texts with shared cases (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: Bannière (`POST /media` `purpose=banner`)

**Files:**
- Modify: `server/src/media/process.rs` (`Purpose::Banner`, `MAX_SIDE_BANNER = 1600`, vignette carrée `THUMB_SIDE_AVATAR`), `server/src/media/routes.rs` (`parse_kind`, message d'erreur, `upload_image`), `server/src/media/retention.rs` (orphelins : `NOT EXISTS (SELECT 1 FROM bijoux WHERE banner_media_id = md.id)`), `server/src/auth/routes.rs` (`delete_me` : même condition)
- Test: `server/tests/media_test.rs`

**Interfaces:**
- Produces: `Purpose::Banner`, traité comme `Avatar` pour la vignette (`resize_to_fill` 200×200) et en `fit` 1600 pour l'image entière ; le média reste « photo fixe » pour `authz::require_own_still_media`.

- [ ] **Step 1: Écrire les tests qui échouent**

Unitaire `process.rs` : `banner_is_capped_at_1600_with_a_square_thumb` (`png(3000, 1000)` → `1600×533`, vignette `200×200`). Intégration `media_test.rs` : `a_banner_upload_is_a_still_image` (`purpose=banner`, 201, `width <= 1600`) et `media_cleanup_test.rs` : `a_bijou_banner_is_not_an_orphan` (média inséré, `bijoux.banner_media_id` posé par SQL, la purge le garde).

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --lib media::process && cargo test --test media_test a_banner_upload_is_a_still_image`
Expected: FAIL (`purpose must be …`).

- [ ] **Step 3: Implémenter**

Message de `parse_kind` : `purpose must be message, avatar, banner, voice, file or gif`.

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --lib media && cargo test --test media_test && cargo test --test media_cleanup_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src/media server/src/auth/routes.rs server/tests
git commit -m "feat(server): banner upload purpose for bijoux (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: Notifier un utilisateur (push) et texte de la carte

**Files:**
- Modify: `server/src/push/mod.rs` (`PushNotification.bijou_id: Option<Uuid>`), `server/src/push/fanout.rs`, `server/src/push/apns.rs`, `server/src/push/fcm.rs`, `server/src/push/webpush.rs`, et chaque littéral `PushNotification { … }` (`bijou_id: None`)
- Test: `server/tests/push_test.rs`

**Interfaces:**
- Produces: `pub struct Notice { pub title: String, pub body: String, pub bijou_id: Option<Uuid>, pub conversation_id: Option<Uuid> }` ; `pub async fn notify_users(state: &AppState, user_ids: &[Uuid], notice: &Notice) -> AppResult<()>` (appareils avec un jeton des humains donnés ; saute ceux actifs selon `ONLINE_FRESHNESS` ; badge `badge_for` ; `thread_id` = `bijou-<id>` ou l'id de conversation ; pas de `seq` ni de `message_id` ; pas de sourdine : ce ne sont pas des messages) ; `pub fn spawn_notify_users(state: AppState, user_ids: Vec<Uuid>, notice: Notice)` (`spawn_background("push_notice", …)`).
- Produces (charges utiles) : APNs clé `bijou_id` (absente si `None`) ; FCM `"type":"bijou"` et `"bijou_id"` quand `bijou_id` est posé, sinon `"message"` comme aujourd'hui ; Web Push idem (`"type":"bijou"`, `"bijou_id"`). La suggestion porte seulement `conversation_id` (type `message` sans `seq` ni `message_id` : la conversation s'ouvre comme une notification d'avant #50).
- Produces: `build_alert(…, "bijou", <nom>, …)` → corps `💎 <nom>` ; dans `new_message`, `text` = `message.bijou.title` pour une carte (comme la question d'un sondage).

- [ ] **Step 1: Écrire les tests qui échouent**

Unitaires : `fcm.rs` `a_bijou_notice_has_its_type_and_id`, `webpush.rs` `a_bijou_payload_names_the_bijou`, `apns.rs` `bijou_id_is_a_custom_key` ; `fanout.rs` : `assert_eq!(build_alert("Tony", "group", Some("Famille"), "bijou", "Les 30 ans de Rob", None, None, false), ("Tony dans Famille".into(), "💎 Les 30 ans de Rob".into()));`. Intégration `push_test.rs` :

```rust
#[tokio::test]
async fn a_notice_reaches_the_users_devices_except_the_live_ones() {
    // Léa : un appareil avec jeton APNs ; Tom : un jeton FCM et un WebSocket actif.
    // notify_users(&app.state, &[lea, tom], &Notice { title: "💎 T".into(), body: "B".into(), bijou_id: Some(id), conversation_id: None })
    // → un seul envoi, vers Léa, alert title "💎 T", bijou_id Some(id), seq None, message_id None.
}
```

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --lib push && cargo test --test push_test a_notice_reaches`
Expected: FAIL (types absents).

- [ ] **Step 3: Implémenter**

Factoriser avec `new_message` la boucle « appareils, actif, badge, `deliver` » si cela reste lisible ; sinon une fonction à part.

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --lib push && cargo test --test push_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src/push server/tests/push_test.rs
git commit -m "feat(server): per-user push notices and the bijou card alert (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: Créer, lire et lister un Bijou, avec sa discussion

**Files:**
- Create: `server/src/bijoux/store.rs`, `server/src/bijoux/discussion.rs`, `server/src/bijoux/routes.rs`, `server/src/bijoux/notify.rs`
- Modify: `server/src/bijoux/mod.rs` (`BijouDto`), `server/src/conversations.rs` (rendre `pub(crate)` : `add_member`, `announce_newcomer`, `fetch_conversation`), `server/src/app.rs` (routes)
- Test: `server/tests/bijoux_test.rs`

**Interfaces:**
- Consumes: `rules::validate`, `rules::Viewer`, `rules::can_see`, `text::invitation_alert`, `push::fanout::spawn_notify_users`, `Notice`.
- Produces (DTO) : `BijouDto { id, conversation_id, origin_conversation_id: Option, owner_id, organizer_ids: Vec<Uuid>, title, description: Option, location: Option, starts_at, ends_at: Option, banner: Option<BannerDto>, visibility, guests_can_invite, cancelled_at: Option, counts: BijouCounts, responses: Vec<ResponseDto>, my_status: Option<Status>, created_at, updated_at }`, `ResponseDto { user_id, status: Status, invited_by: Option<Uuid> }` (ordre : `created_at`).
- Produces (`store.rs`) : `struct BijouRow` (colonnes de `bijoux`) ; `async fn lock(conn, id) -> AppResult<Option<BijouRow>>` (`FOR UPDATE`) ; `async fn viewer(conn, row: &BijouRow, user: Uuid) -> AppResult<rules::Viewer>` (statut, admin de la discussion, propriétaire) ; `async fn dto(conn, id, user) -> AppResult<Option<BijouDto>>` (`None` si invisible) ; `async fn set_response(conn, row: &BijouRow, user: Uuid, status: Option<Status>, invited_by: Option<Uuid>) -> AppResult<bool>` (upsert ou suppression ; met l'appartenance d'accord : `going`/`maybe` → `add_member` rôle `member` + `announce_newcomer` si absent ; sinon `leave_group` si présent ; vrai si quelque chose a changé) ; `async fn audience(conn, row) -> AppResult<Vec<Uuid>>` (utilisateurs avec une ligne de réponse) ; `async fn changed(conn, row: &BijouRow, also: &[Uuid]) -> AppResult<()>` (`sequence + 1`, `updated_at = now()`, puis `bijou.changed {"bijou_id"}` : `events::emit(conn, None, …)` si public, sinon `emit_private` à `audience ∪ also`) ; `fn poke(state, row, users)` après commit (`poke_everyone` si public).
- Produces (`discussion.rs`) : `async fn create(conn, owner: Uuid, bijou: &ValidBijou, banner: Option<Uuid>) -> AppResult<Uuid>` (groupe `private`, `new_member_role = 'member'`, `owner_user_id = owner`, titre, description recopiée sans la limite de 500, `avatar_media_id = banner` ; le propriétaire admin, l'IA `BOT_USER_ID` membre ; `conversation.updated`) ; `async fn bijou_of(conn, conversation_id) -> AppResult<Option<Uuid>>`.
- Produces (`notify.rs`) : `fn invited(state: &AppState, inviter_name: &str, title: &str, starts_at, bijou_id, users: Vec<Uuid>)`.
- Produces (routes) : `POST /bijoux` → `routes::create` (201 `BijouDto`, 200 si `client_id` déjà vu pour ce créateur) ; `GET /bijoux` → `routes::list` (`when=upcoming` par défaut, `past` ; `before` curseur opaque ; 50 par page ; à venir : `starts_at` croissant, passés : décroissant ; réponse `{"bijoux":[BijouDto],"next":string|null}`) ; `GET /bijoux/{id}` → `routes::get`.
- Corps de création : `CreateBijouReq { client_id, title, description?, location?, starts_at, ends_at?, banner_media_id?, visibility (défaut private), guests_can_invite (défaut false), origin_conversation_id?, invite_user_ids: Vec<Uuid> (défaut []), invite_origin_members: bool (défaut false), suggestion_id? }`. Cette tâche traite tout sauf la carte d'origine (tâche 6) et `suggestion_id` (tâche 12, champ accepté et ignoré ici).

- [ ] **Step 1: Écrire les tests qui échouent**

Aides en tête de `bijoux_test.rs` : `fn in_days(d: i64) -> String` (RFC 3339, maintenant + d jours, arrondi à l'heure) ; `async fn create_bijou(app, s, body: Value) -> Value` (201 attendu) ; `fn draft(title: &str) -> Value` (`client_id` neuf, `starts_at: in_days(3)`).

```rust
#[tokio::test]
async fn creating_a_bijou_makes_its_discussion_and_the_creator_goes() {
    // Tony crée « Les 30 ans de Rob » (privé), invite Justin.
    // BijouDto : my_status "going", owner_id = organizer_ids[0] = Tony, counts {going:1, maybe:0, invited:1},
    // responses contient Justin "invited" invited_by Tony.
    // La discussion : kind group, title = nom, bijou_id = id du Bijou, new_member_role "member", visibility "private",
    // membres = Tony (admin) et l'IA ; Justin n'y est pas.
    // Rejouer le même client_id : 200, même id, une seule discussion.
}

#[tokio::test]
async fn a_private_bijou_is_hidden_from_the_uninvited() {
    // Rob, non invité : GET /bijoux/{id} → 404 not_found ; absent de GET /bijoux.
    // Justin (invité) : 200, my_status "invited".
}

#[tokio::test]
async fn a_public_bijou_is_listed_for_everyone_with_a_null_status() {
    // visibility public : Rob le voit, my_status null.
}

#[tokio::test]
async fn creation_rejects_bad_fields_and_foreign_origins() {
    // titre vide, début passé, fin avant le début → 400 bad_request ;
    // banner_media_id d'un autre → 400 ; origin_conversation_id dont Tony n'est pas membre → 403 not_member ;
    // invite_user_ids avec l'IA ou bije_app → ignorés (jamais invités), un id inconnu → 400.
}

#[tokio::test]
async fn invite_origin_members_invites_the_humans_of_the_conversation() {
    // Groupe Famille (Tony, Justin, Gabou, IA) ; création avec origin + invite_origin_members:true :
    // Justin et Gabou "invited", ni l'IA ni Tony en double.
}

#[tokio::test]
async fn upcoming_and_past_are_split_and_paged() {
    // 3 Bijoux ; l'un passé par SQL (starts_at = now - 7 h, ends_at NULL) : upcoming en a 2 (ordre croissant), past 1.
    // 51 Bijoux à venir : la première page en a 50 et un `next` ; la seconde en a 1 et `next` null.
}

#[tokio::test]
async fn invitees_are_notified_and_get_a_private_event() {
    // Justin a un jeton APNs : une notification « 💎 Tony t'invite : Les 30 ans de Rob », bijou_id posé.
    // Ses événements depuis son curseur contiennent bijou.changed {"bijou_id"} ; Rob (non invité) n'en a pas.
}
```

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --test bijoux_test`
Expected: FAIL (routes absentes, 404).

- [ ] **Step 3: Implémenter `store.rs`, `discussion.rs`, `notify.rs`, `routes.rs`**

Création en une transaction `events::begin` : validation (`rules::validate`, `now_utc`), bannière `authz::require_own_still_media`, discussion, ligne `bijoux`, réponse `going` du créateur (sans passer par `set_response` : il est déjà membre admin), invitations (`set_response(…, Some(Invited), Some(creator))` seulement s'il n'a pas de ligne ; humains non supprimés seulement), `changed`. Idempotence : chercher `(created_by, client_id)` avant tout, et rattraper la violation d'unicité comme `post_message`. Après commit : `poke`, `notify::invited`. Curseur de liste : `<starts_at rfc3339>|<id>`, en base64 URL.

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --test bijoux_test && cargo test --test conversations_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src server/tests/bijoux_test.rs
git commit -m "feat(server): create, read and list bijoux with their discussion (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: Cartes dans les conversations (carte d'origine et partage)

**Files:**
- Create: `server/src/bijoux/cards.rs`
- Modify: `server/src/messages.rs` (`NewMessage.bijou_card`, `post_message`, `send_message` refuse `kind: "bijou"`, `edit` refuse une carte, `delete` retire la ligne `bijou_cards`, `send` et `history` appellent `attach_for_reader`), `server/src/sync.rs` (`build_snapshot`), `server/src/bijoux/routes.rs` (carte d'origine, `share`), `server/src/app.rs`
- Test: `server/tests/bijoux_test.rs`

**Interfaces:**
- Consumes: `store::lock`, `store::viewer`, `rules::can_invite`, `store::set_response`, `store::changed`, `text::fallback_body`.
- Produces: `enum CardHeader { Created, Shared }` (`as_str` : `created`, `shared`) ; `struct CardRef { bijou_id: Uuid, header: CardHeader }` ; `NewMessage.bijou_card: Option<CardRef>` (ligne `bijou_cards` dans la transaction du message, puis relecture comme pour un sondage) ; `async fn post_card(state, row: &BijouRow, conversation_id, author: Uuid, header: CardHeader, client_id: Option<String>) -> AppResult<(MessageDto, bool)>` (kind `bijou`, corps `fallback_body`) ; `async fn attach_for_reader(db: &PgPool, viewer: Uuid, messages: &mut [MessageDto]) -> AppResult<()>` (pour chaque carte : forme complète `bijou_card(id, header, true)` si `can_see`, sinon forme réduite ; `my_status = Some(statut)` ou `Some(None)`) ; `async fn refresh_cards(conn, bijou_id) -> AppResult<Vec<Uuid>>` (`message.updated` pour chaque carte non supprimée, renvoie leurs conversations pour le `poke`).
- Produces (route) : `POST /bijoux/{id}/share` `{conversation_id, client_id, invite_members: bool}` → 201 `MessageDto` (200 sur un `client_id` rejoué). Règles : membre de la conversation (403 `not_member`), `can_invite` (403 `forbidden`), pas la discussion du Bijou lui-même (400), Bijou fermé (409 `bijou_closed`). `invite_members` (ignoré pour un Bijou public) invite les humains de la conversation sans ligne de réponse.
- `POST /bijoux` avec `origin_conversation_id` : après le commit, `post_card(…, CardHeader::Created, None)` ; un échec est journalisé (`tracing::warn!`), la réponse reste 201.
- `POST /conversations/{id}/messages` avec `kind: "bijou"` : 400 `bad_request` (message `kind must be text, image, voice, file or poll`). `PATCH /messages/{id}` d'une carte : 400 `not_editable`.

- [ ] **Step 1: Écrire les tests qui échouent**

```rust
#[tokio::test]
async fn a_bijou_from_a_conversation_posts_its_card() {
    // Création depuis Famille : dernier message de Famille kind "bijou", body = fallback (3 lignes),
    // bijou.header "created", bijou.visible true pour Tony, counts.going 1, my_status "going".
}

#[tokio::test]
async fn a_private_card_never_leaks_in_shared_events() {
    // Privé, lieu « Le Perchoir », Rob membre de Famille non invité.
    // Événement message.new vu par Rob : bijou.visible false, location null, counts null, going_preview [],
    // pas de clé my_status ; aucun payload d'événement de Famille ne contient « Le Perchoir ».
}

#[tokio::test]
async fn history_gives_the_invitee_the_full_card() {
    // Justin invité : GET …/messages de Famille → bijou.visible true, location « Le Perchoir », my_status "invited".
    // Rob : visible false, my_status null ; snapshot GET /sync?since=0 : mêmes formes.
}

#[tokio::test]
async fn sharing_follows_the_rights_and_can_invite_everyone() {
    // Privé, guests_can_invite false : Justin (invité) partage → 403 forbidden ; Tony partage dans « Potes »
    // avec invite_members → 201, header "shared", membres humains de Potes "invited".
    // Bijou public : Rob (non invité) partage → 201, invite_members ignoré.
    // Partage dans la discussion du Bijou → 400 ; conversation dont on n'est pas membre → 403 not_member.
}

#[tokio::test]
async fn a_card_is_not_sent_by_hand_nor_edited_and_pushes_like_a_message() {
    // POST …/messages kind bijou → 400 ; PATCH de la carte → 400 not_editable.
    // Gabou (jeton APNs, membre de Famille) reçoit « Tony dans Famille » / « 💎 Les 30 ans de Rob ».
    // Suppression de la carte par Tony : bijou null dans message.updated.
}
```

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --test bijoux_test card`
Expected: FAIL.

- [ ] **Step 3: Implémenter `cards.rs` et les branchements**

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --test bijoux_test && cargo test --test messages_test && cargo test --test polls_test && cargo test --test history_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src server/tests/bijoux_test.rs
git commit -m "feat(server): bijou cards in conversations and sharing (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: Répondre et inviter

**Files:**
- Modify: `server/src/bijoux/routes.rs`, `server/src/app.rs`
- Test: `server/tests/bijoux_test.rs`

**Interfaces:**
- Consumes: `store::lock`, `store::viewer`, `store::set_response`, `store::changed`, `cards::refresh_cards`, `notify::invited`, `rules::is_past`, `rules::can_invite`.
- Produces: `PUT /bijoux/{id}/response` `{"status":"going"|"maybe"|"declined"}` → 200 `BijouDto` (`invited` refusé : 400) ; `POST /bijoux/{id}/invitations` `{"user_ids":[…]}` → 200 `BijouDto`.
- Règles : invisible → 404 ; annulé ou passé → 409 `bijou_closed` ; propriétaire qui répond `declined` → 403 `forbidden` ; un organisateur qui répond `declined` quitte la discussion et perd son rôle (`leave_group`) ; même statut qu'avant : rien ne change, 200. Inviter sans le droit → 403 `forbidden` ; une personne qui a déjà une ligne (même `declined`) : rien ne change, pas de notification ; IA, bije_app et comptes supprimés ignorés. Chaque changement : `changed` (Bijou), `refresh_cards`, `poke`.

- [ ] **Step 1: Écrire les tests qui échouent**

```rust
#[tokio::test]
async fn going_or_maybe_joins_the_discussion_and_declined_leaves_it() {
    // Justin going → membre (rôle member), ligne « Justin a rejoint la conversation » ; maybe → toujours membre ;
    // declined → member.removed, plus membre, GET /bijoux/{id} 200 avec my_status "declined" ;
    // re-going → de nouveau membre. Aucune notification envoyée par ces réponses.
}

#[tokio::test]
async fn the_owner_cannot_decline_and_an_organizer_who_declines_loses_the_role() {
    // Tony declined → 403 forbidden. Justin going, promu admin (PATCH …/members/{justin} role admin),
    // puis declined → organizer_ids sans Justin ; re-going → rôle member.
}

#[tokio::test]
async fn a_closed_bijou_takes_no_answer_nor_invitation() {
    // Bijou passé (SQL) : PUT response → 409 bijou_closed ; invitations → 409.
}

#[tokio::test]
async fn anyone_answers_a_public_bijou_and_re_inviting_a_no_changes_nothing() {
    // Public : Rob going sans invitation → membre, invited_by null.
    // Privé : Justin declined ; Tony le réinvite → statut toujours declined, aucune notification.
    // Justin (invité, guests_can_invite false) invite Gabou → 403 forbidden ; avec guests_can_invite true → 200.
}

#[tokio::test]
async fn answers_update_the_cards() {
    // Carte dans Famille : après le going de Justin, un message.updated de la carte avec counts.going 2.
}
```

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --test bijoux_test answer`
Expected: FAIL.

- [ ] **Step 3: Implémenter**

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --test bijoux_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src server/tests/bijoux_test.rs
git commit -m "feat(server): answer and invite to a bijou (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 8: Modifier et annuler

**Files:**
- Modify: `server/src/bijoux/routes.rs`, `server/src/bijoux/notify.rs`, `server/src/bijoux/discussion.rs`, `server/src/app.rs`
- Test: `server/tests/bijoux_test.rs`

**Interfaces:**
- Consumes: `rules::validate`, `text::moved_line`, `text::place_line`, `text::cancelled_line`, `text::changed_alert`, `text::cancelled_alert`, `messages::insert_system_message`, `messages::advance_read_if_caught_up`, `cards::refresh_cards`, `store::changed`.
- Produces: `PATCH /bijoux/{id}` (organisateurs, sinon 403 `forbidden`) : `title?`, `description?` (double option), `location?` (double option), `starts_at?`, `ends_at?` (double option), `banner_media_id?` (double option), `visibility?`, `guests_can_invite?` → 200 `BijouDto` ; `POST /bijoux/{id}/cancel` (organisateurs) → 200 `BijouDto`. Fermé → 409 `bijou_closed` (annuler deux fois aussi).
- Produces (`discussion.rs`) : `async fn sync_about(conn, row: &BijouRow) -> AppResult<()>` (titre, description, avatar de la discussion depuis le Bijou ; `conversation.updated`).
- Produces (`notify.rs`) : `fn changed(state, row, actor: Uuid, new_start: Option<OffsetDateTime>, new_location: Option<Option<String>>, recipients: Vec<Uuid>)`, `fn cancelled(state, row, recipients: Vec<Uuid>)`. Destinataires : lignes `invited`, `going`, `maybe`, sauf l'auteur.
- Effets : début ou fin changés → `moved_line` si le début change, `eve_reminded_at = NULL`, `soon_reminded_at = NULL`, notification ; lieu changé → `place_line`, notification (une seule notification si les deux changent) ; titre, description, bannière → `sync_about` sans ligne ni notification ; annulation → `cancelled_at`, `cancelled_by`, `cancelled_line`, notification. Validation du début seulement s'il change (un Bijou commencé garde son début). Lignes système : `advance_read_if_caught_up` pour l'auteur, comme `post_admin_line`.

- [ ] **Step 1: Écrire les tests qui échouent**

```rust
#[tokio::test]
async fn moving_a_bijou_posts_a_line_rearms_and_notifies_the_concerned() {
    // Justin going (APNs), Gabou invited (APNs), Rob declined (APNs).
    // Tony déplace : ligne « Tony a déplacé le Bijou à <change_date> » dans la discussion,
    // eve_reminded_at et soon_reminded_at remis à NULL (posés avant par SQL),
    // notifications à Justin et Gabou seulement : body commence par « Nouvelle heure : ».
}

#[tokio::test]
async fn renaming_follows_in_the_discussion_without_a_line() {
    // titre et description (1500 caractères) changés : la discussion a le même titre et la même description,
    // aucune nouvelle ligne système, aucune notification.
}

#[tokio::test]
async fn cancelling_closes_everything() {
    // cancel : cancelled_at posé, ligne « Tony a annulé le Bijou », carte cancelled true,
    // notification « 💎 Les 30 ans de Rob est annulé » ; puis PUT response → 409, PATCH → 409, cancel → 409.
}

#[tokio::test]
async fn only_organizers_edit_or_cancel() {
    // Justin (membre) PATCH → 403 forbidden ; cancel → 403.
}
```

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --test bijoux_test moving`
Expected: FAIL.

- [ ] **Step 3: Implémenter**

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --test bijoux_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src server/tests/bijoux_test.rs
git commit -m "feat(server): edit and cancel a bijou (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 9: La discussion obéit au Bijou (routes de conversation et suppression de compte)

**Files:**
- Modify: `server/src/conversations.rs` (`update`, `add_member_route`, `remove_member`, `set_member_role`, `transfer_owner`), `server/src/bijoux/discussion.rs`, `server/src/auth/routes.rs` (`delete_me`)
- Test: `server/tests/bijoux_test.rs`

**Interfaces:**
- Consumes: `discussion::bijou_of`, `store::set_response`, `store::changed`, `cards::refresh_cards`, `rules::can_invite`.
- Produces (`discussion.rs`) : `async fn invite_from_settings(state, conversation_id, bijou_id, actor, user) -> AppResult<()>` ; `async fn remove(state, conversation_id, bijou_id, actor, target) -> AppResult<()>` ; `async fn owner_changed(conn, conversation_id, new_owner) -> AppResult<()>` (`bijoux.owner_id`) ; `async fn on_account_deleted(conn, user) -> AppResult<Vec<Uuid>>` (renvoie les Bijoux annulés, pour leurs notifications).
- `PATCH /conversations/{id}` d'une discussion de Bijou avec `title`, `description`, `avatar_media_id`, `visibility` ou `new_member_role` → 400 `bijou_managed` (avant toute écriture) ; les autres champs restent permis aux admins.
- `POST /conversations/{id}/members` d'une discussion → invitation (droit `can_invite` du Bijou, pas le rôle admin) : 204, la personne n'entre pas dans la discussion.
- `DELETE /conversations/{id}/members/{user_id}` : soi-même = répondre `declined` (propriétaire : 403 `forbidden`) ; un organisateur retire quelqu'un : Bijou privé → ligne de réponse supprimée (il ne le voit plus, reçoit `bijou.changed`) ; public → `declined`. Retirer le propriétaire : 403 comme aujourd'hui.
- `PATCH …/members/{user_id}` (rôle) et `PUT …/owner` : comportement actuel, plus `changed` du Bijou ; `PUT …/owner` met aussi `bijoux.owner_id`.
- `POST /conversations/{id}/join` : 404 (la discussion est toujours privée ; test seulement).
- `delete_me`, avant la boucle `leave_group` : pour chaque Bijou dont il est propriétaire, l'admin humain le plus ancien de la discussion (autre que lui) devient propriétaire (`owner_user_id` et `owner_id`), sinon le Bijou est annulé (ligne `cancelled_line` au nom du compte, `refresh_cards`) ; puis ses lignes `bijou_responses`, ses suggestions et son jeton d'agenda sont supprimés ; après la boucle, `UPDATE bijoux SET owner_id = c.owner_user_id … WHERE owner_id = $1 AND c.owner_user_id IS NOT NULL` garde les deux propriétaires d'accord.

- [ ] **Step 1: Écrire les tests qui échouent**

```rust
#[tokio::test]
async fn the_discussion_settings_are_managed_by_the_bijou() {
    // PATCH title → 400 bijou_managed ; description, avatar_media_id, visibility, new_member_role → 400 bijou_managed ;
    // quick_reactions → 200. POST /conversations/{id}/join par Rob → 404.
}

#[tokio::test]
async fn adding_from_the_settings_invites_and_removing_uninvites() {
    // Tony ajoute Gabou par POST …/members → 204, Gabou "invited", pas membre.
    // Justin going ; Tony le retire (privé) → plus de ligne de réponse, GET /bijoux/{id} pour Justin → 404.
    // Bijou public : Rob going, Tony le retire → Rob declined, peut revenir (going → 200).
}

#[tokio::test]
async fn the_owner_cannot_leave_by_any_door() {
    // Tony : DELETE …/members/{tony} par lui-même → 403 ; PUT response declined → 403.
    // Justin (admin) retire Tony → 403.
}

#[tokio::test]
async fn transferring_the_discussion_moves_the_bijou() {
    // Justin going, PUT …/owner {user_id: justin} → BijouDto.owner_id = Justin ; Justin declined → 403 ; Tony declined → 200.
}

#[tokio::test]
async fn a_deleted_owner_hands_over_or_cancels() {
    // Bijou A : Justin organisateur → après DELETE /users/me de Tony, owner_id = Justin, pas annulé.
    // Bijou B : aucun autre organisateur → cancelled_at posé ; Tony absent des réponses des deux.
}
```

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --test bijoux_test discussion`
Expected: FAIL.

- [ ] **Step 3: Implémenter**

Chaque route de `conversations.rs` appelle `discussion::bijou_of` au début et délègue ; les groupes ordinaires ne changent pas.

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --test bijoux_test && cargo test --test conversations_test && cargo test --test public_groups_test && cargo test --test delete_account_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src server/tests/bijoux_test.rs
git commit -m "feat(server): bijou discussions follow the bijou's rules (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 10: Rappels (tâche de la minute)

**Files:**
- Create: `server/src/bijoux/reminders.rs`
- Modify: `server/src/main.rs` (lancer la tâche à côté de `polls::spawn_closing_task`)
- Test: `server/tests/bijoux_test.rs`, unitaires dans `reminders.rs`

**Interfaces:**
- Consumes: `text::to_paris`, `text::from_paris`, `text::eve_alert`, `text::soon_alert`, `push::fanout::spawn_notify_users`.
- Produces: `fn eve_window(starts_at: OffsetDateTime) -> (OffsetDateTime, OffsetDateTime)` (18:00 Paris la veille, minuit Paris le jour du Bijou) ; `fn soon_window(starts_at) -> (OffsetDateTime, OffsetDateTime)` (`starts_at - 2 h`, `starts_at - 90 min`) ; `pub async fn run_due(state: &AppState) -> AppResult<usize>` (envois faits) ; `pub fn spawn_task(state: AppState)` (boucle de 60 s ; appellera aussi `suggestions::retry_pending`, tâche 12).
- Règles : Bijoux non annulés, non commencés. Veille : `eve_reminded_at IS NULL`, `created_at <= starts_at - 24 h`, maintenant ≥ début de fenêtre → `eve_reminded_at = now()`, envoi aux `invited` seulement si maintenant < fin de fenêtre. 2 h : `soon_reminded_at IS NULL`, `created_at <= starts_at - 2 h`, même logique, envoi aux `going` et `maybe`. Une ligne en échec n'arrête pas les autres (journalisée).

- [ ] **Step 1: Écrire les tests qui échouent**

Unitaires : `eve_window(datetime!(2026-10-24 19:00 UTC)) == (datetime!(2026-10-23 16:00 UTC), datetime!(2026-10-23 22:00 UTC))` ; à cheval sur le changement d'heure : `eve_window(datetime!(2026-10-25 19:00 UTC)).0 == datetime!(2026-10-24 16:00 UTC)`.

```rust
#[tokio::test]
async fn the_eve_reminder_goes_to_those_who_did_not_answer() {
    // Bijou créé il y a 3 jours (SQL), starts_at réglé pour que maintenant soit dans la fenêtre de veille.
    // Justin invited, Gabou going (APNs tous deux) : run_due → une notification, à Justin, « 💎 Demain : … ».
    // Second run_due → rien de plus.
}

#[tokio::test]
async fn the_soon_reminder_goes_to_going_and_maybe() {
    // starts_at = now + 110 min, créé il y a un jour : Justin going, Gabou maybe, Rob invited.
    // run_due → Justin et Gabou, corps = lieu.
}

#[tokio::test]
async fn a_bijou_created_too_late_gets_no_reminder() {
    // Créé il y a 30 min, starts_at = now + 100 min → aucun rappel, soon_reminded_at reste NULL.
}

#[tokio::test]
async fn a_late_move_skips_the_reminders() {
    // Créé il y a 3 jours, déplacé (PATCH) à now + 60 min : run_due → aucune notification,
    // eve_reminded_at et soon_reminded_at posés.
}
```

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --lib bijoux::reminders && cargo test --test bijoux_test reminder`
Expected: FAIL.

- [ ] **Step 3: Implémenter**

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --lib bijoux::reminders && cargo test --test bijoux_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src server/tests/bijoux_test.rs
git commit -m "feat(server): bijou reminders on the eve and two hours before (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 11: Filtre des propositions et prompt Gemma (purs), cas `bijou_detection.json`

**Files:**
- Create: `server/src/bijoux/detect.rs`, `contract/cases/bijou_detection.json`
- Modify: `server/src/ai/memory/ops.rs` (`unfenced` en `pub(crate)`)

**Interfaces:**
- Produces: `MAX_YES_WORDS = 6` ; `fn normalize(text: &str) -> String` (minuscules, accents retirés `àâä éèêë îï ôö ùûü ç`, lettres répétées réduites à une : « chauuud » → « chaud », modificateurs de couleur de peau U+1F3FB à U+1F3FF et U+FE0F retirés) ; `fn is_short_yes(text: &str) -> bool` ; `fn is_proposal(text: &str) -> bool` ; `DETECT_INTRO: &str = "Tu repères les propositions de sortie"` ; `fn build_request(lines: &[ContextMessage], target_seq: i64, now_paris: PrimitiveDateTime) -> AiRequest` (`format` = schéma JSON `{is_outing: boolean, title: string, starts_at: string|null, location: string|null, yes_seqs: integer[]}`, tous requis, `max_tokens` 200 ; messages préfixés `[seq N]`, cible désignée par son numéro ; règles : `starts_at` en heure de Paris `AAAA-MM-JJTHH:MM`, « ce soir » sans heure = 20:00, titre court sans date, 80 caractères au plus) ; `struct Extracted { is_outing: bool, title: String, starts_at: Option<OffsetDateTime>, location: Option<String>, yes_seqs: Vec<i64> }` ; `fn parse_answer(content: &str, shown: &HashSet<i64>, now: OffsetDateTime) -> Result<Extracted, String>` (bloc ```json toléré via `unfenced` ; `starts_at` converti par `text::from_paris`, `None` s'il est passé ou illisible ; titre coupé à 80, vide → `Sortie` ; `yes_seqs` hors `shown` ignorés ; lieu blanc → `None`).
- Règles du filtre : `is_short_yes` = au plus 6 mots (un émoji compte pour un mot), contient une expression de la liste (comparée après `normalize`, mots entiers) ou un émoji de la liste, et aucun mot de négation (`pas`, `non`, `jamais`, `nope`). Liste : `chaud`, `chaude`, `chauds`, `chaudes`, `moi`, `moi aussi`, `grave`, `carrément`, `go`, `je viens`, `j'en suis`, `partant`, `partante`, `partants`, `ok pour moi`, `oui`, `yes`, `dispo`, `je suis là`, `avec plaisir`, `banco`, `ça marche` ; émojis `☝ 👍 🙋 🙌 🔥 💪 ✋`. `is_proposal` = contient `?`, ou un moment : `ce soir`, `demain`, `aujourd'hui`, `ce midi`, un jour de la semaine, `ce week-end`, `ce weekend`, `ce we`, une heure (`20h`, `20 h`, `20h30`, `20 h 30`), une date (`25/10`). Sans crate `regex` : parcours des caractères.

- [ ] **Step 1: Écrire les cas partagés**

`contract/cases/bijou_detection.json` : `{"short_yes": [{"text", "yes"}], "proposal": [{"text", "proposal"}]}`, au moins : oui pour `chaud`, `Chauuud !`, `moi aussi`, `☝🏻`, `👍🏽👍🏽`, `carrément 🔥`, `j'en suis`, `Ok pour moi`, `grave chaud ce soir` ; non pour `pas chaud`, `non`, `moi je trouve ça nul franchement les gars vraiment` (plus de 6 mots), `je suis malade`, `👎`. Propositions : oui pour `Qui est chaud pour une bière demain soir ?`, `Ciné samedi soir`, `On se fait un resto ce week-end`, `rdv 20h30 au bar`, `apéro le 25/10`, `Ça vous dit ?` ; non pour `J'ai mangé une pizza`, `ok`.

- [ ] **Step 2: Écrire les tests unitaires qui échouent**

`shared_short_yes_cases`, `shared_proposal_cases` (lecture du fichier, comme `polls::tests`) ; `the_request_names_the_target_and_paris_time` (le système commence par `DETECT_INTRO`, le texte contient `[seq 12]` et `2026-10-20T19:30`, `format` présent) ; `parse_reads_a_fenced_answer_and_drops_a_past_start` (`"```json\n{…\"starts_at\":\"2020-01-01T20:00\"…}\n```"` → `starts_at: None`) ; `parse_converts_paris_time` (`"2026-10-21T20:00"` → `2026-10-21T18:00Z`) ; `parse_ignores_unknown_seqs` ; `parse_rejects_prose` (`Err`).

- [ ] **Step 3: Lancer, vérifier l'échec**

Run: `cd server && cargo test --lib bijoux::detect`
Expected: FAIL.

- [ ] **Step 4: Implémenter `detect.rs`**

- [ ] **Step 5: Lancer les tests**

Run: `cd server && cargo test --lib bijoux::detect && cargo test --lib ai::memory`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add server/src contract/cases/bijou_detection.json
git commit -m "feat(server): proposal filter and Gemma prompt for bijou suggestions (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 12: Suggestions « Qui est chaud ? » (candidats, Gemma, routes)

**Files:**
- Create: `server/src/bijoux/suggestions.rs`
- Modify: `server/src/messages.rs` (`post_message` : `crate::bijoux::suggestions::after_message(state, &message)` à côté de `ai::memory::after_message`), `server/src/bijoux/reminders.rs` (`spawn_task` appelle `retry_pending`), `server/src/bijoux/routes.rs` (`suggestion_id` à la création), `server/src/app.rs`
- Test: `server/tests/bijou_suggestions_test.rs`

**Interfaces:**
- Consumes: `detect::*`, `ai::load_up_to`, `ai::complete_logged_as` (`kind` `bijou_detect`, `Priority::Background`), `text::suggestion_body`, `push::fanout::spawn_notify_users`, `events::emit_private`.
- Produces: `BijouSuggestionDto { id, conversation_id, source_message_id, title, starts_at: Option, location: Option, yes_user_ids: Vec<Uuid>, created_at }` ; `pub fn after_message(state: &AppState, message: &MessageDto)` (seulement `kind == "text"`, `!via_agent` ; le reste en tâche `spawn_detached`) ; `pub async fn consider(state, message: &MessageDto) -> AppResult<()>` ; `pub async fn retry_pending(state: &AppState) -> AppResult<usize>` ; `GET /bijoux/suggestions` → `{"suggestions":[BijouSuggestionDto]}` (les miennes, actives) ; `DELETE /bijoux/suggestions/{id}` → 204 (la mienne, sinon 404) ; événement privé `bijou_suggestion.changed {"conversation_id"}` au proposeur à chaque création prête, ajout d'un « oui », fermeture ou usage.
- `consider` : auteur humain (`users.kind = 'human'`) et `is_short_yes(body)` ; cible = message cité (autre auteur humain, moins de 24 h, `is_proposal`) sinon le plus récent message d'un autre humain parmi les 15 précédents de moins de 30 min qui `is_proposal` ; pas de cible écrite par l'auteur du « oui ». Si une suggestion existe pour la cible : ajouter l'auteur à `yes_user_ids` (si active et pas déjà là, sauf le proposeur) puis événement, rien d'autre. Sinon `INSERT … ON CONFLICT (source_message_id) DO NOTHING` d'un candidat en attente (`ready_at NULL`) ; si la ligne est créée, `ask(state, id)`.
- `ask` : `AI_PROVIDER=none` (`state.ai.model_name() == "none"`) → abandon ; 20 messages jusqu'au déclencheur ; `Busy` ou erreur → reste en attente ; réponse illisible ou `is_outing: false` → `abandoned_at` ; sinon titre, début, lieu, `yes_user_ids` = auteurs humains des `yes_seqs` (hors proposeur) ∪ auteur du déclencheur, `ready_at = now()`, événement, notification au proposeur (titre : nom du groupe, ou nom de l'autre personne dans un message direct ; corps `suggestion_body`, `conversation_id` posé).
- `retry_pending` : candidats `ready_at IS NULL AND abandoned_at IS NULL` ; plus vieux que 30 min → `abandoned_at` ; sinon `ask`.
- Active = `ready_at` posé, ni `dismissed_at` ni `used_at`, `created_at > now() - 48 h`, `starts_at IS NULL OR starts_at > now()`.
- `POST /bijoux` avec `suggestion_id` : la suggestion doit être à moi et active (sinon 400) ; `used_at = now()` dans la transaction, événement au proposeur.

- [ ] **Step 1: Écrire les tests qui échouent**

`server/tests/bijou_suggestions_test.rs`, avec un répondeur de `app.ai` qui reconnaît `DETECT_INTRO` et renvoie le JSON voulu, et `app.eventually` pour attendre la tâche :

```rust
#[tokio::test]
async fn a_yes_to_a_proposal_suggests_a_bijou_to_its_author_only() {
    // Tony : « Qui est chaud pour une bière demain soir ? » ; Justin : « chaud ».
    // Gemma : {"is_outing":true,"title":"Bière","starts_at":"<demain>T20:00","location":null,"yes_seqs":[<seq de Justin>]}.
    // GET /bijoux/suggestions pour Tony : une, title "Bière", yes_user_ids [Justin], source = message de Tony.
    // Pour Justin : vide. Tony (APNs) : notification « 💎 1 personne est chaude pour « Bière ». Créer le Bijou ? »,
    // conversation_id posé ; événement bijou_suggestion.changed pour Tony seulement.
}

#[tokio::test]
async fn the_same_proposal_never_asks_twice() {
    // Deux « chaud » (Justin puis Gabou) : un seul appel au faux Gemma ; yes_user_ids finit à [Justin, Gabou] ;
    // une seule notification.
}

#[tokio::test]
async fn no_suggestion_from_your_own_reply_nor_an_agent_nor_without_ai() {
    // Tony répond « chaud » à sa propre question → aucun appel.
    // Un message via_agent « chaud » → aucun appel. Avec AI_PROVIDER none (spawn_with) → aucune suggestion.
}

#[tokio::test]
async fn a_busy_tower_is_retried_then_given_up_after_30_minutes() {
    // set_idle_busy(true) : candidat en attente ; set_idle_busy(false) + retry_pending → prête.
    // Autre candidat vieilli de 31 min (SQL) + retry_pending → abandoned_at, aucun appel.
}

#[tokio::test]
async fn a_suggestion_ends_when_dismissed_used_or_old() {
    // DELETE → absente de la liste ; une autre utilisée par POST /bijoux {suggestion_id} → absente, Bijou créé ;
    // une troisième vieillie de 49 h (SQL) → absente ; une dont starts_at est passé → absente.
    // DELETE de la suggestion d'un autre → 404.
}
```

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --test bijou_suggestions_test`
Expected: FAIL.

- [ ] **Step 3: Implémenter `suggestions.rs` et les branchements**

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --test bijou_suggestions_test && cargo test --test messages_test && cargo test --test ai_memory_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src server/tests/bijou_suggestions_test.rs
git commit -m "feat(server): suggest a bijou to the author of a proposal (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 13: Agenda Bije (`.ics` abonnable)

**Files:**
- Create: `server/src/bijoux/feed.rs`, `contract/fixtures/bijou_feed.ics`
- Modify: `server/src/app.rs` (routes, avant le repli du web)
- Test: unitaires dans `feed.rs`, `server/tests/bijoux_test.rs`

**Interfaces:**
- Produces: `struct FeedEvent { id: Uuid, title, description: Option<String>, location: Option<String>, starts_at, ends_at: Option<OffsetDateTime>, cancelled: bool, sequence: i32, updated_at: OffsetDateTime }` ; `fn render(events: &[FeedEvent], public_url: &str) -> String` ; `fn escape(text: &str) -> String` (`\\`, `\;`, `\,`, saut de ligne → `\n`) ; `fn fold(line: &str) -> String` (75 octets au plus par ligne physique, coupe sur une frontière de caractère UTF-8, suite préfixée d'une espace, fin de ligne CRLF) ; `fn feed_urls(public_url: &str, token: &str) -> (String, String)` (`webcal://<hôte>/agenda/<jeton>.ics`, `https://…` ou `http://…` selon `PUBLIC_URL`).
- Fichier : `BEGIN:VCALENDAR`, `VERSION:2.0`, `PRODID:-//Bije//Bijoux//FR`, `CALSCALE:GREGORIAN`, `METHOD:PUBLISH`, `X-WR-CALNAME:Bije`, `REFRESH-INTERVAL;VALUE=DURATION:PT15M`, `X-PUBLISHED-TTL:PT15M` ; chaque `VEVENT` : `UID:<id>@<hôte>`, `SEQUENCE`, `DTSTAMP` (`updated_at`), `DTSTART`, `DTEND` (fin ou début + 2 h), en UTC `AAAAMMJJTHHMMSSZ`, `SUMMARY:💎 <nom>`, `LOCATION` si présent, `DESCRIPTION` (description puis ligne vide puis `<PUBLIC_URL>/b/<id>`, ou le lien seul), `URL:<PUBLIC_URL>/b/<id>`, `STATUS:CONFIRMED` ou `STATUS:CANCELLED`.
- Routes : `GET /agenda/{file}` → `feed::serve` (sans authentification ; `file` doit finir par `.ics`, jeton inconnu ou autre forme → 404 JSON ; contenu : Bijoux où son statut est `going`, `starts_at >= now() - 30 j`, et `cancelled_at IS NULL OR cancelled_at >= now() - 30 j` ; `Content-Type: text/calendar; charset=utf-8`, `Cache-Control: no-cache`) ; `GET /me/calendar-feed` → `{"url","https_url","offered"}` (crée le jeton s'il manque : 32 octets `rand`, hex) ; `POST /me/calendar-feed/reset` (nouveau jeton, même réponse) ; `POST /me/calendar-feed/offered` → 204 (`calendar_feed_offered_at = now()` s'il est nul).

- [ ] **Step 1: Écrire le fichier d'exemple et les tests qui échouent**

`contract/fixtures/bijou_feed.ics` : rendu exact de `render` pour deux événements fixes (un avec lieu, description sur deux lignes, virgule et point-virgule ; un annulé sans fin ni lieu), `public_url` `https://bije.pariente.org`, avec au moins une ligne repliée. Unitaires :

```rust
#[test]
fn the_feed_matches_the_contract_example() {
    let text = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/fixtures/bijou_feed.ics")).unwrap();
    assert_eq!(render(&example_events(), "https://bije.pariente.org"), text);
}

#[test]
fn folding_never_cuts_a_character() {
    let folded = fold(&format!("SUMMARY:{}", "💎é".repeat(40)));
    for line in folded.split("\r\n").filter(|l| !l.is_empty()) {
        assert!(line.len() <= 75);
    }
    assert_eq!(folded.replace("\r\n ", ""), format!("SUMMARY:{}\r\n", "💎é".repeat(40)));
}

#[test]
fn urls_use_webcal() {
    assert_eq!(feed_urls("https://bije.pariente.org", "ab").0, "webcal://bije.pariente.org/agenda/ab.ics");
    assert_eq!(feed_urls("https://bije.pariente.org", "ab").1, "https://bije.pariente.org/agenda/ab.ics");
}
```

Intégration :

```rust
#[tokio::test]
async fn the_calendar_feed_lists_my_going_bijoux_and_its_link_can_be_changed() {
    // GET /me/calendar-feed : url commence par "webcal://", offered false ; POST …/offered → offered true.
    // Tony going sur A, Justin maybe sur A : le fichier de Tony contient UID de A, celui de Justin non.
    // GET sans jeton valide → 404 ; Content-Type text/calendar.
    // Annuler A : STATUS:CANCELLED et SEQUENCE plus grand. reset : l'ancienne adresse → 404, la nouvelle → 200.
}
```

`server/tests/contract_test.rs` : `every_fixture_is_checked_against_the_server` ne lit que les `.json` ; le `.ics` est vérifié par le test unitaire ci-dessus.

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --lib bijoux::feed && cargo test --test bijoux_test calendar_feed`
Expected: FAIL.

- [ ] **Step 3: Implémenter `feed.rs` et les routes**

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --lib bijoux::feed && cargo test --test bijoux_test && cargo test --test contract_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src contract/fixtures/bijou_feed.ics server/tests/bijoux_test.rs
git commit -m "feat(server): Bije calendar feed for the bijoux you go to (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 14: L'IA et les agents MCP lisent les Bijoux

**Files:**
- Modify: `server/src/ai/mod.rs` (`CONTEXT_COLUMNS` : `message_bijou(m.kind, m.id) AS bijou`), `server/src/ai/context.rs` (`ContextMessage.bijou`, `format_line`, `GroupAbout.bijou`, `build_mention_request`), `server/src/ai/mention.rs` (ligne du Bijou de la discussion), `server/src/ai/memory/prompt.rs` et autres littéraux de `ContextMessage` (`bijou: None`), `server/src/mcp/views.rs`, `server/src/mcp/tools.rs` (`attach_for_reader` avant les vues)
- Test: unitaires `ai::context`, `server/tests/bijoux_test.rs`, `server/tests/mcp_test.rs`

**Interfaces:**
- Consumes: `text::ai_line`, `text::BijouBrief`, `cards::attach_for_reader`, `BijouCardDto`.
- Produces: `ContextMessage.bijou: Option<sqlx::types::Json<BijouCardDto>>` (`#[sqlx(default)]`) ; `fn brief(card: &BijouCardDto) -> BijouBrief` dans `text.rs` ; `format_line` d'une carte : `[…] Tony: <ai_line>` ; `GroupAbout.bijou: Option<&str>` placé dans le système juste après la ligne « Tu es … Membres : … », précédé de `Bijou de cette discussion : ` ; `mention::run` le remplit avec `ai_line` en forme complète (`bijou_card(id, 'created', true)`) quand `discussion::bijou_of` trouve un Bijou.
- Une carte n'appelle jamais `@ia` : `cards::post_card` passe par `post_message`, jamais par `send_and_trigger` (seul chemin vers `mention::maybe_spawn`) ; le test le vérifie.
- MCP : `views::summary` d'une carte = `💎 <nom>` ; vue de message : `"bijou": {"title","starts_at","location","counts","cancelled"}` (forme du lecteur de l'agent ; `location` et `counts` `null` si caché), pas de `text`.

- [ ] **Step 1: Écrire les tests qui échouent**

Unitaire `context.rs` : `a_card_reads_as_its_ai_line` (`ContextMessage` kind `bijou` avec une carte complète → `[2026-10-20 10:00] Tony: [bijou] Les 30 ans de Rob, samedi 24 octobre 21 h, Le Perchoir, 8 participent, 3 peut-être`) ; `the_discussion_prompt_starts_with_its_bijou`.

```rust
#[tokio::test]
async fn the_ai_reads_cards_and_the_discussion_head_line() {
    // Carte publique dans Famille, puis « @ia c'est quand ? » : la requête du faux fournisseur contient
    // « [bijou] Les 30 ans de Rob ». Carte privée : contient « sur invitation » et jamais le lieu.
    // « @ia » dans la discussion : le système contient « Bijou de cette discussion : [bijou] … ».
    // La carte seule ne déclenche aucun appel.
}
```

`mcp_test.rs` : `an_agent_reads_a_bijou_card` (`read_messages` → `bijou.title`, `bijou.counts.going` ; agent d'un non-invité sur une carte privée → `location` null).

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --lib ai::context && cargo test --test bijoux_test the_ai_reads && cargo test --test mcp_test an_agent_reads_a_bijou_card`
Expected: FAIL.

- [ ] **Step 3: Implémenter**

- [ ] **Step 4: Lancer les tests**

Run: `cd server && cargo test --lib ai && cargo test --test ai_test && cargo test --test mcp_test && cargo test --test bijoux_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src server/tests
git commit -m "feat(server): the AI and MCP agents read bijou cards (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 15: Contrat, fixtures, documents et vérification finale

**Files:**
- Modify: `docs/superpowers/research/2026-09-30-server-api.md`
- Create: `contract/fixtures/bijou.json`, `bijoux_page.json`, `calendar_feed.json`, `bijou_message.json`, `bijou_message_hidden.json`, `bijou_suggestion.json`
- Modify: `contract/fixtures/sync_events.json` (deux événements ajoutés **à la fin**), `server/tests/contract_test.rs`
- Modify (tests clients, pour rester verts sans rien implémenter) : `android/kit/src/test/java/com/riento/bije/kit/model/ContractFixturesTest.kt` (décodeurs `{ _: String -> null }` des nouvelles fixtures, commentaire « plan 2 des Bijoux » ; liste des types d'événements), `ios/BijeKit/Tests/BijeKitTests/DTODecodingTests.swift` (liste des types), et toute assertion de `web/src/lib/api/fixtures.test.ts` ou `web/src/lib/sync/data.test.ts` qui compte les événements
- Modify: `docs/fonctionnalites.md`, `docs/notes-de-version.md`, `server/README.md` (section « Bijoux » courte : rappels, détection, agenda)

**Interfaces:**
- Consumes: tout ce qui précède.

- [ ] **Step 1: Écrire le scénario de contrat qui échoue**

Dans `contract_test.rs`, un test `bijoux_match_the_contract` : Léa crée un Bijou public depuis « Famille » avec une bannière (`purpose=banner`) → `assert_matches_fixture("bijou", …)` ; `GET /bijoux` → `"bijoux_page"` ; `GET /me/calendar-feed` → `"calendar_feed"` ; la carte lue par `GET …/messages` → `"bijou_message"` (dernier message) ; un Bijou privé partagé dans Famille, lu par Tom non invité → `"bijou_message_hidden"` ; une suggestion (faux Gemma) → `GET /bijoux/suggestions` → `"bijou_suggestion"`. Dans `sync_snapshot_and_every_event_type_match_the_contract`, à la fin du scénario : un Bijou créé par Léa avec Tom invité (`bijou.changed`) et une suggestion pour Léa (`bijou_suggestion.changed`), avant les deux `assert_matches_fixture` existants.

- [ ] **Step 2: Lancer, vérifier l'échec**

Run: `cd server && cargo test --test contract_test`
Expected: FAIL (fixtures absentes).

- [ ] **Step 3: Écrire les fixtures et le contrat**

Valeurs lisibles (`Les 30 ans de Rob`, `Le Perchoir`), formes identiques aux réponses. Contrat écrit : section « Bijoux » dans les routes (toutes les routes de ce plan, codes d'erreur, idempotence, règles de visibilité et de droits, réponses = appartenance, discussion gérée, partage, agenda, suggestions, `purpose=banner`) ; `BijouDto`, `BijouCardDto` (règle `visible:false` et rechargement par `GET /bijoux/{id}`, `my_status` absent des événements), `BijouSuggestionDto` dans les DTO ; `kind` `bijou` et texte de repli dans MessageDto ; `bijou_id` dans ConversationDto ; `bijou.changed` et `bijou_suggestion.changed` dans les événements ; `bijou_managed` (400) et `bijou_closed` (409) dans les erreurs ; notifications Bijou dans les sections 7, 7b, 7c (`bijou_id`, `"type":"bijou"`, suggestion sans `seq`) ; limites ajoutées au résumé des règles ; `GET /agenda/{token}.ics` dans les routes publiques.

- [ ] **Step 4: Documents**

`docs/fonctionnalites.md` : une section « Bijoux » (ou des lignes sous « Conversations ») : onglet et fiche, création et modification, réponses et discussion, cartes et partage, suggestion « Qui est chaud ? », notifications et rappels, agenda Bije, bouton 📅 (serveur « sans objet » : chaque client fabrique l'événement) ; colonne Serveur ✅, colonnes clients « plan 2 », note avec le spec. `docs/notes-de-version.md`, sous `## Prochaine version` (créée en haut si absente) : `- Bijoux : crée un événement avec sa propre discussion, invite tes proches, et suis qui vient (« Je participe », « Peut-être », « Non »). Bije te propose d'en créer un quand on répond « chaud » à ta proposition, et tes Bijoux arrivent tout seuls dans ton agenda.` (à reformuler si le plan 2 n'est pas livré dans la même version : la ligne ne part qu'avec les clients).

- [ ] **Step 5: Vérification complète**

Run: `cd server && cargo test && cargo clippy --all-targets -- -D warnings`
Expected: PASS, aucun avertissement.

Run: `cd ios/BijeKit && swift test` ; `cd web && npm test` ; `cd android && ./gradlew :kit:testDebugUnitTest`
Expected: PASS (les clients ne décodent pas encore les Bijoux, les nouvelles fixtures sont listées).

Run: `cd server && ./scripts/drop-test-dbs.sh` puis `df -h /`.

- [ ] **Step 6: Commit**

```bash
git add docs contract server ios/BijeKit/Tests android/kit/src/test web/src
git commit -m "docs: bijoux API contract, fixtures and feature table (#228)" -m "Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

- [ ] **Step 7: Avant la PR**

`git fetch origin && git merge origin/develop`, renuméroter la migration si un numéro a été pris entre-temps, relancer `cargo test`. Ouvrir la PR vers `develop` (issue #228, lien vers le spec et ce plan, phrase BIJE), puis attendre.
