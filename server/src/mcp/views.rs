//! What the tools return: compact JSON written for a language model. Names instead of user ids, UTC
//! times, the replied message's excerpt, reactions grouped by emoji with who reacted. Message `id` and
//! `seq` stay, for the follow-up calls. Keys only appear when they say something.

use std::collections::HashMap;

use serde_json::{json, Map, Value};
use sqlx::PgPool;
use time::{format_description::well_known::Rfc3339, OffsetDateTime};
use uuid::Uuid;

use crate::{
    dto::{MessageDto, ReactionDto, MESSAGE_COLUMNS},
    error::AppResult,
    media::audio::format_duration,
};

pub const EXCERPT_CHARS: usize = 120;

/// UTC, to the second: `2026-10-14T09:12:03Z`.
pub fn timestamp(t: OffsetDateTime) -> String {
    t.to_offset(time::UtcOffset::UTC).replace_nanosecond(0).unwrap_or(t).format(&Rfc3339).unwrap_or_default()
}

/// The first `EXCERPT_CHARS` characters, on one line.
pub fn excerpt(text: &str) -> String {
    let flat: String = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if flat.chars().count() <= EXCERPT_CHARS {
        return flat;
    }
    let cut: String = flat.chars().take(EXCERPT_CHARS).collect();
    format!("{}…", cut.trim_end())
}

/// One line for a message in a list or a reply: its text, else what it is (a file by its name).
pub fn summary(m: &MessageDto) -> String {
    if m.deleted_at.is_some() {
        return "(message supprimé)".to_string();
    }
    if let Some(card) = &m.bijou {
        return excerpt(&format!("💎 {}", card.0.title));
    }
    // A poll by its question, not by the fallback body written for older apps.
    if let Some(poll) = &m.poll {
        return excerpt(&format!("📊 {}", poll.0.question));
    }
    if !m.body.is_empty() {
        return excerpt(&m.body);
    }
    match (&m.file, &m.video) {
        (Some(file), _) => format!("(fichier : {})", file.name),
        (None, Some(video)) => format!("(vidéo {})", format_duration(video.duration_ms)),
        _ => format!("({})", m.kind),
    }
}

/// Display names of the users met in a result.
#[derive(Default)]
pub struct People {
    names: HashMap<Uuid, (String, bool)>,
}

impl People {
    pub async fn load(db: &PgPool, ids: impl IntoIterator<Item = Uuid>) -> AppResult<People> {
        let mut ids: Vec<Uuid> = ids.into_iter().collect();
        ids.sort();
        ids.dedup();
        let rows: Vec<(Uuid, String, String)> = sqlx::query_as("SELECT id, display_name, kind FROM users WHERE id = ANY($1)")
            .bind(&ids)
            .fetch_all(db)
            .await?;
        Ok(People { names: rows.into_iter().map(|(id, name, kind)| (id, (name, kind == "bot"))).collect() })
    }

    pub fn name(&self, id: Uuid) -> &str {
        self.names.get(&id).map_or("?", |(name, _)| name.as_str())
    }

    pub fn is_ai(&self, id: Uuid) -> bool {
        self.names.get(&id).is_some_and(|(_, bot)| *bot)
    }
}

/// A conversation as the tools name it: a group by its title, a direct conversation by the other person
/// (the rule of the apps).
#[derive(Debug, Clone)]
pub struct ConversationName {
    pub kind: String,
    pub title: String,
}

pub async fn conversation_names(db: &PgPool, me: Uuid, ids: &[Uuid]) -> AppResult<HashMap<Uuid, ConversationName>> {
    let rows: Vec<(Uuid, String, Option<String>, Option<String>)> = sqlx::query_as(
        "SELECT c.id, c.kind, c.title,
                (SELECT u.display_name FROM members o JOIN users u ON u.id = o.user_id
                  WHERE o.conversation_id = c.id AND o.user_id <> $1 ORDER BY o.joined_at LIMIT 1)
         FROM conversations c WHERE c.id = ANY($2)",
    )
    .bind(me)
    .bind(ids)
    .fetch_all(db)
    .await?;
    Ok(rows
        .into_iter()
        .map(|(id, kind, title, other)| {
            let title = match kind.as_str() {
                "group" => title.filter(|t| !t.trim().is_empty()).unwrap_or_else(|| "Groupe".into()),
                _ => other.unwrap_or_else(|| "Conversation".into()),
            };
            (id, ConversationName { kind, title })
        })
        .collect())
}

/// Everything needed to show a page of messages: who wrote and reacted, and the messages replied to.
pub struct Thread {
    pub me: Uuid,
    pub people: People,
    replied: HashMap<Uuid, MessageDto>,
    reactions: HashMap<Uuid, Vec<ReactionDto>>,
    /// (conversation, member) → their nickname there (#261), for current members who have one.
    nicknames: HashMap<(Uuid, Uuid), String>,
}

impl Thread {
    pub async fn load(db: &PgPool, me: Uuid, messages: &[MessageDto], reactions: Vec<ReactionDto>) -> AppResult<Thread> {
        let missing: Vec<Uuid> = messages
            .iter()
            .filter_map(|m| m.reply_to_id)
            .filter(|id| !messages.iter().any(|m| m.id == *id))
            .collect();
        let mut replied: HashMap<Uuid, MessageDto> = messages.iter().map(|m| (m.id, m.clone())).collect();
        if !missing.is_empty() {
            let rows = sqlx::query_as::<_, MessageDto>(&format!("SELECT {MESSAGE_COLUMNS} FROM messages WHERE id = ANY($1)"))
                .bind(&missing)
                .fetch_all(db)
                .await?;
            replied.extend(rows.into_iter().map(|m| (m.id, m)));
        }
        let people = People::load(
            db,
            replied.values().map(|m| m.author_id).chain(reactions.iter().map(|r| r.user_id)).chain([me]),
        )
        .await?;
        let mut grouped: HashMap<Uuid, Vec<ReactionDto>> = HashMap::new();
        for r in reactions {
            grouped.entry(r.message_id).or_default().push(r);
        }
        let mut conversations: Vec<Uuid> = messages.iter().map(|m| m.conversation_id).collect();
        conversations.sort();
        conversations.dedup();
        let rows: Vec<(Uuid, Uuid, String)> = sqlx::query_as(
            "SELECT conversation_id, user_id, nickname FROM members WHERE conversation_id = ANY($1) AND nickname IS NOT NULL",
        )
        .bind(&conversations)
        .fetch_all(db)
        .await?;
        let nicknames = rows.into_iter().map(|(c, u, n)| ((c, u), n)).collect();
        Ok(Thread { me, people, replied, reactions: grouped, nicknames })
    }

    pub fn message(&self, m: &MessageDto) -> Value {
        let mut out = Map::new();
        out.insert("id".into(), json!(m.id));
        out.insert("seq".into(), json!(m.seq));
        out.insert("at".into(), json!(timestamp(m.created_at)));
        if m.kind == "system" {
            out.insert("type".into(), json!("system"));
        } else {
            out.insert("author".into(), json!(self.people.name(m.author_id)));
            if let Some(nickname) = self.nicknames.get(&(m.conversation_id, m.author_id)) {
                out.insert("author_nickname".into(), json!(nickname));
            }
            if m.author_id == self.me {
                out.insert("from_me".into(), json!(true));
            }
            if self.people.is_ai(m.author_id) {
                out.insert("author_is_ai".into(), json!(true));
            }
            if m.via_agent {
                out.insert("via_agent".into(), json!(true));
            }
            if m.kind != "text" {
                out.insert("type".into(), json!(m.kind));
            }
        }
        if m.deleted_at.is_some() {
            out.insert("deleted".into(), json!(true));
            return Value::Object(out);
        }
        if let Some(poll) = &m.poll {
            // Totals only, never who voted (the AI and agents read every poll the same way).
            let options: Vec<Value> = poll.0.options.iter().map(|o| json!({ "text": o.text, "votes": o.votes })).collect();
            out.insert("poll".into(), json!({
                "question": poll.0.question,
                "options": options,
                "multiple": poll.0.multiple,
                "anonymous": poll.0.anonymous,
                "closed": poll.0.closed_at.is_some(),
            }));
        } else if let Some(card) = &m.bijou {
            // The reader's form: the place and the counts are null for a private Bijou the agent's user cannot see.
            let c = &card.0;
            out.insert("bijou".into(), json!({
                "title": c.title,
                "starts_at": timestamp(c.starts_at),
                "location": c.location,
                "counts": c.counts.as_ref().map(|n| json!({ "going": n.going, "maybe": n.maybe, "invited": n.invited })),
                "cancelled": c.cancelled,
            }));
        } else if !m.body.is_empty() {
            out.insert("text".into(), json!(m.body));
        }
        if m.edited_at.is_some() {
            out.insert("edited".into(), json!(true));
        }
        if let Some(reply_to) = m.reply_to_id {
            let mut reply = Map::new();
            reply.insert("id".into(), json!(reply_to));
            if let Some(parent) = self.replied.get(&reply_to) {
                reply.insert("seq".into(), json!(parent.seq));
                reply.insert("author".into(), json!(self.people.name(parent.author_id)));
                reply.insert("excerpt".into(), json!(summary(parent)));
            }
            out.insert("reply_to".into(), Value::Object(reply));
        }
        if let Some(voice) = &m.voice {
            let mut v = Map::new();
            v.insert("duration".into(), json!(format_duration(voice.duration_ms)));
            match voice.status.as_str() {
                "done" => {
                    v.insert("transcript".into(), json!(voice.transcript.clone().unwrap_or_default()));
                }
                status => {
                    v.insert("transcription".into(), json!(status));
                }
            }
            out.insert("voice".into(), Value::Object(v));
        }
        if let Some(file) = &m.file {
            out.insert("file".into(), json!({ "name": file.name, "size": file.size, "mime": file.mime }));
        }
        if let Some(video) = &m.video {
            out.insert("video".into(), json!({ "duration": format_duration(video.duration_ms) }));
        }
        if let Some(link) = &m.link_preview {
            let mut l = Map::new();
            l.insert("url".into(), json!(link.url));
            if let Some(title) = &link.title {
                l.insert("title".into(), json!(title));
            }
            if let Some(site) = &link.site_name {
                l.insert("site".into(), json!(site));
            }
            out.insert("link".into(), Value::Object(l));
        }
        if let Some(reactions) = self.reactions.get(&m.id) {
            let mut by_emoji: Vec<(String, Vec<String>)> = Vec::new();
            for r in reactions {
                let name = self.people.name(r.user_id).to_string();
                match by_emoji.iter_mut().find(|(emoji, _)| *emoji == r.emoji) {
                    Some((_, names)) => names.push(name),
                    None => by_emoji.push((r.emoji.clone(), vec![name])),
                }
            }
            let list: Vec<Value> = by_emoji.into_iter().map(|(emoji, by)| json!({ "emoji": emoji, "by": by })).collect();
            out.insert("reactions".into(), Value::Array(list));
        }
        Value::Object(out)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn timestamps_are_utc_seconds() {
        let t = OffsetDateTime::from_unix_timestamp_nanos(1_760_433_123_456_789_000).unwrap();
        assert_eq!(timestamp(t), "2025-10-14T09:12:03Z");
        let paris = t.to_offset(time::UtcOffset::from_hms(2, 0, 0).unwrap());
        assert_eq!(timestamp(paris), "2025-10-14T09:12:03Z");
    }

    #[test]
    fn excerpts() {
        assert_eq!(excerpt("a\n  b"), "a b");
        let long = "mot ".repeat(100);
        let e = excerpt(&long);
        assert!(e.ends_with('…'));
        assert!(e.chars().count() <= EXCERPT_CHARS + 1);
    }
}
