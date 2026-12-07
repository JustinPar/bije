//! Every periodic job of the server, in one place. Each one runs with `tasks::spawn_periodic` (or
//! `tasks::spawn_loop`) and stops on `stop`, cancelled by main when a shutdown signal arrives.
//! The work itself stays in its module; this file only says when it runs.

use std::{convert::Infallible, time::Duration};

use crate::{
    state::AppState,
    tasks::{spawn_loop, spawn_periodic, CancellationToken, FirstRun},
};

const DAY: Duration = Duration::from_secs(24 * 3600);
const MINUTE: Duration = Duration::from_secs(60);

/// Started from main, once: every job that needs the state. The rate limiter's eviction is started
/// by `app::build_router`, which owns the limiter (`spawn_rate_limiter_eviction`).
pub fn spawn_all(state: &AppState, stop: &CancellationToken) {
    if state.transcriber.enabled() {
        spawn_transcription(state.clone(), stop.clone());
    } else {
        tracing::warn!("WHISPER_URL not set, voice messages are not transcribed");
    }

    // Daily: old events, voice audio, agent records, orphan media; then the disk usage (#147, #187).
    let s = state.clone();
    spawn_periodic("retention", DAY, FirstRun::Immediately, stop.clone(), move || {
        let s = s.clone();
        async move {
            retention(&s).await;
            Ok::<_, Infallible>(())
        }
    });

    // Every group's king at start, then every 15 minutes (departures and deletions move it without a reaction).
    let s = state.clone();
    spawn_periodic("kings", 15 * MINUTE, FirstRun::Immediately, stop.clone(), move || {
        let s = s.clone();
        async move { crate::stats::recompute_all_kings(&s).await }
    });

    // Polls past their closing date end on their own.
    let s = state.clone();
    spawn_periodic("poll_closing", MINUTE, FirstRun::Immediately, stop.clone(), move || {
        let s = s.clone();
        async move { crate::polls::close_due(&s).await.map(|_| ()) }
    });

    // `/rappel`: every 10 seconds (one indexed query), so a short delay is not felt late; the first
    // pass at start catches up what was due while stopped.
    let s = state.clone();
    spawn_periodic("reminders", Duration::from_secs(10), FirstRun::Immediately, stop.clone(), move || {
        let s = s.clone();
        async move {
            let n = crate::commands::remind::fire_due(&s).await?;
            if n > 0 {
                tracing::info!(posted = n, "reminders posted");
            }
            crate::error::AppResult::Ok(())
        }
    });

    // Bijou reminders (eve, soon).
    let s = state.clone();
    spawn_periodic("bijou_reminders", MINUTE, FirstRun::Immediately, stop.clone(), move || {
        let s = s.clone();
        async move { crate::bijoux::reminders::run_due(&s).await.map(|_| ()) }
    });

    // Bijou suggestion candidates, in their own loop: a slow Gemma call never delays the reminders.
    let s = state.clone();
    spawn_periodic("bijou_suggestions", MINUTE, FirstRun::Immediately, stop.clone(), move || {
        let s = s.clone();
        async move { crate::bijoux::suggestions::retry_pending(&s).await.map(|_| ()) }
    });

    // AI memory: at start (a restart resumes the backfills), then every `TICK_EVERY`.
    let s = state.clone();
    spawn_periodic("ai_memory", crate::ai::memory::TICK_EVERY, FirstRun::Immediately, stop.clone(), move || {
        let s = s.clone();
        async move { crate::ai::memory::tick(&s).await }
    });
}

/// Voice transcription: the next pending job at once when one was done, else after `IDLE_POLL`.
/// Not a `spawn_background` task: graceful shutdown must not wait for a 5-minute transcription; the
/// lease brings it back.
pub fn spawn_transcription(state: AppState, stop: CancellationToken) -> tokio::task::JoinHandle<()> {
    use crate::transcription::worker::{run_once, IDLE_POLL};
    spawn_loop("transcription", IDLE_POLL, stop, move || {
        let s = state.clone();
        async move {
            match run_once(&s).await {
                Ok(true) => Duration::ZERO,
                Ok(false) => IDLE_POLL,
                Err(error) => {
                    tracing::error!(%error, "transcription pass failed");
                    IDLE_POLL
                }
            }
        }
    })
}

/// Evicts stale IPs from the auth rate limiter's map, every minute (the first one minute after start).
pub fn spawn_rate_limiter_eviction(stop: CancellationToken, retain_recent: impl Fn() + Send + 'static) {
    spawn_periodic("rate_limiter_eviction", MINUTE, FirstRun::AfterPeriod, stop, move || {
        retain_recent();
        std::future::ready(Ok::<_, Infallible>(()))
    });
}

/// One retention pass. Each step logs its own result: one failing never skips the others.
async fn retention(state: &AppState) {
    match crate::events::purge_old_events(&state.db, state.config.event_retention_days).await {
        Ok(n) if n > 0 => tracing::info!(purged = n, "events purged"),
        Ok(_) => {}
        Err(e) => tracing::error!(error = %e, "event purge failed"),
    }
    match crate::media::retention::expire_voice_audio(state, state.config.voice_audio_retention_days).await {
        Ok(n) if n > 0 => tracing::info!(expired = n, "voice audio files deleted"),
        Ok(_) => {}
        Err(e) => tracing::error!(error = %e, "voice audio expiry failed"),
    }
    match crate::oauth::purge(&state.db).await {
        Ok(n) if n > 0 => tracing::info!(purged = n, "expired agent codes, agents and clients purged"),
        Ok(_) => {}
        Err(e) => tracing::error!(error = %e, "agent purge failed"),
    }
    match crate::mcp::limits::purge(&state.db).await {
        Ok(n) if n > 0 => tracing::info!(purged = n, "old agent sending records purged"),
        Ok(_) => {}
        Err(e) => tracing::error!(error = %e, "agent sending records purge failed"),
    }
    match crate::ai::purge_old_requests(&state.db, crate::ai::REQUEST_RETENTION_DAYS).await {
        Ok(n) if n > 0 => tracing::info!(purged = n, "old ai requests purged"),
        Ok(_) => {}
        Err(e) => tracing::error!(error = %e, "ai requests purge failed"),
    }
    match crate::media::retention::purge_orphan_media(state).await {
        Ok(n) if n > 0 => tracing::info!(purged = n, "orphan media deleted"),
        Ok(_) => {}
        Err(e) => tracing::error!(error = %e, "orphan media purge failed"),
    }
    let media = match crate::media::retention::measure_media(state.config.media_dir.clone()).await {
        Ok((bytes, files)) => {
            tracing::info!(bytes, files, "media disk usage");
            Some(bytes)
        }
        Err(e) => {
            tracing::error!(error = %e, "media disk usage not measured");
            None
        }
    };
    disk_alert(state, media).await;
}

/// The account's home plus the database (both count in the alwaysdata quota) against `DISK_ALERT_GB`
/// (#187); measured even before a group is chosen (logs).
async fn disk_alert(state: &AppState, media: Option<u64>) {
    if state.config.disk_alert_gb <= 0.0 {
        return;
    }
    let database = match crate::disk_alert::database_size(&state.db).await {
        Ok(bytes) => Some(bytes),
        Err(e) => {
            tracing::error!(error = %e, "database size not measured");
            None
        }
    };
    match crate::media::retention::disk_usage(state.config.disk_alert_dir.clone()).await {
        Ok((home, files)) => {
            let usage = crate::disk_alert::Usage { home, database, media };
            tracing::info!(home, files, database, total = usage.total(), "account disk usage");
            match crate::disk_alert::alert_if_over(state, usage).await {
                Ok(true) => tracing::warn!(total = usage.total(), "disk alert posted"),
                Ok(false) => {}
                Err(e) => tracing::error!(error = %e, "disk alert not posted"),
            }
        }
        Err(e) => tracing::error!(error = %e, "account disk usage not measured"),
    }
}
