//! Who is asking: an OAuth client, known by its metadata document (CIMD: the `client_id` is the document's
//! https URL) or by its registration (`POST /oauth/register`), and where it may send the user back.

use std::time::{Duration, Instant};

use reqwest::Url;
use serde::Deserialize;
use sqlx::PgPool;

use super::{OAuthState, CLIENT_PREFIX};

/// A metadata document is a few hundred bytes (the draft recommends at most 5 KB).
pub const MAX_DOCUMENT_BYTES: usize = 10 * 1024;
pub const DOCUMENT_CACHE: Duration = Duration::from_secs(10 * 60);
pub const MAX_REDIRECT_URIS: usize = 10;
pub const MAX_REDIRECT_URI_CHARS: usize = 512;
pub const MAX_CLIENT_NAME_CHARS: usize = 60;
pub const DEFAULT_CLIENT_NAME: &str = "Client MCP";

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ClientInfo {
    pub id: String,
    /// Self-declared and cleaned (`clean_name`): shown on the consent page and in the device list.
    pub name: String,
    pub redirect_uris: Vec<String>,
    /// The host serving the metadata document, which vouches for the client; None for a registered
    /// client, which anyone can create under any name.
    pub verified_host: Option<String>,
}

/// Removes control and bidirectional characters (a name could otherwise reorder the text around it),
/// trims, and caps the length. Empty: `DEFAULT_CLIENT_NAME`.
pub fn clean_name(name: &str) -> String {
    let cleaned: String = name
        .chars()
        .filter(|c| !c.is_control() && !matches!(c, '\u{200e}' | '\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}'))
        .collect();
    let cleaned: String = cleaned.trim().chars().take(MAX_CLIENT_NAME_CHARS).collect();
    let cleaned = cleaned.trim_end().to_string();
    if cleaned.is_empty() { DEFAULT_CLIENT_NAME.to_string() } else { cleaned }
}

fn is_loopback_host(url: &Url) -> bool {
    matches!(url.host_str(), Some("localhost" | "127.0.0.1" | "[::1]"))
}

/// Schemes that hand their URL to a web browser (Safari, Chrome, Edge, Firefox… on iOS, Android intents): the
/// code would reach a site while the consent page names an installed app.
fn opens_a_browser(scheme: &str) -> bool {
    const BROWSERS: [&str; 11] =
        ["x-safari", "googlechrome", "chrome", "microsoft-edge", "edge", "firefox", "opera", "brave", "duckduckgo", "intent", "x-web-search"];
    scheme.contains("http") || BROWSERS.iter().any(|b| scheme.starts_with(b))
}

/// Where a client may receive its code: `https` anywhere, `http` only on this machine (an agent listening
/// on localhost), or a private-use scheme of a native app (`cursor://…`). Never a fragment, never a scheme
/// a browser would run or read locally, never one that opens a browser.
pub fn validate_redirect_uri(uri: &str) -> Result<Url, &'static str> {
    if uri.chars().count() > MAX_REDIRECT_URI_CHARS {
        return Err("redirect_uri is too long");
    }
    let url = Url::parse(uri).map_err(|_| "redirect_uri is not an absolute URL")?;
    if url.fragment().is_some() {
        return Err("redirect_uri must not have a fragment");
    }
    match url.scheme() {
        "https" => {}
        "http" if is_loopback_host(&url) => {}
        "http" => return Err("an http redirect_uri must be on localhost"),
        "javascript" | "data" | "file" | "about" | "blob" | "vbscript" | "ws" | "wss" | "ftp" | "mailto" => {
            return Err("redirect_uri scheme not allowed")
        }
        scheme if opens_a_browser(scheme) => return Err("redirect_uri scheme opens a browser: use https"),
        _ => {}
    }
    Ok(url)
}

/// Exact match, except that a loopback `http` URI may use any port (RFC 8252 §7.3: a native app listens
/// on the port it gets).
pub fn redirect_uri_matches(registered: &[String], presented: &str) -> bool {
    if registered.iter().any(|r| r == presented) {
        return true;
    }
    let Ok(presented) = Url::parse(presented) else { return false };
    if presented.scheme() != "http" || !is_loopback_host(&presented) {
        return false;
    }
    registered.iter().filter_map(|r| Url::parse(r).ok()).any(|r| {
        r.scheme() == "http"
            && r.host_str() == presented.host_str()
            && r.path() == presented.path()
            && r.query() == presented.query()
            && r.username() == presented.username()
            && r.password() == presented.password()
    })
}

#[derive(Deserialize)]
struct Document {
    client_id: String,
    client_name: Option<String>,
    redirect_uris: Vec<String>,
    token_endpoint_auth_method: Option<String>,
}

/// A client metadata document URL as CIMD wants it: https (http in tests), a path, no fragment, no
/// credentials, no dot segments.
fn document_url(client_id: &str, allow_insecure: bool) -> Result<Url, String> {
    let url = Url::parse(client_id).map_err(|_| "client_id is not a valid URL".to_string())?;
    let scheme_ok = url.scheme() == "https" || (allow_insecure && url.scheme() == "http");
    if !scheme_ok {
        return Err("a client_id URL must use https".into());
    }
    if url.path().is_empty() || url.path() == "/" {
        return Err("a client_id URL must have a path".into());
    }
    if url.fragment().is_some() || !url.username().is_empty() || url.password().is_some() {
        return Err("a client_id URL must not have a fragment or credentials".into());
    }
    if client_id.contains("/./") || client_id.contains("/../") || client_id.ends_with("/.") || client_id.ends_with("/..") {
        return Err("a client_id URL must not have dot segments".into());
    }
    Ok(url)
}

/// Checks a fetched document against its URL and keeps what the server needs.
fn parse_document(client_id: &str, url: &Url, bytes: &[u8]) -> Result<ClientInfo, String> {
    let doc: Document = serde_json::from_slice(bytes).map_err(|e| format!("the client metadata document is invalid: {e}"))?;
    if doc.client_id != client_id {
        return Err("the client metadata document names another client_id".into());
    }
    if matches!(doc.token_endpoint_auth_method.as_deref(), Some("client_secret_basic" | "client_secret_post" | "client_secret_jwt")) {
        return Err("a client metadata document cannot use a shared secret".into());
    }
    if doc.redirect_uris.is_empty() || doc.redirect_uris.len() > MAX_REDIRECT_URIS {
        return Err(format!("the client metadata document must list 1 to {MAX_REDIRECT_URIS} redirect_uris"));
    }
    for uri in &doc.redirect_uris {
        validate_redirect_uri(uri).map_err(|e| format!("{e}: {uri}"))?;
    }
    Ok(ClientInfo {
        id: client_id.to_string(),
        name: clean_name(doc.client_name.as_deref().unwrap_or_default()),
        redirect_uris: doc.redirect_uris,
        verified_host: url.host_str().map(str::to_string),
    })
}

impl OAuthState {
    /// The client named by `client_id`, or why it cannot be used (shown to the user, never sent to the
    /// client's redirect_uri, which is not trusted yet).
    pub async fn resolve(&self, db: &PgPool, client_id: &str) -> Result<ClientInfo, String> {
        if client_id.starts_with(CLIENT_PREFIX) {
            let row: Option<(String, Vec<String>)> =
                sqlx::query_as("SELECT client_name, redirect_uris FROM oauth_clients WHERE id = $1")
                    .bind(client_id)
                    .fetch_optional(db)
                    .await
                    .map_err(|e| {
                        tracing::error!(error = %e, "oauth client lookup failed");
                        "internal error".to_string()
                    })?;
            let (name, redirect_uris) = row.ok_or_else(|| "unknown client_id".to_string())?;
            return Ok(ClientInfo { id: client_id.to_string(), name, redirect_uris, verified_host: None });
        }
        if !client_id.starts_with("https://") && !client_id.starts_with("http://") {
            return Err("unknown client_id".into());
        }
        if let Some((at, info)) = self.documents.lock().unwrap().get(client_id) {
            if at.elapsed() < DOCUMENT_CACHE {
                return Ok(info.clone());
            }
        }
        let url = document_url(client_id, self.allow_insecure)?;
        let bytes = self.fetcher.json_document(&url, MAX_DOCUMENT_BYTES).await.map_err(|e| {
            tracing::info!(client_id, error = %e, "client metadata document not fetched");
            format!("the client metadata document could not be fetched ({e})")
        })?;
        let info = parse_document(client_id, &url, &bytes)?;
        let mut documents = self.documents.lock().unwrap();
        documents.retain(|_, (at, _)| at.elapsed() < DOCUMENT_CACHE);
        documents.insert(client_id.to_string(), (Instant::now(), info.clone()));
        Ok(info)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn redirect_uris() {
        for ok in [
            "https://claude.ai/api/mcp/auth_callback",
            "http://localhost:33418/callback",
            "http://127.0.0.1/cb",
            "http://[::1]:8080/cb",
            "cursor://anysphere.cursor-retrieval/oauth/callback",
            "com.example.app:/oauth2redirect",
        ] {
            assert!(validate_redirect_uri(ok).is_ok(), "{ok} should be accepted");
        }
        for refused in [
            "javascript:alert(1)",
            "data:text/html,hi",
            "file:///etc/passwd",
            "http://evil.example/cb",
            "https://claude.ai/cb#frag",
            "/relative",
            "wss://x.example/cb",
            // A browser would open evil.example while the page names an app (x-safari-https).
            "x-safari-https://evil.example/cb",
            "googlechromes://evil.example/cb",
            "microsoft-edge:https://evil.example/cb",
            "firefox://open-url?url=https://evil.example/cb",
            "intent://evil.example/cb#Intent;scheme=https;end",
            "opera-http://evil.example/cb",
        ] {
            assert!(validate_redirect_uri(refused).is_err(), "{refused} should be refused");
        }
        assert!(validate_redirect_uri(&format!("https://a.example/{}", "x".repeat(600))).is_err());
    }

    #[test]
    fn redirect_matching_is_exact_except_the_loopback_port() {
        let registered = vec!["https://claude.ai/cb".to_string(), "http://127.0.0.1:1234/callback".to_string()];
        assert!(redirect_uri_matches(&registered, "https://claude.ai/cb"));
        assert!(!redirect_uri_matches(&registered, "https://claude.ai/cb/"));
        assert!(!redirect_uri_matches(&registered, "https://claude.ai/cb?x=1"));
        assert!(!redirect_uri_matches(&registered, "https://claude.ai:8443/cb"));
        assert!(redirect_uri_matches(&registered, "http://127.0.0.1:5555/callback"));
        assert!(redirect_uri_matches(&registered, "http://127.0.0.1/callback"));
        assert!(!redirect_uri_matches(&registered, "http://127.0.0.1:5555/other"));
        assert!(!redirect_uri_matches(&registered, "http://localhost:5555/callback"));
    }

    #[test]
    fn names_are_cleaned() {
        assert_eq!(clean_name("  Claude  "), "Claude");
        assert_eq!(clean_name("Cla\u{202e}ude\n"), "Claude");
        assert_eq!(clean_name(""), DEFAULT_CLIENT_NAME);
        assert_eq!(clean_name(&"a".repeat(100)).chars().count(), MAX_CLIENT_NAME_CHARS);
    }

    #[test]
    fn document_urls() {
        assert!(document_url("https://claude.ai/oauth/mcp-oauth-client-metadata", false).is_ok());
        assert!(document_url("http://claude.ai/client.json", false).is_err());
        assert!(document_url("http://127.0.0.1:9/client.json", true).is_ok());
        assert!(document_url("https://claude.ai", false).is_err());
        assert!(document_url("https://claude.ai/", false).is_err());
        assert!(document_url("https://claude.ai/a#b", false).is_err());
        assert!(document_url("https://u:p@claude.ai/a", false).is_err());
        assert!(document_url("https://claude.ai/a/../b", false).is_err());
    }

    #[test]
    fn documents() {
        let id = "https://app.example/client.json";
        let url = Url::parse(id).unwrap();
        let doc = |body: serde_json::Value| parse_document(id, &url, body.to_string().as_bytes());
        let info = doc(serde_json::json!({ "client_id": id, "client_name": "Exemple", "redirect_uris": ["https://app.example/cb"] })).unwrap();
        assert_eq!(info.name, "Exemple");
        assert_eq!(info.verified_host.as_deref(), Some("app.example"));
        assert!(doc(serde_json::json!({ "client_id": "https://other.example/c.json", "redirect_uris": ["https://app.example/cb"] })).is_err());
        assert!(doc(serde_json::json!({ "client_id": id, "redirect_uris": [] })).is_err());
        assert!(doc(serde_json::json!({ "client_id": id, "redirect_uris": ["javascript:x"] })).is_err());
        assert!(doc(serde_json::json!({ "client_id": id, "redirect_uris": ["https://a.example/cb"], "token_endpoint_auth_method": "client_secret_basic" })).is_err());
        assert!(doc(serde_json::json!({ "redirect_uris": ["https://a.example/cb"] })).is_err());
    }
}
