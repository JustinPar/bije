//! `/traduire` and `/reecrire` (docs/superpowers/specs/2026-11-04-translate-command-design.md).

mod common;

use std::time::Duration;

use bijsender::ai::{personas::PERSONAS, AiError};
use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use uuid::Uuid;

struct World {
    app: TestApp,
    rob: Session,
    ana: Session,
    group: Uuid,
}

async fn world() -> World {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let ana = app.register("Ana").await;
    let group = app.create_group(&rob, "Amigos", &[ana.user_id]).await;
    World { app, rob, ana, group }
}

/// The model's answer: the detected language and the translation.
fn model(source: &str, text: &str) -> Result<String, AiError> {
    Ok(json!({ "source": source, "text": text }).to_string())
}

async fn send(w: &World, s: &Session, client_id: &str, body: &str, extra: Value) -> reqwest::Response {
    let mut req = json!({ "client_id": client_id, "kind": "text", "body": body });
    req.as_object_mut().unwrap().extend(extra.as_object().unwrap().clone());
    w.app.auth_post(s, &format!("/conversations/{}/messages", w.group)).json(&req).send().await.unwrap()
}

async fn count(w: &World) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM messages WHERE conversation_id = $1 AND kind = 'text'")
        .bind(w.group)
        .fetch_one(&w.app.db)
        .await
        .unwrap()
}

#[tokio::test]
async fn own_message_is_translated_and_marked() {
    let w = world().await;
    w.app.ai.set_response(model("fr", "See you Saturday?"));
    let resp = send(&w, &w.rob, "c1", "/traduire anglais On se voit samedi ?", json!({})).await;
    assert_eq!(resp.status(), 201);
    let m: Value = resp.json().await.unwrap();
    assert_eq!(m["body"], "See you Saturday?");
    assert_eq!(m["client_id"], "c1");
    assert_eq!(
        m["translation"],
        json!({ "kind": "own", "from": "fr", "to": "en", "label": "🌐 Traduit du français", "original": "On se voit samedi ?" })
    );
    let calls = w.app.ai.calls();
    assert_eq!(calls.len(), 1);
    assert!(calls[0].system.contains("into english"), "{}", calls[0].system);
    assert!(calls[0].system.contains("native script"), "{}", calls[0].system);
    assert_eq!(calls[0].messages[0].content, "On se voit samedi ?");
    let kind: String = sqlx::query_scalar("SELECT kind FROM ai_requests").fetch_one(&w.app.db).await.unwrap();
    assert_eq!(kind, "translate");

    // A retry gets the same message, without asking the AI again.
    let again = send(&w, &w.rob, "c1", "/traduire anglais On se voit samedi ?", json!({})).await;
    assert_eq!(again.status(), 200);
    assert_eq!(again.json::<Value>().await.unwrap()["id"], m["id"]);
    assert_eq!(w.app.ai.calls().len(), 1);

    // Editing drops the mark and the original.
    let edited: Value = w.app.auth_patch(&w.rob, &format!("/messages/{}", m["id"].as_str().unwrap()))
        .json(&json!({ "body": "See you Sunday?" }))
        .send().await.unwrap().json().await.unwrap();
    assert_eq!(edited["translation"], Value::Null);
}

#[tokio::test]
async fn en_before_the_language_and_reply_kept() {
    let w = world().await;
    let parent = w.app.send_text(&w.ana, w.group, "Hola").await;
    w.app.ai.set_response(model("fr", "Hallo"));
    let m: Value = send(&w, &w.rob, "c1", "/translate en allemand Salut", json!({ "reply_to_id": parent["id"] })).await.json().await.unwrap();
    assert_eq!(m["body"], "Hallo");
    assert_eq!(m["reply_to_id"], parent["id"]);
    assert_eq!(m["translation"]["to"], "de");
    assert_eq!(m["translation"]["original"], "Salut");
}

#[tokio::test]
async fn rewrite_keeps_no_original() {
    let w = world().await;
    w.app.ai.set_response(model("fr", "¿Nos vemos el sábado?"));
    let resp = send(&w, &w.rob, "c1", "/reecrire espagnol On se voit samedi ?", json!({})).await;
    assert_eq!(resp.status(), 201);
    let m: Value = resp.json().await.unwrap();
    assert_eq!(m["body"], "¿Nos vemos el sábado?");
    assert_eq!(m["translation"], Value::Null);
    let found: i64 = sqlx::query_scalar("SELECT count(*) FROM messages WHERE body LIKE '%samedi%' OR translation::text LIKE '%samedi%'")
        .fetch_one(&w.app.db).await.unwrap();
    assert_eq!(found, 0);
}

#[tokio::test]
async fn already_in_that_language_goes_as_written() {
    let w = world().await;
    w.app.ai.set_response(model("en", "Hello"));
    let m: Value = send(&w, &w.rob, "c1", "/traduire anglais Hello", json!({})).await.json().await.unwrap();
    assert_eq!(m["body"], "Hello");
    assert_eq!(m["translation"], Value::Null);
}

#[tokio::test]
async fn reader_translates_the_quoted_message_for_everyone() {
    let w = world().await;
    let resp = w.app.auth_put(&w.ana, &format!("/conversations/{}/nickname", w.group)).json(&json!({ "nickname": "La Reina" })).send().await.unwrap();
    assert!(resp.status().is_success());
    let parent = w.app.send_text(&w.ana, w.group, "Nos vemos el sábado").await;
    w.app.ai.set_response(model("es", "On se voit samedi"));
    let resp = send(&w, &w.rob, "c1", "/traduire", json!({ "reply_to_id": parent["id"], "locale": "fr-FR" })).await;
    assert_eq!(resp.status(), 201);
    let m: Value = resp.json().await.unwrap();
    assert_eq!(m["author_id"], w.rob.user_id.to_string());
    assert_eq!(m["body"], "On se voit samedi");
    assert_eq!(m["reply_to_id"], parent["id"]);
    assert_eq!(m["translation"]["kind"], "quoted");
    assert_eq!(m["translation"]["from"], "es");
    assert_eq!(m["translation"]["to"], "fr");
    assert_eq!(m["translation"]["original"], Value::Null);
    assert_eq!(m["translation"]["label"], "🌐 Traduction du message de La Reina @Ana, de l'espagnol");
    assert_eq!(w.app.ai.calls()[0].messages[0].content, "Nos vemos el sábado");
}

#[tokio::test]
async fn reader_language_from_the_locale_or_the_command() {
    let w = world().await;
    let parent = w.app.send_text(&w.ana, w.group, "Nos vemos").await;
    w.app.ai.set_response(model("es", "See you"));
    send(&w, &w.rob, "c1", "/traduire", json!({ "reply_to_id": parent["id"], "locale": "en_GB" })).await;
    assert!(w.app.ai.calls()[0].system.contains("into english"));
    w.app.ai.set_response(model("es", "On se voit"));
    send(&w, &w.rob, "c2", "/traduire", json!({ "reply_to_id": parent["id"] })).await;
    assert!(w.app.ai.calls()[1].system.contains("into french"));
    w.app.ai.set_response(model("es", "Ci vediamo"));
    let m: Value = send(&w, &w.rob, "c3", "/traduire italien", json!({ "reply_to_id": parent["id"], "locale": "en" })).await.json().await.unwrap();
    assert_eq!(m["translation"]["to"], "it");
}

#[tokio::test]
async fn usage_errors_keep_nothing() {
    let w = world().await;
    let parent = w.app.send_text(&w.ana, w.group, "Hola").await;
    let before = count(&w).await;
    assert_error(send(&w, &w.rob, "a", "/traduire", json!({})).await, 400, "bad_request").await;
    assert_error(send(&w, &w.rob, "b", "/traduire anglais", json!({})).await, 400, "bad_request").await;
    assert_error(send(&w, &w.rob, "c", "/traduire klingon Salut", json!({})).await, 400, "bad_request").await;
    assert_error(send(&w, &w.rob, "d", "/traduire bonjour à tous", json!({ "reply_to_id": parent["id"] })).await, 400, "bad_request").await;
    assert_error(send(&w, &w.rob, "e", "/reecrire anglais", json!({ "reply_to_id": parent["id"] })).await, 400, "bad_request").await;
    assert_eq!(count(&w).await, before);
    assert!(w.app.ai.calls().is_empty());
    // Elsewhere than at the start, plain text.
    let m = w.app.send_text(&w.rob, w.group, "tu peux /traduire anglais ?").await;
    assert_eq!(m["body"], "tu peux /traduire anglais ?");
}

#[tokio::test]
async fn nothing_to_translate_or_already_in_that_language() {
    let w = world().await;
    let parent = w.app.send_text(&w.ana, w.group, "Bonjour").await;
    w.app.ai.set_response(model("fr", "Bonjour"));
    assert_error(send(&w, &w.rob, "a", "/traduire", json!({ "reply_to_id": parent["id"] })).await, 400, "bad_request").await;
    w.app.auth_delete(&w.ana, &format!("/messages/{}", parent["id"].as_str().unwrap())).send().await.unwrap();
    assert_error(send(&w, &w.rob, "b", "/traduire anglais", json!({ "reply_to_id": parent["id"] })).await, 400, "bad_request").await;
}

#[tokio::test]
async fn ai_failures_post_nothing() {
    let w = world().await;
    let before = count(&w).await;
    w.app.ai.set_response(Err(AiError::Unavailable));
    assert_error(send(&w, &w.rob, "a", "/traduire anglais Salut", json!({})).await, 503, "ai_unavailable").await;
    w.app.ai.set_response(Ok("pas du JSON".into()));
    assert_error(send(&w, &w.rob, "b", "/traduire anglais Salut", json!({})).await, 503, "ai_unavailable").await;
    w.app.ai.set_response(model("fr", "  "));
    assert_error(send(&w, &w.rob, "c", "/traduire anglais Salut", json!({})).await, 503, "ai_unavailable").await;
    w.app.ai.set_response(Err(AiError::Timeout));
    assert_error(send(&w, &w.rob, "d", "/traduire anglais Salut", json!({})).await, 504, "ai_timeout").await;
    assert_eq!(count(&w).await, before);
    // The same client_id works once the AI is back.
    w.app.ai.set_response(model("fr", "Hi"));
    assert_eq!(send(&w, &w.rob, "a", "/traduire anglais Salut", json!({})).await.status(), 201);
}

fn persona(handle: &str) -> Uuid {
    PERSONAS.iter().find(|p| p.handle == handle).unwrap().id
}

/// Polls up to 10 s (a busy CI runner can be slow) until `author` has posted in the group; returns the ids of their
/// messages, oldest first.
async fn wait_messages_by(w: &World, author: Uuid) -> Vec<Uuid> {
    for _ in 0..200 {
        let ids: Vec<Uuid> = sqlx::query_scalar("SELECT id FROM messages WHERE conversation_id = $1 AND author_id = $2 ORDER BY seq")
            .bind(w.group).bind(author).fetch_all(&w.app.db).await.unwrap();
        if !ids.is_empty() {
            return ids;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("{author} did not post within 10 s");
}

#[tokio::test]
async fn translating_a_quoted_persona_message_calls_no_persona() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let ana = app.register("Ana").await;
    let poet = persona("baudelAIre");
    let group = app.create_group(&rob, "Amigos", &[ana.user_id, persona("ia"), poet]).await;
    let w = World { app, rob, ana, group };
    w.app.send_text(&w.ana, w.group, "@baudelAIre un mot sur la pluie ?").await;
    let poem = wait_messages_by(&w, poet).await[0];
    let before = w.app.ai.calls().len();

    // A reply to the persona's message, and « @ia » in the translation: still another's words, nobody answers.
    w.app.ai.set_response(model("fr", "A word on the rain, @ia?"));
    let resp = send(&w, &w.rob, "c1", "/traduire anglais", json!({ "reply_to_id": poem })).await;
    assert_eq!(resp.status(), 201);
    let m: Value = resp.json().await.unwrap();
    assert_eq!(m["translation"]["kind"], "quoted");
    tokio::time::sleep(Duration::from_millis(400)).await;
    assert_eq!(w.app.ai.calls().len(), before + 1, "the translation only");
    let bots: i64 = sqlx::query_scalar("SELECT count(*) FROM messages m JOIN users u ON u.id = m.author_id WHERE m.conversation_id = $1 AND u.kind = 'bot'")
        .bind(w.group).fetch_one(&w.app.db).await.unwrap();
    assert_eq!(bots, 1, "the poem alone");
}

#[tokio::test]
async fn the_mark_reaches_everyone_through_sync() {
    let w = world().await;
    let since = w.app.cursor(&w.ana).await;
    w.app.ai.set_response(model("fr", "See you Saturday?"));
    let m: Value = send(&w, &w.rob, "c1", "/traduire anglais On se voit samedi ?", json!({})).await.json().await.unwrap();
    let id = m["id"].clone();
    for s in [&w.rob, &w.ana] {
        let snapshot = w.app.sync_from(s, 0).await;
        let found = snapshot.to_string();
        assert!(found.contains("🌐 Traduit du français"), "snapshot for {}: {found}", s.user_id);
    }
    let events = w.app.events_since(&w.ana, since).await;
    let new = events.iter().find(|e| e["type"] == "message.new" && e["payload"]["message"]["id"] == id)
        .or_else(|| events.iter().find(|e| e.to_string().contains(id.as_str().unwrap())))
        .expect("message.new");
    assert!(new.to_string().contains("🌐 Traduit du français"), "{new}");
}

async fn translate_privately(w: &World, s: &Session, id: &Value, body: Value) -> reqwest::Response {
    w.app.auth_post(s, &format!("/messages/{}/translation", id.as_str().unwrap())).json(&body).send().await.unwrap()
}

#[tokio::test]
async fn a_reader_translates_a_message_for_themselves() {
    let w = world().await;
    let m = w.app.send_text(&w.ana, w.group, "See you Saturday?").await;
    let before = count(&w).await;
    w.app.ai.set_response(model("en", "On se voit samedi ?"));
    let resp = translate_privately(&w, &w.rob, &m["id"], json!({ "locale": "fr-FR" })).await;
    assert_eq!(resp.status(), 200);
    let t: Value = resp.json().await.unwrap();
    assert_eq!(t, json!({ "message_id": m["id"], "to": "fr", "from": "en", "label": "🌐 Traduit de l'anglais", "text": "On se voit samedi ?" }));
    // Nothing posted, the message unchanged for everyone.
    assert_eq!(count(&w).await, before);
    let page: Value = w.app.auth_get(&w.ana, &format!("/conversations/{}/messages?before=1000", w.group)).send().await.unwrap().json().await.unwrap();
    assert!(page["messages"].as_array().unwrap().iter().all(|x| x["translation"].is_null()));
    // A second request (another member, same language) does not call the AI.
    let again: Value = translate_privately(&w, &w.ana, &m["id"], json!({ "lang": "français" })).await.json().await.unwrap();
    assert_eq!(again["text"], "On se voit samedi ?");
    assert_eq!(w.app.ai.calls().len(), 1);
    // Another language is another translation.
    w.app.ai.set_response(model("en", "Nos vemos el sábado?"));
    let es: Value = translate_privately(&w, &w.rob, &m["id"], json!({ "lang": "es" })).await.json().await.unwrap();
    assert_eq!((es["to"].as_str(), es["text"].as_str()), (Some("es"), Some("Nos vemos el sábado?")));
    // Edited: the kept translations are forgotten.
    w.app.auth_patch(&w.ana, &format!("/messages/{}", m["id"].as_str().unwrap())).json(&json!({ "body": "See you Sunday?" })).send().await.unwrap();
    w.app.ai.set_response(model("en", "On se voit dimanche ?"));
    let sunday: Value = translate_privately(&w, &w.rob, &m["id"], json!({ "lang": "fr" })).await.json().await.unwrap();
    assert_eq!(sunday["text"], "On se voit dimanche ?");
}

#[tokio::test]
async fn private_translation_errors() {
    let w = world().await;
    let m = w.app.send_text(&w.ana, w.group, "Bonjour").await;
    assert_error(translate_privately(&w, &w.rob, &m["id"], json!({ "lang": "klingon" })).await, 400, "bad_request").await;
    w.app.ai.set_response(model("fr", "Bonjour"));
    assert_error(translate_privately(&w, &w.rob, &m["id"], json!({})).await, 400, "bad_request").await;
    w.app.ai.set_response(Err(AiError::Unavailable));
    assert_error(translate_privately(&w, &w.rob, &m["id"], json!({ "lang": "en" })).await, 503, "ai_unavailable").await;
    let outsider = w.app.register("Eve").await;
    assert_error(translate_privately(&w, &outsider, &m["id"], json!({ "lang": "en" })).await, 403, "not_member").await;
    w.app.auth_delete(&w.ana, &format!("/messages/{}", m["id"].as_str().unwrap())).send().await.unwrap();
    assert_error(translate_privately(&w, &w.rob, &m["id"], json!({ "lang": "en" })).await, 400, "bad_request").await;
}

#[tokio::test]
async fn the_languages_offered() {
    let w = world().await;
    let list: Value = w.app.auth_get(&w.rob, "/translation/languages").send().await.unwrap().json().await.unwrap();
    assert_eq!(list[0], json!({ "code": "fr", "name": "français" }));
    assert_eq!(list[1], json!({ "code": "en", "name": "anglais" }));
    assert!(list.as_array().unwrap().len() >= 30);
    assert_eq!(w.app.get("/translation/languages").send().await.unwrap().status(), 401);
}

#[tokio::test]
async fn the_authors_language_is_the_models_hint() {
    let w = world().await;
    w.app.ai.set_response(model("fr", "عرقك"));
    send(&w, &w.rob, "c1", "/traduire arabe ta race", json!({ "locale": "fr-FR" })).await;
    let system = &w.app.ai.calls()[0].system;
    assert!(system.contains("The author usually writes in french"), "{system}");
    // Without a locale (an older app), no hint.
    send(&w, &w.rob, "c2", "/traduire arabe salut", json!({})).await;
    assert!(!w.app.ai.calls()[1].system.contains("usually writes"));
}
