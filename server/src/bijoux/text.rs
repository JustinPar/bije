//! French texts written by the server (fallback body, notifications, system lines, AI line), in Paris time.
//! Shared cases: `contract/cases/bijoux.json`.

use time::{Date, Month, OffsetDateTime, PrimitiveDateTime, UtcOffset, Weekday};

const WINTER: UtcOffset = match UtcOffset::from_hms(1, 0, 0) {
    Ok(o) => o,
    Err(_) => panic!("valid offset"),
};
const SUMMER: UtcOffset = match UtcOffset::from_hms(2, 0, 0) {
    Ok(o) => o,
    Err(_) => panic!("valid offset"),
};

/// The last Sunday of `month`: the day the EU changes the clocks, at 01:00 UTC.
fn last_sunday(year: i32, month: Month) -> OffsetDateTime {
    let last = Date::from_calendar_date(year, month, 31).expect("March and October have 31 days");
    let day = last - time::Duration::days(last.weekday().number_days_from_sunday() as i64);
    day.with_hms(1, 0, 0).expect("valid time").assume_utc()
}

/// `+02:00` from the last Sunday of March 01:00 UTC to the last Sunday of October 01:00 UTC, else `+01:00`.
pub fn paris_offset(at: OffsetDateTime) -> UtcOffset {
    let at = at.to_offset(UtcOffset::UTC);
    let year = at.year();
    if at >= last_sunday(year, Month::March) && at < last_sunday(year, Month::October) {
        SUMMER
    } else {
        WINTER
    }
}

pub fn to_paris(at: OffsetDateTime) -> PrimitiveDateTime {
    let local = at.to_offset(paris_offset(at));
    PrimitiveDateTime::new(local.date(), local.time())
}

/// Paris wall-clock time to an instant. An ambiguous hour (autumn) takes `+01:00`; a missing one (spring) too.
pub fn from_paris(local: PrimitiveDateTime) -> OffsetDateTime {
    for offset in [WINTER, SUMMER] {
        let at = local.assume_offset(offset).to_offset(UtcOffset::UTC);
        if paris_offset(at) == offset {
            return at;
        }
    }
    local.assume_offset(WINTER).to_offset(UtcOffset::UTC)
}

pub(crate) fn weekday(day: Weekday) -> &'static str {
    match day {
        Weekday::Monday => "lundi",
        Weekday::Tuesday => "mardi",
        Weekday::Wednesday => "mercredi",
        Weekday::Thursday => "jeudi",
        Weekday::Friday => "vendredi",
        Weekday::Saturday => "samedi",
        Weekday::Sunday => "dimanche",
    }
}

fn month(m: Month) -> &'static str {
    match m {
        Month::January => "janvier",
        Month::February => "février",
        Month::March => "mars",
        Month::April => "avril",
        Month::May => "mai",
        Month::June => "juin",
        Month::July => "juillet",
        Month::August => "août",
        Month::September => "septembre",
        Month::October => "octobre",
        Month::November => "novembre",
        Month::December => "décembre",
    }
}

fn short_month(m: Month) -> &'static str {
    match m {
        Month::January => "janv.",
        Month::February => "févr.",
        Month::March => "mars",
        Month::April => "avr.",
        Month::May => "mai",
        Month::June => "juin",
        Month::July => "juil.",
        Month::August => "août",
        Month::September => "sept.",
        Month::October => "oct.",
        Month::November => "nov.",
        Month::December => "déc.",
    }
}

fn capitalized(s: String) -> String {
    let mut chars = s.chars();
    match chars.next() {
        Some(first) => first.to_uppercase().chain(chars).collect(),
        None => s,
    }
}

fn day_of_month(d: u8) -> String {
    if d == 1 { "1er".to_string() } else { d.to_string() }
}

/// `21 h`, `21 h 30`, `0 h`.
pub fn hour(local: PrimitiveDateTime) -> String {
    match local.minute() {
        0 => format!("{} h", local.hour()),
        m => format!("{} h {m:02}", local.hour()),
    }
}

/// `samedi 24 octobre` (`1er` for the first).
fn day_text(local: PrimitiveDateTime) -> String {
    format!("{} {} {}", weekday(local.weekday()), day_of_month(local.day()), month(local.month()))
}

/// `Samedi 24 octobre à 21 h`.
pub fn long_date(at: OffsetDateTime) -> String {
    let local = to_paris(at);
    capitalized(format!("{} à {}", day_text(local), hour(local)))
}

/// `Samedi 24 oct. à 21 h`.
pub fn short_date(at: OffsetDateTime) -> String {
    let local = to_paris(at);
    let text = format!("{} {} {} à {}", weekday(local.weekday()), day_of_month(local.day()), short_month(local.month()), hour(local));
    capitalized(text)
}

/// `samedi 24 octobre, 22 h`.
pub fn change_date(at: OffsetDateTime) -> String {
    let local = to_paris(at);
    format!("{}, {}", day_text(local), hour(local))
}

/// The body older apps show for a Bijou card.
pub fn fallback_body(title: &str, starts_at: OffsetDateTime, location: Option<&str>) -> String {
    let place = location.map(|l| format!(" · {l}")).unwrap_or_default();
    format!("💎 Bijou : {title}\n{}{place}\n(Mets Bije à jour pour répondre.)", long_date(starts_at))
}

/// Notification (title, body): a short title (one line everywhere), the Bijou's name first in the body (#256).
pub fn invitation_alert(inviter: &str, title: &str, starts_at: OffsetDateTime) -> (String, String) {
    (format!("💎 {inviter} t'invite"), format!("{title} · {}", short_date(starts_at)))
}

pub fn eve_alert(title: &str) -> (String, String) {
    ("💎 Demain".to_string(), format!("{title} · Tu n'as pas encore répondu"))
}

pub fn soon_alert(title: &str, location: Option<&str>, starts_at: OffsetDateTime) -> (String, String) {
    let body = location.map(str::to_string).unwrap_or_else(|| hour(to_paris(starts_at)));
    ("💎 Dans 2 h".to_string(), format!("{title} · {body}"))
}

/// `new_location`: `None` unchanged, `Some(None)` removed, `Some(Some(l))` changed.
pub fn changed_alert(title: &str, new_start: Option<OffsetDateTime>, new_location: Option<Option<&str>>) -> (String, String) {
    let mut parts = vec![title.to_string()];
    if let Some(at) = new_start {
        parts.push(format!("Nouvelle heure : {}", change_date(at)));
    }
    match new_location {
        Some(Some(l)) => parts.push(format!("Nouveau lieu : {l}")),
        Some(None) => parts.push("Lieu retiré".to_string()),
        None => {}
    }
    ("💎 Bijou modifié".to_string(), parts.join(" · "))
}

pub fn cancelled_alert(title: &str, starts_at: OffsetDateTime) -> (String, String) {
    ("💎 Bijou annulé".to_string(), format!("{title} · {}", short_date(starts_at)))
}

/// An organizer took the person out of the Bijou (#271).
pub fn uninvited_alert(title: &str, organizer: &str) -> (String, String) {
    ("💎 Retiré du Bijou".to_string(), format!("{title} · {organizer} t'a retiré"))
}

/// Body of the suggestion notification (the title is the conversation name).
pub fn suggestion_body(yes: usize, title: &str) -> String {
    let who = if yes == 1 { "1 personne est chaude".to_string() } else { format!("{yes} personnes sont chaudes") };
    format!("💎 {who} pour « {title} ». Créer le Bijou ?")
}

/// System lines of the discussion.
pub fn moved_line(actor: &str, starts_at: OffsetDateTime) -> String {
    format!("{actor} a déplacé le Bijou à {}", change_date(starts_at))
}

pub fn place_line(actor: &str, location: Option<&str>) -> String {
    match location {
        Some(l) => format!("{actor} a changé le lieu : {l}"),
        None => format!("{actor} a retiré le lieu"),
    }
}

pub fn cancelled_line(actor: &str) -> String {
    format!("{actor} a annulé le Bijou")
}

/// What the AI is told about a Bijou card.
#[derive(Debug, Clone)]
pub struct BijouBrief {
    pub title: String,
    pub starts_at: OffsetDateTime,
    pub location: Option<String>,
    pub going: i64,
    pub maybe: i64,
    pub cancelled: bool,
    /// False for a private Bijou the reader cannot see: only the name and the date are shared.
    pub visible: bool,
}

/// What a reader of `card` may be told: the full form when `visible`, else the shared one.
pub fn brief(card: &super::BijouCardDto) -> BijouBrief {
    BijouBrief {
        title: card.title.clone(),
        starts_at: card.starts_at,
        location: card.location.clone(),
        going: card.counts.as_ref().map_or(0, |c| c.going),
        maybe: card.counts.as_ref().map_or(0, |c| c.maybe),
        cancelled: card.cancelled,
        visible: card.visible,
    }
}

pub fn ai_line(b: &BijouBrief) -> String {
    let local = to_paris(b.starts_at);
    let mut line = format!("[bijou] {}, {} {}", b.title, day_text(local), hour(local));
    if !b.visible {
        line.push_str(", sur invitation");
    } else {
        if let Some(l) = &b.location {
            line.push_str(&format!(", {l}"));
        }
        if b.going > 0 {
            line.push_str(&format!(", {} {}", b.going, if b.going == 1 { "participe" } else { "participent" }));
        }
        if b.maybe > 0 {
            line.push_str(&format!(", {} peut-être", b.maybe));
        }
    }
    if b.cancelled {
        line.push_str(", annulé");
    }
    line
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde::Deserialize;
    use time::format_description::well_known::Rfc3339;
    use time::macros::{datetime, offset};

    #[derive(Deserialize)]
    struct Cases {
        fallback: Vec<FallbackCase>,
        server_dates: Vec<DateCase>,
    }
    #[derive(Deserialize)]
    struct FallbackCase {
        title: String,
        starts_at: String,
        location: Option<String>,
        body: String,
    }
    #[derive(Deserialize)]
    struct DateCase {
        at: String,
        long: String,
        short: String,
        change: String,
    }

    fn at(s: &str) -> OffsetDateTime {
        OffsetDateTime::parse(s, &Rfc3339).unwrap()
    }

    fn cases() -> Cases {
        let text = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/cases/bijoux.json")).unwrap();
        serde_json::from_str(&text).unwrap()
    }

    #[test]
    fn shared_fallback_cases() {
        for case in cases().fallback {
            let got = fallback_body(&case.title, at(&case.starts_at), case.location.as_deref());
            assert_eq!(got, case.body);
        }
    }

    #[test]
    fn shared_server_dates() {
        for case in cases().server_dates {
            let t = at(&case.at);
            assert_eq!(long_date(t), case.long, "long {}", case.at);
            assert_eq!(short_date(t), case.short, "short {}", case.at);
            assert_eq!(change_date(t), case.change, "change {}", case.at);
        }
    }

    #[test]
    fn hours() {
        assert_eq!(hour(datetime!(2026-10-24 21:00)), "21 h");
        assert_eq!(hour(datetime!(2026-10-24 21:30)), "21 h 30");
        assert_eq!(hour(datetime!(2026-10-24 00:00)), "0 h");
        assert_eq!(hour(datetime!(2026-10-24 09:05)), "9 h 05");
    }

    #[test]
    fn paris_time_follows_daylight_saving() {
        assert_eq!(paris_offset(datetime!(2026-10-25 00:59 UTC)), offset!(+2));
        assert_eq!(paris_offset(datetime!(2026-10-25 01:00 UTC)), offset!(+1));
        assert_eq!(paris_offset(datetime!(2026-03-29 01:00 UTC)), offset!(+2));
        assert_eq!(from_paris(datetime!(2026-10-21 20:00)), datetime!(2026-10-21 18:00 UTC));
        assert_eq!(from_paris(datetime!(2026-12-21 20:00)), datetime!(2026-12-21 19:00 UTC));
    }

    #[test]
    fn paris_time_around_the_changes() {
        assert_eq!(paris_offset(datetime!(2026-03-29 00:59 UTC)), offset!(+1));
        // The last Sunday is not always the 25th or 29th.
        assert_eq!(paris_offset(datetime!(2027-03-28 01:00 UTC)), offset!(+2));
        assert_eq!(paris_offset(datetime!(2027-03-28 00:59 UTC)), offset!(+1));
        assert_eq!(paris_offset(datetime!(2027-10-31 01:00 UTC)), offset!(+1));
        // Ambiguous hour (autumn): +01:00 is tried first, so winter time wins. Missing hour (spring): +01:00.
        assert_eq!(from_paris(datetime!(2026-10-25 02:30)), datetime!(2026-10-25 01:30 UTC));
        assert_eq!(from_paris(datetime!(2026-03-29 02:30)), datetime!(2026-03-29 01:30 UTC));
        assert_eq!(from_paris(datetime!(2026-10-25 03:00)), datetime!(2026-10-25 02:00 UTC));
    }

    #[test]
    fn first_of_the_month_and_midnight() {
        assert_eq!(long_date(datetime!(2026-10-31 23:00 UTC)), "Dimanche 1er novembre à 0 h");
        assert_eq!(long_date(datetime!(2026-11-02 09:00 UTC)), "Lundi 2 novembre à 10 h");
    }

    #[test]
    fn alerts_and_lines() {
        let at = datetime!(2026-10-24 19:00 UTC);
        assert_eq!(invitation_alert("Tony", "Les 30 ans de Rob", at), ("💎 Tony t'invite".into(), "Les 30 ans de Rob · Samedi 24 oct. à 21 h".into()));
        assert_eq!(eve_alert("Les 30 ans de Rob"), ("💎 Demain".into(), "Les 30 ans de Rob · Tu n'as pas encore répondu".into()));
        assert_eq!(soon_alert("Les 30 ans de Rob", Some("Le Perchoir"), at), ("💎 Dans 2 h".into(), "Les 30 ans de Rob · Le Perchoir".into()));
        assert_eq!(soon_alert("X", None, at).1, "X · 21 h");
        assert_eq!(changed_alert("X", Some(datetime!(2026-10-24 20:00 UTC)), Some(Some("Le Baron"))).1, "X · Nouvelle heure : samedi 24 octobre, 22 h · Nouveau lieu : Le Baron");
        assert_eq!(changed_alert("X", Some(datetime!(2026-10-24 20:00 UTC)), None), ("💎 Bijou modifié".into(), "X · Nouvelle heure : samedi 24 octobre, 22 h".into()));
        assert_eq!(changed_alert("X", None, Some(None)).1, "X · Lieu retiré");
        assert_eq!(uninvited_alert("Les 30 ans de Rob", "Tony"), ("💎 Retiré du Bijou".into(), "Les 30 ans de Rob · Tony t'a retiré".into()));
        assert_eq!(cancelled_alert("Les 30 ans de Rob", at), ("💎 Bijou annulé".into(), "Les 30 ans de Rob · Samedi 24 oct. à 21 h".into()));
        assert_eq!(suggestion_body(3, "Bière demain soir"), "💎 3 personnes sont chaudes pour « Bière demain soir ». Créer le Bijou ?");
        assert_eq!(suggestion_body(1, "Bière"), "💎 1 personne est chaude pour « Bière ». Créer le Bijou ?");
        assert_eq!(moved_line("Tony", datetime!(2026-10-24 20:00 UTC)), "Tony a déplacé le Bijou à samedi 24 octobre, 22 h");
        assert_eq!(place_line("Tony", Some("Le Baron")), "Tony a changé le lieu : Le Baron");
        assert_eq!(place_line("Tony", None), "Tony a retiré le lieu");
        assert_eq!(cancelled_line("Tony"), "Tony a annulé le Bijou");
    }

    #[test]
    fn the_ai_line() {
        let b = BijouBrief { title: "Les 30 ans de Rob".into(), starts_at: datetime!(2026-10-24 19:00 UTC), location: Some("Le Perchoir".into()), going: 8, maybe: 3, cancelled: false, visible: true };
        assert_eq!(ai_line(&b), "[bijou] Les 30 ans de Rob, samedi 24 octobre 21 h, Le Perchoir, 8 participent, 3 peut-être");
        assert_eq!(ai_line(&BijouBrief { visible: false, ..b.clone() }), "[bijou] Les 30 ans de Rob, samedi 24 octobre 21 h, sur invitation");
        assert_eq!(ai_line(&BijouBrief { cancelled: true, ..b.clone() }), "[bijou] Les 30 ans de Rob, samedi 24 octobre 21 h, Le Perchoir, 8 participent, 3 peut-être, annulé");
        let one = BijouBrief { location: None, going: 1, maybe: 0, ..b };
        assert_eq!(ai_line(&one), "[bijou] Les 30 ans de Rob, samedi 24 octobre 21 h, 1 participe");
    }
}
