//! Nickname and title per group (#261): `PUT /conversations/{id}/nickname`, its system lines, the push titles
//! and mentions. The pure rules (validation, mentions) replay `contract/cases/nicknames.json` in `src/nicknames.rs`.
mod common;

use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use uuid::Uuid;

async fn put(app: &TestApp, s: &Session, conv: Uuid, nickname: Value, title: Value) -> reqwest::Response {
    app.auth_put(s, &format!("/conversations/{conv}/nickname"))
        .json(&json!({ "nickname": nickname, "title": title }))
        .send().await.unwrap()
}

async fn system_lines(app: &TestApp, conv: Uuid) -> Vec<String> {
    sqlx::query_scalar("SELECT body FROM messages WHERE conversation_id = $1 AND kind = 'system' AND (body LIKE '%surnom' OR body LIKE '% ici') ORDER BY seq")
        .bind(conv).fetch_all(&app.db).await.unwrap()
}

/// The member row of `user` in `conv` from a `since=0` sync of `s`.
async fn member_in_snapshot(app: &TestApp, s: &Session, conv: Uuid, user: Uuid) -> Value {
    let body = app.sync_from(s, 0).await;
    body["snapshot"]["members"].as_array().or_else(|| body["members"].as_array()).unwrap()
        .iter()
        .find(|m| m["conversation_id"] == conv.to_string() && m["user_id"] == user.to_string())
        .cloned()
        .unwrap()
}

async fn set_token(app: &TestApp, s: &Session, token: &str) {
    let resp = app.auth_post(s, "/devices/push-token").json(&json!({ "apns_token": token })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
}

#[tokio::test]
async fn set_nickname_in_group() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let justin = app.register("Justin").await;
    let conv = app.create_group(&justin, "Famille", &[rob.user_id]).await;
    let cursor = app.cursor(&justin).await;

    let resp = put(&app, &rob, conv, json!("  Le Baron "), json!("Mec incroyable")).await;
    assert_eq!(resp.status(), 204);

    let member = member_in_snapshot(&app, &justin, conv, rob.user_id).await;
    assert_eq!(member["nickname"], "Le Baron");
    assert_eq!(member["title"], "Mec incroyable");
    let other = member_in_snapshot(&app, &justin, conv, justin.user_id).await;
    assert_eq!(other["nickname"], Value::Null);
    assert_eq!(other["title"], Value::Null);
    assert_eq!(system_lines(&app, conv).await, ["Rob s'appelle maintenant « Le Baron » ici"]);

    let events = app.events_since(&justin, cursor).await;
    let kinds: Vec<&str> = events.iter().map(|e| e["type"].as_str().unwrap()).collect();
    assert!(kinds.contains(&"member.updated"), "{kinds:?}");
    let line = events.iter().find(|e| e["type"] == "message.new").expect("message.new");
    assert_eq!(line["payload"]["message"]["kind"], "system");
    assert_eq!(line["payload"]["message"]["author_id"], rob.user_id.to_string());
}

#[tokio::test]
async fn title_only_posts_nothing() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let conv = app.create_group(&rob, "Famille", &[]).await;
    assert_eq!(put(&app, &rob, conv, Value::Null, json!("Papa d'Albert")).await.status(), 204);
    assert_eq!(member_in_snapshot(&app, &rob, conv, rob.user_id).await["title"], "Papa d'Albert");
    assert!(system_lines(&app, conv).await.is_empty());
    // A title change beside the same nickname posts nothing either.
    put(&app, &rob, conv, json!("Le Baron"), json!("Papa d'Albert")).await;
    put(&app, &rob, conv, json!("Le Baron"), json!("Mec incroyable")).await;
    assert_eq!(system_lines(&app, conv).await.len(), 1);
}

#[tokio::test]
async fn remove_posts_removed_line() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let conv = app.create_group(&rob, "Famille", &[]).await;
    put(&app, &rob, conv, json!("Le Baron"), json!("Mec incroyable")).await;
    assert_eq!(put(&app, &rob, conv, json!("  "), Value::Null).await.status(), 204);
    let member = member_in_snapshot(&app, &rob, conv, rob.user_id).await;
    assert_eq!(member["nickname"], Value::Null);
    assert_eq!(member["title"], Value::Null);
    assert_eq!(system_lines(&app, conv).await, ["Rob s'appelle maintenant « Le Baron » ici", "Rob a retiré son surnom"]);
    // The line is read for its author.
    let read: i64 = sqlx::query_scalar("SELECT last_read_seq FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conv).bind(rob.user_id).fetch_one(&app.db).await.unwrap();
    let last: i64 = sqlx::query_scalar("SELECT last_seq FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!(read, last);
}

#[tokio::test]
async fn same_values_no_event() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let conv = app.create_group(&rob, "Famille", &[]).await;
    put(&app, &rob, conv, json!("Le Baron"), json!("Mec")).await;
    let cursor = app.cursor(&rob).await;
    assert_eq!(put(&app, &rob, conv, json!(" Le Baron"), json!("Mec ")).await.status(), 204);
    assert_eq!(put(&app, &rob, conv, json!("Le Baron"), json!("Mec")).await.status(), 204);
    assert!(app.events_since(&rob, cursor).await.is_empty());
    assert_eq!(system_lines(&app, conv).await.len(), 1);
}

#[tokio::test]
async fn direct_is_bad_request() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let justin = app.register("Justin").await;
    let conv = app.create_direct(&rob, justin.user_id).await;
    assert_error(put(&app, &rob, conv, json!("Le Baron"), Value::Null).await, 400, "bad_request").await;
}

#[tokio::test]
async fn not_member_403() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let outsider = app.register("Carol").await;
    let conv = app.create_group(&rob, "Famille", &[]).await;
    assert_error(put(&app, &outsider, conv, json!("Le Baron"), Value::Null).await, 403, "not_member").await;
}

#[tokio::test]
async fn taken_by_other_member_400() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let justin = app.register("Justin").await;
    let conv = app.create_group(&rob, "Famille", &[justin.user_id]).await;
    assert_error(put(&app, &rob, conv, json!("JUSTIN"), Value::Null).await, 400, "bad_request").await;
    put(&app, &justin, conv, json!("Le Baron"), Value::Null).await;
    let resp = put(&app, &rob, conv, json!("le baron"), Value::Null).await;
    assert_eq!(resp.status(), 400);
    let body: Value = resp.json().await.unwrap();
    assert!(body.to_string().contains("nickname already taken"), "{body}");
    assert_error(put(&app, &rob, conv, json!("IA"), Value::Null).await, 400, "bad_request").await;
}

/// « Justin tu » would win `@Justin tu viens ?` (the longest name wins), and its notification would skip Justin.
#[tokio::test]
async fn nickname_starting_with_another_name_400() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let justin = app.register("Justin").await;
    let conv = app.create_group(&rob, "Famille", &[justin.user_id]).await;
    let resp = put(&app, &rob, conv, json!("Justin tu"), Value::Null).await;
    assert_eq!(resp.status(), 400);
    let body: Value = resp.json().await.unwrap();
    assert!(body.to_string().contains("nickname already taken"), "{body}");
    put(&app, &justin, conv, json!("Le Baron"), Value::Null).await;
    assert_error(put(&app, &rob, conv, json!("le baron rouge"), Value::Null).await, 400, "bad_request").await;
    assert_eq!(put(&app, &rob, conv, json!("Justine"), Value::Null).await.status(), 204);
}

#[tokio::test]
async fn leaving_drops_the_nickname() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let justin = app.register("Justin").await;
    let conv = app.create_group(&justin, "Famille", &[rob.user_id]).await;
    put(&app, &rob, conv, json!("Le Baron"), json!("Mec")).await;
    let resp = app.auth_delete(&rob, &format!("/conversations/{conv}/members/{}", rob.user_id)).send().await.unwrap();
    assert!(resp.status().is_success(), "leave: {}", resp.status());
    let resp = app.auth_post(&justin, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": rob.user_id })).send().await.unwrap();
    assert!(resp.status().is_success(), "add back: {}", resp.status());
    let member = member_in_snapshot(&app, &justin, conv, rob.user_id).await;
    assert_eq!(member["nickname"], Value::Null);
    assert_eq!(member["title"], Value::Null);
}

#[tokio::test]
async fn mention_by_nickname_notifies() {
    let app = TestApp::spawn().await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    set_token(&app, &rob, "tok-rob").await;
    let conv = app.create_group(&justin, "Famille", &[rob.user_id]).await;
    put(&app, &rob, conv, json!("Le Baron"), Value::Null).await;
    app.auth_put(&rob, &format!("/conversations/{conv}/mute"))
        .json(&json!({ "muted_until": "2099-01-01T00:00:00Z" })).send().await.unwrap();

    app.send_text(&justin, conv, "@le baron tu viens ?").await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].device_token, "tok-rob", "muted but mentioned by nickname");
    assert_eq!(sent[0].alert.as_ref().unwrap().title, "Justin te mentionne dans Famille");
}

#[tokio::test]
async fn group_push_title_uses_nickname() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let justin = app.register("Justin").await;
    set_token(&app, &justin, "tok-justin").await;
    let conv = app.create_group(&justin, "Famille", &[rob.user_id]).await;
    put(&app, &rob, conv, json!("Le Baron"), json!("Mec incroyable")).await;
    app.send_text(&rob, conv, "Salut").await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].alert.as_ref().unwrap().title, "Le Baron @Rob dans Famille");

    app.push.clear();
    app.send_text(&rob, conv, "@Justin tu viens ?").await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].alert.as_ref().unwrap().title, "Le Baron @Rob te mentionne dans Famille");
}

#[tokio::test]
async fn agents_read_the_author_nickname() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let justin = app.register("Justin").await;
    let conv = app.create_group(&justin, "Famille", &[rob.user_id]).await;
    put(&app, &rob, conv, json!("Le Baron"), Value::Null).await;
    app.send_text(&rob, conv, "Salut").await;
    app.send_text(&justin, conv, "Coucou").await;
    let token = app.agent_token(&justin, false).await;
    let out = app.tool_ok(&token, "read_messages", json!({ "conversation_id": conv })).await;
    let text = out.to_string();
    let messages = out["messages"].as_array().unwrap_or_else(|| panic!("{text}"));
    let from_rob = messages.iter().find(|m| m["text"] == "Salut").unwrap();
    assert_eq!(from_rob["author"], "Rob");
    assert_eq!(from_rob["author_nickname"], "Le Baron");
    let from_justin = messages.iter().find(|m| m["text"] == "Coucou").unwrap();
    assert!(from_justin.get("author_nickname").is_none());
}

#[tokio::test]
async fn the_ai_reads_the_nickname_and_the_real_name() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let bot: Uuid = common::BOT_ID.parse().unwrap();
    let conv = app.create_group(&rob, "Famille", &[bot]).await;
    put(&app, &rob, conv, json!("Le Baron"), Value::Null).await;
    app.send_text(&rob, conv, "@ia salut").await;
    app.wait_bot_messages(conv, 1).await;
    let call = &app.ai.calls()[0];
    let all: String = call.messages.iter().map(|m| m.content.as_str()).collect::<Vec<_>>().join("\n");
    assert!(all.contains("Le Baron (@Rob)"), "{all}");
}
