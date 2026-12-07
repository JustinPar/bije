//! « Médias, liens et fichiers » of a conversation (spec 2026-10-20-media-links-files-design.md): what was
//! shared in it, newest first, from the whole history (the apps keep only part of it).

use axum::{
    extract::{Path, Query, State},
    Json,
};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    authz,
    dto::{MessageDto, MESSAGE_COLUMNS},
    error::{AppError, AppResult},
    link_preview::extract::first_url,
    messages::{HISTORY_DEFAULT_LIMIT, HISTORY_MAX_LIMIT},
    state::AppState,
};

/// Text messages read at a time while looking for links (`id, seq, body` only).
const LINK_SCAN_BATCH: i64 = 500;
/// Batches read at most by one request of « Liens »: a long run of messages without a link does not hold the
/// request (and the database) for long; `next_before` lets the app go on.
const LINK_SCAN_MAX_BATCHES: usize = 8;

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Tab {
    /// `image` and `video` messages: photos, GIFs, animated pictures and videos.
    Media,
    /// `text` messages with a link (`contract/cases/links.json`).
    Links,
    /// `file` messages.
    Files,
}

impl Tab {
    fn parse(value: &str) -> AppResult<Tab> {
        match value {
            "media" => Ok(Tab::Media),
            "links" => Ok(Tab::Links),
            "files" => Ok(Tab::Files),
            _ => Err(AppError::bad_request("tab must be media, links or files")),
        }
    }
}

#[derive(Deserialize, utoipa::IntoParams)]
#[into_params(parameter_in = Query)]
pub struct SharedQuery {
    /// `media` (photos and GIFs), `links` (text messages with a link) or `files`.
    pub tab: String,
    /// A seq: only older messages. Absent: from the newest.
    #[serde(default)]
    pub before: Option<i64>,
    /// 1 to 100, 50 by default.
    #[serde(default)]
    #[param(minimum = 1, maximum = 100)]
    pub limit: Option<i64>,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct SharedPage {
    /// Newest first; deleted messages are left out.
    pub messages: Vec<MessageDto>,
    /// The `before` of the next page; null: nothing older. A page of « Liens » may hold fewer than `limit`
    /// messages and still have one (the search stops after `LINK_SCAN_MAX_BATCHES` batches).
    #[schema(required = true)]
    pub next_before: Option<i64>,
}

/// `GET /conversations/{id}/shared?tab=media|links|files&before=<seq>&limit=<n>`, members only.
#[utoipa::path(
    get,
    path = "/conversations/{id}/shared",
    operation_id = "listShared",
    tag = "Conversations",
    summary = r#"Media, links and files"#,
    description = r#"From the whole history, newest first. Page with `next_before`, not with the count: a `links` page may be short, even empty, and still have a next one."#,
    params(
        SharedQuery,
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"A page."#, body = crate::shared::SharedPage),
        (status = 400, description = r#"`bad_request`: unknown `tab`, `limit` out of range."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation)."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn list(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Query(q): Query<SharedQuery>) -> AppResult<Json<SharedPage>> {
    authz::require_member(&state.db, id, auth.user_id).await?;
    let tab = Tab::parse(&q.tab)?;
    let limit = q.limit.unwrap_or(HISTORY_DEFAULT_LIMIT);
    if !(1..=HISTORY_MAX_LIMIT).contains(&limit) {
        return Err(AppError::bad_request(format!("limit must be 1 to {HISTORY_MAX_LIMIT}")));
    }
    let before = q.before.unwrap_or(i64::MAX);
    let page = match tab {
        Tab::Media => of_kind(&state.db, id, Kind::Image, before, limit).await?,
        Tab::Files => of_kind(&state.db, id, Kind::File, before, limit).await?,
        Tab::Links => with_links(&state.db, id, before, limit).await?,
    };
    Ok(Json(page))
}

#[derive(Clone, Copy)]
enum Kind {
    Image,
    File,
}

async fn of_kind(db: &sqlx::PgPool, id: Uuid, kind: Kind, before: i64, limit: i64) -> AppResult<SharedPage> {
    // The kind is written in the query, not bound: the planner then knows it falls in the partial index
    // `messages_shared_idx` (`kind IN ('image', 'video', 'file')`), which a parameter does not tell it.
    let kinds = match kind {
        Kind::Image => "('image', 'video')",
        Kind::File => "('file')",
    };
    let messages = sqlx::query_as::<_, MessageDto>(&format!(
        "SELECT {MESSAGE_COLUMNS} FROM messages
         WHERE conversation_id = $1 AND kind IN {kinds} AND deleted_at IS NULL AND seq < $2
         ORDER BY seq DESC LIMIT $3"
    ))
    .bind(id)
    .bind(before)
    .bind(limit)
    .fetch_all(db)
    .await?;
    let next_before = if messages.len() as i64 == limit { messages.last().map(|m| m.seq) } else { None };
    Ok(SharedPage { messages, next_before })
}

/// Text messages whose body holds a link by the clients' rules. SQL keeps the bodies with a scheme
/// (`http://localhost:8080/x`, `https://192.168.1.10/`) or a dot before a letter (every other link:
/// `www.x.fr`, `x.fr/page`), `first_url` decides. Only `id, seq, body` are read while looking, the whole
/// `MESSAGE_COLUMNS` only for the messages kept. At most `LINK_SCAN_MAX_BATCHES` batches per request: past
/// them the page is short, and `next_before` says where the next one starts.
async fn with_links(db: &sqlx::PgPool, id: Uuid, before: i64, limit: i64) -> AppResult<SharedPage> {
    let mut kept: Vec<Uuid> = Vec::new();
    let mut cursor = before;
    let mut next_before = None;
    'scan: for _ in 0..LINK_SCAN_MAX_BATCHES {
        let batch: Vec<(Uuid, i64, String)> = sqlx::query_as(
            "SELECT id, seq, body FROM messages
             WHERE conversation_id = $1 AND kind = 'text' AND deleted_at IS NULL AND seq < $2
               AND (body ~ '\\.[A-Za-z]' OR body ~* 'https?://')
             ORDER BY seq DESC LIMIT $3",
        )
        .bind(id)
        .bind(cursor)
        .bind(LINK_SCAN_BATCH)
        .fetch_all(db)
        .await?;
        let exhausted = (batch.len() as i64) < LINK_SCAN_BATCH;
        for (message_id, seq, body) in batch {
            cursor = seq;
            if first_url(&body).is_some() {
                kept.push(message_id);
                if kept.len() as i64 == limit {
                    next_before = Some(seq);
                    break 'scan;
                }
            }
        }
        if exhausted {
            next_before = None;
            break;
        }
        next_before = Some(cursor);
    }
    let messages = if kept.is_empty() {
        Vec::new()
    } else {
        sqlx::query_as::<_, MessageDto>(&format!(
            "SELECT {MESSAGE_COLUMNS} FROM messages WHERE id = ANY($1) AND deleted_at IS NULL ORDER BY seq DESC"
        ))
        .bind(&kept)
        .fetch_all(db)
        .await?
    };
    Ok(SharedPage { messages, next_before })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tabs() {
        assert_eq!(Tab::parse("media").unwrap(), Tab::Media);
        assert_eq!(Tab::parse("links").unwrap(), Tab::Links);
        assert_eq!(Tab::parse("files").unwrap(), Tab::Files);
        assert!(Tab::parse("Media").is_err());
        assert!(Tab::parse("").is_err());
    }
}
