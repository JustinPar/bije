//! « Qui est chaud ? » (spec « Détection des propositions »): a short yes after a proposal, a positive reaction on
//! it, or a vote on a poll that proposes something makes a candidate, Gemma reads it at low priority, and a suggestion
//! to make a Bijou is offered to the proposer only.
//! `GET /bijoux/suggestions`, `DELETE /bijoux/suggestions/{id}`; `POST /bijoux` uses one with `suggestion_id`.

use std::{
    collections::HashSet,
    sync::{LazyLock, Mutex},
};

use axum::{
    extract::{Path, State},
    http::StatusCode,
    Json,
};
use serde::Serialize;
use serde_json::json;
use sqlx::FromRow;
use time::{Duration, OffsetDateTime};
use uuid::Uuid;

use super::{detect, text};
use crate::{
    ai::{self, Priority},
    auth::extractor::AuthUser,
    dto::MessageDto,
    error::{AppError, AppResult},
    events::{self, EventType},
    push::fanout::{spawn_notify_users, Notice},
    state::AppState,
    tasks::spawn_detached,
};

/// A quoted proposal is answered for this long.
const QUOTED_FOR: Duration = Duration::hours(24);
/// Without a quote, the proposal is among the previous messages of this age and number.
const FOLLOW_FOR: Duration = Duration::minutes(30);
const FOLLOW_MESSAGES: i64 = 15;
/// Messages Gemma reads, up to the yes.
const CONTEXT_MESSAGES: i64 = 20;
/// A candidate Gemma could not read (tower busy) is retried each minute for this long.
const PENDING_FOR: Duration = Duration::minutes(30);
pub const DETECT_KIND: &str = "bijou_detect";

/// Ready, neither dismissed nor used, at most 48 h old, not after its start. Over `bijou_suggestions s`.
macro_rules! open_sql {
    () => {
        "s.ready_at IS NOT NULL AND s.dismissed_at IS NULL AND s.used_at IS NULL \
         AND s.created_at > now() - interval '48 hours' AND (s.starts_at IS NULL OR s.starts_at > now())"
    };
}
const OPEN: &str = open_sql!();
/// Offered to the proposer: open, and someone said yes (a poll's waits for a vote for one of its yes answers).
/// Over `bijou_suggestions s`.
pub const ACTIVE: &str = concat!(open_sql!(), " AND cardinality(s.yes_user_ids) > 0");

#[derive(Debug, Clone, Serialize, FromRow, utoipa::ToSchema)]
pub struct BijouSuggestionDto {
    pub id: Uuid,
    pub conversation_id: Uuid,
    pub source_message_id: Uuid,
    pub title: String,
    #[serde(with = "time::serde::rfc3339::option")]
    #[schema(required = true)]
    pub starts_at: Option<OffsetDateTime>,
    #[schema(required = true)]
    pub location: Option<String>,
    /// Who said yes, the proposer never among them.
    pub yes_user_ids: Vec<Uuid>,
    #[serde(with = "time::serde::rfc3339")]
    pub created_at: OffsetDateTime,
}

/// After a message is stored (`messages::post_message`): a text written by its author (not an agent) that says yes
/// is considered in a detached task.
pub fn after_message(state: &AppState, message: &MessageDto) {
    if ai_off(state) || message.kind != "text" || message.via_agent || !detect::is_short_yes(&message.body) {
        return;
    }
    let state = state.clone();
    let message = message.clone();
    spawn_detached("bijou_suggestion", async move {
        if let Err(error) = consider(&state, &message).await {
            tracing::warn!(%error, conversation = %message.conversation_id, "bijou suggestion failed");
        }
    });
}

/// After a reaction is set in an app (`messages::toggle_reaction`, never one an agent sets): a positive emoji on a
/// proposal counts as a quoted yes from its author, considered in a detached task. Removing it removes no one.
pub fn after_reaction(state: &AppState, message: &MessageDto, user_id: Uuid, emoji: &str) {
    if ai_off(state) || message.kind != "text" || !detect::is_yes_reaction(emoji) {
        return;
    }
    let state = state.clone();
    let (conversation_id, message_id) = (message.conversation_id, message.id);
    spawn_detached("bijou_suggestion", async move {
        if let Err(error) = consider_reaction(&state, conversation_id, message_id, user_id).await {
            tracing::warn!(%error, conversation = %conversation_id, "bijou suggestion failed");
        }
    });
}

/// After a vote in an app (`polls::vote`; agents never vote): a vote on a poll that may propose an outing, open and
/// not anonymous, is considered in a detached task. Taking a vote back (no answer) removes no one.
pub fn after_vote(state: &AppState, poll: &MessageDto, user_id: Uuid, option_ids: &[Uuid]) {
    let open_named = poll.poll.as_ref().is_some_and(|p| !p.0.anonymous && p.0.closed_at.is_none());
    if ai_off(state) || option_ids.is_empty() || !open_named {
        return;
    }
    let state = state.clone();
    let (conversation_id, poll_id, option_ids) = (poll.conversation_id, poll.id, option_ids.to_vec());
    spawn_detached("bijou_suggestion", async move {
        if let Err(error) = consider_vote(&state, conversation_id, poll_id, user_id, option_ids).await {
            tracing::warn!(%error, conversation = %conversation_id, "bijou suggestion failed");
        }
    });
}

fn ai_off(state: &AppState) -> bool {
    state.ai.is_off()
}

#[derive(FromRow)]
struct Target {
    id: Uuid,
    author_id: Uuid,
    body: String,
}

/// Columns and joins of a possible proposal: a live text by a human other than `$3`, still a member (a person who
/// left is never offered what they can no longer read).
const TARGET_SQL: &str = "SELECT m.id, m.author_id, m.body FROM messages m JOIN users u ON u.id = m.author_id \
     JOIN members mb ON mb.conversation_id = m.conversation_id AND mb.user_id = m.author_id \
     WHERE m.conversation_id = $1 AND m.kind = 'text' AND m.deleted_at IS NULL AND u.kind = 'human' AND m.author_id <> $3";

/// `message_id` as a possible proposal answered by `yes_author`, if written after `since`.
async fn quoted(state: &AppState, conversation_id: Uuid, message_id: Uuid, yes_author: Uuid, since: OffsetDateTime) -> AppResult<Option<Target>> {
    Ok(sqlx::query_as(&format!("{TARGET_SQL} AND m.id = $2 AND m.created_at > $4"))
        .bind(conversation_id)
        .bind(message_id)
        .bind(yes_author)
        .bind(since)
        .fetch_optional(&state.db)
        .await?)
}

/// The proposal a yes answers: the quoted message when there is a quote, else the most recent proposal among the
/// previous messages. Never one of the yes author's own.
async fn target(state: &AppState, yes: &MessageDto) -> AppResult<Option<Target>> {
    let candidates: Vec<Target> = match yes.reply_to_id {
        Some(id) => quoted(state, yes.conversation_id, id, yes.author_id, yes.created_at - QUOTED_FOR).await?.into_iter().collect(),
        None => {
            sqlx::query_as(&format!(
                "SELECT t.id, t.author_id, t.body FROM (
                     SELECT m.id, m.seq, m.author_id, m.created_at FROM messages m
                     WHERE m.conversation_id = $1 AND m.seq < $2 ORDER BY m.seq DESC LIMIT {FOLLOW_MESSAGES}
                 ) recent JOIN ({TARGET_SQL} AND m.created_at > $4) t ON t.id = recent.id
                 ORDER BY recent.seq DESC",
            ))
            .bind(yes.conversation_id)
            .bind(yes.seq)
            .bind(yes.author_id)
            .bind(yes.created_at - FOLLOW_FOR)
            .fetch_all(&state.db)
            .await?
        }
    };
    Ok(candidates.into_iter().find(|t| detect::is_proposal(&t.body)))
}

async fn is_human(state: &AppState, user_id: Uuid) -> AppResult<bool> {
    Ok(sqlx::query_scalar("SELECT kind = 'human' FROM users WHERE id = $1")
        .bind(user_id)
        .fetch_optional(&state.db)
        .await?
        .unwrap_or(false))
}

/// One yes message: its author says yes to the proposal it answers.
pub async fn consider(state: &AppState, message: &MessageDto) -> AppResult<()> {
    if ai_off(state) || message.kind != "text" || message.via_agent || !detect::is_short_yes(&message.body) {
        return Ok(());
    }
    if !is_human(state, message.author_id).await? {
        return Ok(());
    }
    let Some(target) = target(state, message).await? else { return Ok(()) };
    say_yes(state, message.conversation_id, target, message.author_id, Yes::Message(message.id)).await
}

/// One positive reaction (`after_reaction`): like a quoted yes, on a proposal of another member under 24 hours old.
async fn consider_reaction(state: &AppState, conversation_id: Uuid, message_id: Uuid, user_id: Uuid) -> AppResult<()> {
    if ai_off(state) || !is_human(state, user_id).await? {
        return Ok(());
    }
    let since = OffsetDateTime::now_utc() - QUOTED_FOR;
    let target = quoted(state, conversation_id, message_id, user_id, since).await?.filter(|t| detect::is_proposal(&t.body));
    let Some(target) = target else { return Ok(()) };
    say_yes(state, conversation_id, target, user_id, Yes::Reaction).await
}

/// One vote (`after_vote`) on a poll of another member, still a member, under 24 hours old, open, not anonymous,
/// whose question may propose something. Its `body` is the question.
async fn consider_vote(state: &AppState, conversation_id: Uuid, poll_id: Uuid, user_id: Uuid, option_ids: Vec<Uuid>) -> AppResult<()> {
    if ai_off(state) || !is_human(state, user_id).await? {
        return Ok(());
    }
    let target: Option<Target> = sqlx::query_as(
        "SELECT m.id, m.author_id, p.question AS body FROM messages m JOIN polls p ON p.message_id = m.id
         JOIN users u ON u.id = m.author_id
         JOIN members mb ON mb.conversation_id = m.conversation_id AND mb.user_id = m.author_id
         WHERE m.conversation_id = $1 AND m.id = $2 AND m.kind = 'poll' AND m.deleted_at IS NULL AND u.kind = 'human'
           AND m.author_id <> $3 AND m.created_at > $4
           AND NOT p.anonymous AND p.closed_at IS NULL AND (p.closes_at IS NULL OR p.closes_at > now())",
    )
    .bind(conversation_id)
    .bind(poll_id)
    .bind(user_id)
    .bind(OffsetDateTime::now_utc() - QUOTED_FOR)
    .fetch_optional(&state.db)
    .await?;
    let Some(target) = target.filter(|t| detect::is_proposal(&t.body)) else { return Ok(()) };
    say_yes(state, conversation_id, target, user_id, Yes::Vote(option_ids)).await
}

/// How a yes came.
enum Yes {
    /// A short yes message: the trigger of its candidate.
    Message(Uuid),
    /// A positive reaction on the proposal.
    Reaction,
    /// A vote on a poll, for these answers: a yes only if Gemma reads one of them as a yes.
    Vote(Vec<Uuid>),
}

/// `user_id` says yes to `target`: joins the suggestion of the proposal, or makes a candidate and asks Gemma.
/// The candidate of a yes message points at it; a reaction or a vote has no message, so its candidate points at the
/// proposal itself, the reactor already in `yes_user_ids` (a voter counts once Gemma knows the yes answers). The
/// unique `source_message_id` makes sure a proposal is asked about once, even for two yes at the same instant.
/// Never in the discussion of a Bijou: the outing already has its Bijou.
async fn say_yes(state: &AppState, conversation_id: Uuid, target: Target, user_id: Uuid, how: Yes) -> AppResult<()> {
    let in_bijou: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM bijoux WHERE conversation_id = $1)")
        .bind(conversation_id)
        .fetch_one(&state.db)
        .await?;
    if in_bijou || !ai::consent::allows(&state.db, state.ai.as_ref(), conversation_id).await? {
        return Ok(());
    }
    let (trigger_id, yes) = match &how {
        Yes::Message(id) => (*id, vec![]),
        Yes::Reaction => (target.id, vec![user_id]),
        Yes::Vote(_) => (target.id, vec![]),
    };
    let created: Option<Uuid> = sqlx::query_scalar(
        "INSERT INTO bijou_suggestions (id, conversation_id, proposer_id, source_message_id, trigger_message_id, title, yes_user_ids)
         VALUES ($1, $2, $3, $4, $5, '', $6) ON CONFLICT (source_message_id) DO NOTHING RETURNING id",
    )
    .bind(Uuid::new_v4())
    .bind(conversation_id)
    .bind(target.author_id)
    .bind(target.id)
    .bind(trigger_id)
    .bind(&yes)
    .fetch_optional(&state.db)
    .await?;
    match (created, how) {
        (Some(id), _) => {
            ask(state, id).await?;
        }
        (None, Yes::Vote(option_ids)) => add_vote(state, target.id, user_id, &option_ids).await?,
        (None, _) => add_yes(state, target.id, user_id).await?,
    }
    Ok(())
}

/// A later yes to a proposal that already has a suggestion: its author joins `yes_user_ids`. A candidate still
/// waiting for Gemma keeps it too (Gemma only reads up to the first yes); only a read one tells the proposer. Open,
/// not active: a suggestion whose only yes deleted their account takes the next one.
async fn add_yes(state: &AppState, source_message_id: Uuid, user_id: Uuid) -> AppResult<()> {
    let mut tx = events::begin(&state.db).await?;
    let added: Option<(Uuid, Uuid, bool)> = sqlx::query_as(&format!(
        "UPDATE bijou_suggestions s SET yes_user_ids = array_append(s.yes_user_ids, $2)
         WHERE s.source_message_id = $1 AND s.proposer_id <> $2 AND NOT ($2 = ANY(s.yes_user_ids))
           AND s.abandoned_at IS NULL AND s.dismissed_at IS NULL AND s.used_at IS NULL
           AND (s.ready_at IS NULL OR ({OPEN}))
         RETURNING proposer_id, conversation_id, ready_at IS NOT NULL",
    ))
    .bind(source_message_id)
    .bind(user_id)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((proposer, conversation_id, ready)) = added else {
        tx.rollback().await?;
        return Ok(());
    };
    if ready {
        changed(&mut tx, proposer, conversation_id).await?;
    }
    tx.commit().await?;
    if ready {
        events::poke_users(state, &[proposer]);
    }
    Ok(())
}

/// A later vote on a poll that already has a suggestion: for one of the answers Gemma read as a yes, the voter
/// joins `yes_user_ids` (never the proposer). A candidate still waiting for Gemma counts the votes when it is read.
/// The first yes of a suggestion offers it, like `ask`.
async fn add_vote(state: &AppState, poll_id: Uuid, user_id: Uuid, option_ids: &[Uuid]) -> AppResult<()> {
    let mut tx = events::begin(&state.db).await?;
    let added: Option<(Uuid, Uuid, String, i32)> = sqlx::query_as(&format!(
        "UPDATE bijou_suggestions s SET yes_user_ids = array_append(s.yes_user_ids, $2)
         WHERE s.source_message_id = $1 AND s.proposer_id <> $2 AND NOT ($2 = ANY(s.yes_user_ids))
           AND s.yes_option_ids && $3 AND {OPEN}
         RETURNING proposer_id, conversation_id, title, cardinality(yes_user_ids)",
    ))
    .bind(poll_id)
    .bind(user_id)
    .bind(option_ids)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((proposer, conversation_id, title, yes_count)) = added else {
        tx.rollback().await?;
        return Ok(());
    };
    if yes_count == 1 {
        return offer(state, tx, proposer, conversation_id, 1, &title).await;
    }
    changed(&mut tx, proposer, conversation_id).await?;
    tx.commit().await?;
    events::poke_users(state, &[proposer]);
    Ok(())
}

/// A suggestion offered for the first time: the event in `tx`, then after its commit a poke and the notice.
async fn offer(
    state: &AppState,
    mut tx: events::EventTx,
    proposer: Uuid,
    conversation_id: Uuid,
    yes_count: usize,
    title: &str,
) -> AppResult<()> {
    changed(&mut tx, proposer, conversation_id).await?;
    let conversation_name: Option<String> = sqlx::query_scalar(
        "SELECT CASE WHEN c.kind = 'direct'
                     THEN (SELECT u.display_name FROM members m JOIN users u ON u.id = m.user_id
                           WHERE m.conversation_id = c.id AND m.user_id <> $2 LIMIT 1)
                     ELSE c.title END
         FROM conversations c WHERE c.id = $1",
    )
    .bind(conversation_id)
    .bind(proposer)
    .fetch_one(&mut *tx)
    .await?;
    tx.commit().await?;
    events::poke_users(state, &[proposer]);
    let notice = Notice {
        title: conversation_name.unwrap_or_default(),
        body: text::suggestion_body(yes_count, title),
        bijou_id: None,
        bijou_event: None,
        conversation_id: Some(conversation_id),
    };
    spawn_notify_users(state.clone(), vec![proposer], notice);
    Ok(())
}

/// `bijou_suggestion.changed` to the proposer: the conversation only, never what was said.
pub async fn changed(conn: &mut events::EventTx, proposer: Uuid, conversation_id: Uuid) -> AppResult<()> {
    events::emit_private(conn, proposer, EventType::BijouSuggestionChanged, &json!({ "conversation_id": conversation_id })).await?;
    Ok(())
}

/// Candidates being asked right now: the minute retry never asks one twice at the same time.
static ASKING: LazyLock<Mutex<HashSet<Uuid>>> = LazyLock::new(Default::default);

struct Asking(Uuid);

impl Asking {
    fn take(id: Uuid) -> Option<Self> {
        ASKING.lock().unwrap().insert(id).then_some(Asking(id))
    }
}

impl Drop for Asking {
    fn drop(&mut self) {
        ASKING.lock().unwrap().remove(&self.0);
    }
}

#[derive(FromRow)]
struct Candidate {
    conversation_id: Uuid,
    proposer_id: Uuid,
    source_id: Uuid,
    source_seq: i64,
    /// `poll` for a poll's candidate, its yes are answers.
    source_kind: String,
    /// Gemma reads up to it: the yes message, or for a reaction or a vote (the trigger is the proposal) the last
    /// message.
    trigger_seq: i64,
    trigger_author: Uuid,
    yes_user_ids: Vec<Uuid>,
}

/// A poll candidate's question and answers (id, text), in their order.
struct PollAsked {
    question: String,
    options: Vec<(Uuid, String)>,
}

/// None when the poll is gone (its message deleted).
async fn poll_asked(state: &AppState, poll_id: Uuid) -> AppResult<Option<PollAsked>> {
    let question: Option<String> = sqlx::query_scalar("SELECT question FROM polls WHERE message_id = $1")
        .bind(poll_id)
        .fetch_optional(&state.db)
        .await?;
    let Some(question) = question else { return Ok(None) };
    let options = sqlx::query_as("SELECT id, text FROM poll_options WHERE message_id = $1 ORDER BY position")
        .bind(poll_id)
        .fetch_all(&state.db)
        .await?;
    Ok(Some(PollAsked { question, options }))
}

async fn abandon(state: &AppState, id: Uuid) -> AppResult<()> {
    sqlx::query("UPDATE bijou_suggestions SET abandoned_at = now() WHERE id = $1 AND ready_at IS NULL AND abandoned_at IS NULL")
        .bind(id)
        .execute(&state.db)
        .await?;
    Ok(())
}

/// Asks Gemma about a waiting candidate; true when it became a suggestion offered to the proposer. A busy tower or
/// an AI error leaves it waiting (`retry_pending`); an unreadable answer or no outing gives it up, and so does a
/// poll without a yes answer. A poll with yes answers but no vote for them yet is kept, offered at its first one
/// (`add_vote`): the poll is asked about once.
async fn ask(state: &AppState, id: Uuid) -> AppResult<bool> {
    let Some(_asking) = Asking::take(id) else { return Ok(false) };
    if ai_off(state) {
        abandon(state, id).await?;
        return Ok(false);
    }
    let Some(c) = sqlx::query_as::<_, Candidate>(
        "SELECT s.conversation_id, s.proposer_id, src.id AS source_id, src.seq AS source_seq, src.kind AS source_kind,
                trg.author_id AS trigger_author, s.yes_user_ids,
                CASE WHEN s.trigger_message_id = s.source_message_id
                     THEN (SELECT max(m.seq) FROM messages m WHERE m.conversation_id = s.conversation_id)
                     ELSE trg.seq END AS trigger_seq
         FROM bijou_suggestions s
         JOIN messages src ON src.id = s.source_message_id
         JOIN messages trg ON trg.id = s.trigger_message_id
         WHERE s.id = $1 AND s.ready_at IS NULL AND s.abandoned_at IS NULL",
    )
    .bind(id)
    .fetch_optional(&state.db)
    .await?
    else {
        return Ok(false);
    };
    let poll = if c.source_kind == "poll" {
        match poll_asked(state, c.source_id).await? {
            Some(poll) => Some(poll),
            None => {
                abandon(state, id).await?;
                return Ok(false);
            }
        }
    } else {
        None
    };
    let mut lines = ai::load_up_to(&state.db, c.conversation_id, c.trigger_seq, CONTEXT_MESSAGES).await?;
    // A quoted proposal may be older than the last messages: Gemma always reads it.
    if !lines.iter().any(|l| l.seq == c.source_seq) {
        let source = ai::load_up_to(&state.db, c.conversation_id, c.source_seq, 1).await?;
        lines.splice(0..0, source);
    }
    // A reaction is not in the messages: Gemma is told who said yes that way (or later, while it could not read).
    let also_yes: Vec<String> = if c.yes_user_ids.is_empty() {
        Vec::new()
    } else {
        sqlx::query_scalar(
            "SELECT u.display_name FROM unnest($1::uuid[]) WITH ORDINALITY AS y(id, n) JOIN users u ON u.id = y.id ORDER BY y.n",
        )
        .bind(&c.yes_user_ids)
        .fetch_all(&state.db)
        .await?
    };
    let now = OffsetDateTime::now_utc();
    let req = match &poll {
        Some(p) => {
            let texts: Vec<String> = p.options.iter().map(|(_, text)| text.clone()).collect();
            detect::build_poll_request(&lines, c.source_seq, text::to_paris(now), &p.question, &texts)
        }
        None => detect::build_request(&lines, c.source_seq, text::to_paris(now), &also_yes),
    };
    let from_seq = lines.first().map_or(c.source_seq, |l| l.seq);
    let answer = ai::complete_logged_as(
        &state.db,
        state.ai.as_ref(),
        c.proposer_id,
        None,
        c.conversation_id,
        DETECT_KIND,
        from_seq,
        c.trigger_seq,
        req,
        Priority::Background,
    )
    .await?;
    let content = match answer {
        Ok(content) => content,
        Err(error) if error.is_final() => {
            abandon(state, id).await?;
            return Ok(false);
        }
        Err(error) => {
            tracing::info!(error = error.kind(), suggestion = %id, "bijou detection postponed");
            return Ok(false);
        }
    };
    let shown: HashSet<i64> = lines.iter().map(|l| l.seq).collect();
    let parsed = match &poll {
        Some(p) => detect::parse_poll_answer(&content, p.options.len(), now),
        None => detect::parse_answer(&content, &shown, now),
    };
    let extracted = match parsed {
        Ok(e) if e.is_outing && (poll.is_none() || !e.yes_options.is_empty()) => e,
        _ => {
            abandon(state, id).await?;
            return Ok(false);
        }
    };
    let yes_option_ids: Option<Vec<Uuid>> = poll.as_ref().map(|p| extracted.yes_options.iter().map(|&i| p.options[i].0).collect());
    // A poll's yes are the voters of its yes answers, read below with the candidate locked.
    let mut yes = match poll {
        Some(_) => Vec::new(),
        None => message_yes(state, &c, &extracted.yes_seqs).await?,
    };

    let mut tx = events::begin(&state.db).await?;
    // The proposer may have left while Gemma was reading: given up, nothing said.
    let member: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM members WHERE conversation_id = $1 AND user_id = $2)")
        .bind(c.conversation_id)
        .bind(c.proposer_id)
        .fetch_one(&mut *tx)
        .await?;
    if !member {
        tx.rollback().await?;
        abandon(state, id).await?;
        return Ok(false);
    }
    if let Some(option_ids) = &yes_option_ids {
        // Every vote so far, those cast while Gemma was reading included (votes are written under the same lock,
        // `events::begin`), in their order. A vote stays when its author leaves or deletes their account: only
        // the members of the moment count.
        yes = sqlx::query_scalar(
            "SELECT v.user_id FROM poll_votes v JOIN users u ON u.id = v.user_id
             JOIN members mb ON mb.conversation_id = $3 AND mb.user_id = v.user_id
             WHERE v.option_id = ANY($1) AND u.kind = 'human' AND u.deleted_at IS NULL AND v.user_id <> $2
             GROUP BY v.user_id ORDER BY min(v.created_at), v.user_id",
        )
        .bind(option_ids)
        .bind(c.proposer_id)
        .bind(c.conversation_id)
        .fetch_all(&mut *tx)
        .await?;
    }
    // Merged in SQL with the yes added while Gemma was reading (`add_yes`).
    let ready: Option<(String, Vec<Uuid>)> = sqlx::query_as(
        "UPDATE bijou_suggestions
         SET title = $2, starts_at = $3, location = $4, ready_at = now(), yes_option_ids = $6,
             yes_user_ids = $5 || ARRAY(SELECT y FROM unnest(yes_user_ids) WITH ORDINALITY AS t(y, n) WHERE y <> ALL($5) ORDER BY n)
         WHERE id = $1 AND ready_at IS NULL AND abandoned_at IS NULL
         RETURNING title, yes_user_ids",
    )
    .bind(id)
    .bind(&extracted.title)
    .bind(extracted.starts_at)
    .bind(&extracted.location)
    .bind(&yes)
    .bind(&yes_option_ids)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((title, yes_user_ids)) = ready else {
        tx.rollback().await?;
        return Ok(false);
    };
    if yes_user_ids.is_empty() {
        // A poll with only « no » votes so far: kept, not offered yet.
        tx.commit().await?;
        return Ok(false);
    }
    offer(state, tx, c.proposer_id, c.conversation_id, yes_user_ids.len(), &title).await?;
    Ok(true)
}

/// The authors of the messages Gemma read as a yes, then the trigger's (the yes message, unless the candidate came
/// from a reaction), never the proposer, each once.
async fn message_yes(state: &AppState, c: &Candidate, yes_seqs: &[i64]) -> AppResult<Vec<Uuid>> {
    let mut yes: Vec<Uuid> = sqlx::query_scalar(
        "SELECT m.author_id FROM messages m JOIN users u ON u.id = m.author_id
         WHERE m.conversation_id = $1 AND m.seq = ANY($2) AND u.kind = 'human' AND m.author_id <> $3 ORDER BY m.seq",
    )
    .bind(c.conversation_id)
    .bind(yes_seqs)
    .bind(c.proposer_id)
    .fetch_all(&state.db)
    .await?;
    // A reaction's candidate points at the proposal: its reactor is already in `yes_user_ids`.
    if c.trigger_author != c.proposer_id {
        yes.push(c.trigger_author);
    }
    let mut seen = HashSet::new();
    yes.retain(|u| seen.insert(*u));
    Ok(yes)
}

#[derive(FromRow)]
struct Pending {
    id: Uuid,
    created_at: OffsetDateTime,
}

/// Each minute: asks again the candidates Gemma could not read, gives up those older than 30 minutes. Returns how
/// many became suggestions.
pub async fn retry_pending(state: &AppState) -> AppResult<usize> {
    let pending: Vec<Pending> =
        sqlx::query_as("SELECT id, created_at FROM bijou_suggestions WHERE ready_at IS NULL AND abandoned_at IS NULL ORDER BY created_at")
            .fetch_all(&state.db)
            .await?;
    let now = OffsetDateTime::now_utc();
    let mut ready = 0;
    for p in pending {
        let done = if p.created_at < now - PENDING_FOR { abandon(state, p.id).await.map(|_| false) } else { ask(state, p.id).await };
        match done {
            Ok(true) => ready += 1,
            Ok(false) => {}
            // one candidate failing never stops the others
            Err(error) => tracing::warn!(%error, suggestion = %p.id, "bijou suggestion retry failed"),
        }
    }
    Ok(ready)
}

#[derive(Serialize, utoipa::ToSchema)]
pub struct SuggestionList {
    pub suggestions: Vec<BijouSuggestionDto>,
}

/// `GET /bijoux/suggestions`: mine, active, in conversations I am still in, newest first.
#[utoipa::path(
    get,
    path = "/bijoux/suggestions",
    operation_id = "listBijouSuggestions",
    tag = "Bijoux",
    summary = r#"My Bijou suggestions"#,
    description = r#"« Qui est chaud ? »: when people say yes to an outing I proposed, the AI suggests making it a Bijou."#,
    responses(
        (status = 200, description = r#"My suggestions."#, body = crate::bijoux::suggestions::SuggestionList),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn list(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<SuggestionList>> {
    let suggestions = sqlx::query_as::<_, BijouSuggestionDto>(&format!(
        "SELECT s.id, s.conversation_id, s.source_message_id, s.title, s.starts_at, s.location, s.yes_user_ids, s.created_at
         FROM bijou_suggestions s
         JOIN members m ON m.conversation_id = s.conversation_id AND m.user_id = s.proposer_id
         WHERE s.proposer_id = $1 AND {ACTIVE}
         ORDER BY s.created_at DESC",
    ))
    .bind(auth.user_id)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(SuggestionList { suggestions }))
}

/// `DELETE /bijoux/suggestions/{id}`: « Plus tard » or the cross. Mine, else 404; again is a no-op.
#[utoipa::path(
    delete,
    path = "/bijoux/suggestions/{id}",
    operation_id = "dismissBijouSuggestion",
    tag = "Bijoux",
    summary = r#"Dismiss a suggestion"#,
    description = r#"Again is a no-op."#,
    params(
        ("id", description = r#"Id of the suggestion."#),
    ),
    responses(
        (status = 204, description = r#"Done."#),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 404, description = r#"`not_found`."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn dismiss(State(state): State<AppState>, auth: AuthUser, Path(id): Path<Uuid>) -> AppResult<StatusCode> {
    let mut tx = events::begin(&state.db).await?;
    let found: Option<(Uuid, bool)> = sqlx::query_as(
        "UPDATE bijou_suggestions SET dismissed_at = COALESCE(dismissed_at, now())
         WHERE id = $1 AND proposer_id = $2
         RETURNING conversation_id, dismissed_at = now()",
    )
    .bind(id)
    .bind(auth.user_id)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((conversation_id, now_dismissed)) = found else {
        tx.rollback().await?;
        return Err(AppError::not_found("suggestion not found"));
    };
    if now_dismissed {
        changed(&mut tx, auth.user_id, conversation_id).await?;
    }
    tx.commit().await?;
    if now_dismissed {
        events::poke_users(&state, &[auth.user_id]);
    }
    Ok(StatusCode::NO_CONTENT)
}

/// `POST /bijoux` with `suggestion_id`, inside its transaction: the suggestion must be mine and active (else 400);
/// it is used once. The caller pokes `user_id` after the commit.
pub async fn use_in(conn: &mut events::EventTx, id: Uuid, user_id: Uuid) -> AppResult<()> {
    let used: Option<Uuid> = sqlx::query_scalar(&format!(
        "UPDATE bijou_suggestions s SET used_at = now() WHERE s.id = $1 AND s.proposer_id = $2 AND {ACTIVE} RETURNING s.conversation_id",
    ))
    .bind(id)
    .bind(user_id)
    .fetch_optional(&mut **conn)
    .await?;
    let conversation_id = used.ok_or_else(|| AppError::bad_request("suggestion_id is not an active suggestion of yours"))?;
    changed(conn, user_id, conversation_id).await
}
