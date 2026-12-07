mod common;

use std::time::Duration;

use common::{assert_error, TestApp};
use serde_json::json;
use uuid::Uuid;

#[tokio::test]
async fn send_text_allocates_gapless_seq_and_emits_events() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "G", &[bob.user_id]).await;
    let c0 = app.cursor(&bob).await;

    let m1 = app.send_text(&alice, conv, "hello").await;
    assert_eq!(m1["seq"], 1);
    assert_eq!(m1["kind"], "text");
    assert_eq!(m1["body"], "hello");
    let m2 = app.send_text(&bob, conv, "hi").await;
    assert_eq!(m2["seq"], 2);

    let events = app.events_since(&bob, c0).await;
    let news: Vec<_> = events.iter().filter(|e| e["type"] == "message.new").collect();
    assert_eq!(news.len(), 2);
    assert_eq!(news[0]["payload"]["message"]["id"], m1["id"]);
    // author's own read position follows their message
    let reads: Vec<_> = events.iter().filter(|e| e["type"] == "read.updated").collect();
    assert!(reads.iter().any(|e| e["payload"]["user_id"] == alice.user_id.to_string() && e["payload"]["seq"] == 1));
    let pos: i64 = sqlx::query_scalar("SELECT last_read_seq FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conv).bind(bob.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(pos, 2);
}

#[tokio::test]
async fn concurrent_writers_never_make_sync_skip_an_event() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "G", &[bob.user_id]).await;
    let start = app.cursor(&bob).await;

    // Reader: incremental syncs in a tight loop while the writers run.
    let reader = {
        let (base, token) = (app.base.clone(), bob.token.clone());
        tokio::spawn(async move {
            let http = reqwest::Client::new();
            let mut cursor = start;
            let mut seen = std::collections::HashSet::new();
            for _ in 0..300 {
                let body: serde_json::Value = http.get(format!("{base}/sync?since={cursor}")).bearer_auth(&token)
                    .send().await.unwrap().json().await.unwrap();
                for e in body["events"].as_array().unwrap() {
                    assert!(seen.insert(e["id"].as_i64().unwrap()), "event delivered twice");
                }
                cursor = body["cursor"].as_i64().unwrap();
                tokio::time::sleep(Duration::from_millis(2)).await;
            }
            (cursor, seen)
        })
    };

    let mut writers = tokio::task::JoinSet::new();
    for i in 0..60 {
        let base = app.base.clone();
        let token = if i % 2 == 0 { alice.token.clone() } else { bob.token.clone() };
        writers.spawn(async move {
            let resp = reqwest::Client::new()
                .post(format!("{base}/conversations/{conv}/messages"))
                .bearer_auth(token)
                .json(&json!({ "client_id": format!("c-{i}"), "kind": "text", "body": format!("m{i}") }))
                .send().await.unwrap();
            assert_eq!(resp.status(), 201);
        });
    }
    while let Some(r) = writers.join_next().await {
        r.unwrap();
    }

    let (cursor, mut seen) = reader.await.unwrap();
    for e in app.events_since(&bob, cursor).await {
        assert!(seen.insert(e["id"].as_i64().unwrap()), "event delivered twice");
    }
    let all: Vec<i64> = sqlx::query_scalar("SELECT id FROM events WHERE id > $1 AND conversation_id = $2 ORDER BY id")
        .bind(start).bind(conv).fetch_all(&app.db).await.unwrap();
    let mut seen: Vec<i64> = seen.into_iter().collect();
    seen.sort();
    assert_eq!(seen, all, "incremental syncs must deliver every event exactly once");

    let seqs: Vec<i64> = sqlx::query_scalar("SELECT seq FROM messages WHERE conversation_id = $1 ORDER BY seq")
        .bind(conv).fetch_all(&app.db).await.unwrap();
    assert_eq!(seqs, (1..=60).collect::<Vec<i64>>(), "seq must be gapless under concurrency");
}

#[tokio::test]
async fn resend_with_same_client_id_is_idempotent() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let c0 = app.cursor(&bob).await;
    let body = json!({ "client_id": "c-1", "kind": "text", "body": "once" });
    let r1 = app.auth_post(&alice, &format!("/conversations/{conv}/messages")).json(&body).send().await.unwrap();
    assert_eq!(r1.status(), 201);
    let m1: serde_json::Value = r1.json().await.unwrap();
    let r2 = app.auth_post(&alice, &format!("/conversations/{conv}/messages")).json(&body).send().await.unwrap();
    assert_eq!(r2.status(), 200);
    let m2: serde_json::Value = r2.json().await.unwrap();
    assert_eq!(m1["id"], m2["id"]);
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM messages").fetch_one(&app.db).await.unwrap();
    assert_eq!(count, 1);
    let news = app.events_since(&bob, c0).await.into_iter().filter(|e| e["type"] == "message.new").count();
    assert_eq!(news, 1);
}

#[tokio::test]
async fn send_rejects_non_members_and_invalid_bodies() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "G", &[bob.user_id]).await;
    let c0 = app.cursor(&alice).await;

    let resp = app.auth_post(&carol, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": "x", "kind": "text", "body": "hi" })).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;

    for body in [json!(""), json!("   \n"), json!("x".repeat(4001)), serde_json::Value::Null] {
        let resp = app.auth_post(&alice, &format!("/conversations/{conv}/messages"))
            .json(&json!({ "client_id": Uuid::new_v4(), "kind": "text", "body": body })).send().await.unwrap();
        assert_error(resp, 400, "bad_request").await;
    }
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": "", "kind": "text", "body": "hi" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": "k", "kind": "video", "body": "hi" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;

    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM messages").fetch_one(&app.db).await.unwrap();
    assert_eq!(count, 0);
    assert!(app.events_since(&alice, c0).await.is_empty());
}

#[tokio::test]
async fn reply_to_must_be_in_same_conversation() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let c1 = app.create_group(&alice, "G1", &[bob.user_id]).await;
    let c2 = app.create_group(&alice, "G2", &[bob.user_id]).await;
    let m = app.send_text(&alice, c1, "root").await;
    let resp = app.auth_post(&bob, &format!("/conversations/{c2}/messages"))
        .json(&json!({ "client_id": "r", "kind": "text", "body": "reply", "reply_to_id": m["id"] })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_post(&bob, &format!("/conversations/{c1}/messages"))
        .json(&json!({ "client_id": "r", "kind": "text", "body": "reply", "reply_to_id": m["id"] })).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let reply: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(reply["reply_to_id"], m["id"]);
}

#[tokio::test]
async fn image_message_requires_own_media() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = Uuid::new_v4();
    sqlx::query("INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path) VALUES ($1, $2, 'image/jpeg', 10, 1, 1, 'p', 't')")
        .bind(media).bind(bob.user_id).execute(&app.db).await.unwrap();
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": "i", "kind": "image", "media_id": media })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_post(&bob, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": "i", "kind": "image", "media_id": media, "body": "look" })).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let m: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(m["kind"], "image");
    assert_eq!(m["media_id"], media.to_string());
}

#[tokio::test]
async fn edit_and_delete_are_author_only_and_emit_message_updated() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let m = app.send_text(&alice, conv, "typo").await;
    let id = m["id"].as_str().unwrap();

    let resp = app.auth_patch(&bob, &format!("/messages/{id}")).json(&json!({ "body": "hack" })).send().await.unwrap();
    assert_error(resp, 403, "not_author").await;

    let c0 = app.cursor(&bob).await;
    let resp = app.auth_patch(&alice, &format!("/messages/{id}")).json(&json!({ "body": "fixed" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let edited: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(edited["body"], "fixed");
    assert!(edited["edited_at"].is_string());
    let events = app.events_since(&bob, c0).await;
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["type"], "message.updated");
    assert_eq!(events[0]["payload"]["message"]["body"], "fixed");

    let resp = app.auth_delete(&bob, &format!("/messages/{id}")).send().await.unwrap();
    assert_error(resp, 403, "not_author").await;
    let resp = app.auth_delete(&alice, &format!("/messages/{id}")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let deleted: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(deleted["body"], "");
    assert!(deleted["deleted_at"].is_string());
    // cannot edit a deleted message
    let resp = app.auth_patch(&alice, &format!("/messages/{id}")).json(&json!({ "body": "again" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    // unknown message
    let resp = app.auth_patch(&alice, &format!("/messages/{}", Uuid::new_v4())).json(&json!({ "body": "x" })).send().await.unwrap();
    assert_error(resp, 404, "not_found").await;
}

#[tokio::test]
async fn read_position_never_regresses_and_clamps_to_last_seq() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    for i in 0..3 { app.send_text(&alice, conv, &format!("m{i}")).await; }

    let read = |seq: i64| app.auth_put(&bob, &format!("/conversations/{conv}/read")).json(&json!({ "seq": seq }));
    let c0 = app.cursor(&alice).await;
    let resp = read(2).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["seq"], 2);
    let resp = read(1).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["seq"], 2, "must not regress");
    let resp = read(99).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["seq"], 3, "clamped to last_seq");
    let events = app.events_since(&alice, c0).await;
    let reads: Vec<_> = events.iter().filter(|e| e["type"] == "read.updated" && e["payload"]["user_id"] == bob.user_id.to_string()).collect();
    assert_eq!(reads.len(), 2, "one event per actual change: 0->2 and 2->3");
    let resp = app.auth_put(&bob, &format!("/conversations/{conv}/read")).json(&json!({ "seq": -1 })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn marking_unread_keeps_the_read_position_and_the_next_read_clears_it() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    for i in 0..2 { app.send_text(&alice, conv, &format!("m{i}")).await; }
    let read = |seq: i64| app.auth_put(&bob, &format!("/conversations/{conv}/read")).json(&json!({ "seq": seq }));
    read(2).send().await.unwrap();
    let member_updates = |events: &[serde_json::Value]| -> Vec<serde_json::Value> {
        events.iter().filter(|e| e["type"] == "member.updated").map(|e| e["payload"]["member"].clone()).collect()
    };

    // Marked: one member.updated, the read position (seen by Alice as « lu ») stays at 2.
    let c0 = app.cursor(&bob).await;
    let resp = app.auth_put(&bob, &format!("/conversations/{conv}/unread")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let resp = app.auth_put(&bob, &format!("/conversations/{conv}/unread")).send().await.unwrap();
    assert_eq!(resp.status(), 204, "idempotent");
    let events = app.events_since(&bob, c0).await;
    let updates = member_updates(&events);
    assert_eq!(updates.len(), 1, "an event only when the mark changes");
    assert_eq!(updates[0]["user_id"], bob.user_id.to_string());
    assert_eq!(updates[0]["marked_unread"], true);
    assert_eq!(updates[0]["last_read_seq"], 2);
    assert!(events.iter().all(|e| e["type"] != "read.updated"));

    // A read with nothing new clears it: member.updated, no read.updated.
    let c1 = app.cursor(&bob).await;
    let body: serde_json::Value = read(2).send().await.unwrap().json().await.unwrap();
    assert_eq!(body["seq"], 2);
    let events = app.events_since(&bob, c1).await;
    assert_eq!(events.len(), 1);
    assert_eq!(events[0]["type"], "member.updated");
    assert_eq!(events[0]["payload"]["member"]["marked_unread"], false);
    let c2 = app.cursor(&bob).await;
    read(2).send().await.unwrap();
    assert!(app.events_since(&bob, c2).await.is_empty(), "nothing left to clear");

    // A read that moves the position clears it too, after read.updated.
    app.auth_put(&bob, &format!("/conversations/{conv}/unread")).send().await.unwrap();
    app.send_text(&alice, conv, "m2").await;
    let c3 = app.cursor(&bob).await;
    read(3).send().await.unwrap();
    let events = app.events_since(&bob, c3).await;
    let types: Vec<_> = events.iter().map(|e| e["type"].as_str().unwrap()).collect();
    assert_eq!(types, ["read.updated", "member.updated"]);
    assert_eq!(events[1]["payload"]["member"]["marked_unread"], false);
    assert_eq!(events[1]["payload"]["member"]["last_read_seq"], 3);

    let resp = app.auth_put(&carol, &format!("/conversations/{conv}/unread")).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;
}

#[tokio::test]
async fn reactions_set_and_unset_once() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let m = app.send_text(&alice, conv, "react to me").await;
    let id = m["id"].as_str().unwrap();
    let c0 = app.cursor(&alice).await;

    let resp = app.auth_put(&carol, &format!("/messages/{id}/reactions/👍")).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;

    let resp = app.auth_put(&bob, &format!("/messages/{id}/reactions/👍")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let resp = app.auth_put(&bob, &format!("/messages/{id}/reactions/👍")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let resp = app.auth_delete(&bob, &format!("/messages/{id}/reactions/👍")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let resp = app.auth_delete(&bob, &format!("/messages/{id}/reactions/👍")).send().await.unwrap();
    assert_eq!(resp.status(), 204);

    let events = app.events_since(&alice, c0).await;
    let types: Vec<&str> = events.iter().map(|e| e["type"].as_str().unwrap()).collect();
    assert_eq!(types, vec!["reaction.set", "reaction.unset"]);
    assert_eq!(events[0]["payload"]["emoji"], "👍");
    assert_eq!(events[0]["payload"]["message_id"], id);

    let resp = app.auth_put(&bob, &format!("/messages/{id}/reactions/{}", "x".repeat(20))).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn racing_identical_sends_create_once() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let c0 = app.cursor(&bob).await;
    let body = json!({ "client_id": "race", "kind": "text", "body": "once" });
    let path = format!("/conversations/{conv}/messages");
    let (r1, r2) = tokio::join!(
        app.auth_post(&alice, &path).json(&body).send(),
        app.auth_post(&alice, &path).json(&body).send(),
    );
    let mut statuses = vec![r1.unwrap().status().as_u16(), r2.unwrap().status().as_u16()];
    statuses.sort();
    assert_eq!(statuses, vec![200, 201]);
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM messages").fetch_one(&app.db).await.unwrap();
    assert_eq!(count, 1);
    let news = app.events_since(&bob, c0).await.into_iter().filter(|e| e["type"] == "message.new").count();
    assert_eq!(news, 1);
}

#[tokio::test]
async fn reactions_accept_long_emoji_sequences() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let m = app.send_text(&alice, conv, "bisous").await;
    let id = m["id"].as_str().unwrap();
    let kiss = "\u{1F469}\u{1F3FB}\u{200D}\u{2764}\u{FE0F}\u{200D}\u{1F48B}\u{200D}\u{1F468}\u{1F3FC}";
    let c0 = app.cursor(&alice).await;

    let resp = app.auth_put(&bob, &format!("/messages/{id}/reactions/{kiss}")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let events = app.events_since(&alice, c0).await;
    assert_eq!(events[0]["type"], "reaction.set");
    assert_eq!(events[0]["payload"]["emoji"], kiss);
}
