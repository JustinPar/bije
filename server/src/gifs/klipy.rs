//! Klipy (`https://api.klipy.com/api/v1/{key}/gifs/…`), behind `GifProvider`. `content_filter=medium` (App Store age rating 12+),
//! French (`locale=fr`), 24 per page, never a `customer_id`: Klipy sees the search text and the server's
//! address, never the user.

use std::{collections::HashMap, time::Duration};

use async_trait::async_trait;
use reqwest::Url;
use serde::Deserialize;

use super::provider::{GifError, GifProvider, ProviderGif, ProviderPage, Variant};

pub const API_URL: &str = "https://api.klipy.com/api/v1";
/// Where Klipy serves its files.
pub const FILE_HOST: &str = "static.klipy.com";
pub const PER_PAGE: u32 = 24;
pub const LOCALE: &str = "fr";
/// Klipy's `medium` filter: keeps the App Store age rating at 12+ (decided 2026-12-28, `docs/app-store/fiche.md`;
/// it was `off` before).
pub const CONTENT_FILTER: &str = "medium";
/// Only WebP files are asked for.
pub const FORMAT_FILTER: &str = "webp";
/// `md` is sent unless it is larger than this; then `sm`.
pub const MAX_SEND_VARIANT_BYTES: u64 = 8_000_000;
const TIMEOUT: Duration = Duration::from_secs(5);
/// Answers of the API are small (24 items); anything bigger is refused.
const MAX_ANSWER_BYTES: usize = 2 * 1024 * 1024;

/// Where Klipy's files may come from: `static.klipy.com` over HTTPS in production.
#[derive(Debug, Clone)]
pub struct FileRule {
    pub host: String,
    /// Tests and e2e only: `http://` accepted (a fake Klipy on 127.0.0.1).
    pub allow_http: bool,
}

impl FileRule {
    pub fn accepts(&self, url: &Url) -> bool {
        let scheme_ok = url.scheme() == "https" || (self.allow_http && url.scheme() == "http");
        scheme_ok && url.host_str() == Some(self.host.as_str())
    }
}

#[derive(Deserialize)]
struct Envelope {
    result: bool,
    data: Option<RawPage>,
}

#[derive(Deserialize)]
struct RawPage {
    /// Items stay raw JSON: one malformed item is dropped, not the page.
    #[serde(default)]
    data: Vec<serde_json::Value>,
    #[serde(default)]
    has_next: bool,
}

#[derive(Deserialize)]
struct RawGif {
    slug: String,
    #[serde(default)]
    title: String,
    /// size (`hd`, `md`, `sm`, `xs`) → format (`gif`, `webp`, `jpg`, `mp4`, `webm`) → file.
    /// Entries stay raw JSON: a malformed format of another kind (mp4…) must not matter.
    #[serde(default)]
    file: HashMap<String, HashMap<String, serde_json::Value>>,
}

#[derive(Deserialize)]
struct RawFile {
    url: String,
    width: u32,
    height: u32,
    #[serde(default)]
    size: u64,
}

fn webp(raw: &RawGif, size: &str, rule: &FileRule) -> Option<Variant> {
    let file: RawFile = serde_json::from_value(raw.file.get(size)?.get("webp")?.clone()).ok()?;
    let url = Url::parse(&file.url).ok()?;
    (rule.accepts(&url) && file.width > 0 && file.height > 0)
        .then_some(Variant { url, width: file.width, height: file.height, size: file.size })
}

/// A GIF with a WebP preview (`xs`, else `sm`) and a WebP to send (`md`, or `sm` when `md` is missing or over
/// `MAX_SEND_VARIANT_BYTES`), all on an accepted host. None otherwise: the item is left out.
fn to_gif(raw: RawGif, rule: &FileRule) -> Option<ProviderGif> {
    let preview = webp(&raw, "xs", rule).or_else(|| webp(&raw, "sm", rule))?;
    let send = webp(&raw, "md", rule)
        .filter(|md| md.size <= MAX_SEND_VARIANT_BYTES)
        .or_else(|| webp(&raw, "sm", rule))?;
    Some(ProviderGif { id: raw.slug, title: raw.title, preview, send })
}

/// Reads a `trending`, `search` or `items` answer.
pub fn parse_page(body: &[u8], rule: &FileRule) -> Result<ProviderPage, GifError> {
    let envelope: Envelope = serde_json::from_slice(body).map_err(|_| GifError("unreadable answer".into()))?;
    let page = match envelope {
        Envelope { result: true, data: Some(page) } => page,
        _ => return Err(GifError("answer without result".into())),
    };
    // The first occurrence of a slug wins: the apps key their lists by id.
    let mut seen = std::collections::HashSet::new();
    let items = page
        .data
        .into_iter()
        .filter_map(|v| serde_json::from_value::<RawGif>(v).ok())
        .filter_map(|raw| to_gif(raw, rule))
        .filter(|gif| seen.insert(gif.id.clone()))
        .collect();
    Ok(ProviderPage { items, has_next: page.has_next })
}

pub struct KlipyProvider {
    http: reqwest::Client,
    /// `{api_url}/{key}/gifs`: holds the key, never logged (errors drop their URL).
    base: String,
    rule: FileRule,
}

impl KlipyProvider {
    pub fn new(api_url: &str, key: &str, rule: FileRule) -> KlipyProvider {
        let http = reqwest::Client::builder().timeout(TIMEOUT).no_proxy().redirect(reqwest::redirect::Policy::none()).build().expect("klipy http client");
        KlipyProvider { http, base: format!("{}/{key}/gifs", api_url.trim_end_matches('/')), rule }
    }

    fn url(&self, path: &str) -> Result<Url, GifError> {
        Url::parse(&format!("{}/{path}", self.base)).map_err(|_| GifError("invalid KLIPY_API_URL".into()))
    }

    /// GET `path` with `query`; a non-2xx answer (429 included), a timeout or an unreadable body is an error.
    async fn get(&self, path: &str, query: &[(&str, &str)]) -> Result<Vec<u8>, GifError> {
        let resp = self.http.get(self.url(path)?).query(query).send().await.map_err(|e| GifError(e.without_url().to_string()))?;
        if !resp.status().is_success() {
            return Err(GifError(format!("status {}", resp.status().as_u16())));
        }
        if resp.content_length().is_some_and(|n| n as usize > MAX_ANSWER_BYTES) {
            return Err(GifError("answer too large".into()));
        }
        let body = resp.bytes().await.map_err(|e| GifError(e.without_url().to_string()))?;
        if body.len() > MAX_ANSWER_BYTES {
            return Err(GifError("answer too large".into()));
        }
        Ok(body.to_vec())
    }

    async fn page(&self, path: &str, extra: &[(&str, &str)], page: u32) -> Result<ProviderPage, GifError> {
        let page = page.to_string();
        let per_page = PER_PAGE.to_string();
        let mut query = vec![("page", page.as_str()), ("per_page", per_page.as_str()), ("locale", LOCALE), ("content_filter", CONTENT_FILTER), ("format_filter", FORMAT_FILTER)];
        query.extend_from_slice(extra);
        parse_page(&self.get(path, &query).await?, &self.rule)
    }
}

#[async_trait]
impl GifProvider for KlipyProvider {
    async fn trending(&self, page: u32) -> Result<ProviderPage, GifError> {
        self.page("trending", &[], page).await
    }

    async fn search(&self, query: &str, page: u32) -> Result<ProviderPage, GifError> {
        self.page("search", &[("q", query)], page).await
    }

    async fn item(&self, id: &str) -> Result<Option<ProviderGif>, GifError> {
        let query = [("slugs", id), ("locale", LOCALE), ("content_filter", CONTENT_FILTER), ("format_filter", FORMAT_FILTER)];
        let body = self.get("items", &query).await?;
        Ok(parse_page(&body, &self.rule)?.items.into_iter().find(|g| g.id == id))
    }

    async fn share(&self, id: &str, query: Option<&str>) -> Result<(), GifError> {
        let mut url = self.url("share")?;
        url.path_segments_mut().map_err(|_| GifError("invalid KLIPY_API_URL".into()))?.push(id);
        let body = match query {
            Some(q) => serde_json::json!({ "q": q }),
            None => serde_json::json!({}),
        };
        let resp = self.http.post(url).json(&body).send().await.map_err(|e| GifError(e.without_url().to_string()))?;
        if !resp.status().is_success() {
            return Err(GifError(format!("status {}", resp.status().as_u16())));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rule() -> FileRule {
        FileRule { host: FILE_HOST.into(), allow_http: false }
    }

    fn file(size: &str, url: &str, w: u32, h: u32, bytes: u64) -> String {
        format!(r#""{size}":{{"webp":{{"url":"{url}","width":{w},"height":{h},"size":{bytes}}},"gif":{{"url":"https://static.klipy.com/x.gif","width":1,"height":1,"size":1}}}}"#)
    }

    fn answer(items: &[String], has_next: bool) -> Vec<u8> {
        format!(r#"{{"result":true,"data":{{"data":[{}],"current_page":1,"per_page":24,"has_next":{has_next}}}}}"#, items.join(",")).into_bytes()
    }

    fn item(slug: &str, files: &[String]) -> String {
        format!(r#"{{"id":1,"slug":"{slug}","title":"Chat qui danse","file":{{{}}},"tags":["chat"],"type":"gif"}}"#, files.join(","))
    }

    const S: &str = "https://static.klipy.com/ii/a";

    #[test]
    fn a_page_keeps_the_webp_files() {
        let body = answer(&[item("chat-danse", &[
            file("xs", &format!("{S}/xs.webp"), 90, 60, 50_000),
            file("sm", &format!("{S}/sm.webp"), 180, 120, 200_000),
            file("md", &format!("{S}/md.webp"), 360, 240, 900_000),
        ])], true);
        let page = parse_page(&body, &rule()).unwrap();
        assert!(page.has_next);
        let gif = &page.items[0];
        assert_eq!((gif.id.as_str(), gif.title.as_str()), ("chat-danse", "Chat qui danse"));
        assert_eq!((gif.preview.url.as_str(), gif.preview.width, gif.preview.height), (format!("{S}/xs.webp").as_str(), 90, 60));
        assert_eq!(gif.send.url.as_str(), format!("{S}/md.webp"));
    }

    #[test]
    fn fallbacks_sm_for_the_preview_and_for_a_heavy_md() {
        let body = answer(&[item("lourd", &[
            file("sm", &format!("{S}/sm.webp"), 180, 120, 200_000),
            file("md", &format!("{S}/md.webp"), 360, 240, 8_000_001),
        ])], false);
        let gif = &parse_page(&body, &rule()).unwrap().items[0];
        assert_eq!(gif.preview.url.as_str(), format!("{S}/sm.webp"));
        assert_eq!(gif.send.url.as_str(), format!("{S}/sm.webp"));
        let exact = answer(&[item("juste", &[
            file("sm", &format!("{S}/sm.webp"), 180, 120, 200_000),
            file("md", &format!("{S}/md.webp"), 360, 240, 8_000_000),
        ])], false);
        assert_eq!(parse_page(&exact, &rule()).unwrap().items[0].send.url.as_str(), format!("{S}/md.webp"));
    }

    #[test]
    fn items_without_webp_or_on_another_host_are_left_out() {
        let body = answer(&[
            item("sans-webp", &[]),
            item("ailleurs", &[file("xs", "https://evil.example/xs.webp", 90, 60, 1), file("md", "https://evil.example/md.webp", 9, 6, 1)]),
            item("http", &[file("sm", "http://static.klipy.com/sm.webp", 90, 60, 1)]),
            item("ok", &[file("sm", &format!("{S}/sm.webp"), 90, 60, 1)]),
        ], false);
        let ids: Vec<String> = parse_page(&body, &rule()).unwrap().items.into_iter().map(|g| g.id).collect();
        assert_eq!(ids, ["ok"]);
        let http = FileRule { host: FILE_HOST.into(), allow_http: true };
        assert_eq!(parse_page(&body, &http).unwrap().items.len(), 2);
    }

    #[test]
    fn a_slug_listed_twice_is_kept_once() {
        let first = item("double", &[file("sm", &format!("{S}/first.webp"), 90, 60, 1)]);
        let again = item("double", &[file("sm", &format!("{S}/again.webp"), 91, 61, 1)]);
        let other = item("autre", &[file("sm", &format!("{S}/o.webp"), 90, 60, 1)]);
        let page = parse_page(&answer(&[first, other, again], false), &rule()).unwrap();
        let ids: Vec<&str> = page.items.iter().map(|g| g.id.as_str()).collect();
        assert_eq!(ids, ["double", "autre"]);
        assert_eq!(page.items[0].preview.url.as_str(), format!("{S}/first.webp"));
    }

    #[test]
    fn a_malformed_item_or_format_is_dropped_alone() {
        let ok = item("ok", &[file("sm", &format!("{S}/sm.webp"), 90, 60, 1)]);
        let bad_format = r#"{"id":2,"slug":"mp4-null","title":"x","file":{"sm":{"webp":{"url":"https://static.klipy.com/ii/a/sm.webp","width":9,"height":6,"size":1},"mp4":{"url":"u","width":null}}}}"#.to_string();
        let no_slug = r#"{"id":3,"title":"ad","type":"ad","file":{}}"#.to_string();
        let bad_webp = r#"{"id":4,"slug":"bad-webp","file":{"sm":{"webp":{"url":"https://static.klipy.com/ii/a/sm.webp","width":null}}}}"#.to_string();
        let body = answer(&[no_slug, ok, bad_format, bad_webp, "42".into()], false);
        let ids: Vec<String> = parse_page(&body, &rule()).unwrap().items.into_iter().map(|g| g.id).collect();
        assert_eq!(ids, ["ok", "mp4-null"]);
    }

    #[test]
    fn a_real_answer_parses() {
        let page = parse_page(include_str!("../../tests/fixtures/klipy-search.json").as_bytes(), &rule()).unwrap();
        assert!(page.has_next);
        assert_eq!(page.items.len(), 1);
        let gif = &page.items[0];
        assert_eq!((gif.preview.width, gif.preview.height), (90, 73));
        assert_eq!((gif.send.width, gif.send.height), (176, 144));
    }

    #[test]
    fn an_empty_items_answer_is_ok() {
        let page = parse_page(include_str!("../../tests/fixtures/klipy-items-empty.json").as_bytes(), &rule()).unwrap();
        assert!(page.items.is_empty() && !page.has_next);
    }

    #[test]
    fn unusable_answers_are_errors() {
        assert!(parse_page(b"<html>", &rule()).is_err());
        assert!(parse_page(br#"{"result":false,"errors":{"message":"quota"}}"#, &rule()).is_err());
        assert!(parse_page(br#"{"result":true}"#, &rule()).is_err());
    }

    #[tokio::test]
    async fn errors_never_carry_the_key() {
        // Nothing listens on port 9 of 127.0.0.1: the connection is refused at once.
        let klipy = KlipyProvider::new("http://127.0.0.1:9/api/v1", "very-secret-key", rule());
        let err = klipy.search("chat qui danse", 1).await.unwrap_err().to_string();
        assert!(!err.contains("very-secret-key") && !err.contains("chat"), "{err}");
        let err = klipy.share("chat-qui-danse-42", Some("chat")).await.unwrap_err().to_string();
        assert!(!err.contains("very-secret-key") && !err.contains("chat"), "{err}");
    }

    #[tokio::test]
    async fn a_redirect_is_an_error_not_followed() {
        use tokio::io::{AsyncReadExt, AsyncWriteExt};
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let port = listener.local_addr().unwrap().port();
        let hits = std::sync::Arc::new(std::sync::atomic::AtomicUsize::new(0));
        let counter = hits.clone();
        tokio::spawn(async move {
            loop {
                let Ok((mut sock, _)) = listener.accept().await else { return };
                counter.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
                let mut buf = [0u8; 2048];
                let _ = sock.read(&mut buf).await;
                let _ = sock.write_all(b"HTTP/1.1 302 Found\r\nLocation: /elsewhere\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").await;
            }
        });
        let klipy = KlipyProvider::new(&format!("http://127.0.0.1:{port}/api/v1"), "k", rule());
        let err = klipy.trending(1).await.unwrap_err().to_string();
        assert!(err.ends_with("status 302"), "{err}");
        assert_eq!(hits.load(std::sync::atomic::Ordering::SeqCst), 1, "the Location was not requested");
    }
}
