//! Card fields from a page's HTML: OpenGraph first, then Twitter cards, then plain HTML.

use std::collections::HashMap;

use reqwest::Url;
use scraper::{Html, Selector};

pub const MAX_TITLE_CHARS: usize = 200;
pub const MAX_DESCRIPTION_CHARS: usize = 300;
pub const MAX_SITE_NAME_CHARS: usize = 100;

/// Titles of anti-bot interstitials (compared lowercased, whitespace collapsed): Fastly, Cloudflare,
/// Akamai, Le Monde, Imperva, PerimeterX.
pub const CHALLENGE_TITLES: &[&str] = &[
    "client challenge",
    "just a moment...",
    "please wait... | cloudflare",
    "accès restreint - le monde",
    "security check",
    "are you a human?",
    "bot verification",
    "pardon our interruption",
];
/// Title prefixes of anti-bot interstitials (lowercased).
pub const CHALLENGE_TITLE_PREFIXES: &[&str] = &["access denied", "attention required", "access to this page has been denied"];
/// Markers found only in anti-bot interstitials (lowercased): Fastly's challenge assets, Datadome's captcha
/// host, Cloudflare's challenge scripts. Not the vendors' regular tags (`datadome`, `/akam/`,
/// `_incapsula_resource`, `challenge-platform/scripts`): ordinary pages load those too.
pub const CHALLENGE_MARKERS: &[&str] = &[
    "/_fs-ch-",
    "captcha-delivery.com",
    "cf-browser-verification",
    "_cf_chl_opt",
    "cf_chl_",
    "challenge-platform/h/",
];

#[derive(Debug, Clone, Default, PartialEq)]
pub struct Meta {
    pub title: Option<String>,
    pub description: Option<String>,
    pub site_name: Option<String>,
    pub image_url: Option<Url>,
}

/// Reads the card fields of `html`; `base` (the page's final URL) resolves relative image URLs and gives
/// the fallback site name.
pub fn parse(html: &str, base: &Url) -> Meta {
    let doc = Html::parse_document(html);
    // First value of each `property` / `name` (lowercased).
    let mut tags: HashMap<String, String> = HashMap::new();
    let meta = Selector::parse("meta[content]").expect("selector");
    for el in doc.select(&meta) {
        let key = el.value().attr("property").or_else(|| el.value().attr("name"));
        if let (Some(key), Some(content)) = (key, el.value().attr("content")) {
            tags.entry(key.trim().to_ascii_lowercase()).or_insert_with(|| content.to_string());
        }
    }
    let pick = |keys: &[&str], max: usize| keys.iter().find_map(|k| tags.get(*k).and_then(|v| clean(v, max)));
    let title_tag = Selector::parse("title").expect("selector");
    let title = pick(&["og:title", "twitter:title"], MAX_TITLE_CHARS).or_else(|| {
        let text: String = doc.select(&title_tag).next()?.text().collect();
        clean(&text, MAX_TITLE_CHARS)
    });
    let description = pick(&["og:description", "twitter:description", "description"], MAX_DESCRIPTION_CHARS);
    let site_name = pick(&["og:site_name"], MAX_SITE_NAME_CHARS).or_else(|| {
        let host = base.host_str()?;
        clean(host.strip_prefix("www.").unwrap_or(host), MAX_SITE_NAME_CHARS)
    });
    let image_url = ["og:image", "og:image:url", "og:image:secure_url", "twitter:image", "twitter:image:src"]
        .iter()
        .filter_map(|k| tags.get(*k))
        .filter_map(|v| base.join(v.trim()).ok())
        .find(|u| matches!(u.scheme(), "http" | "https"));
    Meta { title, description, site_name, image_url }
}

/// The tags that give a card its title.
const CARD_TITLE: &str =
    r#"meta[property="og:title"], meta[name="og:title"], meta[property="twitter:title"], meta[name="twitter:title"]"#;

/// True when the page declares a card title (`og:title` or `twitter:title`), not just a `<title>`.
pub fn has_card_title(html: &str) -> bool {
    has_card_title_in(&Html::parse_document(html))
}

fn has_card_title_in(doc: &Html) -> bool {
    let card_title = Selector::parse(CARD_TITLE).expect("selector");
    doc.select(&card_title).next().is_some()
}

/// The JSON oEmbed endpoint the page declares (`<link rel="alternate" type="application/json+oembed">`, #138).
pub fn oembed_link(html: &str, base: &Url) -> Option<Url> {
    let doc = Html::parse_document(html);
    let link = Selector::parse("link[href][type]").expect("selector");
    doc.select(&link)
        .filter(|el| {
            let rel = el.value().attr("rel").unwrap_or_default();
            rel.split_whitespace().any(|r| r.eq_ignore_ascii_case("alternate"))
                && el.value().attr("type").is_some_and(|t| t.trim().eq_ignore_ascii_case("application/json+oembed"))
        })
        .filter_map(|el| base.join(el.value().attr("href")?.trim()).ok())
        .find(|u| matches!(u.scheme(), "http" | "https"))
}

/// True when `html` is an anti-bot interstitial rather than the page (#135): a known title or marker, on
/// a page without `og:title` / `twitter:title` (real articles often load the same anti-bot scripts).
pub fn is_challenge(html: &str) -> bool {
    let doc = Html::parse_document(html);
    if has_card_title_in(&doc) {
        return false;
    }
    let title_tag = Selector::parse("title").expect("selector");
    let title = doc
        .select(&title_tag)
        .next()
        .map(|t| t.text().collect::<String>().split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase())
        .unwrap_or_default();
    if CHALLENGE_TITLES.contains(&title.as_str()) || CHALLENGE_TITLE_PREFIXES.iter().any(|p| title.starts_with(p)) {
        return true;
    }
    let lower = html.to_lowercase();
    CHALLENGE_MARKERS.iter().any(|m| lower.contains(m))
}

/// Collapses whitespace and cuts to `max` characters (the last one becoming `…`); None when empty.
pub(crate) fn clean(text: &str, max: usize) -> Option<String> {
    let text = text.split_whitespace().collect::<Vec<_>>().join(" ");
    if text.is_empty() {
        return None;
    }
    if text.chars().count() <= max {
        return Some(text);
    }
    let cut: String = text.chars().take(max - 1).collect();
    Some(format!("{}…", cut.trim_end()))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn base() -> Url {
        Url::parse("https://www.exemple.fr/blog/article").unwrap()
    }

    #[test]
    fn full_opengraph_page() {
        let html = r#"<html><head><title>Titre HTML</title>
            <meta property="og:title" content="  Le   titre &amp; la suite ">
            <meta property="og:description" content="Une description.">
            <meta property="og:site_name" content="Exemple">
            <meta property="og:image" content="https://cdn.exemple.fr/a.jpg">
            <meta name="twitter:title" content="Titre Twitter">
            </head><body></body></html>"#;
        let meta = parse(html, &base());
        assert_eq!(meta.title.as_deref(), Some("Le titre & la suite"));
        assert_eq!(meta.description.as_deref(), Some("Une description."));
        assert_eq!(meta.site_name.as_deref(), Some("Exemple"));
        assert_eq!(meta.image_url.unwrap().as_str(), "https://cdn.exemple.fr/a.jpg");
    }

    #[test]
    fn page_without_opengraph_falls_back() {
        let html = "<html><head><title>\n  Mon site\n</title>\
            <meta name=\"description\" content=\"Description simple.\"></head><body>x</body></html>";
        let meta = parse(html, &base());
        assert_eq!(meta.title.as_deref(), Some("Mon site"));
        assert_eq!(meta.description.as_deref(), Some("Description simple."));
        assert_eq!(meta.site_name.as_deref(), Some("exemple.fr"));
        assert_eq!(meta.image_url, None);
    }

    #[test]
    fn relative_image_and_twitter_fallback() {
        let html = r#"<head><meta name="twitter:title" content="Tweet">
            <meta name="twitter:image" content="../img/b.png">
            <meta property="og:image" content="javascript:alert(1)"></head>"#;
        let meta = parse(html, &base());
        assert_eq!(meta.title.as_deref(), Some("Tweet"));
        assert_eq!(meta.image_url.unwrap().as_str(), "https://www.exemple.fr/img/b.png");
    }

    #[test]
    fn challenge_pages() {
        for title in CHALLENGE_TITLES {
            assert!(is_challenge(&format!("<html><head><title> {} </title></head></html>", title.to_uppercase())), "{title}");
        }
        assert!(is_challenge("<title>Access denied | exemple.fr used Cloudflare</title>"));
        assert!(is_challenge("<title>Attention Required! | Cloudflare</title>"));
        for marker in CHALLENGE_MARKERS {
            assert!(is_challenge(&format!(r#"<head><title>Exemple</title><script src="https://x.fr{marker}a.js"></script></head>"#)), "{marker}");
        }
        // Le Monde's interstitial (Fastly), trimmed.
        assert!(is_challenge(r#"<html lang="en"><head><link href="/_fs-ch-1T1wmsGaOgGaSxcX/assets/styles.css" rel="stylesheet" /><title>Client Challenge</title></head>"#));
    }

    #[test]
    fn real_pages_are_not_challenges() {
        assert!(!is_challenge(r#"<head><title>Mon article</title><meta property="og:description" content="x"></head>"#));
        assert!(!is_challenge("<head><title>Mon site</title></head><body>rien</body>"));
        assert!(!is_challenge("<p>rien</p>"));
        // A site without OpenGraph behind a bot manager: its regular tag is not a wall.
        for tag in ["https://js.datadome.co/tags.js", "/akam/13/7e2b1c", "/_Incapsula_Resource?SWJIYLWA=1",
            "/cdn-cgi/challenge-platform/scripts/jsd/main.js", "https://client.perimeterx.net/x/main.min.js"] {
            assert!(!is_challenge(&format!(r#"<head><title>Ma boutique</title><script src="{tag}"></script></head>"#)), "{tag}");
        }
        // An article loading an anti-bot script, or titled like one, has a card title: not a challenge.
        assert!(!is_challenge(r#"<head><title>Le Monde</title><script src="https://js.datadome.co/tags.js"></script>
            <meta property="og:title" content="Un article"></head>"#));
        assert!(!is_challenge(r#"<head><title>Just a moment...</title><meta name="twitter:title" content="Chanson"></head>"#));
    }

    #[test]
    fn card_title_and_oembed_link() {
        assert!(has_card_title(r#"<meta property="og:title" content="A">"#));
        assert!(has_card_title(r#"<meta name="twitter:title" content="A">"#));
        assert!(!has_card_title("<title>A</title>"));
        let html = r#"<head><link rel="alternate" type="application/xml+oembed" href="/oembed.xml">
            <link rel="Alternate nofollow" type="Application/JSON+oEmbed" href="/oembed?url=x&amp;format=json"></head>"#;
        assert_eq!(oembed_link(html, &base()).unwrap().as_str(), "https://www.exemple.fr/oembed?url=x&format=json");
        assert_eq!(oembed_link(r#"<link rel="alternate" type="application/json+oembed" href="javascript:x">"#, &base()), None);
        assert_eq!(oembed_link(r#"<link rel="stylesheet" type="application/json+oembed" href="/a">"#, &base()), None);
    }

    #[test]
    fn empty_page_and_truncation() {
        assert_eq!(parse("<p>rien</p>", &base()).title, None);
        let long = "é".repeat(500);
        let meta = parse(&format!("<title>{long}</title><meta name=description content=\"{long}\">"), &base());
        let title = meta.title.unwrap();
        assert_eq!(title.chars().count(), MAX_TITLE_CHARS);
        assert!(title.ends_with('…'));
        assert_eq!(meta.description.unwrap().chars().count(), MAX_DESCRIPTION_CHARS);
    }
}
