mod common;

use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use uuid::Uuid;

/// Alice and Bob in a direct conversation.
async fn pair() -> (TestApp, Session, Session, Uuid) {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    (app, alice, bob, conv)
}

fn id_of(v: &Value) -> Uuid {
    v["id"].as_str().unwrap().parse().unwrap()
}

#[tokio::test]
async fn a_voice_message_starts_pending_with_its_duration() {
    let (app, alice, bob, conv) = pair().await;
    let since = app.cursor(&bob).await;
    let upload = app.upload_voice(&alice).await;
    let resp = app.send_voice(&alice, conv, id_of(&upload)).await;
    assert_eq!(resp.status(), 201);
    let msg: Value = resp.json().await.unwrap();
    assert_eq!(msg["kind"], "voice");
    assert_eq!(msg["body"], "");
    assert_eq!(msg["voice"], json!({"duration_ms": upload["duration_ms"], "status": "pending", "transcript": null, "summary": null, "audio_expired": false}));

    let (status, attempts): (String, i32) = sqlx::query_as("SELECT status, attempts FROM voice_transcripts WHERE message_id = $1")
        .bind(id_of(&msg)).fetch_one(&app.db).await.unwrap();
    assert_eq!((status.as_str(), attempts), ("pending", 0));

    let events = app.events_since(&bob, since).await;
    let new = events.iter().find(|e| e["type"] == "message.new").unwrap();
    assert_eq!(new["payload"]["message"]["voice"]["status"], "pending");
    // Bob can listen: the media is attached to a message of his conversation.
    let media = upload["id"].as_str().unwrap();
    assert_eq!(app.auth_get(&bob, &format!("/media/{media}")).send().await.unwrap().status(), 200);
}

#[tokio::test]
async fn without_whisper_the_transcript_is_failed_at_once() {
    let (app, alice, _bob, conv) = pair().await;
    app.whisper.set_enabled(false);
    let upload = app.upload_voice(&alice).await;
    let msg: Value = app.send_voice(&alice, conv, id_of(&upload)).await.json().await.unwrap();
    assert_eq!(msg["voice"]["status"], "failed");
}

#[tokio::test]
async fn resending_the_same_client_id_creates_one_message() {
    let (app, alice, _bob, conv) = pair().await;
    let upload = app.upload_voice(&alice).await;
    let body = json!({"client_id": "vocal-1", "kind": "voice", "media_id": upload["id"]});
    let path = format!("/conversations/{conv}/messages");
    assert_eq!(app.auth_post(&alice, &path).json(&body).send().await.unwrap().status(), 201);
    assert_eq!(app.auth_post(&alice, &path).json(&body).send().await.unwrap().status(), 200);
    let n: i64 = sqlx::query_scalar("SELECT count(*) FROM voice_transcripts").fetch_one(&app.db).await.unwrap();
    assert_eq!(n, 1);
}

#[tokio::test]
async fn voice_rules_are_enforced() {
    let (app, alice, bob, conv) = pair().await;
    let path = format!("/conversations/{conv}/messages");
    let send = |body: Value| app.auth_post(&alice, &path).json(&body).send();

    assert_error(send(json!({"client_id": "a", "kind": "voice"})).await.unwrap(), 400, "bad_request").await;
    let mine = app.upload_voice(&alice).await;
    assert_error(send(json!({"client_id": "b", "kind": "voice", "media_id": mine["id"], "body": "légende"})).await.unwrap(), 400, "bad_request").await;
    // Bob's recording cannot be posted by Alice.
    let his = app.upload_voice(&bob).await;
    assert_error(send(json!({"client_id": "c", "kind": "voice", "media_id": his["id"]})).await.unwrap(), 400, "bad_request").await;
    // A photo is not a voice recording, and a voice recording is not a photo nor an avatar.
    let photo = app.insert_media(alice.user_id).await;
    assert_error(send(json!({"client_id": "d", "kind": "voice", "media_id": photo})).await.unwrap(), 400, "bad_request").await;
    assert_error(send(json!({"client_id": "e", "kind": "image", "media_id": mine["id"]})).await.unwrap(), 400, "bad_request").await;
    let avatar = app.auth_patch(&alice, "/users/me").json(&json!({"avatar_media_id": mine["id"]})).send().await.unwrap();
    assert_error(avatar, 400, "bad_request").await;
    // A blank body is fine; a recording is used once.
    assert_eq!(send(json!({"client_id": "f", "kind": "voice", "media_id": mine["id"], "body": "  "})).await.unwrap().status(), 201);
    assert_error(send(json!({"client_id": "g", "kind": "voice", "media_id": mine["id"]})).await.unwrap(), 400, "bad_request").await;
    assert_error(send(json!({"client_id": "h", "kind": "sticker"})).await.unwrap(), 400, "bad_request").await;
}

#[tokio::test]
async fn an_expired_recording_cannot_be_sent() {
    let (app, alice, _bob, conv) = pair().await;
    let mine = app.upload_voice(&alice).await;
    sqlx::query("UPDATE media SET expired_at = now() WHERE id = $1")
        .bind(id_of(&mine)).execute(&app.db).await.unwrap();
    let resp = app.send_voice(&alice, conv, id_of(&mine)).await;
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn a_voice_recording_is_not_a_group_avatar() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let group = app.create_group(&alice, "Équipe", &[bob.user_id]).await;
    let mine = app.upload_voice(&alice).await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{group}")).json(&json!({"avatar_media_id": mine["id"]})).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn voice_messages_cannot_be_edited() {
    let (app, alice, _bob, conv) = pair().await;
    let upload = app.upload_voice(&alice).await;
    let msg: Value = app.send_voice(&alice, conv, id_of(&upload)).await.json().await.unwrap();
    let resp = app.auth_patch(&alice, &format!("/messages/{}", msg["id"].as_str().unwrap())).json(&json!({"body": "texte"})).send().await.unwrap();
    assert_error(resp, 400, "not_editable").await;
}

#[tokio::test]
async fn voice_messages_take_replies_reactions_and_deletion() {
    let (app, alice, bob, conv) = pair().await;
    let upload = app.upload_voice(&alice).await;
    let msg: Value = app.send_voice(&alice, conv, id_of(&upload)).await.json().await.unwrap();
    let id = msg["id"].as_str().unwrap();

    let reply = json!({"client_id": Uuid::new_v4(), "kind": "text", "body": "bien reçu", "reply_to_id": id});
    assert_eq!(app.auth_post(&bob, &format!("/conversations/{conv}/messages")).json(&reply).send().await.unwrap().status(), 201);
    assert_eq!(app.auth_put(&bob, &format!("/messages/{id}/reactions/👍")).send().await.unwrap().status(), 204);

    let deleted: Value = app.auth_delete(&alice, &format!("/messages/{id}")).send().await.unwrap().json().await.unwrap();
    assert!(deleted["deleted_at"].is_string());
    assert!(deleted["voice"].is_null(), "no duration nor transcript left: {deleted}");
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM voice_transcripts").fetch_one(&app.db).await.unwrap();
    assert_eq!(left, 0, "the transcript goes with the message");
}

#[tokio::test]
async fn concurrent_identical_voice_sends_create_one_message() {
    let (app, alice, _bob, conv) = pair().await;
    let upload = app.upload_voice(&alice).await;
    let body = json!({"client_id": "vocal-race", "kind": "voice", "media_id": upload["id"]});
    let path = format!("/conversations/{conv}/messages");
    let send = || app.auth_post(&alice, &path).json(&body).send();
    let (a, b) = tokio::join!(send(), send());
    let (a, b) = (a.unwrap(), b.unwrap());
    let mut statuses = [a.status().as_u16(), b.status().as_u16()];
    statuses.sort();
    assert_eq!(statuses, [200, 201]);
    let (a, b): (Value, Value) = (a.json().await.unwrap(), b.json().await.unwrap());
    assert_eq!(a["id"], b["id"]);
    let n: i64 = sqlx::query_scalar("SELECT count(*) FROM messages WHERE kind = 'voice'").fetch_one(&app.db).await.unwrap();
    assert_eq!(n, 1);
}
