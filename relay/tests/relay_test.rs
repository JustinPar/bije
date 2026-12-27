//! The relay over HTTP, with a fake Apple and Google and a fake Bije server answering the challenge.

use std::{
    collections::HashSet,
    net::SocketAddr,
    sync::{Arc, Mutex},
};

use axum::{extract::Path, http::StatusCode, routing::get, Router};
use bije_push::{
    apns::ApnsPushType,
    fake::{FakeApns, FakeFcm},
};
use bije_relay::{router, Config, RelayState, Senders};
use serde_json::{json, Value};

const SECRET: &str = "a test secret of at least thirty-two bytes";

struct Relay {
    base: String,
    http: reqwest::Client,
    apns: Arc<FakeApns>,
    sandbox: Arc<FakeApns>,
    fcm: Arc<FakeFcm>,
}

async fn serve(app: Router) -> String {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, app.into_make_service_with_connect_info::<SocketAddr>()).await.unwrap() });
    format!("http://{addr}")
}

async fn relay_with(customize: impl FnOnce(&mut Config, &mut Senders)) -> Relay {
    let (apns, sandbox, fcm) = (Arc::new(FakeApns::default()), Arc::new(FakeApns::default()), Arc::new(FakeFcm::default()));
    let mut senders = Senders { apns: Some(apns.clone()), apns_sandbox: Some(sandbox.clone()), fcm: Some(fcm.clone()) };
    let mut config = Config::for_tests(SECRET);
    customize(&mut config, &mut senders);
    let base = serve(router(RelayState::new(config, senders).unwrap())).await;
    Relay { base, http: reqwest::Client::new(), apns, sandbox, fcm }
}

async fn relay() -> Relay {
    relay_with(|_, _| {}).await
}

/// A Bije server's `/.well-known/bije-relay/{nonce}`: answers the nonces it was given.
async fn bije_server(answer: impl Fn(&str) -> (StatusCode, String) + Send + Sync + 'static) -> String {
    let answer = Arc::new(answer);
    serve(Router::new().route(
        "/.well-known/bije-relay/{nonce}",
        get(move |Path(nonce): Path<String>| {
            let answer = answer.clone();
            async move { answer(&nonce) }
        }),
    ))
    .await
}

async fn honest_server() -> (String, Arc<Mutex<HashSet<String>>>) {
    let pending: Arc<Mutex<HashSet<String>>> = Arc::default();
    let p = pending.clone();
    let url = bije_server(move |nonce| {
        if p.lock().unwrap().contains(nonce) { (StatusCode::OK, nonce.to_string()) } else { (StatusCode::NOT_FOUND, String::new()) }
    })
    .await;
    (url, pending)
}

impl Relay {
    async fn register_raw(&self, public_url: &str, nonce: &str) -> reqwest::Response {
        self.http.post(format!("{}/v1/servers", self.base)).json(&json!({ "public_url": public_url, "nonce": nonce })).send().await.unwrap()
    }

    /// Registers an honest fake server; returns its address and token.
    async fn register(&self) -> (String, String) {
        let (url, pending) = honest_server().await;
        let nonce = "nonce-0123456789abcdef";
        pending.lock().unwrap().insert(nonce.into());
        let resp = self.register_raw(&url, nonce).await;
        assert_eq!(resp.status(), 200);
        let body: Value = resp.json().await.unwrap();
        assert_eq!(body["server"], url);
        (url, body["token"].as_str().unwrap().to_string())
    }

    async fn push(&self, token: &str, body: Value) -> reqwest::Response {
        self.http.post(format!("{}/v1/push", self.base)).bearer_auth(token).json(&body).send().await.unwrap()
    }
}

/// An APNs device token (hexadecimal, 64 characters) made from a name.
fn hex_token(name: &str) -> String {
    let hex: String = name.bytes().map(|b| format!("{b:02x}")).collect();
    format!("{hex:0<64}")
}

fn apns_body(token: &str) -> Value {
    let token = hex_token(token);
    json!({ "platform": "apns", "token": token, "key_id": "k1", "payload": "c2VhbGVkIGNvbnRlbnQ=", "kind": "message" })
}

async fn error_code(resp: reqwest::Response) -> (u16, String) {
    let status = resp.status().as_u16();
    let body: Value = resp.json().await.unwrap();
    (status, body["error"].as_str().unwrap_or_default().to_string())
}

#[tokio::test]
async fn a_server_that_answers_the_challenge_gets_a_token_and_can_push_to_apple() {
    let r = relay().await;
    let (_, token) = r.register().await;
    let resp = r.push(&token, apns_body("device-1")).await;
    assert_eq!(resp.status(), 204);
    let sent = r.apns.sent();
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0].device_token, hex_token("device-1"));
    assert_eq!(sent[0].push_type, ApnsPushType::Alert);
    assert!(sent[0].high_priority);
    assert_eq!(sent[0].payload, json!({
        "aps": { "alert": { "body": "Nouveau message" }, "mutable-content": 1, "sound": "default", "content-available": 1 },
        "key_id": "k1", "p": "c2VhbGVkIGNvbnRlbnQ="
    }));
    assert!(r.sandbox.sent().is_empty());
}

#[tokio::test]
async fn a_silent_push_to_the_sandbox_has_no_alert_and_keeps_its_collapse_id() {
    let r = relay().await;
    let (_, token) = r.register().await;
    let body = json!({ "platform": "apns_sandbox", "token": hex_token("dev"), "key_id": "k1", "payload": "AAAA", "kind": "silent", "collapse_id": "read" });
    assert_eq!(r.push(&token, body).await.status(), 204);
    let sent = r.sandbox.sent();
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0].push_type, ApnsPushType::Background);
    assert!(!sent[0].high_priority);
    assert_eq!(sent[0].collapse_id.as_deref(), Some("read"));
    assert_eq!(sent[0].payload, json!({ "aps": { "content-available": 1 }, "key_id": "k1", "p": "AAAA" }));
}

#[tokio::test]
async fn android_gets_a_data_message_with_the_key_id_and_the_content() {
    let r = relay().await;
    let (_, token) = r.register().await;
    let body = json!({ "platform": "fcm", "token": "android-1", "key_id": "k2", "payload": "AAAA", "kind": "message", "priority": "normal" });
    assert_eq!(r.push(&token, body).await.status(), 204);
    let sent = r.fcm.sent();
    assert_eq!(sent.len(), 1);
    assert_eq!(sent[0].body(), json!({ "message": {
        "token": "android-1",
        "data": { "key_id": "k2", "p": "AAAA", "kind": "message" },
        "android": { "priority": "normal" },
    } }));
}

#[tokio::test]
async fn a_challenge_not_answered_with_the_nonce_is_refused_without_saying_why() {
    let r = relay().await;
    let (url, _) = honest_server().await; // knows no nonce: 404
    assert_eq!(error_code(r.register_raw(&url, "nonce-0123456789abcdef").await).await, (403, "challenge_failed".into()));
    let echo_other = bije_server(|_| (StatusCode::OK, "something else".into())).await;
    assert_eq!(error_code(r.register_raw(&echo_other, "nonce-0123456789abcdef").await).await, (403, "challenge_failed".into()));
    let resp = r.register_raw("http://127.0.0.1:1", "nonce-0123456789abcdef").await;
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["error"], "challenge_failed");
    assert!(!body["message"].as_str().unwrap().contains("connect"), "no detail for the caller: {body}");
    assert_eq!(error_code(r.register_raw(&url, "short").await).await, (400, "bad_request".into()));
}

#[tokio::test]
async fn an_https_address_is_required_outside_the_tests() {
    let r = relay_with(|c, _| c.allow_http = false).await;
    let (url, pending) = honest_server().await;
    pending.lock().unwrap().insert("nonce-0123456789abcdef".into());
    assert_eq!(error_code(r.register_raw(&url, "nonce-0123456789abcdef").await).await, (400, "bad_request".into()));
}

#[tokio::test]
async fn outside_the_tests_the_relay_calls_no_private_address() {
    let r = relay_with(|c, _| c.allow_http = false).await;
    for url in ["https://127.0.0.1", "https://[::1]", "https://169.254.169.254", "https://10.0.0.1", "https://[::ffff:127.0.0.1]", "https://localhost"] {
        assert_eq!(error_code(r.register_raw(url, "nonce-0123456789abcdef").await).await, (403, "challenge_failed".into()), "{url}");
    }
    for url in ["https://bije.example.org:8443", "https://bije.example.org/bije", "http://bije.example.org"] {
        assert_eq!(error_code(r.register_raw(url, "nonce-0123456789abcdef").await).await, (400, "bad_request".into()), "{url}");
    }
}

#[tokio::test]
async fn registrations_are_limited_per_calling_address() {
    let r = relay().await;
    // Ten servers from one address: each answers, then the address has used its minute.
    for _ in 0..10 {
        r.register().await;
    }
    let (url, pending) = honest_server().await;
    pending.lock().unwrap().insert("nonce-0123456789abcdef".into());
    assert_eq!(error_code(r.register_raw(&url, "nonce-0123456789abcdef").await).await, (429, "rate_limited".into()));
}

#[tokio::test]
async fn behind_a_trusted_proxy_the_forwarded_address_is_counted() {
    let r = relay_with(|c, _| c.trust_proxy = true).await;
    let register_from = |ip: &'static str| {
        let r = &r;
        async move {
            let (url, pending) = honest_server().await;
            pending.lock().unwrap().insert("nonce-0123456789abcdef".into());
            let body = json!({ "public_url": url, "nonce": "nonce-0123456789abcdef" });
            let resp = r.http.post(format!("{}/v1/servers", r.base)).header("x-forwarded-for", format!("6.6.6.6, {ip}")).json(&body).send().await.unwrap();
            resp.status().as_u16()
        }
    };
    for _ in 0..10 {
        assert_eq!(register_from("1.2.3.4").await, 200);
    }
    assert_eq!(register_from("1.2.3.4").await, 429);
    assert_eq!(register_from("5.6.7.8").await, 200, "another caller");
}

#[tokio::test]
async fn device_tokens_have_their_platform_s_shape() {
    let r = relay().await;
    let (_, token) = r.register().await;
    let mut body = apns_body("d");
    body["token"] = json!("not-hex");
    assert_eq!(error_code(r.push(&token, body.clone()).await).await, (400, "bad_request".into()));
    body["token"] = json!("a".repeat(201));
    assert_eq!(error_code(r.push(&token, body).await).await, (400, "bad_request".into()));
    let fcm = json!({ "platform": "fcm", "token": "x".repeat(513), "key_id": "k", "payload": "AAAA" });
    assert_eq!(error_code(r.push(&token, fcm).await).await, (400, "bad_request".into()));
}

#[tokio::test]
async fn each_device_has_its_rate() {
    let r = relay_with(|c, _| c.device_rate_per_minute = 2).await;
    let (_, token) = r.register().await;
    assert_eq!(r.push(&token, apns_body("a")).await.status(), 204);
    assert_eq!(r.push(&token, apns_body("a")).await.status(), 204);
    assert_eq!(error_code(r.push(&token, apns_body("a")).await).await, (429, "rate_limited".into()));
    assert_eq!(r.push(&token, apns_body("b")).await.status(), 204, "another device is not slowed");
}

#[tokio::test]
async fn a_forged_or_missing_token_is_refused() {
    let r = relay().await;
    let (_, token) = r.register().await;
    let (claims, _) = token.split_once('.').unwrap();
    assert_eq!(error_code(r.push(&format!("{claims}.AAAA"), apns_body("d")).await).await, (401, "invalid_server_token".into()));
    let other = relay_with(|c, _| c.secret = "another secret, also thirty-two bytes long".into()).await;
    assert_eq!(error_code(other.push(&token, apns_body("d")).await).await, (401, "invalid_server_token".into()));
    let resp = r.http.post(format!("{}/v1/push", r.base)).json(&apns_body("d")).send().await.unwrap();
    assert_eq!(error_code(resp).await, (401, "invalid_server_token".into()));
    assert!(r.apns.sent().is_empty());
}

#[tokio::test]
async fn an_invalid_device_token_comes_back_as_such() {
    let r = relay().await;
    let (_, token) = r.register().await;
    r.apns.mark_invalid(&hex_token("gone"));
    assert_eq!(error_code(r.push(&token, apns_body("gone")).await).await, (410, "invalid_device_token".into()));
    r.fcm.mark_invalid("gone");
    let body = json!({ "platform": "fcm", "token": "gone", "key_id": "k", "payload": "AAAA" });
    assert_eq!(error_code(r.push(&token, body).await).await, (410, "invalid_device_token".into()));
    r.apns.set_failing(true);
    assert_eq!(error_code(r.push(&token, apns_body("ok")).await).await, (502, "push_failed".into()));
}

#[tokio::test]
async fn the_payload_is_base64_of_3_kb_at_most() {
    let r = relay().await;
    let (_, token) = r.register().await;
    let mut body = apns_body("d");
    body["payload"] = json!("A".repeat(3072));
    assert_eq!(r.push(&token, body.clone()).await.status(), 204);
    body["payload"] = json!("A".repeat(3076));
    assert_eq!(error_code(r.push(&token, body.clone()).await).await, (413, "payload_too_large".into()));
    body["payload"] = json!("pas du base64 !");
    assert_eq!(error_code(r.push(&token, body.clone()).await).await, (400, "bad_request".into()));
    let mut body = apns_body("d");
    body["key_id"] = json!("k".repeat(33));
    assert_eq!(error_code(r.push(&token, body).await).await, (400, "bad_request".into()));
    let mut body = apns_body("d");
    body["platform"] = json!("windows");
    assert_eq!(error_code(r.push(&token, body).await).await, (400, "bad_request".into()));
}

#[tokio::test]
async fn each_server_has_its_rate() {
    let r = relay_with(|c, _| c.rate_per_minute = 2).await;
    let (_, a) = r.register().await;
    let (_, b) = r.register().await;
    assert_eq!(r.push(&a, apns_body("d")).await.status(), 204);
    assert_eq!(r.push(&a, apns_body("d")).await.status(), 204);
    assert_eq!(error_code(r.push(&a, apns_body("d")).await).await, (429, "rate_limited".into()));
    assert_eq!(r.push(&b, apns_body("d")).await.status(), 204, "another server is not slowed");
}

#[tokio::test]
async fn a_denied_server_can_neither_register_nor_push() {
    let r = relay().await;
    let (url, token) = r.register().await;
    let denied = relay_with(|c, _| c.deny = bije_relay::config::parse_deny("127.0.0.1")).await;
    let (_, pending) = honest_server().await;
    pending.lock().unwrap().insert("nonce-0123456789abcdef".into());
    assert_eq!(error_code(denied.register_raw(&url, "nonce-0123456789abcdef").await).await, (403, "server_denied".into()));
    // The same secret: the token is valid, the server is not.
    assert_eq!(error_code(denied.push(&token, apns_body("d")).await).await, (403, "server_denied".into()));
}

#[tokio::test]
async fn a_platform_without_keys_is_unavailable() {
    let r = relay_with(|_, s| s.fcm = None).await;
    let (_, token) = r.register().await;
    let body = json!({ "platform": "fcm", "token": "a", "key_id": "k", "payload": "AAAA" });
    assert_eq!(error_code(r.push(&token, body).await).await, (503, "platform_unavailable".into()));
    let health: Value = r.http.get(format!("{}/health", r.base)).send().await.unwrap().json().await.unwrap();
    assert_eq!(health["status"], "ok");
    assert_eq!(health["apns"], true);
    assert_eq!(health["fcm"], false);
}
