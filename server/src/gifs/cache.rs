//! In-memory caches of the GIF search, per process: result pages, the ids they made known, preview bytes.
//! Every method takes `now`, so tests move the clock themselves.

use std::{
    collections::{HashMap, VecDeque},
    sync::Mutex,
    time::{Duration, Instant},
};

use super::provider::{ProviderGif, ProviderPage};

pub const TRENDING_TTL: Duration = Duration::from_secs(10 * 60);
pub const SEARCH_TTL: Duration = Duration::from_secs(60 * 60);
pub const PREVIEW_TTL: Duration = Duration::from_secs(60 * 60);
/// Preview bytes kept at most, in all; the oldest leave first.
pub const PREVIEW_CACHE_BYTES: usize = 50_000_000;
/// Result pages kept at most (each up to 24 GIFs); past it, the one expiring first leaves.
pub const MAX_CACHED_PAGES: usize = 1_000;

/// A cached page: the trending page `n`, or the page `n` of a search (text trimmed and lowercased).
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum PageKey {
    Trending(u32),
    Search(String, u32),
}

impl PageKey {
    pub fn search(query: &str, page: u32) -> PageKey {
        PageKey::Search(query.trim().to_lowercase(), page)
    }

    fn ttl(&self) -> Duration {
        match self {
            PageKey::Trending(_) => TRENDING_TTL,
            PageKey::Search(..) => SEARCH_TTL,
        }
    }
}

/// A GIF seen in a cached page, until that page expires.
struct Known {
    gif: ProviderGif,
    /// The search that showed it last (None from the trending pages): sent with `share`.
    query: Option<String>,
    expires: Instant,
}

#[derive(Default)]
struct Previews {
    entries: HashMap<String, (Vec<u8>, Instant)>,
    /// Ids, oldest first (an id may appear again after a refresh: stale positions are skipped).
    order: VecDeque<(String, Instant)>,
    bytes: usize,
}

#[derive(Default)]
struct Inner {
    pages: HashMap<PageKey, (ProviderPage, Instant)>,
    known: HashMap<String, Known>,
    previews: Previews,
}

#[derive(Default)]
pub struct GifCache {
    inner: Mutex<Inner>,
}

impl GifCache {
    fn lock(&self) -> std::sync::MutexGuard<'_, Inner> {
        self.inner.lock().unwrap_or_else(|e| e.into_inner())
    }

    pub fn page(&self, key: &PageKey, now: Instant) -> Option<ProviderPage> {
        let inner = self.lock();
        inner.pages.get(key).filter(|(_, expires)| *expires > now).map(|(page, _)| page.clone())
    }

    /// Stores a page and makes its GIFs known until it expires.
    pub fn put_page(&self, key: PageKey, page: ProviderPage, now: Instant) {
        let expires = now + key.ttl();
        let query = match &key {
            PageKey::Search(q, _) => Some(q.clone()),
            PageKey::Trending(_) => None,
        };
        let mut inner = self.lock();
        inner.known.retain(|_, k| k.expires > now);
        if inner.pages.len() >= MAX_CACHED_PAGES {
            inner.pages.retain(|_, (_, e)| *e > now);
        }
        if inner.pages.len() >= MAX_CACHED_PAGES {
            if let Some(first) = inner.pages.iter().min_by_key(|(_, (_, e))| *e).map(|(k, _)| k.clone()) {
                inner.pages.remove(&first);
            }
        }
        for gif in &page.items {
            let entry = inner.known.entry(gif.id.clone()).or_insert_with(|| Known { gif: gif.clone(), query: None, expires });
            entry.gif = gif.clone();
            entry.expires = entry.expires.max(expires);
            if query.is_some() {
                entry.query = query.clone();
            }
        }
        inner.pages.insert(key, (page, expires));
    }

    /// A GIF seen in a page still cached, with the search that showed it.
    pub fn known(&self, id: &str, now: Instant) -> Option<(ProviderGif, Option<String>)> {
        let inner = self.lock();
        inner.known.get(id).filter(|k| k.expires > now).map(|k| (k.gif.clone(), k.query.clone()))
    }

    pub fn preview(&self, id: &str, now: Instant) -> Option<Vec<u8>> {
        let inner = self.lock();
        inner.previews.entries.get(id).filter(|(_, at)| now.duration_since(*at) < PREVIEW_TTL).map(|(b, _)| b.clone())
    }

    /// Keeps `bytes` for an hour; the oldest previews leave until everything fits in `PREVIEW_CACHE_BYTES`.
    pub fn put_preview(&self, id: &str, bytes: Vec<u8>, now: Instant) {
        if bytes.len() > PREVIEW_CACHE_BYTES {
            return;
        }
        let mut inner = self.lock();
        let p = &mut inner.previews;
        if let Some((old, _)) = p.entries.remove(id) {
            p.bytes -= old.len();
        }
        while p.bytes + bytes.len() > PREVIEW_CACHE_BYTES {
            let Some((oldest, at)) = p.order.pop_front() else { break };
            if p.entries.get(&oldest).is_some_and(|(_, stored)| *stored == at) {
                let (old, _) = p.entries.remove(&oldest).expect("present");
                p.bytes -= old.len();
            }
        }
        p.bytes += bytes.len();
        p.order.push_back((id.to_string(), now));
        p.entries.insert(id.to_string(), (bytes, now));
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::gifs::provider::Variant;

    fn gif(id: &str) -> ProviderGif {
        let v = Variant { url: format!("https://static.klipy.com/{id}.webp").parse().unwrap(), width: 90, height: 60, size: 1 };
        ProviderGif { id: id.into(), title: String::new(), preview: v.clone(), send: v }
    }

    fn page(ids: &[&str]) -> ProviderPage {
        ProviderPage { items: ids.iter().map(|id| gif(id)).collect(), has_next: true }
    }

    #[test]
    fn trending_lasts_10_minutes_and_search_an_hour() {
        let cache = GifCache::default();
        let t0 = Instant::now();
        cache.put_page(PageKey::Trending(1), page(&["a"]), t0);
        cache.put_page(PageKey::search("  Chat ", 1), page(&["b"]), t0);
        assert!(cache.page(&PageKey::Trending(1), t0 + Duration::from_secs(599)).is_some());
        assert!(cache.page(&PageKey::Trending(1), t0 + Duration::from_secs(600)).is_none());
        assert!(cache.page(&PageKey::search("chat", 1), t0 + Duration::from_secs(3599)).is_some(), "folded to lowercase");
        assert!(cache.page(&PageKey::search("chat", 2), t0).is_none(), "per page");
        assert!(cache.page(&PageKey::search("chat", 1), t0 + Duration::from_secs(3600)).is_none());
    }

    #[test]
    fn ids_are_known_while_their_page_is_cached() {
        let cache = GifCache::default();
        let t0 = Instant::now();
        cache.put_page(PageKey::Trending(1), page(&["a", "b"]), t0);
        cache.put_page(PageKey::search("Chat", 1), page(&["b"]), t0);
        assert_eq!(cache.known("a", t0).unwrap().1, None);
        assert_eq!(cache.known("b", t0).unwrap().1.as_deref(), Some("chat"));
        assert!(cache.known("a", t0 + TRENDING_TTL).is_none());
        assert!(cache.known("b", t0 + TRENDING_TTL).is_some(), "still in the search page");
        assert!(cache.known("zzz", t0).is_none());
    }

    #[test]
    fn previews_last_an_hour_within_50_mb_oldest_out_first() {
        let cache = GifCache::default();
        let t0 = Instant::now();
        let mb = |n: usize| vec![0u8; n * 1_000_000];
        cache.put_preview("a", mb(20), t0);
        cache.put_preview("b", mb(20), t0 + Duration::from_secs(1));
        cache.put_preview("c", mb(20), t0 + Duration::from_secs(2));
        assert!(cache.preview("a", t0 + Duration::from_secs(3)).is_none(), "the oldest left");
        assert!(cache.preview("b", t0 + Duration::from_secs(3)).is_some());
        assert!(cache.preview("c", t0 + PREVIEW_TTL + Duration::from_secs(1)).is_some());
        assert!(cache.preview("c", t0 + PREVIEW_TTL + Duration::from_secs(2)).is_none(), "an hour");
        // Replacing an id frees its old bytes.
        cache.put_preview("b", mb(1), t0 + Duration::from_secs(4));
        cache.put_preview("d", mb(29), t0 + Duration::from_secs(5));
        assert!(cache.preview("c", t0 + Duration::from_secs(6)).is_some());
        assert!(cache.preview("d", t0 + Duration::from_secs(6)).is_some());
    }

    #[test]
    fn expired_known_ids_are_dropped_on_put() {
        let cache = GifCache::default();
        let t0 = Instant::now();
        cache.put_page(PageKey::Trending(1), page(&["a"]), t0);
        cache.put_page(PageKey::Trending(2), page(&["b"]), t0 + TRENDING_TTL);
        let inner = cache.lock();
        assert!(!inner.known.contains_key("a") && inner.known.contains_key("b"));
    }

    #[test]
    fn the_page_count_is_bounded() {
        let cache = GifCache::default();
        let t0 = Instant::now();
        for n in 0..(MAX_CACHED_PAGES as u32 + 5) {
            cache.put_page(PageKey::search(&format!("q{n}"), 1), page(&[]), t0 + Duration::from_millis(n as u64));
        }
        assert_eq!(cache.lock().pages.len(), MAX_CACHED_PAGES);
        assert!(cache.page(&PageKey::search("q0", 1), t0 + Duration::from_secs(2)).is_none(), "the first to expire left");
    }
}
