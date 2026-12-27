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
pub mod token;

use std::{
    sync::Arc,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use axum::{
    extract::{DefaultBodyLimit, State},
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
const DEVICE_TOKEN_MAX_CHARS: usize = 4096;
const COLLAPSE_ID_MAX_BYTES: usize = 64;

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
    register_limit: Arc<Limiter>,
    register_global: Arc<Limiter>,
}

impl RelayState {
    pub fn new(config: Config, senders: Senders) -> anyhow::Result<Self> {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(10))
            .redirect(reqwest::redirect::Policy::none())
            .user_agent("bije-relay")
            .build()?;
        Ok(Self {
            signer: Arc::new(Signer::new(config.secret.as_bytes())),
            push_limit: Arc::new(Limiter::per_minute(config.rate_per_minute)),
            // A server registers once, then again when its token is refused: a few tries a minute are plenty.
            register_limit: Arc::new(Limiter::per_minute(6)),
            // Each registration makes the relay call an address: not for everyone at once.
            register_global: Arc::new(Limiter::per_minute(120)),
            config: Arc::new(config),
            senders,
            http,
        })
    }
}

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

/// The server's address as the relay knows it: `https://host[:port][/path]`, without a final `/`.
pub fn normalize_public_url(raw: &str, allow_http: bool) -> Result<String, String> {
    let url = reqwest::Url::parse(raw.trim()).map_err(|_| "public_url is not an address".to_string())?;
    let scheme_ok = url.scheme() == "https" || (allow_http && url.scheme() == "http");
    if !scheme_ok {
        return Err("public_url must be https".into());
    }
    if url.host_str().is_none() || !url.username().is_empty() || url.password().is_some() || url.query().is_some() || url.fragment().is_some() {
        return Err("public_url must be a plain https address".into());
    }
    Ok(url.as_str().trim_end_matches('/').to_string())
}

fn valid_nonce(nonce: &str) -> bool {
    (16..=128).contains(&nonce.len()) && nonce.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

/// Calls `<server>/.well-known/bije-relay/<nonce>`: it must answer 200 with the nonce.
async fn challenge(state: &RelayState, server: &str, nonce: &str) -> Result<(), String> {
    let mut resp = state
        .http
        .get(format!("{server}/.well-known/bije-relay/{nonce}"))
        .send()
        .await
        .map_err(|e| format!("challenge request failed: {}", e.without_url()))?;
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

async fn register(State(state): State<RelayState>, body: Result<Json<RegisterReq>, axum::extract::rejection::JsonRejection>) -> Result<Json<Value>, RelayError> {
    let Json(req) = body.map_err(|e| RelayError::bad_request(e.body_text()))?;
    let server = normalize_public_url(&req.public_url, state.config.allow_http).map_err(RelayError::bad_request)?;
    if !valid_nonce(&req.nonce) {
        return Err(RelayError::bad_request("nonce must be 16 to 128 characters among A-Z a-z 0-9 - _"));
    }
    if state.config.is_denied(&server) {
        tracing::warn!(%server, result = "denied", "register");
        return Err(RelayError::new(StatusCode::FORBIDDEN, "server_denied", "this server may not use the relay"));
    }
    if !state.register_global.allow("*") || !state.register_limit.allow(&server) {
        tracing::warn!(%server, result = "rate_limited", "register");
        return Err(RelayError::new(StatusCode::TOO_MANY_REQUESTS, "rate_limited", "too many registrations, try again later"));
    }
    if let Err(reason) = challenge(&state, &server, &req.nonce).await {
        tracing::warn!(%server, result = "challenge_failed", %reason, "register");
        return Err(RelayError::new(StatusCode::FORBIDDEN, "challenge_failed", reason));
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

fn validate(req: &PushReq) -> Result<(), RelayError> {
    if req.token.trim().is_empty() || req.token.len() > DEVICE_TOKEN_MAX_CHARS {
        return Err(RelayError::bad_request("token is empty or too long"));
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
    if !state.push_limit.allow(&server) {
        tracing::warn!(%server, platform, result = "rate_limited", "push");
        return Err(RelayError::new(StatusCode::TOO_MANY_REQUESTS, "rate_limited", "too many notifications, slow down"));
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
        assert_eq!(normalize_public_url(" https://Example.org/bije ", false).unwrap(), "https://example.org/bije");
        assert!(normalize_public_url("http://bije.example.org", false).is_err());
        assert_eq!(normalize_public_url("http://127.0.0.1:8080", true).unwrap(), "http://127.0.0.1:8080");
        assert!(normalize_public_url("https://u:p@bije.example.org", false).is_err());
        assert!(normalize_public_url("https://bije.example.org/?x=1", false).is_err());
        assert!(normalize_public_url("ftp://bije.example.org", true).is_err());
        assert!(normalize_public_url("bije.example.org", false).is_err());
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
