use sqlx::{PgConnection, PgPool};
use time::OffsetDateTime;
use uuid::Uuid;

use crate::error::{AppError, AppResult, ErrorCode};

#[derive(Debug, Clone, sqlx::FromRow)]
pub struct Membership {
    pub role: String,
    pub last_read_seq: i64,
    pub muted_until: Option<OffsetDateTime>,
    pub marked_unread: bool,
    pub conversation_kind: String,
    pub last_seq: i64,
}

impl Membership {
    pub fn is_admin(&self) -> bool {
        self.role == "admin"
    }
    pub fn is_group(&self) -> bool {
        self.conversation_kind == "group"
    }
}

/// Every action on a conversation starts here. A missing conversation is reported
/// as `not_member` too, so callers cannot probe for ids. Takes the pool or, inside a transaction, its connection.
pub async fn require_member<'e, E: sqlx::PgExecutor<'e>>(db: E, conversation_id: Uuid, user_id: Uuid) -> AppResult<Membership> {
    let m = sqlx::query_as::<_, Membership>(
        "SELECT m.role, m.last_read_seq, m.muted_until, m.marked_unread, c.kind AS conversation_kind, c.last_seq
         FROM members m JOIN conversations c ON c.id = m.conversation_id
         WHERE m.conversation_id = $1 AND m.user_id = $2",
    )
    .bind(conversation_id)
    .bind(user_id)
    .fetch_optional(db)
    .await?;
    m.ok_or_else(|| AppError::new(ErrorCode::NotMember, "you are not a member of this conversation"))
}

pub async fn require_admin(db: &PgPool, conversation_id: Uuid, user_id: Uuid) -> AppResult<Membership> {
    let m = require_member(db, conversation_id, user_id).await?;
    if !m.is_admin() {
        return Err(AppError::new(ErrorCode::NotAdmin, "only admins can do this"));
    }
    Ok(m)
}

/// The media must be an image (not a voice recording, not a file) uploaded by `user_id`: photos and avatars.
pub async fn require_own_media(conn: &mut PgConnection, media_id: Uuid, user_id: Uuid) -> AppResult<()> {
    let owned: Option<(Uuid,)> = sqlx::query_as(
        "SELECT id FROM media WHERE id = $1 AND owner_id = $2 AND duration_ms IS NULL AND file_name IS NULL",
    )
        .bind(media_id)
        .bind(user_id)
        .fetch_optional(conn)
        .await?;
    if owned.is_none() {
        return Err(AppError::bad_request("media must be one you uploaded"));
    }
    Ok(())
}

/// A still image (not a voice recording, not a file, not an animation) uploaded by `user_id`: profile and group photos.
pub async fn require_own_still_media(conn: &mut PgConnection, media_id: Uuid, user_id: Uuid) -> AppResult<()> {
    let owned: Option<(Uuid,)> = sqlx::query_as(
        "SELECT id FROM media WHERE id = $1 AND owner_id = $2 AND duration_ms IS NULL AND file_name IS NULL AND NOT animated",
    )
    .bind(media_id)
    .bind(user_id)
    .fetch_optional(conn)
    .await?;
    if owned.is_none() {
        return Err(AppError::bad_request("media must be a still image you uploaded"));
    }
    Ok(())
}

/// A file (`POST /media` purpose=file) uploaded by `user_id`: the media of a `file` message.
pub async fn require_own_file(conn: &mut PgConnection, media_id: Uuid, user_id: Uuid) -> AppResult<()> {
    let owned: Option<(Uuid,)> = sqlx::query_as("SELECT id FROM media WHERE id = $1 AND owner_id = $2 AND file_name IS NOT NULL")
        .bind(media_id)
        .bind(user_id)
        .fetch_optional(conn)
        .await?;
    if owned.is_none() {
        return Err(AppError::bad_request("media_id must be a file you uploaded"));
    }
    Ok(())
}

/// A video (`POST /media` purpose=video) uploaded by `user_id`: the media of a `video` message.
pub async fn require_own_video(conn: &mut PgConnection, media_id: Uuid, user_id: Uuid) -> AppResult<()> {
    let owned: Option<(Uuid,)> = sqlx::query_as("SELECT id FROM media WHERE id = $1 AND owner_id = $2 AND mime LIKE 'video/%'")
        .bind(media_id)
        .bind(user_id)
        .fetch_optional(conn)
        .await?;
    if owned.is_none() {
        return Err(AppError::bad_request("media_id must be a video you uploaded"));
    }
    Ok(())
}

/// A voice recording uploaded by `user_id` and not attached to any message yet. Callers run inside an
/// `events::begin` transaction: its global lock makes the "not used yet" check race-free.
pub async fn require_unused_own_voice(conn: &mut PgConnection, media_id: Uuid, user_id: Uuid) -> AppResult<()> {
    let ok: Option<(Uuid,)> = sqlx::query_as(
        "SELECT md.id FROM media md
         WHERE md.id = $1 AND md.owner_id = $2 AND md.duration_ms IS NOT NULL AND md.mime = 'audio/mp4' AND md.expired_at IS NULL
           AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.media_id = md.id)",
    )
    .bind(media_id)
    .bind(user_id)
    .fetch_optional(conn)
    .await?;
    if ok.is_none() {
        return Err(AppError::bad_request("media_id must be a voice recording you uploaded and not sent yet"));
    }
    Ok(())
}

/// Membership in a group conversation, for actions that do not apply to direct ones.
/// Order matters: direct conversations fail with `bad_request` before any admin check,
/// since both members of a direct conversation have role `member`.
pub async fn require_group_admin(db: &PgPool, conversation_id: Uuid, user_id: Uuid, direct_msg: &str) -> AppResult<Membership> {
    let m = require_member(db, conversation_id, user_id).await?;
    if !m.is_group() {
        return Err(AppError::bad_request(direct_msg));
    }
    if !m.is_admin() {
        return Err(AppError::new(ErrorCode::NotAdmin, "only admins can do this"));
    }
    Ok(m)
}

pub fn check_author(author_id: Uuid, user_id: Uuid) -> AppResult<()> {
    if author_id != user_id {
        return Err(AppError::new(ErrorCode::NotAuthor, "only the author can do this"));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn membership(role: &str, kind: &str) -> Membership {
        Membership { role: role.into(), last_read_seq: 0, muted_until: None, marked_unread: false, conversation_kind: kind.into(), last_seq: 0 }
    }

    #[test]
    fn admin_and_group_flags() {
        assert!(membership("admin", "group").is_admin());
        assert!(!membership("member", "group").is_admin());
        assert!(membership("member", "group").is_group());
        assert!(!membership("admin", "direct").is_group());
    }

    #[test]
    fn author_check() {
        let a = Uuid::new_v4();
        assert!(check_author(a, a).is_ok());
        let err = check_author(a, Uuid::new_v4()).unwrap_err();
        assert_eq!(err.code, ErrorCode::NotAuthor);
    }
}
