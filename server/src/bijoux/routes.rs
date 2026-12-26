//! `POST /bijoux`, `GET /bijoux`, `GET /bijoux/{id}`, `POST /bijoux/{id}/share`, `PUT /bijoux/{id}/response`,
//! `POST /bijoux/{id}/invitations`, `DELETE /bijoux/{id}/invitations/{user_id}`, `PATCH /bijoux/{id}`, `POST /bijoux/{id}/cancel`,
//! `GET /conversations/{id}/bijoux`.

use axum::{
    extract::{Path, Query, State},
    http::StatusCode,
    Json,
};
use base64::Engine;
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::PgConnection;
use time::{format_description::well_known::Rfc3339, OffsetDateTime};
use uuid::Uuid;

use super::{
    cards::{self, CardHeader},
    discussion, notify, rules,
    store::{self, BijouRow},
    text,
    BijouDto, Status,
};
use crate::{
    auth::extractor::AuthUser,
    authz, conversations,
    db::is_unique_violation,
    dto::{double_option, MessageDto, BOT_USER_ID},
    error::{AppError, AppResult, ErrorCode},
    events::{self, EventType},
    messages,
    state::AppState,
};

pub const MAX_CLIENT_ID_CHARS: usize = 64;
/// Most people invited in one call (`invite_user_ids`, `user_ids`).
pub const MAX_INVITES: usize = 200;
/// Bijoux per page of `GET /bijoux`.
pub const PAGE_SIZE: usize = 50;

/// The Bijoux `b` the user `$1` sees: public, or they have an answer (any, « Non » included), or they organize it.
const VISIBLE_TO_1: &str = "(b.visibility = 'public'
     OR EXISTS (SELECT 1 FROM bijou_responses r WHERE r.bijou_id = b.id AND r.user_id = $1)
     OR EXISTS (SELECT 1 FROM members m WHERE m.conversation_id = b.conversation_id AND m.user_id = $1 AND m.role = 'admin'))";

#[derive(Deserialize, utoipa::ToSchema)]
pub struct CreateBijouReq {
    pub client_id: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub description: Option<String>,
    #[serde(default)]
    pub location: Option<String>,
    #[serde(default, with = "time::serde::rfc3339::option")]
    pub starts_at: Option<OffsetDateTime>,
    #[serde(default, with = "time::serde::rfc3339::option")]
    pub ends_at: Option<OffsetDateTime>,
    #[serde(default)]
    pub banner_media_id: Option<Uuid>,
    /// `private` (default) or `public`.
    #[serde(default)]
    pub visibility: Option<String>,
    #[serde(default)]
    pub guests_can_invite: bool,
    /// The conversation the Bijou is created from (its card is posted there).
    #[serde(default)]
    pub origin_conversation_id: Option<Uuid>,
    #[serde(default)]
    pub invite_user_ids: Vec<Uuid>,
    /// Also invite every human of the origin conversation.
    #[serde(default)]
    pub invite_origin_members: bool,
    /// The suggestion this Bijou comes from (« Et si on en faisait un Bijou ? »).
    #[serde(default)]
    pub suggestion_id: Option<Uuid>,
}

fn check_invite_count(ids: &[Uuid]) -> AppResult<()> {
    if ids.len() > MAX_INVITES {
        return Err(AppError::bad_request(format!("at most {MAX_INVITES} people per invitation")));
    }
    Ok(())
}

fn validate_visibility(value: Option<&str>) -> AppResult<&'static str> {
    match value.unwrap_or("private") {
        "private" => Ok("private"),
        "public" => Ok("public"),
        _ => Err(AppError::bad_request("visibility must be private or public")),
    }
}

async fn by_client_id(conn: &mut PgConnection, creator: Uuid, client_id: &str) -> AppResult<Option<Uuid>> {
    Ok(sqlx::query_scalar("SELECT id FROM bijoux WHERE created_by = $1 AND client_id = $2")
        .bind(creator)
        .bind(client_id)
        .fetch_optional(conn)
        .await?)
}

/// A retried creation: the Bijou made the first time, 200.
async fn replay(state: &AppState, id: Uuid, creator: Uuid) -> AppResult<(StatusCode, Json<BijouDto>)> {
    let mut conn = state.db.acquire().await?;
    let dto = store::dto(&mut conn, id, creator).await?.ok_or_else(|| AppError::not_found("no bijou with this id"))?;
    Ok((StatusCode::OK, Json(dto)))
}

/// The people to invite: the ids asked for (unknown: 400) and, on request, the humans of the origin
/// conversation. Only live humans, never the creator nor someone who blocked them, each once.
async fn invitees(conn: &mut PgConnection, creator: Uuid, req: &CreateBijouReq) -> AppResult<Vec<Uuid>> {
    let known: Vec<(Uuid, bool)> = sqlx::query_as("SELECT id, kind = 'human' AND deleted_at IS NULL FROM users WHERE id = ANY($1)")
        .bind(&req.invite_user_ids)
        .fetch_all(&mut *conn)
        .await?;
    if let Some(unknown) = req.invite_user_ids.iter().find(|id| !known.iter().any(|(k, _)| k == *id)) {
        return Err(AppError::bad_request(format!("unknown user {unknown}")));
    }
    let mut out: Vec<Uuid> =
        req.invite_user_ids.iter().copied().filter(|id| known.iter().any(|(k, human)| k == id && *human)).collect();
    if let (true, Some(origin)) = (req.invite_origin_members, req.origin_conversation_id) {
        let members: Vec<Uuid> = sqlx::query_scalar(
            "SELECT m.user_id FROM members m JOIN users u ON u.id = m.user_id
             WHERE m.conversation_id = $1 AND u.kind = 'human' AND u.deleted_at IS NULL
             ORDER BY m.joined_at, m.user_id",
        )
        .bind(origin)
        .fetch_all(&mut *conn)
        .await?;
        out.extend(members);
    }
    // Whoever blocked the creator is left out, silently (#3).
    seen_and_not_blocking(conn, creator, &mut out).await?;
    Ok(out)
}

/// Keeps each id once, never `me` nor someone who blocked `me`.
async fn seen_and_not_blocking(conn: &mut PgConnection, me: Uuid, ids: &mut Vec<Uuid>) -> AppResult<()> {
    let blockers = crate::moderation::blockers_of(&mut *conn, me).await?;
    let mut seen = std::collections::HashSet::from([me]);
    ids.retain(|id| !blockers.contains(id) && seen.insert(*id));
    Ok(())
}

/// `POST /bijoux`: the Bijou, its discussion (the creator is its owner and goes) and the invitations, in one
/// transaction. A `client_id` already used by this creator answers 200 with that Bijou.
#[utoipa::path(
    post,
    path = "/bijoux",
    operation_id = "createBijou",
    tag = "Bijoux",
    summary = r#"Create a Bijou"#,
    description = r#"Creates the event, its discussion (a group I own), my « going » answer, the invitations (200 at most; people who blocked me are left out, silently), then its card in `origin_conversation_id`. Title 1 to 80 characters, start between now and 2 years ahead, end 7 days later at most, place 200 and description 2000 characters at most."#,
    responses(
        (status = 200, description = r#"This `client_id` was used already."#, body = crate::bijoux::BijouDto),
        (status = 201, description = r#"Created."#, body = crate::bijoux::BijouDto),
        (status = 400, description = r#"`bad_request`."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: the origin conversation; `blocked`: the origin is a direct conversation where one of us blocked the other."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn create(State(state): State<AppState>, auth: AuthUser, Json(req): Json<CreateBijouReq>) -> AppResult<(StatusCode, Json<BijouDto>)> {
    let me = auth.user_id;
    let mut req = req;
    req.client_id = req.client_id.trim().to_string();
    let n = req.client_id.chars().count();
    if n == 0 || n > MAX_CLIENT_ID_CHARS {
        return Err(AppError::bad_request(format!("client_id must be 1 to {MAX_CLIENT_ID_CHARS} characters")));
    }
    check_invite_count(&req.invite_user_ids)?;
    // The connection goes back to the pool before `replay` takes one.
    let existing = {
        let mut conn = state.db.acquire().await?;
        by_client_id(&mut conn, me, &req.client_id).await?
    };
    if let Some(id) = existing {
        return replay(&state, id, me).await;
    }
    let input = rules::BijouInput {
        title: &req.title,
        description: req.description.as_deref(),
        location: req.location.as_deref(),
        starts_at: req.starts_at,
        ends_at: req.ends_at,
    };
    let valid = rules::validate(&input, OffsetDateTime::now_utc()).map_err(AppError::bad_request)?;
    let visibility = validate_visibility(req.visibility.as_deref())?;
    if let Some(origin) = req.origin_conversation_id {
        authz::require_member(&state.db, origin, me).await?;
        crate::moderation::require_not_blocked_in(&state.db, origin, me).await?;
    }

    let mut tx = events::begin(&state.db).await?;
    // A retry that overlapped the first call: the winner has committed by now (we hold the lock).
    if let Some(id) = by_client_id(&mut tx, me, &req.client_id).await? {
        tx.rollback().await?;
        return replay(&state, id, me).await;
    }
    if let Some(suggestion) = req.suggestion_id {
        super::suggestions::use_in(&mut tx, suggestion, me).await?;
    }
    if let Some(banner) = req.banner_media_id {
        authz::require_own_still_media(&mut tx, banner, me).await?;
    }
    let invited = invitees(&mut tx, me, &req).await?;
    let conversation_id = discussion::create(&mut tx, me, &valid, req.banner_media_id).await?;
    let inserted = sqlx::query_as::<_, BijouRow>(
        "INSERT INTO bijoux (id, conversation_id, origin_conversation_id, owner_id, created_by, client_id, title, description,
                             location, starts_at, ends_at, banner_media_id, visibility, guests_can_invite)
         VALUES ($1, $2, $3, $4, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)
         RETURNING *",
    )
    .bind(Uuid::new_v4())
    .bind(conversation_id)
    .bind(req.origin_conversation_id)
    .bind(me)
    .bind(&req.client_id)
    .bind(&valid.title)
    .bind(&valid.description)
    .bind(&valid.location)
    .bind(valid.starts_at)
    .bind(valid.ends_at)
    .bind(req.banner_media_id)
    .bind(visibility)
    .bind(req.guests_can_invite)
    .fetch_one(&mut *tx)
    .await;
    let row = match inserted {
        Ok(row) => row,
        Err(e) if is_unique_violation(&e) => {
            // Concurrent duplicate of the same client_id: roll back and answer with the winner.
            tx.rollback().await?;
            let winner = {
                let mut conn = state.db.acquire().await?;
                by_client_id(&mut conn, me, &req.client_id).await?
            };
            let id = winner.ok_or_else(|| AppError::internal("duplicate client_id but no existing bijou"))?;
            return replay(&state, id, me).await;
        }
        Err(e) => return Err(e.into()),
    };
    // The discussion was announced before the Bijou existed: announce it again with its `bijou_id`.
    let conversation = conversations::fetch_conversation(&mut tx, conversation_id).await?;
    events::emit(&mut tx, Some(conversation_id), EventType::ConversationUpdated, &json!({ "conversation": conversation })).await?;
    // The creator is already the discussion's admin: their answer only.
    sqlx::query("INSERT INTO bijou_responses (bijou_id, user_id, status) VALUES ($1, $2, $3)")
        .bind(row.id)
        .bind(me)
        .bind(Status::Going.as_str())
        .execute(&mut *tx)
        .await?;
    for user in &invited {
        store::set_response(&mut tx, &row, *user, Some(Status::Invited), Some(me)).await?;
    }
    store::changed(&mut tx, &row, &[]).await?;
    let audience = store::audience(&mut tx, &row).await?;
    let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(me).fetch_one(&mut *tx).await?;
    tx.commit().await?;
    store::poke(&state, &row, &audience);
    if req.suggestion_id.is_some() {
        events::poke_users(&state, &[me]);
    }
    notify::invited(&state, &name, &row.title, row.starts_at, row.id, invited.clone());
    if let Some(origin) = row.origin_conversation_id {
        // The Bijou exists either way: a card that could not be posted is only logged.
        if let Err(error) = cards::post_card(&state, &row, origin, me, CardHeader::Created, None, invited).await {
            tracing::warn!(?error, bijou_id = %row.id, "origin card not posted");
        }
    }
    let mut conn = state.db.acquire().await?;
    let dto = store::dto(&mut conn, row.id, me).await?.ok_or_else(|| AppError::internal("new bijou not visible to its creator"))?;
    Ok((StatusCode::CREATED, Json(dto)))
}

#[derive(Deserialize, utoipa::IntoParams)]
#[into_params(parameter_in = Query)]
pub struct ListQuery {
    /// `upcoming` (default) or `past`.
    #[serde(default)]
    pub when: Option<String>,
    /// The `next` of the previous page.
    #[serde(default)]
    pub before: Option<String>,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct BijouPage {
    pub bijoux: Vec<BijouDto>,
    #[schema(required = true)]
    pub next: Option<String>,
}

fn encode_cursor(starts_at: OffsetDateTime, id: Uuid) -> AppResult<String> {
    let at = starts_at.format(&Rfc3339).map_err(AppError::internal)?;
    Ok(base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(format!("{at}|{id}")))
}

fn decode_cursor(cursor: &str) -> Option<(OffsetDateTime, Uuid)> {
    let bytes = base64::engine::general_purpose::URL_SAFE_NO_PAD.decode(cursor).ok()?;
    let text = String::from_utf8(bytes).ok()?;
    let (at, id) = text.split_once('|')?;
    Some((OffsetDateTime::parse(at, &Rfc3339).ok()?, id.parse().ok()?))
}

/// `GET /bijoux`: the Bijoux I see, upcoming by start (soonest first) or past (latest first), 50 per page.
#[utoipa::path(
    get,
    path = "/bijoux",
    operation_id = "listBijoux",
    tag = "Bijoux",
    summary = r#"My Bijoux"#,
    description = r#"The ones I see: public, or private with an answer of mine. 50 a page. `upcoming`: soonest first; `past`: latest first."#,
    params(ListQuery),
    responses(
        (status = 200, description = r#"A page."#, body = crate::bijoux::routes::BijouPage),
        (status = 400, description = r#"`bad_request`: unknown `when`, an invalid cursor."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn list(State(state): State<AppState>, auth: AuthUser, Query(q): Query<ListQuery>) -> AppResult<Json<BijouPage>> {
    let upcoming = match q.when.as_deref().unwrap_or("upcoming") {
        "upcoming" => true,
        "past" => false,
        _ => return Err(AppError::bad_request("when must be upcoming or past")),
    };
    let cursor = match q.before.as_deref() {
        Some(c) => Some(decode_cursor(c).ok_or_else(|| AppError::bad_request("invalid cursor"))?),
        None => None,
    };
    let (op, order) = if upcoming { (">", "ASC") } else { ("<", "DESC") };
    let rows: Vec<(Uuid, OffsetDateTime)> = sqlx::query_as(&format!(
        "SELECT b.id, b.starts_at FROM bijoux b
         WHERE {VISIBLE_TO_1}
           AND (COALESCE(b.ends_at, b.starts_at + make_interval(secs => $2)) > now()) = $3
           AND ($4::timestamptz IS NULL OR (b.starts_at, b.id) {op} ($4, $5))
         ORDER BY b.starts_at {order}, b.id {order}
         LIMIT $6"
    ))
    .bind(auth.user_id)
    .bind(rules::PAST_AFTER.whole_seconds() as f64)
    .bind(upcoming)
    .bind(cursor.map(|(at, _)| at))
    .bind(cursor.map(|(_, id)| id))
    .bind(PAGE_SIZE as i64 + 1)
    .fetch_all(&state.db)
    .await?;
    let next = match rows.get(PAGE_SIZE - 1) {
        Some((id, at)) if rows.len() > PAGE_SIZE => Some(encode_cursor(*at, *id)?),
        _ => None,
    };
    let mut conn = state.db.acquire().await?;
    let mut bijoux = Vec::with_capacity(rows.len().min(PAGE_SIZE));
    for (id, _) in rows.into_iter().take(PAGE_SIZE) {
        if let Some(dto) = store::dto(&mut conn, id, auth.user_id).await? {
            bijoux.push(dto);
        }
    }
    Ok(Json(BijouPage { bijoux, next }))
}

/// Bijoux of one `GET /conversations/{id}/bijoux`, at most.
pub const MAX_PER_CONVERSATION: i64 = 200;

#[derive(Serialize, utoipa::ToSchema)]
pub struct ConversationBijoux {
    pub bijoux: Vec<BijouDto>,
}

/// `GET /conversations/{id}/bijoux`: the Bijoux created from this conversation that I see (a member of the
/// conversation does not see a private Bijou they are not invited to). Upcoming first, soonest first, then the
/// past ones, latest first; cancelled ones among them, at their date. 403 `not_member` outside the conversation.
#[utoipa::path(
    get,
    path = "/conversations/{id}/bijoux",
    operation_id = "listConversationBijoux",
    tag = "Bijoux",
    summary = r#"The Bijoux of a conversation"#,
    description = r#"The Bijoux created from this conversation that I see (not a private one I am not invited to): upcoming ones first, soonest first, then past ones, latest first, cancelled ones among them at their date. 200 at most. Only the direct children."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"The Bijoux."#, body = crate::bijoux::routes::ConversationBijoux),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn of_conversation(State(state): State<AppState>, auth: AuthUser, Path(conversation_id): Path<Uuid>) -> AppResult<Json<ConversationBijoux>> {
    authz::require_member(&state.db, conversation_id, auth.user_id).await?;
    let ids: Vec<Uuid> = sqlx::query_scalar(&format!(
        "SELECT b.id FROM bijoux b
         WHERE b.origin_conversation_id = $2 AND {VISIBLE_TO_1}
         ORDER BY (COALESCE(b.ends_at, b.starts_at + make_interval(secs => $3)) > now()) DESC,
                  CASE WHEN COALESCE(b.ends_at, b.starts_at + make_interval(secs => $3)) > now() THEN b.starts_at END ASC,
                  b.starts_at DESC, b.id
         LIMIT $4"
    ))
    .bind(auth.user_id)
    .bind(conversation_id)
    .bind(rules::PAST_AFTER.whole_seconds() as f64)
    .bind(MAX_PER_CONVERSATION)
    .fetch_all(&state.db)
    .await?;
    let mut conn = state.db.acquire().await?;
    let mut bijoux = Vec::with_capacity(ids.len());
    for id in ids {
        if let Some(dto) = store::dto(&mut conn, id, auth.user_id).await? {
            bijoux.push(dto);
        }
    }
    Ok(Json(ConversationBijoux { bijoux }))
}

/// `GET /bijoux/{id}`: 404 when I may not see it, as for an unknown id.
#[utoipa::path(
    get,
    path = "/bijoux/{id}",
    operation_id = "getBijou",
    tag = "Bijoux",
    summary = r#"A Bijou"#,
    description = r#"A Bijou hidden from me (private, without an invitation) answers 404 on all its routes."#,
    params(
        ("id", description = r#"Id of the Bijou."#),
    ),
    responses(
        (status = 200, description = r#"The Bijou."#, body = crate::bijoux::BijouDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: unknown or hidden."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn get(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<Json<BijouDto>> {
    let mut conn = state.db.acquire().await?;
    store::dto(&mut conn, id, auth.user_id).await?.map(Json).ok_or_else(|| AppError::not_found("no bijou with this id"))
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct ShareReq {
    pub conversation_id: Uuid,
    pub client_id: String,
    /// Also invite the humans of the conversation who have no answer yet (private Bijou only).
    #[serde(default)]
    pub invite_members: bool,
}

/// `POST /bijoux/{id}/share`: posts the card in a conversation I am in, if I may invite. 201, or 200 with the
/// card already posted under this `client_id`.
#[utoipa::path(
    post,
    path = "/bijoux/{id}/share",
    operation_id = "shareBijou",
    tag = "Bijoux",
    summary = r#"Share a Bijou in a conversation"#,
    description = r#"Posts its card, when I may invite. With `invite_members`, people who blocked me are not invited, silently."#,
    params(
        ("id", description = r#"Id of the Bijou."#),
    ),
    responses(
        (status = 200, description = r#"This `client_id` was used already."#, body = crate::dto::MessageDto),
        (status = 201, description = r#"The card."#, body = crate::dto::MessageDto),
        (status = 400, description = r#"`bad_request`: into its own discussion."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `forbidden`; `blocked`: a direct conversation where one of us blocked the other."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: unknown or hidden."#, body = crate::error::ErrorBody),
        (status = 409, description = r#"`bijou_closed`: cancelled or over."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn share(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
    Json(req): Json<ShareReq>,
) -> AppResult<(StatusCode, Json<MessageDto>)> {
    let me = auth.user_id;
    let client_id = req.client_id.trim().to_string();
    let n = client_id.chars().count();
    if n == 0 || n > MAX_CLIENT_ID_CHARS {
        return Err(AppError::bad_request(format!("client_id must be 1 to {MAX_CLIENT_ID_CHARS} characters")));
    }
    if let Some(message) = messages::find_by_client_id(&state.db, me, &client_id).await? {
        return reader_card(&state, me, message, false).await;
    }

    let mut tx = events::begin(&state.db).await?;
    let row = store::lock(&mut tx, id).await?.ok_or_else(|| AppError::not_found("no bijou with this id"))?;
    let viewer = store::viewer(&mut tx, &row, me).await?;
    if !rules::can_see(row.is_public(), &viewer) {
        return Err(AppError::not_found("no bijou with this id"));
    }
    // On the transaction: a second pool connection under the global lock could starve the pool.
    authz::require_member(&mut *tx, req.conversation_id, me).await?;
    crate::moderation::require_not_blocked_in(&mut *tx, req.conversation_id, me).await?;
    if !rules::can_invite(row.is_public(), row.guests_can_invite, &viewer) {
        return Err(AppError::new(ErrorCode::Forbidden, "you may not share this bijou"));
    }
    if req.conversation_id == row.conversation_id {
        return Err(AppError::bad_request("a bijou is not shared in its own discussion"));
    }
    if row.cancelled_at.is_some() || rules::is_past(row.starts_at, row.ends_at, OffsetDateTime::now_utc()) {
        return Err(AppError::new(ErrorCode::BijouClosed, "this bijou is cancelled or over"));
    }
    let mut invited = Vec::new();
    if req.invite_members && !row.is_public() {
        let newcomers: Vec<Uuid> = sqlx::query_scalar(
            "SELECT m.user_id FROM members m JOIN users u ON u.id = m.user_id
             WHERE m.conversation_id = $1 AND u.kind = 'human' AND u.deleted_at IS NULL
               AND NOT EXISTS (SELECT 1 FROM bijou_responses r WHERE r.bijou_id = $2 AND r.user_id = m.user_id)
               AND NOT EXISTS (SELECT 1 FROM blocks b WHERE b.blocker_id = m.user_id AND b.blocked_id = $3)
             ORDER BY m.joined_at, m.user_id",
        )
        .bind(req.conversation_id)
        .bind(row.id)
        .bind(me)
        .fetch_all(&mut *tx)
        .await?;
        for user in newcomers {
            store::set_response(&mut tx, &row, user, Some(Status::Invited), Some(me)).await?;
            invited.push(user);
        }
    }
    let mut name = String::new();
    if !invited.is_empty() {
        store::changed(&mut tx, &row, &[]).await?;
        name = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(me).fetch_one(&mut *tx).await?;
    }
    let audience = store::audience(&mut tx, &row).await?;
    tx.commit().await?;
    if !invited.is_empty() {
        store::poke(&state, &row, &audience);
        notify::invited(&state, &name, &row.title, row.starts_at, row.id, invited.clone());
    }
    let (message, created) = cards::post_card(&state, &row, req.conversation_id, me, CardHeader::Shared, Some(client_id), invited).await?;
    reader_card(&state, me, message, created).await
}

/// The card as its sharer reads it: 201 when just posted, else 200.
async fn reader_card(state: &AppState, me: Uuid, message: MessageDto, created: bool) -> AppResult<(StatusCode, Json<MessageDto>)> {
    let mut out = [message];
    cards::attach_for_reader(&state.db, me, &mut out).await?;
    let [message] = out;
    Ok((if created { StatusCode::CREATED } else { StatusCode::OK }, Json(message)))
}

/// Locks the Bijou for a change by `me`: 404 when they may not see it, 409 `bijou_closed` when cancelled or over.
pub(super) async fn lock_open(conn: &mut PgConnection, id: Uuid, me: Uuid) -> AppResult<(BijouRow, rules::Viewer)> {
    let row = store::lock(conn, id).await?.ok_or_else(|| AppError::not_found("no bijou with this id"))?;
    let viewer = store::viewer(conn, &row, me).await?;
    if !rules::can_see(row.is_public(), &viewer) {
        return Err(AppError::not_found("no bijou with this id"));
    }
    if row.cancelled_at.is_some() || rules::is_past(row.starts_at, row.ends_at, OffsetDateTime::now_utc()) {
        return Err(AppError::new(ErrorCode::BijouClosed, "this bijou is cancelled or over"));
    }
    Ok((row, viewer))
}

/// After the commit of a change to the Bijou's answers: tell its readers and the conversations showing its cards.
pub(super) async fn announce(state: &AppState, row: &BijouRow, audience: &[Uuid], card_conversations: &[Uuid]) {
    store::poke(state, row, audience);
    events::poke_conversation(state, row.conversation_id).await;
    for conversation in card_conversations {
        events::poke_conversation(state, *conversation).await;
    }
}

/// The tail every change to a Bijou shares, inside its transaction: bump the version, refresh the cards, and
/// name who to poke. Returns (audience, conversations showing a card).
pub(super) async fn touch(conn: &mut events::EventTx, row: &BijouRow) -> AppResult<(Vec<Uuid>, Vec<Uuid>)> {
    store::changed(conn, row, &[]).await?;
    let cards = cards::refresh_cards(conn, row.id).await?;
    let audience = store::audience(conn, row).await?;
    Ok((audience, cards))
}

async fn updated(state: &AppState, id: Uuid, me: Uuid) -> AppResult<Json<BijouDto>> {
    let mut conn = state.db.acquire().await?;
    store::dto(&mut conn, id, me).await?.map(Json).ok_or_else(|| AppError::not_found("no bijou with this id"))
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct ResponseReq {
    /// `going`, `maybe` or `declined`.
    pub status: String,
}

/// `PUT /bijoux/{id}/response`: my answer. `going` and `maybe` join the discussion, `declined` leaves it (an
/// organizer loses the role) with « X a quitté la conversation ». The owner cannot decline. The same answer again
/// changes nothing.
#[utoipa::path(
    put,
    path = "/bijoux/{id}/response",
    operation_id = "respondToBijou",
    tag = "Bijoux",
    summary = r#"Answer a Bijou"#,
    description = r#"`going` and `maybe` put me in the discussion, `declined` takes me out. The owner cannot decline."#,
    params(
        ("id", description = r#"Id of the Bijou."#),
    ),
    responses(
        (status = 200, description = r#"The Bijou."#, body = crate::bijoux::BijouDto),
        (status = 400, description = r#"`bad_request`: an unknown status."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`: the owner declines."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: unknown or hidden."#, body = crate::error::ErrorBody),
        (status = 409, description = r#"`bijou_closed`: cancelled or over."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn respond(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
    Json(req): Json<ResponseReq>,
) -> AppResult<Json<BijouDto>> {
    let me = auth.user_id;
    let status = match Status::parse(&req.status) {
        Some(Status::Invited) | None => return Err(AppError::bad_request("status must be going, maybe or declined")),
        Some(status) => status,
    };
    let mut tx = events::begin(&state.db).await?;
    let (row, viewer) = lock_open(&mut tx, id, me).await?;
    if status == Status::Declined && viewer.owner {
        return Err(AppError::new(ErrorCode::Forbidden, "the owner cannot decline their own bijou"));
    }
    let leaving = status == Status::Declined
        && sqlx::query_scalar::<_, bool>("SELECT EXISTS (SELECT 1 FROM members WHERE conversation_id = $1 AND user_id = $2)")
            .bind(row.conversation_id)
            .bind(me)
            .fetch_one(&mut *tx)
            .await?;
    if !store::set_response(&mut tx, &row, me, Some(status), None).await? {
        tx.rollback().await?;
        return updated(&state, id, me).await;
    }
    if leaving {
        // A discreet line for those who stay, never pushed, like the one of joining: « Non » then « Je participe »
        // reads as a round trip, not as a second « a rejoint ».
        let name = display_name(&mut tx, me).await?;
        messages::insert_system_message(&mut tx, row.conversation_id, me, &messages::left_body(&name)).await?;
    }
    let (audience, cards) = touch(&mut tx, &row).await?;
    tx.commit().await?;
    announce(&state, &row, &audience, &cards).await;
    if status == Status::Declined {
        discussion::recompute_king(&state, row.conversation_id).await;
    }
    updated(&state, id, me).await
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct InviteReq {
    #[serde(default)]
    pub user_ids: Vec<Uuid>,
}

/// `POST /bijoux/{id}/invitations`: invites people who have no answer yet (anyone with a row, « Non » included,
/// is left alone). The AI, bije_app and deleted accounts are ignored.
#[utoipa::path(
    post,
    path = "/bijoux/{id}/invitations",
    operation_id = "inviteToBijou",
    tag = "Bijoux",
    summary = r#"Invite"#,
    description = r#"The organizers; for a public Bijou, whoever sees it; for a private one, the guests who did not answer no, when `guests_can_invite`. 200 people at most; someone who already answered, no included, is not invited again, nor is someone who blocked me (silently)."#,
    params(
        ("id", description = r#"Id of the Bijou."#),
    ),
    responses(
        (status = 200, description = r#"The Bijou."#, body = crate::bijoux::BijouDto),
        (status = 400, description = r#"`bad_request`: an unknown user, too many people."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: unknown or hidden."#, body = crate::error::ErrorBody),
        (status = 409, description = r#"`bijou_closed`: cancelled or over."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn invite(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
    Json(req): Json<InviteReq>,
) -> AppResult<Json<BijouDto>> {
    let me = auth.user_id;
    check_invite_count(&req.user_ids)?;
    let mut tx = events::begin(&state.db).await?;
    let (row, viewer) = lock_open(&mut tx, id, me).await?;
    if !rules::can_invite(row.is_public(), row.guests_can_invite, &viewer) {
        return Err(AppError::new(ErrorCode::Forbidden, "you may not invite to this bijou"));
    }
    let known: Vec<(Uuid, bool)> = sqlx::query_as(
        "SELECT id, kind = 'human' AND deleted_at IS NULL FROM users WHERE id = ANY($1)",
    )
    .bind(&req.user_ids)
    .fetch_all(&mut *tx)
    .await?;
    if let Some(unknown) = req.user_ids.iter().find(|id| !known.iter().any(|(k, _)| k == *id)) {
        return Err(AppError::bad_request(format!("unknown user {unknown}")));
    }
    let mut people: Vec<Uuid> = req.user_ids.iter().copied().filter(|u| known.iter().any(|(k, human)| k == u && *human)).collect();
    // Someone who blocked me is left out, silently (#3).
    let blockers = crate::moderation::blockers_of(&mut *tx, me).await?;
    let mut seen = std::collections::HashSet::new();
    people.retain(|u| !blockers.contains(u) && seen.insert(*u));
    let mut invited = Vec::new();
    for user in people {
        let has_row: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM bijou_responses WHERE bijou_id = $1 AND user_id = $2)")
            .bind(row.id)
            .bind(user)
            .fetch_one(&mut *tx)
            .await?;
        if !has_row && store::set_response(&mut tx, &row, user, Some(Status::Invited), Some(me)).await? {
            invited.push(user);
        }
    }
    if invited.is_empty() {
        tx.rollback().await?;
        return updated(&state, id, me).await;
    }
    let (audience, cards) = touch(&mut tx, &row).await?;
    let name = display_name(&mut tx, me).await?;
    tx.commit().await?;
    announce(&state, &row, &audience, &cards).await;
    notify::invited(&state, &name, &row.title, row.starts_at, row.id, invited);
    updated(&state, id, me).await
}

/// `DELETE /bijoux/{id}/invitations/{user_id}` (#271): an organizer uninvites someone with an answer row, as
/// removing them from the discussion does. Never the owner nor the AI (403); no answer to take back: 404.
#[utoipa::path(
    delete,
    path = "/bijoux/{id}/invitations/{user_id}",
    operation_id = "uninviteFromBijou",
    tag = "Bijoux",
    summary = r#"Uninvite"#,
    description = r#"The organizers. Private Bijou: the person no longer sees it; public: their answer becomes `declined`. Never the owner nor the AI."#,
    params(
        ("id", description = r#"Id of the Bijou."#),
        ("user_id", description = r#"Id of the person."#),
    ),
    responses(
        (status = 200, description = r#"The Bijou."#, body = crate::bijoux::BijouDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: a hidden Bijou, or someone without an answer."#, body = crate::error::ErrorBody),
        (status = 409, description = r#"`bijou_closed`: cancelled or over."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn uninvite(
    State(state): State<AppState>,
    auth: AuthUser,
    Path((id, user)): Path<(Uuid, Uuid)>,
) -> AppResult<Json<BijouDto>> {
    let me = auth.user_id;
    let mut tx = events::begin(&state.db).await?;
    let (row, viewer) = lock_open(&mut tx, id, me).await?;
    if !viewer.organizer {
        return Err(AppError::new(ErrorCode::Forbidden, "only an organizer uninvites"));
    }
    if user == row.owner_id || user == BOT_USER_ID {
        return Err(AppError::new(ErrorCode::Forbidden, "the owner and the AI cannot be uninvited"));
    }
    let done = discussion::uninvite(&mut tx, &row, me, user).await?.ok_or_else(|| AppError::not_found("no invitation to take back"))?;
    tx.commit().await?;
    discussion::uninvited(&state, &row, done).await;
    updated(&state, id, me).await
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct UpdateBijouReq {
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default, deserialize_with = "double_option")]
    pub description: Option<Option<String>>,
    #[serde(default, deserialize_with = "double_option")]
    pub location: Option<Option<String>>,
    #[serde(default, with = "time::serde::rfc3339::option")]
    pub starts_at: Option<OffsetDateTime>,
    #[serde(default, deserialize_with = "double_option_time")]
    pub ends_at: Option<Option<OffsetDateTime>>,
    #[serde(default, deserialize_with = "double_option")]
    pub banner_media_id: Option<Option<Uuid>>,
    /// `private` or `public`.
    #[serde(default)]
    pub visibility: Option<String>,
    #[serde(default)]
    pub guests_can_invite: Option<bool>,
}

fn double_option_time<'de, D: serde::Deserializer<'de>>(de: D) -> Result<Option<Option<OffsetDateTime>>, D::Error> {
    time::serde::rfc3339::option::deserialize(de).map(Some)
}

/// Microsecond precision, as Postgres stores it: a start sent back unchanged is not a change.
fn micros(at: OffsetDateTime) -> OffsetDateTime {
    at.replace_nanosecond(at.nanosecond() / 1000 * 1000).unwrap_or(at)
}

pub(super) async fn display_name(conn: &mut PgConnection, user: Uuid) -> AppResult<String> {
    Ok(sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(user).fetch_one(conn).await?)
}

/// A system line by `actor` in the discussion, never notified, read for them if they were caught up.
pub(super) async fn post_line(conn: &mut events::EventTx, row: &BijouRow, actor: Uuid, body: &str) -> AppResult<()> {
    let line = messages::insert_system_message(conn, row.conversation_id, actor, body).await?;
    messages::advance_read_if_caught_up(conn, row.conversation_id, actor, line.seq).await?;
    Ok(())
}

/// Who hears about a change or a cancellation: everyone with an answer but « Non », except `actor`.
pub(crate) async fn concerned(conn: &mut PgConnection, row: &BijouRow, actor: Uuid) -> AppResult<Vec<Uuid>> {
    Ok(sqlx::query_scalar("SELECT user_id FROM bijou_responses WHERE bijou_id = $1 AND status <> 'declined' AND user_id <> $2")
        .bind(row.id)
        .bind(actor)
        .fetch_all(conn)
        .await?)
}

/// `PATCH /bijoux/{id}`: an organizer edits. A new start or place is announced in the discussion and notified, a
/// new start re-arms the reminders; title, description and banner only follow into the discussion. The start is
/// validated only when it changes (a started Bijou keeps its start).
#[utoipa::path(
    patch,
    path = "/bijoux/{id}",
    operation_id = "updateBijou",
    tag = "Bijoux",
    summary = r#"Edit a Bijou"#,
    description = r#"The organizers. An absent field is unchanged; `null` clears the description, place, end or banner. A new time or place is written in the discussion and notified to the guests. A Bijou hidden from me (private, without an invitation) answers 404 on all its routes."#,
    params(
        ("id", description = r#"Id of the Bijou."#),
    ),
    responses(
        (status = 200, description = r#"The Bijou."#, body = crate::bijoux::BijouDto),
        (status = 400, description = r#"`bad_request`."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`: not an organizer."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: unknown or hidden."#, body = crate::error::ErrorBody),
        (status = 409, description = r#"`bijou_closed`: cancelled or over."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn update(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
    Json(req): Json<UpdateBijouReq>,
) -> AppResult<Json<BijouDto>> {
    let me = auth.user_id;
    let mut tx = events::begin(&state.db).await?;
    let (row, viewer) = lock_open(&mut tx, id, me).await?;
    if !viewer.organizer {
        return Err(AppError::new(ErrorCode::Forbidden, "only an organizer edits this bijou"));
    }
    let title = req.title.as_deref().unwrap_or(&row.title);
    let description = req.description.as_ref().map_or(row.description.as_deref(), |d| d.as_deref());
    let location = req.location.as_ref().map_or(row.location.as_deref(), |l| l.as_deref());
    let starts_at = req.starts_at.map(micros).unwrap_or(row.starts_at);
    let ends_at = req.ends_at.map_or(row.ends_at, |e| e.map(micros));
    let start_moved = starts_at != row.starts_at;
    let input = rules::BijouInput { title, description, location, starts_at: Some(starts_at), ends_at };
    // An unchanged start may already be behind us: judge it from where it stands.
    let now = OffsetDateTime::now_utc();
    let valid = rules::validate(&input, if start_moved { now } else { now.min(row.starts_at) }).map_err(AppError::bad_request)?;
    let visibility = match req.visibility.as_deref() {
        Some(v) => validate_visibility(Some(v))?,
        None if row.is_public() => "public",
        None => "private",
    };
    let banner = req.banner_media_id.unwrap_or(row.banner_media_id);
    if banner != row.banner_media_id {
        if let Some(media) = banner {
            authz::require_own_still_media(&mut tx, media, me).await?;
        }
    }
    let guests_can_invite = req.guests_can_invite.unwrap_or(row.guests_can_invite);
    let place_changed = valid.location != row.location;
    let time_changed = start_moved || valid.ends_at != row.ends_at;
    let about_changed = valid.title != row.title || valid.description != row.description || banner != row.banner_media_id;
    let nothing = !place_changed
        && !time_changed
        && !about_changed
        && visibility == row.visibility
        && guests_can_invite == row.guests_can_invite;
    if nothing {
        tx.rollback().await?;
        return updated(&state, id, me).await;
    }
    let row_after = sqlx::query_as::<_, BijouRow>(
        "UPDATE bijoux SET title = $2, description = $3, location = $4, starts_at = $5, ends_at = $6, banner_media_id = $7,
                           visibility = $8, guests_can_invite = $9,
                           eve_reminded_at = CASE WHEN $10 THEN NULL ELSE eve_reminded_at END,
                           soon_reminded_at = CASE WHEN $10 THEN NULL ELSE soon_reminded_at END
         WHERE id = $1 RETURNING *",
    )
    .bind(row.id)
    .bind(&valid.title)
    .bind(&valid.description)
    .bind(&valid.location)
    .bind(valid.starts_at)
    .bind(valid.ends_at)
    .bind(banner)
    .bind(visibility)
    .bind(guests_can_invite)
    // Only a new start re-arms the reminders: a new end alone would send « Demain » or « Dans 2 h » twice.
    .bind(start_moved)
    .fetch_one(&mut *tx)
    .await?;
    let actor = display_name(&mut tx, me).await?;
    if start_moved {
        post_line(&mut tx, &row_after, me, &text::moved_line(&actor, row_after.starts_at)).await?;
    }
    if place_changed {
        post_line(&mut tx, &row_after, me, &text::place_line(&actor, row_after.location.as_deref())).await?;
    }
    if about_changed {
        discussion::sync_about(&mut tx, &row_after).await?;
    }
    let recipients = if start_moved || place_changed { concerned(&mut tx, &row_after, me).await? } else { Vec::new() };
    // Going private: tell everyone, as for a public Bijou, so those without an answer refetch and get a 404.
    let heard_as = BijouRow { visibility: row.visibility, ..row_after.clone() };
    let (audience, cards) = touch(&mut tx, &heard_as).await?;
    tx.commit().await?;
    announce(&state, &heard_as, &audience, &cards).await;
    notify::changed(
        &state,
        &row_after,
        start_moved.then_some(row_after.starts_at),
        place_changed.then(|| row_after.location.clone()),
        recipients,
    );
    updated(&state, id, me).await
}

/// `POST /bijoux/{id}/cancel`: an organizer cancels. Final: nothing more can be answered or changed.
#[utoipa::path(
    post,
    path = "/bijoux/{id}/cancel",
    operation_id = "cancelBijou",
    tag = "Bijoux",
    summary = r#"Cancel a Bijou"#,
    description = r#"The organizers. For good; the guests are told."#,
    params(
        ("id", description = r#"Id of the Bijou."#),
    ),
    responses(
        (status = 200, description = r#"The cancelled Bijou."#, body = crate::bijoux::BijouDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: unknown or hidden."#, body = crate::error::ErrorBody),
        (status = 409, description = r#"`bijou_closed`: cancelled or over."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn cancel(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<Json<BijouDto>> {
    let me = auth.user_id;
    let mut tx = events::begin(&state.db).await?;
    let (row, viewer) = lock_open(&mut tx, id, me).await?;
    if !viewer.organizer {
        return Err(AppError::new(ErrorCode::Forbidden, "only an organizer cancels this bijou"));
    }
    let row = sqlx::query_as::<_, BijouRow>("UPDATE bijoux SET cancelled_at = now(), cancelled_by = $2 WHERE id = $1 RETURNING *")
        .bind(row.id)
        .bind(me)
        .fetch_one(&mut *tx)
        .await?;
    let actor = display_name(&mut tx, me).await?;
    post_line(&mut tx, &row, me, &text::cancelled_line(&actor)).await?;
    let recipients = concerned(&mut tx, &row, me).await?;
    let (audience, cards) = touch(&mut tx, &row).await?;
    tx.commit().await?;
    announce(&state, &row, &audience, &cards).await;
    notify::cancelled(&state, &row, recipients);
    updated(&state, id, me).await
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cursors_round_trip_and_garbage_is_refused() {
        let at = OffsetDateTime::parse("2026-10-24T19:00:00.123456Z", &Rfc3339).unwrap();
        let id = Uuid::new_v4();
        assert_eq!(decode_cursor(&encode_cursor(at, id).unwrap()), Some((at, id)));
        assert_eq!(decode_cursor("nope"), None);
        assert_eq!(decode_cursor(""), None);
    }
}
