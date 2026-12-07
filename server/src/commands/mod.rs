//! Slash commands (#267, docs/superpowers/specs/2026-10-21-slash-commands-design.md). The apps show the list
//! (`GET /commands`) in their composer menu; a server command is sent as a plain text message and run here, an app
//! command opens a screen of the app and never reaches the server. Shared rules: `contract/cases/commands.json`.
//! Adding a command = an entry of `COMMANDS` and, for a server command, a file and an arm of `run`.
pub mod qui;
pub mod remind;
pub mod translate;
pub mod when;

use axum::Json;
use serde::Serialize;
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    error::AppResult,
    messages::{post_message, NewMessage, SendMessageReq},
    dto::MessageDto,
    state::AppState,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, utoipa::ToSchema)]
#[serde(rename_all = "lowercase")]
pub enum CommandKind {
    /// Sent as a message, run by the server.
    Server,
    /// A shortcut to a screen of the apps.
    App,
}

#[derive(Debug, PartialEq, Eq, Serialize, utoipa::ToSchema)]
pub struct Command {
    pub name: &'static str,
    pub usage: &'static str,
    pub description: &'static str,
    pub kind: CommandKind,
    /// Other names accepted like `name` (and parsed to it), never offered in the menu.
    pub aliases: &'static [&'static str],
}

/// In display order.
pub const COMMANDS: &[Command] = &[
    Command {
        name: "qui",
        usage: "[question]",
        description: "Tire quelqu'un au sort dans la conversation",
        kind: CommandKind::Server,
        aliases: &[],
    },
    // `/rappel` and `/rappelperso` are sent by the apps to `POST …/reminders` (#285). An older app sends `/rappel` as a
    // message: it runs like `/rappelatous`. `/rappelperso` is an app command so that an older app never offers it.
    Command {
        name: "rappel",
        usage: "<quand> <texte>",
        // Neutral while older apps (which send it as a message, visible) are around.
        description: "Rappel pour la conversation",
        kind: CommandKind::Server,
        aliases: &["remind"],
    },
    Command {
        name: "rappelperso",
        usage: "<quand> <texte>",
        description: "Rappel pour toi seul",
        kind: CommandKind::App,
        aliases: &[],
    },
    Command {
        name: "rappelatous",
        usage: "<quand> <texte>",
        description: "Fait revenir ce message dans la conversation, ta demande visible de tous",
        kind: CommandKind::Server,
        aliases: &[],
    },
    Command {
        name: "traduire",
        usage: "<langue> [texte]",
        description: "Traduit ton message, ou le message cité",
        kind: CommandKind::Server,
        aliases: &["translate"],
    },
    Command {
        name: "reecrire",
        usage: "<langue> <texte>",
        description: "Écrit ton message dans une autre langue, sans marque",
        kind: CommandKind::Server,
        aliases: &["réécrire", "rewrite"],
    },
    Command { name: "sondage", usage: "[question]", description: "Crée un sondage", kind: CommandKind::App, aliases: &[] },
    Command { name: "bijou", usage: "[titre]", description: "Crée un Bijou", kind: CommandKind::App, aliases: &[] },
];

/// `GET /commands`.
#[utoipa::path(
    get,
    path = "/commands",
    operation_id = "listCommands",
    tag = "Commands",
    summary = r#"Slash commands"#,
    description = r#"In menu order. A `server` command is sent as a text message; an `app` command opens a screen of the app."#,
    responses(
        (status = 200, description = r#"The list."#, body = [crate::commands::Command]),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn list(_auth: AuthUser) -> Json<&'static [Command]> {
    Json(COMMANDS)
}

/// A command only at the very start of the text: the reminders (#285) and the translations, whose language follows.
pub const START_ONLY: [&str; 5] = ["rappel", "rappelperso", "rappelatous", "traduire", "reecrire"];

/// A command written in a text.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Hit<'a> {
    pub command: &'static Command,
    /// Byte range of `/name`.
    pub start: usize,
    pub end: usize,
    /// For a command at the start, the text after it, trimmed; elsewhere, see [`without`].
    pub after: &'a str,
}

fn command_named(name: &str) -> Option<&'static Command> {
    COMMANDS
        .iter()
        .find(|c| c.name.eq_ignore_ascii_case(name) || c.aliases.iter().any(|a| a.eq_ignore_ascii_case(name)))
}

/// Every command written in `text` (#319): `/` at the start or after whitespace, a known name or alias (any case), then
/// whitespace or the end. The reminders only at the very start. `/quiz`, `/etc/hosts`, `10/11` are not commands.
pub fn hits(text: &str) -> Vec<Hit<'_>> {
    let mut found = Vec::new();
    let mut previous: Option<char> = None;
    for (i, c) in text.char_indices() {
        let at_word = previous.is_none_or(char::is_whitespace);
        previous = Some(c);
        if c != '/' || !at_word {
            continue;
        }
        let rest = &text[i + 1..];
        let len = rest.find(char::is_whitespace).unwrap_or(rest.len());
        let Some(command) = command_named(&rest[..len]) else { continue };
        if i > 0 && START_ONLY.contains(&command.name) {
            continue;
        }
        let end = i + 1 + len;
        found.push(Hit { command, start: i, end, after: text[end..].trim() });
    }
    found
}

/// `text` as posted (#319): `//` + a known name at the start or after whitespace, then whitespace or the end, loses one
/// `/`, so a command can be written as text (« tape //sondage » → « tape /sondage »). Rules: `contract/cases/commands.json`
/// (`escape`).
pub fn unescape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut previous: Option<char> = None;
    for (i, c) in text.char_indices() {
        let at_word = previous.is_none_or(char::is_whitespace);
        previous = Some(c);
        if c == '/' && at_word {
            if let Some(name) = text[i + 1..].strip_prefix('/') {
                let len = name.find(char::is_whitespace).unwrap_or(name.len());
                if command_named(&name[..len]).is_some() {
                    continue;
                }
            }
        }
        out.push(c);
    }
    out
}

/// The first command in `text` and its argument: the text without it (the command and the whitespace after it, or
/// before it at the very end), trimmed. Rules: `contract/cases/commands.json` (`parse`).
pub fn parse(text: &str) -> Option<(&'static Command, String)> {
    let hit = *hits(text).first()?;
    Some((hit.command, without(text, &hit)))
}

/// `text` without the command of `hit`.
pub fn without(text: &str, hit: &Hit) -> String {
    let before = &text[..hit.start];
    let after = &text[hit.end..];
    let after_trimmed = after.trim_start();
    if after_trimmed.is_empty() {
        before.trim().to_string()
    } else {
        format!("{before}{after_trimmed}").trim().to_string()
    }
}

/// Runs the server command a text message starts with (`send_message`, after its checks). `body` is the body as
/// sent (` /qui` is not a command); `req` keeps `client_id` and `reply_to_id`. Idempotent: a retry with the same
/// `client_id` gets the same messages back. `None`: not a server command, the caller posts the message as
/// it is; otherwise the author's message, or the message that stands for it, and whether it was created.
pub async fn run(state: &AppState, author_id: Uuid, conversation_id: Uuid, body: &str, req: &SendMessageReq) -> AppResult<Option<(MessageDto, bool)>> {
    let Some((command, arg)) = parse(body) else { return Ok(None) };
    let (message, created) = match command.name {
        "qui" => qui::run(state, author_id, conversation_id, body, req).await?,
        // `/rappel` from an app older than #285 keeps its old meaning.
        "rappel" | "rappelatous" => remind::run(state, author_id, conversation_id, &arg, req).await?,
        // Never made public by an app that does not know it.
        "traduire" => translate::run(state, author_id, conversation_id, &arg, false, req).await?,
        "reecrire" => translate::run(state, author_id, conversation_id, &arg, true, req).await?,
        "rappelperso" => return Err(crate::error::AppError::bad_request("/rappelperso: update the app")),
        // An app command sent as text (an older app, or one that cannot open it): an ordinary message.
        _ => return Ok(None),
    };
    Ok(Some((message, created)))
}

/// A retry of `message` (found by its `client_id`) whose body is `body`: redoes the command's effect when it was
/// lost after the author's message was stored. Nothing for an ordinary message. `Some`: the message changed.
pub async fn resume(state: &AppState, author_id: Uuid, message: &MessageDto, body: &str) -> AppResult<Option<MessageDto>> {
    if message.author_id != author_id || message.kind != "text" || message.deleted_at.is_some() {
        return Ok(None);
    }
    match parse(body) {
        Some((command, _)) if command.name == "qui" => qui::ensure_answer(state, author_id, message, qui::draw_count(body)).await.map(|()| None),
        Some((command, arg)) if matches!(command.name, "rappel" | "rappelatous") => match remind::remind_delay(&arg, time::OffsetDateTime::now_utc()) {
            // The answer then carries the new `remind_at`.
            Ok((delay, _)) => remind::ensure_reminder(state, author_id, message, delay).await,
            Err(()) => Ok(None),
        },
        _ => Ok(None),
    }
}

#[derive(Debug, serde::Deserialize, utoipa::ToSchema)]
pub struct BijouDraftReq {
    pub text: String,
}

#[derive(Debug, Serialize, PartialEq, Eq, utoipa::ToSchema)]
pub struct BijouDraft {
    pub title: String,
    #[serde(with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub starts_at: Option<time::OffsetDateTime>,
}

/// Without an hour, a Bijou's day starts at 20:00.
pub const BIJOU_DEFAULT_HOUR: u8 = 20;

/// The Bijou a composer's text stands for (#319): the text without `/bijou`, a moment found in it (the reminders'
/// expressions) taken out as the start. Rules: `contract/cases/commands.json` (`bijou_draft`).
pub fn draft(text: &str, now: time::OffsetDateTime) -> BijouDraft {
    let rest = match hits(text).into_iter().find(|h| h.command.name == "bijou") {
        Some(hit) => without(text, &hit),
        None => text.trim().to_string(),
    };
    let Some((range, found)) = when::find_day(&rest, now) else { return BijouDraft { title: rest, starts_at: None } };
    let starts_at = match found.delay {
        when::Delay::At(local) if !found.hour_given => {
            crate::bijoux::text::from_paris(local.replace_time(time::Time::from_hms(BIJOU_DEFAULT_HOUR, 0, 0).expect("hour")))
        }
        delay => when::due_at(delay, now),
    };
    let title = format!("{} {}", &rest[..range.start], &rest[range.end..]).split_whitespace().collect::<Vec<_>>().join(" ");
    BijouDraft { title, starts_at: Some(starts_at) }
}

/// `POST /commands/bijou-draft`.
#[utoipa::path(
    post,
    path = "/commands/bijou-draft",
    operation_id = "draftBijou",
    tag = "Commands",
    summary = r#"Prefill a Bijou"#,
    description = r#"Reads a title and a day in the text of `/bijou` (Paris time, 20:00 without an hour)."#,
    responses(
        (status = 200, description = r#"The draft."#, body = crate::commands::BijouDraft),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn bijou_draft(_auth: AuthUser, Json(req): Json<BijouDraftReq>) -> Json<BijouDraft> {
    Json(draft(&req.text, time::OffsetDateTime::now_utc()))
}

/// The author's message for a command: the given body, with the request's `client_id` and `reply_to_id`.
pub(crate) async fn post_authors(state: &AppState, author_id: Uuid, conversation_id: Uuid, body: String, req: &SendMessageReq) -> AppResult<(MessageDto, bool)> {
    post_message(state, NewMessage {
        conversation_id,
        author_id,
        kind: "text".into(),
        body: unescape(&body),
        media_id: None,
        reply_to_id: req.reply_to_id,
        client_id: Some(req.client_id.trim().to_string()),
        via_agent: false,
        poll: None,
        bijou_card: None,
        translation: None,
    })
    .await
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use serde::Deserialize;

    #[derive(Deserialize)]
    pub(crate) struct Cases {
        pub parse: Vec<ParseCase>,
        pub remind_now: String,
        pub remind_delay: Vec<serde_json::Value>,
        pub remind_ago: Vec<AgoCase>,
        pub bijou_draft: Vec<DraftCase>,
        pub escape: Vec<EscapeCase>,
    }
    #[derive(Deserialize)]
    pub(crate) struct EscapeCase {
        text: String,
        body: String,
    }
    #[derive(Deserialize)]
    pub(crate) struct DraftCase {
        text: String,
        title: String,
        starts_at: Option<String>,
    }
    #[derive(Deserialize)]
    pub(crate) struct ParseCase {
        text: String,
        command: Option<String>,
        #[serde(default)]
        arg: String,
    }
    #[derive(Deserialize)]
    pub(crate) struct AgoCase {
        pub seconds: i64,
        pub text: String,
    }

    pub(crate) fn cases() -> Cases {
        let text = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/cases/commands.json")).unwrap();
        serde_json::from_str(&text).unwrap()
    }

    #[test]
    fn shared_parse_cases() {
        for case in cases().parse {
            let got = parse(&case.text).map(|(c, arg)| (c.name.to_string(), arg));
            let want = case.command.map(|c| (c, case.arg.clone()));
            assert_eq!(got, want, "{:?}", case.text);
        }
    }

    #[test]
    fn shared_escape_cases() {
        for case in cases().escape {
            assert_eq!(unescape(&case.text), case.body, "{:?}", case.text);
        }
    }

    #[test]
    fn the_list_is_in_display_order() {
        let names: Vec<&str> = COMMANDS.iter().map(|c| c.name).collect();
        assert_eq!(names, ["qui", "rappel", "rappelperso", "rappelatous", "traduire", "reecrire", "sondage", "bijou"]);
    }

    #[test]
    fn shared_bijou_draft_cases() {
        let cases = cases();
        let now = time::OffsetDateTime::parse(&cases.remind_now, &time::format_description::well_known::Rfc3339).unwrap();
        for case in cases.bijou_draft {
            let want = case.starts_at.map(|s| {
                crate::bijoux::text::from_paris(
                    time::PrimitiveDateTime::parse(&s, time::macros::format_description!("[year]-[month]-[day]T[hour]:[minute]")).unwrap(),
                )
            });
            assert_eq!(draft(&case.text, now), BijouDraft { title: case.title, starts_at: want }, "{:?}", case.text);
        }
    }

    #[test]
    fn qui_bodies() {
        assert_eq!(qui::question_body("/qui fait la vaisselle ?"), "Qui fait la vaisselle ?");
        assert_eq!(qui::question_body("/QUI   "), "Qui ?");
        assert_eq!(qui::question_body("À /qui de payer ?"), "À qui de payer ?");
        assert_eq!(qui::question_body("/qui et /qui font la vaisselle"), "Qui et qui font la vaisselle");
        assert_eq!(qui::draw_count("/qui et /qui font la vaisselle"), 2);
        assert_eq!(qui::draw_count("salut"), 1);
        assert_eq!(qui::answer_body(&["Justin".into(), "Léa".into()]), "🎯 Justin, Léa");
    }
}
