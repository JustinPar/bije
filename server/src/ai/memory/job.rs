//! One memory update (spec « Une mise à jour »): the next block after the cursor, the model's operations checked and
//! applied in one transaction. One update at a time per group.

use std::{
    collections::{HashMap, HashSet},
    sync::{LazyLock, Mutex},
    time::{Duration, Instant},
};

use uuid::Uuid;

use super::{ops, prompt, store};
use crate::{
    ai::{complete_logged_as, consent, load_range, AiError, Priority},
    dto::BOT_USER_ID,
    error::AppResult,
    state::AppState,
};

/// After a failure, triggers leave the group alone this long (the 10-minute tick tries again anyway).
pub const RETRY_AFTER: Duration = Duration::from_secs(120);
/// A rejected block is halved at most this many times in a row.
const MAX_HALVINGS: u32 = 3;
/// A block still rejected at the smallest size this many times is skipped: the cursor moves past it.
const FLOOR_ATTEMPTS: u32 = 3;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Outcome {
    /// The cursor moved to `read_to`.
    Updated { read_to: i64 },
    NothingNew,
    /// The tower was taken: nothing done; the next trigger tries again.
    Busy,
    /// AI error, rejected answer, or the memory changed meanwhile: nothing applied, the cursor stays.
    Failed,
    /// The memory is off, the group has not allowed the outside AI service, or the conversation is gone.
    Off,
}

static RUNNING: LazyLock<Mutex<HashSet<Uuid>>> = LazyLock::new(Default::default);

/// Held while a group's memory is updated; dropping it frees the group.
pub struct Running(Uuid);

impl Drop for Running {
    fn drop(&mut self) {
        RUNNING.lock().unwrap().remove(&self.0);
    }
}

/// Takes the group; None when an update already runs (that trigger is dropped: the cursor catches up later).
pub fn try_start(id: Uuid) -> Option<Running> {
    // Never build a `Running` for nothing: dropping it would free a group another update holds.
    if RUNNING.lock().unwrap().insert(id) {
        Some(Running(id))
    } else {
        None
    }
}

#[derive(Debug, Clone, Copy)]
struct Failures {
    rejected: u32,
    /// Rejections since the block reached its smallest size.
    at_floor: u32,
    at: Instant,
}

/// Recent failures per group, in memory (a restart forgets them).
static FAILURES: LazyLock<Mutex<HashMap<Uuid, Failures>>> = LazyLock::new(Default::default);

fn record_failure(id: Uuid, rejected: bool) {
    let mut failures = FAILURES.lock().unwrap();
    let entry = failures.entry(id).or_insert(Failures { rejected: 0, at_floor: 0, at: Instant::now() });
    entry.at = Instant::now();
    if rejected {
        if entry.rejected >= MAX_HALVINGS {
            entry.at_floor += 1;
        } else {
            entry.rejected += 1;
        }
    }
}

fn clear_failures(id: Uuid) {
    FAILURES.lock().unwrap().remove(&id);
}

fn halvings(id: Uuid) -> u32 {
    FAILURES.lock().unwrap().get(&id).map_or(0, |f| f.rejected)
}

fn floor_exhausted(id: Uuid) -> bool {
    FAILURES.lock().unwrap().get(&id).is_some_and(|f| f.at_floor >= FLOOR_ATTEMPTS)
}

/// False for `RETRY_AFTER` after a failed update of the group.
pub fn retry_allowed(id: Uuid, now: Instant) -> bool {
    FAILURES.lock().unwrap().get(&id).is_none_or(|f| now.duration_since(f.at) >= RETRY_AFTER)
}

/// Reads the next block after `ai_memory_seq` (up to `until` during a backfill), asks the model for operations at low
/// priority, checks them and applies them. The caller holds `try_start(id)`.
pub async fn update_once(state: &AppState, id: Uuid, until: Option<i64>) -> AppResult<Outcome> {
    let Some(st) = store::state(&state.db, id).await? else { return Ok(Outcome::Off) };
    if !st.enabled || st.kind != "group" {
        return Ok(Outcome::Off);
    }
    // An outside service the group has not allowed: nothing is read until it is.
    if !consent::allows(&state.db, state.ai.as_ref(), id).await? {
        return Ok(Outcome::Off);
    }
    let upper = until.map_or(st.last_seq, |u| u.min(st.last_seq));
    if upper <= st.seq {
        return Ok(Outcome::NothingNew);
    }
    let snap = store::snapshot(&state.db, id).await?;
    let group = snap.group();
    let budget = (prompt::message_budget(state.config.ai_num_ctx, prompt::fixed_chars(&group, &snap.lines)) >> halvings(id))
        .max(prompt::BLOCK_MIN_CHARS);
    let messages = load_range(&state.db, id, st.seq, upper, prompt::BLOCK_MAX_MESSAGES).await?;
    let excluded = store::excluded(&state.db, id, st.seq, upper).await?;
    let Some(block) = prompt::block(&messages, &excluded, budget) else { return Ok(Outcome::NothingNew) };
    let ops = if block.lines.is_empty() {
        // Only deleted messages: nothing to ask, the cursor moves past them.
        Vec::new()
    } else {
        let req = prompt::build_update(&group, &snap.lines, &block);
        let answer = complete_logged_as(&state.db, state.ai.as_ref(), BOT_USER_ID, None, id, "memory", block.first_seq, block.last_seq, req, Priority::Background).await?;
        let content = match answer {
            Ok(content) => content,
            Err(AiError::Busy) => {
                record_failure(id, false);
                return Ok(Outcome::Busy);
            }
            // Allowed no more since the check above.
            Err(AiError::NotAllowed) => return Ok(Outcome::Off),
            // Too long, or against the provider's rules: a smaller block may pass, else it is skipped like one the
            // model never answers properly.
            Err(error) if error.is_about_the_content() => String::new(),
            Err(error) => {
                // The kind only: a malformed answer's detail can quote the model, that is what people said.
                tracing::warn!(error_kind = error.kind(), conversation = %id, "ai memory update failed");
                record_failure(id, false);
                return Ok(Outcome::Failed);
            }
        };
        let members = snap.member_ids();
        let shown = ops::Shown { lines: &snap.lines, members: &members, citable: &block.citable };
        match ops::parse_update(&content, &shown) {
            Ok(ops) => ops,
            Err(error) => {
                tracing::warn!(error_kind = error.kind(), index = ?error.index(), conversation = %id, "ai memory update rejected");
                record_failure(id, true);
                if !floor_exhausted(id) {
                    return Ok(Outcome::Failed);
                }
                // Rejected at the smallest size, again and again: give this block up and read on.
                tracing::warn!(conversation = %id, from_seq = block.first_seq, to_seq = block.last_seq, "ai memory block skipped after repeated rejections");
                Vec::new()
            }
        }
    };
    // Without operations nothing the model saw can come back: the lines shown matter only when something is written.
    let shown: &[ops::Line] = if ops.is_empty() { &[] } else { &snap.lines };
    if !store::apply(state, id, st.seq, Some(block.last_seq), shown, &ops).await? {
        return Ok(Outcome::Failed);
    }
    clear_failures(id);
    super::purge::enforce_quotas(state, id).await?;
    Ok(Outcome::Updated { read_to: block.last_seq })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn one_update_at_a_time_per_group() {
        let id = Uuid::new_v4();
        let first = try_start(id);
        assert!(first.is_some());
        assert!(try_start(id).is_none(), "the group is busy");
        assert!(try_start(Uuid::new_v4()).is_some(), "another group is free");
        drop(first);
        assert!(try_start(id).is_some());
    }

    #[test]
    fn a_failure_pauses_the_triggers_and_halves_the_next_block() {
        let id = Uuid::new_v4();
        assert!(retry_allowed(id, Instant::now()));
        record_failure(id, true);
        record_failure(id, true);
        assert_eq!(halvings(id), 2);
        assert!(!retry_allowed(id, Instant::now()));
        assert!(retry_allowed(id, Instant::now() + RETRY_AFTER));
        for _ in 0..5 {
            record_failure(id, true);
        }
        assert_eq!(halvings(id), MAX_HALVINGS);
        record_failure(id, false);
        assert_eq!(halvings(id), MAX_HALVINGS, "a busy tower does not shrink the block");
        clear_failures(id);
        assert_eq!(halvings(id), 0);
        assert!(retry_allowed(id, Instant::now()));
    }
}
