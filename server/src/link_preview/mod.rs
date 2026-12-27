//! Link previews (#121): the card under a message that contains a link, built by the server from the
//! page's OpenGraph tags.
//!
//! After a `text` message is sent or edited, a background task takes its first URL, reads the
//! `link_previews` cache or fetches the page, stores the image through the media pipeline (owned by the
//! bot), attaches the preview to the message (`messages.link_preview_id`) and emits `message.updated`.
//! A page without OpenGraph title may get its card from oEmbed (#138).

pub mod extract;
pub mod fetch;
pub mod oembed;
pub mod parse;

use std::{
    collections::{HashMap, VecDeque},
    sync::{
        atomic::{AtomicUsize, Ordering},
        Mutex,
    },
    time::{Duration, Instant},
};

use reqwest::Url;
use serde_json::json;
use tokio::sync::Semaphore;
use uuid::Uuid;

use crate::{
    config::Config,
    dto::{MessageDto, BOT_USER_ID, MESSAGE_COLUMNS},
    error::{AppError, AppResult},
    events::{self, EventType},
    media::{
        process::{process_image, Purpose},
        storage_keys,
    },
    state::AppState,
    tasks::spawn_background,
};

pub use extract::first_url;
pub use fetch::{FetchError, Fetcher};
pub use parse::{parse, Meta};

use fetch::USER_AGENT;
use parse::{has_card_title, oembed_link};

/// Pages fetched at the same time, server-wide.
pub const MAX_CONCURRENT_FETCHES: usize = 4;
/// Fetches in progress or waiting for one of the `MAX_CONCURRENT_FETCHES` slots, server-wide. Past it, a
/// message whose link is not in the cache gets no card (no queue that grows without bound).
pub const MAX_PENDING_FETCHES: usize = 32;
/// New fetches (cache misses) one author may cause per minute. Past it, their messages get no card.
pub const FETCHES_PER_AUTHOR_PER_MINUTE: usize = 20;
const AUTHOR_WINDOW: Duration = Duration::from_secs(60);

/// A cached row is reused while younger than this: `ok` and `empty` for 7 days, `failed` for 1 hour.
const FRESH_SQL: &str = "fetched_at > now() - CASE status WHEN 'failed' THEN interval '1 hour' ELSE interval '7 days' END";

/// Bounds on the work previews may cause; `Limits::default()` in production.
#[derive(Debug, Clone, Copy)]
pub struct Limits {
    pub max_pending: usize,
    pub per_author_per_minute: usize,
}

impl Default for Limits {
    fn default() -> Limits {
        Limits { max_pending: MAX_PENDING_FETCHES, per_author_per_minute: FETCHES_PER_AUTHOR_PER_MINUTE }
    }
}

pub struct Previewer {
    fetcher: Fetcher,
    permits: Semaphore,
    limits: Limits,
    pending: AtomicUsize,
    /// Per author, when their recent fetches started (last `AUTHOR_WINDOW`). In memory only.
    recent: Mutex<HashMap<Uuid, VecDeque<Instant>>>,
}

impl Previewer {
    pub fn new(config: &Config) -> Previewer {
        Previewer::with_limits(config, Limits::default())
    }

    /// Tests use small limits.
    pub fn with_limits(config: &Config, limits: Limits) -> Previewer {
        Previewer {
            fetcher: Fetcher::new(config.link_previews_allow_private),
            permits: Semaphore::new(MAX_CONCURRENT_FETCHES),
            limits,
            pending: AtomicUsize::new(0),
            recent: Mutex::new(HashMap::new()),
        }
    }

    /// Takes one of the `max_pending` slots, None when all are taken.
    fn reserve(&self) -> Option<PendingSlot<'_>> {
        self.pending
            .try_update(Ordering::SeqCst, Ordering::SeqCst, |n| (n < self.limits.max_pending).then_some(n + 1))
            .ok()
            .map(|_| PendingSlot(&self.pending))
    }

    /// Counts a fetch for `author`; false when they already caused `per_author_per_minute` in the last minute.
    fn author_may_fetch(&self, author: Uuid) -> bool {
        let now = Instant::now();
        let mut recent = self.recent.lock().unwrap_or_else(|e| e.into_inner());
        if recent.len() > 1000 {
            recent.retain(|_, times| times.back().is_some_and(|t| now.duration_since(*t) < AUTHOR_WINDOW));
        }
        let times = recent.entry(author).or_default();
        while times.front().is_some_and(|t| now.duration_since(*t) >= AUTHOR_WINDOW) {
            times.pop_front();
        }
        if times.len() >= self.limits.per_author_per_minute {
            return false;
        }
        times.push_back(now);
        true
    }
}

/// A taken pending slot, given back on drop.
struct PendingSlot<'a>(&'a AtomicUsize);

impl Drop for PendingSlot<'_> {
    fn drop(&mut self) {
        self.0.fetch_sub(1, Ordering::SeqCst);
    }
}

/// Called after a message is stored or edited. Spawns the preview task for a `text` message whose
/// first link may have changed: one with a URL, or one losing its card.
pub fn maybe_spawn(state: &AppState, message: &MessageDto) {
    if !state.config.link_previews_enabled || message.kind != "text" || message.deleted_at.is_some() {
        return;
    }
    let url = first_url(&message.body);
    if url.is_none() && message.link_preview.is_none() {
        return;
    }
    let state = state.clone();
    let message = message.clone();
    spawn_background("link_preview", async move {
        if let Err(error) = run(&state, &message, url.as_deref()).await {
            tracing::warn!(%error, message_id = %message.id, url = url.as_deref().unwrap_or_default(), "link preview failed");
        }
    });
}

async fn run(state: &AppState, message: &MessageDto, url: Option<&str>) -> AppResult<()> {
    let preview_id = match url {
        Some(raw) => {
            let url = Url::parse(raw).map_err(AppError::internal)?;
            preview_for(state, &url, message.author_id).await?
        }
        None => None,
    };
    attach(state, message, preview_id).await
}

/// The `ok` preview of `url` (cached or fetched now), None when the page has no card or when fetching
/// it now would exceed a limit.
async fn preview_for(state: &AppState, url: &Url, author: Uuid) -> AppResult<Option<Uuid>> {
    if let Some(cached) = cached(state, url).await? {
        return Ok(cached);
    }
    let previewer = &state.link_previews;
    let Some(_slot) = previewer.reserve() else {
        tracing::debug!(url = %url, "link preview skipped: too many pending fetches");
        return Ok(None);
    };
    if !previewer.author_may_fetch(author) {
        tracing::debug!(url = %url, %author, "link preview skipped: author fetch limit");
        return Ok(None);
    }
    let _permit = previewer.permits.acquire().await.map_err(AppError::internal)?;
    // Another task may have fetched it while this one waited.
    if let Some(cached) = cached(state, url).await? {
        return Ok(cached);
    }
    let (status, meta, image) = match fetch_card(&previewer.fetcher, url).await {
        Ok((meta, user_agent)) => {
            let image = match (&meta.title, &meta.image_url) {
                (Some(_), Some(image_url)) => match store_image(state, image_url, user_agent).await {
                    Ok(id) => Some(id),
                    Err(error) => {
                        tracing::warn!(%error, url = %url, image = %image_url, "link preview image skipped");
                        None
                    }
                },
                _ => None,
            };
            (if meta.title.is_some() { "ok" } else { "empty" }, meta, image)
        }
        Err(error) => {
            if matches!(error, FetchError::Challenged) {
                tracing::info!(url = %url, "link preview skipped: anti-bot wall");
            } else {
                tracing::warn!(%error, url = %url, "link preview fetch failed");
            }
            // A failed refresh keeps an `ok` card (old messages show it) and retries after the failed TTL.
            let kept: Option<Uuid> = sqlx::query_scalar(
                "UPDATE link_previews SET fetched_at = now() - interval '7 days' + interval '1 hour'
                 WHERE url = $1 AND status = 'ok' RETURNING id",
            )
            .bind(url.as_str())
            .fetch_optional(&state.db)
            .await?;
            if kept.is_some() {
                return Ok(kept);
            }
            // A wall will not fall within the hour: no card, like a page without title, and no retry soon.
            let status = if matches!(error, FetchError::Challenged) { "empty" } else { "failed" };
            (status, Meta::default(), None)
        }
    };
    let (id, old_image): (Uuid, Option<Uuid>) = sqlx::query_as(
        "WITH old AS (SELECT image_media_id FROM link_previews WHERE url = $2)
         INSERT INTO link_previews (id, url, status, site_name, title, description, image_media_id)
         VALUES ($1, $2, $3, $4, $5, $6, $7)
         ON CONFLICT (url) DO UPDATE SET status = EXCLUDED.status, site_name = EXCLUDED.site_name,
             title = EXCLUDED.title, description = EXCLUDED.description,
             image_media_id = EXCLUDED.image_media_id, fetched_at = now()
         RETURNING id, (SELECT image_media_id FROM old)",
    )
    .bind(Uuid::new_v4())
    .bind(url.as_str())
    .bind(status)
    .bind(&meta.site_name)
    .bind(&meta.title)
    .bind(&meta.description)
    .bind(image)
    .fetch_one(&state.db)
    .await?;
    if let Some(old) = old_image.filter(|old| Some(*old) != image) {
        if let Err(error) = delete_unused_image(state, old).await {
            tracing::warn!(%error, media_id = %old, "old link preview image not deleted");
        }
    }
    Ok((status == "ok").then_some(id))
}

/// The card fields of `url` and the User-Agent to fetch its image with. A site of
/// `oembed::KNOWN_ENDPOINTS` is asked its oEmbed first; otherwise, or if that fails, the page is read, and
/// a page without card title falls back to the oEmbed it declares.
async fn fetch_card(fetcher: &Fetcher, url: &Url) -> Result<(Meta, &'static str), FetchError> {
    if let Some(endpoint) = oembed::known_endpoint(url) {
        if let Some(meta) = oembed_meta(fetcher, &endpoint, url).await {
            return Ok((meta, USER_AGENT));
        }
    }
    let page = fetcher.page(url).await?;
    if !has_card_title(&page.html) {
        if let Some(endpoint) = oembed_link(&page.html, &page.final_url) {
            if let Some(meta) = oembed_meta(fetcher, &endpoint, &page.final_url).await {
                return Ok((meta, page.user_agent));
            }
        }
    }
    Ok((parse(&page.html, &page.final_url), page.user_agent))
}

async fn oembed_meta(fetcher: &Fetcher, endpoint: &Url, page: &Url) -> Option<Meta> {
    match fetcher.json(endpoint).await {
        Ok(json) => oembed::meta(&json, page),
        Err(error) => {
            tracing::warn!(%error, url = %page, endpoint = %endpoint, "link preview oembed failed");
            None
        }
    }
}

/// Deletes a replaced preview image, row and files, unless something still points to it.
async fn delete_unused_image(state: &AppState, id: Uuid) -> anyhow::Result<()> {
    let deleted: Option<(String, String)> = sqlx::query_as(
        "DELETE FROM media WHERE id = $1 AND owner_id = $2
             AND NOT EXISTS (SELECT 1 FROM link_previews WHERE image_media_id = $1)
             AND NOT EXISTS (SELECT 1 FROM messages WHERE media_id = $1)
             AND NOT EXISTS (SELECT 1 FROM users WHERE avatar_media_id = $1)
             AND NOT EXISTS (SELECT 1 FROM conversations WHERE avatar_media_id = $1)
             AND NOT EXISTS (SELECT 1 FROM server_appearance WHERE icon_media_id = $1)
         RETURNING path, thumb_path",
    )
    .bind(id)
    .bind(BOT_USER_ID)
    .fetch_optional(&state.db)
    .await?;
    if let Some((full, thumb)) = deleted {
        state.media.delete(&full).await?;
        state.media.delete(&thumb).await?;
    }
    Ok(())
}

/// `Some(answer)` when a fresh row exists for `url`: `Some(id)` for `ok`, `None` otherwise.
async fn cached(state: &AppState, url: &Url) -> AppResult<Option<Option<Uuid>>> {
    let row: Option<(Uuid, String)> = sqlx::query_as(&format!("SELECT id, status FROM link_previews WHERE url = $1 AND {FRESH_SQL}"))
        .bind(url.as_str())
        .fetch_optional(&state.db)
        .await?;
    Ok(row.map(|(id, status)| (status == "ok").then_some(id)))
}

/// Downloads the image (as `user_agent`, the one the page answered), runs it through the media pipeline and stores it, owned by the bot.
async fn store_image(state: &AppState, url: &Url, user_agent: &str) -> anyhow::Result<Uuid> {
    let bytes = state.link_previews.fetcher.image(url, user_agent).await?;
    let processed = tokio::task::spawn_blocking(move || process_image(&bytes, Purpose::LinkPreview))
        .await?
        .map_err(|e| anyhow::anyhow!("image not usable: {e:?}"))?;
    let id = Uuid::new_v4();
    let (full_key, thumb_key) = storage_keys(id);
    let size = processed.full.len() as i64;
    state.media.put(&full_key, processed.full).await?;
    state.media.put(&thumb_key, processed.thumb).await?;
    sqlx::query(
        "INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path)
         VALUES ($1, $2, 'image/jpeg', $3, $4, $5, $6, $7)",
    )
    .bind(id)
    .bind(BOT_USER_ID)
    .bind(size)
    .bind(processed.width as i32)
    .bind(processed.height as i32)
    .bind(&full_key)
    .bind(&thumb_key)
    .execute(&state.db)
    .await?;
    Ok(id)
}

/// Sets the message's preview, only if its body is still the one the URL came from, it is not deleted
/// and the preview really changes; then emits `message.updated`.
async fn attach(state: &AppState, message: &MessageDto, preview_id: Option<Uuid>) -> AppResult<()> {
    let mut tx = events::begin(&state.db).await?;
    let updated = sqlx::query_as::<_, MessageDto>(&format!(
        "UPDATE messages SET link_preview_id = $2
         WHERE id = $1 AND body = $3 AND deleted_at IS NULL AND link_preview_id IS DISTINCT FROM $2
         RETURNING {MESSAGE_COLUMNS}"
    ))
    .bind(message.id)
    .bind(preview_id)
    .bind(&message.body)
    .fetch_optional(&mut *tx)
    .await?;
    let Some(updated) = updated else { return Ok(()) };
    events::emit(&mut tx, Some(updated.conversation_id), EventType::MessageUpdated, &json!({ "message": updated })).await?;
    tx.commit().await?;
    events::poke_conversation(state, updated.conversation_id).await;
    Ok(())
}
