mod common;

use common::{assert_error, TestApp};
use serde_json::json;

async fn delete_me(app: &TestApp, s: &common::Session, password: &str) -> reqwest::Response {
    app.auth_delete(s, "/users/me").json(&json!({ "password": password })).send().await.unwrap()
}

#[tokio::test]
async fn a_wrong_password_deletes_nothing() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    assert_error(delete_me(&app, &alice, "wrong password").await, 401, "invalid_credentials").await;
    assert_eq!(app.auth_get(&alice, "/devices").send().await.unwrap().status(), 200);
}

#[tokio::test]
async fn deleting_signs_out_everywhere_and_anonymises_the_account() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let other_device = app.second_device(&alice, "Alice").await;
    let bob = app.register("Bob").await;
    let avatar = app.insert_media(alice.user_id).await;
    let resp = app.auth_patch(&alice, "/users/me")
        .json(&json!({ "avatar_media_id": avatar, "message_style": { "bubble_color": "#1E3A5F", "text_color": "#FFFFFF", "font": "rounded" } }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let resp = app.auth_patch(&alice, "/settings").json(&json!({ "show_others_styles": true, "auto_save_photos": true, "auto_save_videos": true })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let direct = app.create_direct(&alice, bob.user_id).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{direct}/settings")).json(&json!({ "show_others_styles": false })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let resp = app.auth_put(&alice, &format!("/conversations/{direct}/auto-save-photos")).json(&json!({ "auto_save_photos": true })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let kept = app.send_text(&alice, direct, "toujours là").await;
    let c0 = app.cursor(&bob).await;

    let resp = delete_me(&app, &alice, "correct horse").await;
    assert_eq!(resp.status(), 204);
    assert!(resp.headers().get("set-cookie").unwrap().to_str().unwrap().contains("Max-Age=0"));

    for s in [&alice, &other_device] {
        assert_error(app.auth_get(s, "/devices").send().await.unwrap(), 401, "invalid_credentials").await;
    }
    let login = app.post("/auth/login").json(&json!({ "display_name": "Alice", "password": "correct horse" })).send().await.unwrap();
    assert_error(login, 401, "invalid_credentials").await;

    let users: serde_json::Value = app.auth_get(&bob, "/users").send().await.unwrap().json().await.unwrap();
    let gone = users["users"].as_array().unwrap().iter().find(|u| u["id"] == alice.user_id.to_string()).unwrap().clone();
    assert_eq!(gone, json!({
        "id": alice.user_id, "display_name": "Compte supprimé", "avatar_media_id": null, "kind": "human",
        "bubble_color": null, "text_color": null, "font": null, "deleted": true
    }));
    let bob_me = users["users"].as_array().unwrap().iter().find(|u| u["id"] == bob.user_id.to_string()).unwrap();
    assert_eq!(bob_me["deleted"], false);

    let events = app.events_since(&bob, c0).await;
    assert!(events.iter().any(|e| e["type"] == "user.updated" && e["payload"]["user"]["deleted"] == true), "{events:?}");

    // The direct conversation and its messages stay for Bob.
    let snapshot = app.sync_from(&bob, 0).await;
    let messages = snapshot["snapshot"]["messages"].as_array().unwrap();
    assert!(messages.iter().any(|m| m["id"] == kept["id"] && m["body"] == "toujours là"));
    let avatar_left: i64 = sqlx::query_scalar("SELECT count(*) FROM media WHERE id = $1").bind(avatar).fetch_one(&app.db).await.unwrap();
    assert_eq!(avatar_left, 0, "the unused avatar is deleted");
    let (auto_save, kept_choice): (bool, Option<bool>) = sqlx::query_as(
        "SELECT u.auto_save_photos, m.auto_save_photos FROM users u JOIN members m ON m.user_id = u.id
         WHERE u.id = $1 AND m.conversation_id = $2",
    )
    .bind(alice.user_id).bind(direct).fetch_one(&app.db).await.unwrap();
    assert_eq!((auto_save, kept_choice), (false, None), "photo saving is back to its defaults, the direct conversation's too");
    let shows_styles: bool = sqlx::query_scalar("SELECT show_others_styles FROM users WHERE id = $1")
        .bind(alice.user_id).fetch_one(&app.db).await.unwrap();
    assert!(!shows_styles, "the settings are back to their defaults");
    let saves_videos: bool = sqlx::query_scalar("SELECT auto_save_videos FROM users WHERE id = $1")
        .bind(alice.user_id).fetch_one(&app.db).await.unwrap();
    assert!(!saves_videos, "video saving is back to its default");
    let choices: i64 = sqlx::query_scalar("SELECT count(*) FROM member_settings WHERE user_id = $1")
        .bind(alice.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(choices, 0, "the per-conversation choices are gone");
}

#[tokio::test]
async fn deleting_leaves_the_groups_and_hands_over_the_admin_role() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let group = app.create_group(&alice, "Vacances", &[bob.user_id]).await;
    app.send_text(&alice, group, "bonne route").await;

    assert_eq!(delete_me(&app, &alice, "correct horse").await.status(), 204);

    let roles: Vec<(uuid::Uuid, String)> = sqlx::query_as("SELECT user_id, role FROM members WHERE conversation_id = $1")
        .bind(group).fetch_all(&app.db).await.unwrap();
    assert_eq!(roles, vec![(bob.user_id, "admin".to_string())]);
    let kept: i64 = sqlx::query_scalar("SELECT count(*) FROM messages WHERE conversation_id = $1 AND author_id = $2 AND body = 'bonne route'")
        .bind(group).bind(alice.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(kept, 1);

    // A deleted account cannot be added back nor written to.
    let resp = app.auth_post(&bob, &format!("/conversations/{group}/members")).json(&json!({ "user_id": alice.user_id })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_post(&bob, "/conversations").json(&json!({ "kind": "direct", "member_ids": [alice.user_id] })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn the_name_is_free_again_and_several_accounts_can_be_deleted() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    assert_eq!(delete_me(&app, &alice, "correct horse").await.status(), 204);
    assert_eq!(delete_me(&app, &bob, "correct horse").await.status(), 204);
    app.register("Alice").await;
}

#[tokio::test]
async fn nobody_can_take_the_name_of_deleted_accounts() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let code = app.create_invite(1).await;
    let resp = app.post("/auth/register")
        .json(&json!({ "invite_code": code, "display_name": "compte SUPPRIMÉ", "password": "correct horse" }))
        .send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "display_name": "Compte supprimé" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}
