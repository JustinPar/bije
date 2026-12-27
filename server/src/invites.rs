//! Invitations made from the app (docs/superpowers/specs/2026-12-27-one-click-server-design.md): anyone with an account
//! invites, as in a group of friends. `server invite` stays for the operator. An invitation is active while it has
//! sign-ups left and has not expired.
use axum::{
    extract::{Path, State},
    http::StatusCode,
    Json,
};
use serde::{Deserialize, Serialize};
use time::OffsetDateTime;

use crate::{
    auth::extractor::AuthUser,
    error::{AppError, AppResult, ErrorCode},
    state::AppState,
};

/// Sign-ups of one invitation: from 1 to this.
pub const MAX_USES: i32 = 20;
/// Days an invitation lasts: from 1 to this.
pub const MAX_DAYS: i32 = 30;
/// Active invitations per person.
pub const MAX_ACTIVE: i64 = 20;

const DEFAULT_USES: i32 = 1;
const DEFAULT_DAYS: i32 = 7;

#[derive(Deserialize, utoipa::ToSchema)]
pub struct CreateInviteReq {
    /// Sign-ups it allows, 1 to 20; absent or `null`: 1.
    #[serde(default)]
    pub uses: Option<i32>,
    /// Days it lasts, 1 to 30; absent or `null`: 7.
    #[serde(default)]
    pub days: Option<i32>,
}

/// One of my invitations.
#[derive(Serialize, utoipa::ToSchema, sqlx::FromRow)]
pub struct InviteDto {
    /// 16 hex characters: the `invite_code` of `POST /auth/register`.
    pub code: String,
    /// `<PUBLIC_URL>/invite/<code>`: the link to send.
    #[sqlx(skip)]
    pub link: String,
    /// Sign-ups left.
    pub uses_left: i32,
    #[serde(with = "time::serde::rfc3339")]
    pub expires_at: OffsetDateTime,
    #[serde(with = "time::serde::rfc3339")]
    pub created_at: OffsetDateTime,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct InviteList {
    /// My active invitations, the most recent first.
    pub invites: Vec<InviteDto>,
}

const ACTIVE: &str = "uses_left > 0 AND expires_at > now()";

fn with_link(state: &AppState, mut invite: InviteDto) -> InviteDto {
    invite.link = format!("{}/invite/{}", state.config.public_url.trim_end_matches('/'), invite.code);
    invite
}

fn bounded(value: Option<i32>, default: i32, max: i32, field: &str) -> AppResult<i32> {
    match value.unwrap_or(default) {
        v if (1..=max).contains(&v) => Ok(v),
        _ => Err(AppError::bad_request(format!("{field} must be between 1 and {max}"))),
    }
}

#[utoipa::path(
    post,
    path = "/invites",
    operation_id = "createInvite",
    tag = "Invites",
    summary = r#"Create an invitation"#,
    description = r#"A link to send to someone so they create their account. `uses`: sign-ups it allows, 1 to 20 (default 1); `days`: how long it lasts, 1 to 30 (default 7). At most 20 active invitations (sign-ups left, not expired) per person. The new account remembers who invited it (shown to the operator with the reports)."#,
    responses(
        (status = 201, description = r#"Created."#, body = crate::invites::InviteDto),
        (status = 400, description = r#"`bad_request`: `uses` or `days` out of bounds, or 20 active invitations already."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn create(State(state): State<AppState>, auth: AuthUser, Json(req): Json<CreateInviteReq>) -> AppResult<(StatusCode, Json<InviteDto>)> {
    let uses = bounded(req.uses, DEFAULT_USES, MAX_USES, "uses")?;
    let days = bounded(req.days, DEFAULT_DAYS, MAX_DAYS, "days")?;
    let mut tx = state.db.begin().await?;
    // My row locked: two requests at once cannot both pass the limit, and an account being deleted (`delete_account`
    // locks it too) gets no invitation once its deletion is committed.
    let alive: Option<i32> = sqlx::query_scalar("SELECT 1 FROM users WHERE id = $1 AND deleted_at IS NULL FOR UPDATE")
        .bind(auth.user_id)
        .fetch_optional(&mut *tx)
        .await?;
    if alive.is_none() {
        return Err(AppError::new(ErrorCode::InvalidCredentials, "account deleted"));
    }
    let active: i64 = sqlx::query_scalar(&format!("SELECT count(*) FROM invites WHERE created_by = $1 AND {ACTIVE}"))
        .bind(auth.user_id)
        .fetch_one(&mut *tx)
        .await?;
    if active >= MAX_ACTIVE {
        return Err(AppError::bad_request(format!("too many active invitations (at most {MAX_ACTIVE})")));
    }
    let code = crate::auth::create_invite(&mut *tx, Some(auth.user_id), uses, i64::from(days)).await?;
    let invite = sqlx::query_as::<_, InviteDto>("SELECT code, uses_left, expires_at, created_at FROM invites WHERE code = $1")
        .bind(&code)
        .fetch_one(&mut *tx)
        .await?;
    tx.commit().await?;
    Ok((StatusCode::CREATED, Json(with_link(&state, invite))))
}

#[utoipa::path(
    get,
    path = "/invites",
    operation_id = "listInvites",
    tag = "Invites",
    summary = r#"My invitations"#,
    description = r#"My active invitations (sign-ups left, not expired), the most recent first."#,
    responses(
        (status = 200, description = r#"The list."#, body = crate::invites::InviteList),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn list(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<InviteList>> {
    let rows = sqlx::query_as::<_, InviteDto>(&format!(
        "SELECT code, uses_left, expires_at, created_at FROM invites WHERE created_by = $1 AND {ACTIVE}
         ORDER BY created_at DESC, code"
    ))
    .bind(auth.user_id)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(InviteList { invites: rows.into_iter().map(|row| with_link(&state, row)).collect() }))
}

#[utoipa::path(
    delete,
    path = "/invites/{code}",
    operation_id = "revokeInvite",
    tag = "Invites",
    summary = r#"Withdraw an invitation"#,
    description = r#"The link stops working at once. The accounts already made with it stay."#,
    params(
        ("code", description = r#"The invitation's code."#),
    ),
    responses(
        (status = 204, description = r#"Withdrawn."#),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: no invitation of mine with this code."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn revoke(State(state): State<AppState>, auth: AuthUser, Path(code): Path<String>) -> AppResult<StatusCode> {
    let res = sqlx::query("DELETE FROM invites WHERE code = $1 AND created_by = $2")
        .bind(&code)
        .bind(auth.user_id)
        .execute(&state.db)
        .await?;
    if res.rows_affected() == 0 {
        return Err(AppError::not_found("invitation not found"));
    }
    Ok(StatusCode::NO_CONTENT)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounds_and_defaults() {
        assert_eq!(bounded(None, DEFAULT_USES, MAX_USES, "uses").unwrap(), 1);
        assert_eq!(bounded(None, DEFAULT_DAYS, MAX_DAYS, "days").unwrap(), 7);
        assert_eq!(bounded(Some(20), DEFAULT_USES, MAX_USES, "uses").unwrap(), 20);
        assert!(bounded(Some(0), DEFAULT_USES, MAX_USES, "uses").is_err());
        assert!(bounded(Some(21), DEFAULT_USES, MAX_USES, "uses").is_err());
        assert!(bounded(Some(31), DEFAULT_DAYS, MAX_DAYS, "days").is_err());
        assert!(bounded(Some(-1), DEFAULT_DAYS, MAX_DAYS, "days").is_err());
    }
}
