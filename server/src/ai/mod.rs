pub mod ask;
pub mod bridge;
pub mod catalog;
pub mod consent;
pub mod context;
pub mod fake;
pub mod mention;
pub mod memory;
pub mod personas;
pub mod service;
pub mod settings;
pub mod summary;
pub mod vault;

use std::time::Instant;

use async_trait::async_trait;
use serde::{Deserialize, Serialize};
use sqlx::PgPool;
use uuid::Uuid;

use self::{
    bridge::{Failure, FailureKind},
    catalog::Service,
};
use crate::error::{AppError, AppResult, ErrorCode};

#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum Role {
    System,
    User,
    Assistant,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct AiMessage {
    pub role: Role,
    pub content: String,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct AiRequest {
    pub system: String,
    pub messages: Vec<AiMessage>,
    pub max_tokens: u32,
    /// JSON schema the answer must follow (structured outputs); None for free text.
    pub format: Option<serde_json::Value>,
    /// The model may use the internet and run code, as far as its provider and the server's settings allow.
    pub tools: bool,
    /// The outside service (`Service::id`) that may read this request. `complete_logged` fills it from the
    /// conversation; None: only a self-hosted model may.
    pub consent: Option<String>,
    /// The conversations whose messages it holds: `AiService` reads their consent again when it leaves the queue.
    pub conversations: Vec<Uuid>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct AiResponse {
    pub content: String,
}

#[derive(Debug, Clone, PartialEq, thiserror::Error)]
pub enum AiError {
    #[error("ai provider unavailable")]
    Unavailable,
    #[error("ai provider timed out")]
    Timeout,
    /// Waited longer than `AI_QUEUE_TIMEOUT_SECS` for a free slot (too many requests at once).
    #[error("ai provider busy")]
    Busy,
    #[error("malformed ai response: {0}")]
    Malformed(String),
    /// The provider refused, or cannot answer.
    #[error("ai provider error: {0:?}")]
    Provider(FailureKind),
    /// The AI is an outside service, and nobody allowed it to read this conversation.
    #[error("outside ai service not allowed here")]
    NotAllowed,
    /// `AI_DAILY_REQUESTS` calls were made today.
    #[error("daily ai limit reached")]
    DailyLimit,
}

impl AiError {
    /// The error without its detail: what the memory code logs (a `Malformed` detail can echo the model's answer).
    pub fn kind(&self) -> &'static str {
        match self {
            AiError::Unavailable => "unavailable",
            AiError::Timeout => "timeout",
            AiError::Busy => "busy",
            AiError::Malformed(_) => "malformed",
            AiError::Provider(FailureKind::Quota) => "quota",
            AiError::Provider(FailureKind::Auth) => "auth",
            AiError::Provider(FailureKind::RateLimited) => "rate_limited",
            AiError::Provider(FailureKind::Overloaded) => "overloaded",
            AiError::Provider(FailureKind::Model) => "model",
            AiError::Provider(FailureKind::TooLong) => "too_long",
            AiError::Provider(FailureKind::Refused) => "refused",
            AiError::Provider(_) => "rejected",
            AiError::NotAllowed => "not_allowed",
            AiError::DailyLimit => "daily_limit",
        }
    }

    /// The same request would fail again: background work gives it up, or makes it smaller, rather than try later.
    pub fn is_final(&self) -> bool {
        matches!(
            self,
            AiError::Malformed(_) | AiError::NotAllowed
                | AiError::Provider(FailureKind::TooLong | FailureKind::Refused | FailureKind::Rejected)
        )
    }

    /// What the request holds is the cause, not the service nor its settings: a smaller one may pass.
    pub fn is_about_the_content(&self) -> bool {
        matches!(self, AiError::Provider(FailureKind::TooLong | FailureKind::Refused))
    }
}

impl From<Failure> for AiError {
    fn from(failure: Failure) -> Self {
        match failure.kind {
            FailureKind::Unreachable | FailureKind::Cancelled | FailureKind::NoRuntime | FailureKind::Crashed => AiError::Unavailable,
            FailureKind::Timeout => AiError::Timeout,
            FailureKind::Malformed => AiError::Malformed("unusable answer".into()),
            kind => AiError::Provider(kind),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum AiHealth {
    Ok,
    Down,
    Disabled,
}

impl AiHealth {
    pub fn as_str(&self) -> &'static str {
        match self {
            AiHealth::Ok => "ok",
            AiHealth::Down => "down",
            AiHealth::Disabled => "disabled",
        }
    }
}

#[async_trait]
pub trait AiProvider: Send + Sync {
    async fn complete(&self, req: AiRequest) -> Result<AiResponse, AiError>;
    /// Low priority (AI memory): never waits for a slot. `AiError::Busy` at once when every slot is taken or a
    /// request is already waiting, so mentions and summaries always go first.
    async fn complete_if_idle(&self, req: AiRequest) -> Result<AiResponse, AiError> {
        self.complete(req).await
    }
    fn model_name(&self) -> String;
    /// No AI on this server.
    fn is_off(&self) -> bool {
        false
    }
    /// The company that reads the requests; None: a model of the server's owner.
    fn service(&self) -> Option<Service> {
        None
    }
    async fn health(&self) -> AiHealth {
        AiHealth::Ok
    }
}

impl From<AiError> for AppError {
    fn from(e: AiError) -> Self {
        match e {
            AiError::Unavailable => AppError::new(ErrorCode::AiUnavailable, "the AI is offline"),
            AiError::Timeout => AppError::new(ErrorCode::AiTimeout, "the AI took too long"),
            AiError::Busy => AppError::new(ErrorCode::AiTimeout, "the AI is busy, try again later"),
            AiError::Malformed(m) => {
                tracing::warn!(error = %m, "malformed AI response");
                AppError::new(ErrorCode::AiUnavailable, "the AI returned an invalid response")
            }
            AiError::Provider(FailureKind::RateLimited) => AppError::new(ErrorCode::AiTimeout, "the AI provider limits the requests, try again later"),
            AiError::Provider(kind) => AppError::new(ErrorCode::AiUnavailable, format!("the AI provider failed: {kind:?}")),
            AiError::NotAllowed => AppError::new(ErrorCode::AiCloudDisabled, "the AI is an outside service, not allowed in this conversation"),
            AiError::DailyLimit => AppError::new(ErrorCode::AiUnavailable, "the daily AI limit is reached"),
        }
    }
}

/// How a call waits for the tower: mentions and summaries queue (`AI_QUEUE_TIMEOUT_SECS`); memory work gives up
/// at once when the tower is busy, and the next trigger tries again.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Priority {
    Normal,
    Background,
}

/// Longest a `Background` call may hold the tower, under the mention queue timeout (60 s by default): a mention that
/// arrives just after a memory call took the slot still gets it. A block that times out fails and the next one is
/// smaller (`job`).
pub const BACKGROUND_TIMEOUT: std::time::Duration = std::time::Duration::from_secs(45);

/// Runs one AI call and records it in `ai_requests` (pending → done | failed). `user_id` is the
/// person who asked; `bot_user_id` the persona that answers a mention (None for a summary).
/// The log keeps when, who, what kind, how long and how it ended, never what was sent or answered: a prompt holds
/// people's messages, which must not outlive their deletion (#301). Rows go after `REQUEST_RETENTION_DAYS`.
#[allow(clippy::too_many_arguments)]
pub async fn complete_logged(
    db: &PgPool,
    provider: &dyn AiProvider,
    user_id: Uuid,
    bot_user_id: Option<Uuid>,
    conversation_id: Uuid,
    kind: &str,
    from_seq: i64,
    to_seq: i64,
    req: AiRequest,
) -> AppResult<Result<String, AiError>> {
    complete_logged_as(db, provider, user_id, bot_user_id, conversation_id, kind, from_seq, to_seq, req, Priority::Normal).await
}

/// `complete_logged` with a priority: `Background` goes through `complete_if_idle`.
#[allow(clippy::too_many_arguments)]
pub async fn complete_logged_as(
    db: &PgPool,
    provider: &dyn AiProvider,
    user_id: Uuid,
    bot_user_id: Option<Uuid>,
    conversation_id: Uuid,
    kind: &str,
    from_seq: i64,
    to_seq: i64,
    req: AiRequest,
    priority: Priority,
) -> AppResult<Result<String, AiError>> {
    complete_logged_with(db, provider, user_id, bot_user_id, conversation_id, kind, from_seq, to_seq, req, priority).await
}

/// Calls nobody asked for: the Bijou detection (« Qui est chaud ? ») reads a conversation, direct ones included, on
/// its own. A `Busy` try leaves no row at all.
fn unasked(kind: &str) -> bool {
    kind == crate::bijoux::suggestions::DETECT_KIND
}

/// `complete_logged_as` for a call in no conversation as well (`ask`).
#[allow(clippy::too_many_arguments)]
pub async fn complete_logged_with(
    db: &PgPool,
    provider: &dyn AiProvider,
    user_id: Uuid,
    bot_user_id: Option<Uuid>,
    conversation_id: impl Into<Option<Uuid>>,
    kind: &str,
    from_seq: i64,
    to_seq: i64,
    mut req: AiRequest,
    priority: Priority,
) -> AppResult<Result<String, AiError>> {
    let id = Uuid::new_v4();
    // None: a question asked in the whole history (`ask`), in no conversation.
    let conversation_id: Option<Uuid> = conversation_id.into();
    if let (None, Some(conversation)) = (&req.consent, conversation_id) {
        req.consent = consent::of(db, provider, conversation).await?;
        req.conversations = vec![conversation];
    }
    if let Err(refused) = service::check_consent(provider.service().as_ref(), &req) {
        // Nothing is sent, so nothing is logged.
        return Ok(Err(refused));
    }
    sqlx::query(
        "INSERT INTO ai_requests (id, user_id, conversation_id, kind, from_seq, to_seq, model, prompt, status, bot_user_id)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, 'pending', $9)",
    )
    .bind(id).bind(user_id).bind(conversation_id).bind(kind).bind(from_seq).bind(to_seq)
    .bind(provider.model_name()).bind("").bind(bot_user_id)
    .execute(db).await?;

    let started = Instant::now();
    let result = match priority {
        Priority::Normal => provider.complete(req).await,
        Priority::Background => provider.complete_if_idle(req).await,
    }
    .map(|r| r.content);
    // An unasked call turned away by a busy tower is tried again a minute later: no trace of each try.
    if unasked(kind) && matches!(result, Err(AiError::Busy)) {
        sqlx::query("DELETE FROM ai_requests WHERE id = $1").bind(id).execute(db).await?;
        return Ok(result);
    }
    let duration_ms = started.elapsed().as_millis() as i32;
    let (status, error) = match &result {
        Ok(_) => ("done", None),
        // Error strings are short and carry no message text.
        Err(AiError::Malformed(_)) => ("failed", Some("malformed ai response".to_string())),
        Err(e) => ("failed", Some(e.to_string())),
    };
    sqlx::query("UPDATE ai_requests SET status = $2, error = $3, duration_ms = $4 WHERE id = $1")
        .bind(id).bind(status).bind(error).bind(duration_ms)
        .execute(db).await?;
    Ok(result)
}

/// How long a row of `ai_requests` stays: enough to look into a run of failures, not to keep a history.
pub const REQUEST_RETENTION_DAYS: i64 = 30;

/// Deletes the `ai_requests` rows older than `days` (daily retention); returns how many went.
pub async fn purge_old_requests(db: &PgPool, days: i64) -> AppResult<u64> {
    let done = sqlx::query("DELETE FROM ai_requests WHERE created_at < now() - make_interval(days => $1::int)")
        .bind(days as i32)
        .execute(db)
        .await?;
    Ok(done.rows_affected())
}

/// The author as the AI reads them: `Le Baron (@Rob)` with a nickname in this group (#261), else the real name.
const NICKNAMED_AUTHOR: &str = "CASE WHEN mb.nickname IS NULL THEN u.display_name \
     ELSE mb.nickname || ' (@' || u.display_name || ')' END AS author_name";
/// Columns of `context::ContextMessage` after the author, over `CONTEXT_FROM`.
const CONTEXT_COLUMNS: &str = "m.kind, m.body, m.created_at, \
     (m.deleted_at IS NOT NULL) AS deleted, md.duration_ms AS voice_duration_ms, \
     CASE WHEN vt.status = 'done' THEN vt.transcript END AS voice_transcript, md.file_name, \
     COALESCE(md.animated, false) AS animated, poll_summary(m.kind, m.id) AS poll, message_bijou(m.kind, m.id) AS bijou";
const CONTEXT_FROM: &str = "FROM messages m JOIN users u ON u.id = m.author_id \
     LEFT JOIN members mb ON mb.conversation_id = m.conversation_id AND mb.user_id = m.author_id \
     LEFT JOIN media md ON md.id = m.media_id AND m.kind IN ('voice', 'file', 'image', 'video') \
     LEFT JOIN voice_transcripts vt ON vt.message_id = m.id";

/// Most recent `limit` messages of a conversation matching `seq_filter` (a SQL condition
/// on `m.seq` using `$2`), returned oldest first.
async fn load_recent(db: &PgPool, conversation_id: Uuid, seq_filter: &str, bound: i64, limit: i64) -> AppResult<Vec<context::ContextMessage>> {
    let mut rows = sqlx::query_as::<_, context::ContextMessage>(&format!(
        "SELECT m.seq, m.author_id, {NICKNAMED_AUTHOR}, {CONTEXT_COLUMNS} {CONTEXT_FROM} \
         WHERE m.conversation_id = $1 AND {seq_filter} ORDER BY m.seq DESC LIMIT $3"
    ))
    .bind(conversation_id).bind(bound).bind(limit)
    .fetch_all(db).await?;
    rows.reverse();
    Ok(rows)
}

/// The first `limit` messages with `after_seq < seq <= up_to_seq`, oldest first (memory updates). Authors by
/// their real name: the memory knows the members by it.
pub async fn load_range(db: &PgPool, conversation_id: Uuid, after_seq: i64, up_to_seq: i64, limit: i64) -> AppResult<Vec<context::ContextMessage>> {
    Ok(sqlx::query_as::<_, context::ContextMessage>(&format!(
        "SELECT m.seq, m.author_id, u.display_name AS author_name, {CONTEXT_COLUMNS} {CONTEXT_FROM} \
         WHERE m.conversation_id = $1 AND m.seq > $2 AND m.seq <= $3 ORDER BY m.seq LIMIT $4"
    ))
    .bind(conversation_id).bind(after_seq).bind(up_to_seq).bind(limit)
    .fetch_all(db).await?)
}

/// The messages with `from_seq <= seq <= to_seq`, oldest first, authors as `@ia` reads them (nickname, #261).
pub async fn load_window(db: &PgPool, conversation_id: Uuid, from_seq: i64, to_seq: i64) -> AppResult<Vec<context::ContextMessage>> {
    Ok(sqlx::query_as::<_, context::ContextMessage>(&format!(
        "SELECT m.seq, m.author_id, {NICKNAMED_AUTHOR}, {CONTEXT_COLUMNS} {CONTEXT_FROM} \
         WHERE m.conversation_id = $1 AND m.seq BETWEEN $2 AND $3 ORDER BY m.seq"
    ))
    .bind(conversation_id).bind(from_seq).bind(to_seq)
    .fetch_all(db).await?)
}

/// The last `limit` messages with `seq <= up_to_seq`.
pub async fn load_up_to(db: &PgPool, conversation_id: Uuid, up_to_seq: i64, limit: i64) -> AppResult<Vec<context::ContextMessage>> {
    load_recent(db, conversation_id, "m.seq <= $2", up_to_seq, limit).await
}

/// The last `limit` messages with `seq > after_seq`.
pub async fn load_after(db: &PgPool, conversation_id: Uuid, after_seq: i64, limit: i64) -> AppResult<Vec<context::ContextMessage>> {
    load_recent(db, conversation_id, "m.seq > $2", after_seq, limit).await
}
