//! GIF search (#13, spec `docs/superpowers/specs/2026-10-15-gif-design.md`): Klipy behind `GifProvider`,
//! cached in memory, read for the apps by `routes.rs`. Everything goes through the server: Klipy never sees
//! a user, a device, an IP address or a conversation.
//!
//! Never log a search text, a GIF id or the key: only errors, without their URL.

pub mod cache;
pub mod klipy;
pub mod provider;
pub mod routes;

use std::{
    collections::{HashMap, VecDeque},
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

use serde::Serialize;
use uuid::Uuid;

use crate::{
    config::Config,
    link_preview::{fetch::USER_AGENT, FetchError, Fetcher},
    tasks::spawn_background,
};
use cache::{GifCache, PageKey};
use klipy::{FileRule, KlipyProvider};
pub use provider::{GifError, GifProvider, ProviderGif, ProviderPage, Variant};

pub const MAX_PAGE: u32 = 20;
pub const MAX_QUERY_CHARS: usize = 100;
/// `/gifs/trending` and `/gifs/search` calls per user and per minute (cache hits included).
pub const SEARCHES_PER_USER_PER_MINUTE: usize = 60;
/// `POST /media` with `purpose=gif` calls per user and per minute.
pub const GIF_UPLOADS_PER_USER_PER_MINUTE: usize = 20;
const USER_WINDOW: Duration = Duration::from_secs(60);
/// A preview is the smallest WebP: refused past this.
pub const MAX_PREVIEW_BYTES: usize = 2_000_000;

/// One GIF of `GET /gifs/trending` and `GET /gifs/search`.
#[derive(Debug, Clone, Serialize, PartialEq, Eq, utoipa::ToSchema)]
pub struct GifItem {
    pub id: String,
    pub title: String,
    /// Size of the preview (`GET /gifs/preview/{id}`).
    pub width: u32,
    pub height: u32,
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq, utoipa::ToSchema)]
pub struct GifPage {
    pub items: Vec<GifItem>,
    pub has_next: bool,
}

impl GifPage {
    /// `has_next` is false on the last page the apps may ask for (`MAX_PAGE`).
    fn from_provider(page: &ProviderPage, number: u32) -> GifPage {
        let items = page
            .items
            .iter()
            .map(|g| GifItem { id: g.id.clone(), title: g.title.clone(), width: g.preview.width, height: g.preview.height })
            .collect();
        GifPage { items, has_next: page.has_next && number < MAX_PAGE }
    }
}

/// An id the routes accept: what Klipy's slugs are made of, 1 to 100 characters.
pub fn valid_id(id: &str) -> bool {
    (1..=100).contains(&id.len()) && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

/// `RIFF` + 4 bytes + `WEBP`: the only preview format served.
fn is_webp(bytes: &[u8]) -> bool {
    bytes.len() >= 12 && &bytes[..4] == b"RIFF" && &bytes[8..12] == b"WEBP"
}

/// A download error without its URL (the URL holds the GIF id).
fn file_error(what: &str, e: FetchError) -> GifError {
    let detail = match e {
        FetchError::Http(e) => e.without_url().to_string(),
        other => other.to_string(),
    };
    GifError(format!("{what}: {detail}"))
}

pub struct Gifs {
    /// None without `KLIPY_API_KEY`: every route answers 503 `gifs_unavailable`.
    provider: Option<Arc<dyn GifProvider>>,
    /// The link previews' anti-SSRF client, for Klipy's files; it follows no redirect (the file host is fixed).
    files: Fetcher,
    cache: GifCache,
    /// Per user, when their recent searches started (last `USER_WINDOW`). In memory only.
    recent: Mutex<HashMap<Uuid, VecDeque<Instant>>>,
    /// Same, for GIF uploads (each one downloads a file from Klipy).
    uploads: Mutex<HashMap<Uuid, VecDeque<Instant>>>,
}

/// Counts a call in `recent` for `user`; false when `limit` calls were already counted in the last minute.
fn allow(recent: &Mutex<HashMap<Uuid, VecDeque<Instant>>>, user: Uuid, limit: usize) -> bool {
    let now = Instant::now();
    let mut recent = recent.lock().unwrap_or_else(|e| e.into_inner());
    if recent.len() > 1000 {
        recent.retain(|_, times| times.back().is_some_and(|t| now.duration_since(*t) < USER_WINDOW));
    }
    let times = recent.entry(user).or_default();
    while times.front().is_some_and(|t| now.duration_since(*t) >= USER_WINDOW) {
        times.pop_front();
    }
    if times.len() >= limit {
        return false;
    }
    times.push_back(now);
    true
}

impl Gifs {
    pub fn new(config: &Config) -> Gifs {
        let provider = config.klipy_api_key.as_ref().map(|key| {
            let rule = FileRule { host: config.klipy_file_host.clone(), allow_http: config.klipy_allow_private };
            Arc::new(KlipyProvider::new(&config.klipy_api_url, key.expose(), rule)) as Arc<dyn GifProvider>
        });
        Gifs::with_provider(provider, config)
    }

    /// Tests may give their own provider.
    pub fn with_provider(provider: Option<Arc<dyn GifProvider>>, config: &Config) -> Gifs {
        Gifs {
            provider,
            files: Fetcher::without_redirects(config.klipy_allow_private),
            cache: GifCache::default(),
            recent: Mutex::new(HashMap::new()),
            uploads: Mutex::new(HashMap::new()),
        }
    }

    pub fn enabled(&self) -> bool {
        self.provider.is_some()
    }

    fn provider(&self) -> Result<&Arc<dyn GifProvider>, GifError> {
        self.provider.as_ref().ok_or_else(|| GifError("KLIPY_API_KEY not set".into()))
    }

    /// Counts a search for `user`; false past `SEARCHES_PER_USER_PER_MINUTE` in the last minute.
    pub fn allow_search(&self, user: Uuid) -> bool {
        allow(&self.recent, user, SEARCHES_PER_USER_PER_MINUTE)
    }

    /// Counts a GIF upload for `user`; false past `GIF_UPLOADS_PER_USER_PER_MINUTE` in the last minute.
    pub fn allow_gif_upload(&self, user: Uuid) -> bool {
        allow(&self.uploads, user, GIF_UPLOADS_PER_USER_PER_MINUTE)
    }

    /// The page from the cache, else from the provider (then cached). A provider error leaves the cache as is.
    async fn cached_page(&self, key: PageKey, number: u32) -> Result<GifPage, GifError> {
        if let Some(page) = self.cache.page(&key, Instant::now()) {
            return Ok(GifPage::from_provider(&page, number));
        }
        let provider = self.provider()?;
        let page = match &key {
            PageKey::Trending(_) => provider.trending(number).await?,
            // The folded text: « Chat » and « chat » share one cache entry, and one call.
            PageKey::Search(query, _) => provider.search(query, number).await?,
        };
        let out = GifPage::from_provider(&page, number);
        self.cache.put_page(key, page, Instant::now());
        Ok(out)
    }

    pub async fn trending(&self, page: u32) -> Result<GifPage, GifError> {
        self.cached_page(PageKey::Trending(page), page).await
    }

    /// `query` already trimmed and checked (1 to `MAX_QUERY_CHARS` characters).
    pub async fn search(&self, query: &str, page: u32) -> Result<GifPage, GifError> {
        self.cached_page(PageKey::search(query, page), page).await
    }

    /// The preview bytes of a GIF seen in a cached page; `Ok(None)` for any other id.
    pub async fn preview(&self, id: &str) -> Result<Option<Vec<u8>>, GifError> {
        let now = Instant::now();
        let Some((gif, _)) = self.cache.known(id, now) else { return Ok(None) };
        if let Some(bytes) = self.cache.preview(id, now) {
            return Ok(Some(bytes));
        }
        let bytes = self
            .files
            .image_capped(&gif.preview.url, USER_AGENT, MAX_PREVIEW_BYTES)
            .await
            .map_err(|e| file_error("preview", e))?;
        if !is_webp(&bytes) {
            return Err(GifError("preview is not a WebP".into()));
        }
        self.cache.put_preview(id, bytes.clone(), Instant::now());
        Ok(Some(bytes))
    }

    /// The file to store for a sent GIF (at most `max_bytes`), and the search that showed it. An id no cached page
    /// knows is read again from the provider (one call). `Ok(None)`: unknown GIF.
    pub async fn download(&self, id: &str, max_bytes: usize) -> Result<Option<(Vec<u8>, Option<String>)>, GifError> {
        let (gif, query) = match self.cache.known(id, Instant::now()) {
            Some(known) => known,
            None => match self.provider()?.item(id).await? {
                Some(gif) => (gif, None),
                None => return Ok(None),
            },
        };
        let bytes = self.files.image_capped(&gif.send.url, USER_AGENT, max_bytes).await.map_err(|e| file_error("file", e))?;
        Ok(Some((bytes, query)))
    }

    /// Tells the provider a GIF was sent, in the background; a failure changes nothing for the user.
    pub fn spawn_share(&self, id: String, query: Option<String>) {
        let Some(provider) = self.provider.clone() else { return };
        spawn_background("gif_share", async move {
            if let Err(e) = provider.share(&id, query.as_deref()).await {
                tracing::warn!(error = %e, "gif share failed");
            }
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn config() -> Config {
        Config::for_tests("postgres://x".into(), std::path::PathBuf::from("/tmp"))
    }

    #[test]
    fn ids() {
        for ok in ["chat-qui-danse-123", "a", "A_b-9", &"x".repeat(100)] {
            assert!(valid_id(ok), "{ok}");
        }
        for bad in ["", "a/b", "../x", "a b", "é", "a?b=c", &"x".repeat(101)] {
            assert!(!valid_id(bad), "{bad}");
        }
    }

    #[test]
    fn a_user_gets_60_searches_a_minute() {
        let gifs = Gifs::with_provider(None, &config());
        let (lea, tom) = (Uuid::new_v4(), Uuid::new_v4());
        for _ in 0..SEARCHES_PER_USER_PER_MINUTE {
            assert!(gifs.allow_search(lea));
        }
        assert!(!gifs.allow_search(lea));
        assert!(gifs.allow_search(tom), "per user");
        assert!(!gifs.enabled());
    }

    #[test]
    fn a_user_gets_20_gif_uploads_a_minute() {
        let gifs = Gifs::with_provider(None, &config());
        let (lea, tom) = (Uuid::new_v4(), Uuid::new_v4());
        for _ in 0..GIF_UPLOADS_PER_USER_PER_MINUTE {
            assert!(gifs.allow_gif_upload(lea));
        }
        assert!(!gifs.allow_gif_upload(lea));
        assert!(gifs.allow_gif_upload(tom), "per user");
        assert!(gifs.allow_search(lea), "searches have their own count");
    }

    #[test]
    fn only_webp_bytes_pass() {
        assert!(is_webp(b"RIFF\x01\x02\x03\x04WEBPVP8 "));
        assert!(!is_webp(b"<html>not a webp at all"));
        assert!(!is_webp(b"RIFF\x01\x02\x03\x04WAVEfmt "));
        assert!(!is_webp(b"RIFF"));
    }

    #[test]
    fn has_next_stops_at_page_20() {
        let page = ProviderPage { items: vec![], has_next: true };
        assert!(GifPage::from_provider(&page, 19).has_next);
        assert!(!GifPage::from_provider(&page, 20).has_next);
        assert!(!GifPage::from_provider(&ProviderPage { items: vec![], has_next: false }, 1).has_next);
    }
}
