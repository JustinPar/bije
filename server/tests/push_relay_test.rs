//! Notifications through the push relay (#13): a fake relay that runs the challenge against the test server, records
//! the pushes and answers like the real one (`relay/`).

mod common;

use std::sync::{Arc, Mutex};

use axum::{extract::State, http::{HeaderMap, StatusCode}, routing::post, Json, Router};
use base64::{engine::general_purpose::STANDARD, Engine};
use common::{Session, TestApp};
use crypto_box::{aead::OsRng, SecretKey};
use serde_json::{json, Value};

#[derive(Default)]
struct Fake {
    /// The test server's address, for the challenge (known once it runs).
    server_base: Option<String>,
    registrations: Vec<Value>,
    valid_tokens: Vec<String>,
    pushes: Vec<Value>,
    invalid_devices: Vec<String>,
    /// Every `POST /v1/servers`, answered or not.
    registration_attempts: usize,
    /// Registrations answer 403 `challenge_failed`.
    refuse_registrations: bool,
    /// Pushes answer 502 `push_failed` (Apple or Google refused, or is down).
    failing: bool,
}

#[derive(Clone, Default)]
struct FakeRelay(Arc<Mutex<Fake>>);

impl FakeRelay {
    fn pushes(&self) -> Vec<Value> {
        self.0.lock().unwrap().pushes.clone()
    }
    fn registrations(&self) -> usize {
        self.0.lock().unwrap().registrations.len()
    }
    /// The relay changed its secret: every token it gave is refused.
    fn forget_tokens(&self) {
        self.0.lock().unwrap().valid_tokens.clear();
    }
    async fn wait_pushes(&self, n: usize) -> Vec<Value> {
        for _ in 0..100 {
            let pushes = self.pushes();
            if pushes.len() >= n {
                return pushes;
            }
            tokio::time::sleep(std::time::Duration::from_millis(20)).await;
        }
        panic!("expected {n} relayed push(es), got {:?}", self.pushes());
    }
}

fn error(status: StatusCode, code: &str) -> (StatusCode, Json<Value>) {
    (status, Json(json!({ "error": code, "message": code })))
}

async fn register(State(relay): State<FakeRelay>, Json(body): Json<Value>) -> (StatusCode, Json<Value>) {
    let base = {
        let mut fake = relay.0.lock().unwrap();
        fake.registration_attempts += 1;
        if fake.refuse_registrations {
            return error(StatusCode::FORBIDDEN, "challenge_failed");
        }
        fake.server_base.clone().unwrap()
    };
    let nonce = body["nonce"].as_str().unwrap().to_string();
    let resp = reqwest::get(format!("{base}/.well-known/bije-relay/{nonce}")).await.unwrap();
    if resp.status() != 200 || resp.text().await.unwrap() != nonce {
        return error(StatusCode::FORBIDDEN, "challenge_failed");
    }
    let mut fake = relay.0.lock().unwrap();
    fake.registrations.push(body.clone());
    let token = format!("server-token-{}", fake.registrations.len());
    fake.valid_tokens.push(token.clone());
    (StatusCode::OK, Json(json!({ "token": token, "server": body["public_url"], "issued_at": 0 })))
}

async fn push(State(relay): State<FakeRelay>, headers: HeaderMap, Json(body): Json<Value>) -> (StatusCode, Json<Value>) {
    let token = headers["authorization"].to_str().unwrap().trim_start_matches("Bearer ").to_string();
    let mut fake = relay.0.lock().unwrap();
    if !fake.valid_tokens.contains(&token) {
        return error(StatusCode::UNAUTHORIZED, "invalid_server_token");
    }
    fake.pushes.push(body.clone());
    if fake.invalid_devices.iter().any(|t| body["token"] == t.as_str()) {
        return error(StatusCode::GONE, "invalid_device_token");
    }
    if fake.failing {
        return error(StatusCode::BAD_GATEWAY, "push_failed");
    }
    (StatusCode::NO_CONTENT, Json(Value::Null))
}

/// A test server whose `PUSH_RELAY_URL` is a fake relay.
async fn app_with_relay() -> (TestApp, FakeRelay) {
    app_with_relay_and(|_| {}).await
}

/// The server's own APNs keys (production) and FCM account: it can still send directly.
fn with_direct_keys(c: &mut bijsender::config::Config) {
    c.apns = Some(bijsender::config::ApnsConfig {
        key_path: "/nonexistent/AuthKey.p8".into(),
        key_id: "K".into(),
        team_id: "T".into(),
        bundle_id: "org.example.bije".into(),
        sandbox: false,
    });
    c.fcm_service_account = Some("/nonexistent/fcm.json".into());
}

async fn app_with_relay_and(customize: impl FnOnce(&mut bijsender::config::Config)) -> (TestApp, FakeRelay) {
    let relay = FakeRelay::default();
    let router = Router::new().route("/v1/servers", post(register)).route("/v1/push", post(push)).with_state(relay.clone());
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    let app = TestApp::spawn_with(|c| {
        c.public_url = "https://bije.example.org/".into();
        c.push_relay_url = Some(url);
        customize(c);
    })
    .await;
    relay.0.lock().unwrap().server_base = Some(app.base.clone());
    (app, relay)
}

struct DeviceKey {
    secret: SecretKey,
    public_b64: String,
}

fn device_key() -> DeviceKey {
    let secret = SecretKey::generate(&mut OsRng);
    let public_b64 = STANDARD.encode(secret.public_key().as_bytes());
    DeviceKey { secret, public_b64 }
}

async fn set_push_token(app: &TestApp, s: &Session, body: Value) {
    let resp = app.auth_post(s, "/devices/push-token").json(&body).send().await.unwrap();
    assert_eq!(resp.status(), 204, "{}", resp.text().await.unwrap());
}

/// The sealed content of a relayed push, opened with the device's key.
fn open(key: &DeviceKey, push: &Value) -> Value {
    let sealed = STANDARD.decode(push["payload"].as_str().unwrap()).unwrap();
    serde_json::from_slice(&key.secret.unseal(&sealed).expect("sealed for this key")).unwrap()
}

#[tokio::test]
async fn a_device_with_a_push_key_gets_its_notification_sealed_through_the_relay() {
    let (app, relay) = app_with_relay().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let key = device_key();
    set_push_token(&app, &bob, json!({ "apns_token": "tok-bob", "push_key": key.public_b64, "key_id": "bob-k1", "computes_badge": true })).await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let message = app.send_text(&alice, conv, "On dîne à 20 h ?").await;

    let pushes = relay.wait_pushes(1).await;
    let p = &pushes[0];
    assert_eq!(p["platform"], "apns");
    assert_eq!(p["token"], "tok-bob");
    assert_eq!(p["key_id"], "bob-k1");
    assert_eq!(p["kind"], "message");
    assert_eq!(open(&key, p), json!({
        "server": "https://bije.example.org",
        "kind": "message",
        "title": "Alice dans Famille",
        "body": "On dîne à 20 h ?",
        "conversation_id": conv,
        "message_id": message["id"],
        "seq": message["seq"],
        "thread_id": conv.to_string(),
    }), "no badge: the app computes it");
    assert!(app.push.sent().is_empty(), "nothing sent directly");
    assert_eq!(relay.registrations(), 1);
    assert_eq!(relay.0.lock().unwrap().registrations[0]["public_url"], "https://bije.example.org");
    let saved: String = sqlx::query_scalar("SELECT token FROM push_relay").fetch_one(&app.db).await.unwrap();
    assert_eq!(saved, "server-token-1", "kept for the next start");

    // A second message: the same token, no new registration.
    app.send_text(&alice, conv, "?").await;
    relay.wait_pushes(2).await;
    assert_eq!(relay.registrations(), 1);
}

#[tokio::test]
async fn a_device_without_a_push_key_is_still_sent_directly() {
    let (app, relay) = app_with_relay().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_push_token(&app, &bob, json!({ "apns_token": "tok-old-app" })).await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.send_text(&alice, conv, "salut").await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].device_token, "tok-old-app");
    assert!(relay.pushes().is_empty());
    assert_eq!(relay.registrations(), 0);
}

#[tokio::test]
async fn android_and_a_development_iphone_name_their_platform_and_read_updates_are_silent() {
    let (app, relay) = app_with_relay().await;
    let alice = app.register("Alice").await;
    let bob_android = app.register("Bob").await;
    let android_key = device_key();
    set_push_token(&app, &bob_android, json!({ "fcm_token": "fcm-bob", "push_key": android_key.public_b64, "key_id": "a1" })).await;
    let bob_iphone = app.second_device(&bob_android, "Bob").await;
    let iphone_key = device_key();
    set_push_token(&app, &bob_iphone, json!({ "apns_token": "dev-bob", "push_key": iphone_key.public_b64, "key_id": "i1", "apns_sandbox": true })).await;
    let conv = app.create_direct(&alice, bob_android.user_id).await;
    app.send_text(&alice, conv, "1").await;
    let pushes = relay.wait_pushes(2).await;
    let by_token = |pushes: &[Value], t: &str| pushes.iter().find(|p| p["token"] == t).cloned().unwrap();
    assert_eq!(by_token(&pushes, "fcm-bob")["platform"], "fcm");
    assert_eq!(open(&android_key, &by_token(&pushes, "fcm-bob"))["badge"], 1, "Android keeps its badge");
    assert_eq!(by_token(&pushes, "dev-bob")["platform"], "apns_sandbox");
    assert_eq!(open(&iphone_key, &by_token(&pushes, "dev-bob"))["badge"], 1);
    relay.0.lock().unwrap().pushes.clear();

    app.auth_put(&bob_android, &format!("/conversations/{conv}/read")).json(&json!({ "seq": 1 })).send().await.unwrap();
    let pushes = relay.wait_pushes(1).await;
    let p = &pushes[0];
    assert_eq!(p["token"], "dev-bob");
    assert_eq!(p["kind"], "silent");
    assert_eq!(p["collapse_id"], "read");
    assert_eq!(open(&iphone_key, p), json!({ "server": "https://bije.example.org", "kind": "read", "badge": 0 }));
}

#[tokio::test]
async fn a_bijou_notice_through_the_relay_opens_the_bijou() {
    use bijsender::push::fanout::{notify_users, Notice};
    let (app, relay) = app_with_relay().await;
    let lea = app.register("Léa").await;
    let key = device_key();
    set_push_token(&app, &lea, json!({ "fcm_token": "fcm-lea", "push_key": key.public_b64, "key_id": "l1" })).await;
    let id = uuid::Uuid::new_v4();
    let notice = Notice { title: "💎 Les 30 ans de Rob".into(), body: "samedi".into(), bijou_id: Some(id), bijou_event: Some("invited"), conversation_id: None };
    notify_users(&app.state, &[lea.user_id], &notice).await.unwrap();
    let content = open(&key, &relay.pushes()[0]);
    assert_eq!(content["kind"], "bijou");
    assert_eq!(content["bijou_id"], id.to_string());
    assert_eq!(content["thread_id"], format!("bijou-{id}"));
    assert_eq!(content["title"], "💎 Les 30 ans de Rob");
}

#[tokio::test]
async fn an_invalid_device_token_from_the_relay_forgets_the_device_token() {
    let (app, relay) = app_with_relay().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let key = device_key();
    set_push_token(&app, &bob, json!({ "apns_token": "tok-gone", "push_key": key.public_b64, "key_id": "k" })).await;
    relay.0.lock().unwrap().invalid_devices.push("tok-gone".into());
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.send_text(&alice, conv, "salut").await;
    relay.wait_pushes(1).await;
    for _ in 0..100 {
        let token: Option<String> = sqlx::query_scalar("SELECT apns_token FROM devices WHERE id = $1").bind(bob.device_id).fetch_one(&app.db).await.unwrap();
        if token.is_none() {
            return;
        }
        tokio::time::sleep(std::time::Duration::from_millis(20)).await;
    }
    panic!("the token was not cleared");
}

#[tokio::test]
async fn a_refused_server_token_is_renewed_and_the_push_sent() {
    let (app, relay) = app_with_relay().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let key = device_key();
    set_push_token(&app, &bob, json!({ "apns_token": "tok-bob", "push_key": key.public_b64, "key_id": "k" })).await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.send_text(&alice, conv, "1").await;
    relay.wait_pushes(1).await;
    relay.forget_tokens();
    app.send_text(&alice, conv, "2").await;
    let pushes = relay.wait_pushes(2).await;
    assert_eq!(open(&key, &pushes[1])["body"], "2");
    assert_eq!(relay.registrations(), 2);
    let saved: String = sqlx::query_scalar("SELECT token FROM push_relay").fetch_one(&app.db).await.unwrap();
    assert_eq!(saved, "server-token-2");
}

#[tokio::test]
async fn at_startup_a_saved_token_is_used_and_a_missing_one_registers() {
    let (app, relay) = app_with_relay().await;
    let client = app.state.relay.clone().unwrap();
    client.ensure_registered().await.unwrap();
    assert_eq!(relay.registrations(), 1, "no token yet: registers (challenge answered)");
    // A restart: a new client finds the saved token.
    let restarted = bijsender::push::relay::RelayClient::from_config(&app.state.config, app.db.clone()).unwrap();
    restarted.ensure_registered().await.unwrap();
    assert_eq!(relay.registrations(), 1);
}

#[tokio::test]
async fn the_challenge_answers_only_a_nonce_under_way() {
    let (app, _relay) = app_with_relay().await;
    let resp = app.get("/.well-known/bije-relay/0123456789abcdef0123").send().await.unwrap();
    assert_eq!(resp.status(), 404);
    let plain = TestApp::spawn().await;
    assert_eq!(plain.get("/.well-known/bije-relay/0123456789abcdef0123").send().await.unwrap().status(), 404);
}

#[tokio::test]
async fn without_a_relay_a_device_with_a_push_key_is_sent_directly() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_push_token(&app, &bob, json!({ "apns_token": "tok-bob", "push_key": device_key().public_b64, "key_id": "k" })).await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.send_text(&alice, conv, "salut").await;
    assert_eq!(app.push.wait_for(1, 2000).await[0].device_token, "tok-bob");
}

#[tokio::test]
async fn the_push_token_route_checks_and_stores_the_push_key() {
    let app = TestApp::spawn().await;
    let bob = app.register("Bob").await;
    let key = device_key().public_b64;
    let status = |body: Value| {
        let app = &app;
        let bob = bob.clone();
        async move { app.auth_post(&bob, "/devices/push-token").json(&body).send().await.unwrap().status().as_u16() }
    };
    assert_eq!(status(json!({ "apns_token": "t", "push_key": key })).await, 400, "push_key without key_id");
    assert_eq!(status(json!({ "apns_token": "t", "key_id": "k" })).await, 400, "key_id without push_key");
    assert_eq!(status(json!({ "apns_token": "t", "push_key": STANDARD.encode([1u8; 31]), "key_id": "k" })).await, 400, "31 bytes");
    assert_eq!(status(json!({ "apns_token": "t", "push_key": key, "key_id": "k".repeat(33) })).await, 400, "key_id too long");
    assert_eq!(status(json!({ "apns_token": "t", "push_key": key, "key_id": "a b" })).await, 400, "key_id with a space");
    assert_eq!(status(json!({ "web_push": { "endpoint": "https://fcm.googleapis.com/fcm/send/x", "keys": { "p256dh": "x", "auth": "y" } }, "push_key": key, "key_id": "k" })).await, 400);
    assert_eq!(status(json!({ "apns_token": "t", "push_key": key, "key_id": "k-1_A", "apns_sandbox": true })).await, 204);
    let row: (Option<String>, Option<String>, bool) =
        sqlx::query_as("SELECT push_key, push_key_id, apns_sandbox FROM devices WHERE id = $1").bind(bob.device_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(row, (Some(key.clone()), Some("k-1_A".into()), true));
    // An older build registers again without a key: back to direct sending.
    assert_eq!(status(json!({ "apns_token": "t" })).await, 204);
    let row: (Option<String>, bool) = sqlx::query_as("SELECT push_key, apns_sandbox FROM devices WHERE id = $1").bind(bob.device_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(row, (None, false));
    assert_eq!(status(json!({ "fcm_token": "f", "push_key": key, "key_id": "k" })).await, 204);
    assert_eq!(app.auth_delete(&bob, "/devices/push-token").send().await.unwrap().status(), 204);
    let row: (Option<String>, Option<String>) = sqlx::query_as("SELECT push_key, push_key_id FROM devices WHERE id = $1").bind(bob.device_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(row, (None, None));
}

#[tokio::test]
async fn health_says_how_notifications_go() {
    let plain = TestApp::spawn().await;
    let body: Value = plain.get("/health").send().await.unwrap().json().await.unwrap();
    assert_eq!(body["push"], "off");
    let (app, _relay) = app_with_relay().await;
    let body: Value = app.get("/health").send().await.unwrap().json().await.unwrap();
    assert_eq!(body["push"], "relay");
}

#[tokio::test]
async fn when_the_relay_fails_a_server_with_its_own_keys_sends_directly_in_clear() {
    let (app, relay) = app_with_relay_and(with_direct_keys).await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let key = device_key();
    set_push_token(&app, &bob, json!({ "apns_token": "tok-bob", "push_key": key.public_b64, "key_id": "k", "computes_badge": true })).await;
    relay.0.lock().unwrap().failing = true;
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.send_text(&alice, conv, "salut").await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].device_token, "tok-bob");
    assert_eq!(sent[0].alert.as_ref().unwrap().body, "salut", "in clear, as for an older app");
    assert_eq!(sent[0].badge, None, "the app still computes its badge");
    assert_eq!(relay.pushes().len(), 1, "the relay was tried first");
    let token: Option<String> = sqlx::query_scalar("SELECT apns_token FROM devices WHERE id = $1").bind(bob.device_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(token.as_deref(), Some("tok-bob"));
}

#[tokio::test]
async fn no_direct_fallback_without_keys_for_an_invalid_token_or_for_a_sandbox_token() {
    // No keys of its own: nothing else to do.
    let (app, relay) = app_with_relay().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_push_token(&app, &bob, json!({ "fcm_token": "fcm-bob", "push_key": device_key().public_b64, "key_id": "k" })).await;
    relay.0.lock().unwrap().failing = true;
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.send_text(&alice, conv, "1").await;
    relay.wait_pushes(1).await;

    // Keys, but the device token is invalid: forgotten, not sent directly.
    let (app2, relay2) = app_with_relay_and(with_direct_keys).await;
    let alice2 = app2.register("Alice").await;
    let bob2 = app2.register("Bob").await;
    set_push_token(&app2, &bob2, json!({ "fcm_token": "fcm-gone", "push_key": device_key().public_b64, "key_id": "k" })).await;
    relay2.0.lock().unwrap().invalid_devices.push("fcm-gone".into());
    let conv2 = app2.create_direct(&alice2, bob2.user_id).await;
    app2.send_text(&alice2, conv2, "2").await;
    relay2.wait_pushes(1).await;

    // Keys for Apple's production only: a development build's token stays with the relay.
    let carol = app2.register("Carol").await;
    set_push_token(&app2, &carol, json!({ "apns_token": "dev-carol", "push_key": device_key().public_b64, "key_id": "c", "apns_sandbox": true })).await;
    relay2.0.lock().unwrap().failing = true;
    let conv3 = app2.create_direct(&alice2, carol.user_id).await;
    app2.send_text(&alice2, conv3, "3").await;
    relay2.wait_pushes(2).await;

    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    assert!(app.push.sent().is_empty());
    assert!(app2.push.sent().is_empty(), "{:?}", app2.push.sent());
}

#[tokio::test]
async fn a_failed_registration_is_not_tried_again_for_a_minute_and_sends_go_directly() {
    let (app, relay) = app_with_relay_and(with_direct_keys).await;
    relay.0.lock().unwrap().refuse_registrations = true;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_push_token(&app, &bob, json!({ "apns_token": "tok-bob", "push_key": device_key().public_b64, "key_id": "k" })).await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.send_text(&alice, conv, "1").await;
    app.push.wait_for(1, 2000).await;
    app.send_text(&alice, conv, "2").await;
    app.send_text(&alice, conv, "3").await;
    let sent = app.push.wait_for(3, 2000).await;
    let mut bodies: Vec<&str> = sent.iter().map(|n| n.alert.as_ref().unwrap().body.as_str()).collect();
    bodies.sort();
    assert_eq!(bodies, ["1", "2", "3"], "the fan-outs run in the background, in any order");
    assert_eq!(relay.0.lock().unwrap().registration_attempts, 1);
    assert!(relay.pushes().is_empty());
    let client = app.state.relay.clone().unwrap();
    assert!(client.ensure_registered().await.is_err(), "still waiting");
    assert_eq!(relay.0.lock().unwrap().registration_attempts, 1);
}
