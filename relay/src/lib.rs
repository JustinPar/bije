//! The push relay (#13, docs/superpowers/specs/2026-12-27-push-relay-design.md): every Bije server sends its
//! notifications here, sealed for the device; the relay, which holds the app's Apple and Google keys, wraps them in
//! an APNs or FCM notification and sends it. It has no database and never sees what a notification says.
//!
//! - `POST /v1/servers` `{public_url, nonce}`: the relay checks that `<public_url>/.well-known/bije-relay/<nonce>`
//!   answers the nonce, then gives a server token (`token.rs`).
//! - `POST /v1/push` (`Authorization: Bearer <server token>`): one notification.
//! - `GET /health`.
//!
//! Logs hold the server, the platform and the result, never a token's or a payload's contents.

pub mod config;
pub mod limit;
pub mod net;
pub mod token;

use std::{
    net::{IpAddr, SocketAddr},
    sync::Arc,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use axum::{
    extract::{ConnectInfo, DefaultBodyLimit, State},
    http::{HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::{get, post},
    Json, Router,
};
use base64::{engine::general_purpose::STANDARD, Engine};
use bije_push::{
    apns::{ApnsMessage, ApnsPushType},
    fcm::FcmMessage,
    ApnsTransport, FcmTransport, SendError,
};
use serde::Deserialize;
use serde_json::{json, Value};

pub use config::Config;
use limit::Limiter;
use token::{Claims, Signer};

/// The sealed content, in base64: at most this many characters (APNs takes 4 KB in all).
pub const PAYLOAD_MAX_CHARS: usize = 3072;
/// `key_id`: the device's short name for its key pair.
pub const KEY_ID_MAX_CHARS: usize = 32;
/// The text Apple shows when the app's notification extension could not run.
pub const FALLBACK_BODY: &str = "Nouveau message";
/// An APNs device token: hexadecimal, this many characters (32 bytes today, up to 100 bytes announced by Apple).
const APNS_TOKEN_CHARS: std::ops::RangeInclusive<usize> = 64..=200;
/// An FCM registration token: about 160 characters today.
const FCM_TOKEN_MAX_CHARS: usize = 512;
const COLLAPSE_ID_MAX_BYTES: usize = 64;
/// Registrations a minute: per server (it registers once, then again when its token is refused), per calling address,
/// and in all (each one makes the relay call an address).
const REGISTER_PER_SERVER: u32 = 6;
const REGISTER_PER_IP: u32 = 10;
const REGISTER_GLOBAL: u32 = 120;

/// Who sends: one transport per platform the relay has keys for.
#[derive(Clone, Default)]
pub struct Senders {
    pub apns: Option<Arc<dyn ApnsTransport>>,
    pub apns_sandbox: Option<Arc<dyn ApnsTransport>>,
    pub fcm: Option<Arc<dyn FcmTransport>>,
}

#[derive(Clone)]
pub struct RelayState {
    config: Arc<Config>,
    senders: Senders,
    signer: Arc<Signer>,
    http: reqwest::Client,
    push_limit: Arc<Limiter>,
    device_limit: Arc<Limiter>,
    register_limit: Arc<Limiter>,
    register_ip_limit: Arc<Limiter>,
    register_global: Arc<Limiter>,
}

impl RelayState {
    pub fn new(config: Config, senders: Senders) -> anyhow::Result<Self> {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(10))
            .redirect(reqwest::redirect::Policy::none())
            // Public addresses only, checked when connecting (`net.rs`); no proxy, which would resolve the names itself.
            .dns_resolver(net::PublicResolver::shared(config.allow_http))
            .no_proxy()
            .user_agent("bije-relay")
            .build()?;
        Ok(Self {
            signer: Arc::new(Signer::new(config.secret.as_bytes())),
            push_limit: Arc::new(Limiter::per_minute(config.rate_per_minute)),
            device_limit: Arc::new(Limiter::per_minute(config.device_rate_per_minute)),
            register_limit: Arc::new(Limiter::per_minute(REGISTER_PER_SERVER)),
            register_ip_limit: Arc::new(Limiter::per_minute(REGISTER_PER_IP)),
            register_global: Arc::new(Limiter::per_minute(REGISTER_GLOBAL)),
            config: Arc::new(config),
            senders,
            http,
        })
    }
}

/// The relay's routes. Serve them with `into_make_service_with_connect_info::<SocketAddr>()`: registrations are
/// limited per calling address.
pub fn router(state: RelayState) -> Router {
    Router::new()
        .route("/health", get(health))
        .route("/v1/servers", post(register))
        .route("/v1/push", post(push))
        .layer(DefaultBodyLimit::max(16 * 1024))
        .with_state(state)
}

/// An error answer: `{"error": code, "message": text}`.
pub struct RelayError {
    status: StatusCode,
    code: &'static str,
    message: String,
}

impl RelayError {
    fn new(status: StatusCode, code: &'static str, message: impl Into<String>) -> Self {
        Self { status, code, message: message.into() }
    }
    fn bad_request(message: impl Into<String>) -> Self {
        Self::new(StatusCode::BAD_REQUEST, "bad_request", message)
    }
}

impl IntoResponse for RelayError {
    fn into_response(self) -> Response {
        (self.status, Json(json!({ "error": self.code, "message": self.message }))).into_response()
    }
}

fn now_secs() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap_or_default().as_secs()
}

async fn health(State(state): State<RelayState>) -> Json<Value> {
    Json(json!({
        "status": "ok",
        "apns": state.senders.apns.is_some(),
        "apns_sandbox": state.senders.apns_sandbox.is_some(),
        "fcm": state.senders.fcm.is_some(),
        "version": option_env!("BIJE_BUILD_ID").unwrap_or("dev"),
    }))
}

#[derive(Deserialize)]
struct RegisterReq {
    public_url: String,
    nonce: String,
}

/// The server's address as the relay knows it: `https://host`, the host in lowercase without its final `.`. No path,
/// no port other than 443 (with `allow_http`, tests and local trials: `http://` and any port).
pub fn normalize_public_url(raw: &str, allow_http: bool) -> Result<String, String> {
    let mut url = reqwest::Url::parse(raw.trim()).map_err(|_| "public_url is not an address".to_string())?;
    let scheme_ok = url.scheme() == "https" || (allow_http && url.scheme() == "http");
    if !scheme_ok {
        return Err("public_url must be https".into());
    }
    if url.host_str().is_none() || !url.username().is_empty() || url.password().is_some() || url.query().is_some() || url.fragment().is_some() {
        return Err("public_url must be a plain https address".into());
    }
    if url.path() != "/" {
        return Err("public_url must have no path".into());
    }
    if url.port().is_some() && !allow_http {
        return Err("public_url must use port 443".into());
    }
    let host = config::normalize_host(url.host_str().unwrap_or_default());
    if host.is_empty() {
        return Err("public_url has no host".into());
    }
    url.set_host(Some(&host)).map_err(|_| "public_url has an invalid host".to_string())?;
    Ok(url.as_str().trim_end_matches('/').to_string())
}

/// What the limits count a server by: its normalized host, with its port if any (tests only: `allow_http`).
pub fn server_key(server: &str) -> String {
    let url = reqwest::Url::parse(server).ok();
    let host = config::host_of(server).unwrap_or_else(|| server.to_lowercase());
    match url.and_then(|u| u.port()) {
        Some(port) => format!("{host}:{port}"),
        None => host,
    }
}

/// The caller's address: the last hop of `X-Forwarded-For` behind a trusted proxy (`RELAY_TRUST_PROXY`), else the
/// connection's.
fn client_ip(headers: &HeaderMap, peer: Option<SocketAddr>, trust_proxy: bool) -> Option<IpAddr> {
    if trust_proxy {
        let forwarded = headers
            .get_all("x-forwarded-for")
            .iter()
            .filter_map(|v| v.to_str().ok())
            .flat_map(|v| v.split(','))
            .filter_map(|ip| ip.trim().parse::<IpAddr>().ok())
            .next_back();
        if forwarded.is_some() {
            return forwarded;
        }
    }
    peer.map(|p| p.ip())
}

fn valid_nonce(nonce: &str) -> bool {
    (16..=128).contains(&nonce.len()) && nonce.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

/// Calls `<server>/.well-known/bije-relay/<nonce>`: it must answer 200 with the nonce. Only at a public address: a
/// literal IP is checked here, a name by the resolver (`net.rs`).
async fn challenge(state: &RelayState, server: &str, nonce: &str) -> Result<(), String> {
    let literal_ip = reqwest::Url::parse(server)
        .ok()
        .and_then(|u| u.host_str().and_then(|h| h.trim_start_matches('[').trim_end_matches(']').parse::<IpAddr>().ok()));
    if literal_ip.is_some_and(|ip| !state.config.allow_http && !net::is_public_ip(ip)) {
        return Err("not a public address".into());
    }
    let mut resp = state
        .http
        .get(format!("{server}/.well-known/bije-relay/{nonce}"))
        .send()
        .await
        .map_err(|e| format!("challenge request failed: {:?}", e.without_url()))?;
    if resp.status() != reqwest::StatusCode::OK {
        return Err(format!("challenge answered {}", resp.status().as_u16()));
    }
    let mut body = Vec::new();
    while let Some(chunk) = resp.chunk().await.map_err(|e| format!("challenge body: {}", e.without_url()))? {
        body.extend_from_slice(&chunk);
        if body.len() > 1024 {
            return Err("challenge answer too long".into());
        }
    }
    if String::from_utf8_lossy(&body).trim() == nonce {
        Ok(())
    } else {
        Err("challenge answered something else than the nonce".into())
    }
}

async fn register(
    State(state): State<RelayState>,
    peer: Option<axum::Extension<ConnectInfo<SocketAddr>>>,
    headers: HeaderMap,
    body: Result<Json<RegisterReq>, axum::extract::rejection::JsonRejection>,
) -> Result<Json<Value>, RelayError> {
    let Json(req) = body.map_err(|e| RelayError::bad_request(e.body_text()))?;
    let server = normalize_public_url(&req.public_url, state.config.allow_http).map_err(RelayError::bad_request)?;
    if !valid_nonce(&req.nonce) {
        return Err(RelayError::bad_request("nonce must be 16 to 128 characters among A-Z a-z 0-9 - _"));
    }
    if state.config.is_denied(&server) {
        tracing::warn!(%server, result = "denied", "register");
        return Err(RelayError::new(StatusCode::FORBIDDEN, "server_denied", "this server may not use the relay"));
    }
    let ip = client_ip(&headers, peer.map(|axum::Extension(ConnectInfo(p))| p), state.config.trust_proxy);
    let ip_key = ip.map_or_else(|| "unknown".to_string(), |ip| ip.to_string());
    // Per caller first: one address asking for many servers does not use up everyone's registrations.
    if !state.register_ip_limit.allow(&ip_key) || !state.register_global.allow("*") || !state.register_limit.allow(&server_key(&server)) {
        tracing::warn!(%server, ip = %ip_key, result = "rate_limited", "register");
        return Err(RelayError::new(StatusCode::TOO_MANY_REQUESTS, "rate_limited", "too many registrations, try again later"));
    }
    if let Err(reason) = challenge(&state, &server, &req.nonce).await {
        // The reason stays in the logs: the caller is not told what the relay can or cannot reach.
        tracing::warn!(%server, ip = %ip_key, result = "challenge_failed", %reason, "register");
        return Err(RelayError::new(
            StatusCode::FORBIDDEN,
            "challenge_failed",
            "the server did not answer the challenge at <public_url>/.well-known/bije-relay/<nonce>",
        ));
    }
    let iat = now_secs();
    let token = state.signer.sign(&Claims { server: server.clone(), iat });
    tracing::info!(%server, result = "registered", "register");
    Ok(Json(json!({ "token": token, "server": server, "issued_at": iat })))
}

#[derive(Deserialize, Clone, Copy, PartialEq, Eq, Debug)]
#[serde(rename_all = "snake_case")]
enum Platform {
    Apns,
    ApnsSandbox,
    Fcm,
}

impl Platform {
    fn as_str(self) -> &'static str {
        match self {
            Platform::Apns => "apns",
            Platform::ApnsSandbox => "apns_sandbox",
            Platform::Fcm => "fcm",
        }
    }
}

#[derive(Deserialize, Clone, Copy, PartialEq, Eq, Debug, Default)]
#[serde(rename_all = "snake_case")]
enum Kind {
    /// Shown: the app's extension (iPhone, Mac) or service (Android) decrypts it and shows the real text.
    #[default]
    Message,
    /// Wakes the app, shows nothing (a read elsewhere: the badge).
    Silent,
}

#[derive(Deserialize, Clone, Copy, PartialEq, Eq, Debug)]
#[serde(rename_all = "snake_case")]
enum PushPriority {
    High,
    Normal,
}

#[derive(Deserialize)]
struct PushReq {
    platform: Platform,
    token: String,
    key_id: String,
    payload: String,
    #[serde(default)]
    kind: Kind,
    #[serde(default)]
    collapse_id: Option<String>,
    #[serde(default)]
    priority: Option<PushPriority>,
}

/// An APNs token is hexadecimal, 64 to 200 characters; an FCM one 1 to 512 visible ASCII characters.
fn valid_device_token(platform: Platform, token: &str) -> bool {
    match platform {
        Platform::Apns | Platform::ApnsSandbox => APNS_TOKEN_CHARS.contains(&token.len()) && token.bytes().all(|b| b.is_ascii_hexdigit()),
        Platform::Fcm => !token.is_empty() && token.len() <= FCM_TOKEN_MAX_CHARS && token.bytes().all(|b| b.is_ascii_graphic()),
    }
}

fn validate(req: &PushReq) -> Result<(), RelayError> {
    if !valid_device_token(req.platform, &req.token) {
        return Err(RelayError::bad_request(match req.platform {
            Platform::Fcm => "token must be 1 to 512 characters",
            _ => "token must be 64 to 200 hexadecimal characters",
        }));
    }
    if req.key_id.is_empty() || req.key_id.chars().count() > KEY_ID_MAX_CHARS {
        return Err(RelayError::bad_request(format!("key_id must be 1 to {KEY_ID_MAX_CHARS} characters")));
    }
    if req.payload.len() > PAYLOAD_MAX_CHARS {
        return Err(RelayError::new(StatusCode::PAYLOAD_TOO_LARGE, "payload_too_large", format!("payload is over {PAYLOAD_MAX_CHARS} characters")));
    }
    if req.payload.is_empty() || STANDARD.decode(&req.payload).is_err() {
        return Err(RelayError::bad_request("payload must be base64"));
    }
    if req.collapse_id.as_ref().is_some_and(|c| c.is_empty() || c.len() > COLLAPSE_ID_MAX_BYTES) {
        return Err(RelayError::bad_request(format!("collapse_id must be 1 to {COLLAPSE_ID_MAX_BYTES} bytes")));
    }
    Ok(())
}

/// What Apple gets: the fallback text, `mutable-content` (the extension decrypts), and the sealed content.
pub fn apns_payload(silent: bool, key_id: &str, payload: &str) -> Value {
    let aps = if silent {
        json!({ "content-available": 1 })
    } else {
        // content-available: the app syncs in the background too (a notification touched offline opens on its message).
        json!({ "alert": { "body": FALLBACK_BODY }, "mutable-content": 1, "sound": "default", "content-available": 1 })
    };
    json!({ "aps": aps, "key_id": key_id, "p": payload })
}

fn bearer(headers: &HeaderMap) -> Option<&str> {
    headers.get(axum::http::header::AUTHORIZATION)?.to_str().ok()?.strip_prefix("Bearer ")
}

async fn push(State(state): State<RelayState>, headers: HeaderMap, body: Result<Json<PushReq>, axum::extract::rejection::JsonRejection>) -> Result<StatusCode, RelayError> {
    let invalid_token = || RelayError::new(StatusCode::UNAUTHORIZED, "invalid_server_token", "register again with POST /v1/servers");
    let claims = bearer(&headers)
        .and_then(|t| state.signer.verify(t, now_secs(), state.config.token_max_age_secs))
        .ok_or_else(invalid_token)?;
    let server = claims.server;
    if state.config.is_denied(&server) {
        tracing::warn!(%server, result = "denied", "push");
        return Err(RelayError::new(StatusCode::FORBIDDEN, "server_denied", "this server may not use the relay"));
    }
    let Json(req) = body.map_err(|e| RelayError::bad_request(e.body_text()))?;
    validate(&req)?;
    let platform = req.platform.as_str();
    if !state.push_limit.allow(&server_key(&server)) {
        tracing::warn!(%server, platform, result = "rate_limited", "push");
        return Err(RelayError::new(StatusCode::TOO_MANY_REQUESTS, "rate_limited", "too many notifications, slow down"));
    }
    // One device does not get hundreds of notifications a minute, whoever sends them.
    if !state.device_limit.allow(&format!("{platform}:{}", req.token)) {
        tracing::warn!(%server, platform, result = "device_rate_limited", "push");
        return Err(RelayError::new(StatusCode::TOO_MANY_REQUESTS, "rate_limited", "too many notifications for this device, slow down"));
    }
    let silent = req.kind == Kind::Silent;
    let high = match req.priority {
        Some(p) => p == PushPriority::High,
        None => !silent,
    };
    let unavailable = || RelayError::new(StatusCode::SERVICE_UNAVAILABLE, "platform_unavailable", format!("the relay has no keys for {platform}"));
    let result = match req.platform {
        Platform::Apns | Platform::ApnsSandbox => {
            let sender = if req.platform == Platform::Apns { &state.senders.apns } else { &state.senders.apns_sandbox };
            let sender = sender.as_ref().ok_or_else(unavailable)?;
            sender
                .send(ApnsMessage {
                    payload: apns_payload(silent, &req.key_id, &req.payload),
                    device_token: req.token,
                    push_type: if silent { ApnsPushType::Background } else { ApnsPushType::Alert },
                    high_priority: high,
                    collapse_id: req.collapse_id,
                })
                .await
        }
        Platform::Fcm => {
            let sender = state.senders.fcm.as_ref().ok_or_else(unavailable)?;
            let data = [
                ("key_id".to_string(), req.key_id),
                ("p".to_string(), req.payload),
                ("kind".to_string(), if silent { "silent" } else { "message" }.to_string()),
            ];
            sender
                .send(FcmMessage { token: req.token, data: data.into_iter().collect(), high_priority: high, collapse_key: req.collapse_id })
                .await
        }
    };
    match result {
        Ok(()) => {
            tracing::info!(%server, platform, result = "sent", "push");
            Ok(StatusCode::NO_CONTENT)
        }
        Err(SendError::InvalidToken(reason)) => {
            tracing::info!(%server, platform, result = "invalid_device_token", "push");
            Err(RelayError::new(StatusCode::GONE, "invalid_device_token", reason))
        }
        Err(SendError::Other(reason)) => {
            tracing::warn!(%server, platform, result = "failed", %reason, "push");
            Err(RelayError::new(StatusCode::BAD_GATEWAY, "push_failed", reason))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn public_urls_are_plain_https_addresses() {
        assert_eq!(normalize_public_url("https://bije.example.org/", false).unwrap(), "https://bije.example.org");
        assert_eq!(normalize_public_url(" https://Bije.Example.org./ ", false).unwrap(), "https://bije.example.org");
        assert_eq!(normalize_public_url("https://bije.example.org:443", false).unwrap(), "https://bije.example.org");
        assert!(normalize_public_url("https://example.org/bije", false).is_err(), "no path");
        assert!(normalize_public_url("https://bije.example.org:8443", false).is_err(), "port 443 only");
        assert_eq!(normalize_public_url("http://localhost:8080/", true).unwrap(), "http://localhost:8080");
        assert!(normalize_public_url("http://bije.example.org", false).is_err());
        assert_eq!(normalize_public_url("http://127.0.0.1:8080", true).unwrap(), "http://127.0.0.1:8080");
        assert!(normalize_public_url("https://u:p@bije.example.org", false).is_err());
        assert!(normalize_public_url("https://bije.example.org/?x=1", false).is_err());
        assert!(normalize_public_url("ftp://bije.example.org", true).is_err());
        assert!(normalize_public_url("bije.example.org", false).is_err());
    }

    #[test]
    fn servers_are_counted_by_their_host() {
        assert_eq!(server_key("https://Bije.Example.org."), "bije.example.org");
        assert_eq!(server_key("https://bije.example.org/x"), "bije.example.org");
        assert_eq!(server_key("http://127.0.0.1:8080"), "127.0.0.1:8080");
    }

    #[test]
    fn the_caller_is_the_last_forwarded_hop_only_behind_a_trusted_proxy() {
        let peer = Some("10.0.0.9:1234".parse().unwrap());
        let mut headers = HeaderMap::new();
        headers.insert("x-forwarded-for", "1.1.1.1, 9.9.9.9".parse().unwrap());
        assert_eq!(client_ip(&headers, peer, true), Some("9.9.9.9".parse().unwrap()));
        assert_eq!(client_ip(&headers, peer, false), Some("10.0.0.9".parse().unwrap()));
        assert_eq!(client_ip(&HeaderMap::new(), peer, true), Some("10.0.0.9".parse().unwrap()));
    }

    #[test]
    fn device_tokens_have_their_platform_s_shape() {
        let hex64 = "a1".repeat(32);
        assert!(valid_device_token(Platform::Apns, &hex64));
        assert!(valid_device_token(Platform::ApnsSandbox, &"F".repeat(200)));
        assert!(!valid_device_token(Platform::Apns, &"a".repeat(63)));
        assert!(!valid_device_token(Platform::Apns, &"a".repeat(201)));
        assert!(!valid_device_token(Platform::Apns, &format!("{}zz", "a".repeat(62))));
        assert!(valid_device_token(Platform::Fcm, "dXk3:APA91b-abc_DEF"));
        assert!(valid_device_token(Platform::Fcm, &"x".repeat(512)));
        assert!(!valid_device_token(Platform::Fcm, &"x".repeat(513)));
        assert!(!valid_device_token(Platform::Fcm, ""));
        assert!(!valid_device_token(Platform::Fcm, "a b"));
    }

    #[test]
    fn nonces_are_url_safe() {
        assert!(valid_nonce("abcdefABCDEF0123-_xy"));
        assert!(!valid_nonce("short"));
        assert!(!valid_nonce("abcdefABCDEF0123/../x"));
    }

    #[test]
    fn apple_gets_the_fallback_text_and_the_sealed_content_only() {
        assert_eq!(apns_payload(false, "k1", "c2VhbGVk"), json!({
            "aps": { "alert": { "body": "Nouveau message" }, "mutable-content": 1, "sound": "default", "content-available": 1 },
            "key_id": "k1", "p": "c2VhbGVk"
        }));
        assert_eq!(apns_payload(true, "k1", "c2VhbGVk"), json!({ "aps": { "content-available": 1 }, "key_id": "k1", "p": "c2VhbGVk" }));
    }
}
