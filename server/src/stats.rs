//! Reaction stats: the group leaderboard and its king, and « Mes stats »
//! (docs/superpowers/specs/2026-10-03-reaction-stats-design.md). Everything is computed on demand
//! from `reactions` + `messages`; only the current king is stored, on the conversation.

use axum::{extract::{Path, Query, State}, Json};
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::PgConnection;
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{auth::extractor::AuthUser, authz, events::{self, EventType}, error::{AppError, AppResult}, state::AppState};

#[derive(Debug, Clone, PartialEq, Eq, sqlx::FromRow)]
pub struct LeaderEntry {
    pub user_id: Uuid,
    pub score: i64,
    /// When the last counted reaction arrived: the earlier one ranks first on a tie.
    pub reached_at: OffsetDateTime,
}

/// Current human members of `conversation_id` with at least one reaction received since the
/// conversation began, best first. Own reactions, deleted and `system` messages do not count.
pub async fn leaderboard(conn: &mut PgConnection, conversation_id: Uuid) -> AppResult<Vec<LeaderEntry>> {
    Ok(sqlx::query_as::<_, LeaderEntry>(
        "SELECT m.author_id AS user_id, count(*) AS score, max(r.created_at) AS reached_at
         FROM reactions r
         JOIN messages m ON m.id = r.message_id
         JOIN members mb ON mb.conversation_id = m.conversation_id AND mb.user_id = m.author_id
         JOIN users u ON u.id = m.author_id AND u.kind = 'human'
         WHERE m.conversation_id = $1
           AND m.deleted_at IS NULL AND m.kind <> 'system' AND r.user_id <> m.author_id
         GROUP BY m.author_id
         ORDER BY score DESC, reached_at ASC, m.author_id",
    )
    .bind(conversation_id)
    .fetch_all(&mut *conn)
    .await?)
}

/// The king for `entries` (best first): the current king keeps the crown on a tie at the top,
/// otherwise the first of the board. No entry: no king.
pub fn choose_king(entries: &[LeaderEntry], current: Option<Uuid>) -> Option<Uuid> {
    let top = entries.first()?;
    if let Some(current) = current {
        if entries.iter().any(|e| e.user_id == current && e.score == top.score) {
            return Some(current);
        }
    }
    Some(top.user_id)
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct LeaderboardEntryDto {
    pub user_id: Uuid,
    pub score: i64,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct LeaderboardDto {
    /// Where counting starts: the conversation's creation (no reaction is older).
    #[serde(with = "time::serde::rfc3339")]
    pub since: OffsetDateTime,
    pub entries: Vec<LeaderboardEntryDto>,
    #[schema(required = true)]
    pub king_user_id: Option<Uuid>,
}

/// `GET /conversations/{id}/leaderboard`: members only (403), groups only (404).
#[utoipa::path(
    get,
    path = "/conversations/{id}/leaderboard",
    operation_id = "getLeaderboard",
    tag = "Conversations",
    summary = r#"Reaction leaderboard"#,
    description = r#"Reactions each member received since the group began, and its king."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 200, description = r#"The leaderboard."#, body = crate::stats::LeaderboardDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation)."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`: a direct conversation."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn leaderboard_route(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<Json<LeaderboardDto>> {
    let membership = authz::require_member(&state.db, id, auth.user_id).await?;
    if !membership.is_group() {
        return Err(AppError::not_found("leaderboards exist for groups only"));
    }
    let mut conn = state.db.acquire().await?;
    let entries = leaderboard(&mut conn, id).await?;
    let (since, king_user_id): (OffsetDateTime, Option<Uuid>) =
        sqlx::query_as("SELECT created_at, king_user_id FROM conversations WHERE id = $1")
            .bind(id).fetch_one(&mut *conn).await?;
    Ok(Json(LeaderboardDto {
        since,
        entries: entries.into_iter().map(|e| LeaderboardEntryDto { user_id: e.user_id, score: e.score }).collect(),
        king_user_id,
    }))
}

/// Body of the line posted when the crown changes head (plain text: older apps draw it as a bubble).
pub fn king_body(display_name: &str) -> String {
    format!("👑 {display_name} est le nouveau roi de la conversation")
}

/// Recomputes the king of a group: on a change, stores it, sends `conversation.updated` and, for
/// a new king when nothing was announced over the last 24 hours, posts the `system` line (never
/// pushed). A direct conversation or an unknown id: nothing.
pub async fn recompute_king(state: &AppState, conversation_id: Uuid) -> AppResult<()> {
    let mut tx = events::begin(&state.db).await?;
    let row: Option<(String, Option<Uuid>, Option<OffsetDateTime>)> =
        sqlx::query_as("SELECT kind, king_user_id, king_announced_at FROM conversations WHERE id = $1 FOR UPDATE")
            .bind(conversation_id)
            .fetch_optional(&mut *tx)
            .await?;
    let Some((kind, current, announced_at)) = row else { return Ok(()) };
    if kind != "group" {
        return Ok(());
    }
    let entries = leaderboard(&mut tx, conversation_id).await?;
    let king = choose_king(&entries, current);
    if king == current {
        return Ok(()); // dropped: rolled back, nothing emitted
    }
    sqlx::query("UPDATE conversations SET king_user_id = $2 WHERE id = $1")
        .bind(conversation_id).bind(king).execute(&mut *tx).await?;
    let quiet_for_a_day = announced_at.is_none_or(|at| at < OffsetDateTime::now_utc() - time::Duration::hours(24));
    if let (Some(king), true) = (king, quiet_for_a_day) {
        let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1")
            .bind(king).fetch_one(&mut *tx).await?;
        let line = crate::messages::insert_system_message(&mut tx, conversation_id, king, &king_body(&name)).await?;
        // Like « X a rejoint »: unread for everyone, except the new king if they had read everything.
        crate::messages::advance_read_if_caught_up(&mut tx, conversation_id, king, line.seq).await?;
        sqlx::query("UPDATE conversations SET king_announced_at = now() WHERE id = $1")
            .bind(conversation_id).execute(&mut *tx).await?;
    }
    let conversation = crate::conversations::fetch_conversation(&mut tx, conversation_id).await?;
    events::emit(&mut tx, Some(conversation_id), EventType::ConversationUpdated, &json!({ "conversation": conversation })).await?;
    tx.commit().await?;
    events::poke_conversation(state, conversation_id).await;
    Ok(())
}

/// The pass over every group: a king may have left the group, or lost a message (deleted)
/// without any reaction changing.
pub async fn recompute_all_kings(state: &AppState) -> AppResult<()> {
    let groups: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM conversations WHERE kind = 'group'")
        .fetch_all(&state.db).await?;
    for id in groups {
        // One failing group (lock timeout, bad row) must not starve the groups after it.
        if let Err(error) = recompute_king(state, id).await {
            tracing::warn!(%error, conversation_id = %id, "king recompute failed");
        }
    }
    Ok(())
}

#[derive(Deserialize, utoipa::IntoParams)]
#[into_params(parameter_in = Query)]
pub struct StatsQuery {
    /// `week` (the default: 7 rolling days), `month` (the calendar month, Paris time) or `all`.
    pub period: Option<String>,
}

crate::text_enum! {
    /// The period of the numbers: `week` (7 rolling days), `month` (the calendar month, Paris time) or `all`.
    pub enum StatsPeriod { Week = "week", Month = "month", All = "all" } else Week
}

/// [start, end) of the period and of the previous one; None = unbounded (« all »).
struct Bounds {
    start: Option<OffsetDateTime>,
    previous_start: Option<OffsetDateTime>,
}

async fn bounds(conn: &mut PgConnection, period: &str) -> AppResult<Bounds> {
    // Months follow the calendar in Paris, where the family lives; weeks are 7 rolling days.
    let (start, previous_start): (Option<OffsetDateTime>, Option<OffsetDateTime>) = sqlx::query_as(
        "SELECT CASE $1 WHEN 'week' THEN now() - interval '7 days'
                        WHEN 'month' THEN date_trunc('month', now() AT TIME ZONE 'Europe/Paris') AT TIME ZONE 'Europe/Paris' END,
                CASE $1 WHEN 'week' THEN now() - interval '14 days'
                        WHEN 'month' THEN (date_trunc('month', now() AT TIME ZONE 'Europe/Paris') - interval '1 month') AT TIME ZONE 'Europe/Paris' END",
    )
    .bind(period)
    .fetch_one(&mut *conn)
    .await?;
    Ok(Bounds { start, previous_start })
}

/// Reactions on my messages from others (`RECEIVED`) or mine on others' messages (`GIVEN`), in
/// conversations I am still a member of, outside deleted and `system` messages, created in [$2, $3)
/// (NULL = unbounded).
const RECEIVED: &str = "FROM reactions r
     JOIN messages m ON m.id = r.message_id
     JOIN members mb ON mb.conversation_id = m.conversation_id AND mb.user_id = $1
     WHERE m.author_id = $1 AND r.user_id <> $1
       AND m.deleted_at IS NULL AND m.kind <> 'system'
       AND ($2::timestamptz IS NULL OR r.created_at >= $2) AND ($3::timestamptz IS NULL OR r.created_at < $3)";
const GIVEN: &str = "FROM reactions r
     JOIN messages m ON m.id = r.message_id
     JOIN members mb ON mb.conversation_id = m.conversation_id AND mb.user_id = $1
     WHERE r.user_id = $1 AND m.author_id <> $1
       AND m.deleted_at IS NULL AND m.kind <> 'system'
       AND ($2::timestamptz IS NULL OR r.created_at >= $2) AND ($3::timestamptz IS NULL OR r.created_at < $3)";

async fn count(conn: &mut PgConnection, set: &str, me: Uuid, from: Option<OffsetDateTime>, to: Option<OffsetDateTime>) -> AppResult<i64> {
    Ok(sqlx::query_scalar(&format!("SELECT count(*) {set}")).bind(me).bind(from).bind(to).fetch_one(&mut *conn).await?)
}

#[derive(Serialize, sqlx::FromRow, PartialEq, Debug, utoipa::ToSchema)]
pub struct PersonCount {
    pub user_id: Uuid,
    pub count: i64,
}

/// How many fans and favorites « Mes stats » shows.
const TOP_PEOPLE: usize = 10;

/// Top `TOP_PEOPLE` of `column` (`r.user_id` for my fans, `m.author_id` for my favorites).
async fn top_people(conn: &mut PgConnection, set: &str, column: &str, me: Uuid, from: Option<OffsetDateTime>) -> AppResult<Vec<PersonCount>> {
    Ok(sqlx::query_as(&format!(
        "SELECT {column} AS user_id, count(*) AS count {set} GROUP BY {column} ORDER BY count DESC, {column} LIMIT {TOP_PEOPLE}"
    ))
    .bind(me).bind(from).bind(None::<OffsetDateTime>)
    .fetch_all(&mut *conn).await?)
}

async fn top_emoji(conn: &mut PgConnection, set: &str, me: Uuid, from: Option<OffsetDateTime>) -> AppResult<Option<String>> {
    Ok(sqlx::query_scalar(&format!("SELECT r.emoji {set} GROUP BY r.emoji ORDER BY count(*) DESC, r.emoji LIMIT 1"))
        .bind(me).bind(from).bind(None::<OffsetDateTime>)
        .fetch_optional(&mut *conn).await?)
}

#[derive(Serialize, sqlx::FromRow, PartialEq, Debug, utoipa::ToSchema)]
pub struct StarMessage {
    pub message_id: Uuid,
    pub conversation_id: Uuid,
    pub count: i64,
    pub body: String,
    pub kind: crate::dto::MessageKind,
}

/// My most reacted message of the period (the newest on a tie).
async fn star_message(conn: &mut PgConnection, me: Uuid, from: Option<OffsetDateTime>) -> AppResult<Option<StarMessage>> {
    Ok(sqlx::query_as(&format!(
        "SELECT m.id AS message_id, m.conversation_id, count(*) AS count, m.body, m.kind {RECEIVED}
         GROUP BY m.id ORDER BY count DESC, m.created_at DESC LIMIT 1"
    ))
    .bind(me).bind(from).bind(None::<OffsetDateTime>)
    .fetch_optional(&mut *conn).await?)
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct MyStatsDto {
    pub period: StatsPeriod,
    pub received: i64,
    pub given: i64,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[schema(nullable = false)]
    pub received_previous: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    #[schema(nullable = false)]
    pub given_previous: Option<i64>,
    pub fans: Vec<PersonCount>,
    pub favorites: Vec<PersonCount>,
    #[schema(required = true)]
    pub top_received_emoji: Option<String>,
    #[schema(required = true)]
    pub top_given_emoji: Option<String>,
    #[schema(required = true)]
    pub star_message: Option<StarMessage>,
    pub crowns: Vec<Uuid>,
}

/// `GET /users/me/stats?period=week|month|all` (default week): the caller's own numbers only.
#[utoipa::path(
    get,
    path = "/users/me/stats",
    operation_id = "getMyStats",
    tag = "Users",
    summary = r#"My reaction stats"#,
    description = r#"Reactions received and given, fans, favourites, star message and crowns, over all my conversations. `week`: 7 rolling days; `month`: the calendar month; `all`: ever."#,
    params(StatsQuery),
    responses(
        (status = 200, description = r#"My stats."#, body = crate::stats::MyStatsDto),
        (status = 400, description = r#"`bad_request`: unknown period."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn my_stats_route(State(state): State<AppState>, auth: AuthUser, Query(q): Query<StatsQuery>) -> AppResult<Json<MyStatsDto>> {
    let period = match q.period.as_deref() {
        None => StatsPeriod::Week,
        Some(text) => StatsPeriod::parse(text).ok_or_else(|| AppError::bad_request("period must be week, month or all"))?,
    };
    let me = auth.user_id;
    let mut conn = state.db.acquire().await?;
    let b = bounds(&mut conn, period.as_str()).await?;
    let previous = period != StatsPeriod::All;
    let received_previous = if previous { Some(count(&mut conn, RECEIVED, me, b.previous_start, b.start).await?) } else { None };
    let given_previous = if previous { Some(count(&mut conn, GIVEN, me, b.previous_start, b.start).await?) } else { None };
    let crowns: Vec<Uuid> = sqlx::query_scalar(
        "SELECT c.id FROM conversations c JOIN members mb ON mb.conversation_id = c.id AND mb.user_id = $1
         WHERE c.king_user_id = $1 ORDER BY c.id",
    )
    .bind(me).fetch_all(&mut *conn).await?;
    Ok(Json(MyStatsDto {
        received: count(&mut conn, RECEIVED, me, b.start, None).await?,
        given: count(&mut conn, GIVEN, me, b.start, None).await?,
        received_previous,
        given_previous,
        fans: top_people(&mut conn, RECEIVED, "r.user_id", me, b.start).await?,
        favorites: top_people(&mut conn, GIVEN, "m.author_id", me, b.start).await?,
        top_received_emoji: top_emoji(&mut conn, RECEIVED, me, b.start).await?,
        top_given_emoji: top_emoji(&mut conn, GIVEN, me, b.start).await?,
        star_message: star_message(&mut conn, me, b.start).await?,
        crowns,
        period,
    }))
}

#[cfg(test)]
mod tests {
    use super::*;
    use time::macros::datetime;

    fn entry(id: u128, score: i64) -> LeaderEntry {
        LeaderEntry { user_id: Uuid::from_u128(id), score, reached_at: datetime!(2026-10-01 12:00 UTC) }
    }

    #[test]
    fn no_entries_means_no_king() {
        assert_eq!(choose_king(&[], Some(Uuid::from_u128(1))), None);
    }

    #[test]
    fn the_first_of_the_board_wins_without_a_king() {
        assert_eq!(choose_king(&[entry(2, 3), entry(1, 3)], None), Some(Uuid::from_u128(2)));
    }

    #[test]
    fn the_king_keeps_the_crown_on_a_tie() {
        assert_eq!(choose_king(&[entry(2, 3), entry(1, 3)], Some(Uuid::from_u128(1))), Some(Uuid::from_u128(1)));
    }

    #[test]
    fn the_king_loses_the_crown_when_overtaken_or_absent() {
        assert_eq!(choose_king(&[entry(2, 4), entry(1, 3)], Some(Uuid::from_u128(1))), Some(Uuid::from_u128(2)));
        assert_eq!(choose_king(&[entry(2, 1)], Some(Uuid::from_u128(9))), Some(Uuid::from_u128(2)));
    }
}
