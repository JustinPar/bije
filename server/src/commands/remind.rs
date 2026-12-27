//! `/rappel <délai> <texte>` (alias `/remind`, #260): the message comes back in the conversation, quoted by bije_app, when the delay
//! is over. Checked every 10 seconds; a reminder is posted exactly once (see `fire_one`).

use time::OffsetDateTime;
use uuid::Uuid;

use axum::{
    extract::{Path, State},
    http::StatusCode,
    Json,
};

use crate::{
    auth::extractor::AuthUser,
    dto::{MessageDto, MESSAGE_COLUMNS},
    error::{AppError, AppResult},
    events::{self, EventType},
    messages::{post_message_with, NewMessage, SendMessageReq},
    state::AppState,
    system_user::SYSTEM_USER_ID,
};

/// Pending reminders per person.
pub const MAX_PENDING: i64 = 50;

pub use super::when::{due_at, Delay};

/// Splits `/rappel`'s argument into the moment and the text (both required), `now` being the time of the send.
/// Rules: `contract/cases/commands.json`.
#[allow(clippy::result_unit_err)]
pub fn remind_delay(arg: &str, now: OffsetDateTime) -> Result<(Delay, &str), ()> {
    let found = super::when::parse(arg, now).ok_or(())??;
    let text = found.rest.trim();
    if text.is_empty() {
        return Err(());
    }
    Ok((found.delay, text))
}

/// « il y a 3 semaines »: the time since the message, rounded down, at least a minute.
pub fn ago(seconds: i64) -> String {
    let s = seconds.max(0);
    let days = s / 86_400;
    let (n, unit) = if s < 3_600 {
        ((s / 60).max(1), "minute")
    } else if s < 86_400 {
        (s / 3_600, "heure")
    } else if days < 7 {
        (days, "jour")
    } else if days < 30 {
        (days / 7, "semaine")
    } else if days < 365 {
        (days / 30, "mois")
    } else {
        (days / 365, "an")
    };
    let plural = if n > 1 && unit != "mois" { "s" } else { "" };
    format!("il y a {n} {unit}{plural}")
}

/// bije_app's message for a `/rappel` (shared, the request unseen).
pub fn shared_body(author: &str, text: &str) -> String {
    format!("⏰ Rappel de {author} : {text}")
}

/// bije_app's message when the reminder is due.
pub fn reminder_body(author: &str, seconds_ago: i64) -> String {
    format!("⏰ Rappel de {author}, {}", ago(seconds_ago))
}

pub const USAGE: &str = "usage: /rappel <délai ou date> <texte>";

/// The person's pending reminders (the 3 kinds), against [`MAX_PENDING`].
async fn pending_count(state: &AppState, author_id: Uuid) -> AppResult<i64> {
    Ok(sqlx::query_scalar(
        "SELECT count(*) FROM reminders r LEFT JOIN messages m ON m.id = r.message_id
          WHERE r.author_id = $1 AND r.sent_at IS NULL AND (r.message_id IS NULL OR m.deleted_at IS NULL)
            AND EXISTS (SELECT 1 FROM members mb WHERE mb.conversation_id = r.conversation_id AND mb.user_id = r.author_id)",
    )
    .bind(author_id)
    .fetch_one(&state.db)
    .await?)
}

/// `/rappelatous` (and `/rappel` from an app older than #285): the author's message, then its reminder.
pub async fn run(state: &AppState, author_id: Uuid, conversation_id: Uuid, arg: &str, req: &SendMessageReq) -> AppResult<(MessageDto, bool)> {
    let (delay, text) = remind_delay(arg, OffsetDateTime::now_utc()).map_err(|_| AppError::bad_request(USAGE))?;
    if pending_count(state, author_id).await? >= MAX_PENDING {
        return Err(AppError::bad_request("too many pending reminders"));
    }
    let (message, created) = super::post_authors(state, author_id, conversation_id, text.to_string(), req).await?;
    // The answer carries `remind_at`.
    let message = ensure_reminder(state, author_id, &message, delay).await?.unwrap_or(message);
    Ok((message, created))
}

/// The reminder of the author's message, unless it exists already (one per message): a retry after a lost write
/// creates it, a second retry does nothing. Returns the message with its `remind_at` when created (`message.updated`).
pub async fn ensure_reminder(state: &AppState, author_id: Uuid, message: &MessageDto, delay: Delay) -> AppResult<Option<MessageDto>> {
    let due = due_at(delay, OffsetDateTime::now_utc());
    let mut tx = events::begin(&state.db).await?;
    let inserted: Option<Uuid> = sqlx::query_scalar(
        "INSERT INTO reminders (id, message_id, conversation_id, author_id, due_at, kind)
         VALUES ($1, $2, $3, $4, $5, 'quoted')
         ON CONFLICT (message_id) DO NOTHING
         RETURNING id",
    )
    .bind(Uuid::new_v4())
    .bind(message.id)
    .bind(message.conversation_id)
    .bind(author_id)
    .bind(due)
    .fetch_optional(&mut *tx)
    .await?;
    if inserted.is_none() {
        tx.rollback().await?;
        return Ok(None);
    }
    let updated = emit_updated(&mut tx, message.id).await?;
    tx.commit().await?;
    events::poke_conversation(state, message.conversation_id).await;
    Ok(Some(updated))
}

/// `message.updated` with the message as it now stands (its `remind_at` changed).
async fn emit_updated(conn: &mut events::EventTx, id: Uuid) -> AppResult<MessageDto> {
    let message = sqlx::query_as::<_, MessageDto>(&format!("SELECT {MESSAGE_COLUMNS} FROM messages WHERE id = $1"))
        .bind(id)
        .fetch_one(&mut **conn)
        .await?;
    events::emit(conn, Some(message.conversation_id), EventType::MessageUpdated, &serde_json::json!({ "message": message })).await?;
    Ok(message)
}

/// Posts every due reminder; returns how many were posted. One failing is logged and left for the next pass.
pub async fn fire_due(state: &AppState) -> AppResult<usize> {
    let mut posted = 0;
    let mut failed: Vec<Uuid> = Vec::new();
    // One at a time, each claimed by a row lock another server skips, until none is due.
    while let Some((id, result)) = fire_one(state, &failed).await? {
        match result {
            Ok(true) => posted += 1,
            Ok(false) => {}
            Err(error) => {
                tracing::warn!(%error, reminder = %id, "posting a reminder failed");
                failed.push(id);
            }
        }
    }
    Ok(posted)
}

/// A due reminder, as claimed.
#[derive(sqlx::FromRow)]
struct DueRow {
    id: Uuid,
    kind: String,
    message_id: Option<Uuid>,
    conversation_id: Uuid,
    author_id: Uuid,
    /// The quoted message is deleted, or the author left the conversation or deleted their account: cancelled.
    deleted: bool,
    author: String,
    /// Since the quoted message was sent (`quoted`), or the reminder was asked.
    seconds: i64,
    body: Option<String>,
    reply_to_id: Option<Uuid>,
}

/// Claims one due reminder (`FOR UPDATE SKIP LOCKED`), posts it, and marks it sent in the claiming transaction.
/// The post's `client_id` (`remind-<id>`) makes it idempotent: a crash between the post and the commit leaves the
/// reminder due, and the next pass finds the message instead of posting a second one. A deleted quoted message
/// cancels the reminder, as does an author who left the conversation or deleted the account, or a block between the
/// two members of a direct conversation (a quoted message then only loses its mark). A personal one is
/// posted the same way, in the author's « Toi ». `None` when nothing is due
/// (`skip`: failed in this pass).
async fn fire_one(state: &AppState, skip: &[Uuid]) -> AppResult<Option<(Uuid, AppResult<bool>)>> {
    let mut tx = state.db.begin().await?;
    let due: Option<DueRow> = sqlx::query_as(
        "SELECT r.id, r.kind, r.message_id, r.conversation_id, r.author_id,
                (COALESCE(m.deleted_at IS NOT NULL, false) OR u.deleted_at IS NOT NULL
                  OR NOT EXISTS (SELECT 1 FROM members mb WHERE mb.conversation_id = r.conversation_id AND mb.user_id = r.author_id)) AS deleted,
                u.display_name AS author,
                extract(epoch FROM now() - COALESCE(m.created_at, r.created_at))::bigint AS seconds,
                r.body, r.reply_to_id
           FROM reminders r LEFT JOIN messages m ON m.id = r.message_id JOIN users u ON u.id = r.author_id
          WHERE r.sent_at IS NULL AND r.due_at <= now() AND NOT (r.id = ANY($1))
          ORDER BY r.due_at LIMIT 1
          FOR UPDATE OF r SKIP LOCKED",
    )
    .bind(skip)
    .fetch_optional(&mut *tx)
    .await?;
    let Some(due) = due else { return Ok(None) };
    let id = due.id;
    // A reminder in a direct conversation where one of them blocked the other is not posted (#3).
    let blocked = match due.kind.as_str() {
        "quoted" | "shared" if !due.deleted => match crate::moderation::is_blocked_in(&state.db, due.conversation_id, due.author_id).await {
            Ok(blocked) => blocked,
            Err(error) => return Ok(Some((id, Err(error)))),
        },
        _ => false,
    };
    // In a group, those who blocked the author get no push for it, as for the author's own messages.
    let no_push_to = match due.kind.as_str() {
        "quoted" | "shared" if !due.deleted && !blocked => match crate::moderation::blockers_of(&state.db, due.author_id).await {
            Ok(ids) => ids,
            Err(error) => return Ok(Some((id, Err(error)))),
        },
        _ => Vec::new(),
    };
    let posted_body = match due.kind.as_str() {
        _ if blocked => None,
        "quoted" if !due.deleted => Some((due.conversation_id, reminder_body(&due.author, due.seconds), due.message_id)),
        "shared" if !due.deleted => Some((due.conversation_id, shared_body(&due.author, due.body.as_deref().unwrap_or_default()), due.reply_to_id)),
        // In the author's conversation with themself (« Toi »), created when missing.
        "personal" if !due.deleted => match personal_target(state, &due).await {
            Ok(target) => Some(target),
            Err(error) => return Ok(Some((id, Err(error)))),
        },
        _ => None,
    };
    if let Some((conversation_id, body, reply_to_id)) = posted_body {
        let posted = post_message_with(state, NewMessage {
            conversation_id,
            author_id: SYSTEM_USER_ID,
            kind: "text".into(),
            body,
            media_id: None,
            reply_to_id,
            client_id: Some(format!("remind-{id}")),
            via_agent: false,
            poll: None,
            bijou_card: None,
            translation: None,
        }, &no_push_to)
        .await;
        if let Err(error) = posted {
            return Ok(Some((id, Err(error))));
        }
    }
    sqlx::query("UPDATE reminders SET sent_at = now() WHERE id = $1").bind(id).execute(&mut *tx).await?;
    tx.commit().await?;
    match due.kind.as_str() {
        "quoted" if !due.deleted => {
            let message_id = due.message_id.expect("a quoted reminder has its message");
            // Its `remind_at` is gone. Apart from the claim: the event lock is never taken while a reminder is held.
            let updated = async {
                let mut tx = events::begin(&state.db).await?;
                emit_updated(&mut tx, message_id).await?;
                tx.commit().await?;
                AppResult::Ok(())
            };
            match updated.await {
                Ok(()) => events::poke_conversation(state, due.conversation_id).await,
                Err(error) => tracing::warn!(%error, reminder = %id, "message.updated after a reminder failed"),
            }
            Ok(Some((id, Ok(!blocked))))
        }
        "shared" | "personal" if !due.deleted && !blocked => Ok(Some((id, Ok(true)))),
        _ => Ok(Some((id, Ok(false)))),
    }
}

/// Where and what a `/rappelperso` posts: the author's « Toi », « ⏰ Rappel : <texte> » and, when scheduled elsewhere,
/// « Programmé dans <conversation> » (the group's title, or the other person's name).
async fn personal_target(state: &AppState, due: &DueRow) -> AppResult<(Uuid, String, Option<Uuid>)> {
    let target = crate::conversations::self_conversation(state, due.author_id).await?;
    let origin: Option<String> = sqlx::query_scalar(
        "SELECT CASE WHEN c.kind = 'group' THEN COALESCE(c.title, 'Groupe')
                     ELSE (SELECT u.display_name FROM members m JOIN users u ON u.id = m.user_id
                            WHERE m.conversation_id = c.id AND m.user_id <> $2 LIMIT 1) END
           FROM conversations c WHERE c.id = $1",
    )
    .bind(due.conversation_id)
    .bind(due.author_id)
    .fetch_optional(&state.db)
    .await?
    .flatten();
    Ok((target, personal_body(due.body.as_deref().unwrap_or_default(), origin.as_deref()), None))
}

/// The message of a `/rappelperso` in « Toi ».
pub fn personal_body(text: &str, origin: Option<&str>) -> String {
    match origin {
        Some(origin) => format!("⏰ Rappel : {text}\nProgrammé dans {origin}"),
        None => format!("⏰ Rappel : {text}"),
    }
}

crate::text_enum! {
    /// `shared`: `/rappel`, posted in the conversation; `personal`: `/rappelperso`, posted in the author's own
    /// conversation; `quoted`: `/rappelatous`, the message comes back.
    pub enum ReminderKind { Shared = "shared", Personal = "personal", Quoted = "quoted" } else Personal
}

/// A pending (or just fired) reminder, as its author sees it (`GET /me/reminders`, `POST …/reminders`).
#[derive(Debug, Clone, serde::Serialize, sqlx::FromRow, utoipa::ToSchema)]
pub struct ReminderDto {
    pub id: Uuid,
    pub conversation_id: Uuid,
    pub kind: ReminderKind,
    /// The text to remind; for `quoted`, the message's.
    pub text: String,
    #[serde(with = "time::serde::rfc3339")]
    pub due_at: OffsetDateTime,
    #[schema(required = true)]
    pub reply_to_id: Option<Uuid>,
    /// `quoted` only.
    #[schema(required = true)]
    pub message_id: Option<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    pub created_at: OffsetDateTime,
}

const REMINDER_COLUMNS: &str = "r.id, r.conversation_id, r.kind, COALESCE(r.body, m.body, '') AS text, r.due_at, r.reply_to_id,
     r.message_id, r.created_at";

async fn find(db: &sqlx::PgPool, id: Uuid) -> AppResult<ReminderDto> {
    Ok(sqlx::query_as::<_, ReminderDto>(&format!("SELECT {REMINDER_COLUMNS} FROM reminders r LEFT JOIN messages m ON m.id = r.message_id WHERE r.id = $1")).bind(id).fetch_one(db).await?)
}

#[derive(Debug, serde::Deserialize, utoipa::ToSchema)]
pub struct ScheduleReq {
    pub client_id: String,
    /// The composer's text, as typed: `/rappel lundi Appeler le plombier`.
    pub text: String,
    #[serde(default)]
    pub reply_to_id: Option<Uuid>,
}

/// `POST /conversations/{id}/reminders` (#285): `/rappel` or `/rappelperso`, with no message in the conversation.
/// Idempotent by `client_id` (201 the first time, 200 for a retry).
#[utoipa::path(
    post,
    path = "/conversations/{id}/reminders",
    operation_id = "scheduleReminder",
    tag = "Commands",
    summary = r#"Schedule a reminder"#,
    description = r#"No message is created now. When due, `/rappel` posts « ⏰ Rappel de … » in the conversation; `/rappelperso` writes in my conversation with myself. Moments: delays (« 2h », « 3 jours »), days (« demain », « lundi 14h »), dates (« 10/11 », « 25 décembre »), Paris time. 50 pending reminders at most."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"This `client_id` was used already."#, body = crate::commands::remind::ReminderDto),
        (status = 201, description = r#"Scheduled."#, body = crate::commands::remind::ReminderDto),
        (status = 400, description = r#"`bad_request`: not a reminder command, no moment or text, too many reminders, an invalid quote."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation); `blocked`: a `/rappel` in a direct conversation where one of us blocked the other."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn schedule(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(conversation_id): Path<Uuid>,
    Json(req): Json<ScheduleReq>,
) -> AppResult<(StatusCode, Json<ReminderDto>)> {
    crate::authz::require_member(&state.db, conversation_id, auth.user_id).await?;
    let client_id = req.client_id.trim();
    if client_id.is_empty() || client_id.len() > 100 {
        return Err(AppError::bad_request("client_id"));
    }
    let existing: Option<Uuid> = sqlx::query_scalar("SELECT id FROM reminders WHERE author_id = $1 AND client_id = $2")
        .bind(auth.user_id)
        .bind(client_id)
        .fetch_optional(&state.db)
        .await?;
    if let Some(id) = existing {
        return Ok((StatusCode::OK, Json(find(&state.db, id).await?)));
    }
    let kind = match super::parse(&req.text) {
        Some((command, _)) if command.name == "rappel" => "shared",
        Some((command, _)) if command.name == "rappelperso" => "personal",
        _ => return Err(AppError::bad_request("not /rappel or /rappelperso")),
    };
    // A `/rappelperso` goes to my own conversation: only the shared one is a message in a blocked conversation.
    if kind == "shared" {
        crate::moderation::require_not_blocked_in(&state.db, conversation_id, auth.user_id).await?;
    }
    let arg = super::parse(&req.text).map(|(_, arg)| arg).unwrap_or_default();
    let now = OffsetDateTime::now_utc();
    let (delay, text) = remind_delay(&arg, now).map_err(|_| AppError::bad_request(USAGE))?;
    if text.chars().count() > crate::messages::MAX_BODY_CHARS {
        return Err(AppError::bad_request("text too long"));
    }
    if let Some(reply_to) = req.reply_to_id {
        let same: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM messages WHERE id = $1 AND conversation_id = $2 AND deleted_at IS NULL)")
            .bind(reply_to)
            .bind(conversation_id)
            .fetch_one(&state.db)
            .await?;
        if !same {
            return Err(AppError::bad_request("reply_to_id"));
        }
    }
    if pending_count(&state, auth.user_id).await? >= MAX_PENDING {
        return Err(AppError::bad_request("too many pending reminders"));
    }
    let id = Uuid::new_v4();
    let inserted = sqlx::query(
        "INSERT INTO reminders (id, conversation_id, author_id, due_at, kind, body, reply_to_id, client_id)
         VALUES ($1, $2, $3, $4, $5, $6, $7, $8) ON CONFLICT (author_id, client_id) WHERE client_id IS NOT NULL DO NOTHING",
    )
    .bind(id)
    .bind(conversation_id)
    .bind(auth.user_id)
    .bind(due_at(delay, now))
    .bind(kind)
    .bind(super::unescape(text))
    .bind(req.reply_to_id)
    .bind(client_id)
    .execute(&state.db)
    .await?;
    if inserted.rows_affected() == 0 {
        // A concurrent retry won.
        let id: Uuid = sqlx::query_scalar("SELECT id FROM reminders WHERE author_id = $1 AND client_id = $2")
            .bind(auth.user_id)
            .bind(client_id)
            .fetch_one(&state.db)
            .await?;
        return Ok((StatusCode::OK, Json(find(&state.db, id).await?)));
    }
    Ok((StatusCode::CREATED, Json(find(&state.db, id).await?)))
}

/// `GET /me/reminders`: the person's pending reminders, soonest first.
#[utoipa::path(
    get,
    path = "/me/reminders",
    operation_id = "listMyReminders",
    tag = "Commands",
    summary = r#"My pending reminders"#,
    description = r#"The three kinds, soonest first."#,
    responses(
        (status = 200, description = r#"The list."#, body = Vec<crate::commands::remind::ReminderDto>),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn mine(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<Vec<ReminderDto>>> {
    let rows = sqlx::query_as::<_, ReminderDto>(&format!(
        "SELECT {REMINDER_COLUMNS} FROM reminders r LEFT JOIN messages m ON m.id = r.message_id
          WHERE r.author_id = $1 AND r.sent_at IS NULL AND (r.message_id IS NULL OR m.deleted_at IS NULL)
            AND EXISTS (SELECT 1 FROM members mb WHERE mb.conversation_id = r.conversation_id AND mb.user_id = r.author_id)
          ORDER BY r.due_at, r.id"
    ))
    .bind(auth.user_id)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(rows))
}

/// `DELETE /reminders/{id}`: its author cancels a pending reminder; a quoted message loses its mark.
#[utoipa::path(
    delete,
    path = "/reminders/{id}",
    operation_id = "cancelReminder",
    tag = "Commands",
    summary = r#"Cancel a reminder"#,
    description = r#"Its author, while it is pending."#,
    params(
        ("id", description = r#"Id of the reminder."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn cancel(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<StatusCode> {
    let mut tx = events::begin(&state.db).await?;
    let removed: Option<(Option<Uuid>, Uuid)> = sqlx::query_as(
        "DELETE FROM reminders WHERE id = $1 AND author_id = $2 AND sent_at IS NULL RETURNING message_id, conversation_id",
    )
    .bind(id)
    .bind(auth.user_id)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((message_id, conversation_id)) = removed else { return Err(AppError::not_found("reminder not found")) };
    if let Some(message_id) = message_id {
        emit_updated(&mut tx, message_id).await?;
    }
    tx.commit().await?;
    if message_id.is_some() {
        events::poke_conversation(&state, conversation_id).await;
    }
    Ok(StatusCode::NO_CONTENT)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::commands::tests::cases;

    #[test]
    fn shared_delay_cases() {
        let cases = cases();
        let now = OffsetDateTime::parse(&cases.remind_now, &time::format_description::well_known::Rfc3339).unwrap();
        for case in cases.remind_delay {
            let arg = case["arg"].as_str().unwrap();
            let got = remind_delay(arg, now);
            if case["error"] == true {
                assert!(got.is_err(), "{arg:?}: {got:?}");
                continue;
            }
            let want = if let Some(s) = case["seconds"].as_i64() {
                Delay::Seconds(s)
            } else if let Some(m) = case["months"].as_i64() {
                Delay::Months(m as i32)
            } else {
                let local = case["local"].as_str().unwrap_or_else(|| panic!("{arg:?}: local"));
                Delay::At(time::PrimitiveDateTime::parse(local, time::macros::format_description!("[year]-[month]-[day]T[hour]:[minute]")).unwrap())
            };
            assert_eq!(got, Ok((want, case["text"].as_str().unwrap())), "{arg:?}");
        }
    }

    #[test]
    fn shared_ago_cases() {
        for case in cases().remind_ago {
            assert_eq!(ago(case.seconds), case.text, "{}", case.seconds);
        }
    }

    #[test]
    fn the_texts_of_bije() {
        assert_eq!(reminder_body("Rob", 365 * 86_400), "⏰ Rappel de Rob, il y a 1 an");
    }
}
