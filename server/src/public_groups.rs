//! The list of public groups: what each one is, how alive it is, and which ones are new to me since my last visit
//! (docs/superpowers/specs/2026-10-14-public-groups-design.md, `2026-10-20-public-groups-discovery-design.md`).
//! Joining stays in `conversations::join`. Shared rules: `contract/cases/public_groups.json`.

use std::collections::HashMap;

use axum::{extract::State, http::StatusCode, Json};
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::PgConnection;
use time::{Duration, OffsetDateTime};
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    dto::PublicConversationDto,
    error::AppResult,
    events::{self, EventType},
    state::AppState,
};

/// The activity graph: one bar per week, about 2 months.
pub const ACTIVITY_WEEKS: usize = 8;

/// A message the list counts: neither a `system` line nor deleted.
const COUNTED: &str = "m.kind <> 'system' AND m.deleted_at IS NULL";

/// The public group `c` became public after my last visit (`me`), or I never came. New to me when I am not a member.
const PUBLIC_SINCE_MY_VISIT: &str =
    "(me.public_groups_seen_at IS NULL OR COALESCE(c.public_since, c.created_at) > me.public_groups_seen_at)";

#[derive(Serialize, utoipa::ToSchema)]
pub struct PublicConversations {
    pub conversations: Vec<PublicConversationDto>,
    /// The time the list was read at: `is_new` and `activity` are as of then. The app sends it back to
    /// `PUT /conversations/public/seen`, so a group that became public after this list stays new.
    #[serde(with = "time::serde::rfc3339")]
    pub listed_at: OffsetDateTime,
}

/// `PUT /conversations/public/seen`, optional body.
#[derive(Deserialize, Default, utoipa::ToSchema)]
pub struct SeenRequest {
    /// The `listed_at` of the list I looked at. Absent: now.
    #[serde(default, with = "time::serde::rfc3339::option")]
    pub listed_at: Option<OffsetDateTime>,
}

#[derive(sqlx::FromRow)]
struct Row {
    #[sqlx(flatten)]
    group: PublicConversationDto,
    created_at: OffsetDateTime,
}

/// Every public group of the server, the new ones first then by name, for anyone signed in: what it is and how
/// alive it is, not what is said in it.
#[utoipa::path(
    get,
    path = "/conversations/public",
    operation_id = "listPublicGroups",
    tag = "Conversations",
    summary = r#"Public groups"#,
    description = r#"Every public group, member or not, without its messages: join it to read."#,
    responses(
        (status = 200, description = r#"The list."#, body = crate::public_groups::PublicConversations),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn list(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<PublicConversations>> {
    let mut conn = state.db.acquire().await?;
    let now: OffsetDateTime = sqlx::query_scalar("SELECT now()").fetch_one(&mut *conn).await?;
    let rows = sqlx::query_as::<_, Row>(&format!(
        "SELECT c.id, c.title, c.avatar_media_id, c.avatar_emoji, c.description, c.created_at,
                (SELECT count(*) FROM members m JOIN users u ON u.id = m.user_id
                  WHERE m.conversation_id = c.id AND u.kind = 'human') AS member_count,
                mine.conversation_id IS NOT NULL AS is_member,
                mine.conversation_id IS NULL AND {PUBLIC_SINCE_MY_VISIT} AS is_new,
                (SELECT m.created_at FROM messages m WHERE m.conversation_id = c.id AND {COUNTED}
                  ORDER BY m.seq DESC LIMIT 1) AS last_message_at
         FROM conversations c
         JOIN users me ON me.id = $1
         LEFT JOIN members mine ON mine.conversation_id = c.id AND mine.user_id = $1
         WHERE c.visibility = 'public'
         ORDER BY is_new DESC, lower(c.title), c.id"
    ))
    .bind(auth.user_id)
    .fetch_all(&mut *conn)
    .await?;
    let mut weeks = weekly_counts(&mut conn, now).await?;
    let conversations = rows
        .into_iter()
        .map(|Row { mut group, created_at }| {
            group.activity = weeks.remove(&group.id).unwrap_or_else(|| vec![0; ACTIVITY_WEEKS]);
            group.messages_per_month = messages_per_month(group.activity.iter().sum(), now - created_at);
            group
        })
        .collect();
    Ok(Json(PublicConversations { conversations, listed_at: now }))
}

/// Messages of each public group over the last `ACTIVITY_WEEKS` weeks, oldest week first; the last one ends at
/// `now`. A group without any is absent. One range of `messages_conversation_created_at_idx` per public group
/// (`LATERAL`): a join lets the planner read every message of the server instead.
async fn weekly_counts(conn: &mut PgConnection, now: OffsetDateTime) -> AppResult<HashMap<Uuid, Vec<i64>>> {
    let rows: Vec<(Uuid, i32, i64)> = sqlx::query_as(&format!(
        "SELECT c.id, w.weeks_ago, w.n
         FROM conversations c
         CROSS JOIN LATERAL (
             SELECT floor(extract(epoch FROM $1 - m.created_at) / 604800)::int AS weeks_ago, count(*) AS n
             FROM messages m
             WHERE m.conversation_id = c.id AND {COUNTED}
               AND m.created_at > $1 - make_interval(weeks => $2) AND m.created_at <= $1
             GROUP BY 1
         ) w
         WHERE c.visibility = 'public'"
    ))
    .bind(now)
    .bind(ACTIVITY_WEEKS as i32)
    .fetch_all(conn)
    .await?;
    let mut weeks: HashMap<Uuid, Vec<i64>> = HashMap::new();
    for (id, weeks_ago, count) in rows {
        let Some(index) = usize::try_from(weeks_ago).ok().filter(|w| *w < ACTIVITY_WEEKS).map(|w| ACTIVITY_WEEKS - 1 - w) else {
            continue;
        };
        weeks.entry(id).or_insert_with(|| vec![0; ACTIVITY_WEEKS])[index] += count;
    }
    Ok(weeks)
}

/// `total` messages over the activity weeks, brought to a month of 30 days and rounded. A group younger than the
/// weeks is divided by its age, at least a week: a group a day old with 3 messages does not claim 90 a month.
pub fn messages_per_month(total: i64, age: Duration) -> i64 {
    let days = age.clamp(Duration::weeks(1), Duration::weeks(ACTIVITY_WEEKS as i64)).as_seconds_f64() / 86_400.0;
    (total as f64 * 30.0 / days).round() as i64
}

/// `PUT /conversations/public/seen`: I just looked at the list read at `listed_at` (now without it, or for a time to
/// come). The visit never goes back in time. My other devices hear of it when it turned a group not new.
#[utoipa::path(
    put,
    path = "/conversations/public/seen",
    operation_id = "markPublicGroupsSeen",
    tag = "Conversations",
    summary = r#"I saw the public groups"#,
    description = r#"The groups made public until `listed_at` are no longer `is_new` for me, on all my devices. The body is optional."#,
    request_body(content = Option<crate::public_groups::SeenRequest>, content_type = "application/json"),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn mark_seen(
    State(state): State<AppState>,
    auth: AuthUser,
    body: Option<Json<SeenRequest>>,
) -> AppResult<StatusCode> {
    let listed_at = body.and_then(|Json(b)| b.listed_at);
    let mut tx = events::begin(&state.db).await?;
    let (before, after): (Option<OffsetDateTime>, OffsetDateTime) = sqlx::query_as(
        "SELECT public_groups_seen_at,
                GREATEST(public_groups_seen_at, LEAST(COALESCE($2, now()), now()))
         FROM users WHERE id = $1 FOR UPDATE",
    )
    .bind(auth.user_id)
    .bind(listed_at)
    .fetch_one(&mut *tx)
    .await?;
    // A group new before this visit and not after it: the dot may go out.
    let had_new: bool = sqlx::query_scalar(
        "SELECT EXISTS (
             SELECT 1 FROM conversations c
             WHERE c.visibility = 'public'
               AND ($2::timestamptz IS NULL OR COALESCE(c.public_since, c.created_at) > $2)
               AND COALESCE(c.public_since, c.created_at) <= $3
               AND NOT EXISTS (SELECT 1 FROM members m WHERE m.conversation_id = c.id AND m.user_id = $1))",
    )
    .bind(auth.user_id)
    .bind(before)
    .bind(after)
    .fetch_one(&mut *tx)
    .await?;
    sqlx::query("UPDATE users SET public_groups_seen_at = $2 WHERE id = $1")
        .bind(auth.user_id)
        .bind(after)
        .execute(&mut *tx)
        .await?;
    if had_new {
        events::emit_private(&mut tx, auth.user_id, EventType::PublicGroupsChanged, &json!({})).await?;
    }
    tx.commit().await?;
    if had_new {
        events::poke_users(&state, &[auth.user_id]);
    }
    Ok(StatusCode::NO_CONTENT)
}

/// A group became public or private: everyone's dot may change. Inside an `events::begin` transaction; the
/// caller pokes everyone after commit.
pub async fn announce_change(conn: &mut events::EventTx) -> AppResult<()> {
    events::emit(conn, None, EventType::PublicGroupsChanged, &json!({})).await?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn messages_per_month_follows_the_shared_cases() {
        let text = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/cases/public_groups.json")).unwrap();
        let cases: serde_json::Value = serde_json::from_str(&text).unwrap();
        for case in cases["messages_per_month"].as_array().unwrap() {
            let age = Duration::days(case["age_days"].as_i64().unwrap());
            let got = messages_per_month(case["total"].as_i64().unwrap(), age);
            assert_eq!(got, case["per_month"].as_i64().unwrap(), "{}", case["name"]);
        }
    }
}
