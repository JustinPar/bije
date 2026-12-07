//! HTTP client for link previews, guarded against SSRF: it only connects to public IPs on ports 80/443.
//!
//! Names are resolved by `PublicResolver`, which drops non-public addresses, and reqwest connects to the
//! addresses it returns: a name cannot resolve to a public IP for a check and a private one for the
//! connection (DNS rebinding). IP literals skip the resolver, so `check_url` vets them before the request
//! and on every redirect.

use std::{
    net::{IpAddr, Ipv4Addr, Ipv6Addr, SocketAddr},
    sync::Arc,
    time::Duration,
};

use reqwest::{
    dns::{Addrs, Name, Resolve, Resolving},
    header::{ACCEPT, ACCEPT_LANGUAGE, CONTENT_LENGTH, CONTENT_TYPE, USER_AGENT as USER_AGENT_HEADER},
    redirect, Response, Url,
};

use super::parse::is_challenge;

pub const USER_AGENT: &str = "BijeBot/1.0 (+https://bije.pariente.org)";
/// Sent once more when a site refuses `USER_AGENT` (#135): press sites only let through the preview bots
/// they know.
pub const FALLBACK_USER_AGENT: &str = "facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)";
const LANGUAGES: &str = "fr-FR,fr;q=0.9,en;q=0.5";
/// Statuses of anti-bot walls and paywalls (also of outages and rate limits): they trigger the fallback,
/// like a challenge page.
pub const BLOCKED_STATUSES: [u16; 5] = [401, 402, 403, 429, 503];
/// Some heads are big (YouTube: ~760 KiB of scripts before `og:title`); reading stops at `</head>`.
pub const MAX_HTML_BYTES: usize = 2 * 1024 * 1024;
pub const MAX_IMAGE_BYTES: usize = 5 * 1024 * 1024;
pub const MAX_JSON_BYTES: usize = 64 * 1024;
pub const MAX_REDIRECTS: usize = 3;
const TIMEOUT: Duration = Duration::from_secs(5);
const CONNECT_TIMEOUT: Duration = Duration::from_secs(3);
/// Where an HTML page may declare its charset.
const CHARSET_SNIFF_BYTES: usize = 2048;

#[derive(Debug, thiserror::Error)]
pub enum FetchError {
    #[error("blocked url: {0}")]
    Blocked(&'static str),
    #[error("request failed: {0}")]
    Http(#[from] reqwest::Error),
    #[error("http status {0}")]
    Status(u16),
    #[error("unexpected content type: {0}")]
    ContentType(String),
    #[error("response too large")]
    TooLarge,
    /// An anti-bot wall was shown, to `USER_AGENT` or `FALLBACK_USER_AGENT`, and neither got the page.
    #[error("blocked by an anti-bot wall")]
    Challenged,
}

#[derive(Debug, Clone)]
pub struct Page {
    pub final_url: Url,
    pub html: String,
    /// The User-Agent the page answered; its image is fetched with the same one.
    pub user_agent: &'static str,
}

/// True for an address a preview may connect to: not loopback, private, link-local, shared (CGNAT),
/// multicast, broadcast, documentation or reserved. IPv4 inside IPv6 (mapped, well-known NAT64) is judged
/// as IPv4; the other tunnels that embed one (6to4, Teredo, local-use NAT64) are refused whole.
pub fn is_public_ip(ip: IpAddr) -> bool {
    match ip {
        IpAddr::V4(v4) => is_public_v4(v4),
        IpAddr::V6(v6) => is_public_v6(v6),
    }
}

fn is_public_v4(ip: Ipv4Addr) -> bool {
    let [a, b, c, _] = ip.octets();
    !(a == 0                                  // "this network"
        || ip.is_loopback()
        || ip.is_private()
        || ip.is_link_local()
        || (a == 100 && (64..128).contains(&b)) // shared address space (CGNAT)
        || (a == 192 && b == 0 && c == 0)       // IETF protocol assignments
        || ip.is_documentation()
        || (a == 198 && (b == 18 || b == 19))   // benchmarking
        || ip.is_multicast()
        || a >= 240)                            // reserved and broadcast
}

fn is_public_v6(ip: Ipv6Addr) -> bool {
    if let Some(v4) = ip.to_ipv4_mapped() {
        return is_public_v4(v4);
    }
    let s = ip.segments();
    if s[0] == 0x64 && s[1] == 0xff9b && s[2..6] == [0, 0, 0, 0] {
        // NAT64: the IPv4 is in the last 32 bits.
        return is_public_v4(Ipv4Addr::new((s[6] >> 8) as u8, s[6] as u8, (s[7] >> 8) as u8, s[7] as u8));
    }
    !(ip.is_unspecified()
        || ip.is_loopback()
        || ip.is_multicast()
        || (s[0] & 0xfe00) == 0xfc00            // unique local
        || (s[0] & 0xffc0) == 0xfe80            // link-local
        || (s[0] & 0xffc0) == 0xfec0            // site-local (deprecated)
        || (s[0] == 0x2001 && s[1] == 0x0db8)   // documentation
        || (s[0] == 0x3fff && s[1] < 0x1000)    // documentation (3fff::/20)
        || s[0] == 0x2002                       // 6to4: an IPv4 in bits 16-48
        || (s[0] == 0x2001 && s[1] == 0)        // Teredo
        || (s[0] == 0x64 && s[1] == 0xff9b && s[2] == 1) // NAT64 local-use (64:ff9b:1::/48)
        || s[..6] == [0, 0, 0, 0, 0, 0])        // IPv4-compatible (deprecated)
}

/// Scheme `http`/`https`; unless `allow_private`, port 80/443 and, for an IP host, a public IP.
pub fn check_url(url: &Url, allow_private: bool) -> Result<(), FetchError> {
    if !matches!(url.scheme(), "http" | "https") {
        return Err(FetchError::Blocked("scheme"));
    }
    let host = url.host_str().filter(|h| !h.is_empty()).ok_or(FetchError::Blocked("no host"))?;
    if allow_private {
        return Ok(());
    }
    if !matches!(url.port_or_known_default(), Some(80 | 443)) {
        return Err(FetchError::Blocked("port"));
    }
    // IPv6 hosts come bracketed; a parsed URL never gives a domain that reads as an IP.
    let Ok(ip) = host.trim_start_matches('[').trim_end_matches(']').parse::<IpAddr>() else {
        return Ok(());
    };
    if is_public_ip(ip) { Ok(()) } else { Err(FetchError::Blocked("private ip")) }
}

/// Resolves `host`, keeping only public addresses (all of them with `allow_private`). Errors when none is left.
pub async fn lookup(host: &str, allow_private: bool) -> std::io::Result<Vec<SocketAddr>> {
    let addrs: Vec<SocketAddr> = tokio::net::lookup_host((host, 0))
        .await?
        .filter(|a| allow_private || is_public_ip(a.ip()))
        .collect();
    if addrs.is_empty() {
        return Err(std::io::Error::other(format!("{host}: no public address")));
    }
    Ok(addrs)
}

struct PublicResolver {
    allow_private: bool,
}

impl Resolve for PublicResolver {
    fn resolve(&self, name: Name) -> Resolving {
        let allow_private = self.allow_private;
        Box::pin(async move {
            // The connector sets the port from the URL.
            let addrs = lookup(name.as_str(), allow_private).await?;
            Ok(Box::new(addrs.into_iter()) as Addrs)
        })
    }
}

pub struct Fetcher {
    client: reqwest::Client,
    allow_private: bool,
}

impl Fetcher {
    /// `allow_private` lifts the IP and port checks: tests only, to reach a fake site on 127.0.0.1.
    pub fn new(allow_private: bool) -> Fetcher {
        Fetcher::build(allow_private, false)
    }

    /// Like `new`, but a redirect is never followed (it comes back as `Status(3xx)`): for files from a host
    /// that is known in advance (Klipy's), which must not send us elsewhere.
    pub fn without_redirects(allow_private: bool) -> Fetcher {
        Fetcher::build(allow_private, true)
    }

    fn build(allow_private: bool, no_redirects: bool) -> Fetcher {
        let policy = redirect::Policy::custom(move |attempt| {
            if no_redirects {
                return attempt.stop();
            }
            // `previous` holds the original URL plus the redirects already followed.
            if attempt.previous().len() > MAX_REDIRECTS {
                return attempt.error("too many redirects");
            }
            match check_url(attempt.url(), allow_private) {
                Ok(()) => attempt.follow(),
                Err(e) => attempt.error(e.to_string()),
            }
        });
        let client = reqwest::Client::builder()
            .dns_resolver(Arc::new(PublicResolver { allow_private }))
            .redirect(policy)
            .timeout(TIMEOUT)
            .connect_timeout(CONNECT_TIMEOUT)
            .no_proxy()
            .build()
            .expect("link preview http client");
        Fetcher { client, allow_private }
    }

    async fn get(&self, url: &Url, accept: &str, user_agent: &str) -> Result<Response, FetchError> {
        check_url(url, self.allow_private)?;
        let resp = self
            .client
            .get(url.clone())
            .header(USER_AGENT_HEADER, user_agent)
            .header(ACCEPT, accept)
            .header(ACCEPT_LANGUAGE, LANGUAGES)
            .send()
            .await?;
        if !resp.status().is_success() {
            return Err(FetchError::Status(resp.status().as_u16()));
        }
        Ok(resp)
    }

    /// The page at `url`, decoded, up to `</head>`. Only HTML; anything past `MAX_HTML_BYTES` is dropped.
    /// Asked as `USER_AGENT`, then once as `FALLBACK_USER_AGENT` if the site answers a challenge page or a
    /// blocked status. Both refused: `Challenged` if a challenge page was seen, else the second status (an
    /// outage or a rate limit is worth retrying sooner than a wall).
    pub async fn page(&self, url: &Url) -> Result<Page, FetchError> {
        let first = self.page_as(url, USER_AGENT).await;
        if !is_blocked(&first) {
            return first;
        }
        tracing::debug!(url = %url, "link preview blocked, retrying as a known preview bot");
        let second = self.page_as(url, FALLBACK_USER_AGENT).await;
        if !is_blocked(&second) {
            return second;
        }
        match (first, second) {
            (Err(FetchError::Status(_)), Err(status @ FetchError::Status(_))) => Err(status),
            _ => Err(FetchError::Challenged),
        }
    }

    async fn page_as(&self, url: &Url, user_agent: &'static str) -> Result<Page, FetchError> {
        let resp = self.get(url, "text/html,application/xhtml+xml", user_agent).await?;
        let content_type = content_type(&resp);
        let mime = content_type.split(';').next().unwrap_or_default().trim().to_ascii_lowercase();
        if mime != "text/html" && mime != "application/xhtml+xml" {
            return Err(FetchError::ContentType(mime));
        }
        let final_url = resp.url().clone();
        let bytes = read_capped(resp, MAX_HTML_BYTES, Some(b"</head")).await?;
        Ok(Page { final_url, html: decode(&bytes, &content_type), user_agent })
    }

    /// The JSON document at `url` (an oEmbed answer), at most `MAX_JSON_BYTES`, asked as `USER_AGENT`.
    pub async fn json(&self, url: &Url) -> Result<Vec<u8>, FetchError> {
        let resp = self.get(url, "application/json", USER_AGENT).await?;
        read_capped(resp, MAX_JSON_BYTES, None).await
    }

    /// A JSON document of at most `max_bytes`, at exactly `url`: unlike `json`, a redirect is refused and the
    /// type must be JSON, so the document really is the one its URL names (an OAuth client metadata document,
    /// whose `client_id` is its URL).
    pub async fn json_document(&self, url: &Url, max_bytes: usize) -> Result<Vec<u8>, FetchError> {
        let resp = self.get(url, "application/json", USER_AGENT).await?;
        if resp.url() != url {
            return Err(FetchError::Blocked("redirect"));
        }
        let content_type = content_type(&resp).to_ascii_lowercase();
        let mime = content_type.split(';').next().unwrap_or_default().trim().to_string();
        if mime != "application/json" && !mime.ends_with("+json") {
            return Err(FetchError::ContentType(mime));
        }
        read_capped(resp, max_bytes, None).await
    }

    /// The image at `url`: an `image/*` response of at most `MAX_IMAGE_BYTES`.
    pub async fn image(&self, url: &Url, user_agent: &str) -> Result<Vec<u8>, FetchError> {
        self.image_capped(url, user_agent, MAX_IMAGE_BYTES).await
    }

    /// The image at `url`: an `image/*` response of at most `cap` bytes.
    pub async fn image_capped(&self, url: &Url, user_agent: &str, cap: usize) -> Result<Vec<u8>, FetchError> {
        let resp = self.get(url, "image/*", user_agent).await?;
        let content_type = content_type(&resp).to_ascii_lowercase();
        if !content_type.trim_start().starts_with("image/") {
            return Err(FetchError::ContentType(content_type));
        }
        read_capped(resp, cap, None).await
    }
}

fn is_blocked(result: &Result<Page, FetchError>) -> bool {
    match result {
        Ok(page) => is_challenge(&page.html),
        Err(FetchError::Status(code)) => BLOCKED_STATUSES.contains(code),
        Err(_) => false,
    }
}

fn content_type(resp: &Response) -> String {
    resp.headers().get(CONTENT_TYPE).and_then(|v| v.to_str().ok()).unwrap_or_default().to_string()
}

/// Reads the body up to `cap` bytes. With `stop_at` (an HTML page), stops once that ASCII marker is read
/// (case-insensitive) and keeps the first `cap` bytes past the cap; without it (an image), fails past the cap.
async fn read_capped(mut resp: Response, cap: usize, stop_at: Option<&[u8]>) -> Result<Vec<u8>, FetchError> {
    let truncate = stop_at.is_some();
    let announced = resp.headers().get(CONTENT_LENGTH).and_then(|v| v.to_str().ok()?.parse::<usize>().ok());
    if !truncate && announced.is_some_and(|n| n > cap) {
        return Err(FetchError::TooLarge);
    }
    let mut buf = Vec::new();
    while let Some(chunk) = resp.chunk().await? {
        let searched_from = buf.len().saturating_sub(stop_at.map_or(0, <[u8]>::len));
        buf.extend_from_slice(&chunk);
        if let Some(marker) = stop_at {
            if buf[searched_from..].windows(marker.len()).any(|w| w.eq_ignore_ascii_case(marker)) {
                break;
            }
        }
        if buf.len() > cap {
            if !truncate {
                return Err(FetchError::TooLarge);
            }
            buf.truncate(cap);
            break;
        }
    }
    Ok(buf)
}

/// Decodes with the header's charset, else the one declared in the first bytes of the page, else UTF-8
/// (lossy). `iso-8859-1` is read as `windows-1252`, as browsers do.
fn decode(bytes: &[u8], content_type: &str) -> String {
    let sniffed = &bytes[..bytes.len().min(CHARSET_SNIFF_BYTES)];
    let encoding = charset(content_type.as_bytes())
        .or_else(|| charset(sniffed))
        .and_then(|label| encoding_rs::Encoding::for_label(label.as_bytes()))
        .unwrap_or(encoding_rs::UTF_8);
    encoding.decode(bytes).0.into_owned()
}

/// The value after the first `charset=` (any case, optional quotes).
fn charset(text: &[u8]) -> Option<String> {
    let lower = text.to_ascii_lowercase();
    let at = lower.windows(8).position(|w| w == b"charset=")? + 8;
    let value: String = lower[at..]
        .iter()
        .skip_while(|&&b| b == b'"' || b == b'\'')
        .take_while(|&&b| b.is_ascii_alphanumeric() || b"-_:.".contains(&b))
        .map(|&b| b as char)
        .collect();
    (!value.is_empty()).then_some(value)
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicUsize, Ordering};

    use futures::StreamExt;

    use axum::{
        http::{header, StatusCode},
        response::{IntoResponse, Redirect},
        routing::get,
        Router,
    };

    use super::*;

    fn ip(s: &str) -> IpAddr {
        s.parse().unwrap()
    }

    #[test]
    fn public_ips() {
        for refused in [
            "127.0.0.1", "10.1.2.3", "172.16.0.1", "192.168.1.1", "169.254.169.254", "100.64.0.1", "0.0.0.0",
            "224.0.0.1", "255.255.255.255", "::1", "fc00::1", "fe80::1", "::ffff:127.0.0.1", "::", "64:ff9b::a00:1",
            // 6to4, Teredo and NAT64 local-use embed an IPv4 we cannot vet: refused whole.
            "2002:7f00:1::1", "2002:5db8:d822::1", "2001:0:4136:e378:8000:63bf:3fff:fdd2", "64:ff9b:1::a00:1",
            "64:ff9b:1::5db8:d822", "2001:db8::1", "3fff::1",
        ] {
            assert!(!is_public_ip(ip(refused)), "{refused} should be refused");
        }
        for accepted in ["93.184.216.34", "2606:4700::1111", "::ffff:93.184.216.34"] {
            assert!(is_public_ip(ip(accepted)), "{accepted} should be accepted");
        }
    }

    #[test]
    fn url_checks() {
        let ok = |s: &str| check_url(&Url::parse(s).unwrap(), false).is_ok();
        assert!(ok("https://exemple.fr/a"));
        assert!(ok("http://93.184.216.34/"));
        assert!(ok("https://exemple.fr:443/"));
        assert!(!ok("http://127.0.0.1/"));
        assert!(!ok("http://169.254.169.254/latest/meta-data"));
        assert!(!ok("http://[::ffff:127.0.0.1]/"));
        assert!(!ok("http://[::1]/"));
        assert!(!ok("http://exemple.fr:8080/"));
        assert!(!ok("ftp://exemple.fr/"));
        assert!(!ok("file:///etc/passwd"));
        // Tests only: the fake site on 127.0.0.1 and any port.
        assert!(check_url(&Url::parse("http://127.0.0.1:8080/").unwrap(), true).is_ok());
        assert!(check_url(&Url::parse("ftp://127.0.0.1/").unwrap(), true).is_err());
    }

    #[tokio::test]
    async fn resolver_drops_private_addresses() {
        assert!(lookup("localhost", false).await.is_err());
        assert!(!lookup("localhost", true).await.unwrap().is_empty());
    }

    #[test]
    fn charsets() {
        assert_eq!(charset(b"text/html; charset=ISO-8859-1").as_deref(), Some("iso-8859-1"));
        assert_eq!(charset(b"<meta charset=\"windows-1252\">").as_deref(), Some("windows-1252"));
        assert_eq!(charset(b"text/html"), None);
        // 0x92 is a right quote in windows-1252, 0xE9 an é in both.
        assert_eq!(decode(b"l\x92\xe9t\xe9 \x80", "text/html; charset=iso-8859-1"), "l\u{2019}été €");
        assert_eq!(decode(b"<meta charset=windows-1252>\xe9", "text/html"), "<meta charset=windows-1252>é");
        assert_eq!(decode("été".as_bytes(), "text/html"), "été");
    }

    /// A fake site on 127.0.0.1; returns its base URL and a request counter.
    async fn fake_site() -> (String, Arc<AtomicUsize>) {
        let hits = Arc::new(AtomicUsize::new(0));
        let counter = hits.clone();
        let html = |body: &'static [u8], ct: &'static str| move || async move { ([(header::CONTENT_TYPE, ct)], body) };
        let app = Router::new()
            .route("/page", get(html(b"<title>Bonjour</title>", "text/html; charset=utf-8")))
            .route("/latin", get(html(b"<title>\xc9t\xe9 \x96 caf\xe9</title>", "text/html; charset=windows-1252")))
            .route("/pdf", get(html(b"%PDF-1.4", "application/pdf")))
            .route("/big", get(|| async { ([(header::CONTENT_TYPE, "text/html")], vec![b'a'; MAX_HTML_BYTES * 2]) }))
            .route("/early-head", get(|| async {
                // The head, then far more body than MAX_HTML_BYTES, in small delayed chunks.
                let head = futures::stream::once(async { Ok::<_, std::io::Error>(bytes::Bytes::from_static(b"<html><HEAD><title>Vite</title></Head><body>")) });
                let body = futures::stream::iter(0..256).then(|_| async {
                    tokio::time::sleep(Duration::from_millis(1)).await;
                    Ok(bytes::Bytes::from(vec![b'a'; 16 * 1024]))
                });
                ([(header::CONTENT_TYPE, "text/html")], axum::body::Body::from_stream(head.chain(body)))
            }))
            .route("/huge.png", get(|| async { ([(header::CONTENT_TYPE, "image/png")], vec![0u8; MAX_IMAGE_BYTES + 1]) }))
            .route("/img.png", get(html(b"\x89PNG", "image/png")))
            .route("/client.json", get(html(b"{\"client_id\":1}", "application/json; charset=utf-8")))
            .route("/to-client", get(|| async { Redirect::temporary("/client.json") }))
            .route("/missing", get(|| async { StatusCode::NOT_FOUND.into_response() }))
            .route("/to-ftp", get(|| async { Redirect::temporary("ftp://127.0.0.1/x") }))
            .route("/r1", get(|| async { Redirect::temporary("/r2") }))
            .route("/r2", get(|| async { Redirect::temporary("/r3") }))
            .route("/r3", get(|| async { Redirect::temporary("/page") }))
            .route("/r0", get(|| async { Redirect::temporary("/r1") }))
            .layer(axum::middleware::from_fn(move |req, next: axum::middleware::Next| {
                counter.fetch_add(1, Ordering::SeqCst);
                async move { next.run(req).await }
            }));
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
        (format!("http://{addr}"), hits)
    }

    fn url(base: &str, path: &str) -> Url {
        Url::parse(&format!("{base}{path}")).unwrap()
    }

    #[tokio::test]
    async fn fetches_only_what_it_should() {
        let (base, hits) = fake_site().await;
        // Without allow_private, the fake site is never contacted.
        assert!(matches!(Fetcher::new(false).page(&url(&base, "/page")).await, Err(FetchError::Blocked(_))));
        assert_eq!(hits.load(Ordering::SeqCst), 0);

        let f = Fetcher::new(true);
        let page = f.page(&url(&base, "/page")).await.unwrap();
        assert_eq!(page.html, "<title>Bonjour</title>");
        assert_eq!(f.page(&url(&base, "/latin")).await.unwrap().html, "<title>Été – café</title>");
        assert_eq!(f.page(&url(&base, "/big")).await.unwrap().html.len(), MAX_HTML_BYTES);
        // Reading stops at `</head` (any case): the 4 MiB body after it is not read.
        let early = f.page(&url(&base, "/early-head")).await.unwrap().html;
        assert!(early.to_ascii_lowercase().contains("</head>"), "{early}");
        assert!(early.len() < 64 * 1024, "read {} bytes past the head", early.len());
        assert!(matches!(f.page(&url(&base, "/pdf")).await, Err(FetchError::ContentType(_))));
        assert!(matches!(f.page(&url(&base, "/missing")).await, Err(FetchError::Status(404))));
        assert!(matches!(f.page(&url(&base, "/img.png")).await, Err(FetchError::ContentType(_))));

        // Redirects: 3 followed, not 4, never to another scheme.
        assert_eq!(f.page(&url(&base, "/r1")).await.unwrap().final_url, url(&base, "/page"));
        assert!(f.page(&url(&base, "/r0")).await.is_err());
        assert!(f.page(&url(&base, "/to-ftp")).await.is_err());

        assert_eq!(f.json_document(&url(&base, "/client.json"), 1024).await.unwrap(), b"{\"client_id\":1}");
        assert!(matches!(f.json_document(&url(&base, "/client.json"), 4).await, Err(FetchError::TooLarge)));
        assert!(matches!(f.json_document(&url(&base, "/page"), 1024).await, Err(FetchError::ContentType(_))));
        assert!(matches!(f.json_document(&url(&base, "/to-client"), 1024).await, Err(FetchError::Blocked("redirect"))));

        assert_eq!(f.image(&url(&base, "/img.png"), USER_AGENT).await.unwrap(), b"\x89PNG");
        assert!(matches!(f.image(&url(&base, "/huge.png"), USER_AGENT).await, Err(FetchError::TooLarge)));
        assert!(matches!(f.image(&url(&base, "/page"), USER_AGENT).await, Err(FetchError::ContentType(_))));
        // A caller's own cap (GIF previews: 2 MB; GIF files: 15 MB).
        assert_eq!(f.image_capped(&url(&base, "/img.png"), USER_AGENT, 4).await.unwrap(), b"\x89PNG");
        assert!(matches!(f.image_capped(&url(&base, "/img.png"), USER_AGENT, 3).await, Err(FetchError::TooLarge)));
    }

    const CHALLENGE: &str = "<html><head><title>Client Challenge</title></head>";
    const ARTICLE: &str = r#"<head><meta property="og:title" content="Article"></head>"#;

    /// A press site: `/wall` shows a challenge to anyone but the fallback bot, `/paywall` answers 402 to
    /// anyone but it, `/fortress` challenges everyone, `/open` serves everyone. Returns its base URL and
    /// the User-Agent and Accept-Language of each request.
    async fn press_site() -> (String, Arc<std::sync::Mutex<Vec<(String, String)>>>) {
        let seen = Arc::new(std::sync::Mutex::new(Vec::new()));
        let log = seen.clone();
        let is_fallback = |h: &axum::http::HeaderMap| h.get(header::USER_AGENT).is_some_and(|v| v == FALLBACK_USER_AGENT);
        let page = |body: &'static str| ([(header::CONTENT_TYPE, "text/html")], body).into_response();
        let app = Router::new()
            .route("/wall", get(move |h: axum::http::HeaderMap| async move { page(if is_fallback(&h) { ARTICLE } else { CHALLENGE }) }))
            .route("/paywall", get(move |h: axum::http::HeaderMap| async move {
                if is_fallback(&h) { page(ARTICLE) } else { StatusCode::PAYMENT_REQUIRED.into_response() }
            }))
            .route("/fortress", get(move || async move { page(CHALLENGE) }))
            .route("/gone", get(|| async { StatusCode::FORBIDDEN.into_response() }))
            .route("/half-wall", get(move |h: axum::http::HeaderMap| async move {
                if is_fallback(&h) { StatusCode::FORBIDDEN.into_response() } else { page(CHALLENGE) }
            }))
            .route("/open", get(move || async move { page(ARTICLE) }))
            .route("/img.png", get(|| async { ([(header::CONTENT_TYPE, "image/png")], &b"\x89PNG"[..]) }))
            .layer(axum::middleware::from_fn(move |req: axum::extract::Request, next: axum::middleware::Next| {
                let header = |name| req.headers().get(name).and_then(|v| v.to_str().ok()).unwrap_or_default().to_string();
                log.lock().unwrap().push((header(header::USER_AGENT), header(header::ACCEPT_LANGUAGE)));
                async move { next.run(req).await }
            }));
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
        (format!("http://{addr}"), seen)
    }

    #[tokio::test]
    async fn a_blocked_page_is_asked_once_more_as_a_known_preview_bot() {
        let (base, seen) = press_site().await;
        let f = Fetcher::new(true);
        let agents = |seen: &std::sync::Mutex<Vec<(String, String)>>| {
            seen.lock().unwrap().drain(..).map(|(ua, _)| ua).collect::<Vec<_>>()
        };

        let open = f.page(&url(&base, "/open")).await.unwrap();
        assert_eq!(open.user_agent, USER_AGENT);
        assert_eq!(seen.lock().unwrap()[0].1, LANGUAGES);
        assert_eq!(agents(&seen), [USER_AGENT]);

        for path in ["/wall", "/paywall"] {
            let page = f.page(&url(&base, path)).await.unwrap();
            assert_eq!(page.html, ARTICLE, "{path}");
            assert_eq!(page.user_agent, FALLBACK_USER_AGENT);
            assert_eq!(agents(&seen), [USER_AGENT, FALLBACK_USER_AGENT], "{path}");
        }

        for path in ["/fortress", "/half-wall"] {
            assert!(matches!(f.page(&url(&base, path)).await, Err(FetchError::Challenged)), "{path}");
            assert_eq!(agents(&seen).len(), 2, "{path}");
        }
        // Refused twice by status only: no wall was seen, the status is reported (and retried sooner).
        assert!(matches!(f.page(&url(&base, "/gone")).await, Err(FetchError::Status(403))));
        assert_eq!(agents(&seen).len(), 2);

        // The image goes with the page's User-Agent.
        f.image(&url(&base, "/img.png"), FALLBACK_USER_AGENT).await.unwrap();
        assert_eq!(agents(&seen), [FALLBACK_USER_AGENT]);
    }
}
