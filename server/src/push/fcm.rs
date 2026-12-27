//! Firebase Cloud Messaging (HTTP v1) for the Android app (#74).
//!
//! Every push is a data message: the app builds the notification itself, so that it can remove it
//! once read (same `seq` rule as APNs) and sync on a silent read update. The access token comes
//! from the service account's key (OAuth 2 JWT bearer, RS256), cached until shortly before expiry.

use std::{path::Path, time::Duration};

use async_trait::async_trait;
use base64::{engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD}, Engine};
use ring::{rand::SystemRandom, signature::{RsaKeyPair, RSA_PKCS1_SHA256}};
use serde::Deserialize;
use serde_json::{json, Value};
use tokio::{sync::Mutex, time::Instant};

use super::{PushError, PushNotification, PushSender};

const SCOPE: &str = "https://www.googleapis.com/auth/firebase.messaging";
/// Asked for one hour; renewed this long before it ends.
const TOKEN_LIFETIME: Duration = Duration::from_secs(3600);
const TOKEN_MARGIN: Duration = Duration::from_secs(300);

#[derive(Deserialize)]
struct ServiceAccount {
    project_id: String,
    client_email: String,
    private_key: String,
    token_uri: String,
}

pub struct FcmSender {
    http: reqwest::Client,
    account: ServiceAccount,
    key: RsaKeyPair,
    token: Mutex<Option<(String, Instant)>>,
}

impl FcmSender {
    /// `path`: the service account key downloaded from the Firebase console (JSON).
    pub fn new(path: &Path) -> anyhow::Result<Self> {
        let account: ServiceAccount = serde_json::from_slice(&std::fs::read(path)?)?;
        let key = RsaKeyPair::from_pkcs8(&pem_to_der(&account.private_key)?)
            .map_err(|e| anyhow::anyhow!("FCM private key: {e}"))?;
        let http = reqwest::Client::builder().timeout(Duration::from_secs(15)).build()?;
        Ok(Self { http, account, key, token: Mutex::new(None) })
    }

    fn assertion(&self, now_secs: u64) -> Result<String, PushError> {
        let header = URL_SAFE_NO_PAD.encode(br#"{"alg":"RS256","typ":"JWT"}"#);
        let claims = json!({
            "iss": self.account.client_email,
            "scope": SCOPE,
            "aud": self.account.token_uri,
            "iat": now_secs,
            "exp": now_secs + TOKEN_LIFETIME.as_secs(),
        });
        let signed = format!("{header}.{}", URL_SAFE_NO_PAD.encode(claims.to_string()));
        let mut signature = vec![0; self.key.public().modulus_len()];
        self.key
            .sign(&RSA_PKCS1_SHA256, &SystemRandom::new(), signed.as_bytes(), &mut signature)
            .map_err(|e| PushError::Other(format!("fcm assertion: {e}")))?;
        Ok(format!("{signed}.{}", URL_SAFE_NO_PAD.encode(signature)))
    }

    async fn access_token(&self) -> Result<String, PushError> {
        let mut cached = self.token.lock().await;
        if let Some((token, until)) = cached.as_ref() {
            if Instant::now() < *until {
                return Ok(token.clone());
            }
        }
        let now_secs = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_secs();
        let assertion = self.assertion(now_secs)?;
        let resp = self
            .http
            .post(&self.account.token_uri)
            .form(&[("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"), ("assertion", assertion.as_str())])
            .send()
            .await
            .map_err(|e| PushError::Other(format!("fcm token: {e}")))?;
        let status = resp.status();
        let body: Value = resp.json().await.map_err(|e| PushError::Other(format!("fcm token: {e}")))?;
        let token = body["access_token"]
            .as_str()
            .ok_or_else(|| PushError::Other(format!("fcm token {status}: {body}")))?
            .to_string();
        let lifetime = body["expires_in"].as_u64().map(Duration::from_secs).unwrap_or(TOKEN_LIFETIME);
        *cached = Some((token.clone(), Instant::now() + lifetime.saturating_sub(TOKEN_MARGIN)));
        Ok(token)
    }
}

/// The service account's `private_key` (PKCS#8 PEM) as DER.
pub(crate) fn pem_to_der(pem: &str) -> anyhow::Result<Vec<u8>> {
    let body: String = pem.lines().filter(|line| !line.starts_with("-----")).collect();
    Ok(STANDARD.decode(body.trim())?)
}

/// The HTTP v1 request body. Data values must be strings.
pub fn message_body(n: &PushNotification) -> Value {
    let mut data = serde_json::Map::new();
    let kind = if n.silent { "read" } else if n.bijou_id.is_some() { "bijou" } else { "message" };
    data.insert("type".into(), json!(kind));
    if let Some(badge) = n.badge {
        data.insert("badge".into(), json!(badge.to_string()));
    }
    data.insert("server".into(), json!(n.server));
    if let Some(alert) = &n.alert {
        data.insert("title".into(), json!(alert.title));
        data.insert("body".into(), json!(alert.body));
    }
    if let Some(id) = n.conversation_id {
        data.insert("conversation_id".into(), json!(id.to_string()));
    }
    if let Some(seq) = n.seq {
        data.insert("seq".into(), json!(seq.to_string()));
    }
    if let Some(id) = n.message_id {
        data.insert("message_id".into(), json!(id.to_string()));
    }
    if let Some(id) = n.bijou_id {
        data.insert("bijou_id".into(), json!(id.to_string()));
    }
    json!({
        "message": {
            "token": n.device_token,
            "data": data,
            // High priority wakes the app to show a message; a read update can wait for the next window.
            "android": { "priority": if n.silent { "normal" } else { "high" } },
        }
    })
}

/// An FCM error answer: an unknown or expired token is `InvalidToken` (the caller forgets it).
pub fn classify(status: u16, body: &Value) -> PushError {
    let error_code = body["error"]["details"]
        .as_array()
        .into_iter()
        .flatten()
        .find_map(|d| d["errorCode"].as_str())
        .unwrap_or_default();
    if status == 404 || error_code == "UNREGISTERED" || (error_code == "INVALID_ARGUMENT" && token_complaint(body)) {
        PushError::InvalidToken(format!("fcm {status} {error_code}"))
    } else {
        PushError::Other(format!("fcm {status}: {body}"))
    }
}

/// INVALID_ARGUMENT also covers a malformed payload, which must not cost the device its token.
fn token_complaint(body: &Value) -> bool {
    body["error"]["message"].as_str().is_some_and(|m| m.to_lowercase().contains("registration token"))
}

#[async_trait]
impl PushSender for FcmSender {
    async fn send(&self, n: PushNotification) -> Result<(), PushError> {
        let token = self.access_token().await?;
        let url = format!("https://fcm.googleapis.com/v1/projects/{}/messages:send", self.account.project_id);
        let resp = self
            .http
            .post(url)
            .bearer_auth(token)
            .json(&message_body(&n))
            .send()
            .await
            .map_err(|e| PushError::Other(format!("fcm: {e}")))?;
        let status = resp.status();
        if status.is_success() {
            return Ok(());
        }
        if status.as_u16() == 401 {
            *self.token.lock().await = None; // revoked or expired early: a fresh one next time
        }
        let body: Value = resp.json().await.unwrap_or(Value::Null);
        Err(classify(status.as_u16(), &body))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::push::{Alert, PushProvider};

    fn notification(silent: bool) -> PushNotification {
        PushNotification {
            provider: PushProvider::Fcm,
            device_token: "t".into(),
            alert: (!silent).then(|| Alert { title: "Alice".into(), body: "salut".into() }),
            badge: Some(3),
            server: "https://bije.example.org".into(),
            thread_id: None,
            conversation_id: (!silent).then(uuid::Uuid::nil),
            seq: (!silent).then_some(7),
            message_id: (!silent).then(uuid::Uuid::max),
            bijou_id: None,
            bijou_event: None,
            silent,
        }
    }

    #[test]
    fn a_message_is_a_high_priority_data_message() {
        let v = message_body(&notification(false));
        assert_eq!(v["message"]["token"], "t");
        assert_eq!(v["message"]["android"]["priority"], "high");
        assert_eq!(v["message"]["data"], json!({
            "type": "message", "badge": "3", "server": "https://bije.example.org", "title": "Alice", "body": "salut",
            "conversation_id": "00000000-0000-0000-0000-000000000000", "seq": "7",
            "message_id": "ffffffff-ffff-ffff-ffff-ffffffffffff"
        }));
        assert!(v["message"].get("notification").is_none(), "the app builds the notification");
    }

    #[test]
    fn a_bijou_notice_has_its_type_and_id() {
        let mut n = notification(false);
        n.conversation_id = None;
        n.seq = None;
        n.message_id = None;
        n.bijou_id = Some(uuid::Uuid::max());
        let v = message_body(&n);
        assert_eq!(v["message"]["data"], json!({
            "type": "bijou", "badge": "3", "server": "https://bije.example.org", "title": "Alice", "body": "salut",
            "bijou_id": "ffffffff-ffff-ffff-ffff-ffffffffffff"
        }));
    }

    #[test]
    fn a_read_update_carries_only_the_badge_and_the_server() {
        let v = message_body(&notification(true));
        assert_eq!(v["message"]["android"]["priority"], "normal");
        assert_eq!(v["message"]["data"], json!({ "type": "read", "badge": "3", "server": "https://bije.example.org" }));
    }

    #[test]
    fn only_token_errors_forget_the_token() {
        let unregistered = json!({ "error": { "status": "NOT_FOUND", "details": [{ "errorCode": "UNREGISTERED" }] } });
        assert!(matches!(classify(404, &unregistered), PushError::InvalidToken(_)));
        let bad_token = json!({ "error": { "message": "The registration token is not a valid FCM registration token",
            "details": [{ "errorCode": "INVALID_ARGUMENT" }] } });
        assert!(matches!(classify(400, &bad_token), PushError::InvalidToken(_)));
        let bad_payload = json!({ "error": { "message": "Invalid JSON payload received", "details": [{ "errorCode": "INVALID_ARGUMENT" }] } });
        assert!(matches!(classify(400, &bad_payload), PushError::Other(_)));
        assert!(matches!(classify(503, &json!({})), PushError::Other(_)));
    }

    #[test]
    fn the_assertion_is_a_signed_jwt_for_the_messaging_scope() {
        // A throwaway 2048-bit key, generated for this test only.
        let pem = include_str!("../../tests/fixtures/fcm_test_key.pem");
        let sender = FcmSender {
            http: reqwest::Client::new(),
            account: ServiceAccount {
                project_id: "p".into(),
                client_email: "bije@p.iam.gserviceaccount.com".into(),
                private_key: pem.into(),
                token_uri: "https://oauth2.googleapis.com/token".into(),
            },
            key: RsaKeyPair::from_pkcs8(&pem_to_der(pem).unwrap()).unwrap(),
            token: Mutex::new(None),
        };
        let jwt = sender.assertion(1_800_000_000).unwrap();
        let parts: Vec<&str> = jwt.split('.').collect();
        assert_eq!(parts.len(), 3);
        let claims: Value = serde_json::from_slice(&URL_SAFE_NO_PAD.decode(parts[1]).unwrap()).unwrap();
        assert_eq!(claims["scope"], SCOPE);
        assert_eq!(claims["iss"], "bije@p.iam.gserviceaccount.com");
        assert_eq!(claims["exp"], 1_800_003_600u64);
        assert_eq!(URL_SAFE_NO_PAD.decode(parts[2]).unwrap().len(), 256);
    }
}
