//! Report a message, block a person, accept the terms of use, and the operator's commands that act on reports (#3,
//! `docs/superpowers/specs/2026-12-26-report-block-design.md`). A report is posted by bije_app in the moderation
//! group (`server moderation-group`), else in the disk alert's group, else only logged.
use axum::{
    extract::{Path, State},
    http::StatusCode,
    Json,
};
use serde::Deserialize;
use sqlx::PgPool;
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    authz,
    dto::MessageDto,
    error::{AppError, AppResult, ErrorCode},
    events, group_setting,
    messages::{self, post_message, NewMessage},
    settings,
    state::AppState,
    system_user::SYSTEM_USER_ID,
};

/// Characters of a report's reason.
pub const MAX_REASON_CHARS: usize = 500;
/// Characters of the reported text quoted to the operator.
pub const EXCERPT_CHARS: usize = 200;

const SETTING: &str = "moderation_group";

#[derive(Deserialize, utoipa::ToSchema)]
pub struct ReportReq {
    /// Why, in the reporter's words: up to 500 characters; absent, `null` or blank for none.
    #[serde(default)]
    pub reason: Option<String>,
}

fn validate_reason(reason: Option<String>) -> AppResult<Option<String>> {
    let Some(reason) = reason.map(|r| r.trim().to_string()).filter(|r| !r.is_empty()) else { return Ok(None) };
    if reason.chars().count() > MAX_REASON_CHARS {
        return Err(AppError::bad_request(format!("reason exceeds {MAX_REASON_CHARS} characters")));
    }
    Ok(Some(reason))
}

#[utoipa::path(
    post,
    path = "/messages/{id}/report",
    operation_id = "reportMessage",
    tag = "Messages",
    summary = r#"Report a message"#,
    description = r#"Sends the message to the server's operator for review (within 24 h): bije_app posts it in the moderation group. Any message of another member, the AI's and the agents' too, except `system` lines. Reporting the same message again keeps one report and replaces its reason. The message stays as it is."#,
    params(
        ("id", description = r#"Id of the message."#),
    ),
    responses(
        (status = 204, description = r#"Reported."#),
        (status = 400, description = r#"`bad_request`: a `system` message, one of my messages, a reason over 500 characters."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn report(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Json(req): Json<ReportReq>) -> AppResult<StatusCode> {
    let reason = validate_reason(req.reason)?;
    let message = messages::load_message(&state.db, id).await?;
    authz::require_member(&state.db, message.conversation_id, auth.user_id).await?;
    if message.kind == "system" {
        return Err(AppError::bad_request("system messages cannot be reported"));
    }
    if message.author_id == auth.user_id {
        return Err(AppError::bad_request("you cannot report your own message"));
    }
    // `xmax = 0`: this row was inserted, not updated by a second report.
    let inserted: bool = sqlx::query_scalar(
        "INSERT INTO reports (id, message_id, reporter_id, reason) VALUES ($1, $2, $3, $4)
         ON CONFLICT (message_id, reporter_id) DO UPDATE SET reason = EXCLUDED.reason
         RETURNING (xmax = 0)",
    )
    .bind(Uuid::new_v4())
    .bind(id)
    .bind(auth.user_id)
    .bind(&reason)
    .fetch_one(&state.db)
    .await?;
    if inserted {
        let (reporter, author, title): (String, String, Option<String>) = sqlx::query_as(
            "SELECT r.display_name, a.display_name, CASE WHEN c.kind = 'group' THEN c.title END
             FROM users r, users a, conversations c WHERE r.id = $1 AND a.id = $2 AND c.id = $3",
        )
        .bind(auth.user_id)
        .bind(message.author_id)
        .bind(message.conversation_id)
        .fetch_one(&state.db)
        .await?;
        let body = report_body(&reporter, &author, title.as_deref(), &excerpt(&message), reason.as_deref(), id);
        // The report is stored: a failed post is only logged.
        if let Err(error) = post_to_moderators(&state, body).await {
            tracing::warn!(%error, message_id = %id, "report not posted to the moderation group");
        }
    }
    Ok(StatusCode::NO_CONTENT)
}

/// At most `EXCERPT_CHARS` characters, then `…`.
fn shorten(text: &str) -> String {
    if text.chars().count() > EXCERPT_CHARS {
        let mut s: String = text.chars().take(EXCERPT_CHARS).collect();
        s.push('…');
        s
    } else {
        text.to_string()
    }
}

/// What the operator reads of the message: its text, quoted and shortened, or its kind (« une photo »).
pub fn excerpt(message: &MessageDto) -> String {
    if message.deleted_at.is_some() {
        return "un message supprimé".into();
    }
    match message.kind.as_str() {
        "image" if message.image.as_ref().is_some_and(|i| i.0.animated) => "un GIF".into(),
        "image" => "une photo".into(),
        "voice" => "un message vocal".into(),
        "video" => "une vidéo".into(),
        "file" => "un fichier".into(),
        _ => format!("«\u{a0}{}\u{a0}»", shorten(message.body.trim())),
    }
}

/// « 🚩 Signalement : Léa signale un message de Max dans « Les cousins » : « extrait… » (raison : « … »). Message n° <id>. »
/// `conversation`: the group's title, `None` for a direct conversation.
pub fn report_body(reporter: &str, author: &str, conversation: Option<&str>, excerpt: &str, reason: Option<&str>, message_id: Uuid) -> String {
    let place = match conversation {
        Some(title) => format!("dans «\u{a0}{title}\u{a0}»"),
        None => "dans leur conversation à deux".to_string(),
    };
    let reason = reason.map(|r| format!(" (raison\u{a0}: «\u{a0}{r}\u{a0}»)")).unwrap_or_default();
    format!("🚩 Signalement\u{a0}: {reporter} signale un message de {author} {place}\u{a0}: {excerpt}{reason}. Message n°\u{a0}{message_id}.")
}

/// Where bije_app writes to the operator: the moderation group, else the disk alert's group.
pub async fn moderation_group(db: &PgPool) -> AppResult<Option<Uuid>> {
    match group_setting::group(db, SETTING).await? {
        Some(id) => Ok(Some(id)),
        None => crate::disk_alert::alert_group(db).await,
    }
}

/// `server moderation-group [<group name or id> | off]`: shows, chooses or removes the moderation group.
pub async fn moderation_group_command(db: &PgPool, arg: Option<&str>) -> anyhow::Result<String> {
    group_setting::command(db, SETTING, "Modération", "moderation-group", arg).await
}

/// bije_app posts `body` in the moderation group (its members get the usual push). Without any group, only a `warn`
/// in the logs. Returns whether it was posted.
pub async fn post_to_moderators(state: &AppState, body: String) -> AppResult<bool> {
    let Some(conversation_id) = moderation_group(&state.db).await? else {
        tracing::warn!(%body, "no moderation group (server moderation-group <name>): message only logged");
        return Ok(false);
    };
    post_message(state, NewMessage {
        conversation_id,
        author_id: SYSTEM_USER_ID,
        kind: "text".into(),
        body,
        media_id: None,
        reply_to_id: None,
        client_id: Some(format!("moderation-{}", Uuid::new_v4())),
        via_agent: false,
        poll: None,
        bijou_card: None,
        translation: None,
    })
    .await?;
    Ok(true)
}

/// Whether `blocker` blocked `blocked`. Takes the pool or, inside a transaction, its connection.
pub async fn has_blocked<'e, E: sqlx::PgExecutor<'e>>(db: E, blocker: Uuid, blocked: Uuid) -> AppResult<bool> {
    Ok(sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM blocks WHERE blocker_id = $1 AND blocked_id = $2)")
        .bind(blocker)
        .bind(blocked)
        .fetch_one(db)
        .await?)
}

/// 403 `blocked` when `user_id` acts in a direct conversation whose other member they blocked, or who blocked them.
/// Groups are never affected.
pub async fn require_not_blocked_in(db: &PgPool, conversation_id: Uuid, user_id: Uuid) -> AppResult<()> {
    let blocked: bool = sqlx::query_scalar(
        "SELECT EXISTS (
           SELECT 1 FROM conversations c
           JOIN members o ON o.conversation_id = c.id AND o.user_id <> $2
           JOIN blocks b ON (b.blocker_id = $2 AND b.blocked_id = o.user_id) OR (b.blocker_id = o.user_id AND b.blocked_id = $2)
           WHERE c.id = $1 AND c.kind = 'direct')",
    )
    .bind(conversation_id)
    .bind(user_id)
    .fetch_one(db)
    .await?;
    if blocked {
        return Err(AppError::new(ErrorCode::Blocked, "this conversation is blocked"));
    }
    Ok(())
}

async fn set_block(state: &AppState, me: Uuid, other: Uuid, on: bool) -> AppResult<StatusCode> {
    if other == me {
        return Err(AppError::bad_request("you cannot block yourself"));
    }
    let kind: Option<String> =
        sqlx::query_scalar("SELECT kind FROM users WHERE id = $1").bind(other).fetch_optional(&state.db).await?;
    match kind.as_deref() {
        None => return Err(AppError::not_found("user not found")),
        Some("human") => {}
        Some(_) => return Err(AppError::bad_request("only a person can be blocked")),
    }
    let mut tx = events::begin(&state.db).await?;
    let sql = if on {
        "INSERT INTO blocks (blocker_id, blocked_id) VALUES ($1, $2) ON CONFLICT DO NOTHING"
    } else {
        "DELETE FROM blocks WHERE blocker_id = $1 AND blocked_id = $2"
    };
    let changed = sqlx::query(sql).bind(me).bind(other).execute(&mut *tx).await?.rows_affected() > 0;
    settings::finish(state, tx, me, changed).await?;
    Ok(StatusCode::NO_CONTENT)
}

#[utoipa::path(
    put,
    path = "/users/{id}/block",
    operation_id = "blockUser",
    tag = "Users",
    summary = r#"Block a person"#,
    description = r#"Idempotent. Neither of us can write or react in our direct conversation any more (403 `blocked`, its history stays), they cannot add me to a group, and I get no notification for their messages in groups. Private: the list is in my settings (`blocked_user_ids`, `settings.changed`), never shown to them. A person only: not the AI, its personas, bije_app."#,
    params(
        ("id", description = r#"Id of the person."#),
    ),
    responses(
        (status = 204, description = r#"Blocked."#),
        (status = 400, description = r#"`bad_request`: myself, or an account that is not a person's."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: unknown user."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn block(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<StatusCode> {
    set_block(&state, auth.user_id, id, true).await
}

#[utoipa::path(
    delete,
    path = "/users/{id}/block",
    operation_id = "unblockUser",
    tag = "Users",
    summary = r#"Unblock a person"#,
    description = r#"Idempotent. Changes `blocked_user_ids` in my settings (`settings.changed`)."#,
    params(
        ("id", description = r#"Id of the person."#),
    ),
    responses(
        (status = 204, description = r#"Unblocked."#),
        (status = 400, description = r#"`bad_request`: myself, or an account that is not a person's."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: unknown user."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn unblock(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<StatusCode> {
    set_block(&state, auth.user_id, id, false).await
}

#[utoipa::path(
    put,
    path = "/users/me/terms",
    operation_id = "acceptTerms",
    tag = "Users",
    summary = r#"Accept the terms of use"#,
    description = r#"Once per account, for all its devices: `terms_accepted` becomes true in my settings (`settings.changed`). Idempotent."#,
    responses(
        (status = 204, description = r#"Accepted."#),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn accept_terms(State(state): State<AppState>, auth: AuthUser) -> AppResult<StatusCode> {
    let mut tx = events::begin(&state.db).await?;
    let changed = sqlx::query("UPDATE users SET terms_accepted_at = now() WHERE id = $1 AND terms_accepted_at IS NULL")
        .bind(auth.user_id)
        .execute(&mut *tx)
        .await?
        .rows_affected()
        > 0;
    settings::finish(&state, tx, auth.user_id, changed).await?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(sqlx::FromRow)]
struct PendingReport {
    created: String,
    reporter: String,
    author: String,
    title: Option<String>,
    reason: Option<String>,
    message_id: Uuid,
}

/// `server reports`: the reports not handled yet, oldest first, one per line.
pub async fn reports_command(db: &PgPool) -> anyhow::Result<String> {
    let rows = sqlx::query_as::<_, PendingReport>(
        "SELECT to_char(r.created_at AT TIME ZONE 'Europe/Paris', 'YYYY-MM-DD HH24:MI') AS created,
                rp.display_name AS reporter, a.display_name AS author,
                CASE WHEN c.kind = 'group' THEN c.title END AS title, r.reason, r.message_id
         FROM reports r
         JOIN messages m ON m.id = r.message_id
         JOIN users rp ON rp.id = r.reporter_id
         JOIN users a ON a.id = m.author_id
         JOIN conversations c ON c.id = m.conversation_id
         WHERE r.resolved_at IS NULL ORDER BY r.created_at, r.id",
    )
    .fetch_all(db)
    .await?;
    if rows.is_empty() {
        return Ok("Aucun signalement en attente.".into());
    }
    let mut lines = Vec::with_capacity(rows.len());
    for r in rows {
        let message = messages::load_message(db, r.message_id).await?;
        let place = r.title.map_or("conversation à deux".to_string(), |t| format!("«\u{a0}{t}\u{a0}»"));
        let reason = r.reason.map(|x| format!(" (raison\u{a0}: «\u{a0}{x}\u{a0}»)")).unwrap_or_default();
        lines.push(format!(
            "{}  {} signale {} dans {place}\u{a0}: {}{reason}  message {}",
            r.created,
            r.reporter,
            r.author,
            excerpt(&message),
            r.message_id
        ));
    }
    Ok(lines.join("\n"))
}

/// `server delete-message <id>`: empties the message as its author would, marks its reports handled, and bije_app
/// says so in the moderation group.
pub async fn delete_message_command(state: &AppState, id: Uuid) -> anyhow::Result<String> {
    let current = messages::load_message(&state.db, id).await?;
    if current.kind == "system" {
        anyhow::bail!("un message système ne se retire pas");
    }
    messages::delete_message(state, current).await?;
    let resolved = sqlx::query("UPDATE reports SET resolved_at = now() WHERE message_id = $1 AND resolved_at IS NULL")
        .bind(id)
        .execute(&state.db)
        .await?
        .rows_affected();
    let line = format!("✅ Message n°\u{a0}{id} retiré.");
    post_to_moderators(state, line.clone()).await?;
    Ok(format!("{line} Signalements traités\u{a0}: {resolved}."))
}

/// `server remove-user <name or id>`: deletes the account as `DELETE /users/me` would, marks the reports of its
/// messages handled, and bije_app says so in the moderation group.
pub async fn remove_user_command(state: &AppState, name: &str) -> anyhow::Result<String> {
    let name = name.trim();
    let user: Option<(Uuid, String)> = sqlx::query_as(
        "SELECT id, display_name FROM users
         WHERE kind = 'human' AND deleted_at IS NULL AND (id::text = $1 OR lower(display_name) = lower($1))",
    )
    .bind(name)
    .fetch_optional(&state.db)
    .await?;
    let Some((user_id, display_name)) = user else { anyhow::bail!("aucun compte «\u{a0}{name}\u{a0}»") };
    crate::auth::routes::delete_account(state, user_id).await?;
    let resolved = sqlx::query(
        "UPDATE reports r SET resolved_at = now() FROM messages m
         WHERE m.id = r.message_id AND m.author_id = $1 AND r.resolved_at IS NULL",
    )
    .bind(user_id)
    .execute(&state.db)
    .await?
    .rows_affected();
    let line = format!("✅ Compte de {display_name} supprimé.");
    post_to_moderators(state, line.clone()).await?;
    Ok(format!("{line} Signalements traités\u{a0}: {resolved}."))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_report_names_the_people_the_group_the_excerpt_and_the_reason() {
        let id = Uuid::nil();
        assert_eq!(
            report_body("Léa", "Max", Some("Les cousins"), "«\u{a0}salut\u{a0}»", Some("insulte"), id),
            format!(
                "🚩 Signalement\u{a0}: Léa signale un message de Max dans «\u{a0}Les cousins\u{a0}»\u{a0}: «\u{a0}salut\u{a0}» \
                 (raison\u{a0}: «\u{a0}insulte\u{a0}»). Message n°\u{a0}{id}."
            )
        );
        let direct = report_body("Léa", "Max", None, "une photo", None, id);
        assert!(direct.contains("dans leur conversation à deux\u{a0}: une photo. Message"), "{direct}");
    }

    #[test]
    fn long_texts_are_shortened_and_reasons_bounded() {
        let long = "é".repeat(300);
        let s = shorten(&long);
        assert_eq!(s.chars().count(), EXCERPT_CHARS + 1);
        assert!(s.ends_with('…'));
        assert_eq!(validate_reason(Some("  ".into())).unwrap(), None);
        assert_eq!(validate_reason(Some(" spam ".into())).unwrap().as_deref(), Some("spam"));
        assert!(validate_reason(Some("x".repeat(501))).is_err());
        assert!(validate_reason(Some("x".repeat(500))).is_ok());
    }
}
