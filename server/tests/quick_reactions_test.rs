mod common;

use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use uuid::Uuid;

async fn mine(app: &TestApp, s: &Session) -> Value {
    let resp = app.auth_get(s, "/quick-reactions").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    resp.json().await.unwrap()
}

async fn put_global(app: &TestApp, s: &Session, emojis: Value) -> reqwest::Response {
    app.auth_put(s, "/quick-reactions").json(&json!({ "emojis": emojis })).send().await.unwrap()
}

async fn put_conversation(app: &TestApp, s: &Session, conv: Uuid, emojis: Value) -> reqwest::Response {
    app.auth_put(s, &format!("/conversations/{conv}/quick-reactions")).json(&json!({ "emojis": emojis })).send().await.unwrap()
}

async fn patch_group(app: &TestApp, s: &Session, conv: Uuid, body: Value) -> reqwest::Response {
    app.auth_patch(s, &format!("/conversations/{conv}")).json(&body).send().await.unwrap()
}

#[tokio::test]
async fn my_general_list_is_set_and_reset() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    assert_eq!(mine(&app, &alice).await, json!({ "global": null, "conversations": [] }));

    assert_eq!(put_global(&app, &alice, json!(["🔥", "👍", "🔥"])).await.status(), 204);
    assert_eq!(mine(&app, &alice).await["global"], json!(["🔥", "👍"]), "order kept, repeats dropped");

    assert_eq!(put_global(&app, &alice, json!(["🎉"])).await.status(), 204);
    assert_eq!(mine(&app, &alice).await["global"], json!(["🎉"]), "replaced, not merged");

    // null, and an absent field, both go back to the default.
    assert_eq!(put_global(&app, &alice, Value::Null).await.status(), 204);
    assert_eq!(mine(&app, &alice).await["global"], Value::Null);
    assert_eq!(put_global(&app, &alice, json!(["🎉"])).await.status(), 204);
    let resp = app.auth_put(&alice, "/quick-reactions").json(&json!({})).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(mine(&app, &alice).await["global"], Value::Null);
}

#[tokio::test]
async fn my_list_for_a_conversation_is_set_and_reset() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let direct = app.create_direct(&alice, bob.user_id).await;

    assert_eq!(put_conversation(&app, &bob, group, json!(["😂", "🙏"])).await.status(), 204);
    assert_eq!(put_conversation(&app, &bob, direct, json!(["❤️"])).await.status(), 204, "direct conversations too");
    let body = mine(&app, &bob).await;
    assert_eq!(body["global"], Value::Null, "a conversation list is not the general one");
    let mut listed: Vec<(String, Value)> = body["conversations"].as_array().unwrap().iter()
        .map(|c| (c["conversation_id"].as_str().unwrap().to_string(), c["emojis"].clone())).collect();
    listed.sort_by(|a, b| a.0.cmp(&b.0));
    let mut expected = vec![(group.to_string(), json!(["😂", "🙏"])), (direct.to_string(), json!(["❤️"]))];
    expected.sort_by(|a, b| a.0.cmp(&b.0));
    assert_eq!(listed, expected);

    assert_eq!(put_conversation(&app, &bob, group, Value::Null).await.status(), 204);
    let body = mine(&app, &bob).await;
    assert_eq!(body["conversations"], json!([{ "conversation_id": direct, "emojis": ["❤️"] }]));

    // Alice never sees Bob's lists.
    assert_eq!(mine(&app, &alice).await, json!({ "global": null, "conversations": [] }));
}

#[tokio::test]
async fn lists_are_validated() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let group = app.create_group(&alice, "Famille", &[]).await;
    let nine = json!(["👍", "❤️", "😂", "😮", "😢", "🙏", "🔥", "🎉", "👏"]);
    let eight = json!(["👍", "❤️", "😂", "😮", "😢", "🙏", "🔥", "🎉"]);
    for bad in [json!([]), nine.clone(), json!(["👍", ""]), json!(["👍", "a b"]), json!(["x".repeat(17)]), json!("👍")] {
        assert_error(put_global(&app, &alice, bad.clone()).await, if bad.is_string() { 422 } else { 400 }, "bad_request").await;
        if !bad.is_string() {
            assert_error(put_conversation(&app, &alice, group, bad.clone()).await, 400, "bad_request").await;
            assert_error(patch_group(&app, &alice, group, json!({ "quick_reactions": bad })).await, 400, "bad_request").await;
        }
    }
    assert_eq!(put_global(&app, &alice, eight).await.status(), 204);
    assert_eq!(mine(&app, &alice).await["global"].as_array().unwrap().len(), 8);
}

#[tokio::test]
async fn only_a_member_can_keep_a_list_for_a_conversation() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let group = app.create_group(&alice, "Moi seule", &[]).await;
    assert_error(put_conversation(&app, &bob, group, json!(["👍"])).await, 403, "not_member").await;
    assert_error(put_conversation(&app, &bob, Uuid::new_v4(), json!(["👍"])).await, 403, "not_member").await;
    // A reset by a stranger is refused the same way: it must not probe the conversation either.
    assert_error(put_conversation(&app, &bob, group, Value::Null).await, 403, "not_member").await;
}

#[tokio::test]
async fn leaving_a_conversation_hides_my_list_for_it() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    assert_eq!(put_conversation(&app, &bob, group, json!(["😂"])).await.status(), 204);
    assert_eq!(mine(&app, &bob).await["conversations"].as_array().unwrap().len(), 1);
    let resp = app.auth_delete(&bob, &format!("/conversations/{group}/members/{}", bob.user_id)).send().await.unwrap();
    assert!(resp.status().is_success(), "leave: {}", resp.status());
    assert!(mine(&app, &bob).await["conversations"].as_array().unwrap().is_empty());
}

#[tokio::test]
async fn a_group_admin_sets_the_list_for_everyone() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let bob_c0 = app.cursor(&bob).await;

    let resp = patch_group(&app, &alice, group, json!({ "quick_reactions": ["🔥", "🎉"] })).await;
    assert_eq!(resp.status(), 200);
    let conversation: Value = resp.json().await.unwrap();
    assert_eq!(conversation["quick_reactions"], json!(["🔥", "🎉"]));
    assert_eq!(conversation["title"], "Famille", "the title is left alone");

    // Bob gets it through the conversation event, and in a fresh snapshot.
    let events = app.events_since(&bob, bob_c0).await;
    let updated: Vec<&Value> = events.iter().filter(|e| e["type"] == "conversation.updated").collect();
    assert_eq!(updated.len(), 1);
    assert_eq!(updated[0]["payload"]["conversation"]["quick_reactions"], json!(["🔥", "🎉"]));
    let snapshot = app.sync_from(&bob, 0).await;
    let seen = snapshot["snapshot"]["conversations"].as_array().unwrap().iter()
        .find(|c| c["id"] == json!(group)).unwrap().clone();
    assert_eq!(seen["quick_reactions"], json!(["🔥", "🎉"]));

    // Changing the title alone keeps the list; null resets it.
    let resp = patch_group(&app, &alice, group, json!({ "title": "Famille proche" })).await;
    assert_eq!(resp.json::<Value>().await.unwrap()["quick_reactions"], json!(["🔥", "🎉"]));
    let resp = patch_group(&app, &alice, group, json!({ "quick_reactions": null })).await;
    assert_eq!(resp.json::<Value>().await.unwrap()["quick_reactions"], Value::Null);
}

#[tokio::test]
async fn only_a_group_admin_sets_the_list_for_everyone() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    app.set_role(&alice, group, bob.user_id, "member").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    let stranger = app.register("Carl").await;

    assert_error(patch_group(&app, &bob, group, json!({ "quick_reactions": ["🔥"] })).await, 403, "not_admin").await;
    assert_error(patch_group(&app, &stranger, group, json!({ "quick_reactions": ["🔥"] })).await, 403, "not_member").await;
    // No « everyone » in a direct conversation: each person keeps their own list there.
    assert_error(patch_group(&app, &alice, direct, json!({ "quick_reactions": ["🔥"] })).await, 400, "bad_request").await;
}

/// The members' own lists never leave their owner: not in events, not in the shared conversation.
#[tokio::test]
async fn personal_lists_are_private() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let alice2 = app.second_device(&alice, "Alice").await;
    let bob = app.register("Bob").await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let bob_c0 = app.cursor(&bob).await;
    let alice2_c0 = app.cursor(&alice2).await;

    assert_eq!(put_global(&app, &alice, json!(["🔥"])).await.status(), 204);
    assert_eq!(put_conversation(&app, &alice, group, json!(["🎉"])).await.status(), 204);

    // Both of Alice's devices hear about it, with an empty payload.
    let mine_events = app.events_since(&alice2, alice2_c0).await;
    let changed: Vec<&Value> = mine_events.iter().filter(|e| e["type"] == "quick_reactions.changed").collect();
    assert_eq!(changed.len(), 2);
    for e in changed {
        assert!(e["conversation_id"].is_null());
        assert_eq!(e["payload"], json!({}));
    }
    // Bob hears nothing, and the shared conversation carries none of it.
    let theirs = app.events_since(&bob, bob_c0).await;
    assert!(theirs.iter().all(|e| e["type"] != "quick_reactions.changed"), "{theirs:?}");
    let snapshot = app.sync_from(&bob, 0).await;
    let conversation = snapshot["snapshot"]["conversations"].as_array().unwrap().iter()
        .find(|c| c["id"] == json!(group)).unwrap().clone();
    assert_eq!(conversation["quick_reactions"], Value::Null);
    assert!(!snapshot.to_string().contains("🔥") && !snapshot.to_string().contains("🎉"));
    assert_eq!(mine(&app, &bob).await, json!({ "global": null, "conversations": [] }));
}

/// A set or reset that changes nothing emits no `quick_reactions.changed` (no refetch on every device).
#[tokio::test]
async fn a_change_that_changes_nothing_emits_nothing() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    assert_eq!(put_global(&app, &alice, json!(["🔥"])).await.status(), 204);
    assert_eq!(put_conversation(&app, &alice, group, json!(["🎉"])).await.status(), 204);
    let alice_c0 = app.cursor(&alice).await;
    let bob_c0 = app.cursor(&bob).await;

    assert_eq!(put_global(&app, &alice, json!(["🔥"])).await.status(), 204);
    assert_eq!(put_global(&app, &alice, json!(["🔥", "🔥"])).await.status(), 204, "the same list once repeats are dropped");
    assert_eq!(put_conversation(&app, &alice, group, json!(["🎉"])).await.status(), 204);
    assert_eq!(put_conversation(&app, &bob, group, Value::Null).await.status(), 204, "nothing to reset");
    assert_eq!(put_global(&app, &bob, Value::Null).await.status(), 204, "nothing to reset");
    for (session, c0) in [(&alice, alice_c0), (&bob, bob_c0)] {
        let events = app.events_since(session, c0).await;
        assert!(events.iter().all(|e| e["type"] != "quick_reactions.changed"), "{events:?}");
    }

    // A real change still emits, once.
    assert_eq!(put_global(&app, &alice, Value::Null).await.status(), 204);
    assert_eq!(put_global(&app, &alice, Value::Null).await.status(), 204);
    let changed = app.events_since(&alice, alice_c0).await.into_iter()
        .filter(|e| e["type"] == "quick_reactions.changed").count();
    assert_eq!(changed, 1);
}
