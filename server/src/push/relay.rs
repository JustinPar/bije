//! Notifications through the push relay (#13, docs/superpowers/specs/2026-12-27-push-relay-design.md).
//!
//! A device that sent a `push_key` gets its APNs or FCM notifications from the relay, which holds the app's Apple and
//! Google keys: the server seals what the notification says for that key (`seal.rs`) and the relay sees only the
//! sealed box. The server registers once (`POST /v1/servers`, the relay calls back
//! `/.well-known/bije-relay/<nonce>`), keeps the token in `push_relay`, and registers again when the relay refuses it.

use std::{
    collections::HashMap,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

use base64::{engine::general_purpose::STANDARD, Engine};
use rand::RngCore;
use serde::Serialize;
use serde_json::{json, Value};
use sqlx::PgPool;
use uuid::Uuid;

use super::{seal, PushError, PushNotification, PushProvider};
use crate::config::Config;

/// The relay takes a sealed content of 3072 base64 characters at most: a plaintext of this many bytes.
pub const PLAINTEXT_MAX_BYTES: usize = 3072 / 4 * 3 - seal::SEAL_OVERHEAD;
/// How long a challenge nonce is answered.
const CHALLENGE_TTL: Duration = Duration::from_secs(120);
/// Title and body are cut to this many characters when the whole would not fit.
const SHORT_TEXT_CHARS: usize = 60;
/// After a failed registration, sends fail at once (and go directly if the server can) for this long: a relay that
/// refuses or does not answer is not asked again for every notification.
pub const REGISTER_RETRY_AFTER: Duration = Duration::from_secs(60);

/// The device's key for the relay: `devices.push_key`, `push_key_id`, `apns_sandbox`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RelayKey {
    pub push_key: [u8; 32],
    pub key_id: String,
    /// Its APNs token is from Apple's sandbox (a development build).
    pub apns_sandbox: bool,
}

impl RelayKey {
    /// From the device's columns: none without a valid key and its id.
    pub fn from_columns(push_key: Option<&str>, key_id: Option<&str>, apns_sandbox: bool) -> Option<Self> {
        Some(Self { push_key: seal::decode_push_key(push_key?)?, key_id: key_id?.to_string(), apns_sandbox })
    }
}

/// What the sealed box holds (JSON): what the notification says and what opens the right conversation. A key is
/// absent when it does not apply.
#[derive(Debug, Clone, Serialize, PartialEq)]
pub struct SealedContent {
    /// The server's address (`PUBLIC_URL`): the app's account for this notification.
    pub server: String,
    /// `message` (a new message, or a notice that opens a conversation), `bijou` (a Bijou notice: opens the Bijou) or
    /// `read` (silent: a read elsewhere, only the badge).
    pub kind: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub title: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub body: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub conversation_id: Option<Uuid>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub message_id: Option<Uuid>,
    /// The message's `seq`: the device removes the notification once its read position reaches it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub seq: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub bijou_id: Option<Uuid>,
    /// Groups the notifications (APNs `thread-id`): the conversation, or `bijou-<id>`.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub thread_id: Option<String>,
    /// My unread messages on this server; absent for an iPhone or Mac app that computes its badge.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub badge: Option<u32>,
}

impl SealedContent {
    pub fn of(n: &PushNotification) -> Self {
        Self {
            server: n.server.clone(),
            kind: if n.silent { "read" } else if n.bijou_id.is_some() { "bijou" } else { "message" },
            title: n.alert.as_ref().map(|a| a.title.clone()),
            body: n.alert.as_ref().map(|a| a.body.clone()),
            conversation_id: n.conversation_id,
            message_id: n.message_id,
            seq: n.seq,
            bijou_id: n.bijou_id,
            thread_id: n.thread_id.clone(),
            badge: n.badge,
        }
    }

    /// The JSON to seal, its title and body shortened if the whole is over `PLAINTEXT_MAX_BYTES`.
    pub fn plaintext(&self) -> Option<Vec<u8>> {
        let json = serde_json::to_vec(self).ok()?;
        if json.len() <= PLAINTEXT_MAX_BYTES {
            return Some(json);
        }
        let cut = |t: &Option<String>| t.as_ref().map(|t| shorten(t, SHORT_TEXT_CHARS));
        let short = Self { title: cut(&self.title), body: cut(&self.body), ..self.clone() };
        let json = serde_json::to_vec(&short).ok()?;
        (json.len() <= PLAINTEXT_MAX_BYTES).then_some(json)
    }
}

fn shorten(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        return text.to_string();
    }
    let mut out: String = text.chars().take(max).collect();
    out.push('…');
    out
}

/// What `POST /v1/push` receives.
pub fn push_request(key: &RelayKey, n: &PushNotification, sealed: &[u8]) -> Option<Value> {
    let platform = match n.provider {
        PushProvider::Apns if key.apns_sandbox => "apns_sandbox",
        PushProvider::Apns => "apns",
        PushProvider::Fcm => "fcm",
        PushProvider::WebPush => return None,
    };
    let mut body = json!({
        "platform": platform,
        "token": n.device_token,
        "key_id": key.key_id,
        "payload": STANDARD.encode(sealed),
        "kind": if n.silent { "silent" } else { "message" },
    });
    if n.silent {
        // Only the latest badge matters.
        body["collapse_id"] = json!("read");
    }
    Some(body)
}

/// The server token as this process knows it.
#[derive(Default)]
struct TokenState {
    token: Option<String>,
    /// `push_relay` was read (once: afterwards the memory is newer).
    loaded: bool,
    /// When the last registration failed.
    failed_at: Option<Instant>,
}

pub struct RelayClient {
    url: String,
    server: String,
    http: reqwest::Client,
    db: PgPool,
    state: Mutex<TokenState>,
    /// Held by the one task registering.
    registering: tokio::sync::Mutex<()>,
    pending: Mutex<HashMap<String, Instant>>,
}

impl RelayClient {
    /// The relay of `PUSH_RELAY_URL` (or the default one); None when there is none.
    pub fn from_config(config: &Config, db: PgPool) -> Option<Arc<Self>> {
        let url = config.push_relay_url.clone()?;
        if url.starts_with("http://") {
            tracing::warn!(relay = %url, "PUSH_RELAY_URL is http://: the server token travels in clear (local trials only)");
        }
        let http = match reqwest::Client::builder()
            .timeout(Duration::from_secs(15))
            .user_agent(concat!("bije-server/", env!("CARGO_PKG_VERSION")))
            .build()
        {
            Ok(http) => http,
            Err(error) => {
                tracing::error!(relay = %url, %error, "push relay client not built: no notification through the relay");
                return None;
            }
        };
        Some(Arc::new(Self {
            url,
            server: crate::server_info::server_url(config),
            http,
            db,
            state: Mutex::new(TokenState::default()),
            registering: tokio::sync::Mutex::new(()),
            pending: Mutex::new(HashMap::new()),
        }))
    }

    pub fn url(&self) -> &str {
        &self.url
    }

    /// `/.well-known/bije-relay/<nonce>` answers the nonce: one of ours, asked for less than two minutes ago.
    pub fn answers_challenge(&self, nonce: &str) -> bool {
        let mut pending = self.pending.lock().unwrap();
        pending.retain(|_, at| at.elapsed() < CHALLENGE_TTL);
        pending.contains_key(nonce)
    }

    /// Registers with the relay (the lock `registering` held); the new token is saved in `push_relay`.
    async fn register(&self) -> Result<String, String> {
        let mut bytes = [0u8; 24];
        rand::thread_rng().fill_bytes(&mut bytes);
        let nonce = hex::encode(bytes);
        self.pending.lock().unwrap().insert(nonce.clone(), Instant::now());
        let result = self
            .http
            .post(format!("{}/v1/servers", self.url))
            .json(&json!({ "public_url": self.server, "nonce": nonce }))
            .send()
            .await;
        self.pending.lock().unwrap().remove(&nonce);
        let resp = result.map_err(|e| format!("relay registration: {}", e.without_url()))?;
        let status = resp.status();
        let body: Value = resp.json().await.unwrap_or(Value::Null);
        let token = match body["token"].as_str() {
            Some(t) if status.is_success() => t.to_string(),
            _ => return Err(format!("relay registration {}: {} {}", status.as_u16(), body["error"], body["message"])),
        };
        sqlx::query(
            "INSERT INTO push_relay (relay_url, token) VALUES ($1, $2)
             ON CONFLICT (relay_url) DO UPDATE SET token = EXCLUDED.token, registered_at = now()",
        )
        .bind(&self.url)
        .bind(&token)
        .execute(&self.db)
        .await
        .map_err(|e| format!("saving the relay token: {e}"))?;
        tracing::info!(relay = %self.url, "registered with the push relay");
        Ok(token)
    }

    /// The token in memory, unless it is `refused`.
    fn usable_token(&self, refused: Option<&str>) -> Option<String> {
        self.state.lock().unwrap().token.clone().filter(|t| Some(t.as_str()) != refused)
    }

    /// The token: in memory, else saved, else a new registration. `refused`: the relay refused that one, register
    /// again (unless another task already did). One registration at a time: the tasks that wait for it then take its
    /// token, or its failure, without registering again; after a failure, fails at once for `REGISTER_RETRY_AFTER`
    /// (the caller then sends directly if it can).
    async fn obtain(&self, refused: Option<&str>) -> Result<String, String> {
        if let Some(t) = self.usable_token(refused) {
            return Ok(t);
        }
        if self.cooling_down() {
            return Err("relay registration failed less than a minute ago".into());
        }
        let _registering = self.registering.lock().await;
        let load_saved = {
            let state = self.state.lock().unwrap();
            if let Some(t) = state.token.clone().filter(|t| Some(t.as_str()) != refused) {
                return Ok(t);
            }
            if state.failed_at.is_some_and(|at| at.elapsed() < REGISTER_RETRY_AFTER) {
                return Err("relay registration failed less than a minute ago".into());
            }
            !state.loaded
        };
        if load_saved {
            let saved: Option<String> = sqlx::query_scalar("SELECT token FROM push_relay WHERE relay_url = $1")
                .bind(&self.url)
                .fetch_optional(&self.db)
                .await
                .map_err(|e| format!("reading the relay token: {e}"))?;
            let mut state = self.state.lock().unwrap();
            state.loaded = true;
            if let Some(t) = saved.filter(|t| Some(t.as_str()) != refused) {
                state.token = Some(t.clone());
                return Ok(t);
            }
        }
        let result = self.register().await;
        let mut state = self.state.lock().unwrap();
        state.loaded = true;
        match &result {
            Ok(t) => {
                state.token = Some(t.clone());
                state.failed_at = None;
            }
            Err(_) => {
                // A refused token is not used again.
                if refused.is_some() {
                    state.token = None;
                }
                state.failed_at = Some(Instant::now());
            }
        }
        result
    }

    fn cooling_down(&self) -> bool {
        self.state.lock().unwrap().failed_at.is_some_and(|at| at.elapsed() < REGISTER_RETRY_AFTER)
    }

    async fn token(&self) -> Result<String, String> {
        self.obtain(None).await
    }

    /// Makes sure the server has a token (startup).
    pub async fn ensure_registered(&self) -> Result<(), String> {
        self.token().await.map(|_| ())
    }

    /// At startup, once the server listens (the relay calls it back): tries until it has a token.
    pub fn spawn_registration(self: Arc<Self>) {
        crate::tasks::spawn_background("push_relay_registration", async move {
            // Not sooner: a failed registration is not tried again for a minute.
            let mut wait = REGISTER_RETRY_AFTER;
            loop {
                match self.ensure_registered().await {
                    Ok(()) => return,
                    Err(error) => tracing::warn!(relay = %self.url, %error, retry_in_secs = wait.as_secs(), "push relay registration failed"),
                }
                tokio::time::sleep(wait).await;
                wait = (wait * 3).min(Duration::from_secs(3600));
            }
        });
    }

    async fn post_push(&self, token: &str, body: &Value) -> Result<(u16, Value), PushError> {
        let resp = self
            .http
            .post(format!("{}/v1/push", self.url))
            .bearer_auth(token)
            .json(body)
            .send()
            .await
            .map_err(|e| PushError::Other(format!("relay: {}", e.without_url())))?;
        let status = resp.status().as_u16();
        let answer = if status == 204 { Value::Null } else { resp.json().await.unwrap_or(Value::Null) };
        Ok((status, answer))
    }

    /// Seals `n` for the device's key and has the relay send it.
    pub async fn send(&self, key: &RelayKey, n: &PushNotification) -> Result<(), PushError> {
        let plaintext = SealedContent::of(n).plaintext().ok_or_else(|| PushError::Other("notification too long to seal".into()))?;
        let body = push_request(key, n, &seal::seal(&key.push_key, &plaintext))
            .ok_or_else(|| PushError::Other("Web Push does not go through the relay".into()))?;
        let token = self.token().await.map_err(PushError::Other)?;
        let (mut status, mut answer) = self.post_push(&token, &body).await?;
        if status == 401 && answer["error"] == "invalid_server_token" {
            let token = self.obtain(Some(&token)).await.map_err(PushError::Other)?;
            (status, answer) = self.post_push(&token, &body).await?;
        }
        match status {
            200..=299 => Ok(()),
            _ if answer["error"] == "invalid_device_token" => Err(PushError::InvalidToken(format!("relay: {}", answer["message"]))),
            _ => Err(PushError::Other(format!("relay {status}: {} {}", answer["error"], answer["message"]))),
        }
    }
}

/// The relay's challenge: answers the nonce this server just sent it (`POST /v1/servers`).
#[utoipa::path(
    get,
    path = "/.well-known/bije-relay/{nonce}",
    operation_id = "pushRelayChallenge",
    tag = "Push relay",
    summary = r#"Push relay challenge"#,
    description = r#"Called by the push relay while this server registers with it: answers the nonce in the address, as plain text, if the server sent it to its relay less than two minutes ago."#,
    params(
        ("nonce", description = r#"The nonce of the server's `POST /v1/servers` to its relay."#),
    ),
    responses(
        (status = 200, description = r#"The nonce."#, body = String, content_type = "text/plain"),
        (status = 404, description = r#"`not_found`: no registration under way with this nonce, or no relay."#, body = crate::error::ErrorBody),
    ),
    security(()),
)]
pub async fn challenge(
    axum::extract::State(state): axum::extract::State<crate::state::AppState>,
    axum::extract::Path(nonce): axum::extract::Path<String>,
) -> crate::error::AppResult<String> {
    match &state.relay {
        Some(relay) if relay.answers_challenge(&nonce) => Ok(nonce),
        _ => Err(crate::error::AppError::not_found("no such challenge")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::push::Alert;

    fn notification(silent: bool) -> PushNotification {
        PushNotification {
            provider: PushProvider::Apns,
            device_token: "t".into(),
            alert: (!silent).then(|| Alert { title: "Léa dans Famille".into(), body: "On dîne ?".into() }),
            badge: Some(3),
            server: "https://bije.example.org".into(),
            thread_id: (!silent).then(|| Uuid::nil().to_string()),
            conversation_id: (!silent).then(Uuid::nil),
            seq: (!silent).then_some(42),
            message_id: (!silent).then(Uuid::max),
            bijou_id: None,
            bijou_event: None,
            silent,
        }
    }

    #[test]
    fn the_sealed_content_says_everything_and_only_what_applies() {
        let v = serde_json::to_value(SealedContent::of(&notification(false))).unwrap();
        assert_eq!(v, json!({
            "server": "https://bije.example.org", "kind": "message", "title": "Léa dans Famille", "body": "On dîne ?",
            "conversation_id": Uuid::nil(), "message_id": Uuid::max(), "seq": 42, "thread_id": Uuid::nil().to_string(), "badge": 3
        }));
        let v = serde_json::to_value(SealedContent::of(&notification(true))).unwrap();
        assert_eq!(v, json!({ "server": "https://bije.example.org", "kind": "read", "badge": 3 }));
        let mut bijou = notification(false);
        bijou.bijou_id = Some(Uuid::max());
        assert_eq!(SealedContent::of(&bijou).kind, "bijou");
    }

    #[test]
    fn a_long_content_is_shortened_to_fit_the_relay() {
        let mut n = notification(false);
        n.alert = Some(Alert { title: "🎉".repeat(400), body: "é".repeat(800) });
        let plaintext = SealedContent::of(&n).plaintext().unwrap();
        assert!(plaintext.len() <= PLAINTEXT_MAX_BYTES);
        let v: Value = serde_json::from_slice(&plaintext).unwrap();
        assert_eq!(v["title"].as_str().unwrap().chars().count(), SHORT_TEXT_CHARS + 1);
        assert_eq!(STANDARD.encode(seal::seal(&[9; 32], &vec![b'x'; PLAINTEXT_MAX_BYTES])).len(), 3072);
    }

    #[test]
    fn the_request_names_the_platform_and_carries_only_the_sealed_box() {
        let key = RelayKey { push_key: [1; 32], key_id: "k1".into(), apns_sandbox: false };
        let v = push_request(&key, &notification(false), b"sealed").unwrap();
        assert_eq!(v, json!({ "platform": "apns", "token": "t", "key_id": "k1", "payload": "c2VhbGVk", "kind": "message" }));
        let sandbox = RelayKey { apns_sandbox: true, ..key.clone() };
        let v = push_request(&sandbox, &notification(true), b"sealed").unwrap();
        assert_eq!(v["platform"], "apns_sandbox");
        assert_eq!(v["kind"], "silent");
        assert_eq!(v["collapse_id"], "read");
        let mut android = notification(false);
        android.provider = PushProvider::Fcm;
        assert_eq!(push_request(&sandbox, &android, b"s").unwrap()["platform"], "fcm");
        android.provider = PushProvider::WebPush;
        assert!(push_request(&key, &android, b"s").is_none());
    }

    #[test]
    fn a_key_needs_its_id_and_32_bytes() {
        let b64 = STANDARD.encode([5u8; 32]);
        assert_eq!(RelayKey::from_columns(Some(&b64), Some("k"), true).unwrap().push_key, [5; 32]);
        assert!(RelayKey::from_columns(Some(&b64), None, false).is_none());
        assert!(RelayKey::from_columns(None, Some("k"), false).is_none());
        assert!(RelayKey::from_columns(Some("AAAA"), Some("k"), false).is_none());
    }
}
