//! Firebase Cloud Messaging (HTTP v1).
//!
//! Every push is a data message: the app builds the notification itself. The access token comes from the service
//! account's key (OAuth 2 JWT bearer, RS256), cached until shortly before expiry.

use std::{collections::BTreeMap, path::Path, time::Duration};

use async_trait::async_trait;
use base64::{engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD}, Engine};
use ring::{rand::SystemRandom, signature::{RsaKeyPair, RSA_PKCS1_SHA256}};
use serde::Deserialize;
use serde_json::{json, Value};
use tokio::{sync::Mutex, time::Instant};

use crate::{FcmTransport, SendError};

const SCOPE: &str = "https://www.googleapis.com/auth/firebase.messaging";
/// Asked for one hour; renewed this long before it ends.
const TOKEN_LIFETIME: Duration = Duration::from_secs(3600);
const TOKEN_MARGIN: Duration = Duration::from_secs(300);

/// One data message. FCM's data values are strings.
#[derive(Debug, Clone, PartialEq)]
pub struct FcmMessage {
    pub token: String,
    pub data: BTreeMap<String, String>,
    /// `high` wakes the app at once (a message to show); `normal` can wait for the next window.
    pub high_priority: bool,
    /// `android.collapse_key`: a newer message with the same key replaces the older while undelivered.
    pub collapse_key: Option<String>,
}

impl FcmMessage {
    /// The HTTP v1 request body.
    pub fn body(&self) -> Value {
        let mut android = json!({ "priority": if self.high_priority { "high" } else { "normal" } });
        if let Some(key) = &self.collapse_key {
            android["collapse_key"] = json!(key);
        }
        json!({ "message": { "token": self.token, "data": self.data, "android": android } })
    }
}

#[derive(Deserialize)]
struct ServiceAccount {
    project_id: String,
    client_email: String,
    private_key: String,
    token_uri: String,
}

pub struct FcmClient {
    http: reqwest::Client,
    account: ServiceAccount,
    key: RsaKeyPair,
    token: Mutex<Option<(String, Instant)>>,
}

impl FcmClient {
    /// `path`: the service account key downloaded from the Firebase console (JSON).
    pub fn from_path(path: &Path) -> anyhow::Result<Self> {
        Self::new(&std::fs::read(path)?)
    }

    /// `json`: the service account key's contents. Raw line breaks inside its strings are accepted: some hosts
    /// (Railway's variable editor) turn the `\n` of `private_key` into real line breaks.
    pub fn new(json: &[u8]) -> anyhow::Result<Self> {
        let account: ServiceAccount = serde_json::from_slice(&escape_raw_controls(json))?;
        let key = RsaKeyPair::from_pkcs8(&pem_to_der(&account.private_key)?)
            .map_err(|e| anyhow::anyhow!("FCM private key: {e}"))?;
        let http = reqwest::Client::builder().timeout(Duration::from_secs(15)).build()?;
        Ok(Self { http, account, key, token: Mutex::new(None) })
    }

    fn assertion(&self, now_secs: u64) -> Result<String, SendError> {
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
            .map_err(|e| SendError::Other(format!("fcm assertion: {e}")))?;
        Ok(format!("{signed}.{}", URL_SAFE_NO_PAD.encode(signature)))
    }

    async fn access_token(&self) -> Result<String, SendError> {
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
            .map_err(|e| SendError::Other(format!("fcm token: {e}")))?;
        let status = resp.status();
        let body: Value = resp.json().await.map_err(|e| SendError::Other(format!("fcm token: {e}")))?;
        let token = body["access_token"]
            .as_str()
            .ok_or_else(|| SendError::Other(format!("fcm token {status}: {body}")))?
            .to_string();
        let lifetime = body["expires_in"].as_u64().map(Duration::from_secs).unwrap_or(TOKEN_LIFETIME);
        *cached = Some((token.clone(), Instant::now() + lifetime.saturating_sub(TOKEN_MARGIN)));
        Ok(token)
    }
}

/// The service account's `private_key` (PKCS#8 PEM) as DER.
/// Escapes the control characters found raw inside JSON strings (`\n`, `\r`, `\t`), which JSON forbids there;
/// whitespace between tokens is left alone. Valid JSON comes out unchanged.
fn escape_raw_controls(json: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(json.len());
    let (mut in_string, mut escaped) = (false, false);
    for &b in json {
        if in_string {
            if escaped {
                escaped = false;
            } else if b == b'\\' {
                escaped = true;
            } else if b == b'"' {
                in_string = false;
            } else if b < 0x20 {
                match b {
                    b'\n' => out.extend_from_slice(b"\\n"),
                    b'\r' => out.extend_from_slice(b"\\r"),
                    b'\t' => out.extend_from_slice(b"\\t"),
                    _ => out.extend_from_slice(format!("\\u{b:04x}").as_bytes()),
                }
                continue;
            }
        } else if b == b'"' {
            in_string = true;
        }
        out.push(b);
    }
    out
}

pub fn pem_to_der(pem: &str) -> anyhow::Result<Vec<u8>> {
    let body: String = pem.lines().filter(|line| !line.starts_with("-----")).collect();
    Ok(STANDARD.decode(body.trim())?)
}

/// An FCM error answer: an unknown or expired token is `InvalidToken` (the caller forgets it).
pub fn classify(status: u16, body: &Value) -> SendError {
    let error_code = body["error"]["details"]
        .as_array()
        .into_iter()
        .flatten()
        .find_map(|d| d["errorCode"].as_str())
        .unwrap_or_default();
    if status == 404 || error_code == "UNREGISTERED" || (error_code == "INVALID_ARGUMENT" && token_complaint(body)) {
        SendError::InvalidToken(format!("fcm {status} {error_code}"))
    } else {
        SendError::Other(format!("fcm {status}: {body}"))
    }
}

/// INVALID_ARGUMENT also covers a malformed payload, which must not cost the device its token.
fn token_complaint(body: &Value) -> bool {
    body["error"]["message"].as_str().is_some_and(|m| m.to_lowercase().contains("registration token"))
}

#[async_trait]
impl FcmTransport for FcmClient {
    async fn send(&self, message: FcmMessage) -> Result<(), SendError> {
        let token = self.access_token().await?;
        let url = format!("https://fcm.googleapis.com/v1/projects/{}/messages:send", self.account.project_id);
        let resp = self
            .http
            .post(url)
            .bearer_auth(token)
            .json(&message.body())
            .send()
            .await
            .map_err(|e| SendError::Other(format!("fcm: {e}")))?;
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

    #[test]
    fn the_body_is_a_data_message() {
        let m = FcmMessage {
            token: "t".into(),
            data: BTreeMap::from([("kind".into(), "message".into())]),
            high_priority: true,
            collapse_key: None,
        };
        assert_eq!(m.body(), json!({ "message": { "token": "t", "data": { "kind": "message" }, "android": { "priority": "high" } } }));
        let m = FcmMessage { high_priority: false, collapse_key: Some("read".into()), ..m };
        assert_eq!(m.body()["message"]["android"], json!({ "priority": "normal", "collapse_key": "read" }));
        assert!(m.body()["message"].get("notification").is_none(), "the app builds the notification");
    }

    #[test]
    fn only_token_errors_forget_the_token() {
        let unregistered = json!({ "error": { "status": "NOT_FOUND", "details": [{ "errorCode": "UNREGISTERED" }] } });
        assert!(matches!(classify(404, &unregistered), SendError::InvalidToken(_)));
        let bad_token = json!({ "error": { "message": "The registration token is not a valid FCM registration token",
            "details": [{ "errorCode": "INVALID_ARGUMENT" }] } });
        assert!(matches!(classify(400, &bad_token), SendError::InvalidToken(_)));
        let bad_payload = json!({ "error": { "message": "Invalid JSON payload received", "details": [{ "errorCode": "INVALID_ARGUMENT" }] } });
        assert!(matches!(classify(400, &bad_payload), SendError::Other(_)));
        assert!(matches!(classify(503, &json!({})), SendError::Other(_)));
    }

    #[test]
    fn raw_line_breaks_inside_strings_are_escaped() {
        let pretty_with_raw_key = b"{\n  \"private_key\": \"-----BEGIN-----\nAAA\r\nBBB\t\n-----END-----\n\",\n  \"a\": \"q\\\"\\n\"\n}\n";
        let fixed: Value = serde_json::from_slice(&escape_raw_controls(pretty_with_raw_key)).unwrap();
        assert_eq!(fixed["private_key"], "-----BEGIN-----\nAAA\r\nBBB\t\n-----END-----\n");
        assert_eq!(fixed["a"], "q\"\n", "escapes already there are kept");
        let valid = br#"{ "k": "a\nb", "n": [1, 2] }"#;
        assert_eq!(escape_raw_controls(valid), valid.to_vec());
    }

    #[test]
    fn the_service_account_may_carry_its_key_with_raw_line_breaks() {
        let pem = include_str!("../tests/fixtures/fcm_test_key.pem");
        let json = format!(
            "{{\n  \"project_id\": \"p\",\n  \"client_email\": \"bije@p.iam.gserviceaccount.com\",\n  \"private_key\": \"{pem}\",\n  \"token_uri\": \"https://oauth2.googleapis.com/token\"\n}}"
        );
        assert!(serde_json::from_str::<Value>(&json).is_err(), "the raw key makes it invalid JSON");
        assert!(FcmClient::new(json.as_bytes()).is_ok());
    }

    #[test]
    fn the_assertion_is_a_signed_jwt_for_the_messaging_scope() {
        // A throwaway 2048-bit key, generated for this test only.
        let pem = include_str!("../tests/fixtures/fcm_test_key.pem");
        let account = json!({
            "project_id": "p",
            "client_email": "bije@p.iam.gserviceaccount.com",
            "private_key": pem,
            "token_uri": "https://oauth2.googleapis.com/token",
        });
        let client = FcmClient::new(account.to_string().as_bytes()).unwrap();
        let jwt = client.assertion(1_800_000_000).unwrap();
        let parts: Vec<&str> = jwt.split('.').collect();
        assert_eq!(parts.len(), 3);
        let claims: Value = serde_json::from_slice(&URL_SAFE_NO_PAD.decode(parts[1]).unwrap()).unwrap();
        assert_eq!(claims["scope"], SCOPE);
        assert_eq!(claims["iss"], "bije@p.iam.gserviceaccount.com");
        assert_eq!(claims["exp"], 1_800_003_600u64);
        assert_eq!(URL_SAFE_NO_PAD.decode(parts[2]).unwrap().len(), 256);
    }
}
