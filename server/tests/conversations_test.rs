mod common;

use common::{assert_error, TestApp};
use serde_json::json;
use uuid::Uuid;

const BOT: &str = "00000000-0000-4000-8000-000000000001";

#[tokio::test]
async fn direct_conversation_is_unique_per_pair() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;

    let resp = app.auth_post(&alice, "/conversations")
        .json(&json!({ "kind": "direct", "member_ids": [bob.user_id] })).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let first: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(first["conversation"]["kind"], "direct");
    assert_eq!(first["members"].as_array().unwrap().len(), 2);

    let resp = app.auth_post(&bob, "/conversations")
        .json(&json!({ "kind": "direct", "member_ids": [alice.user_id] })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let second: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(first["conversation"]["id"], second["conversation"]["id"]);

    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM conversations").fetch_one(&app.db).await.unwrap();
    assert_eq!(count, 1);
}

#[tokio::test]
async fn direct_conversation_rejects_bot_and_wrong_member_count() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    // Alice alone is « Toi », the conversation with herself (commands_test).
    for members in [json!([BOT]), json!([]), json!([alice.user_id, bob.user_id]), json!([Uuid::new_v4()])] {
        let resp = app.auth_post(&alice, "/conversations")
            .json(&json!({ "kind": "direct", "member_ids": members })).send().await.unwrap();
        assert_error(resp, 400, "bad_request").await;
    }
}

#[tokio::test]
async fn group_creation_sets_roles_and_emits_events() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let c0 = app.cursor(&bob).await;

    let resp = app.auth_post(&alice, "/conversations")
        .json(&json!({ "kind": "group", "title": "Vacances", "member_ids": [bob.user_id, BOT] })).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let body: serde_json::Value = resp.json().await.unwrap();
    let members = body["members"].as_array().unwrap();
    assert_eq!(members.len(), 3);
    let alice_m = members.iter().find(|m| m["user_id"] == alice.user_id.to_string()).unwrap();
    assert_eq!(alice_m["role"], "admin");
    let bob_m = members.iter().find(|m| m["user_id"] == bob.user_id.to_string()).unwrap();
    assert_eq!(bob_m["role"], "admin", "humans join with the group's new_member_role, admin by default");
    let bot_m = members.iter().find(|m| m["user_id"] == BOT).unwrap();
    assert_eq!(bot_m["role"], "member", "the AI stays a member");
    assert_eq!(body["conversation"]["owner_user_id"], alice.user_id.to_string());
    assert_eq!(body["conversation"]["new_member_role"], "admin");

    let events = app.events_since(&bob, c0).await;
    let types: Vec<&str> = events.iter().map(|e| e["type"].as_str().unwrap()).collect();
    assert_eq!(types.iter().filter(|t| **t == "conversation.updated").count(), 1);
    assert_eq!(types.iter().filter(|t| **t == "member.added").count(), 3);
    let added = events.iter().find(|e| e["type"] == "member.added" && e["payload"]["member"]["user_id"] == bob.user_id.to_string()).unwrap();
    assert_eq!(added["payload"]["user"]["display_name"], "Bob");

    let resp = app.auth_post(&alice, "/conversations")
        .json(&json!({ "kind": "group", "title": "   ", "member_ids": [] })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn only_admins_rename_and_non_members_are_rejected() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id]).await;
    app.set_role(&alice, conv, bob.user_id, "member").await;

    let resp = app.auth_patch(&carol, &format!("/conversations/{conv}")).json(&json!({ "title": "X" })).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;
    let resp = app.auth_patch(&bob, &format!("/conversations/{conv}")).json(&json!({ "title": "X" })).send().await.unwrap();
    assert_error(resp, 403, "not_admin").await;

    let c0 = app.cursor(&bob).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "title": "Nouveau" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["title"], "Nouveau");
    let events = app.events_since(&bob, c0).await;
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["type"], "conversation.updated");
    assert_eq!(events[0]["payload"]["conversation"]["title"], "Nouveau");

    let resp = app.auth_patch(&alice, &format!("/conversations/{}", Uuid::new_v4())).json(&json!({ "title": "X" })).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;
}

#[tokio::test]
async fn members_add_remove_and_leave() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id]).await;
    app.set_role(&alice, conv, bob.user_id, "member").await;

    // non-admin cannot add
    let resp = app.auth_post(&bob, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": carol.user_id })).send().await.unwrap();
    assert_error(resp, 403, "not_admin").await;
    // admin adds carol
    let c0 = app.cursor(&carol).await;
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": carol.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let events = app.events_since(&carol, c0).await;
    assert_eq!(events[0]["type"], "member.added");
    assert_eq!(events[0]["payload"]["member"]["role"], "admin", "the group's new_member_role, admin by default");
    // adding twice is a no-op and emits nothing
    let c_dup = app.cursor(&carol).await;
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": carol.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert!(app.events_since(&carol, c_dup).await.is_empty(), "duplicate add must not emit");
    // unknown user
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": Uuid::new_v4() })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;

    // non-admin cannot remove someone else
    let resp = app.auth_delete(&bob, &format!("/conversations/{conv}/members/{}", carol.user_id)).send().await.unwrap();
    assert_error(resp, 403, "not_admin").await;
    // but can leave
    let c1 = app.cursor(&bob).await;
    let resp = app.auth_delete(&bob, &format!("/conversations/{conv}/members/{}", bob.user_id)).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let events = app.events_since(&bob, c1).await;
    assert_eq!(events.len(), 1, "removed user still receives their member.removed");
    assert_eq!(events[0]["type"], "member.removed");
    assert_eq!(events[0]["payload"]["user_id"], bob.user_id.to_string());
    // bob is now a non-member
    let resp = app.auth_patch(&bob, &format!("/conversations/{conv}")).json(&json!({ "title": "X" })).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;

    // an admin removes another admin, never the owner
    let dave = app.register("Dave").await;
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": dave.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let resp = app.auth_delete(&carol, &format!("/conversations/{conv}/members/{}", dave.user_id)).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let resp = app.auth_delete(&carol, &format!("/conversations/{conv}/members/{}", alice.user_id)).send().await.unwrap();
    assert_error(resp, 403, "forbidden").await;
}

async fn role(app: &TestApp, conv: Uuid, user: Uuid) -> String {
    sqlx::query_scalar("SELECT role FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conv).bind(user).fetch_one(&app.db).await.unwrap()
}

async fn owner(app: &TestApp, conv: Uuid) -> Option<Uuid> {
    sqlx::query_scalar("SELECT owner_user_id FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap()
}

#[tokio::test]
async fn admins_name_and_dismiss_admins_but_never_the_owner() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let stranger = app.register("Zoé").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id, carol.user_id, BOT.parse().unwrap()]).await;
    let path = |user: Uuid| format!("/conversations/{conv}/members/{user}");

    // Bob, an admin, takes the role from Carol: member.updated and a line authored by Bob.
    let c0 = app.cursor(&carol).await;
    let resp = app.auth_patch(&bob, &path(carol.user_id)).json(&json!({ "role": "member" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(role(&app, conv, carol.user_id).await, "member");
    let events = app.events_since(&carol, c0).await;
    let updated = events.iter().find(|e| e["type"] == "member.updated").expect("member.updated");
    assert_eq!(updated["payload"]["member"]["user_id"], carol.user_id.to_string());
    assert_eq!(updated["payload"]["member"]["role"], "member");
    let (kind, body, author) = last_system_line(&app, conv).await;
    assert_eq!((kind.as_str(), body.as_str(), author), ("system", "Bob a retiré le rôle d'admin à Carol", bob.user_id));

    // Carol, now a member, cannot change roles.
    let resp = app.auth_patch(&carol, &path(bob.user_id)).json(&json!({ "role": "member" })).send().await.unwrap();
    assert_error(resp, 403, "not_admin").await;

    // Same role again: nothing happens.
    let c1 = app.cursor(&carol).await;
    let resp = app.auth_patch(&bob, &path(carol.user_id)).json(&json!({ "role": "member" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert!(app.events_since(&carol, c1).await.is_empty());

    // Alice names Carol admin again.
    let resp = app.auth_patch(&alice, &path(carol.user_id)).json(&json!({ "role": "admin" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(role(&app, conv, carol.user_id).await, "admin");
    assert_eq!(last_system_line(&app, conv).await.1, "Alice a nommé Carol admin");

    // Bob gives the role up himself.
    let resp = app.auth_patch(&bob, &path(bob.user_id)).json(&json!({ "role": "member" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(last_system_line(&app, conv).await.1, "Bob n'est plus admin");

    // The owner stays admin, the AI stays a member, strangers and bad roles are refused.
    let resp = app.auth_patch(&carol, &path(alice.user_id)).json(&json!({ "role": "member" })).send().await.unwrap();
    assert_error(resp, 403, "forbidden").await;
    let resp = app.auth_patch(&alice, &path(alice.user_id)).json(&json!({ "role": "member" })).send().await.unwrap();
    assert_error(resp, 403, "forbidden").await;
    let resp = app.auth_patch(&alice, &path(BOT.parse().unwrap())).json(&json!({ "role": "admin" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_patch(&alice, &path(stranger.user_id)).json(&json!({ "role": "admin" })).send().await.unwrap();
    assert_error(resp, 404, "not_found").await;
    let resp = app.auth_patch(&alice, &path(carol.user_id)).json(&json!({ "role": "owner" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_patch(&stranger, &path(carol.user_id)).json(&json!({ "role": "member" })).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;

    let direct = app.create_direct(&alice, bob.user_id).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{direct}/members/{}", bob.user_id)).json(&json!({ "role": "admin" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn the_owner_hands_the_group_over_and_stays_admin() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id, carol.user_id, BOT.parse().unwrap()]).await;
    app.set_role(&alice, conv, bob.user_id, "member").await;
    let path = format!("/conversations/{conv}/owner");

    // Only the owner, and only to another human member.
    let resp = app.auth_put(&carol, &path).json(&json!({ "user_id": carol.user_id })).send().await.unwrap();
    assert_error(resp, 403, "forbidden").await;
    let resp = app.auth_put(&alice, &path).json(&json!({ "user_id": BOT })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_put(&alice, &path).json(&json!({ "user_id": Uuid::new_v4() })).send().await.unwrap();
    assert_error(resp, 404, "not_found").await;
    let c0 = app.cursor(&carol).await;
    let resp = app.auth_put(&alice, &path).json(&json!({ "user_id": alice.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert!(app.events_since(&carol, c0).await.is_empty(), "naming yourself changes nothing");

    // Bob, a plain member, becomes owner and admin; Alice stays admin.
    let resp = app.auth_put(&alice, &path).json(&json!({ "user_id": bob.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(owner(&app, conv).await, Some(bob.user_id));
    assert_eq!(role(&app, conv, bob.user_id).await, "admin");
    assert_eq!(role(&app, conv, alice.user_id).await, "admin");
    let events = app.events_since(&carol, c0).await;
    let types: Vec<&str> = events.iter().map(|e| e["type"].as_str().unwrap()).collect();
    assert_eq!(types, ["member.updated", "message.new", "read.updated", "conversation.updated"]);
    assert_eq!(events[3]["payload"]["conversation"]["owner_user_id"], bob.user_id.to_string());
    let (_, body, author) = last_system_line(&app, conv).await;
    assert_eq!((body.as_str(), author), ("Alice a transmis la propriété du groupe à Bob", alice.user_id));

    // Alice is no longer the owner: she can now be dismissed, and can no longer hand the group over.
    let resp = app.auth_put(&alice, &path).json(&json!({ "user_id": carol.user_id })).send().await.unwrap();
    assert_error(resp, 403, "forbidden").await;
    app.set_role(&carol, conv, alice.user_id, "member").await;

    let direct = app.create_direct(&alice, bob.user_id).await;
    let resp = app.auth_put(&alice, &format!("/conversations/{direct}/owner")).json(&json!({ "user_id": bob.user_id })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn the_owner_names_someone_before_leaving_unless_alone() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id, BOT.parse().unwrap()]).await;
    let leave = |s: &common::Session| app.auth_delete(s, &format!("/conversations/{conv}/members/{}", s.user_id)).send();

    // Bob is still there: Alice must hand the group over first; Bob cannot remove her.
    assert_error(leave(&alice).await.unwrap(), 403, "forbidden").await;
    let resp = app.auth_delete(&bob, &format!("/conversations/{conv}/members/{}", alice.user_id)).send().await.unwrap();
    assert_error(resp, 403, "forbidden").await;

    let resp = app.auth_put(&alice, &format!("/conversations/{conv}/owner")).json(&json!({ "user_id": bob.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(leave(&alice).await.unwrap().status(), 204);

    // Bob, the last human, leaves freely: the group (only the AI is left) has no owner any more.
    let c0 = app.cursor(&bob).await;
    assert_eq!(leave(&bob).await.unwrap().status(), 204);
    assert_eq!(owner(&app, conv).await, None);
    let events = app.events_since(&bob, c0).await;
    assert_eq!(events.len(), 1, "the departed owner only gets their member.removed");
}

#[tokio::test]
async fn a_deleted_owner_passes_the_group_to_the_earliest_admin() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id, carol.user_id]).await;
    // Bob joined before Carol but is no longer admin: Carol, the earliest admin, takes over.
    app.set_role(&alice, conv, bob.user_id, "member").await;

    let c0 = app.cursor(&carol).await;
    let resp = app.auth_delete(&alice, "/users/me").json(&json!({ "password": "correct horse" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(owner(&app, conv).await, Some(carol.user_id));
    let (_, body, author) = last_system_line(&app, conv).await;
    assert_eq!((body.as_str(), author), ("Carol est maintenant propriétaire du groupe", carol.user_id));
    let events = app.events_since(&carol, c0).await;
    let owner_event = events.iter().rev().find(|e| e["type"] == "conversation.updated").expect("conversation.updated");
    assert_eq!(owner_event["payload"]["conversation"]["owner_user_id"], carol.user_id.to_string());

    // Without any admin left besides her, the earliest human becomes admin too.
    app.set_role(&carol, conv, bob.user_id, "member").await;
    let conv2 = app.create_group(&carol, "Deux", &[bob.user_id]).await;
    app.set_role(&carol, conv2, bob.user_id, "member").await;
    let resp = app.auth_delete(&carol, "/users/me").json(&json!({ "password": "correct horse" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(owner(&app, conv2).await, Some(bob.user_id));
    assert_eq!(role(&app, conv2, bob.user_id).await, "admin");
}

#[tokio::test]
async fn new_member_role_is_a_group_setting_admins_change() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let dave = app.register("Dave").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id]).await;
    app.set_role(&alice, conv, bob.user_id, "member").await;
    let path = format!("/conversations/{conv}");

    let resp = app.auth_patch(&bob, &path).json(&json!({ "new_member_role": "member" })).send().await.unwrap();
    assert_error(resp, 403, "not_admin").await;
    let resp = app.auth_patch(&alice, &path).json(&json!({ "new_member_role": "owner" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;

    let c0 = app.cursor(&bob).await;
    let resp = app.auth_patch(&alice, &path).json(&json!({ "new_member_role": "member" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.json::<serde_json::Value>().await.unwrap()["new_member_role"], "member");
    let events = app.events_since(&bob, c0).await;
    assert_eq!(events.len(), 1, "a conversation.updated, no system line");
    assert_eq!(events[0]["payload"]["conversation"]["new_member_role"], "member");
    assert_eq!(role(&app, conv, bob.user_id).await, "member", "members already there keep their role");

    let add = |user: Uuid| app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": user })).send();
    assert_eq!(add(carol.user_id).await.unwrap().status(), 204);
    assert_eq!(role(&app, conv, carol.user_id).await, "member");
    let resp = app.auth_patch(&alice, &path).json(&json!({ "new_member_role": "admin" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(add(dave.user_id).await.unwrap().status(), 204);
    assert_eq!(role(&app, conv, dave.user_id).await, "admin");
    assert_eq!(add(BOT.parse().unwrap()).await.unwrap().status(), 204);
    assert_eq!(role(&app, conv, BOT.parse().unwrap()).await, "member", "the AI always joins as a member");

    // Direct conversations have no such setting.
    let direct = app.create_direct(&alice, bob.user_id).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{direct}")).json(&json!({ "new_member_role": "member" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let snapshot = app.sync_from(&alice, 0).await;
    let direct_dto = snapshot["snapshot"]["conversations"].as_array().unwrap().iter().find(|c| c["id"] == direct.to_string()).unwrap();
    assert_eq!(direct_dto["new_member_role"], serde_json::Value::Null);
    assert_eq!(direct_dto["owner_user_id"], serde_json::Value::Null);
}

#[tokio::test]
async fn direct_conversations_cannot_change_members() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": carol.user_id })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_delete(&alice, &format!("/conversations/{conv}/members/{}", alice.user_id)).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "title": "X" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn mute_and_unmute_emit_member_updated() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id]).await;
    let c0 = app.cursor(&bob).await;
    let resp = app.auth_put(&bob, &format!("/conversations/{conv}/mute"))
        .json(&json!({ "muted_until": "2030-01-01T00:00:00Z" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let events = app.events_since(&bob, c0).await;
    assert_eq!(events[0]["type"], "member.updated");
    assert_eq!(events[0]["payload"]["member"]["muted_until"], "2030-01-01T00:00:00Z");
    let c1 = app.cursor(&bob).await;
    let resp = app.auth_put(&bob, &format!("/conversations/{conv}/mute")).json(&json!({ "muted_until": null })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let events = app.events_since(&bob, c1).await;
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["type"], "member.updated");
    assert!(events[0]["payload"]["member"]["muted_until"].is_null());
    let muted: Option<time::OffsetDateTime> = sqlx::query_scalar("SELECT muted_until FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conv).bind(bob.user_id).fetch_one(&app.db).await.unwrap();
    assert!(muted.is_none());
}

#[tokio::test]
async fn conversation_avatar_must_be_own_media() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id]).await;
    let theirs = app.insert_media(bob.user_id).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "avatar_media_id": theirs })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let mine = app.insert_media(alice.user_id).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "avatar_media_id": mine })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["avatar_media_id"], mine.to_string());
    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "avatar_media_id": null })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert!(body["avatar_media_id"].is_null());
}

/// Issue #27: group photo, same rights as renaming, broadcast like a rename.
#[tokio::test]
async fn group_avatar_follows_rename_rights_and_is_broadcast() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id]).await;
    app.set_role(&alice, conv, bob.user_id, "member").await;
    let path = format!("/conversations/{conv}");

    // Non-admin member and non-member: same errors as renaming.
    let bobs = app.insert_media(bob.user_id).await;
    let resp = app.auth_patch(&bob, &path).json(&json!({ "avatar_media_id": bobs })).send().await.unwrap();
    assert_error(resp, 403, "not_admin").await;
    let carols = app.insert_media(carol.user_id).await;
    let resp = app.auth_patch(&carol, &path).json(&json!({ "avatar_media_id": carols })).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;
    // Unknown media id.
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_media_id": Uuid::new_v4() })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    // Not a uuid.
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_media_id": "nope" })).send().await.unwrap();
    assert!(resp.status().is_client_error());
    // Someone else's media in the same request as a valid rename: nothing is applied.
    let resp = app.auth_patch(&alice, &path).json(&json!({ "title": "Autre", "avatar_media_id": bobs })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let stored: (String, Option<Uuid>) = sqlx::query_as("SELECT title, avatar_media_id FROM conversations WHERE id = $1")
        .bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!(stored, ("Groupe".to_string(), None));

    // Set: every member gets conversation.updated with the new value.
    let mine = app.insert_media(alice.user_id).await;
    let c0 = app.cursor(&bob).await;
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_media_id": mine })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let events = app.events_since(&bob, c0).await;
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["type"], "conversation.updated");
    assert_eq!(events[0]["payload"]["conversation"]["avatar_media_id"], mine.to_string());
    // The snapshot carries it too.
    let snap = app.sync_from(&bob, 0).await;
    assert_eq!(snap["snapshot"]["conversations"][0]["avatar_media_id"], mine.to_string());

    // Absent field (rename only) leaves it unchanged.
    let resp = app.auth_patch(&alice, &path).json(&json!({ "title": "Nouveau" })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["title"], "Nouveau");
    assert_eq!(body["avatar_media_id"], mine.to_string());

    // null removes it, broadcast too, title kept.
    let c1 = app.cursor(&bob).await;
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_media_id": null })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert!(body["avatar_media_id"].is_null());
    let events = app.events_since(&bob, c1).await;
    assert_eq!(events.len(), 1);
    assert!(events[0]["payload"]["conversation"]["avatar_media_id"].is_null());
    assert_eq!(events[0]["payload"]["conversation"]["title"], "Nouveau");
}

/// A group's picture can be an emoji instead of a photo: same rights, broadcast the same way, one or the other.
#[tokio::test]
async fn group_emoji_replaces_the_photo_and_the_reverse() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id]).await;
    app.set_role(&alice, conv, bob.user_id, "member").await;
    let path = format!("/conversations/{conv}");
    let stored = || async {
        sqlx::query_as::<_, (String, Option<Uuid>, Option<String>)>("SELECT title, avatar_media_id, avatar_emoji FROM conversations WHERE id = $1")
            .bind(conv)
            .fetch_one(&app.db)
            .await
            .unwrap()
    };

    // A member who is not an admin cannot; an invalid emoji refuses the whole request.
    let resp = app.auth_patch(&bob, &path).json(&json!({ "avatar_emoji": "🦆" })).send().await.unwrap();
    assert_error(resp, 403, "not_admin").await;
    for bad in ["", "🦆 🦆", "abcdefghijklmnopq", "\u{7}"] {
        let resp = app.auth_patch(&alice, &path).json(&json!({ "title": "Autre", "avatar_emoji": bad })).send().await.unwrap();
        assert_error(resp, 400, "bad_request").await;
    }
    assert_eq!(stored().await, ("Groupe".to_string(), None, None));

    // Set: every member gets conversation.updated, the snapshot carries it.
    let c0 = app.cursor(&bob).await;
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_emoji": "👨‍👩‍👧" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["avatar_emoji"], "👨‍👩‍👧");
    assert!(body["avatar_media_id"].is_null());
    let events = app.events_since(&bob, c0).await;
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["type"], "conversation.updated");
    assert_eq!(events[0]["payload"]["conversation"]["avatar_emoji"], "👨‍👩‍👧");
    let snap = app.sync_from(&bob, 0).await;
    assert_eq!(snap["snapshot"]["conversations"][0]["avatar_emoji"], "👨‍👩‍👧");

    // A photo replaces the emoji, an emoji replaces the photo.
    let photo = app.insert_media(alice.user_id).await;
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_media_id": photo })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["avatar_media_id"], photo.to_string());
    assert!(body["avatar_emoji"].is_null());
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_emoji": "🦆" })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["avatar_emoji"], "🦆");
    assert!(body["avatar_media_id"].is_null());
    // A photo with an explicit null emoji in the same request: the photo stays, whatever the update order.
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_media_id": photo, "avatar_emoji": null })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["avatar_media_id"], photo.to_string());
    assert!(body["avatar_emoji"].is_null());
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_emoji": "🦆" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);

    // Both at once is refused; removing the photo leaves the emoji; both nulls remove whichever is set.
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_media_id": photo, "avatar_emoji": "🦆" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_media_id": null })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["avatar_emoji"], "🦆");
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_media_id": null, "avatar_emoji": null })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(stored().await, ("Groupe".to_string(), None, None));

    // A direct conversation has no picture of its own.
    let direct = app.create_direct(&alice, bob.user_id).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{direct}")).json(&json!({ "avatar_emoji": "🦆" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn direct_conversation_has_no_editable_avatar() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let mine = app.insert_media(alice.user_id).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "avatar_media_id": mine })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn member_added_to_existing_group_receives_the_conversation_in_incremental_sync() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let m1 = app.send_text(&alice, conv, "un").await;
    app.send_text(&bob, conv, "deux").await;
    app.send_text(&alice, conv, "trois").await;
    app.auth_put(&bob, &format!("/messages/{}/reactions/👍", m1["id"].as_str().unwrap())).send().await.unwrap();

    let c0 = app.cursor(&carol).await;
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": carol.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);

    let events = app.events_since(&carol, c0).await;
    let ev = events.iter().find(|e| e["type"] == "conversation.updated").expect("carol gets conversation.updated");
    let p = &ev["payload"];
    assert_eq!(p["conversation"]["id"], conv.to_string());
    assert_eq!(p["conversation"]["title"], "Famille");
    assert_eq!(p["conversation"]["last_seq"], 5); // Bob's reaction crowned Alice: one more line
    assert_eq!(p["members"].as_array().unwrap().len(), 3);
    let bodies: Vec<&str> = p["messages"].as_array().unwrap().iter().map(|m| m["body"].as_str().unwrap()).collect();
    assert_eq!(bodies, ["un", "deux", "trois", "👑 Alice est le nouveau roi de la conversation", "Carol a rejoint la conversation"]);
    assert_eq!(p["reactions"].as_array().unwrap().len(), 1);
}

#[tokio::test]
async fn new_member_starts_with_nothing_unread() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    for body in ["un", "deux", "trois"] {
        app.send_text(&alice, conv, body).await;
    }
    app.auth_post(&carol, "/devices/push-token").json(&json!({ "apns_token": "tok-carol" })).send().await.unwrap();
    app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": carol.user_id })).send().await.unwrap();

    let read: i64 = sqlx::query_scalar("SELECT last_read_seq FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conv).bind(carol.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(read, 4, "the join line (seq 4) is read for the newcomer");
    let resp = app.auth_post(&carol, &format!("/conversations/{conv}/ai/summary")).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;

    // Badge only counts what arrives after the join.
    app.send_text(&alice, conv, "quatre").await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].device_token, "tok-carol");
    assert_eq!(sent[0].badge, Some(1));
}

async fn last_read(app: &TestApp, conv: Uuid, user: Uuid) -> i64 {
    sqlx::query_scalar("SELECT last_read_seq FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conv).bind(user).fetch_one(&app.db).await.unwrap()
}

/// Review Focus 4.
#[tokio::test]
async fn adding_a_member_posts_a_discreet_system_message() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    app.send_text(&bob, conv, "salut").await;                                   // seq 1, unread for Alice
    app.auth_post(&bob, "/devices/push-token").json(&json!({ "apns_token": "tok-bob" })).send().await.unwrap();
    let c0 = app.cursor(&bob).await;

    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/members"))
        .json(&json!({ "user_id": carol.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);

    let (kind, body, author, seq): (String, String, Uuid, i64) = sqlx::query_as(
        "SELECT kind, body, author_id, seq FROM messages WHERE conversation_id = $1 ORDER BY seq DESC LIMIT 1",
    )
    .bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!((kind.as_str(), body.as_str(), author, seq), ("system", "Carol a rejoint la conversation", carol.user_id, 2));

    let events = app.events_since(&bob, c0).await;
    let new = events.iter().find(|e| e["type"] == "message.new").expect("Bob receives the line");
    assert_eq!(new["payload"]["message"]["kind"], "system");

    assert_eq!(last_read(&app, conv, carol.user_id).await, 2, "the newcomer has nothing unread");
    assert_eq!(last_read(&app, conv, alice.user_id).await, 0, "Alice's older unread message stays unread");
    assert_eq!(last_read(&app, conv, bob.user_id).await, 2, "Bob had read everything: no badge for the join");
    let reads: Vec<_> = events.iter().filter(|e| e["type"] == "read.updated").map(|e| e["payload"]["user_id"].clone()).collect();
    assert!(reads.contains(&json!(bob.user_id)), "Bob's apps learn the line is read: {reads:?}");

    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty(), "a join never notifies");
}

#[tokio::test]
async fn system_messages_cannot_be_edited_or_deleted() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Famille", &[]).await;
    app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": carol.user_id }))
        .send().await.unwrap();
    let id: Uuid = sqlx::query_scalar("SELECT id FROM messages WHERE conversation_id = $1 AND kind = 'system'")
        .bind(conv).fetch_one(&app.db).await.unwrap();

    let resp = app.auth_patch(&carol, &format!("/messages/{id}")).json(&json!({ "body": "x" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_delete(&carol, &format!("/messages/{id}")).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

async fn last_system_line(app: &TestApp, conv: Uuid) -> (String, String, Uuid) {
    sqlx::query_as("SELECT kind, body, author_id FROM messages WHERE conversation_id = $1 ORDER BY seq DESC LIMIT 1")
        .bind(conv)
        .fetch_one(&app.db)
        .await
        .unwrap()
}

#[tokio::test]
async fn admins_set_description_and_ai_instructions_with_a_system_line() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    app.set_role(&alice, conv, bob.user_id, "member").await;
    let path = format!("/conversations/{conv}");

    let resp = app.auth_patch(&bob, &path).json(&json!({ "description": "X" })).send().await.unwrap();
    assert_error(resp, 403, "not_admin").await;

    let c0 = app.cursor(&bob).await;
    let resp = app
        .auth_patch(&alice, &path)
        .json(&json!({ "description": "  Les nouvelles de la famille \n", "ai_instructions": "Réponds avec un emoji." }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["description"], "Les nouvelles de la famille", "trimmed");
    assert_eq!(body["ai_instructions"], "Réponds avec un emoji.");

    let events = app.events_since(&bob, c0).await;
    let lines: Vec<&str> = events
        .iter()
        .filter(|e| e["type"] == "message.new")
        .map(|e| e["payload"]["message"]["body"].as_str().unwrap())
        .collect();
    assert_eq!(lines, ["Alice a modifié la description du groupe", "Alice a modifié les consignes de l'IA"]);
    let updated = events.iter().rev().find(|e| e["type"] == "conversation.updated").unwrap();
    assert_eq!(updated["payload"]["conversation"]["description"], "Les nouvelles de la famille");
    assert_eq!(updated["payload"]["conversation"]["last_seq"], body["last_seq"], "emitted after the lines");
    let (kind, _, author) = last_system_line(&app, conv).await;
    assert_eq!((kind.as_str(), author), ("system", alice.user_id));

    // Same values again: no new line.
    let c1 = app.cursor(&bob).await;
    let resp = app
        .auth_patch(&alice, &path)
        .json(&json!({ "description": "Les nouvelles de la famille", "ai_instructions": "Réponds avec un emoji." }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 200);
    let events = app.events_since(&bob, c1).await;
    assert!(events.iter().all(|e| e["type"] != "message.new"), "nothing changed, nothing announced");

    // Blank or null clears.
    let resp = app.auth_patch(&alice, &path).json(&json!({ "description": " \n ", "ai_instructions": null })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert!(body["description"].is_null());
    assert!(body["ai_instructions"].is_null());
    let (_, line, _) = last_system_line(&app, conv).await;
    assert_eq!(line, "Alice a supprimé les consignes de l'IA");

    // Absent leaves both alone.
    app.auth_patch(&alice, &path).json(&json!({ "description": "Retour" })).send().await.unwrap();
    let resp = app.auth_patch(&alice, &path).json(&json!({ "title": "Famille Martin" })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["description"], "Retour");

    let snap = app.sync_from(&bob, 0).await;
    assert_eq!(snap["snapshot"]["conversations"][0]["description"], "Retour");

    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty(), "these lines never notify");
}

#[tokio::test]
async fn group_texts_have_length_limits_and_nothing_is_applied_on_error() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let path = format!("/conversations/{conv}");

    let resp = app
        .auth_patch(&alice, &path)
        .json(&json!({ "description": "é".repeat(500), "ai_instructions": "é".repeat(1000) }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 200, "the limits are inclusive and count characters, not bytes");

    let resp = app
        .auth_patch(&alice, &path)
        .json(&json!({ "description": "é".repeat(501), "ai_instructions": "Valide" }))
        .send()
        .await
        .unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_patch(&alice, &path).json(&json!({ "ai_instructions": "é".repeat(1001) })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;

    let (description, instructions): (Option<String>, Option<String>) =
        sqlx::query_as("SELECT description, ai_instructions FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!(description.unwrap().chars().count(), 500);
    assert_eq!(instructions.unwrap().chars().count(), 1000, "the valid field of a rejected request is not applied");
}

#[tokio::test]
async fn direct_conversations_have_no_description() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "description": "X" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn agents_are_allowed_by_default() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    for body in [json!({ "kind": "direct", "member_ids": [bob.user_id] }),
                 json!({ "kind": "group", "title": "G", "member_ids": [bob.user_id] })] {
        let created: serde_json::Value = app.auth_post(&alice, "/conversations").json(&body).send().await.unwrap().json().await.unwrap();
        assert_eq!(created["conversation"]["agents_blocked"], false, "{body}");
        for member in created["members"].as_array().unwrap() {
            assert_eq!(member["agents_blocked"], false, "{body}");
        }
    }
}
