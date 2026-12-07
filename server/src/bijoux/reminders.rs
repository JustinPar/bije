//! Reminders, checked every minute: the eve at 18:00 Paris (to those who did not answer) and two hours before
//! (to those who answered « going » or « maybe »). A reminder whose window is over is marked done without sending.


use sqlx::FromRow;
use time::{Duration as Span, OffsetDateTime, Time};
use uuid::Uuid;

use super::text;
use crate::{
    error::AppResult,
    push::fanout::{spawn_notify_users, Notice},
    state::AppState,
};

/// 18:00 Paris the day before, until midnight Paris the day of the Bijou.
pub fn eve_window(starts_at: OffsetDateTime) -> (OffsetDateTime, OffsetDateTime) {
    let day = text::to_paris(starts_at).date();
    let eve = day.previous_day().expect("date in range");
    let at = |date, hour| text::from_paris(time::PrimitiveDateTime::new(date, Time::from_hms(hour, 0, 0).expect("valid hour")));
    (at(eve, 18), at(day, 0))
}

/// Two hours before the start, until an hour and a half before.
pub fn soon_window(starts_at: OffsetDateTime) -> (OffsetDateTime, OffsetDateTime) {
    (starts_at - Span::hours(2), starts_at - Span::minutes(90))
}

#[derive(FromRow)]
struct Due {
    id: Uuid,
    title: String,
    location: Option<String>,
    starts_at: OffsetDateTime,
}

#[derive(Clone, Copy)]
enum Kind {
    Eve,
    Soon,
}

impl Kind {
    fn column(self) -> &'static str {
        match self {
            Kind::Eve => "eve_reminded_at",
            Kind::Soon => "soon_reminded_at",
        }
    }
}

/// Sends the reminders that are due; returns how many were sent.
pub async fn run_due(state: &AppState) -> AppResult<usize> {
    run_due_at(state, OffsetDateTime::now_utc()).await
}

pub async fn run_due_at(state: &AppState, now: OffsetDateTime) -> AppResult<usize> {
    let mut sent = 0;
    for kind in [Kind::Eve, Kind::Soon] {
        // The column and the minimum notice differ; the rest is the same query.
        let (column, notice) = match kind {
            Kind::Eve => (kind.column(), Span::hours(24)),
            Kind::Soon => (kind.column(), Span::hours(2)),
        };
        let due: Vec<Due> = sqlx::query_as(&format!(
            "SELECT id, title, location, starts_at FROM bijoux
             WHERE cancelled_at IS NULL AND starts_at > $1 AND starts_at < $1 + interval '2 days'
               AND {column} IS NULL AND created_at <= starts_at - $2::interval
             ORDER BY starts_at",
        ))
        .bind(now)
        .bind(format!("{} seconds", notice.whole_seconds()))
        .fetch_all(&state.db)
        .await?;
        for row in due {
            match remind(state, kind, &row, now).await {
                Ok(true) => sent += 1,
                Ok(false) => {}
                Err(error) => tracing::warn!(%error, bijou_id = %row.id, "bijou reminder failed"),
            }
        }
    }
    Ok(sent)
}

async fn remind(state: &AppState, kind: Kind, row: &Due, now: OffsetDateTime) -> AppResult<bool> {
    let (from, to) = match kind {
        Kind::Eve => eve_window(row.starts_at),
        Kind::Soon => soon_window(row.starts_at),
    };
    if now < from {
        return Ok(false);
    }
    // Marked done in one statement, so two runs never both send it; a Bijou cancelled or moved since the SELECT is
    // left for the next run, which reads it as it now stands.
    let claimed = sqlx::query(&format!(
        "UPDATE bijoux SET {0} = $2 WHERE id = $1 AND {0} IS NULL AND cancelled_at IS NULL AND starts_at = $3",
        kind.column()
    ))
    .bind(row.id)
    .bind(now)
    .bind(row.starts_at)
    .execute(&state.db)
    .await?
    .rows_affected();
    // Too late: a Bijou moved to in an hour gets no « Demain » nor « Dans 2 h ». The eve is also dropped within two
    // hours of the start (a Bijou just after midnight), as « Demain » would be a lie.
    let late = now >= to || (matches!(kind, Kind::Eve) && now >= row.starts_at - Span::hours(2));
    if claimed == 0 || late {
        return Ok(false);
    }
    let statuses: &[&str] = match kind {
        Kind::Eve => &["invited"],
        Kind::Soon => &["going", "maybe"],
    };
    let users: Vec<Uuid> = sqlx::query_scalar("SELECT user_id FROM bijou_responses WHERE bijou_id = $1 AND status = ANY($2) ORDER BY created_at")
        .bind(row.id)
        .bind(statuses)
        .fetch_all(&state.db)
        .await?;
    if users.is_empty() {
        return Ok(false);
    }
    let (title, body) = match kind {
        Kind::Eve => text::eve_alert(&row.title),
        Kind::Soon => text::soon_alert(&row.title, row.location.as_deref(), row.starts_at),
    };
    spawn_notify_users(state.clone(), users, Notice { title, body, bijou_id: Some(row.id), bijou_event: Some("reminder"), conversation_id: None });
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use time::macros::datetime;

    #[test]
    fn the_eve_window_is_the_evening_before_in_paris() {
        assert_eq!(eve_window(datetime!(2026-10-24 19:00 UTC)), (datetime!(2026-10-23 16:00 UTC), datetime!(2026-10-23 22:00 UTC)));
    }

    #[test]
    fn the_eve_window_follows_the_clock_change() {
        // Night of 24 to 25 October 2026: the evening before is still summer time, the day itself is winter time.
        let (from, to) = eve_window(datetime!(2026-10-25 19:00 UTC));
        assert_eq!(from, datetime!(2026-10-24 16:00 UTC));
        assert_eq!(to, datetime!(2026-10-24 22:00 UTC));
    }

    #[test]
    fn the_soon_window_is_between_two_hours_and_ninety_minutes() {
        let starts = datetime!(2026-10-24 19:00 UTC);
        assert_eq!(soon_window(starts), (datetime!(2026-10-24 17:00 UTC), datetime!(2026-10-24 17:30 UTC)));
    }
}
