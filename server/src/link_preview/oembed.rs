//! oEmbed fallback (#138): card fields from a site's oEmbed answer, for pages without OpenGraph title.
//!
//! Two ways in: a short list of sites whose page gives nothing but whose oEmbed endpoint is public (asked
//! without loading the page), and the endpoint a page declares (`parse::oembed_link`). JSON only.

use reqwest::Url;
use serde::Deserialize;

use super::parse::{clean, Meta, MAX_DESCRIPTION_CHARS, MAX_SITE_NAME_CHARS, MAX_TITLE_CHARS};

/// Sites whose page gives no card but whose oEmbed endpoint is public and keyless: (domain, endpoint).
const KNOWN_ENDPOINTS: &[(&str, &str)] = &[("tiktok.com", "https://www.tiktok.com/oembed")];

/// The oEmbed endpoint to ask for `url` without loading its page, for a site of `KNOWN_ENDPOINTS`.
pub fn known_endpoint(url: &Url) -> Option<Url> {
    let host = url.host_str()?.to_ascii_lowercase();
    let (_, endpoint) = KNOWN_ENDPOINTS
        .iter()
        .find(|(domain, _)| host == *domain || host.strip_suffix(domain).is_some_and(|sub| sub.ends_with('.')))?;
    let mut endpoint = Url::parse(endpoint).expect("oembed endpoint");
    endpoint.query_pairs_mut().append_pair("url", url.as_str()).append_pair("format", "json");
    Some(endpoint)
}

#[derive(Deserialize)]
struct Answer {
    #[serde(rename = "type")]
    kind: Option<String>,
    title: Option<String>,
    author_name: Option<String>,
    provider_name: Option<String>,
    thumbnail_url: Option<String>,
    url: Option<String>,
}

/// Card fields of an oEmbed answer; `base` (the page's URL) resolves a relative image and gives the
/// fallback site name. None when the answer is not oEmbed JSON or has neither title nor author.
pub fn meta(json: &[u8], base: &Url) -> Option<Meta> {
    let answer: Answer = serde_json::from_slice(json).ok()?;
    let author = answer.author_name.as_deref().and_then(|a| clean(a, MAX_DESCRIPTION_CHARS));
    let title = answer.title.as_deref().and_then(|t| clean(t, MAX_TITLE_CHARS));
    let (title, description) = match title {
        Some(title) => (title, author),
        None => (clean(author.as_deref()?, MAX_TITLE_CHARS)?, None),
    };
    let site_name = answer.provider_name.as_deref().and_then(|p| clean(p, MAX_SITE_NAME_CHARS)).or_else(|| {
        let host = base.host_str()?;
        clean(host.strip_prefix("www.").unwrap_or(host), MAX_SITE_NAME_CHARS)
    });
    let photo = answer.url.filter(|_| answer.kind.as_deref() == Some("photo"));
    let image_url = [answer.thumbnail_url, photo]
        .into_iter()
        .flatten()
        .filter_map(|u| base.join(u.trim()).ok())
        .find(|u| matches!(u.scheme(), "http" | "https"));
    Some(Meta { title: Some(title), description, site_name, image_url })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn url(s: &str) -> Url {
        Url::parse(s).unwrap()
    }

    #[test]
    fn known_endpoints() {
        let video = url("https://www.tiktok.com/@scout2015/video/6718335390845095173");
        assert_eq!(
            known_endpoint(&video).unwrap().as_str(),
            "https://www.tiktok.com/oembed?url=https%3A%2F%2Fwww.tiktok.com%2F%40scout2015%2Fvideo%2F6718335390845095173&format=json"
        );
        assert!(known_endpoint(&url("https://vm.tiktok.com/ZMabc/")).is_some());
        assert!(known_endpoint(&url("https://tiktok.com/@a")).is_some());
        assert!(known_endpoint(&url("https://nottiktok.com/@a")).is_none());
        assert!(known_endpoint(&url("https://tiktok.com.evil.fr/@a")).is_none());
        assert!(known_endpoint(&url("https://www.youtube.com/watch?v=x")).is_none());
    }

    #[test]
    fn answers() {
        let base = url("https://www.tiktok.com/@a/video/1");
        let video = br#"{"type":"video","version":"1.0","title":"  Ma   vid\u00e9o ","author_name":"Scout",
            "provider_name":"TikTok","thumbnail_url":"https://cdn.tiktok.com/t.jpg","thumbnail_width":720}"#;
        let m = meta(video, &base).unwrap();
        assert_eq!(m.title.as_deref(), Some("Ma vidéo"));
        assert_eq!(m.description.as_deref(), Some("Scout"));
        assert_eq!(m.site_name.as_deref(), Some("TikTok"));
        assert_eq!(m.image_url.unwrap().as_str(), "https://cdn.tiktok.com/t.jpg");

        // No title: the author is the title. A photo's `url` is its image. No provider: the host.
        let photo = br#"{"type":"photo","author_name":"Ana","url":"/p.jpg"}"#;
        let m = meta(photo, &base).unwrap();
        assert_eq!((m.title.as_deref(), m.description), (Some("Ana"), None));
        assert_eq!(m.site_name.as_deref(), Some("tiktok.com"));
        assert_eq!(m.image_url.unwrap().as_str(), "https://www.tiktok.com/p.jpg");

        // A rich answer's `url` is not an image; a javascript: thumbnail is dropped.
        let rich = br#"{"type":"rich","title":"T","url":"https://x.fr/i.jpg","thumbnail_url":"javascript:x"}"#;
        assert_eq!(meta(rich, &base).unwrap().image_url, None);

        assert!(meta(br#"{"type":"video","title":"  "}"#, &base).is_none());
        assert!(meta(b"<html>not json</html>", &base).is_none());
        assert!(meta(br#"{"title":42}"#, &base).is_none());
    }
}
