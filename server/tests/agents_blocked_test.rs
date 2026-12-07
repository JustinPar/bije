//! Blocking external AI agents in a conversation (#224): the PATCH side. What agents then see is in mcp_test.rs.
mod common;

use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use uuid::Uuid;

async fn patch(app: &TestApp, s: &Session, conv: Uuid, body: Value) -> reqwest::Response {
    app.auth_patch(s, &format!("/conversations/{conv}")).json(&body).send().await.unwrap()
}

async fn system_lines(app: &TestApp, conv: Uuid) -> Vec<String> {
    sqlx::query_scalar("SELECT body FROM messages WHERE conversation_id = $1 AND kind = 'system' AND body LIKE '%agents IA%' ORDER BY seq")
        .bind(conv).fetch_all(&app.db).await.unwrap()
}

async fn member_refuses(app: &TestApp, conv: Uuid, user: Uuid) -> bool {
    sqlx::query_scalar("SELECT agents_blocked FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conv).bind(user).fetch_one(&app.db).await.unwrap()
}

#[tokio::test]
async fn admin_blocks_agents_with_a_system_line() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "G", &[bob.user_id]).await;

    let resp = patch(&app, &alice, conv, json!({ "agents_blocked": true })).await;
    assert_eq!(resp.status(), 200);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["agents_blocked"], true);
    assert_eq!(system_lines(&app, conv).await, ["Alice a bloqué les agents IA externes"]);

    let body: Value = patch(&app, &alice, conv, json!({ "agents_blocked": false })).await.json().await.unwrap();
    assert_eq!(body["agents_blocked"], false);
    assert_eq!(system_lines(&app, conv).await, ["Alice a bloqué les agents IA externes", "Alice a autorisé les agents IA externes"]);
}

#[tokio::test]
async fn same_value_posts_nothing() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "G", &[]).await;
    assert_eq!(patch(&app, &alice, conv, json!({ "agents_blocked": false })).await.status(), 200);
    assert!(system_lines(&app, conv).await.is_empty());
    patch(&app, &alice, conv, json!({ "agents_blocked": true })).await;
    patch(&app, &alice, conv, json!({ "agents_blocked": true })).await;
    assert_eq!(system_lines(&app, conv).await.len(), 1);
}

#[tokio::test]
async fn member_cannot_block_a_group() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "G", &[bob.user_id]).await;
    app.set_role(&alice, conv, bob.user_id, "member").await;
    assert_error(patch(&app, &bob, conv, json!({ "agents_blocked": true })).await, 403, "not_admin").await;
    let outsider = app.register("Carol").await;
    assert_error(patch(&app, &outsider, conv, json!({ "agents_blocked": true })).await, 403, "not_member").await;
}

#[tokio::test]
async fn either_side_blocks_a_direct_conversation() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;

    let resp = patch(&app, &bob, conv, json!({ "agents_blocked": true })).await;
    assert_eq!(resp.status(), 200);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["agents_blocked"], true);
    assert!(member_refuses(&app, conv, bob.user_id).await);
    assert!(!member_refuses(&app, conv, alice.user_id).await);
    let flag: bool = sqlx::query_scalar("SELECT agents_blocked FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap();
    assert!(!flag, "a direct conversation keeps its refusals on the members");
    assert_eq!(system_lines(&app, conv).await, ["Bob a bloqué les agents IA externes"]);
}

#[tokio::test]
async fn only_the_refuser_lifts_it() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    patch(&app, &alice, conv, json!({ "agents_blocked": true })).await;
    patch(&app, &bob, conv, json!({ "agents_blocked": true })).await;
    assert_eq!(system_lines(&app, conv).await, ["Alice a bloqué les agents IA externes"], "the second refusal changes nothing");

    let body: Value = patch(&app, &bob, conv, json!({ "agents_blocked": false })).await.json().await.unwrap();
    assert_eq!(body["agents_blocked"], true, "Alice still refuses");
    assert_eq!(system_lines(&app, conv).await.len(), 1);

    let body: Value = patch(&app, &alice, conv, json!({ "agents_blocked": false })).await.json().await.unwrap();
    assert_eq!(body["agents_blocked"], false);
    assert_eq!(system_lines(&app, conv).await, ["Alice a bloqué les agents IA externes", "Alice a autorisé les agents IA externes"]);
}

#[tokio::test]
async fn direct_rejects_group_fields_with_agents_blocked() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    assert_error(patch(&app, &alice, conv, json!({ "agents_blocked": true, "description": "x" })).await, 400, "bad_request").await;
    assert!(!member_refuses(&app, conv, alice.user_id).await);
}

#[tokio::test]
async fn blocking_emits_updates() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let since = app.sync_from(&bob, 0).await["cursor"].as_i64().unwrap();
    patch(&app, &alice, conv, json!({ "agents_blocked": true })).await;
    let events = app.events_since(&bob, since).await;
    assert!(events.iter().any(|e| e["type"] == "conversation.updated" && e["payload"]["conversation"]["agents_blocked"] == true));
    assert!(events.iter().any(|e| e["type"] == "member.updated"
        && e["payload"]["member"]["user_id"] == alice.user_id.to_string()
        && e["payload"]["member"]["agents_blocked"] == true));
}
