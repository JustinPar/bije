use serde::{Deserialize, Serialize};
use sqlx::{PgConnection, PgPool};
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{error::AppResult, presence::ServerMessage, state::AppState};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum EventType {
    #[serde(rename = "message.new")]
    MessageNew,
    #[serde(rename = "message.updated")]
    MessageUpdated,
    #[serde(rename = "reaction.set")]
    ReactionSet,
    #[serde(rename = "reaction.unset")]
    ReactionUnset,
    #[serde(rename = "read.updated")]
    ReadUpdated,
    #[serde(rename = "conversation.updated")]
    ConversationUpdated,
    #[serde(rename = "member.added")]
    MemberAdded,
    #[serde(rename = "member.removed")]
    MemberRemoved,
    #[serde(rename = "member.updated")]
    MemberUpdated,
    #[serde(rename = "user.updated")]
    UserUpdated,
    #[serde(rename = "quick_reactions.changed")]
    QuickReactionsChanged,
    #[serde(rename = "settings.changed")]
    SettingsChanged,
    #[serde(rename = "ai_memory.changed")]
    AiMemoryChanged,
    /// Private to the voter: their answers to a poll (`emit_private`).
    #[serde(rename = "poll.voted")]
    PollVoted,
    /// A Bijou's card changed (title, date, answers, cancellation).
    #[serde(rename = "bijou.changed")]
    BijouChanged,
    /// Private to the proposer: a suggestion to make a Bijou appeared or went away (`emit_private`).
    #[serde(rename = "bijou_suggestion.changed")]
    BijouSuggestionChanged,
    /// A group became public or private (everyone), or my visit to the list of public groups turned my dot off
    /// (`emit_private`). Empty payload: the apps read `GET /conversations/public` again.
    #[serde(rename = "public_groups.changed")]
    PublicGroupsChanged,
    /// The server's name, short name, colour or icon changed (everyone). Empty payload: the apps read
    /// `GET /server/info` again.
    #[serde(rename = "server.updated")]
    ServerUpdated,
}

impl EventType {
    pub fn as_str(&self) -> &'static str {
        match self {
            EventType::MessageNew => "message.new",
            EventType::MessageUpdated => "message.updated",
            EventType::ReactionSet => "reaction.set",
            EventType::ReactionUnset => "reaction.unset",
            EventType::ReadUpdated => "read.updated",
            EventType::ConversationUpdated => "conversation.updated",
            EventType::MemberAdded => "member.added",
            EventType::MemberRemoved => "member.removed",
            EventType::MemberUpdated => "member.updated",
            EventType::UserUpdated => "user.updated",
            EventType::QuickReactionsChanged => "quick_reactions.changed",
            EventType::SettingsChanged => "settings.changed",
            EventType::AiMemoryChanged => "ai_memory.changed",
            EventType::PollVoted => "poll.voted",
            EventType::BijouChanged => "bijou.changed",
            EventType::BijouSuggestionChanged => "bijou_suggestion.changed",
            EventType::PublicGroupsChanged => "public_groups.changed",
            EventType::ServerUpdated => "server.updated",
        }
    }
}

#[derive(Debug, Clone, Serialize, sqlx::FromRow)]
pub struct EventDto {
    pub id: i64,
    pub conversation_id: Option<Uuid>,
    #[sqlx(rename = "type")]
    pub r#type: String,
    pub payload: serde_json::Value,
    #[serde(with = "time::serde::rfc3339")]
    pub created_at: OffsetDateTime,
}

pub const EVENT_COLUMNS: &str = "id, conversation_id, type, payload, created_at";

/// Key of the global advisory lock serializing event writers.
pub const EVENT_LOCK_KEY: i64 = 0x6269_6a73; // "bijs"

/// Opens a transaction for any write that emits events. Takes the global advisory
/// lock FIRST, before any row lock, and holds it until commit.
///
/// Why: `events.id` values are allocated before commit. Without this lock, a
/// transaction holding id 10 may commit after another holding id 11; a `/sync`
/// in between returns cursor 11 and event 10 is never delivered. With the lock,
/// ids commit in order. Taking it first also rules out lock-order deadlocks.
/// Cost: event-emitting writes are serialized, fine for a single instance.
pub async fn begin(db: &PgPool) -> AppResult<EventTx> {
    let mut tx = db.begin().await?;
    sqlx::query("SELECT pg_advisory_xact_lock($1)").bind(EVENT_LOCK_KEY).execute(&mut *tx).await?;
    Ok(EventTx(tx))
}

/// A transaction opened by `begin`, holding the event lock: the only place events can be emitted.
/// Derefs to the connection, so queries run on it as on a plain transaction: `&mut *tx` (`&mut **tx`
/// from a `&mut EventTx` parameter). A helper that emits takes `&mut EventTx`; one that only reads or
/// writes rows can keep `&mut PgConnection`, which `&mut EventTx` coerces to.
/// Dropped without `commit`, it rolls back.
/// Never call `events::begin` while holding an `EventTx` (nor run code that does): the second
/// connection would wait on the lock the first one holds, and both would hang (a deadlock).
pub struct EventTx(sqlx::Transaction<'static, sqlx::Postgres>);

impl EventTx {
    pub async fn commit(self) -> Result<(), sqlx::Error> {
        self.0.commit().await
    }

    pub async fn rollback(self) -> Result<(), sqlx::Error> {
        self.0.rollback().await
    }
}

impl std::ops::Deref for EventTx {
    type Target = PgConnection;
    fn deref(&self) -> &PgConnection {
        &self.0
    }
}

impl std::ops::DerefMut for EventTx {
    fn deref_mut(&mut self) -> &mut PgConnection {
        &mut self.0
    }
}

/// Appends an event inside the caller's `events::begin` transaction.
/// `conversation_id = None` means "visible to everyone".
pub async fn emit(
    tx: &mut EventTx,
    conversation_id: Option<Uuid>,
    kind: EventType,
    payload: &impl Serialize,
) -> AppResult<i64> {
    let payload = serde_json::to_value(payload).map_err(crate::error::AppError::internal)?;
    let id: i64 = sqlx::query_scalar("INSERT INTO events (conversation_id, type, payload) VALUES ($1, $2, $3) RETURNING id")
        .bind(conversation_id)
        .bind(kind.as_str())
        .bind(payload)
        .fetch_one(&mut **tx)
        .await?;
    Ok(id)
}

/// Appends an event visible to `user_id` only (all their devices), inside an `events::begin`
/// transaction; `conversation_id` is NULL. The payload must hold nothing private: a rolled-back
/// binary ignores `events.user_id` and would deliver the event to everyone.
pub async fn emit_private(tx: &mut EventTx, user_id: Uuid, kind: EventType, payload: &impl Serialize) -> AppResult<i64> {
    let payload = serde_json::to_value(payload).map_err(crate::error::AppError::internal)?;
    let id: i64 = sqlx::query_scalar("INSERT INTO events (conversation_id, user_id, type, payload) VALUES (NULL, $1, $2, $3) RETURNING id")
        .bind(user_id)
        .bind(kind.as_str())
        .bind(payload)
        .fetch_one(&mut **tx)
        .await?;
    Ok(id)
}

pub async fn member_user_ids(db: &PgPool, conversation_id: Uuid) -> AppResult<Vec<Uuid>> {
    let ids: Vec<(Uuid,)> = sqlx::query_as("SELECT user_id FROM members WHERE conversation_id = $1")
        .bind(conversation_id)
        .fetch_all(db)
        .await?;
    Ok(ids.into_iter().map(|(id,)| id).collect())
}

pub fn poke_users(state: &AppState, user_ids: &[Uuid]) {
    state.presence.send_to_users(user_ids, ServerMessage::Poke);
}

/// Tells every connected member of the conversation to run a sync. Call after commit.
pub async fn poke_conversation(state: &AppState, conversation_id: Uuid) {
    match member_user_ids(&state.db, conversation_id).await {
        Ok(ids) => poke_users(state, &ids),
        Err(e) => tracing::warn!(error = %e, "poke_conversation failed"),
    }
}

pub fn poke_everyone(state: &AppState) {
    let ids = state.presence.online_user_ids();
    poke_users(state, &ids);
}

/// Deletes events past retention, but always keeps the newest one so the head
/// cursor never goes back to 0.
pub async fn purge_old_events(db: &PgPool, retention_days: i64) -> AppResult<u64> {
    let res = sqlx::query(
        "DELETE FROM events
         WHERE created_at < now() - make_interval(days => $1::int)
           AND id < (SELECT max(id) FROM events)",
    )
        .bind(retention_days as i32)
        .execute(db)
        .await?;
    Ok(res.rows_affected())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn event_type_serializes_with_dots() {
        assert_eq!(serde_json::to_string(&EventType::MessageNew).unwrap(), "\"message.new\"");
        assert_eq!(EventType::MemberRemoved.as_str(), "member.removed");
        let back: EventType = serde_json::from_str("\"read.updated\"").unwrap();
        assert_eq!(back, EventType::ReadUpdated);
        assert_eq!(EventType::AiMemoryChanged.as_str(), "ai_memory.changed");
        assert_eq!(EventType::BijouChanged.as_str(), "bijou.changed");
        assert_eq!(EventType::BijouSuggestionChanged.as_str(), "bijou_suggestion.changed");
    }
}
