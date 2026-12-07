//! Release notes in a group: when a new version starts, bije_app (`system_user`) posts the newest section of
//! `docs/notes-de-version.md` (built into the binary) in the group chosen with `server release-group <name>`.
//! Once per version: the message's `client_id` names the version, so a restart finds it and posts nothing.
use sqlx::PgPool;

use crate::{
    dto::BOT_USER_ID,
    error::AppResult,
    group_setting,
    messages::{post_message, NewMessage, MAX_BODY_CHARS},
    state::AppState,
    system_user::SYSTEM_USER_ID,
};

/// The notes, as they were when this binary was built.
pub const NOTES: &str = include_str!("../../docs/notes-de-version.md");

const SETTING: &str = "release_notes_group";

/// The heading of what is merged but not released yet: never announced.
const UNRELEASED: &str = "Prochaine version";

/// `client_id` prefix of the announcements, followed by the version's heading.
const CLIENT_ID_PREFIX: &str = "release-notes-";

/// One version of the notes: its heading (« 2026-10-17 ») and its lines.
#[derive(Debug, PartialEq, Eq)]
pub struct Release {
    pub version: String,
    pub notes: String,
}

/// The first `## ` section of the notes, without the blank lines around it (as `deploy/release-notes.sh`).
pub fn newest(markdown: &str) -> Option<Release> {
    let mut lines = markdown.lines().skip_while(|l| !l.starts_with("## "));
    let version = lines.next()?.trim_start_matches("## ").trim().to_string();
    let body: Vec<&str> = lines.take_while(|l| !l.starts_with("## ")).collect();
    let notes = body.join("\n").trim_matches('\n').trim_end().to_string();
    (!version.is_empty()).then_some(Release { version, notes })
}

/// « 2026-10-17 » becomes « 17 octobre 2026 »; any other heading stays as written.
fn version_label(version: &str) -> String {
    const MONTHS: [&str; 12] =
        ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"];
    let parts: Vec<&str> = version.split('-').collect();
    if let [y, m, d] = parts.as_slice() {
        if let (Ok(y), Ok(m), Ok(d)) = (y.parse::<u32>(), m.parse::<usize>(), d.parse::<u32>()) {
            if (1..=12).contains(&m) && (1..=31).contains(&d) && y > 2000 {
                return format!("{d} {} {y}", MONTHS[m - 1]);
            }
        }
    }
    version.to_string()
}

/// The message: a title, then the notes, cut at a whole line to fit a message.
pub fn body(release: &Release) -> String {
    let mut body = format!("🆕 Nouvelle version de Bije ({})\n", version_label(&release.version));
    for line in release.notes.lines() {
        if body.chars().count() + 1 + line.chars().count() > MAX_BODY_CHARS {
            break;
        }
        body.push('\n');
        body.push_str(line);
    }
    body
}

/// Posts the newest notes in the chosen group, unless they were posted already, nothing is chosen, or the
/// newest section is not released. Returns whether a message was posted.
pub async fn announce(state: &AppState) -> AppResult<bool> {
    announce_notes(state, NOTES).await
}

/// `announce` with the given notes (tests).
pub async fn announce_notes(state: &AppState, notes: &str) -> AppResult<bool> {
    let Some(conversation_id) = release_group(&state.db).await? else { return Ok(false) };
    let Some(release) = newest(notes).filter(|r| r.version != UNRELEASED && !r.notes.is_empty()) else {
        return Ok(false);
    };
    let client_id = format!("{CLIENT_ID_PREFIX}{}", release.version);
    // @ia announced the versions before bije_app (#213); a member's message cannot stand in for it.
    let posted: bool =
        sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM messages WHERE author_id = ANY($1) AND client_id = $2)")
            .bind([BOT_USER_ID, SYSTEM_USER_ID])
            .bind(&client_id)
            .fetch_one(&state.db)
            .await?;
    if posted {
        return Ok(false);
    }
    let (_, created) = post_message(state, NewMessage {
        conversation_id,
        author_id: SYSTEM_USER_ID,
        kind: "text".into(),
        body: body(&release),
        media_id: None,
        reply_to_id: None,
        client_id: Some(client_id),
        via_agent: false,
        poll: None,
        bijou_card: None,
        translation: None,
    })
    .await?;
    Ok(created)
}

/// The group the notes go to, `None` until one is chosen (or once it is gone).
pub async fn release_group(db: &PgPool) -> AppResult<Option<uuid::Uuid>> {
    group_setting::group(db, SETTING).await
}

/// `server release-group [<group name or id> | off]`: shows, chooses or removes the notes' group.
pub async fn release_group_command(db: &PgPool, arg: Option<&str>) -> anyhow::Result<String> {
    group_setting::command(db, SETTING, "Annonce des versions", "release-group", arg).await
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE: &str = "# Notes de version\n\nRègles : `## Prochaine version` en haut.\n\n## 2026-10-17\n\n- Une ligne.\n  Sa suite.\n\n- Une autre.\n\n\n## 2026-10-16\n\n- Ancienne.\n";

    #[test]
    fn the_newest_section_only() {
        assert_eq!(
            newest(SAMPLE),
            Some(Release { version: "2026-10-17".into(), notes: "- Une ligne.\n  Sa suite.\n\n- Une autre.".into() })
        );
        assert_eq!(newest("# Notes de version\n\nRien.\n"), None);
    }

    #[test]
    fn the_message_names_the_version_in_french() {
        let release = newest(SAMPLE).unwrap();
        assert_eq!(body(&release), "🆕 Nouvelle version de Bije (17 octobre 2026)\n\n- Une ligne.\n  Sa suite.\n\n- Une autre.");
        assert_eq!(version_label("Prochaine version"), "Prochaine version");
        assert_eq!(version_label("2026-13-01"), "2026-13-01");
    }

    #[test]
    fn a_long_section_is_cut_at_a_whole_line() {
        let notes = (0..200).map(|i| format!("- Ligne numéro {i} des notes de version.")).collect::<Vec<_>>().join("\n");
        let body = body(&Release { version: "2026-10-17".into(), notes });
        assert!(body.chars().count() <= MAX_BODY_CHARS);
        assert!(body.ends_with("des notes de version."));
    }

    #[test]
    fn the_repository_notes_have_a_first_section() {
        assert!(newest(NOTES).is_some_and(|r| !r.notes.is_empty()));
    }
}
