//! « Quand » in French, for the reminders (#267, #285) and the Bijou draft (#319): a delay (`2h`, `dans 3 jours`), a
//! day (`demain`, `lundi en 8`, `10/11`…) with an optional hour, Paris time. Pure; shared cases:
//! `contract/cases/commands.json` (`remind_delay`).
use time::{Date, Duration, Month, OffsetDateTime, PrimitiveDateTime, Time, Weekday};

use crate::bijoux::text::{from_paris, to_paris};

const MIN_SECONDS: i64 = 60;
const MAX_SECONDS: i64 = 1826 * 86_400;
const MAX_MONTHS: i32 = 60;

/// A day without an hour comes back at 8:00 (Paris).
pub const DEFAULT_HOUR: u8 = 8;
/// « ce soir ».
const EVENING_HOUR: u8 = 19;

/// How far ahead a reminder is due.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Delay {
    Seconds(i64),
    /// Calendar months (`mois`, `an`).
    Months(i32),
    /// That moment, Paris time.
    At(PrimitiveDateTime),
}

/// What [`parse`] found at the start of a text.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Found<'a> {
    pub delay: Delay,
    /// A day whose hour was written (`demain 14h`), or a delay: false for a bare day (`lundi`).
    pub hour_given: bool,
    /// The text after the moment.
    pub rest: &'a str,
}

/// The moment `delay` stands for, at `now`.
pub fn due_at(delay: Delay, now: OffsetDateTime) -> OffsetDateTime {
    match delay {
        Delay::Seconds(s) => now + Duration::seconds(s),
        Delay::Months(m) => add_months(now, m),
        Delay::At(local) => from_paris(local),
    }
}

/// Like Postgres' `+ interval 'n month'`: the same day, or the month's last one.
fn add_months(at: OffsetDateTime, months: i32) -> OffsetDateTime {
    let index = at.year() * 12 + (at.month() as i32 - 1) + months;
    let (year, month) = (index.div_euclid(12), Month::try_from((index.rem_euclid(12) + 1) as u8).expect("month"));
    let day = at.day().min(month.length(year));
    at.replace_date(Date::from_calendar_date(year, month, day).expect("day in month"))
}

/// One word: `(normalized, the text after it)`. Normalized: lowercase, no accent, no final `.` or `,`.
fn word(s: &str) -> Option<(String, &str)> {
    let s = s.trim_start();
    if s.is_empty() {
        return None;
    }
    let end = s.find(char::is_whitespace).unwrap_or(s.len());
    Some((normalize(&s[..end]), &s[end..]))
}

fn normalize(w: &str) -> String {
    w.trim_end_matches(['.', ','])
        .to_lowercase()
        .chars()
        .map(|c| match c {
            'é' | 'è' | 'ê' | 'ë' => 'e',
            'à' | 'â' | 'ä' => 'a',
            'û' | 'ù' | 'ü' => 'u',
            'î' | 'ï' => 'i',
            'ô' | 'ö' => 'o',
            'ç' => 'c',
            '’' => '\'',
            other => other,
        })
        .collect()
}

/// The next words if they are exactly `expected` (normalized): the text after them.
fn words<'a>(s: &'a str, expected: &[&str]) -> Option<&'a str> {
    let mut rest = s;
    for e in expected {
        let (w, after) = word(rest)?;
        if w != *e {
            return None;
        }
        rest = after;
    }
    Some(rest)
}

/// The moment at the start of `text` (leading whitespace ignored): `None` when there is none, `Some(Err)` for a moment
/// written right but not acceptable (past, beyond 5 years, no such day). `now` is the time of the send.
pub fn parse(text: &str, now: OffsetDateTime) -> Option<Result<Found<'_>, ()>> {
    let today = to_paris(now).date();
    // An hour alone (« 17h50 », « à 17h », « 11:30 »): today, or tomorrow once it has passed.
    if let Some((time, rest)) = bare_hour(text) {
        let mut local = PrimitiveDateTime::new(today, time);
        if from_paris(local) <= now {
            local = PrimitiveDateTime::new(today + Duration::days(1), time);
        }
        return Some(Ok(Found { delay: Delay::At(local), hour_given: true, rest }));
    }
    let (day, rest, evening) = match day(text, today)? {
        Ok(day) => day,
        Err(()) => return Some(Err(())),
    };
    let Some(day) = day else {
        // A delay: `rest` is after it.
        return delay(text).map(|r| r.map(|(delay, rest)| Found { delay, hour_given: true, rest }));
    };
    let (hour, rest) = match hour(rest) {
        Some((time, after)) => (Some(time), after),
        None => (None, rest),
    };
    let time = hour.unwrap_or_else(|| Time::from_hms(if evening { EVENING_HOUR } else { DEFAULT_HOUR }, 0, 0).expect("hour"));
    let local = match day {
        Day::Fixed(date) => PrimitiveDateTime::new(date, time),
        // A date without a year: the next one still ahead at that hour.
        Day::Yearless(day, month) => {
            let ahead = (today.year()..=today.year() + 5).find_map(|y| {
                let local = PrimitiveDateTime::new(Date::from_calendar_date(y, month, day).ok()?, time);
                (from_paris(local) > now).then_some(local)
            });
            match ahead {
                Some(local) => local,
                None => return Some(Err(())),
            }
        }
    };
    let at = from_paris(local);
    if at <= now || at > now + Duration::days(1826) {
        return Some(Err(()));
    }
    Some(Ok(Found { delay: Delay::At(local), hour_given: hour.is_some() || evening, rest }))
}

enum Day {
    Fixed(Date),
    Yearless(u8, Month),
}

/// A day at the start of `text`: `Some(Ok((None, …)))` when the text starts with a delay instead (left to [`delay`]),
/// `None` when it starts with neither. The `bool` is « ce soir ».
#[allow(clippy::type_complexity)]
fn day(text: &str, today: Date) -> Option<Result<(Option<Day>, &str, bool), ()>> {
    let (first, after_first) = word(text)?;
    let fixed = |d: Date, rest| Some(Ok((Some(Day::Fixed(d)), rest, false)));
    if first.starts_with(|c: char| c.is_ascii_digit()) || first == "dans" {
        // A date (`10/11`, `10 nov`) or a delay (`2h`, `dans 3 jours`).
        return match date(text) {
            Some(Ok((day, rest))) => Some(Ok((Some(day), rest, false))),
            Some(Err(())) => Some(Err(())),
            None => Some(Ok((None, text, false))),
        };
    }
    match first.as_str() {
        "aujourd'hui" | "aujourdhui" | "auj" => fixed(today, after_first),
        "demain" => fixed(today + Duration::days(1), after_first),
        "apres-demain" => fixed(today + Duration::days(2), after_first),
        "apres" => words(after_first, &["demain"]).and_then(|rest| fixed(today + Duration::days(2), rest)),
        "ce" => {
            let (second, rest) = word(after_first)?;
            match second.as_str() {
                "soir" => Some(Ok((Some(Day::Fixed(today)), rest, true))),
                "week-end" | "weekend" | "we" => fixed(weekend(today), rest),
                _ => None,
            }
        }
        "la" => words(after_first, &["semaine"]).and_then(next_week).and_then(|rest| fixed(next(today, Weekday::Monday), rest)),
        "semaine" => next_week(after_first).and_then(|rest| fixed(next(today, Weekday::Monday), rest)),
        "le" => match words(after_first, &["mois"]) {
            Some(after) => next_word(after).and_then(|rest| fixed(first_of_next_month(today), rest)),
            // « le 10 nov », « le lundi »: a day after « le » (not « le 2h »).
            None => match day(after_first, today)? {
                Ok((Some(day), rest, evening)) => Some(Ok((Some(day), rest, evening))),
                Ok((None, _, _)) => None,
                Err(()) => Some(Err(())),
            },
        },
        "mois" => next_word(after_first).and_then(|rest| fixed(first_of_next_month(today), rest)),
        name => {
            let weekday = weekday(name)?;
            let mut day = next(today, weekday);
            let mut rest = after_first;
            if let Some(after) = words(rest, &["prochain"]) {
                rest = after;
            }
            if let Some(after) = words(rest, &["en", "8"]).or_else(|| words(rest, &["en", "huit"])) {
                day += Duration::days(7);
                rest = after;
            }
            fixed(day, rest)
        }
    }
}

/// `pro` or `prochaine`, after « semaine ».
fn next_week(s: &str) -> Option<&str> {
    let (w, rest) = word(s)?;
    matches!(w.as_str(), "pro" | "prochaine").then_some(rest)
}

/// `pro` or `prochain`, after « mois ».
fn next_word(s: &str) -> Option<&str> {
    let (w, rest) = word(s)?;
    matches!(w.as_str(), "pro" | "prochain").then_some(rest)
}

fn weekday(name: &str) -> Option<Weekday> {
    Some(match name {
        "lundi" => Weekday::Monday,
        "mardi" => Weekday::Tuesday,
        "mercredi" => Weekday::Wednesday,
        "jeudi" => Weekday::Thursday,
        "vendredi" => Weekday::Friday,
        "samedi" => Weekday::Saturday,
        "dimanche" => Weekday::Sunday,
        _ => return None,
    })
}

/// The next `weekday` after `today` (never today).
fn next(today: Date, weekday: Weekday) -> Date {
    let mut day = today + Duration::days(1);
    while day.weekday() != weekday {
        day += Duration::days(1);
    }
    day
}

/// « ce week-end »: Saturday; on Saturday, Sunday; on Sunday, the next Saturday.
fn weekend(today: Date) -> Date {
    match today.weekday() {
        Weekday::Saturday => today + Duration::days(1),
        _ => next(today, Weekday::Saturday),
    }
}

fn first_of_next_month(today: Date) -> Date {
    let (year, month) = if today.month() == Month::December { (today.year() + 1, Month::January) } else { (today.year(), today.month().next()) };
    Date::from_calendar_date(year, month, 1).expect("1st")
}

/// An hour after a day, with an optional `à`: `14h`, `14h30`, `14 h`, `14:30`. Nothing is taken when there is none.
fn hour(s: &str) -> Option<(Time, &str)> {
    let s = match word(s) {
        Some((w, after)) if w == "a" => after,
        _ => s,
    };
    let (w, after) = word(s)?;
    if let Some(time) = clock(&w) {
        return Some((time, after));
    }
    // `14 h`
    let h: u8 = (w.len() <= 2 && w.bytes().all(|b| b.is_ascii_digit())).then(|| w.parse().ok())??;
    let rest = words(after, &["h"])?;
    Some((Time::from_hms(h, 0, 0).ok()?, rest))
}

/// An hour with no day before it: after `à` (`à 17h`, `a 17h50`), or alone with its minutes (`17h50`, `11:30`). A bare
/// `17h` stays a delay (in 17 hours), as before.
fn bare_hour(s: &str) -> Option<(Time, &str)> {
    let (first, after) = word(s)?;
    if first == "a" {
        let (w, rest) = word(after)?;
        return clock(&w).map(|t| (t, rest));
    }
    let with_minutes = first.contains(':') || first.split_once('h').is_some_and(|(_, m)| !m.is_empty());
    if with_minutes {
        return clock(&first).map(|t| (t, after));
    }
    None
}

/// `14h`, `14h30`, `14:30`, `8h05`.
fn clock(w: &str) -> Option<Time> {
    let (h, m) = w.split_once(['h', ':'])?;
    let valid = |s: &str, max: usize| (1..=max).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_digit());
    if !valid(h, 2) || !(m.is_empty() || (m.len() == 2 && valid(m, 2))) || (m.is_empty() && w.contains(':')) {
        return None;
    }
    Time::from_hms(h.parse().ok()?, if m.is_empty() { 0 } else { m.parse().ok()? }, 0).ok()
}

enum Unit {
    Seconds(i64),
    Months(i32),
}

fn unit(word: &str) -> Option<Unit> {
    Some(match word {
        "min" | "minute" | "minutes" => Unit::Seconds(60),
        "h" | "heure" | "heures" => Unit::Seconds(3_600),
        "j" | "jour" | "jours" => Unit::Seconds(86_400),
        "sem" | "semaine" | "semaines" => Unit::Seconds(604_800),
        "mois" => Unit::Months(1),
        "an" | "ans" => Unit::Months(12),
        _ => return None,
    })
}

/// A number and a unit (`2h`, `3 jours`, `dans 30min`).
fn delay(text: &str) -> Option<Result<(Delay, &str), ()>> {
    let mut s = text.trim_start();
    if let Some(after) = words(s, &["dans"]) {
        s = after.trim_start();
    }
    let digits = s.find(|c: char| !c.is_ascii_digit()).unwrap_or(s.len());
    if digits == 0 {
        return None;
    }
    let number: i64 = match s[..digits].parse() {
        Ok(n) => n,
        Err(_) => return Some(Err(())),
    };
    let (unit_word, rest) = word(&s[digits..])?;
    let unit = unit(&unit_word)?;
    Some(match unit {
        Unit::Seconds(each) => match number.checked_mul(each) {
            Some(seconds) if (MIN_SECONDS..=MAX_SECONDS).contains(&seconds) => Ok((Delay::Seconds(seconds), rest)),
            _ => Err(()),
        },
        Unit::Months(each) => match i32::try_from(number).ok().and_then(|n| n.checked_mul(each)) {
            Some(months) if (1..=MAX_MONTHS).contains(&months) => Ok((Delay::Months(months), rest)),
            _ => Err(()),
        },
    })
}

fn month_named(word: &str) -> Option<Month> {
    Month::try_from(match word {
        "janv" | "janvier" => 1,
        "fevr" | "fev" | "fevrier" => 2,
        "mars" => 3,
        "avr" | "avril" => 4,
        "mai" => 5,
        "juin" => 6,
        "juil" | "juillet" => 7,
        "aout" => 8,
        "sept" | "septembre" => 9,
        "oct" | "octobre" => 10,
        "nov" | "novembre" => 11,
        "dec" | "decembre" => 12,
        _ => return None,
    })
    .ok()
}

/// 1 or 2 digits.
fn small(s: &str) -> Option<u8> {
    ((1..=2).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_digit())).then(|| s.parse().ok())?
}

fn year(s: &str) -> Option<i32> {
    (s.len() == 4 && s.bytes().all(|b| b.is_ascii_digit())).then(|| s.parse().ok())?
}

/// `jj/mm[/aaaa]` or `jj <mois> [aaaa]`: `None` when the text does not start with a date, `Some(Err)` for one that
/// does not exist (`31/02/2027`, month 13).
fn date(text: &str) -> Option<Result<(Day, &str), ()>> {
    let (first, after_first) = word(text)?;
    let (day, month, year, rest) = if first.contains('/') {
        let parts: Vec<&str> = first.split('/').collect();
        match parts.as_slice() {
            [d, m] => (small(d)?, small(m)?, None, after_first),
            [d, m, y] => (small(d)?, small(m)?, Some(year(y)?), after_first),
            _ => return None,
        }
    } else {
        let day = small(&first)?;
        let (second, after_month) = word(after_first)?;
        let month = month_named(&second)? as u8;
        match word(after_month) {
            Some((third, after_year)) if year(&third).is_some() => (day, month, year(&third), after_year),
            _ => (day, month, None, after_month),
        }
    };
    let Ok(month) = Month::try_from(month) else { return Some(Err(())) };
    Some(match year {
        Some(y) => Date::from_calendar_date(y, month, day).map(|d| (Day::Fixed(d), rest)).map_err(|_| ()),
        // Checked against the hour later: the 29 February waits for a leap year.
        None if (1..=31).contains(&day) => Ok((Day::Yearless(day, month), rest)),
        None => Err(()),
    })
}

/// The first day (not a delay: « 3 ans », « 24h » are words of a title) anywhere in `text`, at the start of a word: its
/// byte range and what was found (`/bijou`'s draft).
pub fn find_day(text: &str, now: OffsetDateTime) -> Option<(std::ops::Range<usize>, Found<'_>)> {
    let starts = std::iter::once(0).chain(text.char_indices().filter(|(_, c)| c.is_whitespace()).map(|(i, c)| i + c.len_utf8()));
    for start in starts {
        if start >= text.len() || text[start..].starts_with(char::is_whitespace) {
            continue;
        }
        if let Some(Ok(found)) = parse(&text[start..], now).filter(|r| matches!(r, Ok(Found { delay: Delay::At(_), .. }))) {
            let end = text.len() - found.rest.len();
            return Some((start..end, found));
        }
    }
    None
}
