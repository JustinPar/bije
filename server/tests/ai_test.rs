mod common;

use std::time::Duration;

use bijsender::ai::{AiError, AiMessage, AiProvider, AiRequest, Role};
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

fn simple_request() -> AiRequest {
    AiRequest { system: "sys".into(), messages: vec![AiMessage { role: Role::User, content: "hello".into() }], max_tokens: 50, ..Default::default() }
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
