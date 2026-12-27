//! Polls (docs/superpowers/specs/2026-10-17-polls-design.md): a message of kind `poll`, its answers and votes.
//! Creation goes through `messages::send_message` (`kind: "poll"`); voting, adding an answer and closing have
//! their own routes. Shared rules: `contract/cases/polls.json`.

use std::collections::HashMap;

use axum::{
    extract::{Path, State},
    Json,
};
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    authz,
    dto::{MessageDto, MESSAGE_COLUMNS},
    error::{AppError, AppResult, ErrorCode},
    events::{self, EventType},
    messages,
    state::AppState,
};

pub const MAX_QUESTION_CHARS: usize = 300;
pub const MAX_OPTION_CHARS: usize = 100;
/// Answers given at creation.
pub const MAX_OPTIONS: usize = 10;
/// Answers once members have added theirs.
pub const MAX_TOTAL_OPTIONS: usize = 20;
/// A closing date at least this far ahead (the apps offer 5 minutes; a minute of slack for the trip).
const MIN_CLOSE_AHEAD: time::Duration = time::Duration::minutes(4);
const MAX_CLOSE_AHEAD: time::Duration = time::Duration::days(90);

/// The `poll` object of `POST …/messages` with `kind: "poll"`.
#[derive(Debug, Clone, Deserialize, utoipa::ToSchema)]
pub struct NewPollReq {
    pub question: String,
    pub options: Vec<String>,
    #[serde(default)]
    pub multiple: bool,
    #[serde(default)]
    pub anonymous: bool,
    #[serde(default)]
    pub allow_add: bool,
    #[serde(default, with = "time::serde::rfc3339::option")]
    pub closes_at: Option<OffsetDateTime>,
}

/// A checked poll, ready to be stored with its message.
#[derive(Debug, Clone)]
pub struct ValidPoll {
    pub question: String,
    pub options: Vec<String>,
    pub multiple: bool,
    pub anonymous: bool,
    pub allow_add: bool,
    pub closes_at: Option<OffsetDateTime>,
}

/// MessageDto.poll (built by the SQL function `message_poll`).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct PollDto {
    pub question: String,
    pub multiple: bool,
    pub anonymous: bool,
    pub allow_add: bool,
    #[serde(with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub closes_at: Option<OffsetDateTime>,
    #[serde(with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub closed_at: Option<OffsetDateTime>,
    pub voter_count: i64,
    pub options: Vec<PollOptionDto>,
    /// The reader's own answers, in answers made for them only; absent from shared events.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    #[schema(nullable = false)]
    pub my_votes: Option<Vec<Uuid>>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct PollOptionDto {
    pub id: Uuid,
    pub text: String,
    pub votes: i64,
    /// Null in an anonymous poll.
    #[schema(required = true)]
    pub voters: Option<Vec<Uuid>>,
    #[schema(required = true)]
    pub added_by: Option<Uuid>,
}

/// Case and repeated spaces ignored: « Pizza  au feu » and « pizza au FEU » are the same answer.
fn fold(text: &str) -> String {
    text.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase()
}

fn check_option(text: &str) -> Result<(), String> {
    if text.chars().count() > MAX_OPTION_CHARS {
        return Err(format!("an answer has at most {MAX_OPTION_CHARS} characters"));
    }
    Ok(())
}

/// Trims the question and the answers and drops the empty answers. The rules of `contract/cases/polls.json`.
pub fn validate(question: &str, options: &[String]) -> Result<(String, Vec<String>), String> {
    let question = question.trim();
    if question.is_empty() {
        return Err("the question is required".into());
    }
    if question.chars().count() > MAX_QUESTION_CHARS {
        return Err(format!("the question has at most {MAX_QUESTION_CHARS} characters"));
    }
    let kept: Vec<String> = options.iter().map(|o| o.trim().to_string()).filter(|o| !o.is_empty()).collect();
    if !(2..=MAX_OPTIONS).contains(&kept.len()) {
        return Err(format!("a poll has 2 to {MAX_OPTIONS} answers"));
    }
    for option in &kept {
        check_option(option)?;
    }
    let mut seen = std::collections::HashSet::new();
    if !kept.iter().all(|o| seen.insert(fold(o))) {
        return Err("two answers are the same".into());
    }
    Ok((question.to_string(), kept))
}

pub fn check(req: &NewPollReq, now: OffsetDateTime) -> AppResult<ValidPoll> {
    let (question, options) = validate(&req.question, &req.options).map_err(AppError::bad_request)?;
    if let Some(at) = req.closes_at {
        if at < now + MIN_CLOSE_AHEAD || at > now + MAX_CLOSE_AHEAD {
            return Err(AppError::bad_request("closes_at must be between 5 minutes and 90 days ahead"));
        }
    }
    Ok(ValidPoll { question, options, multiple: req.multiple, anonymous: req.anonymous, allow_add: req.allow_add, closes_at: req.closes_at })
}

/// The body stored with a poll: what an older app shows, and what the search finds.
pub fn fallback_body(question: &str, options: &[String]) -> String {
    let mut body = format!("📊 Sondage : {question}");
    for option in options {
        body.push_str(&format!("\n• {option}"));
    }
    body.push_str("\n(Mets Bije à jour pour voter.)");
    body
}

fn votes_label(n: i64) -> String {
    if n <= 1 { format!("{n} vote") } else { format!("{n} votes") }
}

/// The line posted when a poll ends: the winner, a tie, or no vote at all.
pub fn closing_body(question: &str, votes: &[(String, i64)]) -> String {
    let best = votes.iter().map(|(_, n)| *n).max().unwrap_or(0);
    let head = format!("Sondage terminé : « {question} » — ");
    if best == 0 {
        return format!("{head}aucun vote");
    }
    let winners: Vec<&str> = votes.iter().filter(|(_, n)| *n == best).map(|(t, _)| t.as_str()).collect();
    match winners.as_slice() {
        [one] => format!("{head}{one} l'emporte ({})", votes_label(best)),
        [rest @ .., last] => format!("{head}égalité entre {} et {last} ({})", rest.join(", "), votes_label(best)),
        [] => unreachable!(),
    }
}

/// Stores the poll of a message just inserted, in the sender's transaction.
pub async fn insert(conn: &mut PgConnection, message_id: Uuid, poll: &ValidPoll) -> AppResult<()> {
    sqlx::query("INSERT INTO polls (message_id, question, multiple, anonymous, allow_add, closes_at) VALUES ($1, $2, $3, $4, $5, $6)")
        .bind(message_id)
        .bind(&poll.question)
        .bind(poll.multiple)
        .bind(poll.anonymous)
        .bind(poll.allow_add)
        .bind(poll.closes_at)
        .execute(&mut *conn)
        .await?;
    for (position, text) in poll.options.iter().enumerate() {
        sqlx::query("INSERT INTO poll_options (id, message_id, position, text) VALUES ($1, $2, $3, $4)")
            .bind(Uuid::new_v4())
            .bind(message_id)
            .bind(position as i32)
            .bind(text)
            .execute(&mut *conn)
            .await?;
    }
    Ok(())
}

/// Fills `my_votes` for `viewer` in the polls among `messages` (answers made for them only).
pub async fn attach_my_votes(db: &sqlx::PgPool, viewer: Uuid, messages: &mut [MessageDto]) -> AppResult<()> {
    let ids: Vec<Uuid> = messages.iter().filter(|m| m.poll.is_some()).map(|m| m.id).collect();
    if ids.is_empty() {
        return Ok(());
    }
    let rows: Vec<(Uuid, Uuid)> =
        sqlx::query_as("SELECT message_id, option_id FROM poll_votes WHERE user_id = $1 AND message_id = ANY($2) ORDER BY created_at")
            .bind(viewer)
            .bind(&ids)
            .fetch_all(db)
            .await?;
    let mut mine: HashMap<Uuid, Vec<Uuid>> = HashMap::new();
    for (message_id, option_id) in rows {
        mine.entry(message_id).or_default().push(option_id);
    }
    for m in messages.iter_mut() {
        if let Some(poll) = m.poll.as_mut() {
            poll.0.my_votes = Some(mine.remove(&m.id).unwrap_or_default());
        }
    }
    Ok(())
}

struct PollRow {
    conversation_id: Uuid,
    author_id: Uuid,
    multiple: bool,
    allow_add: bool,
    open: bool,
}

/// The poll of message `id`, locked for the change, after checking the reader is a member.
async fn load_for_change(conn: &mut PgConnection, id: Uuid, user_id: Uuid) -> AppResult<PollRow> {
    let row: Option<(Uuid, Uuid, bool, bool, bool)> = sqlx::query_as(
        "SELECT m.conversation_id, m.author_id, p.multiple, p.allow_add,
                p.closed_at IS NULL AND (p.closes_at IS NULL OR p.closes_at > now())
           FROM polls p JOIN messages m ON m.id = p.message_id
          WHERE p.message_id = $1 AND m.deleted_at IS NULL
            FOR UPDATE OF p",
    )
    .bind(id)
    .fetch_optional(&mut *conn)
    .await?;
    let (conversation_id, author_id, multiple, allow_add, open) = row.ok_or_else(|| AppError::not_found("poll not found"))?;
    let member: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM members WHERE conversation_id = $1 AND user_id = $2)")
        .bind(conversation_id)
        .bind(user_id)
        .fetch_one(&mut *conn)
        .await?;
    if !member {
        return Err(AppError::new(ErrorCode::NotMember, "not a member of this conversation"));
    }
    Ok(PollRow { conversation_id, author_id, multiple, allow_add, open })
}

async fn reload(conn: &mut PgConnection, id: Uuid) -> AppResult<MessageDto> {
    Ok(sqlx::query_as::<_, MessageDto>(&format!("SELECT {MESSAGE_COLUMNS} FROM messages WHERE id = $1")).bind(id).fetch_one(&mut *conn).await?)
}

fn closed() -> AppError {
    AppError::new(ErrorCode::PollClosed, "this poll is closed")
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct VoteReq {
    pub option_ids: Vec<Uuid>,
}

/// `PUT /messages/{id}/poll/votes`: replaces the reader's answers (an empty list takes the vote back).
#[utoipa::path(
    put,
    path = "/messages/{id}/poll/votes",
    operation_id = "votePoll",
    tag = "Polls",
    summary = r#"Vote"#,
    description = r#"Replaces my answers; `[]` takes my vote back. One answer unless the poll is `multiple`. Emits `message.updated` (the totals) for everyone and `poll.voted` for my other devices."#,
    params(
        ("id", description = r#"Id of the message."#),
    ),
    responses(
        (status = 200, description = r#"The poll, with `my_votes`."#, body = crate::dto::MessageDto),
        (status = 400, description = r#"`bad_request`: several answers to a single-answer poll."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `blocked`: a direct conversation where one of us blocked the other (taking my vote back stays possible)."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: a deleted poll, an answer of another poll."#, body = crate::error::ErrorBody),
        (status = 409, description = r#"`poll_closed`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn vote(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Json(req): Json<VoteReq>) -> AppResult<Json<MessageDto>> {
    let mut chosen = req.option_ids.clone();
    chosen.sort();
    chosen.dedup();
    let mut tx = events::begin(&state.db).await?;
    let poll = load_for_change(&mut tx, id, auth.user_id).await?;
    // As a reaction: taking the vote back stays possible (#3).
    if !chosen.is_empty() {
        crate::moderation::require_not_blocked_in(&mut *tx, poll.conversation_id, auth.user_id).await?;
    }
    if !poll.open {
        return Err(closed());
    }
    if !poll.multiple && chosen.len() > 1 {
        return Err(AppError::bad_request("this poll takes one answer"));
    }
    let known: i64 = sqlx::query_scalar("SELECT count(*) FROM poll_options WHERE message_id = $1 AND id = ANY($2)")
        .bind(id)
        .bind(&chosen)
        .fetch_one(&mut *tx)
        .await?;
    if known != chosen.len() as i64 {
        return Err(AppError::not_found("answer not found in this poll"));
    }
    sqlx::query("DELETE FROM poll_votes WHERE message_id = $1 AND user_id = $2").bind(id).bind(auth.user_id).execute(&mut *tx).await?;
    for option_id in &chosen {
        sqlx::query("INSERT INTO poll_votes (option_id, message_id, user_id) VALUES ($1, $2, $3)")
            .bind(option_id)
            .bind(id)
            .bind(auth.user_id)
            .execute(&mut *tx)
            .await?;
    }
    let message = reload(&mut tx, id).await?;
    events::emit(&mut tx, Some(poll.conversation_id), EventType::MessageUpdated, &json!({ "message": message })).await?;
    // In the order of the answers, so every device shows the same.
    let mine: Vec<Uuid> = message.poll.as_ref().map(|p| p.0.options.iter().map(|o| o.id).filter(|o| chosen.contains(o)).collect()).unwrap_or_default();
    events::emit_private(&mut tx, auth.user_id, EventType::PollVoted, &json!({ "message_id": id, "option_ids": mine })).await?;
    tx.commit().await?;
    events::poke_conversation(&state, poll.conversation_id).await;
    crate::bijoux::suggestions::after_vote(&state, &message, auth.user_id, &chosen);
    let mut out = [message];
    attach_my_votes(&state.db, auth.user_id, &mut out).await?;
    let [message] = out;
    Ok(Json(message))
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct AddOptionReq {
    pub text: String,
}

/// `POST /messages/{id}/poll/options`: a member adds an answer, when the creator allowed it.
#[utoipa::path(
    post,
    path = "/messages/{id}/poll/options",
    operation_id = "addPollOption",
    tag = "Polls",
    summary = r#"Add an answer"#,
    description = r#"When the poll allows it (`allow_add`): 1 to 100 characters, not a duplicate, 20 answers at most."#,
    params(
        ("id", description = r#"Id of the message."#),
    ),
    responses(
        (status = 200, description = r#"The poll."#, body = crate::dto::MessageDto),
        (status = 400, description = r#"`bad_request`."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `forbidden`: adding is not allowed; `blocked`: a direct conversation where one of us blocked the other."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: an unknown or deleted message, or not a poll."#, body = crate::error::ErrorBody),
        (status = 409, description = r#"`poll_closed`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn add_option(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Json(req): Json<AddOptionReq>) -> AppResult<Json<MessageDto>> {
    let text = req.text.trim().to_string();
    if text.is_empty() {
        return Err(AppError::bad_request("the answer is required"));
    }
    check_option(&text).map_err(AppError::bad_request)?;
    let mut tx = events::begin(&state.db).await?;
    let poll = load_for_change(&mut tx, id, auth.user_id).await?;
    crate::moderation::require_not_blocked_in(&mut *tx, poll.conversation_id, auth.user_id).await?;
    if !poll.allow_add {
        return Err(AppError::new(ErrorCode::Forbidden, "this poll does not take new answers"));
    }
    if !poll.open {
        return Err(closed());
    }
    let existing: Vec<String> = sqlx::query_scalar("SELECT text FROM poll_options WHERE message_id = $1").bind(id).fetch_all(&mut *tx).await?;
    if existing.len() >= MAX_TOTAL_OPTIONS {
        return Err(AppError::bad_request(format!("a poll has at most {MAX_TOTAL_OPTIONS} answers")));
    }
    if existing.iter().any(|e| fold(e) == fold(&text)) {
        return Err(AppError::bad_request("this answer is already there"));
    }
    sqlx::query(
        "INSERT INTO poll_options (id, message_id, position, text, added_by)
         VALUES ($1, $2, (SELECT COALESCE(max(position), -1) + 1 FROM poll_options WHERE message_id = $2), $3, $4)",
    )
    .bind(Uuid::new_v4())
    .bind(id)
    .bind(&text)
    .bind(auth.user_id)
    .execute(&mut *tx)
    .await?;
    let message = reload(&mut tx, id).await?;
    events::emit(&mut tx, Some(poll.conversation_id), EventType::MessageUpdated, &json!({ "message": message })).await?;
    tx.commit().await?;
    events::poke_conversation(&state, poll.conversation_id).await;
    let mut out = [message];
    attach_my_votes(&state.db, auth.user_id, &mut out).await?;
    let [message] = out;
    Ok(Json(message))
}

/// `POST /messages/{id}/poll/close`: the creator, or an admin of the group.
#[utoipa::path(
    post,
    path = "/messages/{id}/poll/close",
    operation_id = "closePoll",
    tag = "Polls",
    summary = r#"Close a poll"#,
    description = r#"Its author, or a group admin. Writes the result as a `system` line. Already closed: 200, nothing changes."#,
    params(
        ("id", description = r#"Id of the message."#),
    ),
    responses(
        (status = 200, description = r#"The closed poll."#, body = crate::dto::MessageDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `forbidden`."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn close(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<Json<MessageDto>> {
    let mut tx = events::begin(&state.db).await?;
    let poll = load_for_change(&mut tx, id, auth.user_id).await?;
    if poll.author_id != auth.user_id {
        let m = authz::require_member(&state.db, poll.conversation_id, auth.user_id).await?;
        if !(m.is_group() && m.is_admin()) {
            return Err(AppError::new(ErrorCode::Forbidden, "only the poll's author or an admin can close it"));
        }
    }
    let changed = close_in(&mut tx, id, poll.conversation_id, auth.user_id).await?;
    tx.commit().await?;
    if changed {
        events::poke_conversation(&state, poll.conversation_id).await;
    }
    let mut out = [reload(&mut *state.db.acquire().await?, id).await?];
    attach_my_votes(&state.db, auth.user_id, &mut out).await?;
    let [message] = out;
    Ok(Json(message))
}

/// Closes the poll (if open) and posts the result line, authored by `closer`. False when it was already closed.
async fn close_in(conn: &mut events::EventTx, id: Uuid, conversation_id: Uuid, closer: Uuid) -> AppResult<bool> {
    let question: Option<String> =
        sqlx::query_scalar("UPDATE polls SET closed_at = now(), closed_by = $2 WHERE message_id = $1 AND closed_at IS NULL RETURNING question")
            .bind(id)
            .bind(closer)
            .fetch_optional(&mut **conn)
            .await?;
    let Some(question) = question else {
        return Ok(false);
    };
    let message = reload(conn, id).await?;
    events::emit(conn, Some(conversation_id), EventType::MessageUpdated, &json!({ "message": message })).await?;
    let votes: Vec<(String, i64)> = message.poll.as_ref().map(|p| p.0.options.iter().map(|o| (o.text.clone(), o.votes)).collect()).unwrap_or_default();
    let line = messages::insert_system_message(conn, conversation_id, closer, &closing_body(&question, &votes)).await?;
    messages::advance_read_if_caught_up(conn, conversation_id, closer, line.seq).await?;
    Ok(true)
}

/// Closes every open poll past its date; the line is authored by the poll's creator.
pub async fn close_due(state: &AppState) -> AppResult<usize> {
    let due: Vec<(Uuid, Uuid, Uuid)> = sqlx::query_as(
        "SELECT p.message_id, m.conversation_id, m.author_id FROM polls p JOIN messages m ON m.id = p.message_id
          WHERE p.closed_at IS NULL AND p.closes_at <= now() AND m.deleted_at IS NULL",
    )
    .fetch_all(&state.db)
    .await?;
    let mut closed = 0;
    for (id, conversation_id, author_id) in due {
        // One poll failing must not hold back the others: logged, retried next minute.
        match close_one(state, id, conversation_id, author_id).await {
            Ok(true) => {
                closed += 1;
                events::poke_conversation(state, conversation_id).await;
            }
            Ok(false) => {}
            Err(error) => tracing::warn!(%error, poll = %id, "closing a due poll failed"),
        }
    }
    Ok(closed)
}

async fn close_one(state: &AppState, id: Uuid, conversation_id: Uuid, author_id: Uuid) -> AppResult<bool> {
    let mut tx = events::begin(&state.db).await?;
    let changed = close_in(&mut tx, id, conversation_id, author_id).await?;
    tx.commit().await?;
    Ok(changed)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[derive(Deserialize)]
    struct Cases {
        validation: Vec<ValidationCase>,
        fallback: Vec<FallbackCase>,
        closing: Vec<ClosingCase>,
    }
    #[derive(Deserialize)]
    struct ValidationCase {
        question: String,
        options: Vec<String>,
        ok: bool,
        #[serde(default)]
        kept: Vec<String>,
    }
    #[derive(Deserialize)]
    struct FallbackCase {
        question: String,
        options: Vec<String>,
        body: String,
    }
    #[derive(Deserialize)]
    struct ClosingCase {
        question: String,
        votes: Vec<(String, i64)>,
        body: String,
    }

    /// `QUESTION_n` and `OPTION_n` stand for n times « a ».
    fn expand(s: &str) -> String {
        for prefix in ["QUESTION_", "OPTION_"] {
            if let Some(n) = s.strip_prefix(prefix).and_then(|n| n.parse::<usize>().ok()) {
                return "a".repeat(n);
            }
        }
        s.to_string()
    }

    fn cases() -> Cases {
        let text = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/cases/polls.json")).unwrap();
        serde_json::from_str(&text).unwrap()
    }

    #[test]
    fn shared_validation_cases() {
        for case in cases().validation {
            let options: Vec<String> = case.options.iter().map(|o| expand(o)).collect();
            let got = validate(&expand(&case.question), &options);
            assert_eq!(got.is_ok(), case.ok, "{:?} {:?}: {got:?}", case.question, case.options);
            if let Ok((_, kept)) = got {
                assert_eq!(kept, case.kept.iter().map(|o| expand(o)).collect::<Vec<_>>());
            }
        }
    }

    #[test]
    fn shared_fallback_and_closing_cases() {
        let cases = cases();
        for case in cases.fallback {
            assert_eq!(fallback_body(&case.question, &case.options), case.body);
        }
        for case in cases.closing {
            assert_eq!(closing_body(&case.question, &case.votes), case.body);
        }
    }

    #[test]
    fn closing_dates_are_bounded() {
        let now = OffsetDateTime::now_utc();
        let req = |at: Option<OffsetDateTime>| NewPollReq {
            question: "Q ?".into(),
            options: vec!["A".into(), "B".into()],
            multiple: false,
            anonymous: false,
            allow_add: false,
            closes_at: at,
        };
        assert!(check(&req(None), now).is_ok());
        assert!(check(&req(Some(now + time::Duration::minutes(5))), now).is_ok());
        assert!(check(&req(Some(now + time::Duration::minutes(1))), now).is_err());
        assert!(check(&req(Some(now - time::Duration::hours(1))), now).is_err());
        assert!(check(&req(Some(now + time::Duration::days(91))), now).is_err());
    }
}
