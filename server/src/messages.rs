use axum::{
    extract::{Path, Query, State},
    http::StatusCode,
    Json,
};
use serde::{Deserialize, Serialize};
use serde_json::json;
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    authz,
    db::is_unique_violation,
    dto::{MemberDto, MessageDto, ReactionDto, MEMBER_COLUMNS, MESSAGE_COLUMNS, REACTION_COLUMNS},
    error::{AppError, AppResult, ErrorCode},
    events::{self, EventType},
    state::AppState,
};

pub const MAX_BODY_CHARS: usize = 4000;
pub const MAX_CLIENT_ID_CHARS: usize = 64;
/// Unicode scalars in a reaction. 16 covers every emoji in common use (the longest, a kiss with two
/// skin tones, has 10); the app only sends single emoji, the server only bounds the string.
pub const MAX_EMOJI_CHARS: usize = 16;

#[derive(Debug, Clone)]
pub struct NewMessage {
    pub conversation_id: Uuid,
    pub author_id: Uuid,
    pub kind: String,
    pub body: String,
    pub media_id: Option<Uuid>,
    pub reply_to_id: Option<Uuid>,
    pub client_id: Option<String>,
    /// Sent by the author's AI agent (MCP).
    pub via_agent: bool,
    /// A `poll` message's poll, stored in the same transaction.
    pub poll: Option<crate::polls::ValidPoll>,
    /// A `bijou` message's card, stored in the same transaction.
    pub bijou_card: Option<crate::bijoux::cards::CardRef>,
    /// `/traduire` (#translate): the mark and original shown under the bubble.
    pub translation: Option<crate::commands::translate::TranslationDto>,
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct SendMessageReq {
    /// Idempotency key, 1 to 64 characters, unique for the author: a UUID per message, reused to retry.
    pub client_id: String,
    /// `text`, `image`, `voice`, `file` or `poll`.
    pub kind: String,
    #[serde(default)]
    pub body: Option<String>,
    #[serde(default)]
    pub media_id: Option<Uuid>,
    #[serde(default)]
    pub reply_to_id: Option<Uuid>,
    /// Set by the MCP tool only: the apps cannot claim it.
    #[serde(skip)]
    pub via_agent: bool,
    /// `kind: "poll"` only.
    #[serde(default)]
    pub poll: Option<crate::polls::NewPollReq>,
    /// The app's language (`fr`, `en-US`): the target of `/traduire` in reply without a language.
    #[serde(default)]
    pub locale: Option<String>,
}

pub fn validate_body(body: Option<&str>, required: bool) -> AppResult<String> {
    let trimmed = body.map(str::trim).unwrap_or("");
    if trimmed.is_empty() {
        if required {
            return Err(AppError::bad_request("body is empty"));
        }
        return Ok(String::new());
    }
    if trimmed.chars().count() > MAX_BODY_CHARS {
        return Err(AppError::bad_request(format!("body exceeds {MAX_BODY_CHARS} characters")));
    }
    Ok(trimmed.to_string())
}

pub async fn load_message(db: &sqlx::PgPool, id: Uuid) -> AppResult<MessageDto> {
    sqlx::query_as::<_, MessageDto>(&format!("SELECT {MESSAGE_COLUMNS} FROM messages WHERE id = $1"))
        .bind(id)
        .fetch_optional(db)
        .await?
        .ok_or_else(|| AppError::not_found("message not found"))
}

pub(crate) async fn find_by_client_id(db: &sqlx::PgPool, author_id: Uuid, client_id: &str) -> AppResult<Option<MessageDto>> {
    Ok(sqlx::query_as::<_, MessageDto>(&format!(
        "SELECT {MESSAGE_COLUMNS} FROM messages WHERE author_id = $1 AND client_id = $2"
    ))
    .bind(author_id)
    .bind(client_id)
    .fetch_optional(db)
    .await?)
}

/// Core write path for text, image, voice, file and bot messages. Assumes the author is allowed to post.
///
/// Returns `(message, created)`: `created` is true only when THIS call inserted the row.
/// When a concurrent call with the same (author, client_id) won the race, the winner's
/// message is returned with `created = false`. Callers must trigger side effects
/// (AI mention, etc.) only when `created` is true.
pub async fn post_message(state: &AppState, msg: NewMessage) -> AppResult<(MessageDto, bool)> {
    post_message_with(state, msg, &[]).await
}

/// `post_message`, with no push to `no_push_to` (the author of a command bije_app answers).
pub async fn post_message_with(state: &AppState, msg: NewMessage, no_push_to: &[Uuid]) -> AppResult<(MessageDto, bool)> {
    let mut tx = events::begin(&state.db).await?;
    // A retry that overlapped the first send: the winner has committed by now (we hold the lock), and its
    // media is already used, so answer with it before the voice check would refuse it.
    if let Some(client_id) = msg.client_id.as_deref() {
        let existing = sqlx::query_as::<_, MessageDto>(&format!(
            "SELECT {MESSAGE_COLUMNS} FROM messages WHERE author_id = $1 AND client_id = $2"
        ))
        .bind(msg.author_id)
        .bind(client_id)
        .fetch_optional(&mut *tx)
        .await?;
        if let Some(existing) = existing {
            tx.rollback().await?;
            return Ok((existing, false));
        }
    }
    if let Some(media_id) = msg.media_id {
        match msg.kind.as_str() {
            "voice" => authz::require_unused_own_voice(&mut tx, media_id, msg.author_id).await?,
            "file" => authz::require_own_file(&mut tx, media_id, msg.author_id).await?,
            "video" => authz::require_own_video(&mut tx, media_id, msg.author_id).await?,
            _ => authz::require_own_media(&mut tx, media_id, msg.author_id).await?,
        }
    }
    // Row lock on the conversation makes seq gapless under concurrency.
    let seq: i64 = sqlx::query_scalar("UPDATE conversations SET last_seq = last_seq + 1 WHERE id = $1 RETURNING last_seq")
        .bind(msg.conversation_id)
        .fetch_optional(&mut *tx)
        .await?
        .ok_or_else(|| AppError::not_found("conversation not found"))?;
    let inserted = sqlx::query_as::<_, MessageDto>(&format!(
        "INSERT INTO messages (id, conversation_id, seq, author_id, kind, body, media_id, reply_to_id, client_id, via_agent, translation)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
         RETURNING {MESSAGE_COLUMNS}"
    ))
    .bind(Uuid::new_v4())
    .bind(msg.conversation_id)
    .bind(seq)
    .bind(msg.author_id)
    .bind(&msg.kind)
    .bind(&msg.body)
    .bind(msg.media_id)
    .bind(msg.reply_to_id)
    .bind(&msg.client_id)
    .bind(msg.via_agent)
    .bind(msg.translation.as_ref().map(sqlx::types::Json))
    .fetch_one(&mut *tx)
    .await;
    let message = match inserted {
        Ok(m) => m,
        Err(e) if is_unique_violation(&e) => {
            // Concurrent duplicate of the same client_id: roll back and return the winner.
            tx.rollback().await?;
            let client_id = msg.client_id.as_deref().unwrap_or_default();
            let existing = find_by_client_id(&state.db, msg.author_id, client_id)
                .await?
                .ok_or_else(|| AppError::internal("duplicate client_id but no existing message"))?;
            return Ok((existing, false));
        }
        Err(e) => return Err(e.into()),
    };
    if let Some(poll) = &msg.poll {
        crate::polls::insert(&mut tx, message.id, poll).await?;
    }
    if let Some(card) = &msg.bijou_card {
        crate::bijoux::cards::insert(&mut tx, message.id, card).await?;
    }
    let message = if message.kind == "poll" || message.kind == "bijou" {
        // Read back: the RETURNING above ran before the poll (or card) rows existed.
        sqlx::query_as::<_, MessageDto>(&format!("SELECT {MESSAGE_COLUMNS} FROM messages WHERE id = $1"))
            .bind(message.id)
            .fetch_one(&mut *tx)
            .await?
    } else if message.kind == "voice" {
        let status = if state.transcriber.enabled() { "pending" } else { "failed" };
        sqlx::query("INSERT INTO voice_transcripts (message_id, status) VALUES ($1, $2)")
            .bind(message.id)
            .bind(status)
            .execute(&mut *tx)
            .await?;
        // Read back: the RETURNING above ran before the transcript row existed.
        sqlx::query_as::<_, MessageDto>(&format!("SELECT {MESSAGE_COLUMNS} FROM messages WHERE id = $1"))
            .bind(message.id)
            .fetch_one(&mut *tx)
            .await?
    } else {
        message
    };
    events::emit(&mut tx, Some(msg.conversation_id), EventType::MessageNew, &json!({ "message": message })).await?;
    // The author has read their own message.
    advance_read(&mut tx, msg.conversation_id, msg.author_id, seq).await?;
    tx.commit().await?;
    events::poke_conversation(state, msg.conversation_id).await;
    // A Bijou card is not pushed to the people its invitation just notified.
    let mut already_notified = msg.bijou_card.as_ref().map(|c| c.already_notified.clone()).unwrap_or_default();
    already_notified.extend_from_slice(no_push_to);
    crate::push::fanout::spawn_new_message(state.clone(), message.clone(), already_notified);
    crate::link_preview::maybe_spawn(state, &message);
    crate::ai::memory::after_message(state, message.conversation_id);
    // A reader's translation of another's « oui » is not their own yes.
    if !crate::commands::translate::is_quoted(&message) {
        crate::bijoux::suggestions::after_message(state, &message);
    }
    Ok((message, true))
}

/// Moves the member's read position up to `seq` and emits `read.updated`, only when the stored value
/// really changed (the condition also makes it race-safe). With `only_if_caught_up`, only when the
/// member had read everything before `seq`: a line they caused is read, older unread stays unread.
async fn move_read(conn: &mut events::EventTx, conversation_id: Uuid, user_id: Uuid, seq: i64, only_if_caught_up: bool) -> AppResult<bool> {
    let sql = if only_if_caught_up {
        "UPDATE members SET last_read_seq = $3 WHERE conversation_id = $1 AND user_id = $2 AND last_read_seq = $3 - 1"
    } else {
        "UPDATE members SET last_read_seq = $3 WHERE conversation_id = $1 AND user_id = $2 AND last_read_seq < $3"
    };
    let res = sqlx::query(sql).bind(conversation_id).bind(user_id).bind(seq).execute(&mut **conn).await?;
    if res.rows_affected() == 0 {
        return Ok(false);
    }
    events::emit(conn, Some(conversation_id), EventType::ReadUpdated,
        &json!({ "conversation_id": conversation_id, "user_id": user_id, "seq": seq })).await?;
    Ok(true)
}

/// Moves the member's read position up to `seq`. Returns whether it changed.
async fn advance_read(conn: &mut events::EventTx, conversation_id: Uuid, user_id: Uuid, seq: i64) -> AppResult<bool> {
    move_read(conn, conversation_id, user_id, seq, false).await
}

/// Marks `seq` read only for a member who had read up to `seq - 1`.
pub(crate) async fn advance_read_if_caught_up(conn: &mut events::EventTx, conversation_id: Uuid, user_id: Uuid, seq: i64) -> AppResult<bool> {
    move_read(conn, conversation_id, user_id, seq, true).await
}

/// Marks `seq` read for every member who had read up to `seq - 1` (one `read.updated` each): a line nobody needs to
/// see as new, such as « X a rejoint », adds no badge to a conversation that was read.
pub(crate) async fn advance_read_for_caught_up_members(conn: &mut events::EventTx, conversation_id: Uuid, seq: i64) -> AppResult<()> {
    let users: Vec<Uuid> = sqlx::query_scalar(
        "UPDATE members SET last_read_seq = $2 WHERE conversation_id = $1 AND last_read_seq = $2 - 1 RETURNING user_id",
    )
    .bind(conversation_id)
    .bind(seq)
    .fetch_all(&mut **conn)
    .await?;
    for user_id in users {
        events::emit(conn, Some(conversation_id), EventType::ReadUpdated,
            &json!({ "conversation_id": conversation_id, "user_id": user_id, "seq": seq })).await?;
    }
    Ok(())
}

/// Body of the line posted when someone joins a group (plain text: older apps draw it as a bubble).
pub fn joined_body(display_name: &str) -> String {
    format!("{display_name} a rejoint la conversation")
}

/// Body of the line posted when a retired AI persona leaves a group.
pub fn left_body(display_name: &str) -> String {
    format!("{display_name} a quitté la conversation")
}

/// Body of the line posted when an admin gives or takes the admin role (`actor == target`: they gave it up).
pub fn role_body(actor: &str, target: &str, admin: bool, itself: bool) -> String {
    match (admin, itself) {
        (true, _) => format!("{actor} a nommé {target} admin"),
        (false, false) => format!("{actor} a retiré le rôle d'admin à {target}"),
        (false, true) => format!("{actor} n'est plus admin"),
    }
}

/// Body of the line posted when a member sets or removes their nickname in a group (#261). The real name: the
/// line is frozen.
pub fn nickname_body(display_name: &str, nickname: Option<&str>) -> String {
    match nickname {
        Some(nickname) => format!("{display_name} s'appelle maintenant « {nickname} » ici"),
        None => format!("{display_name} a retiré son surnom"),
    }
}

/// Body of the line posted when the owner hands the group over.
pub fn owner_transferred_body(actor: &str, target: &str) -> String {
    format!("{actor} a transmis la propriété du groupe à {target}")
}

/// Body of the line posted when the owner deleted their account and the group passed to someone else.
pub fn owner_succession_body(target: &str) -> String {
    format!("{target} est maintenant propriétaire du groupe")
}

/// The two texts an admin sets on a group (`PATCH /conversations/{id}`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GroupText {
    Description,
    AiInstructions,
}

impl GroupText {
    pub fn column(self) -> &'static str {
        match self {
            GroupText::Description => "description",
            GroupText::AiInstructions => "ai_instructions",
        }
    }
}

/// Body of the line posted when an admin changes or clears a group text.
pub fn group_text_body(display_name: &str, field: GroupText, cleared: bool) -> String {
    let verb = if cleared { "a supprimé" } else { "a modifié" };
    match field {
        GroupText::Description => format!("{display_name} {verb} la description du groupe"),
        GroupText::AiInstructions => format!("{display_name} {verb} les consignes de l'IA"),
    }
}

/// Body of the line posted when an admin makes a group public or private.
pub fn visibility_body(display_name: &str, public: bool) -> String {
    let visibility = if public { "public" } else { "privé" };
    format!("{display_name} a rendu le groupe {visibility}")
}

/// Body of the line posted when an admin switches the group's AI memory on or off.
pub fn memory_switch_body(display_name: &str, on: bool) -> String {
    if on {
        format!("{display_name} a activé la mémoire de l'IA")
    } else {
        format!("{display_name} a désactivé la mémoire de l'IA (elle a tout oublié)")
    }
}

/// Body of the line posted when external AI agents become blocked or allowed in a conversation.
pub fn agents_blocked_body(display_name: &str, blocked: bool) -> String {
    let verb = if blocked { "a bloqué" } else { "a autorisé" };
    format!("{display_name} {verb} les agents IA externes")
}

/// Body of the line posted when a group lets an outside AI service read it (`service`), or no longer does (None).
pub fn ai_cloud_body(display_name: &str, service: Option<&str>) -> String {
    match service {
        Some(service) => format!("{display_name} a autorisé l'IA à lire ce groupe avec {service}, un service extérieur"),
        None => format!("{display_name} n'autorise plus l'IA à lire ce groupe avec un service extérieur"),
    }
}

/// Appends a `system` message inside the caller's transaction (from `events::begin`): next seq,
/// insert, `message.new`. No push, no AI, no read change: callers decide.
pub async fn insert_system_message(conn: &mut events::EventTx, conversation_id: Uuid, author_id: Uuid, body: &str) -> AppResult<MessageDto> {
    let seq: i64 = sqlx::query_scalar("UPDATE conversations SET last_seq = last_seq + 1 WHERE id = $1 RETURNING last_seq")
        .bind(conversation_id)
        .fetch_one(&mut **conn)
        .await?;
    let message = sqlx::query_as::<_, MessageDto>(&format!(
        "INSERT INTO messages (id, conversation_id, seq, author_id, kind, body)
         VALUES ($1, $2, $3, $4, 'system', $5)
         RETURNING {MESSAGE_COLUMNS}"
    ))
    .bind(Uuid::new_v4())
    .bind(conversation_id)
    .bind(seq)
    .bind(author_id)
    .bind(body)
    .fetch_one(&mut **conn)
    .await?;
    events::emit(conn, Some(conversation_id), EventType::MessageNew, &json!({ "message": message })).await?;
    Ok(message)
}

/// Validates the request, applies idempotence on (author, client_id), then posts.
pub async fn send_message(state: &AppState, author_id: Uuid, conversation_id: Uuid, req: SendMessageReq) -> AppResult<(MessageDto, bool)> {
    let client_id = req.client_id.trim();
    if client_id.is_empty() || client_id.chars().count() > MAX_CLIENT_ID_CHARS {
        return Err(AppError::bad_request("client_id must be 1 to 64 characters"));
    }
    if let Some(m) = find_by_client_id(&state.db, author_id, client_id).await? {
        // A retry of a command whose effect was lost (the reminder, bije_app's answer): done now.
        if req.kind == "text" && !req.via_agent {
            if let Some(updated) = crate::commands::resume(state, author_id, &m, req.body.as_deref().unwrap_or("")).await? {
                return Ok((updated, false));
            }
        }
        return Ok((m, false));
    }
    crate::moderation::require_not_blocked_in(&state.db, conversation_id, author_id).await?;

    let mut poll = None;
    let (kind, body, media_id) = match req.kind.as_str() {
        "text" => ("text", validate_body(req.body.as_deref(), true)?, None),
        "image" => {
            let media_id = req.media_id.ok_or_else(|| AppError::bad_request("media_id is required for image messages"))?;
            ("image", validate_body(req.body.as_deref(), false)?, Some(media_id))
        }
        "voice" => {
            let media_id = req.media_id.ok_or_else(|| AppError::bad_request("media_id is required for voice messages"))?;
            if req.body.as_deref().is_some_and(|b| !b.trim().is_empty()) {
                return Err(AppError::bad_request("a voice message has no body"));
            }
            ("voice", String::new(), Some(media_id))
        }
        "file" => {
            let media_id = req.media_id.ok_or_else(|| AppError::bad_request("media_id is required for file messages"))?;
            ("file", validate_body(req.body.as_deref(), false)?, Some(media_id))
        }
        "video" => {
            let media_id = req.media_id.ok_or_else(|| AppError::bad_request("media_id is required for video messages"))?;
            ("video", validate_body(req.body.as_deref(), false)?, Some(media_id))
        }
        "poll" => {
            let req_poll = req.poll.as_ref().ok_or_else(|| AppError::bad_request("poll is required for poll messages"))?;
            let valid = crate::polls::check(req_poll, time::OffsetDateTime::now_utc())?;
            let body = crate::polls::fallback_body(&valid.question, &valid.options);
            poll = Some(valid);
            ("poll", body, None)
        }
        _ => return Err(AppError::bad_request("kind must be text, image, voice, file, video or poll")),
    };
    if let Some(reply_to) = req.reply_to_id {
        let parent: Option<(Uuid,)> = sqlx::query_as("SELECT id FROM messages WHERE id = $1 AND conversation_id = $2")
            .bind(reply_to).bind(conversation_id).fetch_optional(&state.db).await?;
        if parent.is_none() {
            return Err(AppError::bad_request("reply_to_id must be a message of this conversation"));
        }
    }
    // Slash commands (#267): a human's text only, never an agent's.
    if kind == "text" && !req.via_agent {
        if let Some((message, created)) = crate::commands::run(state, author_id, conversation_id, req.body.as_deref().unwrap_or(""), &req).await? {
            return Ok((message, created));
        }
    }
    // `//qui` writes « /qui » as text (#319).
    let body = if kind == "text" && !req.via_agent { crate::commands::unescape(&body) } else { body };
    post_message(state, NewMessage {
        conversation_id,
        author_id,
        kind: kind.to_string(),
        body,
        media_id,
        reply_to_id: req.reply_to_id,
        client_id: Some(client_id.to_string()),
        via_agent: req.via_agent,
        poll,
        bijou_card: None,
        translation: None,
    }).await
}

/// A human's send, by the apps (`POST …/messages`) or by their AI agent (MCP): `send_message`, then the
/// AI mention trigger. Assumes the author is a member.
pub async fn send_and_trigger(state: &AppState, author_id: Uuid, conversation_id: Uuid, req: SendMessageReq) -> AppResult<(MessageDto, bool)> {
    let (message, created) = send_message(state, author_id, conversation_id, req).await?;
    // `/qui` alone answers with bije_app's message, which never calls the AI.
    // A reader's translation of the quoted message carries another's words: replying to a persona or quoting « @ia »
    // through it calls no one.
    if created && message.author_id == author_id && !crate::commands::translate::is_quoted(&message) {
        // Only a human's send triggers the AI, so a persona reply containing "@ia" never loops.
        crate::ai::mention::maybe_spawn(state, &message);
    }
    Ok((message, created))
}

#[utoipa::path(
    post,
    path = "/conversations/{id}/messages",
    operation_id = "sendMessage",
    tag = "Messages",
    summary = r#"Send a message"#,
    description = r#"The message is stored, pushed to the members and notified to offline devices. Sending the same `client_id` again returns the original message with a 200 and does nothing else.

- `@ia` (or the handle of another AI of the group) makes the AI answer in the conversation, a little later.
- A server command (`/qui`, `/rappelatous`, `/traduire`, `/reecrire`; list: `GET /commands`) at the start of the text or after whitespace runs (« salut /qui » draws someone); reminders and translations only at the very start; `//qui` escapes it. `/rappelperso` is refused here (400): it goes to `POST /conversations/{id}/reminders`.
- A text message's link gets its card later, through `message.updated`."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"This `client_id` was used already: the original message."#, body = crate::dto::MessageDto),
        (status = 201, description = r#"Sent."#, body = crate::dto::MessageDto),
        (status = 400, description = r#"`bad_request`: empty or too long body, missing media or of another kind, a quote from another conversation, an invalid poll, a malformed command, too many pending reminders."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation); `blocked`: a direct conversation where one of us blocked the other."#, body = crate::error::ErrorBody),
        (status = 503, description = r#"`ai_unavailable`: translation impossible, nothing stored."#, body = crate::error::ErrorBody),
        (status = 504, description = r#"`ai_timeout`: translation too slow, nothing stored."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn send(State(state): State<AppState>, auth: AuthUser, Path(conversation_id): Path<Uuid>, Json(req): Json<SendMessageReq>) -> AppResult<(StatusCode, Json<MessageDto>)> {
    authz::require_member(&state.db, conversation_id, auth.user_id).await?;
    let (message, created) = send_and_trigger(&state, auth.user_id, conversation_id, req).await?;
    let status = if created { StatusCode::CREATED } else { StatusCode::OK };
    let mut out = [message];
    crate::polls::attach_my_votes(&state.db, auth.user_id, &mut out).await?;
    crate::bijoux::cards::attach_for_reader(&state.db, auth.user_id, &mut out).await?;
    let [message] = out;
    Ok((status, Json(message)))
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct EditMessageReq {
    pub body: String,
}

/// Runs `update_sql` (message id as $1, optional new body as $2, RETURNING the message
/// columns), emits `message.updated`, commits and pokes.
async fn update_and_emit(state: &AppState, update_sql: &str, id: Uuid, body: Option<&str>) -> AppResult<MessageDto> {
    let mut tx = events::begin(&state.db).await?;
    let mut q = sqlx::query_as::<_, MessageDto>(update_sql).bind(id);
    if let Some(body) = body {
        q = q.bind(body.to_string());
    }
    let message = q.fetch_one(&mut *tx).await?;
    events::emit(&mut tx, Some(message.conversation_id), EventType::MessageUpdated, &json!({ "message": message })).await?;
    tx.commit().await?;
    events::poke_conversation(state, message.conversation_id).await;
    Ok(message)
}

#[utoipa::path(
    patch,
    path = "/messages/{id}",
    operation_id = "editMessage",
    tag = "Messages",
    summary = r#"Edit a message"#,
    description = r#"The author only, with no time limit. Sets `edited_at`."#,
    params(
        ("id", description = r#"Id of the message."#),
    ),
    responses(
        (status = 200, description = r#"The message."#, body = crate::dto::MessageDto),
        (status = 400, description = r#"`not_editable`: a voice message, a poll, a Bijou card; `bad_request`: a deleted or `system` message, an empty or too long text."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `not_author`; `blocked`: a direct conversation where one of us blocked the other."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn edit(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Json(req): Json<EditMessageReq>) -> AppResult<Json<MessageDto>> {
    let current = load_message(&state.db, id).await?;
    authz::require_member(&state.db, current.conversation_id, auth.user_id).await?;
    authz::check_author(current.author_id, auth.user_id)?;
    crate::moderation::require_not_blocked_in(&state.db, current.conversation_id, auth.user_id).await?;
    if current.deleted_at.is_some() {
        return Err(AppError::bad_request("message is deleted"));
    }
    if current.kind == "voice" {
        return Err(AppError::new(ErrorCode::NotEditable, "voice messages cannot be edited"));
    }
    if current.kind == "poll" {
        return Err(AppError::new(ErrorCode::NotEditable, "polls cannot be edited"));
    }
    if current.kind == "bijou" {
        return Err(AppError::new(ErrorCode::NotEditable, "bijou cards cannot be edited"));
    }
    if !matches!(current.kind.as_str(), "text" | "image" | "file" | "video") {
        return Err(AppError::bad_request("this message cannot be edited"));
    }
    let body = validate_body(Some(&req.body), current.kind == "text")?;
    let sql = format!("WITH forget AS (DELETE FROM message_translations WHERE message_id = $1) UPDATE messages SET body = $2, edited_at = now(), translation = NULL WHERE id = $1 RETURNING {MESSAGE_COLUMNS}");
    let message = update_and_emit(&state, &sql, id, Some(&body)).await?;
    crate::link_preview::maybe_spawn(&state, &message);
    Ok(Json(message))
}

#[utoipa::path(
    delete,
    path = "/messages/{id}",
    operation_id = "deleteMessage",
    tag = "Messages",
    summary = r#"Delete a message"#,
    description = r#"The author only, with no time limit. The message stays, emptied (`deleted_at`, `body: ""`, no media): show it as deleted. Already deleted: 200, nothing changes."#,
    params(
        ("id", description = r#"Id of the message."#),
    ),
    responses(
        (status = 200, description = r#"The deleted message."#, body = crate::dto::MessageDto),
        (status = 400, description = r#"`bad_request`: a `system` message."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `not_author`."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn delete(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<Json<MessageDto>> {
    let current = load_message(&state.db, id).await?;
    authz::require_member(&state.db, current.conversation_id, auth.user_id).await?;
    if current.kind == "system" {
        return Err(AppError::bad_request("system messages cannot be deleted"));
    }
    authz::check_author(current.author_id, auth.user_id)?;
    Ok(Json(delete_message(&state, current).await?))
}

/// Empties `current` as its author's `DELETE /messages/{id}` does (also `server delete-message`, #3). Already deleted:
/// returned as it is.
pub async fn delete_message(state: &AppState, current: MessageDto) -> AppResult<MessageDto> {
    let id = current.id;
    if current.deleted_at.is_some() {
        return Ok(current);
    }
    let sql = format!(
        "WITH transcript AS (DELETE FROM voice_transcripts WHERE message_id = $1), forget AS (DELETE FROM message_translations WHERE message_id = $1)
         UPDATE messages SET body = '', media_id = NULL, link_preview_id = NULL, translation = NULL, deleted_at = now() WHERE id = $1 RETURNING {MESSAGE_COLUMNS}"
    );
    let mut tx = events::begin(&state.db).await?;
    // Before the update: its RETURNING must see the poll (and its votes), or the card, gone.
    sqlx::query("DELETE FROM polls WHERE message_id = $1").bind(id).execute(&mut *tx).await?;
    sqlx::query("DELETE FROM bijou_cards WHERE message_id = $1").bind(id).execute(&mut *tx).await?;
    let message = sqlx::query_as::<_, MessageDto>(&sql).bind(id).fetch_one(&mut *tx).await?;
    events::emit(&mut tx, Some(message.conversation_id), EventType::MessageUpdated, &json!({ "message": message })).await?;
    // The AI memory forgets what only this message taught it, in the same transaction.
    crate::ai::memory::store::forget_deleted_message(&mut tx, message.conversation_id, message.seq).await?;
    tx.commit().await?;
    events::poke_conversation(state, message.conversation_id).await;
    Ok(message)
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct ReadReq {
    pub seq: i64,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct ReadResp {
    pub seq: i64,
}

#[utoipa::path(
    put,
    path = "/conversations/{id}/read",
    operation_id = "markRead",
    tag = "Messages",
    summary = r#"Mark as read"#,
    description = r#"The position only goes up and stops at the last message. Also clears the « unread » mark. My other devices update their badge."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"The stored position."#, body = crate::messages::ReadResp),
        (status = 400, description = r#"`bad_request`: a negative `seq`."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation)."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn mark_read(State(state): State<AppState>, auth: AuthUser, Path(conversation_id): Path<Uuid>, Json(req): Json<ReadReq>) -> AppResult<Json<ReadResp>> {
    if req.seq < 0 {
        return Err(AppError::bad_request("seq must be >= 0"));
    }
    let seq = mark_read_up_to(&state, auth.user_id, auth.device_id, conversation_id, req.seq).await?;
    Ok(Json(ReadResp { seq }))
}

/// Moves the member's read position up to `seq` (clamped to the last message, never backwards), clears
/// « Marquer comme non lu », and returns the stored position. `device_id` is the device that read: the
/// others drop their notifications.
pub async fn mark_read_up_to(state: &AppState, user_id: Uuid, device_id: Uuid, conversation_id: Uuid, seq: i64) -> AppResult<i64> {
    let m = authz::require_member(&state.db, conversation_id, user_id).await?;
    let target = seq.min(m.last_seq);
    if target <= m.last_read_seq && !m.marked_unread {
        return Ok(m.last_read_seq);
    }
    let mut tx = events::begin(&state.db).await?;
    let changed = advance_read(&mut tx, conversation_id, user_id, target).await?;
    // Any read clears « Marquer comme non lu », even with nothing new to read (after the move, so
    // `member.updated` carries the new position).
    let unmarked = set_marked_unread(&mut tx, conversation_id, user_id, false).await?;
    // A concurrent request may have moved the position further: report what is stored.
    let seq: i64 = sqlx::query_scalar("SELECT last_read_seq FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conversation_id).bind(user_id).fetch_one(&mut *tx).await?;
    tx.commit().await?;
    if changed {
        events::poke_conversation(state, conversation_id).await;
    } else if unmarked {
        events::poke_users(state, &[user_id]);
    }
    if changed || unmarked {
        crate::push::fanout::spawn_read_update(state.clone(), user_id, device_id);
    }
    Ok(seq)
}

/// « Marquer comme non lu » (swipe on the conversation list): a mark of my own, cleared by the next
/// `PUT …/read`. My read position does not move, so the others still see what I have read.
#[utoipa::path(
    put,
    path = "/conversations/{id}/unread",
    operation_id = "markUnread",
    tag = "Messages",
    summary = r#"Mark as unread"#,
    description = r#"Like WhatsApp: the conversation shows as unread, without changing what the others see of my reading. Cleared by the next `PUT …/read`."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation)."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn mark_unread(State(state): State<AppState>, auth: AuthUser, Path(conversation_id): Path<Uuid>) -> AppResult<StatusCode> {
    authz::require_member(&state.db, conversation_id, auth.user_id).await?;
    let mut tx = events::begin(&state.db).await?;
    let changed = set_marked_unread(&mut tx, conversation_id, auth.user_id, true).await?;
    tx.commit().await?;
    if changed {
        events::poke_users(&state, &[auth.user_id]);
        // The badge counts a marked conversation: my other devices follow.
        crate::push::fanout::spawn_read_update(state.clone(), auth.user_id, auth.device_id);
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Sets or clears my « non lu » mark; emits `member.updated` only when the stored value changed.
async fn set_marked_unread(conn: &mut events::EventTx, conversation_id: Uuid, user_id: Uuid, marked: bool) -> AppResult<bool> {
    let member = sqlx::query_as::<_, MemberDto>(&format!(
        "UPDATE members SET marked_unread = $3
         WHERE conversation_id = $1 AND user_id = $2 AND marked_unread <> $3 RETURNING {MEMBER_COLUMNS}"
    ))
    .bind(conversation_id).bind(user_id).bind(marked).fetch_optional(&mut **conn).await?;
    let Some(member) = member else { return Ok(false) };
    events::emit(conn, Some(conversation_id), EventType::MemberUpdated,
        &json!({ "conversation_id": conversation_id, "member": member })).await?;
    Ok(true)
}

pub fn validate_emoji(emoji: &str) -> AppResult<()> {
    let n = emoji.chars().count();
    if n == 0 || n > MAX_EMOJI_CHARS || emoji.chars().any(|c| c.is_whitespace() || c.is_control()) {
        return Err(AppError::bad_request("invalid emoji"));
    }
    Ok(())
}

/// Adds or removes the caller's reaction; emits an event only when something changed. `via_agent`: set by the
/// person's agent (MCP), which never counts as their « chaud » to a proposal.
pub(crate) async fn toggle_reaction(state: &AppState, user_id: Uuid, id: Uuid, emoji: String, set: bool, via_agent: bool) -> AppResult<StatusCode> {
    validate_emoji(&emoji)?;
    let message = load_message(&state.db, id).await?;
    let membership = authz::require_member(&state.db, message.conversation_id, user_id).await?;
    if set && message.deleted_at.is_some() {
        return Err(AppError::bad_request("message is deleted"));
    }
    if set {
        crate::moderation::require_not_blocked_in(&state.db, message.conversation_id, user_id).await?;
    }
    let mut tx = events::begin(&state.db).await?;
    let sql = if set {
        "INSERT INTO reactions (message_id, user_id, emoji) VALUES ($1, $2, $3) ON CONFLICT DO NOTHING"
    } else {
        "DELETE FROM reactions WHERE message_id = $1 AND user_id = $2 AND emoji = $3"
    };
    let res = sqlx::query(sql).bind(id).bind(user_id).bind(&emoji).execute(&mut *tx).await?;
    if res.rows_affected() > 0 {
        let kind = if set { EventType::ReactionSet } else { EventType::ReactionUnset };
        events::emit(&mut tx, Some(message.conversation_id), kind,
            &json!({ "conversation_id": message.conversation_id, "message_id": id, "user_id": user_id, "emoji": emoji })).await?;
        tx.commit().await?;
        events::poke_conversation(state, message.conversation_id).await;
        if set && !via_agent {
            crate::bijoux::suggestions::after_reaction(state, &message, user_id, &emoji);
        }
        if membership.is_group() {
            // The reaction is already committed: a failed recompute is only logged.
            if let Err(error) = crate::stats::recompute_king(state, message.conversation_id).await {
                tracing::warn!(%error, conversation_id = %message.conversation_id, "king recompute failed");
            }
        }
    }
    Ok(StatusCode::NO_CONTENT)
}

#[utoipa::path(
    put,
    path = "/messages/{id}/reactions/{emoji}",
    operation_id = "addReaction",
    tag = "Messages",
    summary = r#"React"#,
    description = r#"Idempotent. A person may set several different emojis on a message."#,
    params(
        ("id", description = r#"Id of the message."#),
        ("emoji", description = r#"The emoji, URL-encoded: 1 to 16 Unicode characters, no whitespace nor control character."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 400, description = r#"`bad_request`: an invalid emoji, a deleted message."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `blocked`: a direct conversation where one of us blocked the other."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn set_reaction(State(state): State<AppState>, auth: AuthUser, Path((id, emoji)): Path<(Uuid, String)>) -> AppResult<StatusCode> {
    toggle_reaction(&state, auth.user_id, id, emoji, true, false).await
}

#[utoipa::path(
    delete,
    path = "/messages/{id}/reactions/{emoji}",
    operation_id = "removeReaction",
    tag = "Messages",
    summary = r#"Take a reaction back"#,
    description = r#"Idempotent."#,
    params(
        ("id", description = r#"Id of the message."#),
        ("emoji", description = r#"The emoji, URL-encoded: 1 to 16 Unicode characters, no whitespace nor control character."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 400, description = r#"`bad_request`: an invalid emoji."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn unset_reaction(State(state): State<AppState>, auth: AuthUser, Path((id, emoji)): Path<(Uuid, String)>) -> AppResult<StatusCode> {
    toggle_reaction(&state, auth.user_id, id, emoji, false, false).await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn visibility_bodies() {
        assert_eq!(visibility_body("Alice", true), "Alice a rendu le groupe public");
        assert_eq!(visibility_body("Alice", false), "Alice a rendu le groupe privé");
    }

    #[test]
    fn memory_switch_bodies() {
        assert_eq!(memory_switch_body("Alice", true), "Alice a activé la mémoire de l'IA");
        assert_eq!(memory_switch_body("Alice", false), "Alice a désactivé la mémoire de l'IA (elle a tout oublié)");
    }

    #[test]
    fn ai_cloud_bodies() {
        assert_eq!(ai_cloud_body("Alice", Some("Mistral")), "Alice a autorisé l'IA à lire ce groupe avec Mistral, un service extérieur");
        assert_eq!(ai_cloud_body("Alice", None), "Alice n'autorise plus l'IA à lire ce groupe avec un service extérieur");
    }

    #[test]
    fn group_text_bodies() {
        assert_eq!(group_text_body("Alice", GroupText::Description, false), "Alice a modifié la description du groupe");
        assert_eq!(group_text_body("Alice", GroupText::Description, true), "Alice a supprimé la description du groupe");
        assert_eq!(group_text_body("Alice", GroupText::AiInstructions, false), "Alice a modifié les consignes de l'IA");
        assert_eq!(group_text_body("Alice", GroupText::AiInstructions, true), "Alice a supprimé les consignes de l'IA");
    }

    #[test]
    fn role_and_owner_bodies() {
        assert_eq!(role_body("Alice", "Bob", true, false), "Alice a nommé Bob admin");
        assert_eq!(role_body("Alice", "Bob", false, false), "Alice a retiré le rôle d'admin à Bob");
        assert_eq!(role_body("Alice", "Alice", false, true), "Alice n'est plus admin");
        assert_eq!(owner_transferred_body("Alice", "Bob"), "Alice a transmis la propriété du groupe à Bob");
        assert_eq!(owner_succession_body("Bob"), "Bob est maintenant propriétaire du groupe");
    }

    #[test]
    fn body_validation() {
        assert_eq!(validate_body(Some("  hi "), true).unwrap(), "hi");
        assert!(validate_body(Some("   "), true).is_err());
        assert!(validate_body(None, true).is_err());
        assert_eq!(validate_body(None, false).unwrap(), "");
        assert!(validate_body(Some(&"é".repeat(4000)), true).is_ok());
        assert!(validate_body(Some(&"é".repeat(4001)), true).is_err());
    }

    #[test]
    fn emoji_validation() {
        assert!(validate_emoji("👍").is_ok());
        assert!(validate_emoji("\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}").is_ok()); // family, 5 scalars
        // Kiss with two skin tones: 10 scalars, the longest common emoji.
        assert!(validate_emoji("\u{1F469}\u{1F3FB}\u{200D}\u{2764}\u{FE0F}\u{200D}\u{1F48B}\u{200D}\u{1F468}\u{1F3FC}").is_ok());
        // Scotland flag (tag sequence, 7 scalars) and a keycap (3 scalars).
        assert!(validate_emoji("\u{1F3F4}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}").is_ok());
        assert!(validate_emoji("1\u{FE0F}\u{20E3}").is_ok());
        assert!(validate_emoji("").is_err());
        assert!(validate_emoji("a b").is_err());
        assert!(validate_emoji("\u{7}").is_err());
        assert!(validate_emoji(&"x".repeat(16)).is_ok());
        assert!(validate_emoji(&"x".repeat(17)).is_err());
    }
}

pub const HISTORY_DEFAULT_LIMIT: i64 = 50;
pub const HISTORY_MAX_LIMIT: i64 = 100;

#[derive(Deserialize, utoipa::IntoParams)]
#[into_params(parameter_in = Query)]
pub struct HistoryQuery {
    /// Only messages with a lower `seq`.
    pub before: i64,
    /// 1 to 100, 50 by default.
    #[serde(default)]
    #[param(minimum = 1, maximum = 100)]
    pub limit: Option<i64>,
}

/// A page of older messages.
#[derive(Serialize, utoipa::ToSchema)]
pub struct MessagesPage {
    /// In `seq` order, deleted ones included.
    pub messages: Vec<MessageDto>,
    /// The reactions to these messages, oldest first.
    pub reactions: Vec<ReactionDto>,
}

/// Older messages than the snapshot's last 50: the web keeps nothing between page loads.
#[utoipa::path(
    get,
    path = "/conversations/{id}/messages",
    operation_id = "listMessages",
    tag = "Messages",
    summary = r#"Older history"#,
    description = r#"The `/sync` snapshot only holds the last 50 messages of each conversation; this goes further back. A member also reads what was said before they joined."#,
    params(
        HistoryQuery,
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"A page."#, body = crate::messages::MessagesPage),
        (status = 400, description = r#"`bad_request`: missing `before`, `limit` out of range."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation)."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn history(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(conversation_id): Path<Uuid>,
    Query(query): Query<HistoryQuery>,
) -> AppResult<Json<MessagesPage>> {
    authz::require_member(&state.db, conversation_id, auth.user_id).await?;
    let limit = query.limit.unwrap_or(HISTORY_DEFAULT_LIMIT);
    if !(1..=HISTORY_MAX_LIMIT).contains(&limit) {
        return Err(AppError::bad_request(format!("limit must be 1 to {HISTORY_MAX_LIMIT}")));
    }
    let (mut messages, reactions) = history_page(&state.db, conversation_id, query.before, limit).await?;
    crate::polls::attach_my_votes(&state.db, auth.user_id, &mut messages).await?;
    crate::bijoux::cards::attach_for_reader(&state.db, auth.user_id, &mut messages).await?;
    Ok(Json(MessagesPage { messages, reactions }))
}

/// Up to `limit` messages before `before` (a seq), in seq order, and their reactions. Assumes membership.
pub async fn history_page(db: &sqlx::PgPool, conversation_id: Uuid, before: i64, limit: i64) -> AppResult<(Vec<MessageDto>, Vec<ReactionDto>)> {
    let messages = sqlx::query_as::<_, MessageDto>(&format!(
        "SELECT {MESSAGE_COLUMNS} FROM (
             SELECT * FROM messages WHERE conversation_id = $1 AND seq < $2 ORDER BY seq DESC LIMIT $3
         ) page ORDER BY seq"
    ))
    .bind(conversation_id)
    .bind(before)
    .bind(limit)
    .fetch_all(db)
    .await?;
    let ids: Vec<Uuid> = messages.iter().map(|m| m.id).collect();
    let reactions = reactions_of(db, &ids).await?;
    Ok((messages, reactions))
}

/// The reactions to these messages, oldest first.
pub async fn reactions_of(db: &sqlx::PgPool, message_ids: &[Uuid]) -> AppResult<Vec<ReactionDto>> {
    Ok(sqlx::query_as::<_, ReactionDto>(&format!(
        "SELECT {REACTION_COLUMNS} FROM reactions WHERE message_id = ANY($1) ORDER BY created_at"
    ))
    .bind(message_ids)
    .fetch_all(db)
    .await?)
}
