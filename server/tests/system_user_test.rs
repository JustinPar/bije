//! The system account « bije_app » (#213): created at startup, listed like any user, never in a
//! conversation, its name reserved.
mod common;

use bijsender::system_user::{ensure_account, SYSTEM_USER_ID};
use common::TestApp;

#[tokio::test]
async fn the_system_account_exists_once_and_is_listed() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let users: serde_json::Value = app.auth_get(&alice, "/users").send().await.unwrap().json().await.unwrap();
    let system: Vec<_> = users["users"].as_array().unwrap().iter().filter(|u| u["kind"] == "system").collect();
    assert_eq!(system.len(), 1);
    assert_eq!(system[0]["id"], SYSTEM_USER_ID.to_string());
    assert_eq!(system[0]["display_name"], "Bije App");

    let events_before: i64 = sqlx::query_scalar("SELECT count(*) FROM events").fetch_one(&app.db).await.unwrap();
    ensure_account(&app.db).await.unwrap();
    let events_after: i64 = sqlx::query_scalar("SELECT count(*) FROM events").fetch_one(&app.db).await.unwrap();
    assert_eq!(events_before, events_after, "a second start creates nothing");
}

#[tokio::test]
async fn nobody_takes_its_name_nor_brings_it_into_a_conversation() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let code = app.create_invite(1).await;
    let resp = app
        .post("/auth/register")
        .json(&serde_json::json!({ "invite_code": code, "display_name": "Bije_App", "password": "correct horse", "device_name": "t" }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 400);

    let resp = app.auth_post(&alice, "/conversations")
        .json(&serde_json::json!({ "kind": "direct", "member_ids": [SYSTEM_USER_ID] }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 400, "no direct conversation with it");
    let resp = app.auth_post(&alice, "/conversations")
        .json(&serde_json::json!({ "kind": "group", "title": "Tech", "member_ids": [SYSTEM_USER_ID] }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 400, "not at a group's creation");
    let group = app.create_group(&alice, "Tech", &[]).await;
    let resp = app.auth_post(&alice, &format!("/conversations/{group}/members"))
        .json(&serde_json::json!({ "user_id": SYSTEM_USER_ID }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 400, "not added later");
}

#[tokio::test]
async fn the_old_name_is_renamed_at_start_and_stays_reserved() {
    let app = TestApp::spawn().await;
    sqlx::query("UPDATE users SET display_name = 'bije_app' WHERE id = $1").bind(SYSTEM_USER_ID).execute(&app.db).await.unwrap();
    let count = || sqlx::query_scalar::<_, i64>("SELECT count(*) FROM events WHERE type = 'user.updated' AND payload->'user'->>'display_name' = 'Bije App'").fetch_one(&app.db);
    let before = count().await.unwrap();
    ensure_account(&app.db).await.unwrap();
    let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(SYSTEM_USER_ID).fetch_one(&app.db).await.unwrap();
    assert_eq!(name, "Bije App");
    assert_eq!(count().await.unwrap(), before + 1, "the rename is announced");
    ensure_account(&app.db).await.unwrap();
    assert_eq!(count().await.unwrap(), before + 1, "and only once");

    let code = app.create_invite(1).await;
    let resp = app
        .post("/auth/register")
        .json(&serde_json::json!({ "invite_code": code, "display_name": "bije_app", "password": "correct horse", "device_name": "t" }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 400, "the old name stays reserved");
}
