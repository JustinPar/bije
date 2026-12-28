use axum::{
    extract::{Path, State},
    Json,
};
use serde::Serialize;
use uuid::Uuid;

use super::{complete_logged, context, load_after};
use crate::{
    auth::extractor::AuthUser,
    authz,
    error::{AppError, AppResult},
    state::AppState,
};

#[derive(Serialize, utoipa::ToSchema)]
pub struct SummaryResp {
    pub summary: String,
    pub from_seq: i64,
    pub to_seq: i64,
    pub model: String,
    pub unread_count: i64,
}

pub(crate) async fn conversation_label(state: &AppState, conversation_id: Uuid, requester: Uuid) -> AppResult<String> {
    let (title,): (Option<String>,) = sqlx::query_as("SELECT title FROM conversations WHERE id = $1")
        .bind(conversation_id).fetch_one(&state.db).await?;
    if let Some(t) = title {
        return Ok(t);
    }
    let others: Vec<(String,)> = sqlx::query_as(
        "SELECT u.display_name FROM members m JOIN users u ON u.id = m.user_id
         WHERE m.conversation_id = $1 AND m.user_id <> $2",
    )
    .bind(conversation_id).bind(requester).fetch_all(&state.db).await?;
    if others.is_empty() {
        // « Toi », the conversation with oneself.
        return Ok("tes notes perso".to_string());
    }
    Ok(format!("conversation avec {}", others.into_iter().map(|(n,)| n).collect::<Vec<_>>().join(", ")))
}

#[utoipa::path(
    post,
    path = "/conversations/{id}/ai/summary",
    operation_id = "summarizeUnread",
    tag = "AI",
    summary = r#"Summarize my unread messages"#,
    description = r#"A private summary, by topic, of what I missed. Nothing is marked read nor posted. Slow: allow more than 120 s."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"The summary."#, body = crate::ai::summary::SummaryResp),
        (status = 400, description = r#"`bad_request`: nothing to summarize."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation); `ai_cloud_disabled`: the AI is an outside service, and this is a direct conversation or a group that has not allowed it."#, body = crate::error::ErrorBody),
        (status = 503, description = r#"`ai_unavailable`."#, body = crate::error::ErrorBody),
        (status = 504, description = r#"`ai_timeout`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn summarize(State(state): State<AppState>, auth: AuthUser, Path(conversation_id): Path<Uuid>) -> AppResult<Json<SummaryResp>> {
    let m = authz::require_member(&state.db, conversation_id, auth.user_id).await?;
    let unread_count = m.last_seq - m.last_read_seq;
    if unread_count <= 0 {
        return Err(AppError::bad_request("nothing to summarize"));
    }
    let limit = (context::SUMMARY_CHUNK * context::SUMMARY_MAX_CHUNKS) as i64;
    let messages = load_after(&state.db, conversation_id, m.last_read_seq, limit).await?;
    let (Some(first), Some(last)) = (messages.first(), messages.last()) else {
        return Err(AppError::bad_request("nothing to summarize"));
    };
    let (from_seq, to_seq) = (first.seq, last.seq);

    let title = conversation_label(&state, conversation_id, auth.user_id).await?;
    let (requester,): (String,) = sqlx::query_as("SELECT display_name FROM users WHERE id = $1")
        .bind(auth.user_id).fetch_one(&state.db).await?;

    let chunks = context::split_for_summary(&messages);
    let total = chunks.len();
    let mut partials = Vec::with_capacity(total);
    for (i, chunk) in chunks.iter().enumerate() {
        let req = context::build_summary_request(&title, &requester, i + 1, total, chunk);
        let (cf, ct) = (chunk.first().unwrap().seq, chunk.last().unwrap().seq);
        let text = complete_logged(&state.db, state.ai.as_ref(), auth.user_id, None, conversation_id, "summary", cf, ct, req).await??;
        partials.push(text);
    }
    let summary = if partials.len() == 1 {
        partials.remove(0)
    } else {
        let req = context::build_merge_request(&title, &requester, &partials);
        complete_logged(&state.db, state.ai.as_ref(), auth.user_id, None, conversation_id, "summary", from_seq, to_seq, req).await??
    };
    Ok(Json(SummaryResp { summary, from_seq, to_seq, model: state.ai.model_name(), unread_count }))
}
