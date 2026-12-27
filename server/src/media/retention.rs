//! `VOICE_AUDIO_RETENTION_DAYS` (#14): deletes old voice audio files, keeps the messages. Orphan media
//! and the size of `media/` (#147).
use std::{
    path::PathBuf,
    sync::atomic::{AtomicU64, Ordering},
};

use uuid::Uuid;

use crate::{error::AppResult, state::AppState};

/// Deletes the audio files of voice recordings older than `days` and marks them expired. `0` keeps
/// everything (the default). The message, its duration, transcript and summary stay; the apps learn
/// it from `voice.audio_expired` or a 410 (no event). A row is marked expired only after its file is deleted
/// (a file already missing counts); a failed delete is logged and retried at the next run.
pub async fn expire_voice_audio(state: &AppState, days: u32) -> AppResult<u64> {
    if days == 0 {
        return Ok(0);
    }
    let rows: Vec<(Uuid, String)> = sqlx::query_as(
        "SELECT id, path FROM media
         WHERE duration_ms IS NOT NULL AND mime = 'audio/mp4' AND expired_at IS NULL
           AND created_at < now() - make_interval(days => $1::int)",
    )
    .bind(i32::try_from(days).unwrap_or(i32::MAX))
    .fetch_all(&state.db)
    .await?;
    let mut expired = 0;
    for (id, path) in rows {
        // Mark a row only once its file is gone, so a failed delete is retried at the next run.
        if let Err(error) = state.media.delete(&path).await {
            tracing::warn!(%error, key = %path, "expired voice file not deleted, will retry");
            continue;
        }
        sqlx::query("UPDATE media SET expired_at = now() WHERE id = $1 AND expired_at IS NULL")
            .bind(id)
            .execute(&state.db)
            .await?;
        expired += 1;
    }
    Ok(expired)
}

/// An upload younger than this is never an orphan: its message (or profile, group) may still be on its way.
pub const ORPHAN_GRACE_HOURS: i32 = 24;

/// Deletes the media nothing uses any more, row and files (#147): the photo, recording or file of a
/// deleted message, and uploads never attached. Kept: what a message, a profile, a group, a link
/// preview or the server's icon points to, and anything younger than `ORPHAN_GRACE_HOURS`. The rows go first; a file left
/// behind is only logged (as when an account is deleted).
pub async fn purge_orphan_media(state: &AppState) -> AppResult<u64> {
    let deleted: Vec<(String, String)> = sqlx::query_as(
        "DELETE FROM media md
         WHERE md.created_at < now() - make_interval(hours => $1)
           AND NOT EXISTS (SELECT 1 FROM messages WHERE media_id = md.id)
           AND NOT EXISTS (SELECT 1 FROM users WHERE avatar_media_id = md.id)
           AND NOT EXISTS (SELECT 1 FROM bijoux WHERE banner_media_id = md.id)
           AND NOT EXISTS (SELECT 1 FROM conversations WHERE avatar_media_id = md.id)
           AND NOT EXISTS (SELECT 1 FROM link_previews WHERE image_media_id = md.id)
           AND NOT EXISTS (SELECT 1 FROM server_appearance WHERE icon_media_id = md.id)
         RETURNING md.path, md.thumb_path",
    )
    .bind(ORPHAN_GRACE_HOURS)
    .fetch_all(&state.db)
    .await?;
    for (path, thumb) in &deleted {
        for key in [path, thumb] {
            if let Err(error) = state.media.delete(key).await {
                tracing::warn!(%error, key, "orphan media file not deleted");
            }
        }
    }
    Ok(deleted.len() as u64)
}

/// Bytes under `media/` at the last daily measure; `u64::MAX` until the first one.
static MEDIA_BYTES: AtomicU64 = AtomicU64::new(u64::MAX);

/// The size of `media/` for `/health`, `None` before the first measure.
pub fn media_bytes() -> Option<u64> {
    Some(MEDIA_BYTES.load(Ordering::Relaxed)).filter(|&bytes| bytes != u64::MAX)
}

/// Measures `media/`, keeps the total for `/health` and returns `(bytes, files)`.
pub async fn measure_media(dir: PathBuf) -> std::io::Result<(u64, u64)> {
    let totals = disk_usage(dir).await?;
    MEDIA_BYTES.store(totals.0, Ordering::Relaxed);
    Ok(totals)
}

/// `(bytes, files)` under `dir`, walked on a thread of its own; a missing folder counts as empty. Not
/// `spawn_blocking`: the runtime waits for those at shutdown, and a large home would hold a restart.
pub async fn disk_usage(dir: PathBuf) -> std::io::Result<(u64, u64)> {
    let (done, answer) = tokio::sync::oneshot::channel();
    std::thread::spawn(move || {
        let _ = done.send(walk(dir));
    });
    answer.await.map_err(std::io::Error::other)?
}

fn walk(dir: PathBuf) -> std::io::Result<(u64, u64)> {
    let (mut bytes, mut files) = (0u64, 0u64);
    let mut stack = vec![dir];
    while let Some(dir) = stack.pop() {
        let entries = match std::fs::read_dir(&dir) {
            Ok(entries) => entries,
            // Gone meanwhile, or not ours to read (a home holds such folders): left out.
            Err(e) if matches!(e.kind(), std::io::ErrorKind::NotFound | std::io::ErrorKind::PermissionDenied) => continue,
            Err(e) => return Err(e),
        };
        for entry in entries.flatten() {
            // `DirEntry::metadata` does not follow links: a link to a release folder is not counted twice.
            let Ok(meta) = entry.metadata() else { continue };
            if meta.is_dir() {
                stack.push(entry.path());
            } else {
                bytes += meta.len();
                files += 1;
            }
        }
    }
    Ok((bytes, files))
}
