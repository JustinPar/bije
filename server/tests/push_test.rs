mod common;

use common::{Session, TestApp};
use serde_json::json;
use uuid::Uuid;

async fn set_token(app: &TestApp, s: &Session, token: &str) {
    let resp = app.auth_post(s, "/devices/push-token").json(&json!({ "apns_token": token })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
}

#[tokio::test]
async fn new_group_message_notifies_members_except_author_and_muted() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    for (s, t) in [(&alice, "tok-alice"), (&bob, "tok-bob"), (&carol, "tok-carol")] {
        set_token(&app, s, t).await;
    }
    let conv = app.create_group(&alice, "Vacances", &[bob.user_id, carol.user_id]).await;
    app.auth_put(&bob, &format!("/conversations/{conv}/mute")).json(&json!({ "muted_until": "2099-01-01T00:00:00Z" })).send().await.unwrap();

    let message = app.send_text(&alice, conv, "on part à 8h").await;
    let sent = app.push.wait_for(1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    let sent_all = app.push.sent();
    assert_eq!(sent_all.len(), 1, "only carol: alice is the author, bob is muted");
    let n = &sent[0];
    assert_eq!(n.device_token, "tok-carol");
    let alert = n.alert.as_ref().unwrap();
    assert_eq!(alert.title, "Alice dans Vacances");
    assert_eq!(alert.body, "on part à 8h");
    assert_eq!(n.thread_id.as_deref(), Some(conv.to_string().as_str()));
    assert_eq!(n.seq, Some(message["seq"].as_i64().unwrap()), "the device removes it once read up to there");
    assert_eq!(n.message_id.map(|id| id.to_string()).as_deref(), message["id"].as_str(), "touching it opens on the message (#50)");
    assert_eq!(n.badge, Some(1));
    assert_eq!(n.server, "http://localhost", "PUBLIC_URL: the app finds the account");
    assert!(!n.silent);
}

#[tokio::test]
async fn direct_message_title_is_sender_and_image_body_is_photo() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_token(&app, &bob, "tok-bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = Uuid::new_v4();
    sqlx::query("INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path) VALUES ($1, $2, 'image/jpeg', 1, 1, 1, 'p', 't')")
        .bind(media).bind(alice.user_id).execute(&app.db).await.unwrap();
    app.auth_post(&alice, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": "img", "kind": "image", "media_id": media })).send().await.unwrap();
    let sent = app.push.wait_for(1, 2000).await;
    let alert = sent[0].alert.as_ref().unwrap();
    assert_eq!(alert.title, "Alice");
    assert_eq!(alert.body, "📷 Photo");
}

#[tokio::test]
async fn an_animated_image_is_announced_as_gif() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_token(&app, &bob, "tok-bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = Uuid::new_v4();
    sqlx::query("INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path, animated) VALUES ($1, $2, 'image/gif', 1, 1, 1, 'p', 't', true)")
        .bind(media).bind(alice.user_id).execute(&app.db).await.unwrap();
    app.auth_post(&alice, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": "gif", "kind": "image", "media_id": media, "body": "trop drôle" })).send().await.unwrap();
    let sent = app.push.wait_for(1, 2000).await;
    let alert = sent[0].alert.as_ref().unwrap();
    assert_eq!(alert.title, "Alice");
    assert_eq!(alert.body, "GIF", "the caption is not shown, as for a photo");
}

#[tokio::test]
async fn device_connected_over_websocket_gets_no_push_but_other_devices_do() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob_phone = app.register("Bob").await;
    set_token(&app, &bob_phone, "tok-phone").await;
    let bob_ipad = app.second_device(&bob_phone, "Bob").await;
    set_token(&app, &bob_ipad, "tok-ipad").await;
    let conv = app.create_direct(&alice, bob_phone.user_id).await;
    let _ws = app.ws(&bob_phone).await;

    app.send_text(&alice, conv, "coucou").await;
    let sent = app.push.wait_for(1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    assert_eq!(app.push.sent().len(), 1);
    assert_eq!(sent[0].device_token, "tok-ipad");
}

#[tokio::test]
async fn invalid_token_is_removed() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_token(&app, &bob, "tok-dead").await;
    app.push.mark_invalid("tok-dead");
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.send_text(&alice, conv, "hello?").await;
    app.push.wait_for(1, 2000).await;
    let mut token: Option<String> = Some(String::new());
    for _ in 0..40 {
        token = sqlx::query_scalar("SELECT apns_token FROM devices WHERE id = $1").bind(bob.device_id).fetch_one(&app.db).await.unwrap();
        if token.is_none() { break; }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    assert!(token.is_none(), "invalid token must be cleared");
}

#[tokio::test]
async fn reactions_do_not_notify() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_token(&app, &alice, "tok-alice").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let m = app.send_text(&alice, conv, "hi").await;
    app.auth_put(&bob, &format!("/messages/{}/reactions/👍", m["id"].as_str().unwrap())).send().await.unwrap();
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty());
}

#[tokio::test]
async fn reading_sends_a_silent_badge_update_to_the_other_devices() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob_phone = app.register("Bob").await;
    set_token(&app, &bob_phone, "tok-phone").await;
    let bob_ipad = app.second_device(&bob_phone, "Bob").await;
    set_token(&app, &bob_ipad, "tok-ipad").await;
    let conv = app.create_direct(&alice, bob_phone.user_id).await;
    app.send_text(&alice, conv, "1").await;
    app.send_text(&alice, conv, "2").await;
    app.push.wait_for(4, 2000).await; // 2 messages x 2 devices
    app.push.clear();

    app.auth_put(&bob_phone, &format!("/conversations/{conv}/read")).json(&json!({ "seq": 1 })).send().await.unwrap();
    let sent = app.push.wait_for(1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    assert_eq!(app.push.sent().len(), 1);
    assert_eq!(sent[0].device_token, "tok-ipad");
    assert!(sent[0].silent);
    assert!(sent[0].alert.is_none());
    assert!(sent[0].seq.is_none());
    assert!(sent[0].message_id.is_none());
    assert_eq!(sent[0].badge, Some(1));
}

#[tokio::test]
async fn a_conversation_marked_unread_counts_one_in_the_badge() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob_phone = app.register("Bob").await;
    set_token(&app, &bob_phone, "tok-phone").await;
    let bob_ipad = app.second_device(&bob_phone, "Bob").await;
    set_token(&app, &bob_ipad, "tok-ipad").await;
    let conv = app.create_direct(&alice, bob_phone.user_id).await;
    app.send_text(&alice, conv, "1").await;
    app.push.wait_for(2, 2000).await;
    app.auth_put(&bob_phone, &format!("/conversations/{conv}/read")).json(&json!({ "seq": 1 })).send().await.unwrap();
    app.push.wait_for(3, 2000).await;
    app.push.clear();

    // Marked on the phone: the iPad's badge goes to 1.
    app.auth_put(&bob_phone, &format!("/conversations/{conv}/unread")).send().await.unwrap();
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].device_token, "tok-ipad");
    assert!(sent[0].silent);
    assert_eq!(sent[0].badge, Some(1));
    app.push.clear();

    // A new message: 1 unread message, the mark is not counted on top of it.
    app.send_text(&alice, conv, "2").await;
    let sent = app.push.wait_for(2, 2000).await;
    assert!(sent.iter().all(|n| n.badge == Some(1)));
    app.push.clear();

    // Read on the phone: back to 0 on the iPad.
    app.auth_put(&bob_phone, &format!("/conversations/{conv}/read")).json(&json!({ "seq": 2 })).send().await.unwrap();
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].device_token, "tok-ipad");
    assert_eq!(sent[0].badge, Some(0));
}

#[tokio::test]
async fn same_client_id_sent_twice_pushes_once() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_token(&app, &bob, "tok-bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    for _ in 0..2 {
        let resp = app.auth_post(&alice, &format!("/conversations/{conv}/messages"))
            .json(&json!({ "client_id": "dup", "kind": "text", "body": "once" })).send().await.unwrap();
        assert!(resp.status() == 201 || resp.status() == 200);
    }
    app.push.wait_for(1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(app.push.sent().len(), 1);
}

#[tokio::test]
async fn read_that_does_not_move_the_position_sends_no_push() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob_phone = app.register("Bob").await;
    set_token(&app, &bob_phone, "tok-phone").await;
    let bob_ipad = app.second_device(&bob_phone, "Bob").await;
    set_token(&app, &bob_ipad, "tok-ipad").await;
    let conv = app.create_direct(&alice, bob_phone.user_id).await;
    app.send_text(&alice, conv, "1").await;
    app.push.wait_for(2, 2000).await;
    app.auth_put(&bob_phone, &format!("/conversations/{conv}/read")).json(&json!({ "seq": 1 })).send().await.unwrap();
    app.push.wait_for(3, 2000).await;
    app.push.clear();

    app.auth_put(&bob_phone, &format!("/conversations/{conv}/read")).json(&json!({ "seq": 1 })).send().await.unwrap();
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty());
}

#[tokio::test]
async fn connected_device_silent_for_over_40s_still_gets_the_push() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_token(&app, &bob, "tok-bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let _ws = app.ws(&bob).await;
    assert!(app.presence_is_device_online(bob.device_id));

    app.send_text(&alice, conv, "fresh").await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty(), "a device that just sent a frame is online");

    app.presence.backdate_last_frame(bob.device_id, std::time::Duration::from_secs(60));
    assert!(app.presence_is_device_online(bob.device_id), "the socket itself is still open");
    app.send_text(&alice, conv, "stale").await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].device_token, "tok-bob");
    assert_eq!(sent[0].alert.as_ref().unwrap().body, "stale");
}

#[tokio::test]
async fn ping_frame_makes_a_stale_device_online_again() {
    use futures::SinkExt;
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_token(&app, &bob, "tok-bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let mut ws = app.ws(&bob).await;
    app.presence.backdate_last_frame(bob.device_id, std::time::Duration::from_secs(60));
    ws.stream.send(tokio_tungstenite::tungstenite::Message::Text(r#"{"type":"ping"}"#.into())).await.unwrap();
    tokio::time::sleep(std::time::Duration::from_millis(100)).await;

    app.send_text(&alice, conv, "coucou").await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty());
}

#[tokio::test]
async fn a_mention_notifies_even_a_muted_member_with_a_mention_title() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let marie = app.register("Marie").await;
    let marie_claire = app.register("Marie Claire").await;
    for (s, t) in [(&bob, "tok-bob"), (&carol, "tok-carol"), (&marie, "tok-marie"), (&marie_claire, "tok-mc")] {
        set_token(&app, s, t).await;
    }
    let conv = app.create_group(&alice, "Vacances",
        &[bob.user_id, carol.user_id, marie.user_id, marie_claire.user_id]).await;
    for muted in [&bob, &carol] {
        app.auth_put(muted, &format!("/conversations/{conv}/mute"))
            .json(&json!({ "muted_until": "2099-01-01T00:00:00Z" })).send().await.unwrap();
    }

    app.send_text(&alice, conv, "@bob et @Marie Claire, on part à 8h").await;
    app.push.wait_for(3, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    let sent = app.push.sent();
    let title = |token: &str| sent.iter().find(|n| n.device_token == token).map(|n| n.alert.as_ref().unwrap().title.clone());
    assert_eq!(title("tok-bob").as_deref(), Some("Alice te mentionne dans Vacances"), "muted but mentioned");
    assert_eq!(title("tok-mc").as_deref(), Some("Alice te mentionne dans Vacances"));
    assert_eq!(title("tok-marie").as_deref(), Some("Alice dans Vacances"), "« Marie Claire » is not « Marie »");
    assert_eq!(title("tok-carol"), None, "muted and not mentioned");
    assert_eq!(sent.len(), 3);
}

#[tokio::test]
async fn a_direct_mention_has_the_short_mention_title() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_token(&app, &bob, "tok-bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.auth_put(&bob, &format!("/conversations/{conv}/mute"))
        .json(&json!({ "muted_until": "2099-01-01T00:00:00Z" })).send().await.unwrap();
    app.send_text(&alice, conv, "@Bob tu es là ?").await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].alert.as_ref().unwrap().title, "Alice te mentionne");
}

#[tokio::test]
async fn a_member_added_after_a_message_is_never_notified_for_it() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let dave = app.register("Dave").await;
    set_token(&app, &bob, "tok-bob").await;
    set_token(&app, &dave, "tok-dave").await;
    let conv = app.create_group(&alice, "Vacances", &[bob.user_id]).await;
    let message: bijsender::dto::MessageDto =
        serde_json::from_value(app.send_text(&alice, conv, "@Dave on part à 8h").await).unwrap();
    app.push.wait_for(1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    app.push.clear();

    // Dave joins after the message was sent, then its fan-out runs (as a late background task
    // would): he is a member now, and mentioned, but was not a member when it was sent.
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/members"))
        .json(&json!({ "user_id": dave.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    bijsender::push::fanout::new_message(&app.state, &message).await.unwrap();

    let tokens: Vec<String> = app.push.sent().into_iter().map(|n| n.device_token).collect();
    assert_eq!(tokens, ["tok-bob"], "only members at send time are notified");
}

#[tokio::test]
async fn a_system_message_never_pushes() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_token(&app, &bob, "tok-bob").await;
    let conv = app.create_group(&alice, "Vacances", &[bob.user_id]).await;
    let mut message: bijsender::dto::MessageDto =
        serde_json::from_value(app.send_text(&alice, conv, "@Bob salut").await).unwrap();
    app.push.wait_for(1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    app.push.clear();

    message.kind = bijsender::dto::MessageKind::System;
    bijsender::push::fanout::new_message(&app.state, &message).await.unwrap();
    assert!(app.push.sent().is_empty(), "system lines are silent, even with a mention");
}

#[tokio::test]
async fn a_mention_written_by_the_bot_does_not_break_through_mute() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    set_token(&app, &bob, "tok-bob").await;
    set_token(&app, &carol, "tok-carol").await;
    let conv = app.create_group(&alice, "Vacances", &[bob.user_id, carol.user_id]).await;
    app.auth_put(&bob, &format!("/conversations/{conv}/mute"))
        .json(&json!({ "muted_until": "2099-01-01T00:00:00Z" })).send().await.unwrap();
    let mut message: bijsender::dto::MessageDto =
        serde_json::from_value(app.send_text(&alice, conv, "salut").await).unwrap();
    app.push.wait_for(1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    app.push.clear();

    // The same fan-out as a bot reply (`ai/mention.rs` posts through `post_message`).
    message.author_id = bijsender::dto::BOT_USER_ID;
    message.body = "@Bob et @Carol, bonne idée".into();
    bijsender::push::fanout::new_message(&app.state, &message).await.unwrap();

    let sent = app.push.sent();
    assert_eq!(sent.len(), 1, "bob is muted: a bot mention follows normal mute rules");
    assert_eq!(sent[0].device_token, "tok-carol");
    assert_eq!(sent[0].alert.as_ref().unwrap().title, "ia dans Vacances", "no mention title for the bot");
}

async fn set_fcm_token(app: &TestApp, s: &Session, token: &str) {
    let resp = app.auth_post(s, "/devices/push-token").json(&json!({ "fcm_token": token })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
}

/// #74: an Android phone (FCM) and an iPhone (APNs) of the same person both get the message,
/// each through its own provider, then both get the silent read update.
#[tokio::test]
async fn android_devices_get_their_push_through_fcm() {
    use bijsender::push::PushProvider;
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob_android = app.register("Bob").await;
    set_fcm_token(&app, &bob_android, "fcm-bob").await;
    let bob_iphone = app.second_device(&bob_android, "Bob").await;
    set_token(&app, &bob_iphone, "tok-bob").await;
    let bob_web = app.second_device(&bob_android, "Bob").await;
    let conv = app.create_direct(&alice, bob_android.user_id).await;

    let message = app.send_text(&alice, conv, "coucou").await;
    let sent = app.push.wait_for(2, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    assert_eq!(app.push.sent().len(), 2);
    let android = sent.iter().find(|n| n.device_token == "fcm-bob").expect("pushed to the Android phone");
    assert_eq!(android.provider, PushProvider::Fcm);
    assert_eq!(android.alert.as_ref().unwrap().body, "coucou");
    assert_eq!(android.seq, Some(message["seq"].as_i64().unwrap()));
    assert_eq!(android.message_id.map(|id| id.to_string()).as_deref(), message["id"].as_str());
    assert_eq!(android.conversation_id, Some(conv));
    let iphone = sent.iter().find(|n| n.device_token == "tok-bob").expect("pushed to the iPhone");
    assert_eq!(iphone.provider, PushProvider::Apns);
    app.push.clear();

    app.auth_put(&bob_web, &format!("/conversations/{conv}/read")).json(&json!({ "seq": message["seq"] })).send().await.unwrap();
    let sent = app.push.wait_for(2, 2000).await;
    assert!(sent.iter().all(|n| n.silent && n.alert.is_none()));
    assert!(sent.iter().any(|n| n.provider == PushProvider::Fcm && n.device_token == "fcm-bob"));

    let devices: serde_json::Value = app.auth_get(&bob_android, "/devices").send().await.unwrap().json().await.unwrap();
    let me = devices["devices"].as_array().unwrap().iter().find(|d| d["id"] == bob_android.device_id.to_string()).unwrap().clone();
    assert_eq!(me["has_push"], true, "an FCM token counts as push");
}

#[tokio::test]
async fn an_invalid_fcm_token_is_cleared_and_only_it() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_fcm_token(&app, &bob, "fcm-dead").await;
    app.push.mark_invalid("fcm-dead");
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.send_text(&alice, conv, "hello?").await;
    app.push.wait_for(1, 2000).await;
    let mut token: Option<String> = Some(String::new());
    for _ in 0..40 {
        token = sqlx::query_scalar("SELECT fcm_token FROM devices WHERE id = $1").bind(bob.device_id).fetch_one(&app.db).await.unwrap();
        if token.is_none() { break; }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    assert!(token.is_none(), "invalid FCM token must be cleared");
}

#[tokio::test]
async fn the_push_token_route_takes_exactly_one_token() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    for body in [json!({}), json!({ "apns_token": "a", "fcm_token": "f" }), json!({ "fcm_token": "  " })] {
        let resp = app.auth_post(&alice, "/devices/push-token").json(&body).send().await.unwrap();
        common::assert_error(resp, 400, "bad_request").await;
    }
}

/// The same phone signed in again (the logout never reached the server): the old row loses the
/// token, so each push arrives once. Another account's row keeps its own: nobody can cut someone
/// else's pushes by registering their token.
#[tokio::test]
async fn a_token_moves_between_my_devices_only() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob_before = app.register("Bob").await;
    set_fcm_token(&app, &bob_before, "fcm-phone").await;
    let bob_after = app.second_device(&bob_before, "Bob").await;
    set_fcm_token(&app, &bob_after, "fcm-phone").await;
    let token = |id| sqlx::query_scalar::<_, Option<String>>("SELECT fcm_token FROM devices WHERE id = $1").bind(id).fetch_one(&app.db);
    assert!(token(bob_before.device_id).await.unwrap().is_none());

    let conv = app.create_direct(&alice, bob_before.user_id).await;
    app.send_text(&alice, conv, "une seule fois").await;
    app.push.wait_for(1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(app.push.sent().len(), 1, "one push for the phone, not one per device row");

    set_fcm_token(&app, &alice, "fcm-phone").await;
    assert_eq!(token(bob_after.device_id).await.unwrap().as_deref(), Some("fcm-phone"), "another account's token is never cleared");
}

/// A browser's push subscription (#70): a real P-256 key and a 16-byte secret, on Chrome's push service.
fn web_subscription(id: &str) -> serde_json::Value {
    use base64::{engine::general_purpose::URL_SAFE_NO_PAD, Engine};
    use ring::rand::{SecureRandom, SystemRandom};
    let rng = SystemRandom::new();
    let key = ring::agreement::EphemeralPrivateKey::generate(&ring::agreement::ECDH_P256, &rng).unwrap();
    let mut auth = [0u8; 16];
    rng.fill(&mut auth).unwrap();
    json!({
        "endpoint": format!("https://fcm.googleapis.com/fcm/send/{id}"),
        "expirationTime": null,
        "keys": { "p256dh": URL_SAFE_NO_PAD.encode(key.compute_public_key().unwrap().as_ref()), "auth": URL_SAFE_NO_PAD.encode(auth) },
    })
}

async fn set_web_push(app: &TestApp, s: &Session, subscription: &serde_json::Value) {
    let resp = app.auth_post(s, "/devices/push-token").json(&json!({ "web_push": subscription })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
}

async fn web_push_column(app: &TestApp, device: Uuid) -> Option<String> {
    sqlx::query_scalar("SELECT web_push FROM devices WHERE id = $1").bind(device).fetch_one(&app.db).await.unwrap()
}

/// #70: a web device with a subscription gets the message through Web Push, same text and rules,
/// and no silent read update (browsers show a notification for every push).
#[tokio::test]
async fn web_devices_get_their_push_through_web_push() {
    use bijsender::push::PushProvider;
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob_web = app.register("Bob").await;
    let subscription = web_subscription("bob");
    set_web_push(&app, &bob_web, &subscription).await;
    let bob_phone = app.second_device(&bob_web, "Bob").await;
    let conv = app.create_group(&alice, "Vacances", &[bob_web.user_id]).await;

    let message = app.send_text(&alice, conv, "on part à 8h").await;
    let sent = app.push.wait_for(1, 2000).await;
    let n = &sent[0];
    assert_eq!(n.provider, PushProvider::WebPush);
    let stored: serde_json::Value = serde_json::from_str(&n.device_token).unwrap();
    assert_eq!(stored, json!({ "endpoint": subscription["endpoint"], "keys": subscription["keys"] }), "the subscription, without expirationTime");
    assert_eq!(n.alert.as_ref().unwrap().title, "Alice dans Vacances");
    assert_eq!(n.alert.as_ref().unwrap().body, "on part à 8h");
    assert_eq!(n.conversation_id, Some(conv));
    assert_eq!(n.seq, Some(message["seq"].as_i64().unwrap()));
    assert_eq!(n.message_id.map(|id| id.to_string()).as_deref(), message["id"].as_str());
    app.push.clear();

    app.auth_put(&bob_phone, &format!("/conversations/{conv}/read")).json(&json!({ "seq": message["seq"] })).send().await.unwrap();
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty(), "no silent push to a browser: {:?}", app.push.sent());

    // Muted: nothing; a mention breaks through, as for the apps.
    app.auth_put(&bob_web, &format!("/conversations/{conv}/mute")).json(&json!({ "muted_until": "2099-01-01T00:00:00Z" })).send().await.unwrap();
    app.send_text(&alice, conv, "rien").await;
    app.send_text(&alice, conv, "@Bob tu viens ?").await;
    let sent = app.push.wait_for(1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    assert_eq!(app.push.sent().len(), 1);
    assert_eq!(sent[0].alert.as_ref().unwrap().title, "Alice te mentionne dans Vacances");

    let devices: serde_json::Value = app.auth_get(&bob_web, "/devices").send().await.unwrap().json().await.unwrap();
    let me = devices["devices"].as_array().unwrap().iter().find(|d| d["id"] == bob_web.device_id.to_string()).unwrap().clone();
    assert_eq!(me["has_push"], true, "a Web Push subscription counts as push");
}

#[tokio::test]
async fn a_gone_web_push_subscription_is_cleared() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    set_web_push(&app, &bob, &web_subscription("gone")).await;
    let column = web_push_column(&app, bob.device_id).await.unwrap();
    app.push.mark_invalid(&column);
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.send_text(&alice, conv, "hello?").await;
    app.push.wait_for(1, 2000).await;
    let mut cleared = false;
    for _ in 0..40 {
        if web_push_column(&app, bob.device_id).await.is_none() {
            cleared = true;
            break;
        }
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
    }
    assert!(cleared, "a gone subscription must be cleared");
}

#[tokio::test]
async fn a_web_push_subscription_must_be_a_known_push_service_with_valid_keys() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let mut http = web_subscription("x");
    http["endpoint"] = json!("http://fcm.googleapis.com/fcm/send/x");
    let mut elsewhere = web_subscription("x");
    elsewhere["endpoint"] = json!("https://127.0.0.1:5432/");
    let mut short_auth = web_subscription("x");
    short_auth["keys"]["auth"] = json!("AAAA");
    for web_push in [http, elsewhere, short_auth, json!({ "endpoint": "https://fcm.googleapis.com/x" }), json!("texte")] {
        let resp = app.auth_post(&alice, "/devices/push-token").json(&json!({ "web_push": web_push })).send().await.unwrap();
        common::assert_error(resp, 400, "bad_request").await;
    }
    let both = json!({ "fcm_token": "f", "web_push": web_subscription("x") });
    common::assert_error(app.auth_post(&alice, "/devices/push-token").json(&both).send().await.unwrap(), 400, "bad_request").await;
    assert!(web_push_column(&app, alice.device_id).await.is_none());
}

/// The same browser signed in again: the old row loses the subscription. `DELETE /devices/push-token`
/// ends it.
#[tokio::test]
async fn a_web_push_subscription_moves_between_my_devices_and_can_be_removed() {
    let app = TestApp::spawn().await;
    let bob_before = app.register("Bob").await;
    let subscription = web_subscription("same-browser");
    set_web_push(&app, &bob_before, &subscription).await;
    let bob_after = app.second_device(&bob_before, "Bob").await;
    set_web_push(&app, &bob_after, &subscription).await;
    assert!(web_push_column(&app, bob_before.device_id).await.is_none());
    assert!(web_push_column(&app, bob_after.device_id).await.is_some());

    let resp = app.delete("/devices/push-token").bearer_auth(&bob_after.token).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert!(web_push_column(&app, bob_after.device_id).await.is_none());
}

/// A shared browser: Alice's session ended without a sign-out (cookies cleared), then Bob signs in
/// and the browser hands him the same subscription. Alice's row loses it, or her messages would show
/// on Bob's screen (the service worker shows every push). Unlike APNs and FCM tokens, a subscription
/// carries its secret keys, so nobody can cut someone else's pushes this way.
#[tokio::test]
async fn a_web_push_subscription_leaves_another_account_on_the_same_browser() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let subscription = web_subscription("shared-browser");
    set_web_push(&app, &alice, &subscription).await;
    set_web_push(&app, &bob, &subscription).await;
    assert!(web_push_column(&app, alice.device_id).await.is_none(), "the previous account's row loses the subscription");
    assert!(web_push_column(&app, bob.device_id).await.is_some());

    let conv = app.create_direct(&carol, alice.user_id).await;
    app.send_text(&carol, conv, "pour Alice seulement").await;
    tokio::time::sleep(std::time::Duration::from_millis(400)).await;
    assert!(app.push.sent().is_empty(), "nothing for Alice reaches the shared browser: {:?}", app.push.sent());
}

#[tokio::test]
async fn the_web_push_key_is_served_when_the_server_has_one() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    common::assert_error(app.auth_get(&alice, "/devices/web-push-key").send().await.unwrap(), 503, "web_push_unavailable").await;

    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("secrets/web-push-vapid.pem");
    let key_path = path.clone();
    let app = TestApp::spawn_with(move |c| c.web_push_key_path = Some(key_path)).await;
    let alice = app.register("Alice").await;
    assert_eq!(app.get("/devices/web-push-key").send().await.unwrap().status(), 401, "signed in only");
    let body: serde_json::Value = app.auth_get(&alice, "/devices/web-push-key").send().await.unwrap().json().await.unwrap();
    let key = bijsender::push::webpush::VapidKey::load_or_generate(&path).unwrap();
    assert_eq!(body, json!({ "public_key": key.public_key() }), "the key the server created at startup");
}

#[tokio::test]
async fn a_notice_reaches_the_users_devices_except_the_live_ones() {
    use bijsender::push::fanout::{notify_users, Notice};
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let rob = app.register("Rob").await;
    set_token(&app, &lea, "tok-lea").await;
    set_fcm_token(&app, &tom, "fcm-tom").await;
    set_token(&app, &rob, "tok-rob").await;
    let _ws = app.ws(&tom).await;
    let id = Uuid::new_v4();
    let notice = Notice { title: "💎 T".into(), body: "B".into(), bijou_id: Some(id), bijou_event: Some("changed"), conversation_id: None };
    notify_users(&app.state, &[lea.user_id, tom.user_id], &notice).await.unwrap();
    let sent = app.push.sent();
    assert_eq!(sent.len(), 1, "Tom is live, Rob is not addressed");
    let n = &sent[0];
    assert_eq!(n.device_token, "tok-lea");
    let alert = n.alert.as_ref().unwrap();
    assert_eq!((alert.title.as_str(), alert.body.as_str()), ("💎 T", "B"));
    assert_eq!(n.bijou_id, Some(id));
    assert_eq!(n.bijou_event, Some("changed"), "what happened travels to the device");
    assert_eq!(n.thread_id.as_deref(), Some(format!("bijou-{id}").as_str()));
    assert_eq!((n.seq, n.message_id, n.conversation_id), (None, None, None));
    assert!(!n.silent);
}

/// Multi-server: an iPhone or Mac app that computes its icon badge over all its accounts gets no `badge` from APNs, on
/// messages and read updates alike; Android keeps its badge; re-registering without the flag brings it back.
#[tokio::test]
async fn an_app_that_computes_its_badge_gets_none_on_apns() {
    let app = TestApp::spawn_with(|c| c.public_url = "https://bije.example.org/".into()).await;
    let alice = app.register("Alice").await;
    let bob_phone = app.register("Bob").await;
    let register = |s: Session, body: serde_json::Value| {
        let app = &app;
        async move {
            let resp = app.auth_post(&s, "/devices/push-token").json(&body).send().await.unwrap();
            assert_eq!(resp.status(), 204);
        }
    };
    register(bob_phone.clone(), json!({ "apns_token": "tok-phone", "computes_badge": true })).await;
    let bob_android = app.second_device(&bob_phone, "Bob").await;
    register(bob_android.clone(), json!({ "fcm_token": "tok-android", "computes_badge": true })).await;
    let conv = app.create_direct(&alice, bob_phone.user_id).await;

    app.send_text(&alice, conv, "1").await;
    let sent = app.push.wait_for(2, 2000).await;
    let by_token = |sent: &[bijsender::push::PushNotification], token: &str| sent.iter().find(|n| n.device_token == token).cloned().unwrap();
    assert_eq!(by_token(&sent, "tok-phone").badge, None);
    assert_eq!(by_token(&sent, "tok-android").badge, Some(1), "only APNs drops it");
    assert!(sent.iter().all(|n| n.server == "https://bije.example.org"), "PUBLIC_URL without its final /");
    app.push.clear();

    // A read update on Android: the phone is still woken (silent), without a badge.
    app.auth_put(&bob_android, &format!("/conversations/{conv}/read")).json(&json!({ "seq": 1 })).send().await.unwrap();
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].device_token, "tok-phone");
    assert!(sent[0].silent);
    assert_eq!(sent[0].badge, None);
    assert_eq!(sent[0].server, "https://bije.example.org");
    app.push.clear();

    // An older build of the app registers again without the flag: the server sets the badge again.
    register(bob_phone.clone(), json!({ "apns_token": "tok-phone" })).await;
    app.send_text(&alice, conv, "2").await;
    let sent = app.push.wait_for(2, 2000).await;
    assert_eq!(by_token(&sent, "tok-phone").badge, Some(1));
}
