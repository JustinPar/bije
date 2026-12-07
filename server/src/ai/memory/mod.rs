//! The AI memory of a group (docs/superpowers/specs/2026-10-15-ai-memory-design.md): triggers, backfill and the
//! periodic task. One update at a time per group (`job::try_start`).

pub mod forget;
pub mod job;
pub mod ops;
pub mod prompt;
pub mod purge;
pub mod routes;
pub mod store;

use std::time::{Duration, Instant};

use time::OffsetDateTime;
use uuid::Uuid;

use crate::{error::AppResult, state::AppState, tasks::spawn_detached};

/// A backfill reads at most this many of the last messages.
pub const BACKFILL_MAX_MESSAGES: i64 = 2000;
/// New messages since the cursor that start an update.
pub const UPDATE_EVERY_MESSAGES: i64 = 50;
/// An update after this long if there is anything new.
pub const UPDATE_EVERY: time::Duration = time::Duration::hours(24);
/// After a mention, no update if one ran this recently.
pub const AFTER_MENTION_QUIET: time::Duration = time::Duration::minutes(5);
pub const TICK_EVERY: Duration = Duration::from_secs(10 * 60);
/// A backfill that finds the tower busy waits this long between tries…
pub const BACKFILL_BUSY_WAIT: Duration = Duration::from_secs(15);
/// …this many times, then the next tick resumes it.
pub const BACKFILL_BUSY_TRIES: u32 = 4;

/// Cursor a backfill up to `until` starts from.
pub fn backfill_start(until: i64) -> i64 {
    (until - BACKFILL_MAX_MESSAGES).max(0)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Trigger {
    /// A message was stored: 50 new messages.
    Messages,
    /// A mention was answered: any new message, unless an update ran in the last 5 minutes.
    Mention,
    /// The 10-minute tick: any new message, no update in the last 24 hours.
    Daily,
}

/// Whether a continuous update is due (spec « Déroulement » 1 and 2). Never during a backfill.
pub fn due(trigger: Trigger, st: &store::MemoryState, now: OffsetDateTime) -> bool {
    if !st.enabled || st.kind != "group" || st.backfill_until.is_some() {
        return false;
    }
    let pending = st.last_seq - st.seq;
    let quiet_for = |gap: time::Duration| st.updated_at.is_none_or(|at| now - at >= gap);
    match trigger {
        Trigger::Messages => pending >= UPDATE_EVERY_MESSAGES,
        Trigger::Mention => pending >= 1 && quiet_for(AFTER_MENTION_QUIET),
        Trigger::Daily => pending >= 1 && quiet_for(UPDATE_EVERY),
    }
}

/// After a message is stored (`messages::post_message`). Cheap: one row read, in a background task.
pub fn after_message(state: &AppState, id: Uuid) {
    spawn_continuous(state, id, Trigger::Messages);
}

/// After a persona posted its reply to a mention.
pub fn after_mention(state: &AppState, id: Uuid) {
    spawn_continuous(state, id, Trigger::Mention);
}

/// Memory tasks are detached (`spawn_detached`): a graceful shutdown does not wait for them. Nothing is lost when
/// one is cut short: each step commits in one transaction and the next start resumes at the cursor (`tick` runs at
/// start), so a deploy during a backfill or a slow update is not held up.
fn spawn_continuous(state: &AppState, id: Uuid, trigger: Trigger) {
    let state = state.clone();
    spawn_detached("ai_memory", async move {
        if let Err(error) = run_continuous(&state, id, trigger).await {
            tracing::error!(%error, conversation = %id, "ai memory update failed");
        }
    });
}

/// Updates the memory when due and the group is free; blocks follow while 50 messages or more remain.
pub async fn run_continuous(state: &AppState, id: Uuid, trigger: Trigger) -> AppResult<()> {
    let Some(st) = store::state(&state.db, id).await? else { return Ok(()) };
    if !due(trigger, &st, OffsetDateTime::now_utc()) || !job::retry_allowed(id, Instant::now()) {
        return Ok(());
    }
    let Some(_running) = job::try_start(id) else { return Ok(()) };
    while let job::Outcome::Updated { .. } = job::update_once(state, id, None).await? {
        let Some(st) = store::state(&state.db, id).await? else { return Ok(()) };
        if !due(Trigger::Messages, &st, OffsetDateTime::now_utc()) {
            break;
        }
    }
    Ok(())
}

/// Runs the backfill of a group in the background (switch-on with `ai_memory_backfill`, and every tick). Detached
/// like `spawn_continuous`: a shutdown cuts it between two commits and the next start resumes it at the cursor.
pub fn spawn_backfill(state: &AppState, id: Uuid) {
    let state = state.clone();
    spawn_detached("ai_memory_backfill", async move {
        if let Err(error) = backfill_with(&state, id, BACKFILL_BUSY_WAIT).await {
            tracing::error!(%error, conversation = %id, "ai memory backfill failed");
        }
    });
}

/// Reads the history block after block up to `ai_memory_backfill_until`, then clears it. Starts at the cursor, so a
/// restart resumes where it stopped. Between two blocks a waiting mention goes first (`complete_if_idle`); a busy
/// tower is tried `BACKFILL_BUSY_TRIES` times, `busy_wait` apart, then left to the next tick.
pub async fn backfill_with(state: &AppState, id: Uuid, busy_wait: Duration) -> AppResult<()> {
    let Some(_running) = job::try_start(id) else { return Ok(()) };
    let mut busy_tries = 0;
    loop {
        let Some(st) = store::state(&state.db, id).await? else { return Ok(()) };
        let (true, Some(until)) = (st.enabled, st.backfill_until) else { return Ok(()) };
        if st.seq >= until.min(st.last_seq) {
            return store::finish_backfill(state, id).await;
        }
        match job::update_once(state, id, Some(until)).await? {
            job::Outcome::Updated { .. } => busy_tries = 0,
            job::Outcome::Busy if busy_tries < BACKFILL_BUSY_TRIES => {
                busy_tries += 1;
                tokio::time::sleep(busy_wait).await;
            }
            // Failure, or the memory was switched off: the next tick tries again.
            _ => return Ok(()),
        }
    }
}

/// Every `TICK_EVERY`, and once at start: resumes the backfills, then runs the 24-hour rule, one group after the
/// other (a single GPU).
pub async fn tick(state: &AppState) -> AppResult<()> {
    let backfills: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM conversations WHERE ai_memory_enabled AND ai_memory_backfill_until IS NOT NULL")
        .fetch_all(&state.db)
        .await?;
    for id in backfills {
        spawn_backfill(state, id);
    }
    let daily: Vec<Uuid> = sqlx::query_scalar(
        "SELECT id FROM conversations
         WHERE ai_memory_enabled AND ai_memory_backfill_until IS NULL AND last_seq > ai_memory_seq
         ORDER BY ai_memory_updated_at NULLS FIRST",
    )
    .fetch_all(&state.db)
    .await?;
    for id in daily {
        // One group failing (and staying first, its `updated_at` never moving) must not starve the others.
        if let Err(error) = run_continuous(state, id, Trigger::Daily).await {
            tracing::warn!(%error, conversation = %id, "ai memory daily update failed");
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use time::macros::datetime;

    fn st(seq: i64, last_seq: i64, updated_at: Option<OffsetDateTime>) -> store::MemoryState {
        store::MemoryState { kind: "group".into(), enabled: true, seq, last_seq, updated_at, backfill_until: None }
    }

    #[test]
    fn when_an_update_is_due() {
        let now = datetime!(2026-10-15 12:00 UTC);
        let fresh = Some(now - time::Duration::minutes(2));
        let old = Some(now - time::Duration::hours(25));
        assert!(due(Trigger::Messages, &st(0, 50, fresh), now));
        assert!(!due(Trigger::Messages, &st(1, 50, fresh), now), "49 messages");
        assert!(due(Trigger::Daily, &st(10, 11, old), now));
        assert!(!due(Trigger::Daily, &st(11, 11, old), now), "nothing new");
        assert!(!due(Trigger::Daily, &st(10, 11, Some(now - time::Duration::hours(23))), now));
        assert!(due(Trigger::Mention, &st(10, 12, Some(now - time::Duration::minutes(6))), now));
        assert!(!due(Trigger::Mention, &st(10, 12, fresh), now), "an update less than 5 minutes ago");
        let mut backfilling = st(0, 80, old);
        backfilling.backfill_until = Some(80);
        assert!(!due(Trigger::Messages, &backfilling, now), "the backfill reads them");
        let mut off = st(0, 80, old);
        off.enabled = false;
        assert!(!due(Trigger::Daily, &off, now));
        let mut direct = st(0, 80, old);
        direct.kind = "direct".into();
        assert!(!due(Trigger::Messages, &direct, now));
    }
}
