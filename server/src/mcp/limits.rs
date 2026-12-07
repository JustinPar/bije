//! How much a user's AI agents may write for them, all their agents together, counted in `agent_actions` so a
//! restart forgets nothing (docs/superpowers/specs/2026-10-17-agent-limits-and-mark-design.md).

use sqlx::PgPool;
use uuid::Uuid;

use crate::error::AppResult;

/// Messages in one conversation over an hour: an agent never floods a group.
pub const MESSAGES_PER_CONVERSATION_PER_HOUR: i64 = 3;
/// Conversations written to over an hour: no « one message in every group ».
pub const CONVERSATIONS_PER_HOUR: i64 = 5;
/// Messages over 24 hours.
pub const MESSAGES_PER_DAY: i64 = 20;
/// Reactions (added or taken back) over an hour.
pub const REACTIONS_PER_HOUR: i64 = 30;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Action {
    Message,
    Reaction,
}

impl Action {
    fn as_str(self) -> &'static str {
        match self {
            Action::Message => "message",
            Action::Reaction => "reaction",
        }
    }
}

/// A slot taken by `take`: handed back with `release` when the action did not happen after all.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Slot(i64);

/// Takes a slot for one more agent action of `user_id` in `conversation_id`. On refusal: which limit, and in
/// how many seconds it frees up, worded for the model. Serialised per user, so two agents never both take
/// the last slot.
pub async fn take(db: &PgPool, user_id: Uuid, conversation_id: Uuid, action: Action) -> AppResult<Result<Slot, String>> {
    let mut tx = db.begin().await?;
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended('agent_actions:' || $1::text, 0))")
        .bind(user_id)
        .execute(&mut *tx)
        .await?;
    // (count, seconds until the oldest counted row leaves the window).
    let window = |kind: &'static str, interval: &'static str, one_conversation: bool| {
        let conversation = if one_conversation { "AND conversation_id = $2" } else { "AND $2::uuid IS NOT NULL" };
        format!(
            "SELECT count(*), COALESCE(ceil(EXTRACT(EPOCH FROM min(created_at) + interval '{interval}' - now()))::bigint, 0)
               FROM agent_actions
              WHERE user_id = $1 {conversation} AND kind = '{kind}' AND created_at > now() - interval '{interval}'"
        )
    };
    let refusal = match action {
        Action::Reaction => {
            let (count, wait): (i64, i64) =
                sqlx::query_as(&window("reaction", "1 hour", false)).bind(user_id).bind(conversation_id).fetch_one(&mut *tx).await?;
            (count >= REACTIONS_PER_HOUR).then(|| refused(&format!("{REACTIONS_PER_HOUR} reactions per hour"), wait))
        }
        Action::Message => 'checks: {
            let (count, wait): (i64, i64) =
                sqlx::query_as(&window("message", "1 hour", true)).bind(user_id).bind(conversation_id).fetch_one(&mut *tx).await?;
            if count >= MESSAGES_PER_CONVERSATION_PER_HOUR {
                break 'checks Some(refused(&format!("{MESSAGES_PER_CONVERSATION_PER_HOUR} messages per hour in one conversation"), wait));
            }
            // Conversations written to this hour, each with the seconds until its last message leaves the hour.
            let recent: Vec<(Uuid, i64)> = sqlx::query_as(
                "SELECT conversation_id, ceil(EXTRACT(EPOCH FROM max(created_at) + interval '1 hour' - now()))::bigint
                   FROM agent_actions
                  WHERE user_id = $1 AND kind = 'message' AND created_at > now() - interval '1 hour'
                  GROUP BY conversation_id",
            )
            .bind(user_id)
            .fetch_all(&mut *tx)
            .await?;
            if recent.len() as i64 >= CONVERSATIONS_PER_HOUR && !recent.iter().any(|(id, _)| *id == conversation_id) {
                let wait = recent.iter().map(|(_, w)| *w).min().unwrap_or(0);
                break 'checks Some(refused(&format!("{CONVERSATIONS_PER_HOUR} different conversations per hour"), wait));
            }
            let (count, wait): (i64, i64) =
                sqlx::query_as(&window("message", "24 hours", false)).bind(user_id).bind(conversation_id).fetch_one(&mut *tx).await?;
            (count >= MESSAGES_PER_DAY).then(|| refused(&format!("{MESSAGES_PER_DAY} messages per 24 hours"), wait))
        }
    };
    if let Some(refusal) = refusal {
        tx.rollback().await?;
        return Ok(Err(refusal));
    }
    let id: i64 = sqlx::query_scalar("INSERT INTO agent_actions (user_id, conversation_id, kind) VALUES ($1, $2, $3) RETURNING id")
        .bind(user_id)
        .bind(conversation_id)
        .bind(action.as_str())
        .fetch_one(&mut *tx)
        .await?;
    tx.commit().await?;
    Ok(Ok(Slot(id)))
}

/// Hands back a slot whose action failed or turned out to be a repeat (a concurrent call with the same
/// idempotency key sent the message first): only what actually reached the conversation counts.
pub async fn release(db: &PgPool, slot: Slot) -> AppResult<()> {
    sqlx::query("DELETE FROM agent_actions WHERE id = $1").bind(slot.0).execute(db).await?;
    Ok(())
}

/// Daily cleanup: the limits look back 24 hours at most. Returns how many records went.
pub async fn purge(db: &PgPool) -> AppResult<u64> {
    let done = sqlx::query("DELETE FROM agent_actions WHERE created_at < now() - interval '1 day'").execute(db).await?;
    Ok(done.rows_affected())
}

fn refused(limit: &str, wait_seconds: i64) -> String {
    format!(
        "Limit reached: at most {limit} for the user's agents. Retry in about {}; tell the user rather than \
         retrying in a loop.",
        wait_words(wait_seconds)
    )
}

/// « 12 minute(s) » under two hours, « 23 hour(s) » beyond (the daily limit).
fn wait_words(wait_seconds: i64) -> String {
    let minutes = (wait_seconds.max(1) + 59) / 60;
    if minutes < 120 {
        format!("{minutes} minute(s)")
    } else {
        format!("{} hour(s)", (minutes + 59) / 60)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn waits_read_in_minutes_then_hours() {
        assert_eq!(wait_words(0), "1 minute(s)");
        assert_eq!(wait_words(61), "2 minute(s)");
        assert_eq!(wait_words(3600), "60 minute(s)");
        assert_eq!(wait_words(82_800), "23 hour(s)");
        assert_eq!(wait_words(82_801), "24 hour(s)");
    }
}
