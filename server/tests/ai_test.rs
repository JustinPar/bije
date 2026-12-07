mod common;

use std::time::Duration;

use axum::{http::{header::AUTHORIZATION, HeaderMap}, routing::{get, post}, Json, Router};
use bijsender::ai::{ollama::OllamaProvider, AiError, AiHealth, AiMessage, AiProvider, AiRequest, Role};
use common::{assert_error, TestApp, BOT_ID};
use serde_json::json;
use uuid::Uuid;

fn bot() -> Uuid { Uuid::parse_str(BOT_ID).unwrap() }

#[tokio::test]
async fn mention_in_group_posts_a_bot_reply() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Vacances", &[bob.user_id, bot()]).await;
    let mut ws_bob = app.ws(&bob).await;

    let trigger = app.send_text(&alice, conv, "@ia on mange où ce soir ?").await;
    let typing = ws_bob.expect_type("typing", 2000).await;
    assert_eq!(typing["user_id"], BOT_ID);

    let replies = app.wait_bot_messages(conv, 1).await;
    let (body, reply_to) = &replies[0];
    assert_eq!(body, "Réponse de test");
    assert_eq!(reply_to.unwrap().to_string(), trigger["id"].as_str().unwrap());

    let calls = app.ai.calls();
    assert_eq!(calls.len(), 1);
    assert!(calls[0].system.contains("Vacances"));
    assert!(calls[0].system.contains("Alice") && calls[0].system.contains("Bob"));
    assert!(calls[0].messages[0].content.contains("Alice: @ia on mange où ce soir ?"));

    let (kind, status): (String, String) = sqlx::query_as("SELECT kind, status FROM ai_requests").fetch_one(&app.db).await.unwrap();
    assert_eq!((kind.as_str(), status.as_str()), ("mention", "done"));
}

#[tokio::test]
async fn mention_prompt_includes_the_group_description_and_instructions() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Mariage", &[bob.user_id, bot()]).await;
    app.auth_patch(&alice, &format!("/conversations/{conv}"))
        .json(&json!({ "description": "Organisation du mariage", "ai_instructions": "Réponds en alexandrins." }))
        .send()
        .await
        .unwrap();
    app.send_text(&alice, conv, "@ia une idée de menu ?").await;
    app.wait_bot_messages(conv, 1).await;
    let calls = app.ai.calls();
    assert!(calls[0].system.contains("Description du groupe : Organisation du mariage"));
    assert!(calls[0].system.contains("Réponds en alexandrins."));
}

#[tokio::test]
async fn no_bot_reply_without_membership_group_or_real_mention() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let group_without_bot = app.create_group(&alice, "Sans IA", &[bob.user_id]).await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    let group_with_bot = app.create_group(&alice, "Avec IA", &[bob.user_id, bot()]).await;

    app.send_text(&alice, group_without_bot, "@ia tu es là ?").await;
    app.send_text(&alice, direct, "@ia tu es là ?").await;
    app.send_text(&alice, group_with_bot, "écris à bob@ia.fr").await;
    app.send_text(&alice, group_with_bot, "@ian tu viens ?").await;
    tokio::time::sleep(Duration::from_millis(400)).await;
    assert!(app.ai.calls().is_empty());
    let bot_msgs: i64 = sqlx::query_scalar("SELECT count(*) FROM messages WHERE author_id = $1").bind(bot()).fetch_one(&app.db).await.unwrap();
    assert_eq!(bot_msgs, 0);
}

#[tokio::test]
async fn mention_context_is_capped_at_40_messages() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "G", &[bot()]).await;
    app.seed_messages(conv, alice.user_id, 50, "msg").await;
    app.send_text(&alice, conv, "@ia résume").await;
    app.wait_bot_messages(conv, 1).await;
    let prompt = &app.ai.calls()[0].messages[0].content;
    assert!(prompt.contains("msg011"), "39 seeded + trigger = 40");
    assert!(!prompt.contains("msg010"));
}

#[tokio::test]
async fn mention_failures_post_a_visible_explanation() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "G", &[bot()]).await;

    app.ai.set_response(Err(AiError::Malformed("garbage".into())));
    app.send_text(&alice, conv, "@ia 1").await;
    assert_eq!(app.wait_bot_messages(conv, 1).await[0].0, "Je n'ai pas réussi à répondre.");
    let (status, error): (String, Option<String>) = sqlx::query_as("SELECT status, error FROM ai_requests").fetch_one(&app.db).await.unwrap();
    assert_eq!(status, "failed");
    // The model's text never reaches the log, not even through a malformed answer's error (#301).
    assert_eq!(error.as_deref(), Some("malformed ai response"));

    app.ai.set_response(Err(AiError::Unavailable));
    app.send_text(&alice, conv, "@ia 2").await;
    assert_eq!(app.wait_bot_messages(conv, 2).await[1].0, "L'IA est hors ligne pour le moment.");
}

#[tokio::test]
async fn summary_covers_only_unread_and_does_not_move_read_position() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Vacances", &[bob.user_id]).await;
    app.seed_messages(conv, alice.user_id, 5, "old").await;
    app.auth_put(&bob, &format!("/conversations/{conv}/read")).json(&json!({ "seq": 5 })).send().await.unwrap();
    app.seed_messages(conv, alice.user_id, 12, "new").await;

    let resp = app.auth_post(&bob, &format!("/conversations/{conv}/ai/summary")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["summary"], "Réponse de test");
    assert_eq!(body["from_seq"], 6);
    assert_eq!(body["to_seq"], 17);
    assert_eq!(body["unread_count"], 12);
    assert_eq!(body["model"], "fake-model");

    let prompt = &app.ai.calls()[0];
    assert!(prompt.system.contains("pour Bob"));
    assert!(prompt.messages[0].content.contains("new011"));
    assert!(!prompt.messages[0].content.contains("old"));

    let pos: i64 = sqlx::query_scalar("SELECT last_read_seq FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conv).bind(bob.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(pos, 5, "summary must not advance the read position");
    // nothing posted in the conversation
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM messages WHERE conversation_id = $1").bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!(count, 17);
}

#[tokio::test]
async fn summary_with_nothing_unread_is_rejected() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "G", &[]).await;
    app.send_text(&alice, conv, "mon propre message").await;
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/ai/summary")).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    assert!(app.ai.calls().is_empty());
}

#[tokio::test]
async fn long_backlog_is_chunked_then_merged() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "G", &[bob.user_id]).await;
    app.seed_messages(conv, alice.user_id, 650, "m").await;
    let resp = app.auth_post(&bob, &format!("/conversations/{conv}/ai/summary")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let calls = app.ai.calls();
    assert_eq!(calls.len(), 4, "3 chunks + 1 merge");
    assert!(calls[0].messages[0].content.starts_with("Partie 1/3"));
    assert!(calls[3].messages[0].content.contains("Résumé partiel 3"));
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM ai_requests WHERE kind = 'summary' AND status = 'done'").fetch_one(&app.db).await.unwrap();
    assert_eq!(rows, 4);
}

#[tokio::test]
async fn summary_maps_ai_errors_and_checks_membership() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "G", &[bob.user_id]).await;
    app.seed_messages(conv, alice.user_id, 3, "m").await;

    app.ai.set_response(Err(AiError::Unavailable));
    let resp = app.auth_post(&bob, &format!("/conversations/{conv}/ai/summary")).send().await.unwrap();
    assert_error(resp, 503, "ai_unavailable").await;
    app.ai.set_response(Err(AiError::Timeout));
    let resp = app.auth_post(&bob, &format!("/conversations/{conv}/ai/summary")).send().await.unwrap();
    assert_error(resp, 504, "ai_timeout").await;
    let resp = app.auth_post(&carol, &format!("/conversations/{conv}/ai/summary")).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;
}

#[tokio::test]
async fn health_reports_ai_status() {
    let app = TestApp::spawn().await;
    let body: serde_json::Value = app.get("/health").send().await.unwrap().json().await.unwrap();
    assert_eq!(body["ai"], "ok");
}

// ---------- OllamaProvider against a mock HTTP server ----------

async fn serve(router: Router) -> String {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    format!("http://{addr}")
}

fn simple_request() -> AiRequest {
    AiRequest { system: "sys".into(), messages: vec![AiMessage { role: Role::User, content: "hello".into() }], max_tokens: 50, format: None }
}

#[tokio::test]
async fn ollama_sends_chat_request_and_parses_answer() {
    let seen = std::sync::Arc::new(std::sync::Mutex::new(None::<serde_json::Value>));
    let seen2 = seen.clone();
    let url = serve(Router::new()
        .route("/api/chat", post(move |Json(body): Json<serde_json::Value>| {
            let seen = seen2.clone();
            async move {
                *seen.lock().unwrap() = Some(body);
                Json(json!({ "message": { "role": "assistant", "content": "  Salut  " }, "done": true }))
            }
        }))
        .route("/api/tags", get(|| async { Json(json!({ "models": [] })) })))
    .await;
    let p = OllamaProvider::new(&url, "llama3.1:8b", 1, 5, 16384);
    let resp = p.complete(simple_request()).await.unwrap();
    assert_eq!(resp.content, "Salut");
    let body = seen.lock().unwrap().clone().unwrap();
    assert_eq!(body["model"], "llama3.1:8b");
    assert_eq!(body["stream"], false);
    assert_eq!(body["messages"][0]["role"], "system");
    assert_eq!(body["messages"][0]["content"], "sys");
    assert_eq!(body["messages"][1]["role"], "user");
    assert_eq!(body["options"]["num_predict"], 50);
    assert_eq!(body["options"]["num_ctx"], 16384);
    assert_eq!(body["think"], false);
    assert_eq!(body["keep_alive"], "30m");
    assert_eq!(p.health().await, AiHealth::Ok);
}

#[tokio::test]
async fn ollama_unreachable_is_unavailable() {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    drop(listener);
    let p = OllamaProvider::new(&format!("http://127.0.0.1:{port}"), "m", 1, 5, 16384);
    assert_eq!(p.complete(simple_request()).await.unwrap_err(), AiError::Unavailable);
    assert_eq!(p.health().await, AiHealth::Down);
}

#[tokio::test]
async fn ollama_slow_is_timeout_and_garbage_is_malformed() {
    let url = serve(Router::new().route("/api/chat", post(|| async {
        tokio::time::sleep(Duration::from_secs(3)).await;
        Json(json!({ "message": { "content": "late" } }))
    }))).await;
    let p = OllamaProvider::new(&url, "m", 1, 1, 16384);
    assert_eq!(p.complete(simple_request()).await.unwrap_err(), AiError::Timeout);

    let url = serve(Router::new().route("/api/chat", post(|| async { Json(json!({ "unexpected": true })) }))).await;
    let p = OllamaProvider::new(&url, "m", 1, 5, 16384);
    assert!(matches!(p.complete(simple_request()).await.unwrap_err(), AiError::Malformed(_)));
}

#[tokio::test]
async fn ollama_concurrency_is_bounded_by_semaphore() {
    let url = serve(Router::new().route("/api/chat", post(|| async {
        tokio::time::sleep(Duration::from_millis(300)).await;
        Json(json!({ "message": { "content": "ok" } }))
    }))).await;
    let p = std::sync::Arc::new(OllamaProvider::new(&url, "m", 1, 5, 16384));
    let started = std::time::Instant::now();
    let (a, b) = tokio::join!(p.complete(simple_request()), p.complete(simple_request()));
    assert!(a.is_ok() && b.is_ok());
    assert!(started.elapsed() >= Duration::from_millis(600), "second call must wait for the first");
}

#[tokio::test]
async fn ollama_gives_up_waiting_for_a_slot_after_the_queue_timeout() {
    let url = serve(Router::new().route("/api/chat", post(|| async {
        tokio::time::sleep(Duration::from_millis(600)).await;
        Json(json!({ "message": { "content": "ok" } }))
    }))).await;
    let p = std::sync::Arc::new(OllamaProvider::new(&url, "m", 1, 5, 16384).with_queue_timeout(Duration::from_millis(150)));
    let (a, b) = tokio::join!(p.complete(simple_request()), async {
        tokio::time::sleep(Duration::from_millis(50)).await;
        p.complete(simple_request()).await
    });
    assert!(a.is_ok());
    assert_eq!(b.unwrap_err(), AiError::Busy);
}

#[tokio::test]
async fn ollama_sends_bearer_token_only_when_set() {
    let seen = std::sync::Arc::new(std::sync::Mutex::new(Vec::<Option<String>>::new()));
    let auth = |h: &HeaderMap| h.get(AUTHORIZATION).map(|v| v.to_str().unwrap().to_string());
    let (chat_seen, tags_seen) = (seen.clone(), seen.clone());
    let url = serve(Router::new()
        .route("/api/chat", post(move |headers: HeaderMap| {
            let seen = chat_seen.clone();
            async move {
                seen.lock().unwrap().push(auth(&headers));
                Json(json!({ "message": { "role": "assistant", "content": "ok" }, "done": true }))
            }
        }))
        .route("/api/tags", get(move |headers: HeaderMap| {
            let seen = tags_seen.clone();
            async move {
                seen.lock().unwrap().push(auth(&headers));
                Json(json!({ "models": [] }))
            }
        })))
    .await;

    let with = OllamaProvider::with_options(&url, "m", 1, 5, 16384, None, Some("t0k3n")).unwrap();
    with.complete(simple_request()).await.unwrap();
    assert_eq!(with.health().await, AiHealth::Ok);
    let without = OllamaProvider::new(&url, "m", 1, 5, 16384);
    without.complete(simple_request()).await.unwrap();
    assert_eq!(without.health().await, AiHealth::Ok);

    assert_eq!(
        *seen.lock().unwrap(),
        vec![Some("Bearer t0k3n".to_string()), Some("Bearer t0k3n".to_string()), None, None]
    );
}

#[tokio::test]
async fn gate_refusal_is_reported_not_swallowed() {
    // The gate answers 401 (bad secret) or 403 (route): chat fails as Malformed, health is Down.
    let url = serve(Router::new()
        .route("/api/chat", post(|| async { axum::http::StatusCode::UNAUTHORIZED }))
        .route("/api/tags", get(|| async { axum::http::StatusCode::UNAUTHORIZED })))
    .await;
    let p = OllamaProvider::with_options(&url, "m", 1, 5, 16384, None, Some("wrong")).unwrap();
    match p.complete(simple_request()).await.unwrap_err() {
        AiError::Malformed(msg) => assert!(msg.contains("401"), "{msg}"),
        other => panic!("expected Malformed, got {other:?}"),
    }
    assert_eq!(p.health().await, AiHealth::Down);
}

/// Stand-in for the Tailscale HTTP proxy: records each request line and answers like Ollama.
async fn fake_proxy() -> (String, std::sync::Arc<std::sync::Mutex<Vec<String>>>) {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let seen = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
    let seen_task = seen.clone();
    tokio::spawn(async move {
        loop {
            let (mut sock, _) = listener.accept().await.unwrap();
            let seen = seen_task.clone();
            tokio::spawn(async move {
                let mut buf = Vec::new();
                let mut chunk = [0u8; 4096];
                let head_end = loop {
                    let n = sock.read(&mut chunk).await.unwrap();
                    if n == 0 {
                        return;
                    }
                    buf.extend_from_slice(&chunk[..n]);
                    if let Some(pos) = buf.windows(4).position(|w| w == b"\r\n\r\n") {
                        break pos + 4;
                    }
                };
                let head = String::from_utf8_lossy(&buf[..head_end]).to_string();
                let body_len = head
                    .lines()
                    .find_map(|l| {
                        let l = l.to_ascii_lowercase();
                        l.strip_prefix("content-length:").map(|v| v.trim().parse::<usize>().unwrap())
                    })
                    .unwrap_or(0);
                while buf.len() < head_end + body_len {
                    let n = sock.read(&mut chunk).await.unwrap();
                    if n == 0 {
                        break;
                    }
                    buf.extend_from_slice(&chunk[..n]);
                }
                let request_line = head.lines().next().unwrap_or_default().to_string();
                let body = if request_line.starts_with("GET ") {
                    r#"{"models":[]}"#
                } else {
                    r#"{"message":{"role":"assistant","content":"via proxy"},"done":true}"#
                };
                seen.lock().unwrap().push(head.clone());
                let resp = format!(
                    "HTTP/1.1 200 OK\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n{body}",
                    body.len()
                );
                sock.write_all(resp.as_bytes()).await.unwrap();
            });
        }
    });
    (format!("http://{addr}"), seen)
}

#[tokio::test]
async fn ollama_traffic_goes_through_ai_proxy_when_set() {
    let (proxy, seen) = fake_proxy().await;
    // `.invalid` never resolves: the call can only succeed through the proxy.
    let p = OllamaProvider::with_options("http://ollama.invalid:11434", "m", 1, 5, 16384, Some(&proxy), None).unwrap();
    assert_eq!(p.complete(simple_request()).await.unwrap().content, "via proxy");
    assert_eq!(p.health().await, AiHealth::Ok);
    let lines: Vec<String> = seen.lock().unwrap().iter().map(|h| h.lines().next().unwrap().to_string()).collect();
    assert_eq!(
        lines,
        vec![
            "POST http://ollama.invalid:11434/api/chat HTTP/1.1".to_string(),
            "GET http://ollama.invalid:11434/api/tags HTTP/1.1".to_string(),
        ]
    );
}

#[tokio::test]
async fn bearer_token_crosses_the_ai_proxy() {
    let (proxy, seen) = fake_proxy().await;
    let p = OllamaProvider::with_options("http://ollama.invalid:11435", "m", 1, 5, 16384, Some(&proxy), Some("t0k3n")).unwrap();
    p.complete(simple_request()).await.unwrap();
    assert_eq!(p.health().await, AiHealth::Ok);
    let heads = seen.lock().unwrap().clone();
    assert_eq!(heads.len(), 2);
    for head in heads {
        assert!(
            head.lines().any(|l| l.eq_ignore_ascii_case("authorization: Bearer t0k3n")),
            "no bearer header in {head}"
        );
    }
}

#[test]
fn invalid_ai_proxy_is_a_startup_error() {
    assert!(OllamaProvider::with_options("http://x:1", "m", 1, 5, 16384, Some("http://bad host:1"), None).is_err());
}

#[tokio::test]
async fn ollama_sends_the_json_schema_as_format_only_when_given() {
    let seen = std::sync::Arc::new(std::sync::Mutex::new(Vec::<serde_json::Value>::new()));
    let seen2 = seen.clone();
    let url = serve(Router::new().route("/api/chat", post(move |Json(body): Json<serde_json::Value>| {
        let seen = seen2.clone();
        async move {
            seen.lock().unwrap().push(body);
            Json(json!({ "message": { "role": "assistant", "content": "{\"operations\":[]}" }, "done": true }))
        }
    })))
    .await;
    let p = OllamaProvider::new(&url, "m", 1, 5, 16384);
    p.complete(simple_request()).await.unwrap();
    let mut req = simple_request();
    req.format = Some(json!({ "type": "object" }));
    assert_eq!(p.complete(req).await.unwrap().content, "{\"operations\":[]}");
    let bodies = seen.lock().unwrap().clone();
    assert!(bodies[0].get("format").is_none(), "free text sends no format");
    assert_eq!(bodies[1]["format"], json!({ "type": "object" }));
}

#[tokio::test]
async fn background_calls_never_wait_and_a_waiting_mention_goes_first() {
    let url = serve(Router::new().route("/api/chat", post(|| async {
        tokio::time::sleep(Duration::from_millis(300)).await;
        Json(json!({ "message": { "content": "ok" } }))
    })))
    .await;
    let p = std::sync::Arc::new(OllamaProvider::new(&url, "m", 1, 5, 16384));
    assert!(p.complete_if_idle(simple_request()).await.is_ok(), "an idle tower takes a background call");

    let first = tokio::spawn({
        let p = p.clone();
        async move { p.complete(simple_request()).await }
    });
    tokio::time::sleep(Duration::from_millis(50)).await;
    let second = tokio::spawn({
        let p = p.clone();
        async move { p.complete(simple_request()).await }
    });
    tokio::time::sleep(Duration::from_millis(50)).await;
    let started = std::time::Instant::now();
    assert_eq!(p.complete_if_idle(simple_request()).await.unwrap_err(), AiError::Busy);
    assert!(started.elapsed() < Duration::from_millis(100), "a background call never waits");

    // The slot of the first call goes to the waiting mention, never to a background call.
    assert!(first.await.unwrap().is_ok());
    assert_eq!(p.complete_if_idle(simple_request()).await.unwrap_err(), AiError::Busy);
    assert!(second.await.unwrap().is_ok());
    assert!(p.complete_if_idle(simple_request()).await.is_ok());
}

#[tokio::test]
async fn a_background_call_logs_busy_when_the_tower_is_taken() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Vacances", &[bot()]).await;
    app.ai.set_idle_busy(true);
    let result = bijsender::ai::complete_logged_as(
        &app.db, app.ai.as_ref(), bot(), None, conv, "memory", 1, 2, simple_request(), bijsender::ai::Priority::Background,
    )
    .await
    .unwrap();
    assert_eq!(result.unwrap_err(), AiError::Busy);
    let (kind, status, error): (String, String, Option<String>) =
        sqlx::query_as("SELECT kind, status, error FROM ai_requests").fetch_one(&app.db).await.unwrap();
    assert_eq!((kind.as_str(), status.as_str(), error.as_deref()), ("memory", "failed", Some("ai provider busy")));
    // A normal call still runs: only background calls give way.
    let normal = bijsender::ai::complete_logged(&app.db, app.ai.as_ref(), bot(), None, conv, "mention", 1, 2, simple_request()).await.unwrap();
    assert_eq!(normal.unwrap(), "Réponse de test");
}

#[tokio::test]
async fn the_fake_answers_by_request_when_scripted() {
    let app = TestApp::spawn().await;
    app.ai.set_responder(|req| req.system.starts_with("json").then(|| Ok("{}".to_string())));
    let mut req = simple_request();
    req.system = "json please".into();
    assert_eq!(app.ai.complete(req).await.unwrap().content, "{}");
    assert_eq!(app.ai.complete(simple_request()).await.unwrap().content, "Réponse de test");
}

#[tokio::test]
async fn no_kind_logs_prompt_or_response_text() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Vacances", &[bot()]).await;
    let mut req = simple_request();
    req.messages[0].content = "SECRET-PROMPT".into();
    for kind in ["memory", "memory_purge", "memory_forget"] {
        let out = bijsender::ai::complete_logged(&app.db, app.ai.as_ref(), bot(), None, conv, kind, 1, 2, req.clone()).await.unwrap();
        assert!(out.is_ok());
    }
    let mut mention_req = simple_request();
    mention_req.messages[0].content = "MENTION-PROMPT".into();
    bijsender::ai::complete_logged(&app.db, app.ai.as_ref(), bot(), None, conv, "mention", 1, 2, mention_req).await.unwrap().unwrap();

    // #301: a prompt holds people's messages; the log keeps who, when and how it ended, never the text.
    let rows: Vec<(String, String, Option<String>, String)> =
        sqlx::query_as("SELECT kind, prompt, response, status FROM ai_requests").fetch_all(&app.db).await.unwrap();
    assert_eq!(rows.len(), 4);
    for (kind, prompt, response, status) in rows {
        assert_eq!((prompt.as_str(), response, status.as_str()), ("", None, "done"), "{kind} stores no text");
    }
}

#[tokio::test]
async fn old_ai_requests_go_after_the_retention() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Vacances", &[bot()]).await;
    for _ in 0..2 {
        bijsender::ai::complete_logged(&app.db, app.ai.as_ref(), bot(), None, conv, "mention", 1, 2, simple_request()).await.unwrap().unwrap();
    }
    // One of them a day past the retention.
    sqlx::query("UPDATE ai_requests SET created_at = now() - make_interval(days => $1::int) WHERE id = (SELECT id FROM ai_requests LIMIT 1)")
        .bind((bijsender::ai::REQUEST_RETENTION_DAYS + 1) as i32)
        .execute(&app.db)
        .await
        .unwrap();
    let purged = bijsender::ai::purge_old_requests(&app.db, bijsender::ai::REQUEST_RETENTION_DAYS).await.unwrap();
    assert_eq!(purged, 1);
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM ai_requests").fetch_one(&app.db).await.unwrap();
    assert_eq!(left, 1);
}
