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
    dto::double_option,
    error::AppResult,
    events::{self, EventType},
    state::AppState,
};

/// My settings, the same on every device of my account. Private: never part of `USER_COLUMNS`.
#[derive(Debug, Serialize, PartialEq, utoipa::ToSchema)]
pub struct SettingsDto {
    /// « Afficher les styles des autres » (#32), my general choice: other people's bubbles keep their
    /// style. Off by default since 2026-10-20.
    pub show_others_styles: bool,
    /// Always false: conversation folders are gone (#155). Kept because older iPhone and Mac builds
    /// require the field; a request that sends it is accepted and the value ignored.
    pub conversations_by_folder: bool,
    /// My own choice for some conversations, which wins over the general one there. Only conversations
    /// I am still in.
    pub conversations: Vec<ConversationSettings>,
    /// « Enregistrer les photos reçues », off by default: my phones save the photos others send me.
    pub auto_save_photos: bool,
    /// My choice for some conversations, over `auto_save_photos` (`PUT /conversations/{id}/auto-save-photos`).
    pub auto_save_photos_overrides: Vec<AutoSaveOverride>,
    /// « Enregistrer aussi les vidéos (en Wi-Fi) », off by default: with the photos' rule saying yes, my phones also
    /// save the videos others send me, on an unmetered network only (#358).
    pub auto_save_videos: bool,
    /// The account accepted the terms of use (at sign-up, or later with `PUT /users/me/terms`). False: the apps show
    /// the terms and their « J'accepte » before anything else (#3).
    pub terms_accepted: bool,
    /// The people I blocked (`PUT /users/{id}/block`), oldest first. Private: never shown to them.
    pub blocked_user_ids: Vec<Uuid>,
}

#[derive(Debug, Serialize, sqlx::FromRow, PartialEq, utoipa::ToSchema)]
pub struct ConversationSettings {
    pub conversation_id: Uuid,
    pub show_others_styles: bool,
}

#[derive(Debug, Serialize, sqlx::FromRow, PartialEq, utoipa::ToSchema)]
pub struct AutoSaveOverride {
    pub conversation_id: Uuid,
    pub auto_save_photos: bool,
}

/// Every field is optional: absent or `null` leaves the setting as it is.
#[derive(Deserialize, utoipa::ToSchema)]
pub struct SettingsReq {
    #[serde(default)]
    pub show_others_styles: Option<bool>,
    #[serde(default)]
    pub auto_save_photos: Option<bool>,
    #[serde(default)]
    pub auto_save_videos: Option<bool>,
}

/// For `PATCH /conversations/{id}/settings`: absent leaves my choice there as it is, `null` drops it.
#[derive(Deserialize, utoipa::ToSchema)]
pub struct ConversationSettingsReq {
    #[serde(default, deserialize_with = "double_option")]
    pub show_others_styles: Option<Option<bool>>,
}

async fn read(conn: &mut sqlx::PgConnection, user_id: Uuid) -> AppResult<SettingsDto> {
    let (show_others_styles, auto_save_photos, auto_save_videos, terms_accepted): (bool, bool, bool, bool) = sqlx::query_as(
        "SELECT show_others_styles, auto_save_photos, auto_save_videos, terms_accepted_at IS NOT NULL FROM users WHERE id = $1",
    )
    .bind(user_id)
    .fetch_one(&mut *conn)
    .await?;
    // Conversations left since are not listed.
    let conversations = sqlx::query_as::<_, ConversationSettings>(
        "SELECT s.conversation_id, s.show_others_styles FROM member_settings s
         JOIN members m ON m.conversation_id = s.conversation_id AND m.user_id = s.user_id
         WHERE s.user_id = $1 ORDER BY s.conversation_id",
    )
    .bind(user_id)
    .fetch_all(&mut *conn)
    .await?;
    let auto_save_photos_overrides = sqlx::query_as::<_, AutoSaveOverride>(
        "SELECT conversation_id, auto_save_photos FROM members
         WHERE user_id = $1 AND auto_save_photos IS NOT NULL ORDER BY conversation_id",
    )
    .bind(user_id)
    .fetch_all(&mut *conn)
    .await?;
    let blocked_user_ids: Vec<Uuid> =
        sqlx::query_scalar("SELECT blocked_id FROM blocks WHERE blocker_id = $1 ORDER BY created_at, blocked_id")
            .bind(user_id)
            .fetch_all(&mut *conn)
            .await?;
    Ok(SettingsDto {
        show_others_styles,
        conversations_by_folder: false,
        conversations,
        auto_save_photos,
        auto_save_photos_overrides,
        auto_save_videos,
        terms_accepted,
        blocked_user_ids,
    })
}

/// Commits, with `settings.changed` for me only (empty payload, see `events::emit_private`) and a poke
/// when `changed`: my other devices refetch `GET /settings`. A request that changes nothing emits
/// nothing, so my devices do not refetch for it.
pub(crate) async fn finish(state: &AppState, mut tx: events::EventTx, user_id: Uuid, changed: bool) -> AppResult<SettingsDto> {
    if changed {
        events::emit_private(&mut tx, user_id, EventType::SettingsChanged, &json!({})).await?;
    }
    let settings = read(&mut tx, user_id).await?;
    tx.commit().await?;
    if changed {
        events::poke_users(state, &[user_id]);
    }
    Ok(settings)
}

#[utoipa::path(
    get,
    path = "/settings",
    operation_id = "getSettings",
    tag = "Settings",
    summary = r#"My settings"#,
    description = r#"Personal: nobody else sees them."#,
    responses(
        (status = 200, description = r#"My settings."#, body = crate::settings::SettingsDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn get(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<SettingsDto>> {
    let mut conn = state.db.acquire().await?;
    Ok(Json(read(&mut conn, auth.user_id).await?))
}

#[utoipa::path(
    patch,
    path = "/settings",
    operation_id = "updateSettings",
    tag = "Settings",
    summary = r#"Edit my settings"#,
    description = r#"An absent or null field is unchanged. A change emits `settings.changed` for my other devices."#,
    responses(
        (status = 200, description = r#"All my settings."#, body = crate::settings::SettingsDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn update(State(state): State<AppState>, auth: AuthUser, Json(req): Json<SettingsReq>) -> AppResult<Json<SettingsDto>> {
    let mut tx = events::begin(&state.db).await?;
    let changed = sqlx::query(
        "UPDATE users SET show_others_styles = COALESCE($2, show_others_styles), auto_save_photos = COALESCE($3, auto_save_photos),
                          auto_save_videos = COALESCE($4, auto_save_videos)
         WHERE id = $1 AND (show_others_styles IS DISTINCT FROM COALESCE($2, show_others_styles)
                            OR auto_save_photos IS DISTINCT FROM COALESCE($3, auto_save_photos)
                            OR auto_save_videos IS DISTINCT FROM COALESCE($4, auto_save_videos))",
    )
    .bind(auth.user_id)
    .bind(req.show_others_styles)
    .bind(req.auto_save_photos)
    .bind(req.auto_save_videos)
    .execute(&mut *tx)
    .await?
    .rows_affected()
        > 0;
    Ok(Json(finish(&state, tx, auth.user_id, changed).await?))
}

/// My choice for one conversation (direct or group), over my general one.
#[utoipa::path(
    patch,
    path = "/conversations/{id}/settings",
    operation_id = "updateConversationSettings",
    tag = "Settings",
    summary = r#"My settings for a conversation"#,
    description = r#"My choice to show the others' styles in this conversation; `null` goes back to the general choice."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"All my settings."#, body = crate::settings::SettingsDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation)."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn update_for_conversation(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(conversation_id): Path<Uuid>,
    Json(req): Json<ConversationSettingsReq>,
) -> AppResult<Json<SettingsDto>> {
    authz::require_member(&state.db, conversation_id, auth.user_id).await?;
    let mut tx = events::begin(&state.db).await?;
    let changed = match req.show_others_styles {
        None => false,
        Some(Some(show)) => {
            sqlx::query(
                "INSERT INTO member_settings (user_id, conversation_id, show_others_styles) VALUES ($1, $2, $3)
                 ON CONFLICT (user_id, conversation_id) DO UPDATE SET show_others_styles = EXCLUDED.show_others_styles
                 WHERE member_settings.show_others_styles IS DISTINCT FROM EXCLUDED.show_others_styles",
            )
            .bind(auth.user_id)
            .bind(conversation_id)
            .bind(show)
            .execute(&mut *tx)
            .await?
            .rows_affected()
                > 0
        }
        Some(None) => {
            sqlx::query("DELETE FROM member_settings WHERE user_id = $1 AND conversation_id = $2")
                .bind(auth.user_id)
                .bind(conversation_id)
                .execute(&mut *tx)
                .await?
                .rows_affected()
                > 0
        }
    };
    Ok(Json(finish(&state, tx, auth.user_id, changed).await?))
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct ConversationAutoSaveReq {
    /// `true` or `false` over my account's choice; `null` or absent follows it again.
    #[serde(default)]
    pub auto_save_photos: Option<bool>,
}

/// `PUT /conversations/{id}/auto-save-photos`: my own choice for one conversation, part of my settings
/// (`settings.changed` when it changes, nothing for the other members).
#[utoipa::path(
    put,
    path = "/conversations/{id}/auto-save-photos",
    operation_id = "setAutoSavePhotos",
    tag = "Settings",
    summary = r#"Save this conversation's photos"#,
    description = r#"My own choice for this conversation, private, over my settings' `auto_save_photos`; absent or null follows them again."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation)."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn set_for_conversation(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(id): Path<Uuid>,
    Json(req): Json<ConversationAutoSaveReq>,
) -> AppResult<StatusCode> {
    authz::require_member(&state.db, id, auth.user_id).await?;
    let mut tx = events::begin(&state.db).await?;
    let changed = sqlx::query(
        "UPDATE members SET auto_save_photos = $3
         WHERE conversation_id = $1 AND user_id = $2 AND auto_save_photos IS DISTINCT FROM $3",
    )
    .bind(id)
    .bind(auth.user_id)
    .bind(req.auto_save_photos)
    .execute(&mut *tx)
    .await?
    .rows_affected()
        > 0;
    finish(&state, tx, auth.user_id, changed).await?;
    Ok(StatusCode::NO_CONTENT)
}
