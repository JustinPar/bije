use axum::{
    extract::{Path, State},
    http::StatusCode,
    Json,
};
use serde::{Deserialize, Serialize};
use serde_json::json;
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    authz,
    error::{AppError, AppResult},
    events::{self, EventType},
    messages::validate_emoji,
    state::AppState,
};

/// The long-press menu has room for this many emojis next to its « + » button.
pub const MAX_QUICK_REACTIONS: usize = 8;

#[derive(Debug, Serialize, sqlx::FromRow, PartialEq, utoipa::ToSchema)]
pub struct ConversationQuickReactions {
    pub conversation_id: Uuid,
    pub emojis: Vec<String>,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct QuickReactionsResp {
    /// My general list, `null` when I have none.
    #[schema(required = true)]
    pub global: Option<Vec<String>>,
    /// My own list for each conversation I am in and have customised.
    pub conversations: Vec<ConversationQuickReactions>,
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct QuickReactionsReq {
    /// `null` or absent: drop this list, the next level applies again.
    #[serde(default)]
    pub emojis: Option<Vec<String>>,
}

/// 1 to `MAX_QUICK_REACTIONS` valid emojis. Duplicates are dropped, first occurrence wins, so a
/// client resending a list it edited by hand cannot make the request fail on a repeat.
pub fn validate(emojis: Vec<String>) -> AppResult<Vec<String>> {
    let mut out: Vec<String> = Vec::with_capacity(emojis.len());
    for emoji in emojis {
        validate_emoji(&emoji)?;
        if !out.contains(&emoji) {
            out.push(emoji);
        }
    }
    if out.is_empty() || out.len() > MAX_QUICK_REACTIONS {
        return Err(AppError::bad_request("quick reactions must hold 1 to 8 emojis"));
    }
    Ok(out)
}

/// Same as `validate` for an optional list (`None` = reset).
pub fn validate_opt(emojis: Option<Vec<String>>) -> AppResult<Option<Vec<String>>> {
    emojis.map(validate).transpose()
}

/// `quick_reactions.changed` for the owner only, with an empty payload (see `events::emit_private`):
/// clients refetch `GET /quick-reactions`.
async fn emit_changed(conn: &mut events::EventTx, user_id: Uuid) -> AppResult<()> {
    events::emit_private(conn, user_id, EventType::QuickReactionsChanged, &json!({})).await?;
    Ok(())
}

/// Commits; when `changed`, with the event and a poke first. A request that changes nothing emits
/// nothing, so the owner's devices do not refetch for it.
async fn finish(state: &AppState, mut tx: events::EventTx, user_id: Uuid, changed: bool) -> AppResult<()> {
    if changed {
        emit_changed(&mut tx, user_id).await?;
    }
    tx.commit().await?;
    if changed {
        events::poke_users(state, &[user_id]);
    }
    Ok(())
}

#[utoipa::path(
    get,
    path = "/quick-reactions",
    operation_id = "getQuickReactions",
    tag = "Settings",
    summary = r#"My reaction emojis"#,
    description = r#"The reaction menu takes, in order: my list for the conversation, the group's, my general list, the app's emojis. A list holds 1 to 8 emojis; `null` or absent removes it."#,
    responses(
        (status = 200, description = r#"My lists."#, body = crate::quick_reactions::QuickReactionsResp),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn list(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<QuickReactionsResp>> {
    let global: Option<Vec<String>> = sqlx::query_scalar("SELECT quick_reactions FROM users WHERE id = $1")
        .bind(auth.user_id)
        .fetch_one(&state.db)
        .await?;
    // Conversations left since are not listed.
    let conversations = sqlx::query_as::<_, ConversationQuickReactions>(
        "SELECT q.conversation_id, q.emojis FROM member_quick_reactions q
         JOIN members m ON m.conversation_id = q.conversation_id AND m.user_id = q.user_id
         WHERE q.user_id = $1 ORDER BY q.conversation_id",
    )
    .bind(auth.user_id)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(QuickReactionsResp { global, conversations }))
}

#[utoipa::path(
    put,
    path = "/quick-reactions",
    operation_id = "setQuickReactions",
    tag = "Settings",
    summary = r#"My general emoji list"#,
    description = r#"The reaction menu takes, in order: my list for the conversation, the group's, my general list, the app's emojis. A list holds 1 to 8 emojis; `null` or absent removes it."#,
    responses(
        (status = 204, description = r#"Done."#),
        (status = 400, description = r#"`bad_request`: an empty list, more than 8, an invalid emoji."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn set_global(State(state): State<AppState>, auth: AuthUser, Json(req): Json<QuickReactionsReq>) -> AppResult<StatusCode> {
    let emojis = validate_opt(req.emojis)?;
    let mut tx = events::begin(&state.db).await?;
    let changed = sqlx::query("UPDATE users SET quick_reactions = $2 WHERE id = $1 AND quick_reactions IS DISTINCT FROM $2")
        .bind(auth.user_id)
        .bind(&emojis)
        .execute(&mut *tx)
        .await?
        .rows_affected()
        > 0;
    finish(&state, tx, auth.user_id, changed).await?;
    Ok(StatusCode::NO_CONTENT)
}

#[utoipa::path(
    put,
    path = "/conversations/{id}/quick-reactions",
    operation_id = "setConversationQuickReactions",
    tag = "Settings",
    summary = r#"My emoji list for a conversation"#,
    description = r#"The reaction menu takes, in order: my list for the conversation, the group's, my general list, the app's emojis. A list holds 1 to 8 emojis; `null` or absent removes it."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 400, description = r#"`bad_request`."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation)."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn set_for_conversation(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(conversation_id): Path<Uuid>,
    Json(req): Json<QuickReactionsReq>,
) -> AppResult<StatusCode> {
    let emojis = validate_opt(req.emojis)?;
    authz::require_member(&state.db, conversation_id, auth.user_id).await?;
    let mut tx = events::begin(&state.db).await?;
    let result = match emojis {
        Some(emojis) => {
            sqlx::query(
                "INSERT INTO member_quick_reactions (user_id, conversation_id, emojis) VALUES ($1, $2, $3)
                 ON CONFLICT (user_id, conversation_id) DO UPDATE SET emojis = EXCLUDED.emojis
                 WHERE member_quick_reactions.emojis IS DISTINCT FROM EXCLUDED.emojis",
            )
            .bind(auth.user_id)
            .bind(conversation_id)
            .bind(&emojis)
            .execute(&mut *tx)
            .await?
        }
        None => {
            sqlx::query("DELETE FROM member_quick_reactions WHERE user_id = $1 AND conversation_id = $2")
                .bind(auth.user_id)
                .bind(conversation_id)
                .execute(&mut *tx)
                .await?
        }
    };
    finish(&state, tx, auth.user_id, result.rows_affected() > 0).await?;
    Ok(StatusCode::NO_CONTENT)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn list(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn keeps_order_and_drops_repeats() {
        assert_eq!(validate(list(&["👍", "❤️", "👍", "😂"])).unwrap(), list(&["👍", "❤️", "😂"]));
    }

    #[test]
    fn size_bounds() {
        assert!(validate(vec![]).is_err());
        assert!(validate(list(&["👍"])).is_ok());
        assert!(validate(list(&["👍", "❤️", "😂", "😮", "😢", "🙏", "🔥", "🎉"])).is_ok());
        assert!(validate(list(&["👍", "❤️", "😂", "😮", "😢", "🙏", "🔥", "🎉", "👏"])).is_err());
        // The cap applies to what is stored, after repeats are dropped.
        assert!(validate(list(&["👍", "👍", "👍", "👍", "👍", "👍", "👍", "👍", "👍"])).is_ok());
    }

    #[test]
    fn every_emoji_is_checked() {
        assert!(validate(list(&["👍", ""])).is_err());
        assert!(validate(list(&["👍", "a b"])).is_err());
        assert!(validate(list(&[&"x".repeat(17)])).is_err());
    }

    #[test]
    fn reset_is_not_an_empty_list() {
        assert_eq!(validate_opt(None).unwrap(), None);
        assert!(validate_opt(Some(vec![])).is_err());
    }
}
