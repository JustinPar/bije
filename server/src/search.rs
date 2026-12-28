//! Message search (#31, spec `docs/superpowers/specs/2026-11-05-message-search-design.md`): `GET /search/messages`
//! for the apps (one conversation, or all of them), and the agents' `search_messages` (MCP). One rule for both:
//! every word of the query, case and accents ignored (`bije_fold`, migration 0037), in the text or caption, the
//! transcript of a voice message or the name of a file; deleted and `system` messages left out; newest first.

use std::{
    collections::{HashMap, VecDeque},
    sync::{LazyLock, Mutex},
    time::{Duration, Instant},
};

use axum::{
    extract::{Query, State},
    Json,
};
use serde::{Deserialize, Serialize};
use time::OffsetDateTime;
use uuid::Uuid;

use crate::{
    auth::extractor::AuthUser,
    authz,
    dto::{MessageDto, MESSAGE_COLUMNS},
    error::{AppError, AppResult, ErrorCode},
    state::AppState,
};

/// Characters of the query, once trimmed.
pub const QUERY_MIN_CHARS: usize = 2;
pub const QUERY_MAX_CHARS: usize = 100;
/// Words kept from the query; the others are ignored.
pub const MAX_TERMS: usize = 10;
pub const DEFAULT_LIMIT: i64 = 30;
pub const MAX_LIMIT: i64 = 50;
/// Searches per user and per minute (the apps search as one types, after a pause).
pub const SEARCHES_PER_USER_PER_MINUTE: usize = 60;
const WINDOW: Duration = Duration::from_secs(60);

/// The words of a query: every one must be found, anywhere in the message, in any order.
#[derive(Debug, Clone, PartialEq)]
pub struct Terms(Vec<String>);

impl Terms {
    /// Splits on whitespace, drops repeats, keeps the first `MAX_TERMS`. Err: the trimmed query is shorter than
    /// `QUERY_MIN_CHARS` or longer than `QUERY_MAX_CHARS` characters.
    pub fn parse(query: &str) -> Result<Terms, String> {
        let query = query.trim();
        let n = query.chars().count();
        if !(QUERY_MIN_CHARS..=QUERY_MAX_CHARS).contains(&n) {
            return Err(format!("the query must be {QUERY_MIN_CHARS} to {QUERY_MAX_CHARS} characters"));
        }
        let mut terms: Vec<String> = Vec::new();
        for word in query.split_whitespace() {
            if terms.len() == MAX_TERMS {
                break;
            }
            if !terms.iter().any(|t| t == word) {
                terms.push(word.to_string());
            }
        }
        Ok(Terms(terms))
    }

    /// `LIKE` patterns, before folding: `%word%`, with `\`, `%` and `_` taken literally.
    fn patterns(&self) -> Vec<String> {
        self.0.iter().map(|t| like_pattern(t)).collect()
    }
}

/// Why a query has no word left once folded (only combining accents, « ́́ »).
pub const NO_WORD_LEFT: &str = "the query holds no letter once accents are left out";

/// The folded `LIKE` patterns of a query's words, the words that fold to nothing left out: their `%%` would find
/// every message.
#[derive(Debug, Clone, PartialEq)]
pub struct Patterns(Vec<String>);

impl Patterns {
    /// Folded by the database, like the messages: one rule, whatever the caller. None: no word left.
    pub async fn fold(db: &sqlx::PgPool, terms: &Terms) -> AppResult<Option<Patterns>> {
        let folded: Vec<String> = sqlx::query_scalar("SELECT bije_fold(p) FROM unnest($1::text[]) p")
            .bind(terms.patterns())
            .fetch_all(db)
            .await?;
        let kept: Vec<String> = folded.into_iter().filter(|p| p != "%%").collect();
        Ok(if kept.is_empty() { None } else { Some(Patterns(kept)) })
    }
}

/// `%text%`, the `LIKE` wildcards in `text` escaped (`\` is `LIKE`'s default escape).
pub fn like_pattern(text: &str) -> String {
    let mut out = String::from("%");
    for c in text.chars() {
        if matches!(c, '\\' | '%' | '_') {
            out.push('\\');
        }
        out.push(c);
    }
    out.push('%');
    out
}

/// Who searches: an app sees all the user's conversations, an agent only those it may see (#224), the outside AI
/// service (its id) only the groups that allowed it (`ai::consent`).
#[derive(Clone, Copy, PartialEq)]
pub enum Reader<'a> {
    App,
    Agent,
    OutsideAi(&'a str),
}

/// A conversation agents may see (`c` = `conversations`): neither the group's flag nor either member's refusal
/// in a direct conversation (#224). Every MCP tool goes through this or `require_agent_member`.
pub const AGENT_VISIBLE: &str =
    "NOT c.agents_blocked AND NOT EXISTS (SELECT 1 FROM members x WHERE x.conversation_id = c.id AND x.agents_blocked)";

/// Where a page starts: strictly older than this message, by `created_at`, then `seq` (messages written in one
/// transaction share a `created_at`), then `id` (a total order across conversations).
#[derive(Clone, Copy)]
pub struct Cursor {
    created_at: OffsetDateTime,
    seq: i64,
    id: Uuid,
}

impl Cursor {
    /// The cursor after `message_id`, a message of one of `user_id`'s conversations (another one would tell
    /// where a stranger's message sits in time). Err: no such message.
    pub async fn after(db: &sqlx::PgPool, user_id: Uuid, message_id: Uuid) -> AppResult<Cursor> {
        let row: Option<(OffsetDateTime, i64, Uuid)> = sqlx::query_as(
            "SELECT m.created_at, m.seq, m.id FROM messages m
             JOIN members mb ON mb.conversation_id = m.conversation_id AND mb.user_id = $2
             WHERE m.id = $1",
        )
        .bind(message_id)
        .bind(user_id)
        .fetch_optional(db)
        .await?;
        row.map(|(created_at, seq, id)| Cursor { created_at, seq, id })
            .ok_or_else(|| AppError::bad_request("before must be the id of a message of your conversations"))
    }
}

/// Which of the user's conversations a search looks in.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Scope {
    /// All of them.
    All,
    /// This one only.
    Conversation(Uuid),
    /// This one and the discussions of the Bijoux created from it, those the user is a member of (direct
    /// children only: a Bijou created from a Bijou's discussion belongs to that discussion).
    ConversationAndBijoux(Uuid),
}

impl Scope {
    /// `All` without a conversation.
    pub fn of(conversation: Option<Uuid>) -> Scope {
        conversation.map_or(Scope::All, Scope::Conversation)
    }

    fn conversation(self) -> Option<Uuid> {
        match self {
            Scope::All => None,
            Scope::Conversation(id) | Scope::ConversationAndBijoux(id) => Some(id),
        }
    }
}

/// The `limit` newest messages matching `patterns` in the user's conversations within `scope`, older than
/// `cursor` when set. Membership of the scope's conversation is the caller's to check; a Bijou's discussion is
/// searched only when the user is a member of it, like any conversation.
pub async fn find(
    db: &sqlx::PgPool,
    user_id: Uuid,
    reader: Reader<'_>,
    scope: Scope,
    patterns: &Patterns,
    cursor: Option<Cursor>,
    limit: i64,
) -> AppResult<Vec<MessageDto>> {
    let (visible, service) = match reader {
        Reader::App => ("true", None),
        Reader::Agent => (AGENT_VISIBLE, None),
        Reader::OutsideAi(service) => ("true", Some(service)),
    };
    let allowed = crate::ai::consent::allowed_sql!("9");
    // The stored `search_text` first, for every message; the transcript or the file name only for the few
    // messages that have one (`AND` and `OR` are evaluated in order).
    Ok(sqlx::query_as::<_, MessageDto>(&format!(
        "SELECT {MESSAGE_COLUMNS} FROM messages m
         WHERE m.conversation_id IN (SELECT c.id FROM members mb JOIN conversations c ON c.id = mb.conversation_id
                                     WHERE mb.user_id = $1 AND {visible} AND {allowed}
                                       AND ($2::uuid IS NULL OR c.id = $2
                                            OR ($8 AND c.id IN (SELECT b.conversation_id FROM bijoux b
                                                                WHERE b.origin_conversation_id = $2))))
           AND m.deleted_at IS NULL AND m.kind <> 'system'
           AND ($4::timestamptz IS NULL OR (m.created_at, m.seq, m.id) < ($4, $5, $6))
           AND (m.search_text LIKE ALL($3)
                OR (m.kind = 'voice' AND EXISTS (SELECT 1 FROM voice_transcripts vt WHERE vt.message_id = m.id
                                                 AND vt.status = 'done' AND bije_fold(vt.transcript) LIKE ALL($3)))
                OR (m.kind = 'file' AND EXISTS (SELECT 1 FROM media md WHERE md.id = m.media_id
                                                AND bije_fold(concat_ws(' ', m.body, md.file_name)) LIKE ALL($3))))
         ORDER BY m.created_at DESC, m.seq DESC, m.id DESC
         LIMIT $7"
    ))
    .bind(user_id)
    .bind(scope.conversation())
    .bind(&patterns.0)
    .bind(cursor.map(|c| c.created_at))
    .bind(cursor.map(|c| c.seq))
    .bind(cursor.map(|c| c.id))
    .bind(limit)
    .bind(matches!(scope, Scope::ConversationAndBijoux(_)))
    .bind(service)
    .fetch_all(db)
    .await?)
}

/// Whether `text` holds every word of `query` by the search's rule (shared cases, `contract/cases/message_search.json`).
/// Err: a query the route refuses (too short or too long, no word left once folded).
pub async fn matches(db: &sqlx::PgPool, text: &str, query: &str) -> AppResult<bool> {
    let terms = Terms::parse(query).map_err(AppError::bad_request)?;
    let patterns = Patterns::fold(db, &terms).await?.ok_or_else(|| AppError::bad_request(NO_WORD_LEFT))?;
    Ok(sqlx::query_scalar("SELECT bije_fold($1::text) LIKE ALL($2::text[])").bind(text).bind(&patterns.0).fetch_one(db).await?)
}

#[derive(Deserialize, utoipa::IntoParams)]
#[into_params(parameter_in = Query)]
pub struct SearchQuery {
    /// 2 to 100 characters; the first 10 words count.
    #[serde(default)]
    pub q: String,
    /// Only this conversation (the user must be a member). Absent: all of the user's conversations.
    #[serde(default)]
    pub conversation_id: Option<Uuid>,
    /// With `conversation_id`: also the discussions of the Bijoux created from it that the user is a member of.
    /// Their messages keep their own `conversation_id`. Ignored without `conversation_id`.
    #[serde(default)]
    pub include_bijoux: bool,
    /// The id of the last message of the previous page (its `next_before`). Absent: from the newest.
    #[serde(default)]
    pub before: Option<Uuid>,
    /// 1 to 50, 30 by default.
    #[serde(default)]
    #[param(minimum = 1, maximum = 50)]
    pub limit: Option<i64>,
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct SearchPage {
    /// Newest first, from the whole history (also before the user joined, like the history).
    pub messages: Vec<MessageDto>,
    /// The `before` of the next page; null: nothing older.
    #[schema(required = true)]
    pub next_before: Option<Uuid>,
}

type Recent = Mutex<HashMap<Uuid, VecDeque<Instant>>>;

/// Recent searches per user, in memory (a restart forgets them).
static RECENT: LazyLock<Recent> = LazyLock::new(Default::default);

/// Counts a search for `user`; false past `SEARCHES_PER_USER_PER_MINUTE` in the last minute.
fn allow(recent: &Recent, user: Uuid, now: Instant) -> bool {
    let mut recent = recent.lock().unwrap_or_else(|e| e.into_inner());
    if recent.len() > 1000 {
        recent.retain(|_, times| times.back().is_some_and(|t| now.duration_since(*t) < WINDOW));
    }
    let times = recent.entry(user).or_default();
    while times.front().is_some_and(|t| now.duration_since(*t) >= WINDOW) {
        times.pop_front();
    }
    if times.len() >= SEARCHES_PER_USER_PER_MINUTE {
        return false;
    }
    times.push_back(now);
    true
}

/// `GET /search/messages?q=<text>&conversation_id=<uuid>&include_bijoux=true&before=<message id>&limit=<n>`.
#[utoipa::path(
    get,
    path = "/search/messages",
    operation_id = "searchMessages",
    tag = "Search",
    summary = r#"Search the messages"#,
    description = r#"The whole history of my conversations. A message is found when it holds **every** word, in any order, case and accents ignored. Also searches voice transcripts, file names and polls. 60 searches a minute."#,
    params(SearchQuery),
    responses(
        (status = 200, description = r#"A page."#, body = crate::search::SearchPage),
        (status = 400, description = r#"`bad_request`: `q` too short or too long, unknown `before`, `limit` out of range."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`not_member`: `conversation_id`."#, body = crate::error::ErrorBody),
        (status = 429, description = r#"`rate_limited`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn search(State(state): State<AppState>, auth: AuthUser, Query(params): Query<SearchQuery>) -> AppResult<Json<SearchPage>> {
    let terms = Terms::parse(&params.q).map_err(AppError::bad_request)?;
    let limit = params.limit.unwrap_or(DEFAULT_LIMIT);
    if !(1..=MAX_LIMIT).contains(&limit) {
        return Err(AppError::bad_request(format!("limit must be 1 to {MAX_LIMIT}")));
    }
    if let Some(id) = params.conversation_id {
        authz::require_member(&state.db, id, auth.user_id).await?;
    }
    let cursor = match params.before {
        Some(id) => Some(Cursor::after(&state.db, auth.user_id, id).await?),
        None => None,
    };
    let patterns = Patterns::fold(&state.db, &terms).await?.ok_or_else(|| AppError::bad_request(NO_WORD_LEFT))?;
    if !allow(&RECENT, auth.user_id, Instant::now()) {
        return Err(AppError::new(ErrorCode::RateLimited, "too many searches, retry later"));
    }
    let scope = match params.conversation_id {
        Some(id) if params.include_bijoux => Scope::ConversationAndBijoux(id),
        other => Scope::of(other),
    };
    let mut messages = find(&state.db, auth.user_id, Reader::App, scope, &patterns, cursor, limit).await?;
    crate::polls::attach_my_votes(&state.db, auth.user_id, &mut messages).await?;
    crate::bijoux::cards::attach_for_reader(&state.db, auth.user_id, &mut messages).await?;
    let next_before = if messages.len() as i64 == limit { messages.last().map(|m| m.id) } else { None };
    Ok(Json(SearchPage { messages, next_before }))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn terms_are_the_words_of_the_query() {
        assert_eq!(Terms::parse("  gare   de  Lyon ").unwrap().0, ["gare", "de", "Lyon"]);
        assert_eq!(Terms::parse("chat chat Chat").unwrap().0, ["chat", "Chat"], "repeats once, case kept for the fold");
        let many = (0..15).map(|n| format!("w{n}")).collect::<Vec<_>>().join(" ");
        assert_eq!(Terms::parse(&many).unwrap().0.len(), MAX_TERMS);
    }

    #[test]
    fn a_query_is_2_to_100_characters() {
        assert!(Terms::parse(" x ").is_err());
        assert!(Terms::parse("   ").is_err());
        assert!(Terms::parse("été").is_ok());
        assert!(Terms::parse("ab").is_ok());
        assert!(Terms::parse(&"é".repeat(100)).is_ok(), "characters, not bytes");
        assert!(Terms::parse(&"a".repeat(101)).is_err());
    }

    #[test]
    fn like_patterns_escape_wildcards() {
        assert_eq!(like_pattern("50%_off"), r"%50\%\_off%");
        assert_eq!(like_pattern(r"a\b"), r"%a\\b%");
        assert_eq!(like_pattern("café"), "%café%");
    }

    #[test]
    fn sixty_searches_a_minute() {
        let recent = Recent::default();
        let (lea, tom, t0) = (Uuid::new_v4(), Uuid::new_v4(), Instant::now());
        for _ in 0..SEARCHES_PER_USER_PER_MINUTE {
            assert!(allow(&recent, lea, t0));
        }
        assert!(!allow(&recent, lea, t0 + Duration::from_secs(59)));
        assert!(allow(&recent, tom, t0), "per user");
        assert!(allow(&recent, lea, t0 + WINDOW), "the oldest left the window");
    }
}
