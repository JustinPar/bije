//! `GET /conversations/{id}/ai/memory` (spec « API »): what the AI remembers, read-only, for the members.

use axum::{
    extract::{Path, State},
    Json,
};
use serde::Serialize;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{
    ops::{Category, Line},
    store,
};
use crate::{
    auth::extractor::AuthUser,
    authz,
    error::{AppError, AppResult, ErrorCode},
    state::AppState,
};

#[derive(Debug, Serialize, utoipa::ToSchema)]
pub struct MemoryResp {
    pub enabled: bool,
    #[serde(with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub updated_at: Option<OffsetDateTime>,
    /// Null outside a backfill.
    #[schema(required = true)]
    pub backfill: Option<Backfill>,
    pub people: Vec<PersonItems>,
    pub topics: Vec<Item>,
    pub dynamics: Vec<Item>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, utoipa::ToSchema)]
pub struct Backfill {
    pub done: i64,
    pub total: i64,
}

#[derive(Debug, Serialize, utoipa::ToSchema)]
pub struct PersonItems {
    pub user_id: Uuid,
    pub items: Vec<Item>,
}

#[derive(Debug, Serialize, utoipa::ToSchema)]
pub struct Item {
    pub id: Uuid,
    pub text: String,
    #[serde(with = "time::serde::rfc3339")]
    pub updated_at: OffsetDateTime,
}

/// Progress of a backfill up to `until` with the cursor at `seq`.
pub fn backfill_progress(seq: i64, until: i64) -> Backfill {
    let start = super::backfill_start(until);
    let total = until - start;
    Backfill { done: (seq - start).clamp(0, total), total }
}

#[utoipa::path(
    get,
    path = "/conversations/{id}/ai/memory",
    operation_id = "getAiMemory",
    tag = "AI",
    summary = r#"The AI's memory of a group"#,
    description = r#"What the AI remembers of the group, read-only. To make it forget, write to it (« @ia oublie que… »)."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"The memory."#, body = crate::ai::memory::routes::MemoryResp),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: not a member, or an unknown conversation."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn get_memory(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<Json<MemoryResp>> {
    match authz::require_member(&state.db, id, auth.user_id).await {
        Ok(_) => {}
        // 404 rather than 403: the route says nothing about a group one is not in.
        Err(e) if e.code == ErrorCode::NotMember => return Err(AppError::not_found("conversation not found")),
        Err(e) => return Err(e),
    }
    let st = store::state(&state.db, id).await?.ok_or_else(|| AppError::not_found("conversation not found"))?;
    if !st.enabled {
        return Ok(Json(MemoryResp { enabled: false, updated_at: None, backfill: None, people: vec![], topics: vec![], dynamics: vec![] }));
    }
    let members = store::human_members(&state.db, id).await?;
    // Lines to review lost a source their author deleted: hidden until the next update rewrites them.
    let mut lines: Vec<Line> = store::lines(&state.db, id).await?.into_iter().filter(|l| !l.needs_review).collect();
    lines.sort_by_key(|l| std::cmp::Reverse(l.updated_at));
    let item = |l: &Line| Item { id: l.id, text: l.text.clone(), updated_at: l.updated_at };
    let people = members
        .iter()
        .filter_map(|(user_id, _)| {
            let items: Vec<Item> = lines.iter().filter(|l| l.category == Category::People && l.subject == Some(*user_id)).map(item).collect();
            (!items.is_empty()).then_some(PersonItems { user_id: *user_id, items })
        })
        .collect();
    let of = |category: Category| -> Vec<Item> { lines.iter().filter(|l| l.category == category).map(item).collect() };
    Ok(Json(MemoryResp {
        enabled: true,
        updated_at: st.updated_at,
        backfill: st.backfill_until.map(|until| backfill_progress(st.seq, until)),
        people,
        topics: of(Category::Topics),
        dynamics: of(Category::Dynamics),
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn backfill_progress_counts_from_the_start() {
        assert_eq!(backfill_progress(500, 2500), Backfill { done: 0, total: 2000 });
        assert_eq!(backfill_progress(1700, 2500), Backfill { done: 1200, total: 2000 });
        assert_eq!(backfill_progress(0, 30), Backfill { done: 0, total: 30 });
        assert_eq!(backfill_progress(40, 30), Backfill { done: 30, total: 30 });
    }
}
