//! The server's AI (`ai::service`) and « Mon serveur » (`ai::settings`), over a fake Node process.
mod common;

use std::{sync::Arc, time::Duration};

use bijsender::{
    ai::{
        bridge::{Failure, FailureKind},
        fake::FakeEngine,
        service::AiService,
        AiError, AiHealth, AiMessage, AiProvider, AiRequest, Role,
    },
    config::{Config, Secret},
};
use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};

fn ollama(config: &mut Config) {
    config.ai_provider = "ollama".into();
    config.ai_url = "http://localhost:11434".into();
    config.ai_model = "gemma4:31b".into();
}

fn anthropic(config: &mut Config) {
    config.ai_provider = "anthropic".into();
    config.ai_model = "claude-test".into();
    config.ai_api_key = Some(Secret::new("sk-env"));
}

fn request() -> AiRequest {
    AiRequest { system: "sys".into(), messages: vec![AiMessage { role: Role::User, content: "hello".into() }], max_tokens: 50, ..Default::default() }
}

/// Allowed to go to Anthropic.
fn allowed() -> AiRequest {
    AiRequest { consent: Some("anthropic".into()), ..request() }
}

fn fail(kind: FailureKind) -> Result<bijsender::ai::bridge::Generated, Failure> {
    Err(Failure { kind, status: Some(402), detail: Some("their words".into()) })
}

async fn admin(app: &TestApp) -> Session {
    let alice = app.register("Alice").await;
    sqlx::query("UPDATE users SET server_admin = true WHERE id = $1").bind(alice.user_id).execute(&app.db).await.unwrap();
    alice
}

async fn json_of(resp: reqwest::Response, status: u16) -> Value {
    assert_eq!(resp.status(), status);
    resp.json().await.unwrap()
}

// ---------- The queue ----------

#[tokio::test]
async fn a_self_hosted_model_answers_one_call_at_a_time_and_an_outside_one_several() {
    for (setup, most) in [(ollama as fn(&mut Config), 1), (anthropic, 4)] {
        let app = TestApp::spawn_with(setup).await;
        app.ai_engine.set_delay(Duration::from_millis(100));
        let ai = &app.state.ai_service;
        let results = futures::future::join_all((0..6).map(|_| ai.complete(allowed()))).await;
        assert!(results.iter().all(Result::is_ok));
        assert_eq!(app.ai_engine.most_running(), most);
    }
}

#[tokio::test]
async fn a_call_gives_up_waiting_for_a_slot_after_the_queue_timeout() {
    let app = TestApp::spawn_with(|c| {
        ollama(c);
        c.ai_queue_timeout_secs = 0;
    })
    .await;
    app.ai_engine.set_delay(Duration::from_millis(400));
    let ai = &app.state.ai_service;
    let (a, b) = tokio::join!(ai.complete(request()), async {
        tokio::time::sleep(Duration::from_millis(100)).await;
        ai.complete(request()).await
    });
    assert!(a.is_ok());
    assert_eq!(b.unwrap_err(), AiError::Busy);
}

#[tokio::test]
async fn a_slow_answer_is_a_timeout() {
    let app = TestApp::spawn_with(|c| {
        ollama(c);
        c.ai_timeout_secs = 1;
    })
    .await;
    app.ai_engine.set_delay(Duration::from_secs(5));
    assert_eq!(app.state.ai_service.complete(request()).await.unwrap_err(), AiError::Timeout);
}

#[tokio::test]
async fn background_calls_never_wait_and_a_waiting_mention_goes_first() {
    let app = TestApp::spawn_with(ollama).await;
    app.ai_engine.set_delay(Duration::from_millis(300));
    let ai = app.state.ai_service.clone();
    assert!(ai.complete_if_idle(request()).await.is_ok(), "an idle tower takes a background call");
    let call = || {
        let ai = ai.clone();
        tokio::spawn(async move { ai.complete(request()).await })
    };
    let first = call();
    tokio::time::sleep(Duration::from_millis(50)).await;
    let second = call();
    tokio::time::sleep(Duration::from_millis(50)).await;
    let started = std::time::Instant::now();
    assert_eq!(ai.complete_if_idle(request()).await.unwrap_err(), AiError::Busy);
    assert!(started.elapsed() < Duration::from_millis(100), "a background call never waits");
    // The slot of the first call goes to the waiting mention, never to a background call.
    assert!(first.await.unwrap().is_ok());
    assert_eq!(ai.complete_if_idle(request()).await.unwrap_err(), AiError::Busy);
    assert!(second.await.unwrap().is_ok());
    assert!(ai.complete_if_idle(request()).await.is_ok());
}

// ---------- What an outside service costs and reads ----------

#[tokio::test]
async fn an_outside_service_gets_only_what_it_was_allowed_to_read() {
    let app = TestApp::spawn_with(anthropic).await;
    let ai = &app.state.ai_service;
    assert_eq!(ai.complete(request()).await.unwrap_err(), AiError::NotAllowed);
    assert_eq!(ai.complete(AiRequest { consent: Some("openai".into()), ..request() }).await.unwrap_err(), AiError::NotAllowed);
    assert!(app.ai_engine.calls().is_empty(), "nothing left the server");
    assert!(ai.complete(allowed()).await.is_ok());
    assert_eq!(app.ai_engine.calls()[0].0.api_key.as_ref().unwrap().expose(), "sk-env");
}

#[tokio::test]
async fn calls_to_an_outside_service_are_counted_up_to_the_daily_limit() {
    let app = TestApp::spawn_with(|c| {
        anthropic(c);
        c.ai_daily_requests = 2;
    })
    .await;
    let ai = &app.state.ai_service;
    assert!(ai.complete(allowed()).await.is_ok());
    assert!(ai.complete_if_idle(allowed()).await.is_ok());
    assert_eq!(ai.complete(allowed()).await.unwrap_err(), AiError::DailyLimit);
    assert_eq!(app.ai_engine.calls().len(), 2);
    let usage = ai.usage().await.unwrap();
    assert_eq!((usage.today, usage.month, usage.month_input_tokens, usage.month_output_tokens), (2, 2, 20, 4));
    // Another day.
    sqlx::query("UPDATE ai_usage SET day = day - 1").execute(&app.db).await.unwrap();
    assert!(ai.complete(allowed()).await.is_ok());
    let usage = ai.usage().await.unwrap();
    assert_eq!((usage.today, usage.month), (1, 3));
}

#[tokio::test]
async fn a_self_hosted_model_is_neither_counted_nor_limited() {
    let app = TestApp::spawn_with(|c| {
        ollama(c);
        c.ai_daily_requests = 1;
    })
    .await;
    for _ in 0..3 {
        assert!(app.state.ai_service.complete(request()).await.is_ok());
    }
    assert_eq!(app.state.ai_service.usage().await.unwrap().month, 0);
}

#[tokio::test]
async fn tools_are_offered_only_to_a_request_that_wants_them() {
    let app = TestApp::spawn_with(anthropic).await;
    let ai = &app.state.ai_service;
    ai.complete(allowed()).await.unwrap();
    ai.complete(AiRequest { tools: true, ..allowed() }).await.unwrap();
    let calls = app.ai_engine.calls();
    assert_eq!(calls[0].2, None, "a summary has no reason to go online");
    let tools = calls[1].2.as_ref().unwrap();
    assert!(tools.web && tools.code && tools.notice.contains("chercher sur internet"));
}

// ---------- Failures ----------

#[tokio::test]
async fn a_lasting_failure_puts_the_ai_down_without_calling_the_service() {
    let app = TestApp::spawn_with(anthropic).await;
    let ai = &app.state.ai_service;
    assert_eq!(ai.health().await, AiHealth::Ok);
    app.ai_engine.set_answer(|_, _| fail(FailureKind::Refused));
    ai.complete(allowed()).await.unwrap_err();
    assert_eq!(ai.health().await, AiHealth::Ok, "one refused message says nothing of the service");
    app.ai_engine.set_answer(|_, _| fail(FailureKind::Quota));
    assert_eq!(ai.complete(allowed()).await.unwrap_err(), AiError::Provider(FailureKind::Quota));
    assert_eq!(ai.health().await, AiHealth::Down);
    let last = ai.last_failure().unwrap();
    assert_eq!((last.kind, last.status), (FailureKind::Quota, Some(402)));
    assert_eq!((app.ai_engine.calls().len(), app.ai_engine.checks()), (2, 0), "a health check costs nothing");
    app.ai_engine.set_answer(|_, _| Ok(Default::default()));
    ai.complete(allowed()).await.unwrap();
    assert_eq!((ai.health().await, ai.last_failure()), (AiHealth::Ok, None));
}

#[tokio::test]
async fn without_ai_nothing_is_called() {
    let app = TestApp::spawn().await;
    let ai = &app.state.ai_service;
    assert_eq!((ai.is_off(), ai.health().await, ai.model_name().as_str()), (true, AiHealth::Disabled, "none"));
    assert_eq!(ai.complete(request()).await.unwrap_err(), AiError::Unavailable);
    assert!(app.ai_engine.calls().is_empty());
}

// ---------- « Mon serveur » ----------

fn mistral(key: Option<&str>) -> Value {
    let mut body = json!({ "provider": "mistral", "model": "mistral-medium-latest", "web": true, "code": false });
    if let Some(key) = key {
        body["api_key"] = json!(key);
    }
    body
}

#[tokio::test]
async fn only_the_server_admin_sees_and_changes_the_ai() {
    let app = TestApp::spawn().await;
    // The first account is the server's administrator.
    app.register("Alice").await;
    let bob = app.register("Bob").await;
    assert_error(app.auth_get(&bob, "/server/ai").send().await.unwrap(), 403, "forbidden").await;
    assert_error(app.auth_put(&bob, "/server/ai").json(&mistral(Some("sk"))).send().await.unwrap(), 403, "forbidden").await;
    assert_error(app.auth_delete(&bob, "/server/ai").send().await.unwrap(), 403, "forbidden").await;
    assert_error(app.auth_post(&bob, "/server/ai/test").json(&mistral(Some("sk"))).send().await.unwrap(), 403, "forbidden").await;
    assert!(app.ai_engine.calls().is_empty());
}

#[tokio::test]
async fn the_admin_chooses_a_provider_without_a_restart_and_the_key_never_comes_back() {
    let app = TestApp::spawn_with_ai_service(ollama).await;
    let alice = admin(&app).await;
    let mut ws = app.ws(&alice).await;
    let before = json_of(app.auth_get(&alice, "/server/ai").send().await.unwrap(), 200).await;
    assert_eq!((&before["saved"], &before["provider"], &before["service"]), (&json!(false), &json!("ollama"), &Value::Null));
    assert_eq!(before["providers"].as_array().unwrap().len(), 8);
    let info = |app: &TestApp| app.get("/server/info");
    assert_eq!(json_of(info(&app).send().await.unwrap(), 200).await["ai_service"], Value::Null);

    let resp = app.auth_put(&alice, "/server/ai").json(&mistral(Some("sk-very-secret"))).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let text = resp.text().await.unwrap();
    assert!(!text.contains("sk-very-secret"));
    let after: Value = serde_json::from_str(&text).unwrap();
    assert_eq!((&after["saved"], &after["has_key"], &after["code"]), (&json!(true), &json!(true), &json!(false)));
    assert_eq!(after["service"], json!({ "id": "mistral", "name": "Mistral" }));
    ws.expect_type("poke", 2000).await;
    assert_eq!(json_of(info(&app).send().await.unwrap(), 200).await["ai_service"], json!({ "id": "mistral", "name": "Mistral" }));

    // In use at once.
    let ai = &app.state.ai_service;
    ai.complete(AiRequest { consent: Some("mistral".into()), ..request() }).await.unwrap();
    let (config, ..) = app.ai_engine.calls().pop().unwrap();
    assert_eq!((config.model.as_str(), config.api_key.as_ref().unwrap().expose()), ("mistral-medium-latest", "sk-very-secret"));

    // Sealed in the database; found again after a restart; unreadable with another key file.
    let sealed: String = sqlx::query_scalar("SELECT api_key_sealed FROM ai_settings").fetch_one(&app.db).await.unwrap();
    assert!(!sealed.contains("very-secret"));
    let restarted = AiService::load(app.db.clone(), app.state.config.clone(), Arc::new(FakeEngine::default())).await.unwrap();
    assert_eq!(restarted.active().settings, ai.active().settings);
    let mut elsewhere = (*app.state.config).clone();
    elsewhere.ai_settings_key_path = app.media_dir.path().join("another.key");
    let lost = AiService::load(app.db.clone(), Arc::new(elsewhere), Arc::new(FakeEngine::default())).await.unwrap();
    assert!(lost.active().settings.key_lost);
    let refused = lost.complete(AiRequest { consent: Some("mistral".into()), ..request() }).await.unwrap_err();
    assert_eq!(refused, AiError::Provider(FailureKind::Auth), "never back to the environment's provider by itself");
    assert_eq!(lost.health().await, AiHealth::Down);

    // Another model with the same key, then back to the environment.
    let mut other = mistral(None);
    other["model"] = json!("mistral-large-latest");
    json_of(app.auth_put(&alice, "/server/ai").json(&other).send().await.unwrap(), 200).await;
    assert_eq!(ai.active().settings.api_key.as_ref().unwrap().expose(), "sk-very-secret");
    let reset = json_of(app.auth_delete(&alice, "/server/ai").send().await.unwrap(), 200).await;
    assert_eq!((&reset["saved"], &reset["provider"], &reset["model"]), (&json!(false), &json!("ollama"), &json!("gemma4:31b")));
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM ai_settings").fetch_one(&app.db).await.unwrap();
    assert_eq!(rows, 0);
}

#[tokio::test]
async fn the_environment_key_is_never_sent_to_an_address_typed_in_the_app() {
    let app = TestApp::spawn_with_ai_service(anthropic).await;
    let alice = admin(&app).await;
    let elsewhere = json!({ "provider": "openai-compatible", "model": "m", "base_url": "https://evil.example.com/v1", "web": true, "code": true });
    assert_error(app.auth_put(&alice, "/server/ai").json(&elsewhere).send().await.unwrap(), 400, "bad_request").await;
    assert_error(app.auth_post(&alice, "/server/ai/test").json(&elsewhere).send().await.unwrap(), 400, "bad_request").await;
    assert!(app.ai_engine.calls().is_empty());
    // The same provider with another model keeps it.
    let other = json!({ "provider": "anthropic", "model": "claude-other", "web": true, "code": true });
    json_of(app.auth_put(&alice, "/server/ai").json(&other).send().await.unwrap(), 200).await;
    assert_eq!(app.state.ai_service.active().settings.api_key.as_ref().unwrap().expose(), "sk-env");
}

#[tokio::test]
async fn a_try_saves_nothing_and_gives_the_provider_s_own_words() {
    let app = TestApp::spawn_with_ai_service(ollama).await;
    let alice = admin(&app).await;
    app.ai_engine.set_answer(|_, _| Ok(bijsender::ai::bridge::Generated { text: "ok".into(), web: true, ..Default::default() }));
    let ok = json_of(app.auth_post(&alice, "/server/ai/test").json(&mistral(Some("sk"))).send().await.unwrap(), 200).await;
    assert_eq!((&ok["ok"], &ok["web"], &ok["code"], &ok["kind"]), (&json!(true), &json!(true), &json!(false), &Value::Null));
    app.ai_engine.set_answer(|_, _| fail(FailureKind::Quota));
    let no = json_of(app.auth_post(&alice, "/server/ai/test").json(&mistral(Some("sk"))).send().await.unwrap(), 200).await;
    assert_eq!((&no["ok"], &no["kind"], &no["status"], &no["detail"]), (&json!(false), &json!("quota"), &json!(402), &json!("their words")));
    let (config, req, tools) = app.ai_engine.calls().pop().unwrap();
    assert_eq!(config.provider.id(), "mistral");
    assert!(!req.messages[0].content.contains("Alice") && tools.unwrap().web);
    let settings = json_of(app.auth_get(&alice, "/server/ai").send().await.unwrap(), 200).await;
    assert_eq!((&settings["provider"], &settings["last_failure"], &settings["usage"]["month"]), (&json!("ollama"), &Value::Null, &json!(0)));
}

// ---------- What changes while a call waits ----------

/// `call` waits behind the `filling` calls that hold every slot; `change` happens meanwhile.
async fn while_waiting(app: &TestApp, busy: AiRequest, filling: usize, call: AiRequest, change: impl std::future::Future<Output = ()>) -> Result<(), AiError> {
    app.ai_engine.set_delay(Duration::from_millis(600));
    let ai = app.state.ai_service.clone();
    let before = app.ai_engine.calls().len();
    let first: Vec<_> = (0..filling)
        .map(|_| {
            let (ai, busy) = (ai.clone(), busy.clone());
            tokio::spawn(async move { ai.complete(busy).await })
        })
        .collect();
    tokio::time::sleep(Duration::from_millis(150)).await;
    let waiting = tokio::spawn(async move { ai.complete(call).await.map(|_| ()) });
    tokio::time::sleep(Duration::from_millis(50)).await;
    assert_eq!(app.ai_engine.calls().len(), before + filling, "the call waits");
    change.await;
    for call in first {
        call.await.unwrap().unwrap();
    }
    waiting.await.unwrap()
}

#[tokio::test]
async fn a_consent_withdrawn_in_the_queue_keeps_the_messages_here() {
    let app = TestApp::spawn_with(anthropic).await;
    let alice = admin(&app).await;
    let bob = app.register("Bob").await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let set = |service: Option<&'static str>| sqlx::query("UPDATE conversations SET ai_cloud_provider = $2 WHERE id = $1").bind(group).bind(service).execute(&app.db);
    set(Some("anthropic")).await.unwrap();
    let call = AiRequest { conversations: vec![group], ..allowed() };
    while_waiting(&app, allowed(), 4, call.clone(), async {}).await.unwrap();
    assert_eq!(app.ai_engine.calls().len(), 5, "still allowed: it leaves");

    let withdraw = async {
        set(None).await.unwrap();
    };
    let app_calls = app.ai_engine.calls().len();
    assert_eq!(while_waiting(&app, allowed(), 4, call, withdraw).await.unwrap_err(), AiError::NotAllowed);
    assert_eq!(app.ai_engine.calls().len(), app_calls + 4, "nothing left the server");
}

#[tokio::test]
async fn a_provider_chosen_while_a_call_waits_gets_nothing_it_was_not_allowed() {
    let app = TestApp::spawn_with_ai_service(ollama).await;
    let alice = admin(&app).await;
    let change = async {
        json_of(app.auth_put(&alice, "/server/ai").json(&mistral(Some("sk"))).send().await.unwrap(), 200).await;
    };
    assert_eq!(while_waiting(&app, request(), 1, request(), change).await.unwrap_err(), AiError::NotAllowed);
    assert_eq!(app.ai_engine.calls().len(), 1);
}

#[tokio::test]
async fn other_tools_for_the_same_model_keep_its_queue() {
    let app = TestApp::spawn_with_ai_service(ollama).await;
    let alice = admin(&app).await;
    let same = json!({ "provider": "ollama", "model": "gemma4:31b", "base_url": "http://localhost:11434", "web": false, "code": false });
    let change = async {
        json_of(app.auth_put(&alice, "/server/ai").json(&same).send().await.unwrap(), 200).await;
        // A new call, with the new settings, waits its turn as well.
        app.state.ai_service.complete(request()).await.unwrap();
    };
    while_waiting(&app, request(), 1, request(), change).await.unwrap();
    assert_eq!((app.ai_engine.calls().len(), app.ai_engine.most_running()), (3, 1));
}

#[tokio::test]
async fn a_failure_of_the_former_provider_is_not_held_against_the_new_one() {
    let app = TestApp::spawn_with_ai_service(ollama).await;
    let alice = admin(&app).await;
    app.ai_engine.set_answer(|_, _| fail(FailureKind::Overloaded));
    app.ai_engine.set_delay(Duration::from_millis(400));
    let ai = app.state.ai_service.clone();
    let late = tokio::spawn(async move { ai.complete(request()).await });
    tokio::time::sleep(Duration::from_millis(100)).await;
    json_of(app.auth_put(&alice, "/server/ai").json(&mistral(Some("sk"))).send().await.unwrap(), 200).await;
    late.await.unwrap().unwrap_err();
    assert_eq!(app.state.ai_service.last_failure(), None);
}
