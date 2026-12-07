# Stats de réactions et roi de la conversation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Une couronne 👑 sur le membre le plus réactionné de chaque groupe (7 jours glissants), un classement dans les Infos du groupe, et une page privée « Mes stats » en lecture seule dans Réglages.

**Architecture:** Le serveur calcule tout à la demande depuis `reactions` + `messages` dans un seul module `stats` (pas de table de compteurs). Il garde seulement le roi courant sur la conversation (`king_user_id`, `king_announced_at`), recalculé après chaque réaction et toutes les 15 minutes, et annonce un nouveau roi par une ligne `system` (même fonction que « X a rejoint »). L'app reprend les structures existantes : le roi voyage dans le DTO de conversation et la base GRDB, le classement est une `Section` de plus dans Infos, « Mes stats » un écran de Réglages comme « Mes réactions rapides ».

**Tech Stack:** Rust (axum, sqlx, Postgres, crate `time`), Swift (SwiftUI, GRDB, XCTest), XcodeGen.

**Spec:** `docs/superpowers/specs/2026-10-03-reaction-stats-design.md`

## Global Constraints

- **Pas d'usine à gaz d'affichage** (consigne de Justin) : aucun nouveau mécanisme de navigation, aucun nouveau modèle de vue `@Observable`. Les vues gardent leur état en `@State`, lisent GRDB par `ValueObservation` et appellent `LiveSession`, comme `QuickReactionsView` et `ConversationDetailsView`. Une seule petite vue partagée nouvelle : la couronne (`CrownBadge`).
- « Mes stats » est **en lecture seule** : ni le message star ni les couronnes ne sont cliquables.
- Langue : textes de l'app, docs et messages d'erreur affichés en français ; code, identifiants, commentaires et commits en anglais.
- Migrations serveur additives uniquement (`0005_reaction_stats.sql`, la dernière existante est `0004`). Migration GRDB additive `v5-king`.
- Score = nombre de réactions reçues sur ses messages de la conversation, réactions datées des 7 derniers jours glissants (`now() - interval '7 days'`, horloge de Postgres). Exclus : réactions de l'auteur sur ses propres messages, messages supprimés (`deleted_at IS NOT NULL`), messages `system`. Le bot (`users.kind = 'bot'`) n'apparaît jamais au classement et ne peut pas être roi ; ses réactions comptent pour les autres.
- Classement : membres humains actuels ayant au moins 1 réaction, triés par score décroissant, puis `reached_at` croissant (date de la dernière réaction comptée), puis `user_id`.
- Couronne : groupes seulement. Égalité au sommet : le roi en place la garde ; sinon le premier du classement.
- Annonce : `👑 {display_name} est le nouveau roi de la conversation`, seulement vers un nouveau roi non nul, au plus une par 24 h et par conversation (`king_announced_at`), jamais de push.
- Accès : `GET /conversations/{id}/leaderboard` → 403 `not_member` pour un non-membre (`authz::require_member`), 404 `not_found` pour une conversation à deux. `GET /users/me/stats` ne renvoie que l'appelant.
- Périodes de « Mes stats » : `week` (7 jours glissants, précédente = les 7 jours d'avant), `month` (mois civil en cours **à l'heure de Paris**, précédente = mois civil précédent), `all` (pas de période précédente). Toute autre valeur → 400 `bad_request`. Sans paramètre : `week`.
- « Mes stats » compte toutes les conversations dont je suis membre actuel, y compris à deux.
- Le message star porte son texte (`body`) et son `kind` dans la réponse : l'app n'a pas toujours le message en cache.
- Serveur ancien : le classement est masqué si la route répond 404 ; « Mes stats » affiche « Ton serveur ne propose pas encore les stats. ».
- Vérifications : `cd server && cargo test && cargo clippy --all-targets -- -D warnings` (tâches 1 à 3) ; `cd ios/BijeKit && swift test` (tâche 4) ; `cd ios && xcodegen generate && xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/<Classe>` (tâches 5 à 7).
- Commits en anglais, terminés par :
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01Qctx5qMBkH9iuANUoHmKtQ
  ```

## Review Focus

- **Une réaction ajoutée puis retirée** : le roi est recalculé aussi au retrait ; si plus personne n'a de réaction, il n'y a plus de roi, sans annonce (test tâche 2).
- **Un ancien roi qui quitte le groupe** : la passe périodique désigne le suivant ; il ne reste jamais roi d'un groupe dont il n'est plus membre (test tâche 2).
- **Le recalcul de la couronne qui échoue** (base indisponible, conflit) ne fait jamais échouer la réaction elle-même : l'erreur est journalisée (revue de code tâche 2, la réaction a déjà été validée avant).
- **Une période vide** : « Mes stats » répond avec des zéros, des listes vides et `null`, et l'app affiche l'état vide plutôt qu'une erreur (tests tâches 3 et 7).
- **Un membre du classement inconnu de la base locale** (utilisateur pas encore synchronisé) : l'app affiche « Quelqu'un » au lieu de planter ou de masquer la ligne (test tâche 6).

---

### Task 1: Classement côté serveur (migration, roi dans le DTO, `GET /conversations/{id}/leaderboard`)

**Files:**
- Create: `server/migrations/0005_reaction_stats.sql`
- Create: `server/src/stats.rs`
- Create: `server/tests/stats_test.rs`
- Modify: `server/src/lib.rs` (`pub mod stats;`)
- Modify: `server/src/dto.rs:20-32,75` (`king_user_id` dans `ConversationDto` et `CONVERSATION_COLUMNS`)
- Modify: `server/src/app.rs` (route)

**Interfaces:**
- Produces: `stats::LeaderEntry { user_id: Uuid, score: i64, reached_at: OffsetDateTime }` ; `stats::leaderboard(conn: &mut PgConnection, conversation_id: Uuid) -> AppResult<(OffsetDateTime, Vec<LeaderEntry>)>` (le premier élément est `since`) ; `stats::choose_king(entries: &[LeaderEntry], current: Option<Uuid>) -> Option<Uuid>` ; `ConversationDto.king_user_id: Option<Uuid>` (JSON `king_user_id`, `null` sans roi) ; réponse JSON du classement `{"since": rfc3339, "entries": [{"user_id", "score"}], "king_user_id": uuid|null}`.

- [ ] **Step 1: Write the failing tests**

`server/tests/stats_test.rs` :

```rust
mod common;

use common::{assert_error, Session, TestApp, BOT_ID};
use serde_json::Value;
use uuid::Uuid;

fn id_of(message: &Value) -> Uuid {
    message["id"].as_str().unwrap().parse().unwrap()
}

async fn react(app: &TestApp, s: &Session, message: &Value, emoji: &str) {
    let id = id_of(message);
    let resp = app.auth_put(s, &format!("/messages/{id}/reactions/{emoji}")).send().await.unwrap();
    assert_eq!(resp.status(), 204, "react {emoji}");
}

async fn unreact(app: &TestApp, s: &Session, message: &Value, emoji: &str) {
    let id = id_of(message);
    let resp = app.auth_delete(s, &format!("/messages/{id}/reactions/{emoji}")).send().await.unwrap();
    assert_eq!(resp.status(), 204, "unreact {emoji}");
}

/// Moves every reaction of `message` `days` days into the past.
async fn age_reactions(app: &TestApp, message: &Value, days: i32) {
    sqlx::query("UPDATE reactions SET created_at = now() - make_interval(days => $2) WHERE message_id = $1")
        .bind(id_of(message)).bind(days).execute(&app.db).await.unwrap();
}

async fn leaderboard(app: &TestApp, s: &Session, conv: Uuid) -> Value {
    let resp = app.auth_get(s, &format!("/conversations/{conv}/leaderboard")).send().await.unwrap();
    assert_eq!(resp.status(), 200, "leaderboard");
    resp.json().await.unwrap()
}

fn scores(board: &Value) -> Vec<(String, i64)> {
    board["entries"].as_array().unwrap().iter()
        .map(|e| (e["user_id"].as_str().unwrap().to_string(), e["score"].as_i64().unwrap()))
        .collect()
}

/// Alice (admin), Bob, Carol in « Amis ».
async fn three_friends(app: &TestApp) -> (Session, Session, Session, Uuid) {
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Amis", &[bob.user_id, carol.user_id]).await;
    (alice, bob, carol, conv)
}

#[tokio::test]
async fn leaderboard_counts_reactions_received_in_the_last_7_days() {
    let app = TestApp::spawn().await;
    let (alice, bob, carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    let from_alice = app.send_text(&alice, conv, "Alice parle").await;
    react(&app, &alice, &from_bob, "👍").await;
    react(&app, &carol, &from_bob, "❤️").await;
    react(&app, &bob, &from_bob, "😂").await; // own message: not counted
    react(&app, &bob, &from_alice, "👍").await;

    let board = leaderboard(&app, &carol, conv).await;
    assert_eq!(scores(&board), vec![(bob.user_id.to_string(), 2), (alice.user_id.to_string(), 1)]);
    assert!(board["since"].as_str().is_some());

    // Older than 7 days: out of the window.
    age_reactions(&app, &from_bob, 8).await;
    assert_eq!(scores(&leaderboard(&app, &carol, conv).await), vec![(alice.user_id.to_string(), 1)]);
}

#[tokio::test]
async fn leaderboard_skips_deleted_and_system_messages_and_the_bot() {
    let app = TestApp::spawn().await;
    let (alice, bob, carol, conv) = three_friends(&app).await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    sqlx::query("INSERT INTO members (conversation_id, user_id, role) VALUES ($1, $2, 'member')")
        .bind(conv).bind(bot).execute(&app.db).await.unwrap();
    let deleted = app.send_text(&bob, conv, "effacé").await;
    react(&app, &alice, &deleted, "👍").await;
    sqlx::query("UPDATE messages SET deleted_at = now(), body = '' WHERE id = $1")
        .bind(id_of(&deleted)).execute(&app.db).await.unwrap();
    app.seed_messages(conv, bot, 1, "ia").await;
    let bot_message: Uuid = sqlx::query_scalar("SELECT id FROM messages WHERE author_id = $1").bind(bot).fetch_one(&app.db).await.unwrap();
    sqlx::query("INSERT INTO reactions (message_id, user_id, emoji) VALUES ($1, $2, '👍')")
        .bind(bot_message).bind(alice.user_id).execute(&app.db).await.unwrap();
    // A `system` line written by Carol, reacted to by Alice: not counted.
    let system = Uuid::new_v4();
    sqlx::query(
        "WITH s AS (UPDATE conversations SET last_seq = last_seq + 1 WHERE id = $1 RETURNING last_seq)
         INSERT INTO messages (id, conversation_id, seq, author_id, kind, body)
         SELECT $3, $1, (SELECT last_seq FROM s), $2, 'system', 'ligne'",
    )
    .bind(conv).bind(carol.user_id).bind(system).execute(&app.db).await.unwrap();
    sqlx::query("INSERT INTO reactions (message_id, user_id, emoji) VALUES ($1, $2, '🎉')")
        .bind(system).bind(alice.user_id).execute(&app.db).await.unwrap();
    // The bot's own reaction counts for Carol.
    let from_carol = app.send_text(&carol, conv, "Carol parle").await;
    sqlx::query("INSERT INTO reactions (message_id, user_id, emoji) VALUES ($1, $2, '🔥')")
        .bind(id_of(&from_carol)).bind(bot).execute(&app.db).await.unwrap();

    assert_eq!(scores(&leaderboard(&app, &alice, conv).await), vec![(carol.user_id.to_string(), 1)]);
}

#[tokio::test]
async fn leaderboard_is_for_members_of_groups_only() {
    let app = TestApp::spawn().await;
    let (alice, bob, _carol, conv) = three_friends(&app).await;
    let dave = app.register("Dave").await;
    let resp = app.auth_get(&dave, &format!("/conversations/{conv}/leaderboard")).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    let resp = app.auth_get(&alice, &format!("/conversations/{direct}/leaderboard")).send().await.unwrap();
    assert_error(resp, 404, "not_found").await;
}

#[tokio::test]
async fn conversation_carries_king_user_id() {
    let app = TestApp::spawn().await;
    let (alice, _bob, _carol, conv) = three_friends(&app).await;
    let snapshot = app.sync_from(&alice, 0).await;
    let c = snapshot["conversations"].as_array().unwrap().iter().find(|c| c["id"] == conv.to_string()).unwrap().clone();
    assert!(c.get("king_user_id").is_some(), "the key is always present");
    assert!(c["king_user_id"].is_null());
}
```

Au besoin, ajuster le champ JSON de la conversation dans `/sync` (`snapshot["conversations"]`) au nom réel, en lisant `server/src/sync.rs`.

Dans `server/src/stats.rs`, module `tests` (unitaires, sans base) :

```rust
#[cfg(test)]
mod tests {
    use super::*;
    use time::macros::datetime;

    fn entry(id: u128, score: i64) -> LeaderEntry {
        LeaderEntry { user_id: Uuid::from_u128(id), score, reached_at: datetime!(2026-10-01 12:00 UTC) }
    }

    #[test]
    fn no_entries_means_no_king() {
        assert_eq!(choose_king(&[], Some(Uuid::from_u128(1))), None);
    }

    #[test]
    fn the_first_of_the_board_wins_without_a_king() {
        assert_eq!(choose_king(&[entry(2, 3), entry(1, 3)], None), Some(Uuid::from_u128(2)));
    }

    #[test]
    fn the_king_keeps_the_crown_on_a_tie() {
        assert_eq!(choose_king(&[entry(2, 3), entry(1, 3)], Some(Uuid::from_u128(1))), Some(Uuid::from_u128(1)));
    }

    #[test]
    fn the_king_loses_the_crown_when_overtaken_or_absent() {
        assert_eq!(choose_king(&[entry(2, 4), entry(1, 3)], Some(Uuid::from_u128(1))), Some(Uuid::from_u128(2)));
        assert_eq!(choose_king(&[entry(2, 1)], Some(Uuid::from_u128(9))), Some(Uuid::from_u128(2)));
    }
}
```

Si `time::macros` n'est pas activé dans `Cargo.toml` (feature `macros`), utiliser `OffsetDateTime::UNIX_EPOCH` à la place de `datetime!`.

- [ ] **Step 2: Run them to verify they fail**

Run: `cd server && cargo test --test stats_test 2>&1 | tail -5`
Expected: échec (route absente : 404 au lieu de 200 ; `king_user_id` absent). Les tests unitaires ne compilent pas encore (`stats` n'existe pas) : c'est attendu.

- [ ] **Step 3: Write the migration**

`server/migrations/0005_reaction_stats.sql` :

```sql
-- Reaction stats and the conversation king (docs/superpowers/specs/2026-10-03-reaction-stats-design.md).
-- Additive only: an older binary ignores the new columns and the crown freezes.
ALTER TABLE conversations
    ADD COLUMN king_user_id UUID NULL REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN king_announced_at TIMESTAMPTZ NULL;

-- The 7-day window (leaderboard, crown) and « Mes stats » (reactions I gave).
CREATE INDEX reactions_created_at_idx ON reactions (created_at);
CREATE INDEX reactions_user_id_created_at_idx ON reactions (user_id, created_at);
```

(Les messages d'une conversation sont déjà couverts par `UNIQUE (conversation_id, seq)`, ceux d'un auteur par `UNIQUE (author_id, client_id)`.)

- [ ] **Step 4: Add `king_user_id` to the conversation DTO**

Dans `server/src/dto.rs`, `ConversationDto`, après `quick_reactions` :

```rust
    /// The group's current king (most reactions received over 7 days), None without one.
    pub king_user_id: Option<Uuid>,
```

et `CONVERSATION_COLUMNS` devient `"id, kind, title, avatar_media_id, last_seq, created_at, quick_reactions, king_user_id"`. Corriger toute construction littérale de `ConversationDto` que le compilateur signale (`king_user_id: None`).

- [ ] **Step 5: Write the `stats` module (leaderboard part)**

`server/src/stats.rs` :

```rust
//! Reaction stats: the group leaderboard and its king, and « Mes stats »
//! (docs/superpowers/specs/2026-10-03-reaction-stats-design.md). Everything is computed on demand
//! from `reactions` + `messages`; only the current king is stored, on the conversation.

use axum::{extract::{Path, State}, Json};
use serde::Serialize;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{auth::extractor::AuthUser, authz, error::{AppError, AppResult}, state::AppState};

#[derive(Debug, Clone, PartialEq, Eq, sqlx::FromRow)]
pub struct LeaderEntry {
    pub user_id: Uuid,
    pub score: i64,
    /// When the last counted reaction arrived: the earlier one ranks first on a tie.
    pub reached_at: OffsetDateTime,
}

/// Current human members of `conversation_id` with at least one reaction received over the last
/// 7 days, best first. Own reactions, deleted and `system` messages do not count.
pub async fn leaderboard(conn: &mut PgConnection, conversation_id: Uuid) -> AppResult<(OffsetDateTime, Vec<LeaderEntry>)> {
    let since: OffsetDateTime = sqlx::query_scalar("SELECT now() - interval '7 days'").fetch_one(&mut *conn).await?;
    let entries = sqlx::query_as::<_, LeaderEntry>(
        "SELECT m.author_id AS user_id, count(*) AS score, max(r.created_at) AS reached_at
         FROM reactions r
         JOIN messages m ON m.id = r.message_id
         JOIN members mb ON mb.conversation_id = m.conversation_id AND mb.user_id = m.author_id
         JOIN users u ON u.id = m.author_id AND u.kind = 'human'
         WHERE m.conversation_id = $1 AND r.created_at >= $2
           AND m.deleted_at IS NULL AND m.kind <> 'system' AND r.user_id <> m.author_id
         GROUP BY m.author_id
         ORDER BY score DESC, reached_at ASC, m.author_id",
    )
    .bind(conversation_id)
    .bind(since)
    .fetch_all(&mut *conn)
    .await?;
    Ok((since, entries))
}

/// The king for `entries` (best first): the current king keeps the crown on a tie at the top,
/// otherwise the first of the board. No entry: no king.
pub fn choose_king(entries: &[LeaderEntry], current: Option<Uuid>) -> Option<Uuid> {
    let top = entries.first()?;
    if let Some(current) = current {
        if entries.iter().any(|e| e.user_id == current && e.score == top.score) {
            return Some(current);
        }
    }
    Some(top.user_id)
}

#[derive(Serialize)]
pub struct LeaderboardEntryDto {
    pub user_id: Uuid,
    pub score: i64,
}

#[derive(Serialize)]
pub struct LeaderboardDto {
    #[serde(with = "time::serde::rfc3339")]
    pub since: OffsetDateTime,
    pub entries: Vec<LeaderboardEntryDto>,
    pub king_user_id: Option<Uuid>,
}

/// `GET /conversations/{id}/leaderboard`: members only (403), groups only (404).
pub async fn leaderboard_route(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<Json<LeaderboardDto>> {
    let membership = authz::require_member(&state.db, id, auth.user_id).await?;
    if !membership.is_group() {
        return Err(AppError::not_found("leaderboards exist for groups only"));
    }
    let mut conn = state.db.acquire().await?;
    let (since, entries) = leaderboard(&mut conn, id).await?;
    let king_user_id: Option<Uuid> = sqlx::query_scalar("SELECT king_user_id FROM conversations WHERE id = $1")
        .bind(id).fetch_one(&mut *conn).await?;
    Ok(Json(LeaderboardDto {
        since,
        entries: entries.into_iter().map(|e| LeaderboardEntryDto { user_id: e.user_id, score: e.score }).collect(),
        king_user_id,
    }))
}
```

Puis les tests unitaires du step 1 à la fin du fichier. Dans `server/src/lib.rs`, ajouter `pub mod stats;` (ordre alphabétique, après `shutdown`). Dans `server/src/app.rs`, `build_router`, à côté des autres routes de conversation :

```rust
        .route("/conversations/{id}/leaderboard", get(stats::leaderboard_route))
```

(avec `use crate::stats;` ou le chemin utilisé pour les autres modules ; `state.db.acquire()` renvoie une erreur sqlx : si `AppError` n'a pas de `From<sqlx::Error>` qui couvre ce cas, utiliser `&state.db` avec `pool.begin()` comme ailleurs.)

- [ ] **Step 6: Run the tests to verify they pass**

Run: `cd server && cargo test --test stats_test && cargo test --lib stats && cargo clippy --all-targets -- -D warnings 2>&1 | tail -3`
Expected: tous les tests passent, clippy muet.

- [ ] **Step 7: Run the whole server suite and commit**

Run: `cd server && cargo test 2>&1 | grep -E "test result|FAILED" | grep -v " 0 failed" ; echo exit ${PIPESTATUS[0]}`
Expected: aucune ligne en échec.

```bash
git add server/
git commit -m "feat(server): group leaderboard and king_user_id on conversations"
```

---

### Task 2: La couronne : recalcul après chaque réaction, passe périodique, annonce

**Files:**
- Modify: `server/src/stats.rs` (`recompute_king`, `recompute_all_kings`, `king_body`)
- Modify: `server/src/messages.rs:330-352` (`toggle_reaction`)
- Modify: `server/src/conversations.rs:49` (`fetch_conversation` devient `pub(crate)`)
- Modify: `server/src/app.rs` (`spawn_king_task`)
- Modify: `server/src/main.rs:55` (démarre la tâche)
- Test: `server/tests/stats_test.rs`

**Interfaces:**
- Consumes: `stats::leaderboard`, `stats::choose_king` (tâche 1) ; `messages::insert_system_message(conn, conversation_id, author_id, body) -> AppResult<MessageDto>` ; `messages::advance_read_if_caught_up(conn, conversation_id, user_id, seq)` ; `events::begin`, `events::emit`, `events::poke_conversation`.
- Produces: `stats::king_body(display_name: &str) -> String` ; `stats::recompute_king(state: &AppState, conversation_id: Uuid) -> AppResult<()>` ; `stats::recompute_all_kings(state: &AppState) -> AppResult<()>` ; `app::spawn_king_task(state: AppState)`.

- [ ] **Step 1: Write the failing tests**

Ajouter à `server/tests/stats_test.rs` :

```rust
async fn king(app: &TestApp, conv: Uuid) -> Option<Uuid> {
    sqlx::query_scalar("SELECT king_user_id FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap()
}

async fn announcements(app: &TestApp, conv: Uuid) -> Vec<String> {
    sqlx::query_scalar("SELECT body FROM messages WHERE conversation_id = $1 AND kind = 'system' AND body LIKE '👑%' ORDER BY seq")
        .bind(conv).fetch_all(&app.db).await.unwrap()
}

#[tokio::test]
async fn a_reaction_crowns_the_most_reacted_member_once_without_push() {
    let app = TestApp::spawn().await;
    let (alice, bob, _carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    let pushes = app.push.sent().len();
    let c0 = app.cursor(&alice).await;

    react(&app, &alice, &from_bob, "👍").await;
    assert_eq!(king(&app, conv).await, Some(bob.user_id));
    assert_eq!(announcements(&app, conv).await, vec!["👑 Bob est le nouveau roi de la conversation".to_string()]);
    assert_eq!(app.push.sent().len(), pushes, "a crown is never pushed");
    let events = app.events_since(&alice, c0).await;
    let updated = events.iter().find(|e| e["type"] == "conversation.updated").expect("conversation.updated");
    assert_eq!(updated["payload"]["conversation"]["king_user_id"], bob.user_id.to_string());
    assert_eq!(leaderboard(&app, &alice, conv).await["king_user_id"], bob.user_id.to_string());

    // Same king again: nothing new.
    react(&app, &alice, &from_bob, "❤️").await;
    assert_eq!(announcements(&app, conv).await.len(), 1);
}

#[tokio::test]
async fn the_king_keeps_the_crown_on_a_tie_and_announcements_wait_24_hours() {
    let app = TestApp::spawn().await;
    let (alice, bob, carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    let from_carol = app.send_text(&carol, conv, "Carol parle").await;
    react(&app, &alice, &from_bob, "👍").await;
    react(&app, &alice, &from_carol, "👍").await;
    assert_eq!(king(&app, conv).await, Some(bob.user_id), "tie: Bob stays king");

    react(&app, &bob, &from_carol, "❤️").await;
    assert_eq!(king(&app, conv).await, Some(carol.user_id), "Carol overtakes");
    assert_eq!(announcements(&app, conv).await.len(), 1, "second change within 24 h: not announced");

    sqlx::query("UPDATE conversations SET king_announced_at = now() - interval '25 hours' WHERE id = $1")
        .bind(conv).execute(&app.db).await.unwrap();
    react(&app, &carol, &from_bob, "❤️").await;
    react(&app, &alice, &from_bob, "😂").await;
    assert_eq!(king(&app, conv).await, Some(bob.user_id));
    assert_eq!(
        announcements(&app, conv).await,
        vec!["👑 Bob est le nouveau roi de la conversation".to_string(), "👑 Bob est le nouveau roi de la conversation".to_string()]
    );
}

#[tokio::test]
async fn removing_the_last_reaction_removes_the_king_silently() {
    let app = TestApp::spawn().await;
    let (alice, bob, _carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    react(&app, &alice, &from_bob, "👍").await;
    unreact(&app, &alice, &from_bob, "👍").await;
    assert_eq!(king(&app, conv).await, None);
    assert_eq!(announcements(&app, conv).await.len(), 1, "no line when the crown just goes");
}

#[tokio::test]
async fn the_periodic_pass_follows_the_window_and_departures() {
    let app = TestApp::spawn().await;
    let (alice, bob, carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    let from_carol = app.send_text(&carol, conv, "Carol parle").await;
    react(&app, &alice, &from_bob, "👍").await;
    react(&app, &carol, &from_bob, "❤️").await;
    react(&app, &alice, &from_carol, "👍").await;
    assert_eq!(king(&app, conv).await, Some(bob.user_id));

    // Bob leaves: the next pass crowns Carol.
    let resp = app.auth_delete(&alice, &format!("/conversations/{conv}/members/{}", bob.user_id)).send().await.unwrap();
    assert!(resp.status().is_success(), "remove Bob");
    bijsender::stats::recompute_all_kings(&app.state).await.unwrap();
    assert_eq!(king(&app, conv).await, Some(carol.user_id));

    // Everything older than 7 days: no king.
    age_reactions(&app, &from_carol, 8).await;
    bijsender::stats::recompute_all_kings(&app.state).await.unwrap();
    assert_eq!(king(&app, conv).await, None);
}

#[tokio::test]
async fn direct_conversations_never_have_a_king() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let from_bob = app.send_text(&bob, conv, "salut").await;
    react(&app, &alice, &from_bob, "👍").await;
    bijsender::stats::recompute_all_kings(&app.state).await.unwrap();
    assert_eq!(king(&app, conv).await, None);
    assert!(announcements(&app, conv).await.is_empty());
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd server && cargo test --test stats_test 2>&1 | tail -5`
Expected: erreur de compilation (`recompute_all_kings` absent).

- [ ] **Step 3: Implement the recompute**

Dans `server/src/conversations.rs:49`, `async fn fetch_conversation` devient `pub(crate) async fn fetch_conversation`.

Dans `server/src/stats.rs`, ajouter (imports : `serde_json::json`, `crate::events::{self, EventType}`) :

```rust
/// Body of the line posted when the crown changes head (plain text: older apps draw it as a bubble).
pub fn king_body(display_name: &str) -> String {
    format!("👑 {display_name} est le nouveau roi de la conversation")
}

/// Recomputes the king of a group: on a change, stores it, sends `conversation.updated` and, for
/// a new king when nothing was announced over the last 24 hours, posts the `system` line (never
/// pushed). A direct conversation or an unknown id: nothing.
pub async fn recompute_king(state: &AppState, conversation_id: Uuid) -> AppResult<()> {
    let mut tx = events::begin(&state.db).await?;
    let row: Option<(String, Option<Uuid>, Option<OffsetDateTime>)> =
        sqlx::query_as("SELECT kind, king_user_id, king_announced_at FROM conversations WHERE id = $1 FOR UPDATE")
            .bind(conversation_id)
            .fetch_optional(&mut *tx)
            .await?;
    let Some((kind, current, announced_at)) = row else { return Ok(()) };
    if kind != "group" {
        return Ok(());
    }
    let (_, entries) = leaderboard(&mut tx, conversation_id).await?;
    let king = choose_king(&entries, current);
    if king == current {
        return Ok(()); // dropped: rolled back, nothing emitted
    }
    sqlx::query("UPDATE conversations SET king_user_id = $2 WHERE id = $1")
        .bind(conversation_id).bind(king).execute(&mut *tx).await?;
    let quiet_for_a_day = announced_at.is_none_or(|at| at < OffsetDateTime::now_utc() - time::Duration::hours(24));
    if let (Some(king), true) = (king, quiet_for_a_day) {
        let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1")
            .bind(king).fetch_one(&mut *tx).await?;
        let line = crate::messages::insert_system_message(&mut tx, conversation_id, king, &king_body(&name)).await?;
        // Like « X a rejoint »: unread for everyone, except the new king if they had read everything.
        crate::messages::advance_read_if_caught_up(&mut tx, conversation_id, king, line.seq).await?;
        sqlx::query("UPDATE conversations SET king_announced_at = now() WHERE id = $1")
            .bind(conversation_id).execute(&mut *tx).await?;
    }
    let conversation = crate::conversations::fetch_conversation(&mut tx, conversation_id).await?;
    events::emit(&mut tx, Some(conversation_id), EventType::ConversationUpdated, &json!({ "conversation": conversation })).await?;
    tx.commit().await?;
    events::poke_conversation(state, conversation_id).await;
    Ok(())
}

/// The pass over every group: the 7-day window moves without new reactions, and a king may
/// have left the group.
pub async fn recompute_all_kings(state: &AppState) -> AppResult<()> {
    let groups: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM conversations WHERE kind = 'group'")
        .fetch_all(&state.db).await?;
    for id in groups {
        recompute_king(state, id).await?;
    }
    Ok(())
}
```

(`Option::is_none_or` demande Rust 1.82+ ; la CI utilise 1.98.1. Si `events::begin` renvoie un type de transaction différent, utiliser `&mut *tx` comme dans `toggle_reaction`.)

- [ ] **Step 4: Hook it after each reaction change**

Dans `server/src/messages.rs`, `toggle_reaction` : garder la valeur de `require_member` (remplacer `let _ = authz::require_member(...)` ou `authz::require_member(...)?;` par `let membership = authz::require_member(...)?;`), puis juste après `events::poke_conversation(state, message.conversation_id).await;`, dans le même `if` :

```rust
            if membership.is_group() {
                // The reaction is already committed: a failed recompute is only logged.
                if let Err(error) = crate::stats::recompute_king(state, message.conversation_id).await {
                    tracing::warn!(%error, conversation_id = %message.conversation_id, "king recompute failed");
                }
            }
```

(Si `AppError` n'implémente pas `Display`, journaliser avec `?error`.)

- [ ] **Step 5: Start the periodic pass**

Dans `server/src/app.rs`, à côté de `spawn_retention_task` :

```rust
/// Recomputes every group's king at start, then every 15 minutes (the 7-day window moves on its own).
pub fn spawn_king_task(state: AppState) {
    tokio::spawn(async move {
        loop {
            if let Err(error) = crate::stats::recompute_all_kings(&state).await {
                tracing::warn!(?error, "king pass failed");
            }
            tokio::time::sleep(std::time::Duration::from_secs(15 * 60)).await;
        }
    });
}
```

Dans `server/src/main.rs`, après `app::spawn_retention_task(state.clone());` : `app::spawn_king_task(state.clone());`. (Les tests n'appellent pas cette tâche : ils appellent `recompute_all_kings` directement.)

- [ ] **Step 6: Run the tests to verify they pass**

Run: `cd server && cargo test --test stats_test && cargo clippy --all-targets -- -D warnings 2>&1 | tail -3`
Expected: tous les tests passent, clippy muet.

- [ ] **Step 7: Run the whole server suite and commit**

Run: `cd server && cargo test 2>&1 | grep -E "test result|FAILED" | grep -v " 0 failed"`
Expected: aucune ligne (en particulier `messages_test` : `reactions_set_and_unset_once` est en conversation à deux, ses événements ne changent pas).

```bash
git add server/
git commit -m "feat(server): crown the most reacted member of each group and announce it"
```

---

### Task 3: « Mes stats » côté serveur (`GET /users/me/stats`)

**Files:**
- Modify: `server/src/stats.rs` (période, requêtes, route)
- Modify: `server/src/app.rs` (route)
- Modify: `server/README.md` (section API : les deux routes)
- Test: `server/tests/stats_test.rs`

**Interfaces:**
- Consumes: `stats` (tâches 1 et 2).
- Produces: `GET /users/me/stats?period=week|month|all`, réponse :
  ```json
  {"period": "week", "received": 3, "given": 1, "received_previous": 0, "given_previous": 0,
   "fans": [{"user_id": "…", "count": 2}], "favorites": [{"user_id": "…", "count": 1}],
   "top_received_emoji": "👍", "top_given_emoji": "❤️",
   "star_message": {"message_id": "…", "conversation_id": "…", "count": 2, "body": "…", "kind": "text"},
   "crowns": ["<conversation id>"]}
  ```
  `received_previous` / `given_previous` absents (pas `null`) pour `all` ; `top_*_emoji` et `star_message` à `null` sans données ; `fans`, `favorites`, `crowns` vides sans données.

- [ ] **Step 1: Write the failing tests**

Ajouter à `server/tests/stats_test.rs` :

```rust
async fn my_stats(app: &TestApp, s: &Session, period: &str) -> Value {
    let resp = app.auth_get(s, &format!("/users/me/stats?period={period}")).send().await.unwrap();
    assert_eq!(resp.status(), 200, "stats {period}");
    resp.json().await.unwrap()
}

#[tokio::test]
async fn my_stats_count_received_and_given_with_tops() {
    let app = TestApp::spawn().await;
    let (alice, bob, carol, conv) = three_friends(&app).await;
    let star = app.send_text(&bob, conv, "Le message star").await;
    let other = app.send_text(&bob, conv, "Un autre").await;
    let from_alice = app.send_text(&alice, conv, "Alice parle").await;
    let direct = app.create_direct(&bob, carol.user_id).await;
    let in_direct = app.send_text(&bob, direct, "en privé").await;
    react(&app, &alice, &star, "👍").await;
    react(&app, &carol, &star, "👍").await;
    react(&app, &carol, &other, "❤️").await;
    react(&app, &carol, &in_direct, "😂").await;
    react(&app, &bob, &star, "🔥").await; // own: never counted
    react(&app, &bob, &from_alice, "🎉").await;

    let s = my_stats(&app, &bob, "week").await;
    assert_eq!(s["period"], "week");
    assert_eq!(s["received"], 4);
    assert_eq!(s["given"], 1);
    assert_eq!(s["received_previous"], 0);
    assert_eq!(s["given_previous"], 0);
    assert_eq!(s["fans"], serde_json::json!([
        {"user_id": carol.user_id, "count": 3}, {"user_id": alice.user_id, "count": 1}
    ]));
    assert_eq!(s["favorites"], serde_json::json!([{"user_id": alice.user_id, "count": 1}]));
    assert_eq!(s["top_received_emoji"], "👍");
    assert_eq!(s["top_given_emoji"], "🎉");
    assert_eq!(s["star_message"]["message_id"], star["id"]);
    assert_eq!(s["star_message"]["count"], 2);
    assert_eq!(s["star_message"]["body"], "Le message star");
    assert_eq!(s["star_message"]["kind"], "text");
    assert_eq!(s["crowns"], serde_json::json!([conv]));
}

#[tokio::test]
async fn my_stats_previous_week_all_time_and_empty_periods() {
    let app = TestApp::spawn().await;
    let (alice, bob, _carol, conv) = three_friends(&app).await;
    let old = app.send_text(&bob, conv, "Vieux").await;
    react(&app, &alice, &old, "👍").await;
    age_reactions(&app, &old, 10).await;

    let week = my_stats(&app, &bob, "week").await;
    assert_eq!(week["received"], 0);
    assert_eq!(week["received_previous"], 1);
    assert_eq!(week["fans"], serde_json::json!([]));
    assert!(week["top_received_emoji"].is_null());
    assert!(week["star_message"].is_null());

    let all = my_stats(&app, &bob, "all").await;
    assert_eq!(all["received"], 1);
    assert!(all.get("received_previous").is_none(), "no previous period for all");

    let month = my_stats(&app, &bob, "month").await;
    assert!(month["received_previous"].is_number());

    let resp = app.auth_get(&bob, "/users/me/stats").send().await.unwrap();
    assert_eq!(resp.status(), 200, "week by default");
    let resp = app.auth_get(&bob, "/users/me/stats?period=year").send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn my_stats_ignore_conversations_i_left() {
    let app = TestApp::spawn().await;
    let (alice, bob, _carol, conv) = three_friends(&app).await;
    let from_bob = app.send_text(&bob, conv, "Bob parle").await;
    react(&app, &alice, &from_bob, "👍").await;
    let resp = app.auth_delete(&alice, &format!("/conversations/{conv}/members/{}", bob.user_id)).send().await.unwrap();
    assert!(resp.status().is_success());
    let s = my_stats(&app, &bob, "week").await;
    assert_eq!(s["received"], 0);
    assert_eq!(s["crowns"], serde_json::json!([]));
}
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd server && cargo test --test stats_test my_stats 2>&1 | tail -5`
Expected: échec, statut 404 au lieu de 200 (route absente).

- [ ] **Step 3: Implement the period bounds and the queries**

Dans `server/src/stats.rs` (imports : `axum::extract::Query`, `serde::Deserialize`) :

```rust
#[derive(Deserialize)]
pub struct StatsQuery {
    pub period: Option<String>,
}

/// [start, end) of the period and of the previous one; None = unbounded (« all »).
struct Bounds {
    start: Option<OffsetDateTime>,
    previous_start: Option<OffsetDateTime>,
}

async fn bounds(conn: &mut PgConnection, period: &str) -> AppResult<Bounds> {
    // Months follow the calendar in Paris, where the family lives; weeks are 7 rolling days.
    let (start, previous_start): (Option<OffsetDateTime>, Option<OffsetDateTime>) = sqlx::query_as(
        "SELECT CASE $1 WHEN 'week' THEN now() - interval '7 days'
                        WHEN 'month' THEN date_trunc('month', now() AT TIME ZONE 'Europe/Paris') AT TIME ZONE 'Europe/Paris' END,
                CASE $1 WHEN 'week' THEN now() - interval '14 days'
                        WHEN 'month' THEN (date_trunc('month', now() AT TIME ZONE 'Europe/Paris') - interval '1 month') AT TIME ZONE 'Europe/Paris' END",
    )
    .bind(period)
    .fetch_one(&mut *conn)
    .await?;
    Ok(Bounds { start, previous_start })
}

/// Reactions on my messages from others (`RECEIVED`) or mine on others' messages (`GIVEN`), in
/// conversations I am still a member of, outside deleted and `system` messages, created in [$2, $3)
/// (NULL = unbounded).
const RECEIVED: &str = "FROM reactions r
     JOIN messages m ON m.id = r.message_id
     JOIN members mb ON mb.conversation_id = m.conversation_id AND mb.user_id = $1
     WHERE m.author_id = $1 AND r.user_id <> $1
       AND m.deleted_at IS NULL AND m.kind <> 'system'
       AND ($2::timestamptz IS NULL OR r.created_at >= $2) AND ($3::timestamptz IS NULL OR r.created_at < $3)";
const GIVEN: &str = "FROM reactions r
     JOIN messages m ON m.id = r.message_id
     JOIN members mb ON mb.conversation_id = m.conversation_id AND mb.user_id = $1
     WHERE r.user_id = $1 AND m.author_id <> $1
       AND m.deleted_at IS NULL AND m.kind <> 'system'
       AND ($2::timestamptz IS NULL OR r.created_at >= $2) AND ($3::timestamptz IS NULL OR r.created_at < $3)";

async fn count(conn: &mut PgConnection, set: &str, me: Uuid, from: Option<OffsetDateTime>, to: Option<OffsetDateTime>) -> AppResult<i64> {
    Ok(sqlx::query_scalar(&format!("SELECT count(*) {set}")).bind(me).bind(from).bind(to).fetch_one(&mut *conn).await?)
}

#[derive(Serialize, sqlx::FromRow, PartialEq, Debug)]
pub struct PersonCount {
    pub user_id: Uuid,
    pub count: i64,
}

/// Top 3 of `column` (`r.user_id` for my fans, `m.author_id` for my favorites).
async fn top_people(conn: &mut PgConnection, set: &str, column: &str, me: Uuid, from: Option<OffsetDateTime>) -> AppResult<Vec<PersonCount>> {
    Ok(sqlx::query_as(&format!(
        "SELECT {column} AS user_id, count(*) AS count {set} GROUP BY {column} ORDER BY count DESC, {column} LIMIT 3"
    ))
    .bind(me).bind(from).bind(None::<OffsetDateTime>)
    .fetch_all(&mut *conn).await?)
}

async fn top_emoji(conn: &mut PgConnection, set: &str, me: Uuid, from: Option<OffsetDateTime>) -> AppResult<Option<String>> {
    Ok(sqlx::query_scalar(&format!("SELECT r.emoji {set} GROUP BY r.emoji ORDER BY count(*) DESC, r.emoji LIMIT 1"))
        .bind(me).bind(from).bind(None::<OffsetDateTime>)
        .fetch_optional(&mut *conn).await?)
}

#[derive(Serialize, sqlx::FromRow, PartialEq, Debug)]
pub struct StarMessage {
    pub message_id: Uuid,
    pub conversation_id: Uuid,
    pub count: i64,
    pub body: String,
    pub kind: String,
}

/// My most reacted message of the period (the newest on a tie).
async fn star_message(conn: &mut PgConnection, me: Uuid, from: Option<OffsetDateTime>) -> AppResult<Option<StarMessage>> {
    Ok(sqlx::query_as(&format!(
        "SELECT m.id AS message_id, m.conversation_id, count(*) AS count, m.body, m.kind {RECEIVED}
         GROUP BY m.id ORDER BY count DESC, m.created_at DESC LIMIT 1"
    ))
    .bind(me).bind(from).bind(None::<OffsetDateTime>)
    .fetch_optional(&mut *conn).await?)
}

#[derive(Serialize)]
pub struct MyStatsDto {
    pub period: String,
    pub received: i64,
    pub given: i64,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub received_previous: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub given_previous: Option<i64>,
    pub fans: Vec<PersonCount>,
    pub favorites: Vec<PersonCount>,
    pub top_received_emoji: Option<String>,
    pub top_given_emoji: Option<String>,
    pub star_message: Option<StarMessage>,
    pub crowns: Vec<Uuid>,
}

/// `GET /users/me/stats?period=week|month|all` (default week): the caller's own numbers only.
pub async fn my_stats_route(State(state): State<AppState>, auth: AuthUser, Query(q): Query<StatsQuery>) -> AppResult<Json<MyStatsDto>> {
    let period = q.period.unwrap_or_else(|| "week".into());
    if !matches!(period.as_str(), "week" | "month" | "all") {
        return Err(AppError::bad_request("period must be week, month or all"));
    }
    let me = auth.user_id;
    let mut conn = state.db.acquire().await?;
    let b = bounds(&mut conn, &period).await?;
    let previous = period != "all";
    let received_previous = if previous { Some(count(&mut conn, RECEIVED, me, b.previous_start, b.start).await?) } else { None };
    let given_previous = if previous { Some(count(&mut conn, GIVEN, me, b.previous_start, b.start).await?) } else { None };
    let crowns: Vec<Uuid> = sqlx::query_scalar(
        "SELECT c.id FROM conversations c JOIN members mb ON mb.conversation_id = c.id AND mb.user_id = $1
         WHERE c.king_user_id = $1 ORDER BY c.id",
    )
    .bind(me).fetch_all(&mut *conn).await?;
    Ok(Json(MyStatsDto {
        received: count(&mut conn, RECEIVED, me, b.start, None).await?,
        given: count(&mut conn, GIVEN, me, b.start, None).await?,
        received_previous,
        given_previous,
        fans: top_people(&mut conn, RECEIVED, "r.user_id", me, b.start).await?,
        favorites: top_people(&mut conn, GIVEN, "m.author_id", me, b.start).await?,
        top_received_emoji: top_emoji(&mut conn, RECEIVED, me, b.start).await?,
        top_given_emoji: top_emoji(&mut conn, GIVEN, me, b.start).await?,
        star_message: star_message(&mut conn, me, b.start).await?,
        crowns,
        period,
    }))
}
```

Dans `server/src/app.rs`, à côté de `PATCH /users/me` : `.route("/users/me/stats", get(stats::my_stats_route))`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd server && cargo test --test stats_test && cargo clippy --all-targets -- -D warnings 2>&1 | tail -3`
Expected: tous les tests passent, clippy muet.

- [ ] **Step 5: Document the API**

Dans `server/README.md`, section des routes (après les réactions rapides), ajouter :

```markdown
### Stats de réactions

- `GET /conversations/{id}/leaderboard` (groupes ; 403 `not_member`, 404 pour une conversation à deux) :
  `{"since", "entries": [{"user_id", "score"}], "king_user_id"}`. Score = réactions reçues sur 7 jours
  glissants, hors réactions sur ses propres messages, messages supprimés ou `system`, et hors bot.
- La conversation porte `king_user_id` (roi courant, `null` sinon). Recalcul après chaque réaction et
  toutes les 15 minutes ; un nouveau roi est annoncé par une ligne `system` au plus une fois par 24 h, sans push.
- `GET /users/me/stats?period=week|month|all` (défaut `week`, mois civil à l'heure de Paris) : reçues,
  données, période précédente (sauf `all`), fans, coups de cœur, emojis préférés, message star, couronnes.
```

- [ ] **Step 6: Run the whole server suite and commit**

Run: `cd server && cargo test 2>&1 | grep -E "test result|FAILED" | grep -v " 0 failed"`
Expected: aucune ligne.

```bash
git add server/
git commit -m "feat(server): « Mes stats » for the current user"
```

---

### Task 4: BijeKit : le roi dans la base locale, les réponses et les appels

**Files:**
- Modify: `ios/BijeKit/Sources/BijeKit/Models/DTOs.swift` (`ConversationDTO.kingUserId`, `LeaderboardResponse`, `MyStatsResponse`, `StatsPeriod`)
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Records.swift:27-49` (`ConversationRecord.kingUserId`)
- Modify: `ios/BijeKit/Sources/BijeKit/Store/Schema.swift:95` (migration `v5-king`)
- Modify: `ios/BijeKit/Sources/BijeKit/Network/APIClient.swift`, `Network/HTTPAPIClient.swift`
- Modify: `ios/BijeKit/Sources/BijeKit/Session/LiveSession+Actions.swift` (`leaderboard`, `myStats`)
- Modify: `ios/BijeKit/Sources/BijeKit/Session/Validation.swift:29` (`FeatureUnavailable.stats`)
- Modify: `ios/BijeKit/Tests/BijeKitTests/Support/FakeAPIClient.swift`
- Create: `ios/BijeKit/Tests/BijeKitTests/ReactionStatsTests.swift`

**Interfaces:**
- Consumes: les réponses JSON des tâches 1 et 3.
- Produces:
  - `ConversationDTO.kingUserId: String?` et `ConversationRecord.kingUserId: String?` ;
  - `public enum StatsPeriod: String, CaseIterable, Sendable { case week, month, all }` ;
  - `public struct LeaderboardResponse: Codable, Equatable, Sendable { since: Date; entries: [LeaderboardEntry]; kingUserId: String? }`, `public struct LeaderboardEntry: Codable, Equatable, Sendable, Identifiable { userId: String; score: Int; id: String { userId } }` ;
  - `public struct MyStatsResponse: Codable, Equatable, Sendable` (champs : `period: String`, `received: Int`, `given: Int`, `receivedPrevious: Int?`, `givenPrevious: Int?`, `fans: [PersonCount]`, `favorites: [PersonCount]`, `topReceivedEmoji: String?`, `topGivenEmoji: String?`, `starMessage: StarMessage?`, `crowns: [String]`), `public struct PersonCount: Codable, Equatable, Sendable, Identifiable { userId: String; count: Int }`, `public struct StarMessage: Codable, Equatable, Sendable { messageId, conversationId: String; count: Int; body: String; kind: String }` ;
  - `APIClient.leaderboard(conversationId: String) async throws -> LeaderboardResponse`, `APIClient.myStats(period: StatsPeriod) async throws -> MyStatsResponse` ;
  - `LiveSession.leaderboard(conversationId:) async throws -> LeaderboardResponse` et `LiveSession.myStats(period:) async throws -> MyStatsResponse`, qui transforment un 404 en `FeatureUnavailable.stats`.

- [ ] **Step 1: Write the failing tests**

`ios/BijeKit/Tests/BijeKitTests/ReactionStatsTests.swift` :

```swift
@testable import BijeKit
import GRDB
import XCTest

final class ReactionStatsTests: XCTestCase {
    func testConversationDecodesKingOrNone() throws {
        let decoder = BijeJSON.decoder()
        let withKing = #"{"id":"c","kind":"group","title":"Amis","last_seq":1,"created_at":"2026-10-04T10:00:00Z","king_user_id":"bob"}"#
        let older = #"{"id":"c","kind":"group","title":"Amis","last_seq":1,"created_at":"2026-10-04T10:00:00Z"}"#
        XCTAssertEqual(try decoder.decode(ConversationDTO.self, from: Data(withKing.utf8)).kingUserId, "bob")
        XCTAssertNil(try decoder.decode(ConversationDTO.self, from: Data(older.utf8)).kingUserId)
    }

    func testKingIsStored() throws {
        let store = try Store.inMemory()
        var dto = ConversationDTO(id: "c", kind: "group", title: "Amis", lastSeq: 1, createdAt: Date())
        dto.kingUserId = "bob"
        try store.writer.write { db in try ConversationRecord(dto).insert(db) }
        let stored = try store.reader.read { db in try ConversationRecord.fetchOne(db, key: "c") }
        XCTAssertEqual(stored?.kingUserId, "bob")
    }

    func testLeaderboardAndStatsDecode() throws {
        let decoder = BijeJSON.decoder()
        let board = #"{"since":"2026-09-27T10:00:00Z","entries":[{"user_id":"bob","score":3}],"king_user_id":"bob"}"#
        XCTAssertEqual(try decoder.decode(LeaderboardResponse.self, from: Data(board.utf8)),
                       LeaderboardResponse(since: ISO8601DateFormatter().date(from: "2026-09-27T10:00:00Z")!,
                                           entries: [LeaderboardEntry(userId: "bob", score: 3)], kingUserId: "bob"))
        let stats = #"""
        {"period":"all","received":4,"given":1,"fans":[{"user_id":"carol","count":3}],"favorites":[],
         "top_received_emoji":"👍","top_given_emoji":null,
         "star_message":{"message_id":"m","conversation_id":"c","count":2,"body":"Le message star","kind":"text"},
         "crowns":["c"]}
        """#
        let decoded = try decoder.decode(MyStatsResponse.self, from: Data(stats.utf8))
        XCTAssertEqual(decoded.received, 4)
        XCTAssertNil(decoded.receivedPrevious, "absent for all")
        XCTAssertEqual(decoded.fans, [PersonCount(userId: "carol", count: 3)])
        XCTAssertEqual(decoded.starMessage?.body, "Le message star")
        XCTAssertEqual(decoded.crowns, ["c"])
    }

    @MainActor
    func testOlderServerMeansStatsUnavailable() async throws {
        let api = FakeAPIClient()
        api.leaderboardResult = .failure(APIError.http(status: 404, code: "not_found", message: "no route"))
        api.myStatsResult = .failure(APIError.http(status: 404, code: "not_found", message: "no route"))
        let live = try Factories.liveSession(api: api)
        do {
            _ = try await live.leaderboard(conversationId: "c")
            XCTFail("expected FeatureUnavailable.stats")
        } catch FeatureUnavailable.stats {}
        do {
            _ = try await live.myStats(period: .week)
            XCTFail("expected FeatureUnavailable.stats")
        } catch FeatureUnavailable.stats {}
        XCTAssertEqual(api.calls.suffix(2), ["leaderboard:c", "myStats:week"])
    }
}
```

`store.writer` (peut-être nommé autrement ou interne au module : `@testable import` y donne accès), `Factories.liveSession(api:)`, `api.calls` et la forme des enregistrements (`record(...)`) sont ceux de `Support/Factories.swift` et `Support/FakeAPIClient.swift` : les lire et adapter les noms à ce qui existe (par exemple le test des réactions rapides dans `QuickReactionsTests.swift:278` montre comment une session est créée sur un `FakeAPIClient` et comment un 404 est simulé).

- [ ] **Step 2: Run them to verify they fail**

Run: `cd ios/BijeKit && swift test --filter ReactionStatsTests 2>&1 | tail -5`
Expected: erreur de compilation (`kingUserId`, `LeaderboardResponse` inconnus).

- [ ] **Step 3: Implement the models, storage and calls**

`DTOs.swift`, dans `ConversationDTO` après `quickReactions` : `public var kingUserId: String?` (avec la doc « The group's king; nil without one or from servers older than the feature »), et le paramètre `kingUserId: String? = nil` à la fin de l'`init` memberwise. À la fin du fichier :

```swift
/// `GET /users/me/stats?period=`: 7 rolling days, the calendar month (Paris), or all time.
public enum StatsPeriod: String, CaseIterable, Sendable {
    case week, month, all
}

/// `GET /conversations/{id}/leaderboard`: reactions received over 7 days, best first.
public struct LeaderboardResponse: Codable, Equatable, Sendable {
    public var since: Date
    public var entries: [LeaderboardEntry]
    public var kingUserId: String?

    public init(since: Date, entries: [LeaderboardEntry], kingUserId: String? = nil) {
        self.since = since
        self.entries = entries
        self.kingUserId = kingUserId
    }
}

public struct LeaderboardEntry: Codable, Equatable, Sendable, Identifiable {
    public var userId: String
    public var score: Int
    public var id: String { userId }

    public init(userId: String, score: Int) {
        self.userId = userId
        self.score = score
    }
}

public struct PersonCount: Codable, Equatable, Sendable, Identifiable {
    public var userId: String
    public var count: Int
    public var id: String { userId }

    public init(userId: String, count: Int) {
        self.userId = userId
        self.count = count
    }
}

/// My most reacted message of the period, with its text: it may not be in the local cache.
public struct StarMessage: Codable, Equatable, Sendable {
    public var messageId: String
    public var conversationId: String
    public var count: Int
    public var body: String
    public var kind: String
}

/// `GET /users/me/stats`: the previous period is nil for `all`.
public struct MyStatsResponse: Codable, Equatable, Sendable {
    public var period: String
    public var received: Int
    public var given: Int
    public var receivedPrevious: Int?
    public var givenPrevious: Int?
    public var fans: [PersonCount]
    public var favorites: [PersonCount]
    public var topReceivedEmoji: String?
    public var topGivenEmoji: String?
    public var starMessage: StarMessage?
    public var crowns: [String]
}
```

`Records.swift`, `ConversationRecord` : `public var kingUserId: String?` après `quickReactions`, et `kingUserId = dto.kingUserId` dans `init(_ dto:)`.

`Schema.swift`, après `v4-quick-reactions` :

```swift
        migrator.registerMigration("v5-king") { db in
            try db.alter(table: "conversations") { t in
                t.add(column: "kingUserId", .text)          // the group's king, NULL = none
            }
        }
```

`APIClient.swift`, à la fin du protocole :

```swift
    /// The group's leaderboard over 7 days.
    func leaderboard(conversationId: String) async throws -> LeaderboardResponse
    /// My own reaction stats for `period`.
    func myStats(period: StatsPeriod) async throws -> MyStatsResponse
```

`HTTPAPIClient.swift`, à côté de `quickReactions()` :

```swift
    public func leaderboard(conversationId: String) async throws -> LeaderboardResponse {
        try await send("GET", "/conversations/\(conversationId)/leaderboard")
    }

    public func myStats(period: StatsPeriod) async throws -> MyStatsResponse {
        try await send("GET", "/users/me/stats?period=\(period.rawValue)")
    }
```

`Validation.swift`, `FeatureUnavailable` : ajouter `case stats` et, dans sa description en français (même forme que les cas existants), « Ton serveur ne propose pas encore les stats. ».

`LiveSession+Actions.swift`, nouvelle section :

```swift
    // MARK: Reaction stats

    /// A server older than the feature answers 404: `FeatureUnavailable.stats`.
    public func leaderboard(conversationId: String) async throws -> LeaderboardResponse {
        do { return try await api.leaderboard(conversationId: conversationId) } catch { throw Self.statsError(error) }
    }

    public func myStats(period: StatsPeriod) async throws -> MyStatsResponse {
        do { return try await api.myStats(period: period) } catch { throw Self.statsError(error) }
    }

    private static func statsError(_ error: Error) -> Error {
        if let error = error as? APIError, error.status == 404 { return FeatureUnavailable.stats }
        return error
    }
```

`FakeAPIClient.swift` : `var leaderboardResult: Result<LeaderboardResponse, Error> = .failure(FakeAPIClient.unscripted)`, `var myStatsResult: Result<MyStatsResponse, Error> = .failure(FakeAPIClient.unscripted)`, et les deux méthodes qui appellent `record("leaderboard:\(conversationId)")` / `record("myStats:\(period.rawValue)")` puis renvoient `try …Result.get()`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `cd ios/BijeKit && swift test 2>&1 | tail -3`
Expected: `Executed … tests, with 0 failures`.

- [ ] **Step 5: Commit**

```bash
git add ios/BijeKit
git commit -m "feat(ios): king, leaderboard and stats in BijeKit"
```

---

### Task 5: La couronne dans le groupe (bulles et membres)

**Files:**
- Create: `ios/Bije/Design/CrownBadge.swift`
- Modify: `ios/Bije/Design/MessageBubble.swift:6-100` (paramètre `isKing`)
- Modify: `ios/Bije/Screens/ConversationView.swift:308` (passe `isKing`)
- Modify: `ios/Bije/Screens/ConversationDetailsView.swift:105-114` (ligne de membre)
- Modify: `ios/Bije/App/UITestHooks.swift` (`-BijeUITestKing`)
- Create: `ios/BijeUITests/ReactionStatsTests.swift`

**Interfaces:**
- Consumes: `ConversationRecord.kingUserId` (tâche 4), `ConversationDetails.conversation`.
- Produces: `View.crowned(_ isKing: Bool) -> some View` (couronne 👑 en haut de l'avatar, identifiant d'accessibilité `crown`, libellé « Roi de la conversation ») ; argument de lancement `-BijeUITestKing` (Léa est la reine de « Famille »).

- [ ] **Step 1: Write the failing UI test**

`ios/BijeUITests/ReactionStatsTests.swift` :

```swift
import XCTest

/// The crown, the leaderboard of Infos and « Mes stats », on fixtures (no server):
/// `-BijeUITestKing` makes Léa the king of « Famille », `-BijeUITestStats` answers the leaderboard
/// and « Mes stats » from fixtures. Screenshots go to `BIJE_SHOT_DIR` when set.
final class ReactionStatsTests: XCTestCase {
    private var app: XCUIApplication!

    func testTheKingWearsACrownInTheConversationAndInInfos() throws {
        continueAfterFailure = true
        launch(["-BijeUITestKing"])
        openFamille()
        XCTAssertTrue(app.descendants(matching: .any)["crown"].firstMatch.waitForExistence(timeout: 5),
                      "a crown next to Léa's messages")
        attach("king-conversation")
        app.buttons["conversation.header"].tap()
        let crownedRow = app.cells.containing(.any, identifier: "crown").firstMatch
        XCTAssertTrue(crownedRow.waitForExistence(timeout: 5), "a crown in the members list")
        XCTAssertTrue(crownedRow.staticTexts["Léa"].exists, "on Léa's row")
        attach("king-infos")
    }

    // MARK: Helpers

    private func launch(_ extra: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-BijeUITestFixtures"] + extra
        app.launch()
        dismissNotificationPermissionAlert()
    }

    private func openFamille() {
        let famille = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Famille'")).firstMatch
        XCTAssertTrue(famille.waitForExistence(timeout: 10), "conversation list shown")
        let header = app.buttons["conversation.header"]
        for _ in 0..<3 where !header.exists {
            famille.tap()
            _ = header.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(header.exists, "conversation opened")
    }
}
```

`attach(_:)` et `dismissNotificationPermissionAlert()` sont des aides partagées des tests UI existants (voir `QuickReactionsTests.swift`) : si elles sont privées à une classe, les reprendre de l'extension partagée qui les définit (`grep -rn "func attach" ios/BijeUITests`). Le nom affiché de Léa dans les fixtures est celui de `PreviewData` : le vérifier.

- [ ] **Step 2: Run it to verify it fails**

Run: `cd ios && xcodegen generate && xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/ReactionStatsTests 2>&1 | grep -E "error:|Test Case|\*\* TEST"`
Expected: `** TEST FAILED **`, aucune couronne trouvée.

- [ ] **Step 3: Implement the crown**

`ios/Bije/Design/CrownBadge.swift` :

```swift
import SwiftUI

extension View {
    /// The group's king: a small 👑 on top of the avatar. Nothing otherwise.
    func crowned(_ isKing: Bool) -> some View {
        overlay(alignment: .top) {
            if isKing {
                Text("👑")
                    .font(.system(size: 12))
                    .offset(y: -9)
                    .accessibilityLabel("Roi de la conversation")
                    .accessibilityIdentifier("crown")
            }
        }
    }
}
```

`MessageBubble.swift` : ajouter la propriété `var isKing = false` à côté de `isGroup`, et appliquer `.crowned(isKing)` aux deux `AvatarView(user: row.author, size: Theme.Size.bubbleAvatar)` de `fullRow` (lignes ~90 et ~96).

`ConversationView.swift:308`, là où `MessageBubble` est construit : passer `isKing: details?.conversation.kingUserId == row.message.authorId` (le nom exact du champ auteur de `MessageRecord` est à lire dans `Records.swift`).

`ConversationDetailsView.swift`, ligne de membre : `AvatarView(user: member.user, size: 36)` devient `AvatarView(user: member.user, size: 36).crowned(details.isGroup && details.conversation.kingUserId == member.member.userId)` (le modificateur `.opensPhoto` reste après).

`UITestHooks.swift` : documenter `-BijeUITestKing (with fixtures): Léa is the king of « Famille ».` dans l'en-tête ; l'ajouter à la liste des arguments qui construisent un `snapshot` modifié, puis :

```swift
            if arguments.contains("-BijeUITestKing") {
                snapshot.conversations = snapshot.conversations.map { conversation in
                    var conversation = conversation
                    if conversation.id == "famille" { conversation.kingUserId = "lea" }
                    return conversation
                }
            }
```

- [ ] **Step 4: Run it to verify it passes, with the other UI tests of the bubble**

Run: `cd ios && xcodegen generate && xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/ReactionStatsTests -only-testing:BijeUITests/QuickReactionsTests 2>&1 | grep -E "error:|Test Case|\*\* TEST"`
Expected: `** TEST SUCCEEDED **`.

- [ ] **Step 5: Commit**

```bash
git add ios/
git commit -m "feat(ios): the king wears a crown in the group"
```

---

### Task 6: Le classement dans les Infos du groupe

**Files:**
- Modify: `ios/Bije/Screens/ConversationDetailsView.swift` (section « Classement — 7 derniers jours »)
- Modify: `ios/Bije/App/UITestHooks.swift` (`-BijeUITestStats`, `leaderboardFixture`)
- Modify: `ios/BijeKit/Sources/BijeKit/Presentation/` : créer `ReactionStats.swift`
- Create: `ios/BijeKit/Tests/BijeKitTests/ReactionStatsPresentationTests.swift`
- Test: `ios/BijeUITests/ReactionStatsTests.swift`

**Interfaces:**
- Consumes: `LiveSession.leaderboard(conversationId:)`, `FeatureUnavailable.stats`, `LeaderboardResponse` (tâche 4) ; `.crowned` (tâche 5).
- Produces: `public enum ReactionStats` (BijeKit, pur) avec `static func displayName(_ user: UserRecord?) -> String` (« Quelqu'un » sans utilisateur connu) et `static func evolution(current: Int, previous: Int?) -> String?` (utilisé tâche 7) ; argument `-BijeUITestStats` ; `UITestHooks.leaderboardFixture: LeaderboardResponse`.

- [ ] **Step 1: Write the failing tests**

`ios/BijeKit/Tests/BijeKitTests/ReactionStatsPresentationTests.swift` :

```swift
@testable import BijeKit
import XCTest

final class ReactionStatsPresentationTests: XCTestCase {
    func testUnknownPersonIsSomeone() {
        XCTAssertEqual(ReactionStats.displayName(nil), "Quelqu'un")
        XCTAssertEqual(ReactionStats.displayName(UserRecord(UserDTO(id: "lea", displayName: "Léa"))), "Léa")
    }

    func testEvolutionAgainstThePreviousPeriod() {
        XCTAssertEqual(ReactionStats.evolution(current: 7, previous: 3), "+4 vs période précédente")
        XCTAssertEqual(ReactionStats.evolution(current: 2, previous: 5), "−3 vs période précédente")
        XCTAssertEqual(ReactionStats.evolution(current: 4, previous: 4), "= période précédente")
        XCTAssertNil(ReactionStats.evolution(current: 4, previous: nil), "no previous period for « Depuis le début »")
    }
}
```

(Le constructeur `UserRecord(UserDTO(...))` est celui de `Records.swift` : l'adapter s'il diffère.)

Dans `ios/BijeUITests/ReactionStatsTests.swift`, ajouter :

```swift
    func testInfosShowsTheLeaderboard() throws {
        continueAfterFailure = true
        launch(["-BijeUITestKing", "-BijeUITestStats"])
        openFamille()
        app.buttons["conversation.header"].tap()
        let header = app.staticTexts["Classement — 7 derniers jours"]
        for _ in 0..<4 where !header.exists { app.swipeUp() }
        XCTAssertTrue(header.waitForExistence(timeout: 5), "leaderboard section shown")
        XCTAssertTrue(app.staticTexts["leaderboard.score.lea"].exists, "Léa's score")
        XCTAssertEqual(app.staticTexts["leaderboard.score.lea"].label, "5")
        attach("leaderboard-infos")
    }
```

- [ ] **Step 2: Run them to verify they fail**

Run: `cd ios/BijeKit && swift test --filter ReactionStatsPresentationTests 2>&1 | tail -3`
Expected: erreur de compilation (`ReactionStats` inconnu). Puis le test UI (commande de la tâche 5, `-only-testing:BijeUITests/ReactionStatsTests/testInfosShowsTheLeaderboard`) : `** TEST FAILED **`.

- [ ] **Step 3: Implement the presentation helpers**

`ios/BijeKit/Sources/BijeKit/Presentation/ReactionStats.swift` :

```swift
import Foundation

/// Texts of the leaderboard and of « Mes stats ».
public enum ReactionStats {
    /// A member not in the local base yet still gets a row.
    public static func displayName(_ user: UserRecord?) -> String {
        user?.displayName ?? "Quelqu'un"
    }

    /// « +4 vs période précédente », « −3 … », « = période précédente »; nil without a previous period.
    public static func evolution(current: Int, previous: Int?) -> String? {
        guard let previous else { return nil }
        let delta = current - previous
        if delta == 0 { return "= période précédente" }
        return "\(delta > 0 ? "+" : "−")\(abs(delta)) vs période précédente"
    }
}
```

- [ ] **Step 4: Implement the section**

`ConversationDetailsView.swift` :

État, à côté des autres `@State` :

```swift
    /// The group's leaderboard: nil while loading; hidden when the server does not know the route.
    @State private var leaderboard: LeaderboardResponse?
    @State private var leaderboardUnavailable = false
    @State private var leaderboardOffline = false
    @State private var leaderboardUsers: [String: UserRecord] = [:]
```

Section, entre la section « Réactions » et « Membres » :

```swift
                if details.isGroup && !leaderboardUnavailable {
                    Section("Classement — 7 derniers jours") {
                        if let leaderboard {
                            if leaderboard.entries.isEmpty {
                                Text("Pas encore de réactions cette semaine.").foregroundStyle(.secondary)
                            }
                            ForEach(leaderboard.entries) { entry in
                                let user = leaderboardUsers[entry.userId]
                                HStack(spacing: Theme.Spacing.m) {
                                    AvatarView(user: user, size: 28).crowned(entry.userId == leaderboard.kingUserId)
                                    Text(ReactionStats.displayName(user))
                                    Spacer()
                                    Text("\(entry.score)").monospacedDigit().foregroundStyle(.secondary)
                                        .accessibilityIdentifier("leaderboard.score.\(entry.userId)")
                                }
                            }
                        } else if leaderboardOffline {
                            Text("Classement indisponible hors ligne").foregroundStyle(.secondary)
                        } else {
                            ProgressView()
                        }
                    }
                }
```

Chargement, un `.task` de plus sur la liste (à côté des deux autres) :

```swift
        .task { await loadLeaderboard() }
```

et la méthode :

```swift
    private func loadLeaderboard() async {
        #if DEBUG
        if UITestHooks.usesFixtures {
            guard UITestHooks.statsFixtures else { leaderboardOffline = true; return }
            await show(UITestHooks.leaderboardFixture)
            return
        }
        #endif
        do {
            await show(try await live.leaderboard(conversationId: conversationId))
        } catch FeatureUnavailable.stats {
            leaderboardUnavailable = true
        } catch {
            leaderboardOffline = true
        }
    }

    private func show(_ board: LeaderboardResponse) async {
        let ids = board.entries.map(\.userId)
        leaderboardUsers = (try? await live.store.reader.read { db in
            try UserRecord.fetchAll(db, keys: ids)
        }).map { Dictionary(uniqueKeysWithValues: $0.map { ($0.id, $0) }) } ?? [:]
        leaderboard = board
    }
```

(Une conversation à deux n'appelle jamais la route : la section n'existe que pour `details.isGroup`. Mais `details` peut être nil au premier passage : `loadLeaderboard` ne dépend pas de `details`, le serveur répondrait 404 pour un tête-à-tête, ce qui masquerait la section, sans effet visible.)

`UITestHooks.swift` : documenter `-BijeUITestStats (with fixtures): the leaderboard and « Mes stats » answer from fixtures (Léa 5, Tom 2).` ; puis :

```swift
    static var statsFixtures: Bool { ProcessInfo.processInfo.arguments.contains("-BijeUITestStats") }
    static let leaderboardFixture = LeaderboardResponse(
        since: PreviewData.now.addingTimeInterval(-7 * 86_400),
        entries: [LeaderboardEntry(userId: "lea", score: 5), LeaderboardEntry(userId: "tom", score: 2)],
        kingUserId: "lea")
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `cd ios/BijeKit && swift test 2>&1 | tail -3`, puis la commande UI de la tâche 5 avec `-only-testing:BijeUITests/ReactionStatsTests`.
Expected: `0 failures`, puis `** TEST SUCCEEDED **`.

- [ ] **Step 6: Commit**

```bash
git add ios/
git commit -m "feat(ios): leaderboard section in the group's Infos"
```

---

### Task 7: « Mes stats » dans Réglages (lecture seule)

**Files:**
- Create: `ios/Bije/Screens/MyStatsView.swift`
- Modify: `ios/Bije/Screens/SettingsView.swift:46-61` (entrée dans « Mes messages »)
- Modify: `ios/Bije/App/UITestHooks.swift` (`myStatsFixture`)
- Modify: `ios/README.md` (liste des écrans, si elle existe)
- Test: `ios/BijeUITests/ReactionStatsTests.swift`

**Interfaces:**
- Consumes: `LiveSession.myStats(period:)`, `StatsPeriod`, `MyStatsResponse`, `FeatureUnavailable.stats` (tâche 4) ; `ReactionStats.displayName`, `ReactionStats.evolution`, `UITestHooks.statsFixtures` (tâche 6) ; `Queries.conversationDetails(db, conversationId:, me:)` pour le nom des conversations.
- Produces: `MyStatsView` (identifiants : `settings.myStats`, `myStats.period`, `myStats.received`, `myStats.star`, `myStats.empty`) ; `UITestHooks.myStatsFixture: MyStatsResponse`.

- [ ] **Step 1: Write the failing UI test**

Dans `ios/BijeUITests/ReactionStatsTests.swift` :

```swift
    func testMyStatsShowsMyNumbersReadOnly() throws {
        continueAfterFailure = true
        launch(["-BijeUITestKing", "-BijeUITestStats"])
        app.buttons["Réglages"].tap()
        let link = app.buttons["settings.myStats"]
        XCTAssertTrue(link.waitForExistence(timeout: 5), "« Mes stats » in Réglages")
        link.tap()
        XCTAssertTrue(app.staticTexts["myStats.received"].waitForExistence(timeout: 5), "received count")
        XCTAssertEqual(app.staticTexts["myStats.received"].label, "12")
        XCTAssertTrue(app.staticTexts["+4 vs période précédente"].exists, "evolution")
        XCTAssertTrue(app.staticTexts["Pour samedi, qui ramène le gâteau ?"].exists, "the star message, as text")
        XCTAssertFalse(app.buttons["myStats.star"].exists, "the star message is not a button")
        attach("my-stats-week")
        app.segmentedControls["myStats.period"].buttons["Depuis le début"].tap()
        XCTAssertFalse(app.staticTexts["+4 vs période précédente"].waitForExistence(timeout: 2),
                       "no evolution for all time")
        attach("my-stats-all")
    }
```

- [ ] **Step 2: Run it to verify it fails**

Run: la commande UI de la tâche 5 avec `-only-testing:BijeUITests/ReactionStatsTests/testMyStatsShowsMyNumbersReadOnly`.
Expected: `** TEST FAILED **` (pas d'entrée `settings.myStats`).

- [ ] **Step 3: Implement the fixture**

`UITestHooks.swift`, à côté de `leaderboardFixture` :

```swift
    /// « Mes stats » of the fixtures: the week has a previous period, « Depuis le début » has none.
    static func myStatsFixture(_ period: StatsPeriod) -> MyStatsResponse {
        MyStatsResponse(
            period: period.rawValue, received: 12, given: 5,
            receivedPrevious: period == .all ? nil : 8, givenPrevious: period == .all ? nil : 6,
            fans: [PersonCount(userId: "lea", count: 7), PersonCount(userId: "tom", count: 5)],
            favorites: [PersonCount(userId: "tom", count: 3)],
            topReceivedEmoji: "😂", topGivenEmoji: "❤️",
            starMessage: StarMessage(messageId: "m-star", conversationId: "famille", count: 6,
                                     body: "Pour samedi, qui ramène le gâteau ?", kind: "text"),
            crowns: ["famille"])
    }
```

(`MyStatsResponse` et `StarMessage` n'ont pas d'`init` public memberwise hors du module : ajouter dans `DTOs.swift` un `public init` pour chacun, avec tous les champs, comme `LeaderboardResponse`.)

- [ ] **Step 4: Implement the screen**

`ios/Bije/Screens/MyStatsView.swift` :

```swift
import BijeKit
import SwiftUI

/// « Mes stats »: my reaction numbers over a period. Read-only: nothing here opens another screen.
struct MyStatsView: View {
    @Environment(LiveSession.self) private var live
    @State private var period: StatsPeriod = .week
    @State private var stats: MyStatsResponse?
    @State private var users: [String: UserRecord] = [:]
    @State private var titles: [String: String] = [:]
    @State private var failure: String?

    var body: some View {
        List {
            Section {
                Picker("Période", selection: $period) {
                    Text("7 jours").tag(StatsPeriod.week)
                    Text("Ce mois-ci").tag(StatsPeriod.month)
                    Text("Depuis le début").tag(StatsPeriod.all)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("myStats.period")
                .listRowBackground(Color.clear)
            }
            if let failure {
                Text(failure).foregroundStyle(.secondary)
            } else if let stats {
                content(stats)
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Mes stats")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: period) { await load() }
    }

    @ViewBuilder private func content(_ stats: MyStatsResponse) -> some View {
        if stats.received == 0 && stats.given == 0 {
            Text("Pas encore de réactions sur cette période.").foregroundStyle(.secondary)
                .accessibilityIdentifier("myStats.empty")
        }
        Section {
            count("Reçues", stats.received, previous: stats.receivedPrevious, id: "myStats.received")
            count("Données", stats.given, previous: stats.givenPrevious, id: "myStats.given")
        }
        if !stats.fans.isEmpty { people("Tes fans", stats.fans) }
        if !stats.favorites.isEmpty { people("Tes coups de cœur", stats.favorites) }
        if stats.topReceivedEmoji != nil || stats.topGivenEmoji != nil {
            Section("Emojis") {
                if let emoji = stats.topReceivedEmoji { LabeledContent("Le plus reçu", value: emoji) }
                if let emoji = stats.topGivenEmoji { LabeledContent("Le plus donné", value: emoji) }
            }
        }
        if let star = stats.starMessage {
            Section("Ton message star") {
                VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                    Text(star.kind == "image" ? "📷 Photo" : star.body).lineLimit(4)
                    Text("\(titles[star.conversationId] ?? "Conversation") · \(star.count) réaction\(star.count > 1 ? "s" : "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        if !stats.crowns.isEmpty {
            Section("Tes couronnes 👑") {
                ForEach(stats.crowns, id: \.self) { Text(titles[$0] ?? "Groupe") }
            }
        }
    }

    private func count(_ title: String, _ value: Int, previous: Int?, id: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value)").font(.title3.weight(.semibold)).monospacedDigit().accessibilityIdentifier(id)
            }
            if let evolution = ReactionStats.evolution(current: value, previous: previous) {
                Text(evolution).font(.caption)
                    .foregroundStyle(previous.map { value >= $0 } ?? true ? Color.green : Color.red)
            }
        }
    }

    private func people(_ title: String, _ list: [PersonCount]) -> some View {
        Section(title) {
            ForEach(list) { person in
                let user = users[person.userId]
                HStack(spacing: Theme.Spacing.m) {
                    AvatarView(user: user, size: 28)
                    Text(ReactionStats.displayName(user))
                    Spacer()
                    Text("\(person.count)").monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
    }

    private func load() async {
        failure = nil
        stats = nil
        do {
            let result: MyStatsResponse
            #if DEBUG
            if UITestHooks.usesFixtures {
                guard UITestHooks.statsFixtures else { throw URLError(.notConnectedToInternet) }
                result = UITestHooks.myStatsFixture(period)
            } else {
                result = try await live.myStats(period: period)
            }
            #else
            result = try await live.myStats(period: period)
            #endif
            await resolveNames(result)
            stats = result
        } catch FeatureUnavailable.stats {
            failure = "Ton serveur ne propose pas encore les stats."
        } catch {
            failure = "Stats indisponibles hors ligne."
        }
    }

    /// Names of the people and conversations, from the local base.
    private func resolveNames(_ stats: MyStatsResponse) async {
        let userIds = (stats.fans + stats.favorites).map(\.userId)
        let conversationIds = stats.crowns + (stats.starMessage.map { [$0.conversationId] } ?? [])
        let me = live.me
        let (people, names) = (try? await live.store.reader.read { db in
            let people = try UserRecord.fetchAll(db, keys: userIds)
            var names: [String: String] = [:]
            for id in conversationIds {
                names[id] = try Queries.conversationDetails(db, conversationId: id, me: me)?.title
            }
            return (people, names)
        }) ?? ([], [:])
        users = Dictionary(uniqueKeysWithValues: people.map { ($0.id, $0) })
        titles = names
    }
}
```

`SettingsView.swift`, section « Mes messages », après l'entrée « Mes réactions rapides » (et en dehors de son `if`) :

```swift
                    NavigationLink {
                        MyStatsView()
                    } label: {
                        Label("Mes stats", systemImage: "chart.bar")
                    }
                    .accessibilityIdentifier("settings.myStats")
```

- [ ] **Step 5: Run every UI test of the feature and the BijeKit suite**

Run: `cd ios/BijeKit && swift test 2>&1 | tail -3`, puis `cd ios && xcodegen generate && xcodebuild test -project Bije.xcodeproj -scheme Bije -destination 'platform=iOS Simulator,name=iPhone 18 Pro' -only-testing:BijeUITests/ReactionStatsTests -only-testing:BijeUITests/QuickReactionsTests 2>&1 | grep -E "error:|Test Case|\*\* TEST"`
Expected: `0 failures`, puis `** TEST SUCCEEDED **`.

- [ ] **Step 6: Commit**

```bash
git add ios/
git commit -m "feat(ios): « Mes stats » in Réglages, read-only"
```

---

## Après la fusion

Sortie `develop` → `main` (serveur : migration `0005` appliquée au démarrage ; app : TestFlight). À vérifier sur iPhone dans un vrai groupe : une réaction fait apparaître la couronne et la ligne « 👑 … », le classement des Infos, « Mes stats » sur les trois périodes.
