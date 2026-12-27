//! The discussion of a Bijou: a private group whose members are the people who go (or maybe), plus the AI.

use serde_json::json;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{
    cards, notify,
    routes::{announce, concerned, display_name, lock_open, post_line, touch},
    rules::{self, ValidBijou},
    store::{self, BijouRow},
    text, Status,
};
use crate::{
    conversations,
    dto::BOT_USER_ID,
    error::{AppError, AppResult, ErrorCode},
    events::{self, EventType},
    state::AppState,
};

/// Creates the discussion inside the caller's transaction: a private group named after the Bijou, with its
/// description (no 500-character limit here) and banner as photo; humans added later join as `member`.
/// The owner is its admin, the AI a member.
pub async fn create(conn: &mut events::EventTx, owner: Uuid, bijou: &ValidBijou, banner: Option<Uuid>) -> AppResult<Uuid> {
    let id = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO conversations (id, kind, title, description, avatar_media_id, owner_user_id, visibility, new_member_role)
         VALUES ($1, 'group', $2, $3, $4, $5, 'private', 'member')",
    )
    .bind(id)
    .bind(&bijou.title)
    .bind(&bijou.description)
    .bind(banner)
    .bind(owner)
    .execute(&mut **conn)
    .await?;
    let conversation = conversations::fetch_conversation(conn, id).await?;
    events::emit(conn, Some(id), EventType::ConversationUpdated, &json!({ "conversation": conversation })).await?;
    conversations::add_member(conn, id, owner, "admin").await?;
    conversations::add_member(conn, id, BOT_USER_ID, "member").await?;
    Ok(id)
}

/// The Bijou a conversation is the discussion of.
pub async fn bijou_of(conn: &mut PgConnection, conversation_id: Uuid) -> AppResult<Option<Uuid>> {
    Ok(sqlx::query_scalar("SELECT id FROM bijoux WHERE conversation_id = $1").bind(conversation_id).fetch_optional(conn).await?)
}

/// The discussion follows the Bijou's title, description and banner (as its photo).
pub async fn sync_about(conn: &mut events::EventTx, row: &BijouRow) -> AppResult<()> {
    sqlx::query("UPDATE conversations SET title = $2, description = $3, avatar_media_id = $4 WHERE id = $1")
        .bind(row.conversation_id)
        .bind(&row.title)
        .bind(&row.description)
        .bind(row.banner_media_id)
        .execute(&mut **conn)
        .await?;
    let conversation = conversations::fetch_conversation(conn, row.conversation_id).await?;
    events::emit(conn, Some(row.conversation_id), EventType::ConversationUpdated, &json!({ "conversation": conversation })).await?;
    Ok(())
}

/// After someone left the discussion (after the commit): a departed king loses the crown now. Only logged.
pub async fn recompute_king(state: &AppState, conversation_id: Uuid) {
    if let Err(error) = crate::stats::recompute_king(state, conversation_id).await {
        tracing::warn!(%error, %conversation_id, "king recompute failed");
    }
}

/// `POST /conversations/{id}/members` on a discussion: invites `user` to the Bijou, with the right to invite
/// (not the admin role). They join the discussion only by answering. Someone with an answer is left alone.
pub async fn invite_from_settings(state: &AppState, conversation_id: Uuid, bijou_id: Uuid, actor: Uuid, user: Uuid) -> AppResult<()> {
    let mut tx = events::begin(&state.db).await?;
    let (row, viewer) = lock_open(&mut tx, bijou_id, actor).await?;
    debug_assert_eq!(row.conversation_id, conversation_id);
    if !rules::can_invite(row.is_public(), row.guests_can_invite, &viewer) {
        return Err(AppError::new(ErrorCode::Forbidden, "you may not invite to this bijou"));
    }
    // Only now, so the code tells nothing to someone who may not invite (#3).
    if crate::moderation::has_blocked(&mut *tx, user, actor).await? {
        return Err(AppError::new(ErrorCode::Blocked, "this person blocked you"));
    }
    let kind: Option<(String, bool)> = sqlx::query_as("SELECT kind, deleted_at IS NOT NULL FROM users WHERE id = $1")
        .bind(user)
        .fetch_optional(&mut *tx)
        .await?;
    match kind {
        None => return Err(AppError::bad_request(format!("unknown user {user}"))),
        Some((_, true)) => return Err(AppError::bad_request("this account was deleted")),
        Some((kind, _)) if kind != "human" => return Err(AppError::bad_request("only people are invited to a bijou")),
        Some(_) => {}
    }
    let has_row: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM bijou_responses WHERE bijou_id = $1 AND user_id = $2)")
        .bind(row.id)
        .bind(user)
        .fetch_one(&mut *tx)
        .await?;
    if has_row || !store::set_response(&mut tx, &row, user, Some(Status::Invited), Some(actor)).await? {
        tx.rollback().await?;
        return Ok(());
    }
    let (audience, card_conversations) = touch(&mut tx, &row).await?;
    let name = display_name(&mut tx, actor).await?;
    tx.commit().await?;
    announce(state, &row, &audience, &card_conversations).await;
    notify::invited(state, &name, &row.title, row.starts_at, row.id, vec![user]);
    Ok(())
}

/// What uninviting did, for after the commit.
pub(super) struct Uninvited {
    target: Uuid,
    told: Vec<Uuid>,
    card_conversations: Vec<Uuid>,
    /// The organizer's name, when the person is notified.
    notice: Option<String>,
}

/// Inside the transaction of an open Bijou: `target` answers « Non » (leaving by themselves, or taken out of a
/// public Bijou), or loses their answer (taken out of a private one by an organizer); they leave the
/// discussion either way. None when nothing changed. Someone who was going or maybe is notified when it is
/// not their own doing.
pub(super) async fn uninvite(conn: &mut events::EventTx, row: &BijouRow, actor: Uuid, target: Uuid) -> AppResult<Option<Uninvited>> {
    let before = store::status_of(conn, row.id, target).await?;
    // No answer row: nothing to take back (an answer would otherwise be made up on a public Bijou).
    if before.is_none() {
        return Ok(None);
    }
    let status = if target == actor || row.is_public() { Some(Status::Declined) } else { None };
    if !store::set_response(conn, row, target, status, None).await? {
        return Ok(None);
    }
    // An uninvited person no longer sees a private Bijou: they are told too, and refetch to a 404.
    store::changed(conn, row, &[target]).await?;
    let card_conversations = cards::refresh_cards(conn, row.id).await?;
    let mut told = vec![target];
    told.extend(store::audience(conn, row).await?);
    let notice = if target != actor && matches!(before, Some(Status::Going | Status::Maybe)) {
        Some(display_name(conn, actor).await?)
    } else {
        None
    };
    Ok(Some(Uninvited { target, told, card_conversations, notice }))
}

/// After the commit of `uninvite`: the events, the notification, the crown.
pub(super) async fn uninvited(state: &AppState, row: &BijouRow, done: Uninvited) {
    announce(state, row, &done.told, &done.card_conversations).await;
    if let Some(name) = done.notice {
        notify::uninvited(state, row, &name, done.target);
    }
    recompute_king(state, row.conversation_id).await;
}

/// `DELETE /conversations/{id}/members/{target}` on a discussion. Leaving is answering « Non »; an organizer
/// removing someone uninvites them like `DELETE /bijoux/{id}/invitations/{user_id}`. The owner never leaves nor
/// is removed (403). Once the Bijou is cancelled or over, answers are frozen: only the membership goes, as for
/// the AI.
pub async fn remove(state: &AppState, conversation_id: Uuid, bijou_id: Uuid, actor: Uuid, target: Uuid) -> AppResult<()> {
    let mut tx = events::begin(&state.db).await?;
    let row = store::lock(&mut tx, bijou_id).await?.ok_or_else(|| AppError::not_found("no bijou with this id"))?;
    let viewer = store::viewer(&mut tx, &row, actor).await?;
    if target != actor && !viewer.organizer {
        return Err(AppError::new(ErrorCode::NotAdmin, "only admins can remove members"));
    }
    // The AI cannot be added back to a discussion: it never leaves one.
    if target == BOT_USER_ID {
        return Err(AppError::new(ErrorCode::Forbidden, "the AI stays in a bijou discussion"));
    }
    if target == row.owner_id {
        let why = if target == actor { "the owner cannot leave their own bijou" } else { "the owner cannot be removed" };
        return Err(AppError::new(ErrorCode::Forbidden, why));
    }
    let human: bool = sqlx::query_scalar("SELECT kind = 'human' FROM users WHERE id = $1")
        .bind(target)
        .fetch_optional(&mut *tx)
        .await?
        .unwrap_or(false);
    let closed = row.cancelled_at.is_some() || rules::is_past(row.starts_at, row.ends_at, OffsetDateTime::now_utc());
    if target == actor && human {
        // Leaving is answering « Non »: the same discreet line as `respond`, never pushed. A removal says nothing.
        // Written first: any refusal below rolls it back with the rest.
        let name = display_name(&mut tx, target).await?;
        crate::messages::insert_system_message(&mut tx, conversation_id, target, &crate::messages::left_body(&name)).await?;
    }
    if !human || closed {
        if !conversations::leave_group(&mut tx, conversation_id, target).await? {
            return Err(AppError::not_found("not a member"));
        }
        tx.commit().await?;
        announce(state, &row, &[target], &[]).await;
        recompute_king(state, conversation_id).await;
        return Ok(());
    }
    let done = uninvite(&mut tx, &row, actor, target).await?.ok_or_else(|| AppError::not_found("not a member"))?;
    tx.commit().await?;
    uninvited(state, &row, done).await;
    Ok(())
}

/// The discussion changed hands (`PUT /conversations/{id}/owner`): the Bijou follows.
pub async fn owner_changed(conn: &mut PgConnection, conversation_id: Uuid, new_owner: Uuid) -> AppResult<()> {
    sqlx::query("UPDATE bijoux SET owner_id = $2 WHERE conversation_id = $1").bind(conversation_id).bind(new_owner).execute(conn).await?;
    Ok(())
}

/// Before an account's groups are left (`DELETE /users/me`), inside its transaction. Each Bijou it owns goes to
/// the earliest human organizer of the discussion, or is cancelled without one (when still open). Then its
/// answers, suggestions and calendar token go, and every Bijou it answered is refreshed. Returns the Bijoux
/// cancelled here, for `notify_cancelled` after the commit.
pub async fn on_account_deleted(conn: &mut events::EventTx, user: Uuid) -> AppResult<Vec<Uuid>> {
    let owned: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM bijoux WHERE owner_id = $1 ORDER BY created_at FOR UPDATE")
        .bind(user)
        .fetch_all(&mut **conn)
        .await?;
    let mut cancelled = Vec::new();
    for id in owned {
        let row = store::read(conn, id).await?.ok_or_else(|| AppError::internal("owned bijou vanished"))?;
        let successor: Option<Uuid> = sqlx::query_scalar(
            "SELECT m.user_id FROM members m JOIN users u ON u.id = m.user_id
             WHERE m.conversation_id = $1 AND m.user_id <> $2 AND m.role = 'admin' AND u.kind = 'human' AND u.deleted_at IS NULL
             ORDER BY m.joined_at, m.user_id LIMIT 1",
        )
        .bind(row.conversation_id)
        .bind(user)
        .fetch_optional(&mut **conn)
        .await?;
        if let Some(successor) = successor {
            sqlx::query("UPDATE conversations SET owner_user_id = $2 WHERE id = $1")
                .bind(row.conversation_id)
                .bind(successor)
                .execute(&mut **conn)
                .await?;
            owner_changed(conn, row.conversation_id, successor).await?;
            let name = display_name(conn, successor).await?;
            post_line(conn, &row, successor, &crate::messages::owner_succession_body(&name)).await?;
            let conversation = conversations::fetch_conversation(conn, row.conversation_id).await?;
            events::emit(conn, Some(row.conversation_id), EventType::ConversationUpdated, &json!({ "conversation": conversation })).await?;
            continue;
        }
        if row.cancelled_at.is_some() || rules::is_past(row.starts_at, row.ends_at, OffsetDateTime::now_utc()) {
            continue;
        }
        sqlx::query("UPDATE bijoux SET cancelled_at = now(), cancelled_by = $2 WHERE id = $1").bind(id).bind(user).execute(&mut **conn).await?;
        let name = display_name(conn, user).await?;
        post_line(conn, &row, user, &text::cancelled_line(&name)).await?;
        cancelled.push(id);
    }
    let answered: Vec<Uuid> = sqlx::query_scalar("DELETE FROM bijou_responses WHERE user_id = $1 RETURNING bijou_id")
        .bind(user)
        .fetch_all(&mut **conn)
        .await?;
    let mut touched: Vec<Uuid> = answered.into_iter().chain(cancelled.iter().copied()).collect();
    touched.sort();
    touched.dedup();
    for id in touched {
        let Some(row) = store::read(conn, id).await? else { continue };
        store::changed(conn, &row, &[]).await?;
        cards::refresh_cards(conn, id).await?;
    }
    sqlx::query("DELETE FROM bijou_suggestions WHERE proposer_id = $1").bind(user).execute(&mut **conn).await?;
    sqlx::query("UPDATE bijou_suggestions SET yes_user_ids = array_remove(yes_user_ids, $1) WHERE $1 = ANY(yes_user_ids)")
        .bind(user)
        .execute(&mut **conn)
        .await?;
    sqlx::query("UPDATE users SET calendar_feed_token = NULL WHERE id = $1").bind(user).execute(&mut **conn).await?;
    Ok(cancelled)
}

/// After the commit of `on_account_deleted`: « 💎 Bijou annulé » to everyone still concerned.
pub async fn notify_cancelled(state: &AppState, user: Uuid, cancelled: &[Uuid]) -> AppResult<()> {
    let mut conn = state.db.acquire().await?;
    for id in cancelled {
        let Some(row) = store::read(&mut conn, *id).await? else { continue };
        let recipients = concerned(&mut conn, &row, user).await?;
        notify::cancelled(state, &row, recipients);
    }
    Ok(())
}
