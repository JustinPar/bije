//! Reading and writing a Bijou inside the caller's transaction (`events::begin`).

use serde_json::json;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{rules, BannerDto, BijouCounts, BijouDto, ResponseDto, Status};
use crate::{
    conversations,
    error::AppResult,
    events::{self, EventType},
    state::AppState,
};

/// A row of `bijoux`.
#[derive(Debug, Clone, sqlx::FromRow)]
pub struct BijouRow {
    pub id: Uuid,
    pub conversation_id: Uuid,
    pub origin_conversation_id: Option<Uuid>,
    pub owner_id: Uuid,
    pub created_by: Uuid,
    pub client_id: Option<String>,
    pub title: String,
    pub description: Option<String>,
    pub location: Option<String>,
    pub starts_at: OffsetDateTime,
    pub ends_at: Option<OffsetDateTime>,
    pub banner_media_id: Option<Uuid>,
    pub visibility: crate::dto::Visibility,
    pub guests_can_invite: bool,
    pub cancelled_at: Option<OffsetDateTime>,
    pub cancelled_by: Option<Uuid>,
    pub eve_reminded_at: Option<OffsetDateTime>,
    pub soon_reminded_at: Option<OffsetDateTime>,
    pub sequence: i32,
    pub created_at: OffsetDateTime,
    pub updated_at: OffsetDateTime,
}

impl BijouRow {
    pub fn is_public(&self) -> bool {
        self.visibility == "public"
    }
}

pub async fn read(conn: &mut PgConnection, id: Uuid) -> AppResult<Option<BijouRow>> {
    Ok(sqlx::query_as::<_, BijouRow>("SELECT * FROM bijoux WHERE id = $1").bind(id).fetch_optional(conn).await?)
}

/// The row, locked until the end of the transaction.
pub async fn lock(conn: &mut PgConnection, id: Uuid) -> AppResult<Option<BijouRow>> {
    Ok(sqlx::query_as::<_, BijouRow>("SELECT * FROM bijoux WHERE id = $1 FOR UPDATE").bind(id).fetch_optional(conn).await?)
}

pub async fn status_of(conn: &mut PgConnection, bijou_id: Uuid, user: Uuid) -> AppResult<Option<Status>> {
    let status: Option<String> = sqlx::query_scalar("SELECT status FROM bijou_responses WHERE bijou_id = $1 AND user_id = $2")
        .bind(bijou_id)
        .bind(user)
        .fetch_optional(conn)
        .await?;
    Ok(status.as_deref().and_then(Status::parse))
}

/// What `user` is to the Bijou: their answer, organizer (human admin of the discussion), owner.
pub async fn viewer(conn: &mut PgConnection, row: &BijouRow, user: Uuid) -> AppResult<rules::Viewer> {
    let status = status_of(conn, row.id, user).await?;
    let organizer: bool = sqlx::query_scalar(
        "SELECT EXISTS (SELECT 1 FROM members m JOIN users u ON u.id = m.user_id
                        WHERE m.conversation_id = $1 AND m.user_id = $2 AND m.role = 'admin' AND u.kind = 'human')",
    )
    .bind(row.conversation_id)
    .bind(user)
    .fetch_one(conn)
    .await?;
    Ok(rules::Viewer { status, organizer, owner: row.owner_id == user })
}

/// The Bijou as `user` sees it; None when they may not see it (or it does not exist).
pub async fn dto(conn: &mut PgConnection, id: Uuid, user: Uuid) -> AppResult<Option<BijouDto>> {
    let Some(row) = read(conn, id).await? else { return Ok(None) };
    let viewer = viewer(conn, &row, user).await?;
    if !rules::can_see(row.is_public(), &viewer) {
        return Ok(None);
    }
    let rows: Vec<(Uuid, String, Option<Uuid>)> = sqlx::query_as(
        "SELECT user_id, status, invited_by FROM bijou_responses WHERE bijou_id = $1 ORDER BY updated_at, user_id",
    )
    .bind(id)
    .fetch_all(&mut *conn)
    .await?;
    let responses: Vec<ResponseDto> = rows
        .into_iter()
        .filter_map(|(user_id, status, invited_by)| Some(ResponseDto { user_id, status: Status::parse(&status)?, invited_by }))
        .collect();
    let count = |s: Status| responses.iter().filter(|r| r.status == s).count() as i64;
    let counts = BijouCounts { going: count(Status::Going), maybe: count(Status::Maybe), invited: count(Status::Invited) };
    let organizer_ids: Vec<Uuid> = sqlx::query_scalar(
        "SELECT m.user_id FROM members m JOIN users u ON u.id = m.user_id
         WHERE m.conversation_id = $1 AND m.role = 'admin' AND u.kind = 'human'
         ORDER BY (m.user_id = $2) DESC, m.joined_at, m.user_id",
    )
    .bind(row.conversation_id)
    .bind(row.owner_id)
    .fetch_all(&mut *conn)
    .await?;
    let banner = match row.banner_media_id {
        Some(media_id) => sqlx::query_as::<_, (i32, i32)>("SELECT width, height FROM media WHERE id = $1")
            .bind(media_id)
            .fetch_optional(&mut *conn)
            .await?
            .map(|(width, height)| BannerDto { id: media_id, width, height }),
        None => None,
    };
    Ok(Some(BijouDto {
        id: row.id,
        conversation_id: row.conversation_id,
        origin_conversation_id: row.origin_conversation_id,
        owner_id: row.owner_id,
        organizer_ids,
        title: row.title,
        description: row.description,
        location: row.location,
        starts_at: row.starts_at,
        ends_at: row.ends_at,
        banner,
        visibility: row.visibility,
        guests_can_invite: row.guests_can_invite,
        cancelled_at: row.cancelled_at,
        counts,
        responses,
        my_status: viewer.status,
        created_at: row.created_at,
        updated_at: row.updated_at,
    }))
}

/// Writes `user`'s answer (`None` removes it) and keeps the discussion in step: `going` and `maybe` are members
/// (added as `member`, with the « X a rejoint » line), anyone else is not. `invited_by` is kept from the first
/// row. True when the answer or the membership changed.
pub async fn set_response(
    conn: &mut events::EventTx,
    row: &BijouRow,
    user: Uuid,
    status: Option<Status>,
    invited_by: Option<Uuid>,
) -> AppResult<bool> {
    let answer_changed = match status {
        Some(status) => {
            sqlx::query(
                "INSERT INTO bijou_responses (bijou_id, user_id, status, invited_by) VALUES ($1, $2, $3, $4)
                 ON CONFLICT (bijou_id, user_id) DO UPDATE SET status = EXCLUDED.status, updated_at = now()
                 WHERE bijou_responses.status <> EXCLUDED.status",
            )
            .bind(row.id)
            .bind(user)
            .bind(status.as_str())
            .bind(invited_by)
            .execute(&mut **conn)
            .await?
            .rows_affected()
                > 0
        }
        None => {
            sqlx::query("DELETE FROM bijou_responses WHERE bijou_id = $1 AND user_id = $2")
                .bind(row.id)
                .bind(user)
                .execute(&mut **conn)
                .await?
                .rows_affected()
                > 0
        }
    };
    let member_changed = if matches!(status, Some(Status::Going | Status::Maybe)) {
        match conversations::add_member(conn, row.conversation_id, user, "member").await? {
            Some(added) => {
                conversations::announce_newcomer(conn, row.conversation_id, &added, None).await?;
                true
            }
            None => false,
        }
    } else {
        conversations::leave_group(conn, row.conversation_id, user).await?
    };
    Ok(answer_changed || member_changed)
}

/// Everyone with an answer row (invited, going, maybe or declined).
pub async fn audience(conn: &mut PgConnection, row: &BijouRow) -> AppResult<Vec<Uuid>> {
    Ok(sqlx::query_scalar("SELECT user_id FROM bijou_responses WHERE bijou_id = $1").bind(row.id).fetch_all(conn).await?)
}

/// Bumps the version and tells the readers: `bijou.changed` for everyone when public, else privately to the
/// audience and `also` (people who just lost their row).
pub async fn changed(conn: &mut events::EventTx, row: &BijouRow, also: &[Uuid]) -> AppResult<()> {
    sqlx::query("UPDATE bijoux SET sequence = sequence + 1, updated_at = now() WHERE id = $1")
        .bind(row.id)
        .execute(&mut **conn)
        .await?;
    let payload = json!({ "bijou_id": row.id });
    if row.is_public() {
        events::emit(conn, None, EventType::BijouChanged, &payload).await?;
        return Ok(());
    }
    let mut users = audience(conn, row).await?;
    users.extend_from_slice(also);
    users.sort();
    users.dedup();
    for user in users {
        events::emit_private(conn, user, EventType::BijouChanged, &payload).await?;
    }
    Ok(())
}

/// After the commit: everyone online for a public Bijou, else `users`.
pub fn poke(state: &AppState, row: &BijouRow, users: &[Uuid]) {
    if row.is_public() {
        events::poke_everyone(state);
    } else {
        events::poke_users(state, users);
    }
}
