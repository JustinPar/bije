//! Web Push for the web app (#70, spec 2026-10-16-web-push-design.md): the standard protocol
//! (RFC 8030), the payload encrypted with `aes128gcm` (RFC 8291) and the server identified by a VAPID
//! key (RFC 8292). Everything with `ring`: ECDH P-256, HKDF-SHA-256, AES-128-GCM, ES256.

use std::{path::Path, time::Duration};

use async_trait::async_trait;
use base64::{engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD}, Engine};
use ring::{
    aead, agreement, hkdf,
    rand::{SecureRandom, SystemRandom},
    signature::{EcdsaKeyPair, KeyPair, ECDSA_P256_SHA256_FIXED_SIGNING},
};
use serde::{Deserialize, Serialize};
use serde_json::json;

use super::{PushError, PushNotification, PushSender};

/// Push services the server agrees to call (anti-SSRF: the endpoint comes from the browser).
pub const ALLOWED_HOSTS: [&str; 4] = ["googleapis.com", "push.services.mozilla.com", "push.apple.com", "notify.windows.com"];
/// How long the push service keeps a message for an offline browser.
pub const TTL_SECS: u64 = 24 * 3600;
/// Lifetime of the VAPID token (24 h at most, RFC 8292).
const JWT_LIFETIME_SECS: u64 = 12 * 3600;
/// One record (RFC 8188): the payload is far below it.
const RECORD_SIZE: u32 = 4096;

/// The browser's `PushSubscription.toJSON()`, without `expirationTime`.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Subscription {
    pub endpoint: String,
    pub keys: SubscriptionKeys,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct SubscriptionKeys {
    /// The browser's P-256 public key, uncompressed (65 bytes), base64url.
    pub p256dh: String,
    /// The authentication secret (16 bytes), base64url.
    pub auth: String,
}

/// base64url, with or without padding (browsers leave it out).
fn b64url(s: &str) -> Option<Vec<u8>> {
    URL_SAFE_NO_PAD.decode(s.trim().trim_end_matches('=')).ok()
}

fn host_allowed(host: &str) -> bool {
    let host = host.to_ascii_lowercase();
    ALLOWED_HOSTS.iter().any(|allowed| host == *allowed || host.ends_with(&format!(".{allowed}")))
}

impl Subscription {
    /// Checks the subscription a browser sent; returns it trimmed. `allow_any_endpoint`: tests only
    /// (an `http://127.0.0.1` fake push service).
    pub fn validate(mut self, allow_any_endpoint: bool) -> Result<Self, String> {
        self.endpoint = self.endpoint.trim().to_string();
        self.keys.p256dh = self.keys.p256dh.trim().to_string();
        self.keys.auth = self.keys.auth.trim().to_string();
        let url = reqwest::Url::parse(&self.endpoint).map_err(|_| "web_push.endpoint is not a URL".to_string())?;
        if !allow_any_endpoint {
            if url.scheme() != "https" {
                return Err("web_push.endpoint must be https".into());
            }
            if !url.host_str().is_some_and(host_allowed) {
                return Err("web_push.endpoint is not a known push service".into());
            }
        }
        if !b64url(&self.keys.p256dh).is_some_and(|k| k.len() == 65 && k[0] == 4) {
            return Err("web_push.keys.p256dh must be an uncompressed P-256 key".into());
        }
        if b64url(&self.keys.auth).map(|a| a.len()) != Some(16) {
            return Err("web_push.keys.auth must be 16 bytes".into());
        }
        Ok(self)
    }

    /// What `devices.web_push` stores: always the same text for the same subscription.
    pub fn to_column(&self) -> String {
        serde_json::to_string(self).expect("a subscription serializes")
    }
}

/// The server's VAPID key pair (ES256).
pub struct VapidKey {
    pair: EcdsaKeyPair,
}

impl VapidKey {
    pub fn from_pkcs8(der: &[u8]) -> anyhow::Result<Self> {
        let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, der, &SystemRandom::new())
            .map_err(|e| anyhow::anyhow!("web push key: {e}"))?;
        Ok(Self { pair })
    }

    /// Reads the PKCS#8 PEM at `path`; creates it (mode 600) when there is none yet.
    pub fn load_or_generate(path: &Path) -> anyhow::Result<Self> {
        match std::fs::read_to_string(path) {
            Ok(pem) => Self::from_pkcs8(&bije_push::fcm::pem_to_der(&pem)?),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
                let der = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_FIXED_SIGNING, &SystemRandom::new())
                    .map_err(|e| anyhow::anyhow!("web push key: {e}"))?;
                let pem = pem_encode(der.as_ref());
                if let Some(dir) = path.parent().filter(|d| !d.as_os_str().is_empty()) {
                    std::fs::create_dir_all(dir)?;
                }
                write_private(path, pem.as_bytes())?;
                tracing::info!(path = %path.display(), "created the web push (VAPID) key");
                Self::from_pkcs8(der.as_ref())
            }
            Err(e) => Err(anyhow::anyhow!("{}: {e}", path.display())),
        }
    }

    /// The public key, uncompressed, base64url: the browser's `applicationServerKey`.
    pub fn public_key(&self) -> String {
        URL_SAFE_NO_PAD.encode(self.pair.public_key().as_ref())
    }

    /// `vapid t=<JWT>, k=<public key>` for a push service (`aud`: its origin).
    pub fn authorization(&self, aud: &str, subject: &str, now_secs: u64) -> Result<String, PushError> {
        let header = URL_SAFE_NO_PAD.encode(br#"{"typ":"JWT","alg":"ES256"}"#);
        let claims = json!({ "aud": aud, "exp": now_secs + JWT_LIFETIME_SECS, "sub": subject });
        let signed = format!("{header}.{}", URL_SAFE_NO_PAD.encode(claims.to_string()));
        let signature = self
            .pair
            .sign(&SystemRandom::new(), signed.as_bytes())
            .map_err(|e| PushError::Other(format!("vapid signature: {e}")))?;
        Ok(format!("vapid t={signed}.{}, k={}", URL_SAFE_NO_PAD.encode(signature.as_ref()), self.public_key()))
    }
}

fn pem_encode(der: &[u8]) -> String {
    let b64 = STANDARD.encode(der);
    let lines: Vec<&str> = b64.as_bytes().chunks(64).map(|c| std::str::from_utf8(c).expect("base64 is ascii")).collect();
    format!("-----BEGIN PRIVATE KEY-----\n{}\n-----END PRIVATE KEY-----\n", lines.join("\n"))
}

#[cfg(unix)]
fn write_private(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    use std::{io::Write, os::unix::fs::OpenOptionsExt};
    let mut file = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(path)?;
    file.write_all(bytes)
}

#[cfg(not(unix))]
fn write_private(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    std::fs::write(path, bytes)
}

struct Len(usize);

impl hkdf::KeyType for Len {
    fn len(&self) -> usize {
        self.0
    }
}

fn hkdf(salt: &[u8], ikm: &[u8], info: &[u8], len: usize) -> Vec<u8> {
    let prk = hkdf::Salt::new(hkdf::HKDF_SHA256, salt).extract(ikm);
    let mut out = vec![0; len];
    prk.expand(&[info], Len(len)).and_then(|okm| okm.fill(&mut out)).expect("HKDF output of 12, 16 or 32 bytes");
    out
}

/// RFC 8291 section 3 once the ECDH secret is known: the whole `aes128gcm` body (header, then the
/// one record). Deterministic, so that the RFC's example checks it.
pub fn encrypt_with(ecdh_secret: &[u8], as_public: &[u8], ua_public: &[u8], auth: &[u8], salt: &[u8; 16], plaintext: &[u8]) -> Vec<u8> {
    let key_info = [b"WebPush: info\0".as_slice(), ua_public, as_public].concat();
    let ikm = hkdf(auth, ecdh_secret, &key_info, 32);
    let cek = hkdf(salt, &ikm, b"Content-Encoding: aes128gcm\0", 16);
    let nonce = hkdf(salt, &ikm, b"Content-Encoding: nonce\0", 12);
    let key = aead::LessSafeKey::new(aead::UnboundKey::new(&aead::AES_128_GCM, &cek).expect("16-byte key"));
    let mut record = [plaintext, &[2u8]].concat(); // 0x02: the last record's padding delimiter
    key.seal_in_place_append_tag(aead::Nonce::try_assume_unique_for_key(&nonce).expect("12-byte nonce"), aead::Aad::empty(), &mut record)
        .expect("AES-GCM seal");
    let mut body = Vec::with_capacity(86 + record.len());
    body.extend_from_slice(salt);
    body.extend_from_slice(&RECORD_SIZE.to_be_bytes());
    body.push(as_public.len() as u8);
    body.extend_from_slice(as_public);
    body.extend_from_slice(&record);
    body
}

/// Encrypts `plaintext` for the browser's keys, with a fresh key pair and salt.
pub fn encrypt(ua_public: &[u8], auth: &[u8], plaintext: &[u8]) -> Result<Vec<u8>, PushError> {
    let rng = SystemRandom::new();
    let fail = |what: &str| PushError::Other(format!("web push encryption: {what}"));
    let private = agreement::EphemeralPrivateKey::generate(&agreement::ECDH_P256, &rng).map_err(|_| fail("key"))?;
    let as_public = private.compute_public_key().map_err(|_| fail("public key"))?;
    let mut salt = [0u8; 16];
    rng.fill(&mut salt).map_err(|_| fail("salt"))?;
    let peer = agreement::UnparsedPublicKey::new(&agreement::ECDH_P256, ua_public);
    let secret = agreement::agree_ephemeral(private, &peer, |s| s.to_vec()).map_err(|_| fail("browser key"))?;
    Ok(encrypt_with(&secret, as_public.as_ref(), ua_public, auth, &salt, plaintext))
}

/// What the service worker reads (`web/public/sw.js`).
pub fn payload(n: &PushNotification) -> serde_json::Value {
    let alert = n.alert.as_ref();
    let mut v = json!({
        "type": if n.bijou_id.is_some() { "bijou" } else { "message" },
        "title": alert.map(|a| a.title.as_str()),
        "body": alert.map(|a| a.body.as_str()),
        "conversation_id": n.conversation_id,
        "seq": n.seq,
        "message_id": n.message_id,
        "server": n.server,
    });
    if let Some(id) = n.bijou_id {
        v["bijou_id"] = json!(id);
    }
    if let Some(event) = n.bijou_event {
        v["bijou_event"] = json!(event);
    }
    v
}

/// The key at `WEB_PUSH_KEY_PATH`, created when missing. None when unset (tests) or unusable: the
/// server then runs without Web Push rather than not at all.
pub fn key_from_config(config: &crate::config::Config) -> Option<std::sync::Arc<VapidKey>> {
    let path = config.web_push_key_path.as_ref()?;
    match VapidKey::load_or_generate(path) {
        Ok(key) => Some(std::sync::Arc::new(key)),
        Err(e) => {
            tracing::error!(error = %e, path = %path.display(), "web push key unusable, no Web Push");
            None
        }
    }
}

pub struct WebPushSender {
    http: reqwest::Client,
    key: std::sync::Arc<VapidKey>,
    subject: String,
}

impl WebPushSender {
    /// `subject`: a `mailto:` or `https://` contact for the push services (`WEB_PUSH_SUBJECT`).
    pub fn new(key: std::sync::Arc<VapidKey>, subject: String) -> anyhow::Result<Self> {
        let http = reqwest::Client::builder()
            .timeout(Duration::from_secs(15))
            .redirect(reqwest::redirect::Policy::none())
            .build()?;
        Ok(Self { http, key, subject })
    }
}

#[async_trait]
impl PushSender for WebPushSender {
    async fn send(&self, n: PushNotification) -> Result<(), PushError> {
        if n.silent || n.alert.is_none() {
            return Ok(()); // browsers show a notification for every push: no silent ones
        }
        let sub: Subscription =
            serde_json::from_str(&n.device_token).map_err(|e| PushError::InvalidToken(format!("web push subscription: {e}")))?;
        let url = reqwest::Url::parse(&sub.endpoint).map_err(|e| PushError::InvalidToken(format!("web push endpoint: {e}")))?;
        let (Some(ua_public), Some(auth)) = (b64url(&sub.keys.p256dh), b64url(&sub.keys.auth)) else {
            return Err(PushError::InvalidToken("web push keys".into()));
        };
        let body = encrypt(&ua_public, &auth, payload(&n).to_string().as_bytes())?;
        let now_secs = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap_or_default().as_secs();
        let authorization = self.key.authorization(&url.origin().ascii_serialization(), &self.subject, now_secs)?;
        let resp = self
            .http
            .post(url)
            .header("Authorization", authorization)
            .header("TTL", TTL_SECS.to_string())
            .header("Urgency", "high")
            .header("Content-Encoding", "aes128gcm")
            .header("Content-Type", "application/octet-stream")
            .body(body)
            .send()
            .await
            .map_err(|e| PushError::Other(format!("web push: {e}")))?;
        let status = resp.status().as_u16();
        if resp.status().is_success() {
            return Ok(());
        }
        let text: String = resp.text().await.unwrap_or_default().chars().take(300).collect();
        if status == 404 || status == 410 || (status == 403 && !text.to_ascii_lowercase().contains("jwt")) {
            // 404/410: the subscription is gone (RFC 8030 §7.3). 403: the subscription was made for
            // another VAPID key (RFC 8292 §4.2, e.g. the server's key file was replaced); it never
            // works again with ours, the browser subscribes anew at its next start. Apple also answers
            // 403 for a bad or expired token of ours ("BadJwtToken", "ExpiredJwtToken"): that is our
            // fault, not the subscription's, so it is kept.
            Err(PushError::InvalidToken(format!("web push {status}: {text}")))
        } else {
            Err(PushError::Other(format!("web push {status}: {text}")))
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::push::{Alert, PushProvider};
    use ring::signature::{UnparsedPublicKey, ECDSA_P256_SHA256_FIXED};

    fn d(s: &str) -> Vec<u8> {
        b64url(&s.replace([' ', '\n'], "")).unwrap()
    }

    #[test]
    fn matches_the_example_of_rfc_8291() {
        // RFC 8291, section 5 and appendix A.
        let body = encrypt_with(
            &d("kyrL1jIIOHEzg3sM2ZWRHDRB62YACZhhSlknJ672kSs"),
            &d("BP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A8"),
            &d("BCVxsr7N_eNgVRqvHtD0zTZsEc6-VV-JvLexhqUzORcxaOzi6-AYWXvTBHm4bjyPjs7Vd8pZGH6SRpkNtoIAiw4"),
            &d("BTBZMqHH6r4Tts7J_aSIgg"),
            &d("DGv6ra1nlYgDCS1FRnbzlw").try_into().unwrap(),
            b"When I grow up, I want to be a watermelon",
        );
        assert_eq!(
            URL_SAFE_NO_PAD.encode(body),
            "DGv6ra1nlYgDCS1FRnbzlwAAEABBBP4z9KsN6nGRTbVYI_c7VJSPQTBtkgcy27mlmlMoZIIgDll6e3vCYLocInmYWAmS6TlzAC8wEqKK6PBru3jl7A_yl95bQpu6cVPTpK4Mqgkf1CXztLVBSt2Ks3oZwbuwXPXLWyouBWLVWGNWQexSgSxsj_Qulcy4a-fN"
        );
    }

    /// The browser's side (RFC 8291 section 3.4), for the round trip.
    fn decrypt(ua_private: agreement::EphemeralPrivateKey, ua_public: &[u8], auth: &[u8], body: &[u8]) -> Vec<u8> {
        let salt = &body[..16];
        assert_eq!(u32::from_be_bytes(body[16..20].try_into().unwrap()), RECORD_SIZE);
        let id_len = body[20] as usize;
        let as_public = &body[21..21 + id_len];
        let peer = agreement::UnparsedPublicKey::new(&agreement::ECDH_P256, as_public);
        let secret = agreement::agree_ephemeral(ua_private, &peer, |s| s.to_vec()).unwrap();
        let key_info = [b"WebPush: info\0".as_slice(), ua_public, as_public].concat();
        let ikm = hkdf(auth, &secret, &key_info, 32);
        let cek = hkdf(salt, &ikm, b"Content-Encoding: aes128gcm\0", 16);
        let nonce = hkdf(salt, &ikm, b"Content-Encoding: nonce\0", 12);
        let key = aead::LessSafeKey::new(aead::UnboundKey::new(&aead::AES_128_GCM, &cek).unwrap());
        let mut record = body[21 + id_len..].to_vec();
        let plain = key.open_in_place(aead::Nonce::try_assume_unique_for_key(&nonce).unwrap(), aead::Aad::empty(), &mut record).unwrap();
        assert_eq!(plain.last(), Some(&2));
        plain[..plain.len() - 1].to_vec()
    }

    struct Browser {
        private: agreement::EphemeralPrivateKey,
        public: Vec<u8>,
        auth: Vec<u8>,
    }

    fn browser() -> Browser {
        let rng = SystemRandom::new();
        let private = agreement::EphemeralPrivateKey::generate(&agreement::ECDH_P256, &rng).unwrap();
        let public = private.compute_public_key().unwrap().as_ref().to_vec();
        let mut auth = vec![0; 16];
        rng.fill(&mut auth).unwrap();
        Browser { private, public, auth }
    }

    #[test]
    fn the_browser_decrypts_what_the_server_encrypts() {
        let b = browser();
        let body = encrypt(&b.public, &b.auth, "Tu es là ?".as_bytes()).unwrap();
        assert_eq!(decrypt(b.private, &b.public, &b.auth, &body), "Tu es là ?".as_bytes());
    }

    fn verify_vapid(authorization: &str, public_key: &str) -> serde_json::Value {
        let rest = authorization.strip_prefix("vapid t=").unwrap();
        let (jwt, k) = rest.split_once(", k=").unwrap();
        assert_eq!(k, public_key);
        let (signed, signature) = jwt.rsplit_once('.').unwrap();
        UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, d(k)).verify(signed.as_bytes(), &d(signature)).expect("valid ES256 signature");
        let (header, claims) = signed.split_once('.').unwrap();
        assert_eq!(serde_json::from_slice::<serde_json::Value>(&d(header)).unwrap(), json!({ "typ": "JWT", "alg": "ES256" }));
        serde_json::from_slice(&d(claims)).unwrap()
    }

    #[test]
    fn the_key_is_created_once_then_read_back_and_signs_vapid_tokens() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("secrets/web-push-vapid.pem");
        let key = VapidKey::load_or_generate(&path).unwrap();
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(std::fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o600);
        }
        assert!(std::fs::read_to_string(&path).unwrap().starts_with("-----BEGIN PRIVATE KEY-----\n"));
        let again = VapidKey::load_or_generate(&path).unwrap();
        assert_eq!(again.public_key(), key.public_key(), "the same key after a restart");
        assert_eq!(d(&key.public_key()).len(), 65);

        let claims = verify_vapid(&key.authorization("https://fcm.googleapis.com", "https://bije.example", 1_800_000_000).unwrap(), &key.public_key());
        assert_eq!(claims, json!({ "aud": "https://fcm.googleapis.com", "exp": 1_800_000_000u64 + 12 * 3600, "sub": "https://bije.example" }));
    }

    fn subscription(endpoint: &str) -> Subscription {
        let b = browser();
        Subscription { endpoint: endpoint.into(), keys: SubscriptionKeys { p256dh: URL_SAFE_NO_PAD.encode(&b.public), auth: URL_SAFE_NO_PAD.encode(&b.auth) } }
    }

    #[test]
    fn only_known_push_services_over_https() {
        for ok in [
            "https://fcm.googleapis.com/fcm/send/abc",
            "https://updates.push.services.mozilla.com/wpush/v2/abc",
            "https://web.push.apple.com/QGx",
            "https://wns2-par02p.notify.windows.com/w/?token=abc",
        ] {
            assert!(subscription(ok).validate(false).is_ok(), "{ok}");
        }
        for bad in ["http://fcm.googleapis.com/x", "https://evil.example/x", "https://googleapis.com.evil.example/x", "https://127.0.0.1/x", "pas une url"] {
            assert!(subscription(bad).validate(false).is_err(), "{bad}");
        }
        assert!(subscription("http://127.0.0.1:9/push").validate(true).is_ok(), "tests: a local fake push service");
        assert!(subscription("pas une url").validate(true).is_err());
    }

    #[test]
    fn keys_must_have_the_right_sizes() {
        let mut s = subscription("https://fcm.googleapis.com/x");
        s.keys.auth = URL_SAFE_NO_PAD.encode([0u8; 15]);
        assert!(s.clone().validate(false).is_err());
        s.keys.auth = format!("{}==", URL_SAFE_NO_PAD.encode([0u8; 16]));
        assert!(s.clone().validate(false).is_ok(), "padding is accepted");
        s.keys.p256dh = URL_SAFE_NO_PAD.encode([4u8; 33]);
        assert!(s.validate(false).is_err());
    }

    fn notification(token: String) -> PushNotification {
        PushNotification {
            provider: PushProvider::WebPush,
            device_token: token,
            alert: Some(Alert { title: "Alice".into(), body: "salut".into() }),
            badge: Some(1),
            server: "https://bije.example.org".into(),
            thread_id: None,
            conversation_id: Some(uuid::Uuid::nil()),
            seq: Some(7),
            message_id: Some(uuid::Uuid::max()),
            bijou_id: None,
            bijou_event: None,
            silent: false,
        }
    }

    /// A fake push service on 127.0.0.1: answers `status`, hands over what it got.
    async fn push_service(status: u16) -> (String, tokio::sync::oneshot::Receiver<(axum::http::HeaderMap, bytes::Bytes)>) {
        push_service_saying(status, "").await
    }

    /// Same, answering `answer` along with `status`.
    async fn push_service_saying(
        status: u16,
        answer: &'static str,
    ) -> (String, tokio::sync::oneshot::Receiver<(axum::http::HeaderMap, bytes::Bytes)>) {
        let (tx, rx) = tokio::sync::oneshot::channel();
        let tx = std::sync::Arc::new(std::sync::Mutex::new(Some(tx)));
        let app = axum::Router::new().route(
            "/push/{id}",
            axum::routing::post(move |headers: axum::http::HeaderMap, body: bytes::Bytes| {
                let tx = tx.clone();
                async move {
                    if let Some(tx) = tx.lock().unwrap().take() {
                        let _ = tx.send((headers, body));
                    }
                    (axum::http::StatusCode::from_u16(status).unwrap(), answer)
                }
            }),
        );
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
        (format!("http://{addr}/push/abc"), rx)
    }

    #[tokio::test]
    async fn sends_an_encrypted_signed_message_the_browser_can_read() {
        let (endpoint, got) = push_service(201).await;
        let b = browser();
        let sub = Subscription { endpoint: endpoint.clone(), keys: SubscriptionKeys { p256dh: URL_SAFE_NO_PAD.encode(&b.public), auth: URL_SAFE_NO_PAD.encode(&b.auth) } };
        let dir = tempfile::tempdir().unwrap();
        let key = std::sync::Arc::new(VapidKey::load_or_generate(&dir.path().join("k.pem")).unwrap());
        let sender = WebPushSender::new(key.clone(), "mailto:admin@bije.example".into()).unwrap();
        sender.send(notification(sub.to_column())).await.unwrap();

        let (headers, body) = got.await.unwrap();
        assert_eq!(headers["content-encoding"], "aes128gcm");
        assert_eq!(headers["ttl"], "86400");
        assert_eq!(headers["urgency"], "high");
        let claims = verify_vapid(headers["authorization"].to_str().unwrap(), &key.public_key());
        let origin = endpoint.trim_end_matches("/push/abc");
        assert_eq!(claims["aud"], origin);
        assert_eq!(claims["sub"], "mailto:admin@bije.example");
        let plain: serde_json::Value = serde_json::from_slice(&decrypt(b.private, &b.public, &b.auth, &body)).unwrap();
        assert_eq!(plain, json!({
            "type": "message", "title": "Alice", "body": "salut", "conversation_id": "00000000-0000-0000-0000-000000000000",
            "seq": 7, "message_id": "ffffffff-ffff-ffff-ffff-ffffffffffff", "server": "https://bije.example.org"
        }));
    }

    #[test]
    fn a_bijou_payload_names_the_bijou() {
        let mut n = notification("t".into());
        n.conversation_id = None;
        n.seq = None;
        n.message_id = None;
        n.bijou_id = Some(uuid::Uuid::max());
        assert_eq!(payload(&n), json!({
            "type": "bijou", "title": "Alice", "body": "salut", "conversation_id": null,
            "seq": null, "message_id": null, "bijou_id": "ffffffff-ffff-ffff-ffff-ffffffffffff",
            "server": "https://bije.example.org"
        }));
    }

    #[test]
    fn a_bijou_change_says_what_happened() {
        let mut n = notification("t".into());
        n.bijou_id = Some(uuid::Uuid::max());
        n.bijou_event = Some("changed");
        assert_eq!(payload(&n)["bijou_event"], "changed");
        n.bijou_event = None;
        assert!(payload(&n).get("bijou_event").is_none());
    }

    #[tokio::test]
    async fn a_gone_subscription_is_invalid_other_errors_are_not() {
        let dir = tempfile::tempdir().unwrap();
        let key = std::sync::Arc::new(VapidKey::load_or_generate(&dir.path().join("k.pem")).unwrap());
        let sender = WebPushSender::new(key, "mailto:a@b.c".into()).unwrap();
        for (status, answer, invalid) in [
            (410, "", true),
            (404, "", true),
            // Subscribed with another VAPID key (FCM's and Apple's wording).
            (403, "the key in the authorization header does not correspond to the sender ID", true),
            (403, r#"{"reason":"VapidPkHashMismatch"}"#, true),
            // Our own token is wrong: the subscription stays.
            (403, r#"{"reason":"BadJwtToken"}"#, false),
            (403, r#"{"reason":"ExpiredJwtToken"}"#, false),
            (429, "", false),
            (500, "", false),
        ] {
            let (endpoint, _got) = push_service_saying(status, answer).await;
            let result = sender.send(notification(subscription(&endpoint).to_column())).await;
            assert_eq!(matches!(result, Err(PushError::InvalidToken(_))), invalid, "{status} {answer}: {result:?}");
            assert!(result.is_err());
        }
        // Silent pushes never leave: the browser would show a notification for them.
        let mut silent = notification("not even json".into());
        silent.silent = true;
        silent.alert = None;
        assert!(sender.send(silent).await.is_ok());
    }
}
