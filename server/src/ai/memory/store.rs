//! The memory rows and the memory columns of `conversations` (spec « Stockage »).

use std::collections::HashSet;

use serde_json::json;
use sqlx::PgPool;
use time::OffsetDateTime;
use uuid::Uuid;

use super::{
    ops::{Category, Line, Op},
    prompt,
};
use crate::{
    error::AppResult,
    events::{self, EventType},
    state::AppState,
};

/// The memory columns of a conversation.
#[derive(Debug, Clone, sqlx::FromRow)]
pub struct MemoryState {
    pub kind: String,
    pub enabled: bool,
    /// Last message seq the memory has read.
    pub seq: i64,
    pub last_seq: i64,
    pub updated_at: Option<OffsetDateTime>,
    pub backfill_until: Option<i64>,
}

pub async fn state(db: &PgPool, id: Uuid) -> AppResult<Option<MemoryState>> {
    Ok(sqlx::query_as(
        "SELECT kind, ai_memory_enabled AS enabled, ai_memory_seq AS seq, last_seq, ai_memory_updated_at AS updated_at,
                ai_memory_backfill_until AS backfill_until
         FROM conversations WHERE id = $1",
    )
    .bind(id)
    .fetch_optional(db)
    .await?)
}

#[derive(sqlx::FromRow)]
struct LineRow {
    id: Uuid,
    category: String,
    subject_user_id: Option<Uuid>,
    text: String,
    source_seqs: Vec<i64>,
    needs_review: bool,
    updated_at: OffsetDateTime,
}

/// Every memory of the group, in insertion order.
pub async fn lines(db: &PgPool, id: Uuid) -> AppResult<Vec<Line>> {
    let rows: Vec<LineRow> = sqlx::query_as(
        "SELECT id, category, subject_user_id, text, source_seqs, needs_review, updated_at
         FROM ai_memories WHERE conversation_id = $1 ORDER BY created_at, id",
    )
    .bind(id)
    .fetch_all(db)
    .await?;
    Ok(rows
        .into_iter()
        .filter_map(|r| {
            Some(Line {
                id: r.id,
                category: Category::parse(&r.category)?,
                subject: r.subject_user_id,
                text: r.text,
                sources: r.source_seqs,
                needs_review: r.needs_review,
                updated_at: r.updated_at,
            })
        })
        .collect())
}

/// The human members, in the order they joined: `m1`, `m2`… in the prompts.
pub async fn human_members(db: &PgPool, id: Uuid) -> AppResult<Vec<(Uuid, String)>> {
    Ok(sqlx::query_as(
        "SELECT u.id, u.display_name FROM members m JOIN users u ON u.id = m.user_id
         WHERE m.conversation_id = $1 AND u.kind = 'human' ORDER BY m.joined_at, u.id",
    )
    .bind(id)
    .fetch_all(db)
    .await?)
}

/// The excluded messages with `after < seq <= up_to`.
pub async fn excluded(db: &PgPool, id: Uuid, after: i64, up_to: i64) -> AppResult<HashSet<i64>> {
    let seqs: Vec<i64> = sqlx::query_scalar("SELECT seq FROM ai_memory_excluded WHERE conversation_id = $1 AND seq > $2 AND seq <= $3")
        .bind(id)
        .bind(after)
        .bind(up_to)
        .fetch_all(db)
        .await?;
    Ok(seqs.into_iter().collect())
}

/// What every memory prompt needs about a group; `lines` in `prompt::ordered` order.
pub struct Snapshot {
    pub title: String,
    pub description: Option<String>,
    pub instructions: Option<String>,
    pub members: Vec<(Uuid, String)>,
    pub lines: Vec<Line>,
}

impl Snapshot {
    pub fn group(&self) -> prompt::Group<'_> {
        prompt::Group {
            title: &self.title,
            description: self.description.as_deref(),
            instructions: self.instructions.as_deref(),
            members: &self.members,
        }
    }

    pub fn member_ids(&self) -> Vec<Uuid> {
        self.members.iter().map(|(id, _)| *id).collect()
    }

    pub fn name_of(&self, id: Option<Uuid>) -> String {
        prompt::name_of(&self.members, id)
    }
}

pub async fn snapshot(db: &PgPool, id: Uuid) -> AppResult<Snapshot> {
    let (title, description, instructions): (Option<String>, Option<String>, Option<String>) =
        sqlx::query_as("SELECT title, description, ai_instructions FROM conversations WHERE id = $1").bind(id).fetch_one(db).await?;
    let members = human_members(db, id).await?;
    let lines = prompt::ordered(lines(db, id).await?, &members);
    Ok(Snapshot { title: title.unwrap_or_else(|| "groupe".into()), description, instructions, members, lines })
}

/// The memory block of a mention prompt and the number of lines it shows; None when the memory is off or has nothing
/// to show.
pub async fn mention_text(db: &PgPool, id: Uuid) -> AppResult<Option<(String, usize)>> {
    let Some(st) = state(db, id).await? else { return Ok(None) };
    if !st.enabled {
        return Ok(None);
    }
    let members = human_members(db, id).await?;
    let lines = prompt::ordered(lines(db, id).await?, &members);
    Ok(prompt::mention_block(&lines, &members))
}

/// `ai_memory.changed` for the members of the group (no push: open screens reload `GET …/ai/memory`).
pub async fn emit_changed(conn: &mut events::EventTx, id: Uuid) -> AppResult<()> {
    events::emit(conn, Some(id), EventType::AiMemoryChanged, &json!({ "conversation_id": id })).await?;
    Ok(())
}

/// The backfill read up to its bound: clears it and tells the open screens.
pub async fn finish_backfill(state: &AppState, id: Uuid) -> AppResult<()> {
    let mut tx = events::begin(&state.db).await?;
    let done = sqlx::query("UPDATE conversations SET ai_memory_backfill_until = NULL WHERE id = $1 AND ai_memory_backfill_until IS NOT NULL")
        .bind(id)
        .execute(&mut *tx)
        .await?;
    if done.rows_affected() > 0 {
        emit_changed(&mut tx, id).await?;
    }
    tx.commit().await?;
    events::poke_conversation(state, id).await;
    Ok(())
}

/// A message was deleted (`DELETE /messages/{id}`), inside its transaction: the memories it alone fed go; the others
/// lose it as a source and wait for the next update to rewrite them (`needs_review`, hidden meanwhile).
pub async fn forget_deleted_message(conn: &mut events::EventTx, conversation_id: Uuid, seq: i64) -> AppResult<()> {
    let gone = sqlx::query(
        "DELETE FROM ai_memories
         WHERE conversation_id = $1 AND $2 = ANY(source_seqs) AND cardinality(array_remove(source_seqs, $2)) = 0",
    )
    .bind(conversation_id)
    .bind(seq)
    .execute(&mut **conn)
    .await?;
    let reviewed = sqlx::query(
        "UPDATE ai_memories SET source_seqs = array_remove(source_seqs, $2), needs_review = true
         WHERE conversation_id = $1 AND $2 = ANY(source_seqs)",
    )
    .bind(conversation_id)
    .bind(seq)
    .execute(&mut **conn)
    .await?;
    if gone.rows_affected() + reviewed.rows_affected() > 0 {
        emit_changed(conn, conversation_id).await?;
    }
    Ok(())
}

/// A member left the group or deleted their account (`conversations::leave_group`): their `people` memories go.
/// Accounts are only soft-deleted, so the `ON DELETE CASCADE` on `subject_user_id` never fires: this is the erasure.
pub async fn forget_member(conn: &mut events::EventTx, conversation_id: Uuid, user_id: Uuid) -> AppResult<()> {
    let gone = sqlx::query("DELETE FROM ai_memories WHERE conversation_id = $1 AND category = 'people' AND subject_user_id = $2")
        .bind(conversation_id)
        .bind(user_id)
        .execute(&mut **conn)
        .await?;
    if gone.rows_affected() > 0 {
        emit_changed(conn, conversation_id).await?;
    }
    Ok(())
}

/// Applies checked operations in one transaction, only while the memory is on, its cursor is still `expected_seq`,
/// every line `shown` to the model is still there unchanged (text, sources, `needs_review`), every line named still
/// exists and every person named is still a member: a switch-off, a forget, a message deletion or a departure in
/// between voids the update, since the model may restate what it saw. Moves the cursor to `read_to` when given.
/// Emits `ai_memory.changed`. False when voided.
pub async fn apply(state: &AppState, id: Uuid, expected_seq: i64, read_to: Option<i64>, shown: &[Line], ops: &[Op]) -> AppResult<bool> {
    let mut tx = events::begin(&state.db).await?;
    let row: Option<(bool, i64)> = sqlx::query_as("SELECT ai_memory_enabled, ai_memory_seq FROM conversations WHERE id = $1 FOR UPDATE")
        .bind(id)
        .fetch_optional(&mut *tx)
        .await?;
    if row != Some((true, expected_seq)) {
        return Ok(false);
    }
    // The lines the model was shown, as they are now: one gone or changed (a deleted source, a forget) voids it all,
    // or the answer could bring back what was erased meanwhile (spec « Effacements automatiques », « Oublier »).
    let shown_ids: Vec<Uuid> = shown.iter().map(|l| l.id).collect();
    let now: Vec<(Uuid, String, Vec<i64>, bool)> =
        sqlx::query_as("SELECT id, text, source_seqs, needs_review FROM ai_memories WHERE conversation_id = $1 AND id = ANY($2)")
            .bind(id)
            .bind(shown_ids.as_slice())
            .fetch_all(&mut *tx)
            .await?;
    let unchanged = |l: &Line| now.iter().any(|(nid, text, sources, review)| *nid == l.id && *text == l.text && *sources == l.sources && *review == l.needs_review);
    if now.len() != shown.len() || !shown.iter().all(unchanged) {
        return Ok(false);
    }
    let named: Vec<Uuid> = ops.iter().flat_map(Op::ids).collect();
    let present: i64 = sqlx::query_scalar("SELECT count(*) FROM ai_memories WHERE conversation_id = $1 AND id = ANY($2)")
        .bind(id)
        .bind(named.as_slice())
        .fetch_one(&mut *tx)
        .await?;
    if present as usize != named.len() {
        return Ok(false);
    }
    // A message deleted, or a memory forgotten, while the model was answering must not come back as a source
    // (privacy): drop those sources, drop any add or update left with none (deletes and merges are kept), and
    // write a line that lost a source as `needs_review` (hidden until the next update rewrites it).
    // `events::begin` takes the global EVENT_LOCK_KEY advisory lock, which is what serializes this against
    // concurrent deletes and forgets (the FOR UPDATE above only guards the conversation row).
    let cited: Vec<i64> = ops.iter().flat_map(Op::cited).collect();
    let gone: HashSet<i64> = sqlx::query_scalar(
        "SELECT seq FROM messages WHERE conversation_id = $1 AND seq = ANY($2) AND deleted_at IS NOT NULL
         UNION SELECT seq FROM ai_memory_excluded WHERE conversation_id = $1 AND seq = ANY($2)",
    )
    .bind(id)
    .bind(cited.as_slice())
    .fetch_all(&mut *tx)
    .await?
    .into_iter()
    .collect();
    let ops: Vec<(Op, bool)> = ops.iter().filter_map(|op| op.without_sources(&gone)).collect();
    for (op, trimmed) in &ops {
        match op {
            Op::Add { category, subject, text, sources } => {
                if let Some(subject) = subject {
                    let member: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM members WHERE conversation_id = $1 AND user_id = $2)")
                        .bind(id)
                        .bind(subject)
                        .fetch_one(&mut *tx)
                        .await?;
                    if !member {
                        return Ok(false);
                    }
                }
                sqlx::query(
                    "INSERT INTO ai_memories (id, conversation_id, category, subject_user_id, text, source_seqs, needs_review)
                     VALUES ($1, $2, $3, $4, $5, $6, $7)",
                )
                .bind(Uuid::new_v4())
                .bind(id)
                .bind(category.as_str())
                .bind(*subject)
                .bind(text)
                .bind(sources.as_slice())
                .bind(*trimmed)
                .execute(&mut *tx)
                .await?;
            }
            Op::Update { id: line, text, sources } => {
                sqlx::query(
                    "UPDATE ai_memories SET text = $2, needs_review = $4, updated_at = now(),
                            source_seqs = ARRAY(SELECT DISTINCT s FROM unnest(source_seqs || $3::bigint[]) AS s ORDER BY s)
                     WHERE id = $1",
                )
                .bind(line)
                .bind(text)
                .bind(sources.as_slice())
                .bind(*trimmed)
                .execute(&mut *tx)
                .await?;
            }
            Op::Delete { id: line } => {
                sqlx::query("DELETE FROM ai_memories WHERE id = $1").bind(line).execute(&mut *tx).await?;
            }
            Op::Merge { ids, text } => {
                sqlx::query(
                    "UPDATE ai_memories SET text = $2, updated_at = now(),
                            needs_review = EXISTS (SELECT 1 FROM ai_memories m WHERE m.id = ANY($3) AND m.needs_review),
                            source_seqs = ARRAY(SELECT DISTINCT s FROM ai_memories m, unnest(m.source_seqs) AS s
                                                WHERE m.id = ANY($3) ORDER BY s)
                     WHERE id = $1",
                )
                .bind(ids[0])
                .bind(text)
                .bind(ids.as_slice())
                .execute(&mut *tx)
                .await?;
                sqlx::query("DELETE FROM ai_memories WHERE id = ANY($1)").bind(&ids[1..]).execute(&mut *tx).await?;
            }
        }
    }
    if let Some(read_to) = read_to {
        sqlx::query("UPDATE conversations SET ai_memory_seq = $2, ai_memory_updated_at = now() WHERE id = $1")
            .bind(id)
            .bind(read_to)
            .execute(&mut *tx)
            .await?;
    }
    emit_changed(&mut tx, id).await?;
    tx.commit().await?;
    events::poke_conversation(state, id).await;
    Ok(true)
}

/// For each line, when its newest source message was written (None when that message no longer exists).
pub async fn last_source_dates(db: &PgPool, id: Uuid, lines: &[Line]) -> AppResult<Vec<Option<OffsetDateTime>>> {
    let newest: Vec<i64> = lines.iter().map(|l| l.sources.iter().max().copied().unwrap_or(0)).collect();
    let rows: Vec<(i64, OffsetDateTime)> = sqlx::query_as("SELECT seq, created_at FROM messages WHERE conversation_id = $1 AND seq = ANY($2)")
        .bind(id)
        .bind(newest.as_slice())
        .fetch_all(db)
        .await?;
    Ok(newest.iter().map(|s| rows.iter().find(|(seq, _)| seq == s).map(|(_, at)| *at)).collect())
}

/// Deletes lines (purge fallback). Not a forget: their sources stay readable.
pub async fn delete_lines(state: &AppState, id: Uuid, ids: &[Uuid]) -> AppResult<()> {
    if ids.is_empty() {
        return Ok(());
    }
    let mut tx = events::begin(&state.db).await?;
    sqlx::query("DELETE FROM ai_memories WHERE conversation_id = $1 AND id = ANY($2)").bind(id).bind(ids).execute(&mut *tx).await?;
    emit_changed(&mut tx, id).await?;
    tx.commit().await?;
    events::poke_conversation(state, id).await;
    Ok(())
}

/// A forget (« @ia oublie… »): the lines go for good, their sources and the asking message (`trigger_seq`, which
/// names what was forgotten) join `ai_memory_excluded` so that reading those messages again does not bring them
/// back. No text of them is kept. Runs under the events lock, so it serializes with `apply`. Returns the ids really
/// deleted (a line merged away in between is not one). The asking message is excluded even when nothing goes (no
/// line matched yet, or none allowed): it states the fact to forget, and the memory must not learn it from there.
/// Nothing at all when the memory was switched off meanwhile.
pub async fn forget_lines(state: &AppState, id: Uuid, ids: &[Uuid], trigger_seq: i64) -> AppResult<Vec<Uuid>> {
    let mut tx = events::begin(&state.db).await?;
    let on: Option<bool> = sqlx::query_scalar("SELECT ai_memory_enabled FROM conversations WHERE id = $1 FOR UPDATE")
        .bind(id)
        .fetch_optional(&mut *tx)
        .await?;
    if on != Some(true) {
        return Ok(Vec::new());
    }
    let gone: Vec<(Uuid, Vec<i64>)> =
        sqlx::query_as("DELETE FROM ai_memories WHERE conversation_id = $1 AND id = ANY($2) RETURNING id, source_seqs")
            .bind(id)
            .bind(ids)
            .fetch_all(&mut *tx)
            .await?;
    let mut seqs: Vec<i64> = gone.iter().flat_map(|(_, s)| s.iter().copied()).collect();
    seqs.push(trigger_seq);
    sqlx::query("INSERT INTO ai_memory_excluded (conversation_id, seq) SELECT $1, unnest($2::bigint[]) ON CONFLICT DO NOTHING")
        .bind(id)
        .bind(&seqs)
        .execute(&mut *tx)
        .await?;
    if !gone.is_empty() {
        emit_changed(&mut tx, id).await?;
    }
    tx.commit().await?;
    events::poke_conversation(state, id).await;
    Ok(gone.into_iter().map(|(id, _)| id).collect())
}

/// Keeps one message (an AI reply that restates what was forgotten) out of every later memory update.
pub async fn exclude_message(db: &PgPool, id: Uuid, seq: i64) -> AppResult<()> {
    sqlx::query("INSERT INTO ai_memory_excluded (conversation_id, seq) VALUES ($1, $2) ON CONFLICT DO NOTHING")
        .bind(id)
        .bind(seq)
        .execute(db)
        .await?;
    Ok(())
}

/// Switches the memory (`PATCH /conversations/{id}`), inside the caller's `events::begin` transaction. On: the cursor
/// starts at the last message, or up to `BACKFILL_MAX_MESSAGES` back with `backfill` (nothing to read: no backfill).
/// Off: every memory, exclusion and cursor goes. Posts the system line and emits `ai_memory.changed`. False when it
/// already was so.
pub async fn set_enabled(conn: &mut events::EventTx, id: Uuid, admin: Uuid, on: bool, backfill: bool) -> AppResult<bool> {
    let (was, last_seq): (bool, i64) = sqlx::query_as("SELECT ai_memory_enabled, last_seq FROM conversations WHERE id = $1 FOR UPDATE")
        .bind(id)
        .fetch_one(&mut **conn)
        .await?;
    if was == on {
        return Ok(false);
    }
    if on {
        let until = (backfill && last_seq > 0).then_some(last_seq);
        let start = until.map_or(last_seq, super::backfill_start);
        sqlx::query(
            "UPDATE conversations SET ai_memory_enabled = true, ai_memory_seq = $2, ai_memory_updated_at = now(),
                    ai_memory_backfill_until = $3
             WHERE id = $1",
        )
        .bind(id)
        .bind(start)
        .bind(until)
        .execute(&mut **conn)
        .await?;
    } else {
        sqlx::query("DELETE FROM ai_memories WHERE conversation_id = $1").bind(id).execute(&mut **conn).await?;
        sqlx::query("DELETE FROM ai_memory_excluded WHERE conversation_id = $1").bind(id).execute(&mut **conn).await?;
        sqlx::query(
            "UPDATE conversations SET ai_memory_enabled = false, ai_memory_seq = 0, ai_memory_updated_at = NULL,
                    ai_memory_backfill_until = NULL
             WHERE id = $1",
        )
        .bind(id)
        .execute(&mut **conn)
        .await?;
    }
    let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(admin).fetch_one(&mut **conn).await?;
    let line = crate::messages::insert_system_message(conn, id, admin, &crate::messages::memory_switch_body(&name, on)).await?;
    crate::messages::advance_read_if_caught_up(conn, id, admin, line.seq).await?;
    emit_changed(conn, id).await?;
    Ok(true)
}
