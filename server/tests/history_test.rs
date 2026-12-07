//! Older history for the web (spec 2026-10-06-web-client-design.md, section 4.2).

mod common;

use common::{assert_error, TestApp};
use serde_json::Value;

async fn page(app: &TestApp, s: &common::Session, conv: uuid::Uuid, query: &str) -> reqwest::Response {
    app.auth_get(s, &format!("/conversations/{conv}/messages?{query}")).send().await.unwrap()
}

fn seqs(body: &Value) -> Vec<i64> {
    body["messages"].as_array().unwrap().iter().map(|m| m["seq"].as_i64().unwrap()).collect()
}

#[tokio::test]
async fn returns_the_messages_just_before_in_ascending_order() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    app.seed_messages(conv, alice.user_id, 120, "m").await;
    let last: i64 = sqlx::query_scalar("SELECT last_seq FROM conversations WHERE id = $1")
        .bind(conv).fetch_one(&app.db).await.unwrap();

    let resp = page(&app, &bob, conv, &format!("before={}", last - 49)).await;
    assert_eq!(resp.status(), 200);
    let body: Value = resp.json().await.unwrap();
    let got = seqs(&body);
    assert_eq!(got.len(), 50, "50 by default");
    assert_eq!(*got.last().unwrap(), last - 50, "strictly before `before`");
    assert!(got.windows(2).all(|w| w[0] + 1 == w[1]), "ascending, no gap: {got:?}");

    let body: Value = page(&app, &bob, conv, &format!("before={}&limit=3", last - 49)).await.json().await.unwrap();
    assert_eq!(seqs(&body), vec![last - 52, last - 51, last - 50]);
}

#[tokio::test]
async fn nothing_older_is_an_empty_page() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Seule", &[]).await;
    let body: Value = page(&app, &alice, conv, "before=1").await.json().await.unwrap();
    assert_eq!(body["messages"], serde_json::json!([]));
    assert_eq!(body["reactions"], serde_json::json!([]));
}

#[tokio::test]
async fn includes_deleted_messages_and_the_reactions_of_the_page() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Famille", &[]).await;
    let first = app.send_text(&alice, conv, "premier").await;
    let second = app.send_text(&alice, conv, "second").await;
    let id = first["id"].as_str().unwrap();
    app.auth_put(&alice, &format!("/messages/{id}/reactions/👍")).send().await.unwrap();
    let doomed = second["id"].as_str().unwrap();
    app.auth_delete(&alice, &format!("/messages/{doomed}")).send().await.unwrap();

    let before = second["seq"].as_i64().unwrap() + 1;
    let body: Value = page(&app, &alice, conv, &format!("before={before}")).await.json().await.unwrap();
    let ids: Vec<&str> = body["messages"].as_array().unwrap().iter().map(|m| m["id"].as_str().unwrap()).collect();
    assert!(ids.contains(&id) && ids.contains(&doomed), "deleted messages included: {ids:?}");
    assert_eq!(body["reactions"][0]["message_id"], id);
}

#[tokio::test]
async fn refuses_non_members_and_bad_parameters() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let eve = app.register("Eve").await;
    let conv = app.create_group(&alice, "Famille", &[]).await;
    assert_error(page(&app, &eve, conv, "before=10").await, 403, "not_member").await;
    assert_error(page(&app, &alice, conv, "before=10&limit=0").await, 400, "bad_request").await;
    assert_error(page(&app, &alice, conv, "before=10&limit=101").await, 400, "bad_request").await;
    assert_error(page(&app, &alice, conv, "limit=10").await, 400, "bad_request").await;
}
