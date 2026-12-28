use axum::{
    extract::{Path, State},
    http::StatusCode,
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
    dto::*,
    error::{AppError, AppResult, ErrorCode},
    events::{self, EventType},
    messages::GroupText,
    state::AppState,
};

#[derive(Deserialize, utoipa::ToSchema)]
pub struct CreateConversationReq {
    /// `direct` or `group`.
    pub kind: String,
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default)]
    pub member_ids: Vec<Uuid>,
    /// Groups: `private` (default) or `public`. A direct conversation is always private.
    #[serde(default)]
    pub visibility: Option<String>,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct ConversationWithMembers {
    pub conversation: ConversationDto,
    pub members: Vec<MemberDto>,
    /// Creating a group: the `member_ids` not added because they blocked me (#3). Empty otherwise.
    pub skipped_member_ids: Vec<Uuid>,
}

fn validate_title(title: Option<&str>) -> AppResult<String> {
    let t = title.map(str::trim).unwrap_or("");
    if t.is_empty() || t.chars().count() > 80 {
        return Err(AppError::bad_request("title must be 1 to 80 characters"));
    }
    Ok(t.to_string())
}

/// `private` or `public`; anything else: 400.
fn validate_visibility(value: &str) -> AppResult<&'static str> {
    match value {
        "private" => Ok("private"),
        "public" => Ok("public"),
        _ => Err(AppError::bad_request("visibility must be private or public")),
    }
}

pub const MAX_DESCRIPTION_CHARS: usize = 500;
pub const MAX_AI_INSTRUCTIONS_CHARS: usize = 1000;

/// Trims; blank means "none". Over `max` characters: 400.
fn validate_group_text(field: &str, value: Option<String>, max: usize) -> AppResult<Option<String>> {
    let Some(value) = value else { return Ok(None) };
    let t = value.trim();
    if t.is_empty() {
        return Ok(None);
    }
    if t.chars().count() > max {
        return Err(AppError::bad_request(format!("{field} exceeds {max} characters")));
    }
    Ok(Some(t.to_string()))
}

/// Writes one group text; when it really changes, posts « Alice a modifié … » (or « a supprimé … »).
async fn set_group_text(conn: &mut events::EventTx, id: Uuid, admin: Uuid, field: GroupText, value: Option<String>) -> AppResult<()> {
    let column = field.column();
    let old: Option<String> = sqlx::query_scalar(&format!("SELECT {column} FROM conversations WHERE id = $1"))
        .bind(id)
        .fetch_one(&mut **conn)
        .await?;
    if old == value {
        return Ok(());
    }
    sqlx::query(&format!("UPDATE conversations SET {column} = $2 WHERE id = $1")).bind(id).bind(&value).execute(&mut **conn).await?;
    let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(admin).fetch_one(&mut **conn).await?;
    let body = crate::messages::group_text_body(&name, field, value.is_none());
    let line = crate::messages::insert_system_message(conn, id, admin, &body).await?;
    crate::messages::advance_read_if_caught_up(conn, id, admin, line.seq).await?;
    Ok(())
}

/// Writes the group's visibility; when it really changes, posts « Alice a rendu le groupe public » (or « privé »)
/// and tells everyone (`public_groups.changed`): true then, and the caller pokes everyone after commit.
/// Only the owner changes it (403 otherwise); sending the current value is a no-op for any admin.
async fn set_visibility(conn: &mut events::EventTx, id: Uuid, admin: Uuid, value: &str) -> AppResult<bool> {
    let old: String = sqlx::query_scalar("SELECT visibility FROM conversations WHERE id = $1").bind(id).fetch_one(&mut **conn).await?;
    if old == value {
        return Ok(false);
    }
    if owner_of(conn, id).await? != Some(admin) {
        return Err(AppError::new(ErrorCode::Forbidden, "only the owner can change the visibility"));
    }
    sqlx::query("UPDATE conversations SET visibility = $2, public_since = CASE WHEN $2 = 'public' THEN now() END WHERE id = $1")
        .bind(id)
        .bind(value)
        .execute(&mut **conn)
        .await?;
    crate::public_groups::announce_change(conn).await?;
    let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(admin).fetch_one(&mut **conn).await?;
    let line = crate::messages::insert_system_message(conn, id, admin, &crate::messages::visibility_body(&name, value == "public")).await?;
    crate::messages::advance_read_if_caught_up(conn, id, admin, line.seq).await?;
    Ok(true)
}

/// Effective state: the group's flag, or either member's refusal in a direct conversation.
async fn agents_blocked(conn: &mut PgConnection, id: Uuid) -> AppResult<bool> {
    Ok(sqlx::query_scalar(
        "SELECT agents_blocked OR EXISTS (SELECT 1 FROM members WHERE conversation_id = $1 AND agents_blocked)
         FROM conversations WHERE id = $1",
    )
    .bind(id).fetch_one(&mut *conn).await?)
}

/// Writes the group's flag, or `actor`'s own refusal in a direct conversation (with `member.updated`). Posts
/// « Alice a bloqué / autorisé les agents IA externes » only when the effective state changes; returns whether it did.
async fn set_agents_blocked(conn: &mut events::EventTx, id: Uuid, actor: Uuid, is_group: bool, blocked: bool) -> AppResult<bool> {
    let before = agents_blocked(conn, id).await?;
    if is_group {
        sqlx::query("UPDATE conversations SET agents_blocked = $2 WHERE id = $1").bind(id).bind(blocked).execute(&mut **conn).await?;
    } else {
        let member = sqlx::query_as::<_, MemberDto>(&format!(
            "UPDATE members SET agents_blocked = $3 WHERE conversation_id = $1 AND user_id = $2 AND agents_blocked <> $3
             RETURNING {MEMBER_COLUMNS}"
        ))
        .bind(id).bind(actor).bind(blocked).fetch_optional(&mut **conn).await?;
        if let Some(member) = member {
            events::emit(conn, Some(id), EventType::MemberUpdated, &json!({ "conversation_id": id, "member": member })).await?;
        }
    }
    if agents_blocked(conn, id).await? == before {
        return Ok(false);
    }
    let name = display_name(conn, actor).await?;
    post_admin_line(conn, id, actor, &crate::messages::agents_blocked_body(&name, blocked)).await?;
    Ok(true)
}

pub fn direct_key(a: Uuid, b: Uuid) -> String {
    let (x, y) = if a < b { (a, b) } else { (b, a) };
    format!("{x}:{y}")
}

pub(crate) async fn fetch_conversation(conn: &mut PgConnection, id: Uuid) -> AppResult<ConversationDto> {
    sqlx::query_as::<_, ConversationDto>(&format!("SELECT {CONVERSATION_COLUMNS} FROM conversations WHERE id = $1"))
        .bind(id)
        .fetch_optional(conn)
        .await?
        .ok_or_else(|| AppError::not_found("conversation not found"))
}

async fn fetch_members(conn: &mut PgConnection, id: Uuid) -> AppResult<Vec<MemberDto>> {
    Ok(sqlx::query_as::<_, MemberDto>(&format!("SELECT {MEMBER_COLUMNS} FROM members WHERE conversation_id = $1 ORDER BY joined_at"))
        .bind(id)
        .fetch_all(conn)
        .await?)
}

async fn fetch_user(conn: &mut PgConnection, id: Uuid) -> AppResult<Option<UserDto>> {
    Ok(sqlx::query_as::<_, UserDto>(&format!("SELECT {USER_COLUMNS} FROM users WHERE id = $1"))
        .bind(id)
        .fetch_optional(conn)
        .await?)
}

/// Inserts the member row and emits `member.added`. Returns the user when added, None when already a member.
/// A bot always joins as `member`, whatever `role` says.
pub(crate) async fn add_member(conn: &mut events::EventTx, conversation_id: Uuid, user_id: Uuid, role: &str) -> AppResult<Option<UserDto>> {
    let user = fetch_user(conn, user_id).await?.ok_or_else(|| AppError::bad_request(format!("unknown user {user_id}")))?;
    if user.deleted {
        return Err(AppError::bad_request("this account was deleted"));
    }
    if user.kind == "system" {
        return Err(AppError::bad_request("the system account never joins a conversation"));
    }
    let role = if user.kind == "human" { role } else { "member" };
    let member = sqlx::query_as::<_, MemberDto>(&format!(
        "INSERT INTO members (conversation_id, user_id, role, last_read_seq)
         VALUES ($1, $2, $3, (SELECT last_seq FROM conversations WHERE id = $1))
         ON CONFLICT DO NOTHING
         RETURNING {MEMBER_COLUMNS}"
    ))
    .bind(conversation_id)
    .bind(user_id)
    .bind(role)
    .fetch_optional(&mut **conn)
    .await?;
    match member {
        Some(member) => {
            events::emit(conn, Some(conversation_id), EventType::MemberAdded, &json!({ "conversation_id": conversation_id, "member": member, "user": user })).await?;
            Ok(Some(user))
        }
        None => Ok(None),
    }
}

#[utoipa::path(
    post,
    path = "/conversations",
    operation_id = "createConversation",
    tag = "Conversations",
    summary = r#"Create a conversation"#,
    description = r#"A group: I become its owner and admin, `title` (1 to 80 characters) is required, `member_ids` may be empty and may hold AIs. People in `member_ids` who blocked me are not added and come back in `skipped_member_ids`. A direct conversation: exactly one `member_ids` (my own id: the conversation with myself, « Toi »); idempotent, a pair has only one (200 when it exists), even when one of us blocked the other (nobody can write in it then)."#,
    responses(
        (status = 200, description = r#"The direct conversation already existed."#, body = crate::conversations::ConversationWithMembers),
        (status = 201, description = r#"Created."#, body = crate::conversations::ConversationWithMembers),
        (status = 400, description = r#"`bad_request`: unknown `kind`, missing or too long title, unknown or deleted user, an AI in a direct conversation, a public direct conversation."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn create(State(state): State<AppState>, auth: AuthUser, Json(req): Json<CreateConversationReq>) -> AppResult<(StatusCode, Json<ConversationWithMembers>)> {
    let visibility = validate_visibility(req.visibility.as_deref().unwrap_or("private"))?;
    match req.kind.as_str() {
        "direct" if visibility == "public" => Err(AppError::bad_request("direct conversations are always private")),
        "direct" => create_direct(&state, auth.user_id, &req.member_ids).await,
        "group" => create_group(&state, auth.user_id, req.title.as_deref(), &req.member_ids, visibility).await,
        _ => Err(AppError::bad_request("kind must be direct or group")),
    }
}

async fn create_direct(state: &AppState, me: Uuid, member_ids: &[Uuid]) -> AppResult<(StatusCode, Json<ConversationWithMembers>)> {
    let [other] = member_ids else {
        return Err(AppError::bad_request("a direct conversation needs exactly one other member"));
    };
    let (created, conversation, members) = find_or_create_direct(state, me, *other).await?;
    Ok((if created { StatusCode::CREATED } else { StatusCode::OK }, Json(ConversationWithMembers { conversation, members, skipped_member_ids: vec![] })))
}

/// The direct conversation of `me` and `other`, created when missing (`true`). `other == me`: the conversation with
/// oneself (« Toi », one member; `docs/superpowers/specs/2026-10-24-self-conversation-design.md`).
async fn find_or_create_direct(state: &AppState, me: Uuid, other: Uuid) -> AppResult<(bool, ConversationDto, Vec<MemberDto>)> {
    let mut tx = events::begin(&state.db).await?;
    if other != me {
        let other_user = fetch_user(&mut tx, other).await?.ok_or_else(|| AppError::bad_request("unknown user"))?;
        if other_user.kind != "human" {
            return Err(AppError::bad_request("the AI only joins groups"));
        }
        if other_user.deleted {
            return Err(AppError::bad_request("this account was deleted"));
        }
    }
    let key = direct_key(me, other);
    let existing: Option<(Uuid,)> = sqlx::query_as("SELECT id FROM conversations WHERE direct_key = $1").bind(&key).fetch_optional(&mut *tx).await?;
    if let Some((id,)) = existing {
        let conversation = fetch_conversation(&mut tx, id).await?;
        let members = fetch_members(&mut tx, id).await?;
        tx.commit().await?;
        return Ok((false, conversation, members));
    }
    let id = Uuid::new_v4();
    sqlx::query("INSERT INTO conversations (id, kind, direct_key) VALUES ($1, 'direct', $2)").bind(id).bind(&key).execute(&mut *tx).await?;
    let conversation = fetch_conversation(&mut tx, id).await?;
    events::emit(&mut tx, Some(id), EventType::ConversationUpdated, &json!({ "conversation": conversation })).await?;
    add_member(&mut tx, id, me, "member").await?;
    if other != me {
        add_member(&mut tx, id, other, "member").await?;
    }
    let members = fetch_members(&mut tx, id).await?;
    tx.commit().await?;
    events::poke_users(state, &[me, other]);
    Ok((true, conversation, members))
}

/// `user`'s conversation with themself, created when missing.
pub async fn self_conversation(state: &AppState, user: Uuid) -> AppResult<Uuid> {
    Ok(find_or_create_direct(state, user, user).await?.1.id)
}

pub(crate) async fn create_group(state: &AppState, me: Uuid, title: Option<&str>, member_ids: &[Uuid], visibility: &str) -> AppResult<(StatusCode, Json<ConversationWithMembers>)> {
    let title = validate_title(title)?;
    let mut tx = events::begin(&state.db).await?;
    let id = Uuid::new_v4();
    let public = visibility == "public";
    sqlx::query(
        "INSERT INTO conversations (id, kind, title, owner_user_id, visibility, public_since)
         VALUES ($1, 'group', $2, $3, $4, CASE WHEN $5 THEN now() END)",
    )
    .bind(id).bind(&title).bind(me).bind(visibility).bind(public).execute(&mut *tx).await?;
    if public {
        crate::public_groups::announce_change(&mut tx).await?;
    }
    let conversation = fetch_conversation(&mut tx, id).await?;
    events::emit(&mut tx, Some(id), EventType::ConversationUpdated, &json!({ "conversation": conversation })).await?;
    add_member(&mut tx, id, me, "admin").await?;
    let role = conversation.new_member_role.map_or("admin", MemberRole::as_str);
    let mut skipped_member_ids = Vec::new();
    for uid in member_ids {
        if *uid == me {
            continue;
        }
        // Someone who blocked me is not added, and the answer says so.
        if crate::moderation::has_blocked(&mut *tx, *uid, me).await? {
            if !skipped_member_ids.contains(uid) {
                skipped_member_ids.push(*uid);
            }
            continue;
        }
        add_member(&mut tx, id, *uid, role).await?;
    }
    let members = fetch_members(&mut tx, id).await?;
    tx.commit().await?;
    if public {
        events::poke_everyone(state);
    } else {
        events::poke_conversation(state, id).await;
    }
    Ok((StatusCode::CREATED, Json(ConversationWithMembers { conversation, members, skipped_member_ids })))
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct UpdateConversationReq {
    #[serde(default)]
    pub title: Option<String>,
    #[serde(default, deserialize_with = "double_option")]
    pub avatar_media_id: Option<Option<Uuid>>,
    /// An emoji drawn instead of a photo; it removes the photo, a photo removes it. `null` removes it.
    #[serde(default, deserialize_with = "double_option")]
    pub avatar_emoji: Option<Option<String>>,
    /// Quick reactions for everyone in the group; `null` goes back to each member's own lists.
    #[serde(default, deserialize_with = "double_option")]
    pub quick_reactions: Option<Option<Vec<String>>>,
    /// `null` or blank clears.
    #[serde(default, deserialize_with = "double_option")]
    pub description: Option<Option<String>>,
    /// Instructions @ia follows in this group; `null` or blank clears.
    #[serde(default, deserialize_with = "double_option")]
    pub ai_instructions: Option<Option<String>>,
    /// `private` or `public`; `null` is treated as absent.
    #[serde(default)]
    pub visibility: Option<String>,
    /// Role of the humans added from now on: `admin` or `member`. `null` is treated as absent.
    #[serde(default)]
    pub new_member_role: Option<String>,
    /// The group's AI memory; `null` is treated as absent. Off forgets everything.
    #[serde(default)]
    pub ai_memory_enabled: Option<bool>,
    /// With `ai_memory_enabled: true` (switching on): read the last 2,000 messages first. Ignored otherwise.
    #[serde(default)]
    pub ai_memory_backfill: Option<bool>,
    /// Hide the conversation from external AI agents (MCP); `null` is treated as absent. Group: admins, the
    /// group's flag. Direct conversation: either member, their own refusal (the only field allowed there).
    #[serde(default)]
    pub agents_blocked: Option<bool>,
    /// Lets the server's outside AI service read this group: its id, exactly the `ai_service.id` of `GET /server/info`
    /// the admin was shown. `null`: no longer.
    #[serde(default, deserialize_with = "double_option")]
    #[schema(value_type = Option<String>)]
    pub ai_cloud_provider: Option<Option<String>>,
}

impl UpdateConversationReq {
    /// Only `agents_blocked` is set: the one change a direct conversation accepts.
    fn only_agents_blocked(&self) -> bool {
        self.agents_blocked.is_some()
            && self.title.is_none() && self.avatar_media_id.is_none() && self.avatar_emoji.is_none() && self.quick_reactions.is_none()
            && self.description.is_none() && self.ai_instructions.is_none() && self.visibility.is_none()
            && self.new_member_role.is_none() && self.ai_memory_enabled.is_none() && self.ai_memory_backfill.is_none()
            && self.ai_cloud_provider.is_none()
    }
}

fn validate_role(role: &str) -> AppResult<&str> {
    match role {
        "admin" | "member" => Ok(role),
        _ => Err(AppError::bad_request("role must be admin or member")),
    }
}

#[utoipa::path(
    patch,
    path = "/conversations/{id}",
    operation_id = "updateConversation",
    tag = "Conversations",
    summary = r#"Edit a group"#,
    description = r#"Group admins (except `agents_blocked` in a direct conversation, either member's own refusal). An absent field is unchanged; nothing is applied when one is refused. Emits `conversation.updated`; some changes also write a `system` line."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"The group."#, body = crate::dto::ConversationDto),
        (status = 400, description = r#"`bad_request`: a refused value (also an `ai_cloud_provider` other than the server's current service), a direct conversation; `bijou_managed`: the name, description, photo, visibility or role of a Bijou's discussion."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `not_admin`; `forbidden`: an admin who is not the owner changes the visibility."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn update(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Json(req): Json<UpdateConversationReq>) -> AppResult<Json<ConversationDto>> {
    let membership = if req.only_agents_blocked() {
        let membership = authz::require_member(&state.db, id, auth.user_id).await?;
        if membership.is_group() && !membership.is_admin() {
            return Err(AppError::new(ErrorCode::NotAdmin, "only admins can do this"));
        }
        membership
    } else {
        authz::require_group_admin(&state.db, id, auth.user_id, "direct conversations cannot be edited").await?
    };
    let managed = req.title.is_some()
        || req.description.is_some()
        || req.avatar_media_id.is_some()
        || req.avatar_emoji.is_some()
        || req.visibility.is_some()
        || req.new_member_role.is_some();
    if managed && crate::bijoux::discussion::bijou_of(&mut *state.db.acquire().await?, id).await?.is_some() {
        return Err(AppError::new(ErrorCode::BijouManaged, "the bijou sets the name, description, photo and roles of its discussion"));
    }
    if matches!((&req.avatar_media_id, &req.avatar_emoji), (Some(Some(_)), Some(Some(_)))) {
        return Err(AppError::bad_request("a group picture is a photo or an emoji, not both"));
    }
    if let Some(Some(emoji)) = &req.avatar_emoji {
        crate::messages::validate_emoji(emoji)?;
    }
    let quick_reactions = req.quick_reactions.map(crate::quick_reactions::validate_opt).transpose()?;
    let description = req.description.map(|v| validate_group_text("description", v, MAX_DESCRIPTION_CHARS)).transpose()?;
    let ai_instructions = req.ai_instructions.map(|v| validate_group_text("ai_instructions", v, MAX_AI_INSTRUCTIONS_CHARS)).transpose()?;
    let visibility = req.visibility.as_deref().map(validate_visibility).transpose()?;
    let new_member_role = req.new_member_role.as_deref().map(validate_role).transpose()?;
    let mut tx = events::begin(&state.db).await?;
    if let Some(title) = &req.title {
        let title = validate_title(Some(title))?;
        sqlx::query("UPDATE conversations SET title = $2 WHERE id = $1").bind(id).bind(title).execute(&mut *tx).await?;
    }
    if let Some(avatar) = req.avatar_media_id {
        if let Some(media_id) = avatar {
            authz::require_own_still_media(&mut tx, media_id, auth.user_id).await?;
        }
        // A photo replaces the emoji.
        sqlx::query("UPDATE conversations SET avatar_media_id = $2, avatar_emoji = CASE WHEN $2 IS NULL THEN avatar_emoji END WHERE id = $1")
            .bind(id).bind(avatar).execute(&mut *tx).await?;
    }
    if let Some(emoji) = &req.avatar_emoji {
        // An emoji replaces the photo.
        sqlx::query("UPDATE conversations SET avatar_emoji = $2, avatar_media_id = CASE WHEN $2 IS NULL THEN avatar_media_id END WHERE id = $1")
            .bind(id).bind(emoji).execute(&mut *tx).await?;
    }
    if let Some(list) = quick_reactions {
        sqlx::query("UPDATE conversations SET quick_reactions = $2 WHERE id = $1").bind(id).bind(list).execute(&mut *tx).await?;
    }
    if let Some(value) = description {
        set_group_text(&mut tx, id, auth.user_id, GroupText::Description, value).await?;
    }
    if let Some(value) = ai_instructions {
        set_group_text(&mut tx, id, auth.user_id, GroupText::AiInstructions, value).await?;
    }
    let mut visibility_changed = false;
    if let Some(value) = visibility {
        visibility_changed = set_visibility(&mut tx, id, auth.user_id, value).await?;
    }
    let mut start_backfill = false;
    if let Some(on) = req.ai_memory_enabled {
        let backfill = on && req.ai_memory_backfill == Some(true);
        start_backfill = crate::ai::memory::store::set_enabled(&mut tx, id, auth.user_id, on, backfill).await? && backfill;
    }
    if let Some(blocked) = req.agents_blocked {
        set_agents_blocked(&mut tx, id, auth.user_id, membership.is_group(), blocked).await?;
    }
    if let Some(wanted) = &req.ai_cloud_provider {
        let name = display_name(&mut tx, auth.user_id).await?;
        if let Some(line) = crate::ai::consent::set(&mut tx, state.ai.as_ref(), id, wanted.as_deref(), &name).await? {
            post_admin_line(&mut tx, id, auth.user_id, &line).await?;
        }
    }
    if let Some(role) = new_member_role {
        sqlx::query("UPDATE conversations SET new_member_role = $2 WHERE id = $1").bind(id).bind(role).execute(&mut *tx).await?;
    }
    let conversation = fetch_conversation(&mut tx, id).await?;
    events::emit(&mut tx, Some(id), EventType::ConversationUpdated, &json!({ "conversation": conversation })).await?;
    tx.commit().await?;
    if visibility_changed {
        events::poke_everyone(&state);
    } else {
        events::poke_conversation(&state, id).await;
    }
    if start_backfill {
        crate::ai::memory::spawn_backfill(&state, id);
    }
    Ok(Json(conversation))
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct AddMemberReq {
    pub user_id: Uuid,
}

#[utoipa::path(
    post,
    path = "/conversations/{id}/members",
    operation_id = "addMember",
    tag = "Conversations",
    summary = r#"Add a member"#,
    description = r#"Group admins. The person starts with nothing unread and a line « X a rejoint la conversation » is written. Already a member: nothing changes. In a Bijou's discussion, it invites to the Bijou, for whoever may invite (the person joins by answering)."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 400, description = r#"`bad_request`: a direct conversation, an unknown or deleted user."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `not_admin`; `forbidden`: a Bijou I may not invite to; `blocked`: the person blocked me."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: a Bijou hidden from me."#, body = crate::error::ErrorBody),
        (status = 409, description = r#"`bijou_closed`: the Bijou is cancelled or over."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn add_member_route(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Json(req): Json<AddMemberReq>) -> AppResult<StatusCode> {
    // The connection goes back to the pool before the next step takes one.
    let bijou = {
        let mut conn = state.db.acquire().await?;
        crate::bijoux::discussion::bijou_of(&mut conn, id).await?
    };
    if let Some(bijou) = bijou {
        authz::require_member(&state.db, id, auth.user_id).await?;
        // The block is checked there, once the right to invite is.
        crate::bijoux::discussion::invite_from_settings(&state, id, bijou, auth.user_id, req.user_id).await?;
        return Ok(StatusCode::NO_CONTENT);
    }
    authz::require_group_admin(&state.db, id, auth.user_id, "direct conversations have fixed members").await?;
    require_not_blocked_by(&state, req.user_id, auth.user_id).await?;
    let mut tx = events::begin(&state.db).await?;
    let role: String = sqlx::query_scalar("SELECT new_member_role FROM conversations WHERE id = $1").bind(id).fetch_one(&mut *tx).await?;
    let added = add_member(&mut tx, id, req.user_id, &role).await?;
    if let Some(user) = &added {
        announce_newcomer(&mut tx, id, user, Some(auth.user_id)).await?;
    }
    tx.commit().await?;
    if added.is_some() {
        events::poke_conversation(&state, id).await;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// 403 `blocked` when `person` blocked `me`: I cannot add them to a group (#3). Checked once I may act there, so the
/// code tells nothing to someone who may not.
async fn require_not_blocked_by(state: &AppState, person: Uuid, me: Uuid) -> AppResult<()> {
    if crate::moderation::has_blocked(&state.db, person, me).await? {
        return Err(AppError::new(ErrorCode::Blocked, "this person blocked you"));
    }
    Ok(())
}

/// After `add_member`: the « X a rejoint la conversation » line and the conversation bundle for the newcomer.
/// `added_by` is the admin who added them, None when they joined a public group themselves.
pub(crate) async fn announce_newcomer(conn: &mut events::EventTx, id: Uuid, user: &UserDto, added_by: Option<Uuid>) -> AppResult<()> {
    // A discreet line for everyone, never pushed. It counts as unread like any message
    // (last_seq - last_read_seq), except for the newcomer and the admin who added them when
    // they had read everything before it.
    let line = crate::messages::insert_system_message(conn, id, user.id, &crate::messages::joined_body(&user.display_name)).await?;
    crate::messages::advance_read_if_caught_up(conn, id, user.id, line.seq).await?;
    if let Some(admin) = added_by {
        crate::messages::advance_read_if_caught_up(conn, id, admin, line.seq).await?;
    }
    // The new member's cursor predates the join: hand them the conversation itself
    // (same shape as the since=0 snapshot), which their incremental sync would not otherwise contain.
    let data = crate::sync::conversations_data(conn, &[id]).await?;
    let conversation = data.conversations.into_iter().next().ok_or_else(|| AppError::not_found("conversation not found"))?;
    events::emit(
        conn,
        Some(id),
        EventType::ConversationUpdated,
        &json!({ "conversation": conversation, "members": data.members, "messages": data.messages, "reactions": data.reactions }),
    )
    .await?;
    Ok(())
}

/// Joins a public group with the group's `new_member_role`, like an admin adding you. Already a member: same
/// answer, nothing happens. A private group, a direct conversation or an unknown id: 404, so that nothing is revealed.
/// A group without an owner (every human left) gets one by the usual rule: the newcomer, alone, becomes owner and admin.
#[utoipa::path(
    post,
    path = "/conversations/{id}/join",
    operation_id = "joinPublicGroup",
    tag = "Conversations",
    summary = r#"Join a public group"#,
    description = r#"I join with the group's role for new members and can read its whole history. Already a member: nothing changes."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"The group and its members."#, body = crate::conversations::ConversationWithMembers),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: a private group, a direct or unknown conversation."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn join(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<Json<ConversationWithMembers>> {
    let mut tx = events::begin(&state.db).await?;
    // Two people coming back to an abandoned group must not both become its owner, and a join must not
    // slip past a switch to private. `events::begin` already serializes the writers; the row lock keeps
    // this true on its own.
    let row: Option<(String, String, Option<Uuid>)> = sqlx::query_as(
        "SELECT visibility, new_member_role, owner_user_id FROM conversations WHERE id = $1 AND kind = 'group' FOR UPDATE",
    )
    .bind(id)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((_, role, owner)) = row.filter(|(visibility, _, _)| visibility == "public") else {
        return Err(AppError::not_found("no public group with this id"));
    };
    let joined = add_member(&mut tx, id, auth.user_id, &role).await?;
    if joined.is_some() && owner.is_none() {
        if let Some(new_owner) = owner_candidate(&mut tx, id).await? {
            make_admin(&mut tx, id, new_owner).await?;
            sqlx::query("UPDATE conversations SET owner_user_id = $2 WHERE id = $1").bind(id).bind(new_owner).execute(&mut *tx).await?;
            // The conversation bundle `announce_newcomer` emits carries the new owner.
        }
    }
    if let Some(user) = &joined {
        announce_newcomer(&mut tx, id, user, None).await?;
    }
    let conversation = fetch_conversation(&mut tx, id).await?;
    let members = fetch_members(&mut tx, id).await?;
    tx.commit().await?;
    if joined.is_some() {
        events::poke_conversation(&state, id).await;
    }
    Ok(Json(ConversationWithMembers { conversation, members, skipped_member_ids: vec![] }))
}

#[utoipa::path(
    delete,
    path = "/conversations/{id}/members/{user_id}",
    operation_id = "removeMember",
    tag = "Conversations",
    summary = r#"Remove a member, or leave"#,
    description = r#"Removing oneself is leaving the group; removing someone else is for admins. The owner cannot be removed, nor leave while another human is in the group: they hand it over first."#,
    params(
        ("id", description = r#"Id of the conversation."#),
        ("user_id", description = r#"Id of the member."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 400, description = r#"`bad_request`: a direct conversation."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `not_admin`; `forbidden`: the owner."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: not a member."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn remove_member(State(state): State<AppState>, auth: AuthUser, Path((id, user_id)): Path<(Uuid, Uuid)>) -> AppResult<StatusCode> {
    let m = authz::require_member(&state.db, id, auth.user_id).await?;
    if !m.is_group() {
        return Err(AppError::bad_request("you cannot leave a direct conversation"));
    }
    if user_id != auth.user_id && !m.is_admin() {
        return Err(AppError::new(ErrorCode::NotAdmin, "only admins can remove members"));
    }
    let bijou = {
        let mut conn = state.db.acquire().await?;
        crate::bijoux::discussion::bijou_of(&mut conn, id).await?
    };
    if let Some(bijou) = bijou {
        crate::bijoux::discussion::remove(&state, id, bijou, auth.user_id, user_id).await?;
        return Ok(StatusCode::NO_CONTENT);
    }
    let mut tx = events::begin(&state.db).await?;
    if owner_of(&mut tx, id).await? == Some(user_id) {
        if user_id != auth.user_id {
            return Err(AppError::new(ErrorCode::Forbidden, "the owner cannot be removed"));
        }
        let others: bool = sqlx::query_scalar(
            "SELECT EXISTS (SELECT 1 FROM members m JOIN users u ON u.id = m.user_id
                            WHERE m.conversation_id = $1 AND m.user_id <> $2 AND u.kind = 'human')",
        )
        .bind(id).bind(user_id).fetch_one(&mut *tx).await?;
        if others {
            return Err(AppError::new(ErrorCode::Forbidden, "the owner must name another owner before leaving"));
        }
    }
    if !leave_group(&mut tx, id, user_id).await? {
        return Err(AppError::not_found("not a member"));
    }
    tx.commit().await?;
    events::poke_conversation(&state, id).await;
    events::poke_users(&state, &[user_id]);
    // A departed king loses the crown now rather than at the next periodic pass. The member is
    // already removed: a failed recompute is only logged.
    if let Err(error) = crate::stats::recompute_king(&state, id).await {
        tracing::warn!(%error, conversation_id = %id, "king recompute failed");
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Removes the member and emits `member.removed`. When the owner left (account deleted, or last human)
/// or the group had none, the earliest-joined human admin, else the earliest-joined human, becomes owner
/// (and admin); without humans the group keeps no owner. False when `user_id` was not a member.
/// The caller checks who may leave, pokes and recomputes the king.
pub(crate) async fn leave_group(conn: &mut events::EventTx, id: Uuid, user_id: Uuid) -> AppResult<bool> {
    // The row carries my private choice for the conversation (`auto_save_photos`): it goes with it.
    let removed: Option<Option<bool>> =
        sqlx::query_scalar("DELETE FROM members WHERE conversation_id = $1 AND user_id = $2 RETURNING auto_save_photos")
            .bind(id).bind(user_id).fetch_optional(&mut **conn).await?;
    let Some(auto_save_photos) = removed else {
        return Ok(false);
    };
    events::emit(conn, Some(id), EventType::MemberRemoved, &json!({ "conversation_id": id, "user_id": user_id })).await?;
    if auto_save_photos.is_some() {
        // My devices refetch `GET /settings` and drop the forgotten choice; joining again starts from the account's.
        events::emit_private(conn, user_id, EventType::SettingsChanged, &json!({})).await?;
    }
    crate::ai::memory::store::forget_member(conn, id, user_id).await?;

    let owner = owner_of(conn, id).await?;
    if owner.is_some() && owner != Some(user_id) {
        return Ok(true);
    }
    let successor = owner_candidate(conn, id).await?;
    if successor.is_none() && owner.is_none() {
        return Ok(true);
    }
    if let Some(successor) = successor {
        make_admin(conn, id, successor).await?;
        if owner.is_some() {
            let name = display_name(conn, successor).await?;
            post_admin_line(conn, id, successor, &crate::messages::owner_succession_body(&name)).await?;
        }
    }
    sqlx::query("UPDATE conversations SET owner_user_id = $2 WHERE id = $1").bind(id).bind(successor).execute(&mut **conn).await?;
    let conversation = fetch_conversation(conn, id).await?;
    events::emit(conn, Some(id), EventType::ConversationUpdated, &json!({ "conversation": conversation })).await?;
    Ok(true)
}

/// Who becomes owner of a group that has none: the earliest-joined human admin, else the earliest-joined human.
async fn owner_candidate(conn: &mut PgConnection, id: Uuid) -> AppResult<Option<Uuid>> {
    Ok(sqlx::query_scalar(
        "SELECT m.user_id FROM members m JOIN users u ON u.id = m.user_id
         WHERE m.conversation_id = $1 AND u.kind = 'human'
         ORDER BY (m.role = 'admin') DESC, m.joined_at, m.user_id LIMIT 1",
    )
    .bind(id).fetch_optional(&mut *conn).await?)
}

/// The group's owner, read inside the caller's transaction.
async fn owner_of(conn: &mut PgConnection, id: Uuid) -> AppResult<Option<Uuid>> {
    Ok(sqlx::query_scalar("SELECT owner_user_id FROM conversations WHERE id = $1").bind(id).fetch_one(&mut *conn).await?)
}

/// Gives `user_id` the admin role; emits `member.updated` when it changed.
async fn make_admin(conn: &mut events::EventTx, id: Uuid, user_id: Uuid) -> AppResult<()> {
    set_role(conn, id, user_id, "admin").await.map(|_| ())
}

/// Writes the role; emits `member.updated` and returns true when it changed.
async fn set_role(conn: &mut events::EventTx, id: Uuid, user_id: Uuid, role: &str) -> AppResult<bool> {
    let member = sqlx::query_as::<_, MemberDto>(&format!(
        "UPDATE members SET role = $3 WHERE conversation_id = $1 AND user_id = $2 AND role <> $3 RETURNING {MEMBER_COLUMNS}"
    ))
    .bind(id).bind(user_id).bind(role).fetch_optional(&mut **conn).await?;
    let Some(member) = member else { return Ok(false) };
    events::emit(conn, Some(id), EventType::MemberUpdated, &json!({ "conversation_id": id, "member": member })).await?;
    Ok(true)
}

/// A human member of the group, read inside the caller's transaction: 404 when not a member, 400 for a bot.
async fn human_member_name(conn: &mut PgConnection, id: Uuid, user_id: Uuid) -> AppResult<String> {
    let row: Option<(String, String)> = sqlx::query_as(
        "SELECT u.display_name, u.kind FROM members m JOIN users u ON u.id = m.user_id WHERE m.conversation_id = $1 AND m.user_id = $2",
    )
    .bind(id).bind(user_id).fetch_optional(&mut *conn).await?;
    let (name, kind) = row.ok_or_else(|| AppError::not_found("not a member"))?;
    if kind != "human" {
        return Err(AppError::bad_request("the AI stays a member"));
    }
    Ok(name)
}

async fn display_name(conn: &mut PgConnection, user_id: Uuid) -> AppResult<String> {
    Ok(sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(user_id).fetch_one(&mut *conn).await?)
}

/// Posts a role or owner line authored by `actor` (never pushed), read for them if they had read everything before it.
async fn post_admin_line(conn: &mut events::EventTx, id: Uuid, actor: Uuid, body: &str) -> AppResult<()> {
    let line = crate::messages::insert_system_message(conn, id, actor, body).await?;
    crate::messages::advance_read_if_caught_up(conn, id, actor, line.seq).await?;
    Ok(())
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct SetRoleReq {
    /// `admin` or `member`.
    pub role: String,
}

/// `PATCH /conversations/{id}/members/{user_id}`: an admin gives or takes the admin role (never the owner's).
#[utoipa::path(
    patch,
    path = "/conversations/{id}/members/{user_id}",
    operation_id = "setMemberRole",
    tag = "Conversations",
    summary = r#"Make admin, or take the role back"#,
    description = r#"Group admins. Never for the owner (who stays admin) nor an AI (always a member)."#,
    params(
        ("id", description = r#"Id of the conversation."#),
        ("user_id", description = r#"Id of the member."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 400, description = r#"`bad_request`: a direct conversation, an unknown role, an AI."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `not_admin`; `forbidden`: the owner."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: not a member."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn set_member_role(State(state): State<AppState>, auth: AuthUser, Path((id, user_id)): Path<(Uuid, Uuid)>, Json(req): Json<SetRoleReq>) -> AppResult<StatusCode> {
    authz::require_group_admin(&state.db, id, auth.user_id, "direct conversations have no admins").await?;
    let role = validate_role(&req.role)?;
    let mut tx = events::begin(&state.db).await?;
    let target = human_member_name(&mut tx, id, user_id).await?;
    if owner_of(&mut tx, id).await? == Some(user_id) {
        return Err(AppError::new(ErrorCode::Forbidden, "the owner stays admin"));
    }
    if !set_role(&mut tx, id, user_id, role).await? {
        return Ok(StatusCode::NO_CONTENT);
    }
    let actor = display_name(&mut tx, auth.user_id).await?;
    let body = crate::messages::role_body(&actor, &target, role == "admin", user_id == auth.user_id);
    post_admin_line(&mut tx, id, auth.user_id, &body).await?;
    // The organizers of a Bijou are the admins of its discussion.
    let bijou = bijou_changed(&mut tx, id).await?;
    tx.commit().await?;
    events::poke_conversation(&state, id).await;
    if let Some((row, audience)) = bijou {
        crate::bijoux::store::poke(&state, &row, &audience);
    }
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct TransferOwnerReq {
    pub user_id: Uuid,
}

/// `PUT /conversations/{id}/owner`: the owner hands the group to another human member, who becomes admin
/// if needed. The former owner stays admin.
#[utoipa::path(
    put,
    path = "/conversations/{id}/owner",
    operation_id = "transferOwnership",
    tag = "Conversations",
    summary = r#"Hand the group over"#,
    description = r#"The owner only. The new owner becomes admin if needed; the former one stays admin."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 400, description = r#"`bad_request`: a direct conversation, an AI."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`; `forbidden`: not the owner."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: not a member."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn transfer_owner(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Json(req): Json<TransferOwnerReq>) -> AppResult<StatusCode> {
    let m = authz::require_member(&state.db, id, auth.user_id).await?;
    if !m.is_group() {
        return Err(AppError::bad_request("direct conversations have no owner"));
    }
    let mut tx = events::begin(&state.db).await?;
    if owner_of(&mut tx, id).await? != Some(auth.user_id) {
        return Err(AppError::new(ErrorCode::Forbidden, "only the owner can do this"));
    }
    if req.user_id == auth.user_id {
        return Ok(StatusCode::NO_CONTENT);
    }
    let target = human_member_name(&mut tx, id, req.user_id).await?;
    make_admin(&mut tx, id, req.user_id).await?;
    sqlx::query("UPDATE conversations SET owner_user_id = $2 WHERE id = $1").bind(id).bind(req.user_id).execute(&mut *tx).await?;
    let actor = display_name(&mut tx, auth.user_id).await?;
    post_admin_line(&mut tx, id, auth.user_id, &crate::messages::owner_transferred_body(&actor, &target)).await?;
    let conversation = fetch_conversation(&mut tx, id).await?;
    events::emit(&mut tx, Some(id), EventType::ConversationUpdated, &json!({ "conversation": conversation })).await?;
    // The owner of a Bijou is the owner of its discussion.
    crate::bijoux::discussion::owner_changed(&mut tx, id, req.user_id).await?;
    let bijou = bijou_changed(&mut tx, id).await?;
    tx.commit().await?;
    events::poke_conversation(&state, id).await;
    if let Some((row, audience)) = bijou {
        crate::bijoux::store::poke(&state, &row, &audience);
    }
    Ok(StatusCode::NO_CONTENT)
}

/// When `id` is the discussion of a Bijou: `bijou.changed` for its readers, inside the caller's transaction.
/// Returns the Bijou and who to poke after the commit.
async fn bijou_changed(conn: &mut events::EventTx, id: Uuid) -> AppResult<Option<(crate::bijoux::store::BijouRow, Vec<Uuid>)>> {
    let Some(bijou) = crate::bijoux::discussion::bijou_of(conn, id).await? else { return Ok(None) };
    let Some(row) = crate::bijoux::store::read(conn, bijou).await? else { return Ok(None) };
    crate::bijoux::store::changed(conn, &row, &[]).await?;
    let audience = crate::bijoux::store::audience(conn, &row).await?;
    Ok(Some((row, audience)))
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct MuteReq {
    /// `null` or absent: unmute.
    #[serde(default, with = "time::serde::rfc3339::option")]
    pub muted_until: Option<OffsetDateTime>,
}

#[utoipa::path(
    put,
    path = "/conversations/{id}/mute",
    operation_id = "muteConversation",
    tag = "Conversations",
    summary = r#"Mute notifications"#,
    description = r#"For me only; `muted_until` absent or null unmutes. A mention by a person still notifies."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation)."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn mute(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Json(req): Json<MuteReq>) -> AppResult<StatusCode> {
    authz::require_member(&state.db, id, auth.user_id).await?;
    let mut tx = events::begin(&state.db).await?;
    let member = sqlx::query_as::<_, MemberDto>(&format!(
        "UPDATE members SET muted_until = $3 WHERE conversation_id = $1 AND user_id = $2 RETURNING {MEMBER_COLUMNS}"
    ))
    .bind(id).bind(auth.user_id).bind(req.muted_until).fetch_one(&mut *tx).await?;
    events::emit(&mut tx, Some(id), EventType::MemberUpdated, &json!({ "conversation_id": id, "member": member })).await?;
    tx.commit().await?;
    events::poke_users(&state, &[auth.user_id]);
    Ok(StatusCode::NO_CONTENT)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn visibility_validation() {
        assert_eq!(validate_visibility("private").unwrap(), "private");
        assert_eq!(validate_visibility("public").unwrap(), "public");
        assert!(validate_visibility("Public").is_err());
        assert!(validate_visibility("").is_err());
    }

    #[test]
    fn group_text_validation() {
        assert_eq!(validate_group_text("d", None, 5).unwrap(), None);
        assert_eq!(validate_group_text("d", Some(" \n ".into()), 5).unwrap(), None);
        assert_eq!(validate_group_text("d", Some(" ééééé ".into()), 5).unwrap(), Some("ééééé".into()));
        assert!(validate_group_text("d", Some("éééééé".into()), 5).is_err());
    }

    #[test]
    fn direct_key_is_order_independent() {
        let a = Uuid::new_v4();
        let b = Uuid::new_v4();
        assert_eq!(direct_key(a, b), direct_key(b, a));
        assert_ne!(direct_key(a, b), direct_key(a, Uuid::new_v4()));
    }

    #[test]
    fn title_validation() {
        assert!(validate_title(None).is_err());
        assert!(validate_title(Some("   ")).is_err());
        assert_eq!(validate_title(Some("  Vacances ")).unwrap(), "Vacances");
        assert!(validate_title(Some(&"x".repeat(81))).is_err());
    }
}
