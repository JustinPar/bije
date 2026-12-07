mod common;

use common::{assert_error, TestApp};
use serde_json::json;
use uuid::Uuid;

/// Inserts a conversation with the given members straight into the DB (conversation routes come in Task 5).
async fn seed_conversation(app: &TestApp, members: &[Uuid]) -> Uuid {
    let id = Uuid::new_v4();
    sqlx::query("INSERT INTO conversations (id, kind, title) VALUES ($1, 'group', 'seed')").bind(id).execute(&app.db).await.unwrap();
    for m in members {
        sqlx::query("INSERT INTO members (conversation_id, user_id, role) VALUES ($1, $2, 'member')")
            .bind(id).bind(m).execute(&app.db).await.unwrap();
    }
    id
}

async fn seed_events(app: &TestApp, conv: Uuid, n: usize) {
    for i in 0..n {
        sqlx::query("INSERT INTO events (conversation_id, type, payload) VALUES ($1, 'message.new', $2)")
            .bind(conv).bind(json!({ "i": i })).execute(&app.db).await.unwrap();
    }
}

async fn sync(app: &TestApp, s: &common::Session, since: i64) -> serde_json::Value {
    let resp = app.auth_get(s, &format!("/sync?since={since}")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    resp.json().await.unwrap()
}

#[tokio::test]
async fn sync_since_zero_returns_snapshot() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = seed_conversation(&app, &[alice.user_id, bob.user_id]).await;
    let _other = seed_conversation(&app, &[bob.user_id]).await;

    let body = sync(&app, &alice, 0).await;
    assert!(body["events"].as_array().unwrap().is_empty());
    assert_eq!(body["has_more"], false);
    let snap = &body["snapshot"];
    assert_eq!(snap["conversations"].as_array().unwrap().len(), 1);
    assert_eq!(snap["conversations"][0]["id"], conv.to_string());
    assert_eq!(snap["members"].as_array().unwrap().len(), 2);
    assert!(snap["users"].as_array().unwrap().len() >= 3, "alice, bob, ia");
    assert!(body["cursor"].as_i64().is_some());
}

#[tokio::test]
async fn sync_returns_events_after_cursor_in_batches_of_500() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = seed_conversation(&app, &[alice.user_id]).await;
    let c0 = sync(&app, &alice, 0).await["cursor"].as_i64().unwrap();
    seed_events(&app, conv, 1200).await;

    let b1 = sync(&app, &alice, c0).await;
    assert_eq!(b1["events"].as_array().unwrap().len(), 500);
    assert_eq!(b1["has_more"], true);
    assert!(b1["snapshot"].is_null());
    let c1 = b1["cursor"].as_i64().unwrap();
    assert_eq!(c1, b1["events"][499]["id"].as_i64().unwrap());

    let b2 = sync(&app, &alice, c1).await;
    assert_eq!(b2["events"].as_array().unwrap().len(), 500);
    let c2 = b2["cursor"].as_i64().unwrap();

    let b3 = sync(&app, &alice, c2).await;
    assert_eq!(b3["events"].as_array().unwrap().len(), 200);
    assert_eq!(b3["has_more"], false);
    let c3 = b3["cursor"].as_i64().unwrap();

    let b4 = sync(&app, &alice, c3).await;
    assert!(b4["events"].as_array().unwrap().is_empty());
    assert_eq!(b4["cursor"], c3);
}

#[tokio::test]
async fn sync_filters_out_conversations_the_user_is_not_in() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let c0 = sync(&app, &alice, 0).await["cursor"].as_i64().unwrap();
    let mine = seed_conversation(&app, &[alice.user_id]).await;
    let theirs = seed_conversation(&app, &[bob.user_id]).await;
    seed_events(&app, mine, 2).await;
    seed_events(&app, theirs, 3).await;
    let body = sync(&app, &alice, c0).await;
    let events = body["events"].as_array().unwrap();
    assert_eq!(events.len(), 2);
    assert!(events.iter().all(|e| e["conversation_id"] == mine.to_string()));
}

#[tokio::test]
async fn member_removed_event_reaches_the_removed_user() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let c0 = sync(&app, &alice, 0).await["cursor"].as_i64().unwrap();
    let conv = seed_conversation(&app, &[bob.user_id]).await;
    sqlx::query("INSERT INTO events (conversation_id, type, payload) VALUES ($1, 'member.removed', $2)")
        .bind(conv).bind(json!({ "conversation_id": conv, "user_id": alice.user_id }))
        .execute(&app.db).await.unwrap();
    let body = sync(&app, &alice, c0).await;
    assert_eq!(body["events"].as_array().unwrap().len(), 1);
    assert_eq!(body["events"][0]["type"], "member.removed");
}

#[tokio::test]
async fn user_updated_event_is_visible_to_everyone() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let c0 = sync(&app, &bob, 0).await["cursor"].as_i64().unwrap();
    app.auth_patch(&alice, "/users/me").json(&json!({ "display_name": "Alicia" })).send().await.unwrap();
    let body = sync(&app, &bob, c0).await;
    let events = body["events"].as_array().unwrap();
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["type"], "user.updated");
    assert_eq!(events[0]["payload"]["user"]["display_name"], "Alicia");
    assert!(events[0]["conversation_id"].is_null());
}

#[tokio::test]
async fn sync_reset_when_cursor_is_older_than_retention_or_ahead_of_head() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = seed_conversation(&app, &[alice.user_id]).await;
    seed_events(&app, conv, 3).await;
    // everything so far (server.init, the persona and system accounts' user.updated, 3 events) becomes 100 days old
    let old: i64 = sqlx::query_scalar("SELECT count(*) FROM events").fetch_one(&app.db).await.unwrap();
    assert_eq!(old, 1 + bijsender::ai::personas::PERSONAS.len() as i64 - 1 + 1 + 3, "ia exists from the first migration");
    sqlx::query("UPDATE events SET created_at = now() - interval '100 days'").execute(&app.db).await.unwrap();
    seed_events(&app, conv, 2).await;
    let purged = bijsender::events::purge_old_events(&app.db, 90).await.unwrap();
    assert_eq!(purged as i64, old);
    let min_id: i64 = sqlx::query_scalar("SELECT min(id) FROM events").fetch_one(&app.db).await.unwrap();

    // cursor pointing before the retained window
    let resp = app.auth_get(&alice, &format!("/sync?since={}", min_id - 2)).send().await.unwrap();
    assert_error(resp, 409, "sync_reset").await;
    // cursor exactly at the edge is fine
    let body = sync(&app, &alice, min_id - 1).await;
    assert_eq!(body["events"].as_array().unwrap().len(), 2);
    // cursor ahead of head
    let resp = app.auth_get(&alice, "/sync?since=999999").send().await.unwrap();
    assert_error(resp, 409, "sync_reset").await;
}

#[tokio::test]
async fn purge_keeps_the_newest_event_so_the_head_never_regresses() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = seed_conversation(&app, &[alice.user_id]).await;
    seed_events(&app, conv, 3).await;
    let head_before = sync(&app, &alice, 0).await["cursor"].as_i64().unwrap();
    sqlx::query("UPDATE events SET created_at = now() - interval '100 days'").execute(&app.db).await.unwrap();
    bijsender::events::purge_old_events(&app.db, 90).await.unwrap();
    let remaining: i64 = sqlx::query_scalar("SELECT count(*) FROM events").fetch_one(&app.db).await.unwrap();
    assert_eq!(remaining, 1);
    assert_eq!(sync(&app, &alice, 0).await["cursor"].as_i64().unwrap(), head_before);
    // a client already at head keeps syncing normally
    let body = sync(&app, &alice, head_before).await;
    assert!(body["events"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn sync_rejects_negative_or_missing_since() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let resp = app.auth_get(&alice, "/sync?since=-1").send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_get(&alice, "/sync").send().await.unwrap();
    assert_eq!(resp.status(), 400);
}

#[tokio::test]
async fn empty_patch_emits_no_event_and_returns_current_user() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let c0 = sync(&app, &alice, 0).await["cursor"].as_i64().unwrap();
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({})).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["display_name"], "Alice");
    let after = sync(&app, &alice, c0).await;
    assert!(after["events"].as_array().unwrap().is_empty());
    assert_eq!(after["cursor"].as_i64().unwrap(), c0);
}
