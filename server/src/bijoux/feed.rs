//! The Bije calendar: an iCalendar feed (RFC 5545) of the Bijoux someone goes to, written by hand, to subscribe
//! from Google Calendar or Apple Calendar (`GET /agenda/{token}.ics`, spec « Agenda Bije »).

use axum::{
    extract::{Path, State},
    http::{header, StatusCode},
    response::{IntoResponse, Response},
    Json,
};
use rand::RngCore;
use serde::Serialize;
use sqlx::FromRow;
use time::{Duration, OffsetDateTime, UtcOffset};
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    error::{AppError, AppResult},
    state::AppState,
};

/// A Bijou as the feed writes it.
#[derive(Debug, Clone, FromRow)]
pub struct FeedEvent {
    pub id: Uuid,
    pub title: String,
    pub description: Option<String>,
    pub location: Option<String>,
    pub starts_at: OffsetDateTime,
    pub ends_at: Option<OffsetDateTime>,
    pub cancelled: bool,
    pub sequence: i32,
    pub updated_at: OffsetDateTime,
}

/// Longest physical line, in octets, CRLF excluded.
const MAX_OCTETS: usize = 75;

/// TEXT values: `\`, `;` and `,` are escaped, a line break becomes `\n`.
pub fn escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut chars = text.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '\\' => out.push_str("\\\\"),
            ';' => out.push_str(r"\;"),
            ',' => out.push_str("\\,"),
            '\r' => {
                if chars.peek() == Some(&'\n') {
                    chars.next();
                }
                out.push_str("\\n");
            }
            '\n' => out.push_str("\\n"),
            c => out.push(c),
        }
    }
    out
}

/// Cuts a content line into physical lines of at most 75 octets, never inside a UTF-8 sequence. Each
/// continuation starts with one space (counted in its 75). Every physical line ends with CRLF.
pub fn fold(line: &str) -> String {
    let mut out = String::with_capacity(line.len() + 8);
    let mut used = 0;
    for c in line.chars() {
        if used + c.len_utf8() > MAX_OCTETS {
            out.push_str("\r\n ");
            used = 1;
        }
        out.push(c);
        used += c.len_utf8();
    }
    out.push_str("\r\n");
    out
}

fn stamp(at: OffsetDateTime) -> String {
    let at = at.to_offset(UtcOffset::UTC);
    format!(
        "{:04}{:02}{:02}T{:02}{:02}{:02}Z",
        at.year(),
        u8::from(at.month()),
        at.day(),
        at.hour(),
        at.minute(),
        at.second()
    )
}

/// `host[:port]` of the public URL.
fn host(public_url: &str) -> &str {
    let rest = public_url.split_once("://").map_or(public_url, |(_, rest)| rest);
    rest.split('/').next().unwrap_or(rest)
}

pub fn render(events: &[FeedEvent], public_url: &str) -> String {
    let base = public_url.trim_end_matches('/');
    let host = host(base);
    let mut out = String::new();
    let mut line = |l: String| out.push_str(&fold(&l));
    for l in [
        "BEGIN:VCALENDAR",
        "VERSION:2.0",
        "PRODID:-//Bije//Bijoux//FR",
        "CALSCALE:GREGORIAN",
        "METHOD:PUBLISH",
        "X-WR-CALNAME:Bije",
        "REFRESH-INTERVAL;VALUE=DURATION:PT15M",
        "X-PUBLISHED-TTL:PT15M",
    ] {
        line(l.to_string());
    }
    for e in events {
        let link = format!("{base}/b/{}", e.id);
        let ends = match e.ends_at {
            Some(end) if end > e.starts_at => end,
            _ => e.starts_at + Duration::hours(2),
        };
        let description = match e.description.as_deref().filter(|d| !d.trim().is_empty()) {
            Some(d) => format!("{d}\n\n{link}"),
            None => link.clone(),
        };
        line("BEGIN:VEVENT".into());
        line(format!("UID:{}@{host}", e.id));
        line(format!("SEQUENCE:{}", e.sequence));
        line(format!("DTSTAMP:{}", stamp(e.updated_at)));
        line(format!("DTSTART:{}", stamp(e.starts_at)));
        line(format!("DTEND:{}", stamp(ends)));
        // Google and Apple show a subscribed event marked CANCELLED as planned: the title says it, and the slot is free.
        let summary = if e.cancelled { format!("❌ Annulé · 💎 {}", e.title) } else { format!("💎 {}", e.title) };
        line(format!("SUMMARY:{}", escape(&summary)));
        if let Some(place) = e.location.as_deref().filter(|p| !p.trim().is_empty()) {
            line(format!("LOCATION:{}", escape(place)));
        }
        line(format!("DESCRIPTION:{}", escape(&description)));
        line(format!("URL:{link}"));
        line(format!("STATUS:{}", if e.cancelled { "CANCELLED" } else { "CONFIRMED" }));
        if e.cancelled {
            line("TRANSP:TRANSPARENT".into());
        }
        line("END:VEVENT".into());
    }
    line("END:VCALENDAR".into());
    out
}

/// (`webcal://` address, `https://` or `http://` address as `PUBLIC_URL` says).
pub fn feed_urls(public_url: &str, token: &str) -> (String, String) {
    let base = public_url.trim_end_matches('/');
    let rest = base.split_once("://").map_or(base, |(_, rest)| rest);
    (format!("webcal://{rest}/agenda/{token}.ics"), format!("{base}/agenda/{token}.ics"))
}

fn new_token() -> String {
    let mut bytes = [0u8; 32];
    rand::thread_rng().fill_bytes(&mut bytes);
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// `GET /agenda/{file}`: no sign-in, the token in the address is the key.
#[utoipa::path(
    get,
    path = "/agenda/{file}",
    operation_id = "getCalendarFile",
    tag = "Bijoux",
    summary = r#"The Agenda Bije (iCalendar)"#,
    description = r#"No sign-in: the token in the address is the key. The Bijoux I go to that started in the last 30 days or start later; a cancelled one stays 30 days, marked « ❌ Annulé ». Calendar apps refresh it every 15 minutes."#,
    params(
        ("file", description = r#"`<token>.ics`: the token of `GET /me/calendar-feed` (64 hex characters) and `.ics`."#),
    ),
    responses(
        (status = 200, description = r#"The calendar."#, body = String, content_type = "text/calendar"),
        (status = 404, description = r#"`not_found`: an unknown token or a name without `.ics`."#, body = crate::error::ErrorBody),
    ),
    security(()),
)]
pub async fn serve(State(state): State<AppState>, Path(file): Path<String>) -> AppResult<Response> {
    let not_found = || AppError::not_found("calendar not found");
    let token = file.strip_suffix(".ics").filter(|t| !t.is_empty()).ok_or_else(not_found)?;
    let user: Uuid = sqlx::query_scalar("SELECT id FROM users WHERE calendar_feed_token = $1")
        .bind(token)
        .fetch_optional(&state.db)
        .await?
        .ok_or_else(not_found)?;
    let events = sqlx::query_as::<_, FeedEvent>(
        "SELECT b.id, b.title, b.description, b.location, b.starts_at, b.ends_at,
                b.cancelled_at IS NOT NULL AS cancelled, b.sequence, b.updated_at
         FROM bijoux b JOIN bijou_responses r ON r.bijou_id = b.id
         WHERE r.user_id = $1 AND r.status = 'going'
           AND b.starts_at >= now() - interval '30 days'
           AND (b.cancelled_at IS NULL OR b.cancelled_at >= now() - interval '30 days')
         ORDER BY b.starts_at, b.id",
    )
    .bind(user)
    .fetch_all(&state.db)
    .await?;
    let body = render(&events, &state.config.public_url);
    Ok(([(header::CONTENT_TYPE, "text/calendar; charset=utf-8"), (header::CACHE_CONTROL, "no-cache")], body).into_response())
}

#[derive(Debug, Serialize, utoipa::ToSchema)]
pub struct FeedDto {
    pub url: String,
    pub https_url: String,
    pub offered: bool,
}

async fn dto(state: &AppState, user: Uuid, reset: bool) -> AppResult<Json<FeedDto>> {
    let sql = if reset {
        "UPDATE users SET calendar_feed_token = $2 WHERE id = $1 RETURNING calendar_feed_token, calendar_feed_offered_at IS NOT NULL"
    } else {
        "UPDATE users SET calendar_feed_token = COALESCE(calendar_feed_token, $2) WHERE id = $1 RETURNING calendar_feed_token, calendar_feed_offered_at IS NOT NULL"
    };
    let (token, offered): (Option<String>, bool) = sqlx::query_as(sql).bind(user).bind(new_token()).fetch_one(&state.db).await?;
    let (url, https_url) = feed_urls(&state.config.public_url, &token.unwrap_or_default());
    Ok(Json(FeedDto { url, https_url, offered }))
}

/// `GET /me/calendar-feed`: the subscription address, made on first use.
#[utoipa::path(
    get,
    path = "/me/calendar-feed",
    operation_id = "getCalendarFeed",
    tag = "Bijoux",
    summary = r#"My Agenda Bije address"#,
    description = r#"A calendar to subscribe to in Google Calendar, Apple Calendar…, with the Bijoux I go to. Made on the first call."#,
    responses(
        (status = 200, description = r#"The addresses."#, body = crate::bijoux::feed::FeedDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn get_feed(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<FeedDto>> {
    dto(&state, auth.user_id, false).await
}

/// `POST /me/calendar-feed/reset`: a new address, the old one stops working.
#[utoipa::path(
    post,
    path = "/me/calendar-feed/reset",
    operation_id = "resetCalendarFeed",
    tag = "Bijoux",
    summary = r#"Change my calendar's address"#,
    description = r#"The former address stops working."#,
    responses(
        (status = 200, description = r#"The new address."#, body = crate::bijoux::feed::FeedDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn reset_feed(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<FeedDto>> {
    dto(&state, auth.user_id, true).await
}

/// `POST /me/calendar-feed/offered`: the offer to subscribe was shown, no need to show it again.
#[utoipa::path(
    post,
    path = "/me/calendar-feed/offered",
    operation_id = "markCalendarFeedOffered",
    tag = "Bijoux",
    summary = r#"The subscription was offered"#,
    description = r#"Remembers that the app showed the offer to subscribe."#,
    responses(
        (status = 204, description = r#"Done."#),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn mark_offered(State(state): State<AppState>, auth: AuthUser) -> AppResult<StatusCode> {
    sqlx::query("UPDATE users SET calendar_feed_offered_at = COALESCE(calendar_feed_offered_at, now()) WHERE id = $1")
        .bind(auth.user_id)
        .execute(&state.db)
        .await?;
    Ok(StatusCode::NO_CONTENT)
}

#[cfg(test)]
mod tests {
    use super::*;
    use time::macros::datetime;

    fn example_events() -> Vec<FeedEvent> {
        vec![
            FeedEvent {
                id: Uuid::parse_str("11111111-1111-4111-8111-111111111111").unwrap(),
                title: "Les 30 ans de Rob, version très longue pour forcer le repli".into(),
                description: Some("Apportez un gâteau, des chaises; et de la bonne humeur.\nOn commence à l'apéro.".into()),
                location: Some("Chez Rob, 12 rue des Lilas, Lyon".into()),
                starts_at: datetime!(2026-11-14 18:30:00 UTC),
                ends_at: Some(datetime!(2026-11-14 23:00:00 UTC)),
                cancelled: false,
                sequence: 2,
                updated_at: datetime!(2026-10-20 09:15:30 UTC),
            },
            FeedEvent {
                id: Uuid::parse_str("22222222-2222-4222-8222-222222222222").unwrap(),
                title: "Randonnée".into(),
                description: None,
                location: None,
                starts_at: datetime!(2026-12-05 08:00:00 UTC),
                ends_at: None,
                cancelled: true,
                sequence: 1,
                updated_at: datetime!(2026-10-21 17:00:00 UTC),
            },
        ]
    }

    #[test]
    fn the_feed_matches_the_contract_example() {
        let text = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/fixtures/bijou_feed.ics")).unwrap();
        assert_eq!(render(&example_events(), "https://bije.pariente.org"), text);
    }

    #[test]
    fn folding_never_cuts_a_character() {
        let folded = fold(&format!("SUMMARY:{}", "💎é".repeat(40)));
        for line in folded.split("\r\n").filter(|l| !l.is_empty()) {
            assert!(line.len() <= 75);
        }
        assert_eq!(folded.replace("\r\n ", ""), format!("SUMMARY:{}\r\n", "💎é".repeat(40)));
    }

    #[test]
    fn a_short_line_is_left_alone() {
        assert_eq!(fold("VERSION:2.0"), "VERSION:2.0\r\n");
        assert_eq!(fold(&"a".repeat(75)), format!("{}\r\n", "a".repeat(75)));
    }

    #[test]
    fn text_is_escaped() {
        assert_eq!(escape("a\\b;c,d\ne\r\nf"), r"a\\b\;c\,d\ne\nf");
    }

    #[test]
    fn urls_use_webcal() {
        assert_eq!(feed_urls("https://bije.pariente.org", "ab").0, "webcal://bije.pariente.org/agenda/ab.ics");
        assert_eq!(feed_urls("https://bije.pariente.org", "ab").1, "https://bije.pariente.org/agenda/ab.ics");
        assert_eq!(feed_urls("http://localhost:8080/", "ab").1, "http://localhost:8080/agenda/ab.ics");
    }

    #[test]
    fn a_missing_end_is_two_hours_after_the_start() {
        let text = render(&example_events(), "https://bije.pariente.org");
        assert!(text.contains("DTEND:20261205T100000Z\r\n"));
        assert!(text.contains("STATUS:CANCELLED\r\n"));
        assert!(text.lines().all(|l| l.len() <= 75));
    }
}
