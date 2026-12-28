//! Background transcription of voice messages (#14): one job at a time, from `voice_transcripts`.
use std::time::Duration;

use serde_json::json;
use uuid::Uuid;

use crate::{
    ai::{consent, context, AiError, AiRequest},
    dto::{MessageDto, MESSAGE_COLUMNS},
    error::AppResult,
    events::{self, EventType},
    state::AppState,
};

/// Waits before the 2nd, 3rd and 4th attempts. After the 4th failure the transcript is `failed`.
pub const RETRY_DELAYS_SECS: [i64; 3] = [60, 600, 3600];
/// Recordings longer than this also get a summary.
pub const SUMMARY_MIN_MS: i32 = 60_000;
/// Pause when nothing is due.
pub const IDLE_POLL: Duration = Duration::from_secs(5);
/// Added to `WHISPER_TIMEOUT_SECS` for the lease of a running attempt.
pub const LEASE_MARGIN_SECS: u64 = 60;

#[derive(Debug, sqlx::FromRow)]
struct Job {
    message_id: Uuid,
    attempts: i32,
    path: String,
    duration_ms: i32,
}

/// Takes the oldest due job and leases it: one attempt more, not due again before the lease ends.
/// A server stopped mid-attempt leaves the row `pending`; it becomes due when the lease ends.
async fn claim(state: &AppState) -> AppResult<Option<Job>> {
    let lease = state.config.whisper_timeout_secs.saturating_add(LEASE_MARGIN_SECS) as f64;
    Ok(sqlx::query_as::<_, Job>(
        "WITH next AS (
             SELECT vt.message_id, md.path, COALESCE(md.duration_ms, 0) AS duration_ms
             FROM voice_transcripts vt
             JOIN messages m ON m.id = vt.message_id
             JOIN media md ON md.id = m.media_id
             WHERE vt.status = 'pending' AND vt.next_attempt_at <= now()
             ORDER BY vt.next_attempt_at LIMIT 1
             FOR UPDATE OF vt SKIP LOCKED
         )
         UPDATE voice_transcripts vt
         SET attempts = vt.attempts + 1, next_attempt_at = now() + make_interval(secs => $1), updated_at = now()
         FROM next
         WHERE vt.message_id = next.message_id
         RETURNING vt.message_id, vt.attempts, next.path, next.duration_ms",
    )
    .bind(lease)
    .fetch_optional(&state.db)
    .await?)
}

/// The transcript, and the summary when the recording is long enough and the AI answered.
async fn attempt(state: &AppState, job: &Job) -> anyhow::Result<(String, Option<String>)> {
    let audio = state.media.get(&job.path).await?;
    let transcript = state.transcriber.transcribe(audio).await?;
    let summary = if job.duration_ms > SUMMARY_MIN_MS && !transcript.is_empty() {
        // Same semaphore as @ia and the unread summary (inside the provider).
        match state.ai.complete(voice_summary_request(state, job.message_id, &transcript).await?).await {
            Ok(answer) => Some(answer.content),
            // An outside service this conversation has not allowed: the transcript alone.
            Err(AiError::NotAllowed) => None,
            Err(error) => {
                tracing::warn!(%error, message_id = %job.message_id, "voice summary failed, transcript kept");
                None
            }
        }
    } else {
        None
    };
    Ok((transcript, summary))
}

async fn voice_summary_request(state: &AppState, message_id: Uuid, transcript: &str) -> AppResult<AiRequest> {
    let conversation: Uuid = sqlx::query_scalar("SELECT conversation_id FROM messages WHERE id = $1").bind(message_id).fetch_one(&state.db).await?;
    let consent = consent::of(&state.db, state.ai.as_ref(), conversation).await?;
    Ok(AiRequest { consent, conversations: vec![conversation], ..context::build_voice_summary_request(transcript) })
}

/// Stores the final state and emits `message.updated` (edited_at untouched). Does nothing when the
/// message was deleted meanwhile (its transcript row is gone).
async fn finish(state: &AppState, message_id: Uuid, status: &str, transcript: Option<&str>, summary: Option<&str>) -> AppResult<()> {
    let mut tx = events::begin(&state.db).await?;
    let updated = sqlx::query(
        "UPDATE voice_transcripts SET status = $2, transcript = $3, summary = $4, updated_at = now()
         WHERE message_id = $1 AND status = 'pending'",
    )
    .bind(message_id)
    .bind(status)
    .bind(transcript)
    .bind(summary)
    .execute(&mut *tx)
    .await?;
    if updated.rows_affected() == 0 {
        return Ok(());
    }
    let message = sqlx::query_as::<_, MessageDto>(&format!("SELECT {MESSAGE_COLUMNS} FROM messages WHERE id = $1"))
        .bind(message_id)
        .fetch_one(&mut *tx)
        .await?;
    events::emit(&mut tx, Some(message.conversation_id), EventType::MessageUpdated, &json!({ "message": message })).await?;
    tx.commit().await?;
    events::poke_conversation(state, message.conversation_id).await;
    Ok(())
}

async fn retry_later(state: &AppState, message_id: Uuid, delay_secs: i64) -> AppResult<()> {
    sqlx::query(
        "UPDATE voice_transcripts SET next_attempt_at = now() + make_interval(secs => $2), updated_at = now()
         WHERE message_id = $1 AND status = 'pending'",
    )
    .bind(message_id)
    .bind(delay_secs as f64)
    .execute(&state.db)
    .await?;
    Ok(())
}

/// Runs one due transcription, if any; returns whether there was one. Public for the tests.
pub async fn run_once(state: &AppState) -> AppResult<bool> {
    let Some(job) = claim(state).await? else { return Ok(false) };
    match attempt(state, &job).await {
        Ok((transcript, summary)) => finish(state, job.message_id, "done", Some(&transcript), summary.as_deref()).await?,
        Err(error) => {
            let n = job.attempts.max(1) as usize;
            tracing::warn!(%error, message_id = %job.message_id, attempt = n, "voice transcription failed");
            match RETRY_DELAYS_SECS.get(n - 1) {
                Some(&delay) => retry_later(state, job.message_id, delay).await?,
                None => finish(state, job.message_id, "failed", None, None).await?,
            }
        }
    }
    Ok(true)
}
