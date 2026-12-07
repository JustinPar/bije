use axum::{
    extract::{Query, State},
    Json,
};
use serde::{Deserialize, Serialize};
use sqlx::PgConnection;
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    dto::*,
    error::{AppError, AppResult, ErrorCode},
    events::{EventDto, EVENT_COLUMNS},
    state::AppState,
};

pub const BATCH_SIZE: i64 = 500;
pub const SNAPSHOT_MESSAGES_PER_CONVERSATION: i64 = 50;

#[derive(Deserialize, utoipa::IntoParams)]
#[into_params(parameter_in = Query)]
pub struct SyncQuery {
    /// `0` for the whole state, else the last `cursor`.
    #[param(minimum = 0)]
    pub since: i64,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct Snapshot {
    pub users: Vec<UserDto>,
    #[serde(flatten)]
    pub data: ConversationsData,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct ConversationsData {
    pub conversations: Vec<ConversationDto>,
    pub members: Vec<MemberDto>,
    pub messages: Vec<MessageDto>,
    pub reactions: Vec<ReactionDto>,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct SyncResponse {
    /// With `since > 0`: 500 at most, in order.
    #[schema(value_type = Vec<crate::openapi::events::Event>)]
    pub events: Vec<EventDto>,
    #[schema(required = true)]
    pub snapshot: Option<Snapshot>,
    pub cursor: i64,
    pub has_more: bool,
}

#[utoipa::path(
    get,
    path = "/sync",
    operation_id = "sync",
    tag = "Sync",
    summary = r#"Synchronize"#,
    description = r#"The core of the apps: a whole state, then the changes.

- `since=0`: `snapshot` set, `events` empty, keep `cursor`.
- `since=<cursor>`: the next events (500 at most), `snapshot` null. When `has_more`, call again at once with the new `cursor`.
- Always keep the returned `cursor`, even without events. Events follow the current membership: a conversation left sends nothing more (but my `member.removed`).
- 409 `sync_reset`: a cursor too old (90 days of history) or from elsewhere; drop everything and start again from `since=0`."#,
    params(SyncQuery),
    responses(
        (status = 200, description = r#"The state, or the changes."#, body = crate::sync::SyncResponse),
        (status = 400, description = r#"`bad_request`: `since` missing or negative."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 409, description = r#"`sync_reset`: start again from `since=0`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn sync(State(state): State<AppState>, auth: AuthUser, Query(q): Query<SyncQuery>) -> AppResult<Json<SyncResponse>> {
    if q.since < 0 {
        return Err(AppError::bad_request("since must be >= 0"));
    }
    let head: i64 = sqlx::query_scalar("SELECT COALESCE(max(id), 0) FROM events").fetch_one(&state.db).await?;

    if q.since == 0 {
        let snapshot = build_snapshot(&state, auth.user_id).await?;
        return Ok(Json(SyncResponse { events: vec![], snapshot: Some(snapshot), cursor: head, has_more: false }));
    }

    if q.since > head {
        return Err(AppError::new(ErrorCode::SyncReset, "cursor is ahead of the server, resync from 0"));
    }
    let floor: Option<i64> = sqlx::query_scalar("SELECT min(id) FROM events").fetch_one(&state.db).await?;
    if let Some(min_id) = floor {
        if q.since < min_id - 1 {
            return Err(AppError::new(ErrorCode::SyncReset, "cursor is older than the retention window, resync from 0"));
        }
    }

    // Bounded by `head` read above: an event committing after that read must not be
    // returned with a cursor below it, or the next sync would deliver it twice.
    let mut events = sqlx::query_as::<_, EventDto>(&format!(
        "SELECT {EVENT_COLUMNS} FROM events e
         WHERE e.id > $1 AND e.id <= $4 AND (
             (e.user_id IS NULL AND (
                 e.conversation_id IS NULL
                 OR e.conversation_id IN (SELECT conversation_id FROM members WHERE user_id = $2)
                 OR (e.type = 'member.removed' AND e.payload->>'user_id' = $2::text)
             ))
             OR e.user_id = $2
         )
         ORDER BY e.id
         LIMIT $3"
    ))
    .bind(q.since)
    .bind(auth.user_id)
    .bind(BATCH_SIZE + 1)
    .bind(head)
    .fetch_all(&state.db)
    .await?;

    let has_more = events.len() as i64 > BATCH_SIZE;
    if has_more {
        events.truncate(BATCH_SIZE as usize);
    }
    // When there is nothing new for this user, jump the cursor to head so the
    // client does not rescan the same range every time.
    let cursor = if has_more { events.last().map(|e| e.id).unwrap() } else { head.max(q.since) };
    Ok(Json(SyncResponse { events, snapshot: None, cursor, has_more }))
}

async fn build_snapshot(state: &AppState, user_id: Uuid) -> AppResult<Snapshot> {
    let mut conn = state.db.acquire().await?;
    let users = sqlx::query_as::<_, UserDto>(&format!("SELECT {USER_COLUMNS} FROM users ORDER BY lower(display_name)"))
        .fetch_all(&mut *conn).await?;
    let conv_ids: Vec<Uuid> = sqlx::query_scalar(
        "SELECT c.id FROM conversations c
         WHERE c.id IN (SELECT conversation_id FROM members WHERE user_id = $1)
         ORDER BY c.created_at",
    )
    .bind(user_id).fetch_all(&mut *conn).await?;
    let mut data = conversations_data(&mut conn, &conv_ids).await?;
    crate::polls::attach_my_votes(&state.db, user_id, &mut data.messages).await?;
    crate::bijoux::cards::attach_for_reader(&state.db, user_id, &mut data.messages).await?;
    Ok(Snapshot { users, data })
}

/// The per-conversation part of a snapshot: the conversations, their members, the last
/// `SNAPSHOT_MESSAGES_PER_CONVERSATION` messages of each and those messages' reactions.
/// Shared by the `since=0` snapshot and the `conversation.updated` event emitted when a
/// member joins an existing group.
pub async fn conversations_data(conn: &mut PgConnection, conv_ids: &[Uuid]) -> AppResult<ConversationsData> {
    let conversations = sqlx::query_as::<_, ConversationDto>(&format!(
        "SELECT {CONVERSATION_COLUMNS} FROM conversations WHERE id = ANY($1) ORDER BY created_at"
    ))
    .bind(conv_ids).fetch_all(&mut *conn).await?;
    let members = sqlx::query_as::<_, MemberDto>(&format!(
        "SELECT {MEMBER_COLUMNS} FROM members WHERE conversation_id = ANY($1) ORDER BY joined_at"
    ))
    .bind(conv_ids).fetch_all(&mut *conn).await?;
    let messages = sqlx::query_as::<_, MessageDto>(&format!(
        "SELECT {MESSAGE_COLUMNS} FROM (
             SELECT m.*, row_number() OVER (PARTITION BY conversation_id ORDER BY seq DESC) AS rn
             FROM messages m WHERE conversation_id = ANY($1)
         ) t WHERE rn <= $2 ORDER BY conversation_id, seq"
    ))
    .bind(conv_ids).bind(SNAPSHOT_MESSAGES_PER_CONVERSATION).fetch_all(&mut *conn).await?;
    let message_ids: Vec<Uuid> = messages.iter().map(|m| m.id).collect();
    let reactions = sqlx::query_as::<_, ReactionDto>(&format!(
        "SELECT {REACTION_COLUMNS} FROM reactions WHERE message_id = ANY($1) ORDER BY created_at"
    ))
    .bind(&message_ids).fetch_all(&mut *conn).await?;
    Ok(ConversationsData { conversations, members, messages, reactions })
}
