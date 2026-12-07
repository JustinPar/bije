//! Pure rules of a Bijou: field validation, when it is over, who sees it and who invites.
//! Shared cases: `contract/cases/bijoux.json` (also read by the clients).

use time::{Duration, OffsetDateTime};

use super::Status;

pub const MAX_TITLE_CHARS: usize = 80;
pub const MAX_LOCATION_CHARS: usize = 200;
pub const MAX_DESCRIPTION_CHARS: usize = 2000;
/// How far ahead a Bijou may start.
pub const MAX_AHEAD: Duration = Duration::days(730);
/// Longest stretch between start and end.
pub const MAX_LENGTH: Duration = Duration::days(7);
/// A Bijou without an end is over this long after its start.
pub const PAST_AFTER: Duration = Duration::hours(6);

/// Fields as sent by a client.
pub struct BijouInput<'a> {
    pub title: &'a str,
    pub description: Option<&'a str>,
    pub location: Option<&'a str>,
    pub starts_at: Option<OffsetDateTime>,
    pub ends_at: Option<OffsetDateTime>,
}

/// Fields as stored: trimmed, blanks turned into absent.
#[derive(Debug, Clone, PartialEq)]
pub struct ValidBijou {
    pub title: String,
    pub description: Option<String>,
    pub location: Option<String>,
    pub starts_at: OffsetDateTime,
    pub ends_at: Option<OffsetDateTime>,
}

fn trimmed(s: Option<&str>) -> Option<String> {
    s.map(str::trim).filter(|s| !s.is_empty()).map(str::to_string)
}

/// Checks the fields of a new Bijou (and of an edited one, with its current start kept by the caller).
pub fn validate(input: &BijouInput, now: OffsetDateTime) -> Result<ValidBijou, String> {
    let title = input.title.trim();
    if title.is_empty() || title.chars().count() > MAX_TITLE_CHARS {
        return Err(format!("title must be 1 to {MAX_TITLE_CHARS} characters"));
    }
    let location = trimmed(input.location);
    if location.as_ref().is_some_and(|l| l.chars().count() > MAX_LOCATION_CHARS) {
        return Err(format!("location must be at most {MAX_LOCATION_CHARS} characters"));
    }
    let description = trimmed(input.description);
    if description.as_ref().is_some_and(|d| d.chars().count() > MAX_DESCRIPTION_CHARS) {
        return Err(format!("description must be at most {MAX_DESCRIPTION_CHARS} characters"));
    }
    let starts_at = input.starts_at.ok_or("starts_at is required")?;
    if starts_at < now || starts_at > now + MAX_AHEAD {
        return Err("starts_at must be between now and 2 years ahead".to_string());
    }
    if let Some(ends_at) = input.ends_at {
        if ends_at <= starts_at || ends_at - starts_at > MAX_LENGTH {
            return Err("ends_at must be after starts_at, at most 7 days later".to_string());
        }
    }
    Ok(ValidBijou { title: title.to_string(), description, location, starts_at, ends_at: input.ends_at })
}

/// Over: the end has passed, or without an end, 6 hours after the start.
pub fn is_past(starts_at: OffsetDateTime, ends_at: Option<OffsetDateTime>, now: OffsetDateTime) -> bool {
    now >= ends_at.unwrap_or(starts_at + PAST_AFTER)
}

/// What a reader is to a Bijou: `status` is their answer row, if any.
pub struct Viewer {
    pub status: Option<Status>,
    pub organizer: bool,
    pub owner: bool,
}

pub fn can_see(public: bool, v: &Viewer) -> bool {
    public || v.status.is_some() || v.organizer
}

/// Inviting and sharing are the same right. A guest of a private Bijou who answered « Non » loses it.
pub fn can_invite(public: bool, guests_can_invite: bool, v: &Viewer) -> bool {
    if public {
        return can_see(public, v);
    }
    v.organizer || (guests_can_invite && !matches!(v.status, None | Some(Status::Declined)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde::Deserialize;
    use time::format_description::well_known::Rfc3339;
    use time::macros::datetime;

    #[derive(Deserialize)]
    struct Cases {
        validation: Vec<ValidationCase>,
        past: Vec<PastCase>,
    }
    #[derive(Deserialize)]
    struct ValidationCase {
        now: String,
        title: String,
        starts_at: String,
        ends_at: Option<String>,
        location: Option<String>,
        description: Option<String>,
        ok: bool,
        title_kept: Option<String>,
    }
    #[derive(Deserialize)]
    struct PastCase {
        now: String,
        starts_at: String,
        ends_at: Option<String>,
        past: bool,
    }

    /// `TITLE_n`, `LOCATION_n` and `DESCRIPTION_n` stand for n times « a ».
    fn expand(s: &str) -> String {
        for prefix in ["TITLE_", "LOCATION_", "DESCRIPTION_"] {
            if let Some(n) = s.strip_prefix(prefix).and_then(|n| n.parse::<usize>().ok()) {
                return "a".repeat(n);
            }
        }
        s.to_string()
    }

    fn at(s: &str) -> OffsetDateTime {
        OffsetDateTime::parse(s, &Rfc3339).unwrap()
    }

    fn cases() -> Cases {
        let text = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/cases/bijoux.json")).unwrap();
        serde_json::from_str(&text).unwrap()
    }

    #[test]
    fn shared_validation_cases() {
        for case in cases().validation {
            let title = expand(&case.title);
            let location = case.location.as_deref().map(expand);
            let description = case.description.as_deref().map(expand);
            let input = BijouInput {
                title: &title,
                description: description.as_deref(),
                location: location.as_deref(),
                starts_at: Some(at(&case.starts_at)),
                ends_at: case.ends_at.as_deref().map(at),
            };
            let got = validate(&input, at(&case.now));
            assert_eq!(got.is_ok(), case.ok, "{:?}: {got:?}", case.title);
            if let (Ok(valid), Some(kept)) = (got, case.title_kept) {
                assert_eq!(valid.title, kept);
            }
        }
    }

    #[test]
    fn a_missing_start_is_refused_and_blanks_are_absent() {
        let now = datetime!(2026-10-20 10:00 UTC);
        let mut input = BijouInput { title: "A", description: Some("  "), location: Some(" "), starts_at: None, ends_at: None };
        assert!(validate(&input, now).is_err());
        input.starts_at = Some(datetime!(2026-10-24 19:00 UTC));
        let valid = validate(&input, now).unwrap();
        assert_eq!((valid.description, valid.location), (None, None));
    }

    #[test]
    fn shared_past_cases() {
        for case in cases().past {
            let got = is_past(at(&case.starts_at), case.ends_at.as_deref().map(at), at(&case.now));
            assert_eq!(got, case.past, "{:?} {:?} at {}", case.starts_at, case.ends_at, case.now);
        }
    }

    #[test]
    fn rights() {
        let viewer = |status, organizer| Viewer { status, organizer, owner: false };
        let stranger = viewer(None, false);
        let declined = viewer(Some(Status::Declined), false);
        let organizer = viewer(Some(Status::Going), true);
        // Private: only people with a row see it, and guests invite only when allowed.
        assert!(!can_see(false, &stranger));
        assert!(can_see(false, &declined));
        assert!(can_see(false, &organizer));
        assert!(!can_invite(false, true, &stranger));
        assert!(!can_invite(false, false, &declined));
        assert!(!can_invite(false, true, &declined), "« Non » loses the right");
        assert!(can_invite(false, true, &viewer(Some(Status::Maybe), false)));
        assert!(can_invite(false, false, &organizer));
        // Public: everybody sees and invites.
        assert!(can_see(true, &stranger));
        assert!(can_invite(true, false, &stranger));
    }
}
