mod common;

use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};

async fn mine(app: &TestApp, s: &Session) -> Value {
    let resp = app.auth_get(s, "/settings").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    resp.json().await.unwrap()
}

async fn patch(app: &TestApp, s: &Session, body: Value) -> reqwest::Response {
    app.auth_patch(s, "/settings").json(&body).send().await.unwrap()
}

/// A new account's settings, with `show_others_styles` as given.
fn defaults(show_others_styles: bool) -> Value {
    json!({
        "show_others_styles": show_others_styles,
        "conversations_by_folder": false,
        "conversations": [],
        "auto_save_photos": false,
        "auto_save_photos_overrides": [],
        "auto_save_videos": false,
        "terms_accepted": false,
        "blocked_user_ids": [],
    })
}

async fn set_auto_save(app: &TestApp, s: &Session, conv: uuid::Uuid, value: Value) -> reqwest::Response {
    app.auth_put(s, &format!("/conversations/{conv}/auto-save-photos")).json(&json!({ "auto_save_photos": value })).send().await.unwrap()
}

#[tokio::test]
async fn a_new_account_has_the_defaults() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    assert_eq!(mine(&app, &alice).await, defaults(false));
}

#[tokio::test]
async fn a_patch_changes_only_the_fields_it_carries() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;

    let resp = patch(&app, &alice, json!({ "show_others_styles": true })).await;
    assert_eq!(resp.status(), 200);
    let expected = defaults(true);
    assert_eq!(resp.json::<Value>().await.unwrap(), expected, "the answer holds every setting");
    assert_eq!(mine(&app, &alice).await, expected);

    // null and an absent field both leave the setting alone.
    let resp = patch(&app, &alice, json!({ "show_others_styles": null })).await;
    assert_eq!(resp.json::<Value>().await.unwrap(), expected);
    let resp = patch(&app, &alice, json!({})).await;
    assert_eq!(resp.status(), 200);

    let resp = patch(&app, &alice, json!({ "show_others_styles": false })).await;
    assert_eq!(resp.json::<Value>().await.unwrap(), defaults(false));
}

/// Folders are gone (#155): older builds still read `conversations_by_folder` and may send it.
#[tokio::test]
async fn conversations_by_folder_stays_false() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let c0 = app.cursor(&alice).await;
    for body in [json!({ "conversations_by_folder": true }), json!({ "conversations_by_folder": 1 })] {
        let resp = patch(&app, &alice, body).await;
        assert_eq!(resp.status(), 200);
        assert_eq!(resp.json::<Value>().await.unwrap(), defaults(false));
    }
    assert!(app.events_since(&alice, c0).await.iter().all(|e| e["type"] != "settings.changed"));
    assert_eq!(app.auth_get(&alice, "/folders").send().await.unwrap().status(), 404);
}

#[tokio::test]
async fn a_setting_is_a_boolean() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    for bad in [json!({ "show_others_styles": "false" }), json!({ "show_others_styles": 1 })] {
        assert_error(patch(&app, &alice, bad).await, 422, "bad_request").await;
    }
    assert_eq!(mine(&app, &alice).await, defaults(false));
}

/// My settings reach all my devices, and nobody else: not in events, not in the user list.
#[tokio::test]
async fn settings_are_shared_by_my_devices_only() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let alice2 = app.second_device(&alice, "Alice").await;
    let bob = app.register("Bob").await;
    app.create_direct(&alice, bob.user_id).await;
    let bob_c0 = app.cursor(&bob).await;
    let alice2_c0 = app.cursor(&alice2).await;

    assert_eq!(patch(&app, &alice, json!({ "show_others_styles": true })).await.status(), 200);

    assert_eq!(mine(&app, &alice2).await["show_others_styles"], true);
    let events = app.events_since(&alice2, alice2_c0).await;
    let changed: Vec<&Value> = events.iter().filter(|e| e["type"] == "settings.changed").collect();
    assert_eq!(changed.len(), 1, "{events:?}");
    assert!(changed[0]["conversation_id"].is_null());
    assert_eq!(changed[0]["payload"], json!({}));

    let theirs = app.events_since(&bob, bob_c0).await;
    assert!(theirs.iter().all(|e| e["type"] != "settings.changed"), "{theirs:?}");
    assert_eq!(mine(&app, &bob).await["show_others_styles"], false);
    let users = app.auth_get(&bob, "/users").send().await.unwrap().json::<Value>().await.unwrap().to_string();
    assert!(!users.contains("show_others_styles") && !users.contains("conversations_by_folder"), "{users}");
}

/// A patch that changes nothing emits no `settings.changed` (no refetch on every device).
#[tokio::test]
async fn a_patch_that_changes_nothing_emits_nothing() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let c0 = app.cursor(&alice).await;
    assert_eq!(patch(&app, &alice, json!({ "show_others_styles": false })).await.status(), 200);
    assert_eq!(patch(&app, &alice, json!({})).await.status(), 200);
    assert!(app.events_since(&alice, c0).await.iter().all(|e| e["type"] != "settings.changed"));
}

async fn patch_here(app: &TestApp, s: &Session, conversation: uuid::Uuid, body: Value) -> reqwest::Response {
    app.auth_patch(s, &format!("/conversations/{conversation}/settings")).json(&body).send().await.unwrap()
}

/// Two levels: my choice for a conversation wins there over my general one; `null` drops it, an absent
/// field leaves it.
#[tokio::test]
async fn a_conversation_can_have_its_own_choice() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id]).await;

    let resp = patch_here(&app, &alice, group, json!({ "show_others_styles": true })).await;
    assert_eq!(resp.status(), 200);
    let mut expected = defaults(false);
    expected["conversations"] = json!([{ "conversation_id": group, "show_others_styles": true }]);
    assert_eq!(resp.json::<Value>().await.unwrap(), expected, "the answer holds every setting");
    assert_eq!(mine(&app, &alice).await, expected);

    // A direct conversation too; the general choice stays as it is.
    assert_eq!(patch_here(&app, &alice, direct, json!({ "show_others_styles": false })).await.status(), 200);
    let listed = mine(&app, &alice).await;
    assert_eq!(listed["show_others_styles"], false);
    assert_eq!(listed["conversations"].as_array().unwrap().len(), 2);

    // Absent: nothing changes; null: back to the general choice.
    assert_eq!(patch_here(&app, &alice, direct, json!({})).await.status(), 200);
    assert_eq!(mine(&app, &alice).await["conversations"].as_array().unwrap().len(), 2);
    let resp = patch_here(&app, &alice, direct, json!({ "show_others_styles": null })).await;
    assert_eq!(resp.json::<Value>().await.unwrap(), expected);

    // Bob's settings do not move.
    assert_eq!(mine(&app, &bob).await["conversations"], json!([]));
}

#[tokio::test]
async fn a_conversation_choice_is_a_boolean_and_for_members_only() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    for bad in [json!({ "show_others_styles": "true" }), json!({ "show_others_styles": 0 })] {
        assert_error(patch_here(&app, &alice, direct, bad).await, 422, "bad_request").await;
    }
    assert_error(patch_here(&app, &carol, direct, json!({ "show_others_styles": true })).await, 403, "not_member").await;
    assert_error(patch_here(&app, &carol, uuid::Uuid::new_v4(), json!({ "show_others_styles": true })).await, 403, "not_member").await;
    assert_eq!(mine(&app, &alice).await["conversations"], json!([]));
}

/// « Enregistrer les photos reçues »: off by default, on for the account, then over it for one conversation.
#[tokio::test]
async fn auto_save_photos_for_the_account_and_per_conversation() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let family = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let work = app.create_group(&alice, "Travail", &[bob.user_id]).await;

    let resp = patch(&app, &alice, json!({ "auto_save_photos": true })).await;
    assert_eq!(resp.json::<Value>().await.unwrap()["auto_save_photos"], true);
    assert_eq!(mine(&app, &alice).await["show_others_styles"], false, "the other settings stay");

    assert_eq!(set_auto_save(&app, &alice, family, json!(false)).await.status(), 204);
    assert_eq!(set_auto_save(&app, &alice, work, json!(true)).await.status(), 204);
    let mut expected = vec![json!({ "conversation_id": family, "auto_save_photos": false }), json!({ "conversation_id": work, "auto_save_photos": true })];
    expected.sort_by_key(|o| o["conversation_id"].as_str().unwrap().to_string());
    assert_eq!(mine(&app, &alice).await["auto_save_photos_overrides"], json!(expected));

    // null follows the account again.
    assert_eq!(set_auto_save(&app, &alice, work, Value::Null).await.status(), 204);
    assert_eq!(mine(&app, &alice).await["auto_save_photos_overrides"], json!([{ "conversation_id": family, "auto_save_photos": false }]));
    let resp = app.auth_put(&alice, &format!("/conversations/{family}/auto-save-photos")).json(&json!({})).send().await.unwrap();
    assert_eq!(resp.status(), 204, "an absent field is null");
    assert_eq!(mine(&app, &alice).await["auto_save_photos_overrides"], json!([]));
    assert_eq!(mine(&app, &bob).await, defaults(false), "Bob's settings are his own");
}

#[tokio::test]
async fn auto_save_videos_is_its_own_setting() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let resp = patch(&app, &alice, json!({ "auto_save_videos": true })).await;
    let settings: Value = resp.json().await.unwrap();
    assert_eq!((settings["auto_save_videos"].clone(), settings["auto_save_photos"].clone()), (json!(true), json!(false)));
    // Another setting leaves it as it is.
    patch(&app, &alice, json!({ "auto_save_photos": true })).await;
    assert_eq!(mine(&app, &alice).await["auto_save_videos"], true);
    patch(&app, &alice, json!({ "auto_save_videos": false })).await;
    assert_eq!(mine(&app, &alice).await["auto_save_videos"], false);
}

/// My choice for a conversation is mine: a private `settings.changed` for my devices, nothing in the members.
#[tokio::test]
async fn a_conversation_choice_stays_private() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let alice2 = app.second_device(&alice, "Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let bob_c0 = app.cursor(&bob).await;
    let alice2_c0 = app.cursor(&alice2).await;

    assert_eq!(set_auto_save(&app, &alice, conv, json!(true)).await.status(), 204);
    let events = app.events_since(&alice2, alice2_c0).await;
    let types: Vec<&str> = events.iter().map(|e| e["type"].as_str().unwrap()).collect();
    assert_eq!(types, ["settings.changed"], "{events:?}");
    assert!(app.events_since(&bob, bob_c0).await.is_empty());
    let snapshot = app.sync_from(&bob, 0).await.to_string();
    assert!(!snapshot.contains("auto_save_photos"), "{snapshot}");

    // The same value again changes nothing and emits nothing.
    let c1 = app.cursor(&alice2).await;
    assert_eq!(set_auto_save(&app, &alice, conv, json!(true)).await.status(), 204);
    assert!(app.events_since(&alice2, c1).await.is_empty());
}

#[tokio::test]
async fn a_conversation_choice_needs_membership_and_a_boolean() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let eve = app.register("Eve").await;
    let conv = app.create_group(&alice, "Famille", &[]).await;
    assert_error(set_auto_save(&app, &eve, conv, json!(true)).await, 403, "not_member").await;
    assert_error(set_auto_save(&app, &alice, conv, json!("true")).await, 422, "bad_request").await;
    assert_error(patch(&app, &alice, json!({ "auto_save_photos": 1 })).await, 422, "bad_request").await;
}

/// Leaving a group forgets my choice there and tells my devices (a private `settings.changed`), so that none
/// keeps the stale choice; coming back starts from the account's.
#[tokio::test]
async fn leaving_forgets_the_conversation_choice() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let bob2 = app.second_device(&bob, "Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    assert_eq!(set_auto_save(&app, &bob, conv, json!(true)).await.status(), 204);
    let bob2_c0 = app.cursor(&bob2).await;
    let alice_c0 = app.cursor(&alice).await;
    let resp = app.auth_delete(&bob, &format!("/conversations/{conv}/members/{}", bob.user_id)).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(mine(&app, &bob).await["auto_save_photos_overrides"], json!([]));
    let events = app.events_since(&bob2, bob2_c0).await;
    assert_eq!(events.iter().filter(|e| e["type"] == "settings.changed").count(), 1, "{events:?}");
    let theirs = app.events_since(&alice, alice_c0).await;
    assert!(theirs.iter().all(|e| e["type"] != "settings.changed"), "{theirs:?}");

    // Back in the group: no choice there, the account's applies.
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": bob.user_id })).send().await.unwrap();
    assert!(resp.status().is_success(), "{}", resp.status());
    assert_eq!(mine(&app, &bob).await["auto_save_photos_overrides"], json!([]));
}

/// Leaving without a choice for the conversation changes no setting: no `settings.changed`.
#[tokio::test]
async fn leaving_without_a_choice_emits_no_settings_change() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let c0 = app.cursor(&bob).await;
    let resp = app.auth_delete(&bob, &format!("/conversations/{conv}/members/{}", bob.user_id)).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let events = app.events_since(&bob, c0).await;
    assert!(events.iter().all(|e| e["type"] != "settings.changed"), "{events:?}");
}

/// Like the general choice: `settings.changed` for my devices only, and nothing when nothing changes.
#[tokio::test]
async fn a_conversation_choice_reaches_my_devices_only() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let alice2 = app.second_device(&alice, "Alice").await;
    let bob = app.register("Bob").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    let alice2_c0 = app.cursor(&alice2).await;
    let bob_c0 = app.cursor(&bob).await;

    assert_eq!(patch_here(&app, &alice, direct, json!({ "show_others_styles": true })).await.status(), 200);
    let changed = |events: Vec<Value>| events.iter().filter(|e| e["type"] == "settings.changed").count();
    assert_eq!(changed(app.events_since(&alice2, alice2_c0).await), 1);
    assert_eq!(mine(&app, &alice2).await["conversations"][0]["show_others_styles"], true);
    assert_eq!(changed(app.events_since(&bob, bob_c0).await), 0);
    let synced = app.auth_get(&bob, "/sync?since=0").send().await.unwrap().text().await.unwrap();
    assert!(!synced.contains("show_others_styles"), "{synced}");

    // The same choice again, or dropping a choice that does not exist: no event.
    let c1 = app.cursor(&alice).await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    assert_eq!(patch_here(&app, &alice, direct, json!({ "show_others_styles": true })).await.status(), 200);
    assert_eq!(patch_here(&app, &alice, group, json!({ "show_others_styles": null })).await.status(), 200);
    assert_eq!(changed(app.events_since(&alice, c1).await), 0);
}

/// A group I left is no longer listed; my choice there comes back if I return.
#[tokio::test]
async fn a_left_group_is_not_listed() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    assert_eq!(patch_here(&app, &bob, group, json!({ "show_others_styles": true })).await.status(), 200);
    let left = app.auth_delete(&bob, &format!("/conversations/{group}/members/{}", bob.user_id)).send().await.unwrap();
    assert_eq!(left.status(), 204);
    assert_eq!(mine(&app, &bob).await["conversations"], json!([]));
    assert_error(patch_here(&app, &bob, group, json!({ "show_others_styles": false })).await, 403, "not_member").await;
}
