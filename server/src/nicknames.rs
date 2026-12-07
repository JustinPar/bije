//! Nickname and title per group (#261, docs/superpowers/specs/2026-10-21-nickname-title-design.md): each
//! member sets their own, the real name stays shown beside the nickname everywhere (`Le Baron @Rob`).

use axum::{
    extract::{Path, State},
    http::StatusCode,
    Json,
};
use serde::Deserialize;
use serde_json::json;
use uuid::Uuid;

use crate::{
    auth::{extractor::AuthUser, routes::DELETED_NAME},
    authz,
    dto::{MemberDto, MEMBER_COLUMNS},
    error::{AppError, AppResult, ErrorCode},
    events::{self, EventType},
    state::AppState,
};

pub const MAX_NICKNAME_CHARS: usize = 32;
pub const MAX_TITLE_CHARS: usize = 30;

/// A member as named in one conversation, in text: `Le Baron @Rob`, or `Rob` without a nickname.
pub fn text(display_name: &str, nickname: Option<&str>) -> String {
    match nickname {
        Some(nickname) => format!("{nickname} @{display_name}"),
        None => display_name.to_string(),
    }
}

/// Control characters, and the invisible or direction-changing ones that could hide the `@real name` beside a
/// nickname (U+202E reverses what follows) or slip past « already taken » (`Justin` + U+200B), including the
/// soft hyphen, the combining grapheme joiner, the Mongolian vowel separator and the Hangul filler.
fn is_hidden(c: char) -> bool {
    c.is_control()
        || matches!(
            c,
            '\u{200B}'..='\u{200F}'
                | '\u{202A}'..='\u{202E}'
                | '\u{2060}'..='\u{2069}'
                | '\u{2028}'
                | '\u{2029}'
                | '\u{FEFF}'
                | '\u{00AD}'
                | '\u{034F}'
                | '\u{180E}'
                | '\u{3164}'
        )
}

/// The trimmed text, `None` when empty.
fn cleaned(value: Option<&str>) -> Option<&str> {
    value.map(str::trim).filter(|v| !v.is_empty())
}

/// What `me` may store as (nickname, title), checked against the current members (id, real name, nickname).
/// A nickname equal to one's own name is no nickname; one equal to another member's real name or nickname, or to
/// a reserved name, is refused: nobody may pass for someone else. So is one that starts with another member's
/// name followed by a non-word character (« Justin tu »): mentions resolve by the longest name, so
/// `@Justin tu viens ?` would mention its owner instead of Justin. The other way round (« Marie » beside
/// « Marie Claire ») is harmless: at `@Marie Claire` the longer real name wins.
pub fn validate(
    me: Uuid,
    nickname: Option<&str>,
    title: Option<&str>,
    members: &[(Uuid, String, Option<String>)],
) -> Result<(Option<String>, Option<String>), AppError> {
    let mut nickname = cleaned(nickname);
    if let Some(n) = nickname {
        if n.chars().count() > MAX_NICKNAME_CHARS {
            return Err(AppError::bad_request("nickname must be 1 to 32 characters"));
        }
        // '@' is the mark of the real name and of mentions.
        if n.contains('@') || n.chars().any(is_hidden) {
            return Err(AppError::bad_request("nickname contains invalid characters"));
        }
        let lower = n.to_lowercase();
        let mine = members.iter().find(|(id, _, _)| *id == me).map(|(_, name, _)| name.to_lowercase());
        if mine.as_deref() == Some(lower.as_str()) {
            nickname = None;
        } else {
            // `@<nickname>` mentions one of the others' names: equal, or that name then a non-word character.
            let others: Vec<&str> = members
                .iter()
                .filter(|(id, _, _)| *id != me)
                .flat_map(|(_, name, other)| std::iter::once(name.as_str()).chain(other.as_deref()))
                .collect();
            let taken = !crate::mentions::mentioned(&format!("@{n}"), &others).is_empty();
            if taken
                || lower == DELETED_NAME.to_lowercase()
                || crate::ai::personas::is_reserved_name(n)
                || crate::system_user::is_reserved_name(n)
                // « IA Boss »: `@IA Boss` would also call `@ia`.
                || !crate::ai::personas::mentioned_in(&format!("@{n}")).is_empty()
            {
                return Err(AppError::bad_request("nickname already taken"));
            }
        }
    }
    let title = cleaned(title);
    if let Some(t) = title {
        if t.chars().count() > MAX_TITLE_CHARS {
            return Err(AppError::bad_request("title must be 1 to 30 characters"));
        }
        if t.chars().any(is_hidden) {
            return Err(AppError::bad_request("title contains invalid characters"));
        }
    }
    Ok((nickname.map(str::to_string), title.map(str::to_string)))
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct NicknameReq {
    /// Both fields are the full state: null, absent or blank removes.
    #[serde(default)]
    pub nickname: Option<String>,
    #[serde(default)]
    pub title: Option<String>,
}

/// `PUT /conversations/{id}/nickname`: a member sets their own nickname and title in a group. `member.updated`
/// when something changed; a new nickname, or its removal, also posts a system line authored by the member.
#[utoipa::path(
    put,
    path = "/conversations/{id}/nickname",
    operation_id = "setNickname",
    tag = "Conversations",
    summary = r#"My nickname and title in a group"#,
    description = r#"Each member for themself, groups only. Both fields are the full state: absent, null or blank removes. A nickname change writes a `system` line."#,
    params(
        ("id", description = r#"Id of the conversation."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 400, description = r#"`bad_request`: a direct conversation, a length, a refused character, a nickname taken."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: not a member of the conversation (also for an unknown conversation)."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn set(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>, Json(req): Json<NicknameReq>) -> AppResult<StatusCode> {
    let m = authz::require_member(&state.db, id, auth.user_id).await?;
    if !m.is_group() {
        return Err(AppError::bad_request("direct conversations have no nicknames"));
    }
    let mut tx = events::begin(&state.db).await?;
    // One change at a time per group: two members cannot take the same nickname together.
    sqlx::query("SELECT id FROM conversations WHERE id = $1 FOR UPDATE").bind(id).execute(&mut *tx).await?;
    let rows: Vec<(Uuid, String, Option<String>, Option<String>)> = sqlx::query_as(
        "SELECT m.user_id, u.display_name, m.nickname, m.title FROM members m JOIN users u ON u.id = m.user_id
         WHERE m.conversation_id = $1",
    )
    .bind(id).fetch_all(&mut *tx).await?;
    let Some((_, my_name, old_nickname, old_title)) = rows.iter().find(|r| r.0 == auth.user_id).cloned() else {
        // Left between the check and the lock.
        return Err(AppError::new(ErrorCode::NotMember, "you are not a member of this conversation"));
    };
    let members: Vec<(Uuid, String, Option<String>)> = rows.into_iter().map(|(user, name, nickname, _)| (user, name, nickname)).collect();
    let (nickname, title) = validate(auth.user_id, req.nickname.as_deref(), req.title.as_deref(), &members)?;
    if nickname == old_nickname && title == old_title {
        return Ok(StatusCode::NO_CONTENT);
    }
    let member = sqlx::query_as::<_, MemberDto>(&format!(
        "UPDATE members SET nickname = $3, title = $4 WHERE conversation_id = $1 AND user_id = $2 RETURNING {MEMBER_COLUMNS}"
    ))
    .bind(id).bind(auth.user_id).bind(&nickname).bind(&title).fetch_one(&mut *tx).await?;
    events::emit(&mut tx, Some(id), EventType::MemberUpdated, &json!({ "conversation_id": id, "member": member })).await?;
    if nickname != old_nickname {
        let body = crate::messages::nickname_body(&my_name, nickname.as_deref());
        let line = crate::messages::insert_system_message(&mut tx, id, auth.user_id, &body).await?;
        crate::messages::advance_read_if_caught_up(&mut tx, id, auth.user_id, line.seq).await?;
    }
    tx.commit().await?;
    events::poke_conversation(&state, id).await;
    Ok(StatusCode::NO_CONTENT)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde::Deserialize;

    #[derive(Deserialize)]
    struct Cases {
        validate: Vec<ValidateCase>,
        validate_members: Vec<CaseMember>,
        mentions: Vec<MentionCase>,
        mentions_members: Vec<CaseMember>,
    }

    #[derive(Deserialize)]
    struct ValidateCase {
        name: String,
        me: String,
        nickname: Option<String>,
        title: Option<String>,
        result: Option<Stored>,
        #[serde(default)]
        error: bool,
    }

    #[derive(Deserialize)]
    struct Stored {
        nickname: Option<String>,
        title: Option<String>,
    }

    #[derive(Deserialize)]
    struct MentionCase {
        name: String,
        text: String,
        mentioned: Vec<String>,
    }

    #[derive(Deserialize)]
    struct CaseMember {
        user_id: String,
        display_name: String,
        nickname: Option<String>,
    }

    fn cases() -> Cases {
        let text = std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/cases/nicknames.json")).unwrap();
        serde_json::from_str(&text).unwrap()
    }

    /// The text ids of the cases as fixed uuids.
    fn uuid_of(name: &str) -> Uuid {
        let mut bytes = [0u8; 16];
        for (b, c) in bytes.iter_mut().zip(name.bytes()) {
            *b = c;
        }
        Uuid::from_bytes(bytes)
    }

    fn members(list: &[CaseMember]) -> Vec<(Uuid, String, Option<String>)> {
        list.iter().map(|m| (uuid_of(&m.user_id), m.display_name.clone(), m.nickname.clone())).collect()
    }

    #[test]
    fn validate_cases() {
        let c = cases();
        let members = members(&c.validate_members);
        for case in c.validate {
            let got = validate(uuid_of(&case.me), case.nickname.as_deref(), case.title.as_deref(), &members);
            if case.error {
                assert!(got.is_err(), "{}: expected an error, got {:?}", case.name, got.ok());
            } else {
                let want = case.result.unwrap_or_else(|| panic!("{}: no result", case.name));
                let got = got.unwrap_or_else(|e| panic!("{}: {e:?}", case.name));
                assert_eq!(got, (want.nickname, want.title), "{}", case.name);
            }
        }
    }

    #[test]
    fn mention_cases() {
        let c = cases();
        let members = members(&c.mentions_members);
        for case in c.mentions {
            let got = crate::mentions::mentioned_members(&case.text, &members);
            let want: Vec<Uuid> = case.mentioned.iter().map(|id| uuid_of(id)).collect();
            assert_eq!(got, want, "{}", case.name);
        }
    }

    #[test]
    fn text_puts_the_real_name_after_the_nickname() {
        assert_eq!(text("Rob", Some("Le Baron")), "Le Baron @Rob");
        assert_eq!(text("Rob", None), "Rob");
    }
}
