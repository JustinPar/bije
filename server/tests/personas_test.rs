mod common;

use std::time::Duration;

use bijsender::ai::{
    context::PERSONA_FINAL_RULES,
    mention::{MAX_REPLIES_PER_GROUP, REPLY_BUSY},
    personas::{self, PERSONAS},
    AiError,
};
use common::{assert_error, create_fresh_database, TestApp};
use serde_json::json;
use sqlx::postgres::PgPoolOptions;
use uuid::Uuid;

fn id(handle: &str) -> Uuid {
    PERSONAS.iter().find(|p| p.handle == handle).unwrap().id
}

/// Polls up to 10 s (a busy CI runner can be slow) until `author` has posted `n` messages in `conv`; returns their
/// bodies, oldest first.
async fn wait_messages_by(app: &TestApp, conv: Uuid, author: Uuid, n: usize) -> Vec<String> {
    for _ in 0..200 {
        let rows: Vec<(String,)> = sqlx::query_as("SELECT body FROM messages WHERE conversation_id = $1 AND author_id = $2 ORDER BY seq")
            .bind(conv).bind(author).fetch_all(&app.db).await.unwrap();
        if rows.len() >= n {
            return rows.into_iter().map(|(b,)| b).collect();
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("{author} did not post {n} message(s) within 10 s");
}

async fn bot_message_count(app: &TestApp, conv: Uuid) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM messages m JOIN users u ON u.id = m.author_id WHERE m.conversation_id = $1 AND u.kind = 'bot'")
        .bind(conv).fetch_one(&app.db).await.unwrap()
}

#[tokio::test]
async fn persona_accounts_exist_as_bots() {
    let app = TestApp::spawn().await;
    let rows: Vec<(Uuid, String, String)> = sqlx::query_as("SELECT id, display_name, kind FROM users WHERE kind = 'bot' ORDER BY id")
        .fetch_all(&app.db).await.unwrap();
    let mut expected: Vec<(Uuid, String, String)> = PERSONAS.iter().map(|p| (p.id, p.handle.to_string(), "bot".to_string())).collect();
    expected.sort();
    assert_eq!(rows, expected);
    // A second start creates nothing and emits nothing.
    let events_before: i64 = sqlx::query_scalar("SELECT count(*) FROM events").fetch_one(&app.db).await.unwrap();
    personas::ensure_accounts(&app.db).await.unwrap();
    let events_after: i64 = sqlx::query_scalar("SELECT count(*) FROM events").fetch_one(&app.db).await.unwrap();
    assert_eq!(events_before, events_after);
}

#[tokio::test]
async fn a_name_held_by_a_human_skips_that_persona_without_failing() {
    let (name, url) = create_fresh_database().await;
    let _drop = common::DropDatabase(name);
    let pool = PgPoolOptions::new().max_connections(2).connect(&url).await.unwrap();
    bijsender::db::migrate(&pool).await.unwrap();
    // A human named before the personas existed (validation now refuses the name).
    sqlx::query("INSERT INTO users (id, display_name, kind) VALUES ($1, 'RatafarAi', 'human')").bind(Uuid::new_v4()).execute(&pool).await.unwrap();

    personas::ensure_accounts(&pool).await.unwrap();
    let rasta: i64 = sqlx::query_scalar("SELECT count(*) FROM users WHERE id = $1").bind(id("ratafarAI")).fetch_one(&pool).await.unwrap();
    assert_eq!(rasta, 0);
    let bots: i64 = sqlx::query_scalar("SELECT count(*) FROM users WHERE kind = 'bot'").fetch_one(&pool).await.unwrap();
    assert_eq!(bots, PERSONAS.len() as i64 - 1);
    let announced: Vec<(serde_json::Value,)> = sqlx::query_as("SELECT payload FROM events WHERE type = 'user.updated' ORDER BY id")
        .fetch_all(&pool).await.unwrap();
    assert_eq!(announced.len(), PERSONAS.len() - 2, "every created persona but ia (first migration) is announced");
    assert_eq!(announced[0].0["user"]["display_name"], "venAIr", "first in PERSONAS after ia");
    assert_eq!(announced[0].0["user"]["kind"], "bot");

    // Once the human renames, the next start creates it.
    sqlx::query("UPDATE users SET display_name = 'Ada' WHERE display_name = 'RatafarAi'").execute(&pool).await.unwrap();
    personas::ensure_accounts(&pool).await.unwrap();
    let rasta: i64 = sqlx::query_scalar("SELECT count(*) FROM users WHERE id = $1").bind(id("ratafarAI")).fetch_one(&pool).await.unwrap();
    assert_eq!(rasta, 1);
}

#[tokio::test]
async fn a_renamed_persona_keeps_its_account_and_is_announced() {
    let app = TestApp::spawn().await;
    // As if the server started with the previous roster: id 07 was iavener.
    sqlx::query("UPDATE users SET display_name = 'iavener' WHERE id = $1").bind(id("venAIr")).execute(&app.db).await.unwrap();
    let before: i64 = sqlx::query_scalar("SELECT max(id) FROM events").fetch_one(&app.db).await.unwrap();
    personas::ensure_accounts(&app.db).await.unwrap();
    let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1").bind(id("venAIr")).fetch_one(&app.db).await.unwrap();
    assert_eq!(name, "venAIr");
    let announced: Vec<(serde_json::Value,)> = sqlx::query_as("SELECT payload FROM events WHERE id > $1 AND type = 'user.updated'")
        .bind(before).fetch_all(&app.db).await.unwrap();
    assert_eq!(announced.len(), 1);
    assert_eq!(announced[0].0["user"]["display_name"], "venAIr");
}

#[tokio::test]
async fn a_rename_onto_a_human_name_keeps_the_old_name_until_it_is_free() {
    let app = TestApp::spawn().await;
    sqlx::query("UPDATE users SET display_name = 'iavener' WHERE id = $1").bind(id("venAIr")).execute(&app.db).await.unwrap();
    let human = Uuid::new_v4();
    sqlx::query("INSERT INTO users (id, display_name, kind) VALUES ($1, 'venAIr', 'human')").bind(human).execute(&app.db).await.unwrap();
    let name = || sqlx::query_scalar::<_, String>("SELECT display_name FROM users WHERE id = $1").bind(id("venAIr")).fetch_one(&app.db);

    personas::ensure_accounts(&app.db).await.expect("startup never fails on a taken name");
    assert_eq!(name().await.unwrap(), "iavener");

    sqlx::query("UPDATE users SET display_name = 'Vincent' WHERE id = $1").bind(human).execute(&app.db).await.unwrap();
    personas::ensure_accounts(&app.db).await.unwrap();
    assert_eq!(name().await.unwrap(), "venAIr", "renamed on a later start once the name is free");
}

#[tokio::test]
async fn a_retired_persona_leaves_its_groups_with_a_line_and_is_deleted() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    // As if the previous roster had created iavulgaire (id 02) and Alice had added it.
    let retired = uuid::uuid!("00000000-0000-4000-8000-000000000002");
    sqlx::query("INSERT INTO users (id, display_name, kind) VALUES ($1, 'iavulgaire', 'bot')").bind(retired).execute(&app.db).await.unwrap();
    let conv = app.create_group(&alice, "Apéro", &[retired]).await;
    app.send_text(&alice, conv, "salut").await;

    personas::ensure_accounts(&app.db).await.unwrap();
    let member: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM members WHERE conversation_id = $1 AND user_id = $2)")
        .bind(conv).bind(retired).fetch_one(&app.db).await.unwrap();
    assert!(!member);
    let line: (String, String, Uuid) = sqlx::query_as("SELECT kind, body, author_id FROM messages WHERE conversation_id = $1 ORDER BY seq DESC LIMIT 1")
        .bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!(line, ("system".into(), "iavulgaire a quitté la conversation".into(), retired));
    let deleted: bool = sqlx::query_scalar("SELECT deleted_at IS NOT NULL FROM users WHERE id = $1").bind(retired).fetch_one(&app.db).await.unwrap();
    assert!(deleted, "nobody can add it again");

    let lines: i64 = sqlx::query_scalar("SELECT count(*) FROM messages WHERE kind = 'system' AND author_id = $1").bind(retired).fetch_one(&app.db).await.unwrap();
    personas::ensure_accounts(&app.db).await.unwrap();
    let again: i64 = sqlx::query_scalar("SELECT count(*) FROM messages WHERE kind = 'system' AND author_id = $1").bind(retired).fetch_one(&app.db).await.unwrap();
    assert_eq!(lines, again, "a later start does nothing more");
}

#[tokio::test]
async fn persona_names_are_reserved_for_humans() {
    let app = TestApp::spawn().await;
    let code = app.create_invite(1).await;
    let resp = app.post("/auth/register")
        .json(&json!({ "invite_code": code, "display_name": "VENAIR", "password": "correct horse", "device_name": "test" }))
        .send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let alice = app.register("Alice").await;
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "display_name": "ratafarai" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn a_persona_only_joins_groups() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let resp = app.auth_post(&alice, "/conversations").json(&json!({ "kind": "direct", "member_ids": [id("guardiolAI")] })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn a_persona_answers_under_its_own_name_with_its_character() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Apéro", &[bob.user_id, id("venAIr")]).await;
    let mut ws_bob = app.ws(&bob).await;

    let trigger = app.send_text(&alice, conv, "@venAIr on se voit à quelle heure ?").await;
    let typing = ws_bob.expect_type("typing", 2000).await;
    assert_eq!(typing["user_id"], id("venAIr").to_string());
    assert_eq!(wait_messages_by(&app, conv, id("venAIr"), 1).await, ["Réponse de test"]);

    let calls = app.ai.calls();
    assert_eq!(calls.len(), 1);
    assert!(calls[0].system.starts_with("Tu es « venAIr »"));
    assert!(calls[0].system.contains("méga vénère"));
    assert!(calls[0].system.ends_with(PERSONA_FINAL_RULES));

    let (user_id, bot_user_id, to_seq): (Uuid, Option<Uuid>, i64) = sqlx::query_as("SELECT user_id, bot_user_id, to_seq FROM ai_requests")
        .fetch_one(&app.db).await.unwrap();
    assert_eq!(user_id, alice.user_id, "the person who mentioned, not the persona");
    assert_eq!(bot_user_id, Some(id("venAIr")));
    assert_eq!(to_seq, trigger["seq"].as_i64().unwrap());
}

#[tokio::test]
async fn a_persona_mention_never_wakes_ia_and_absent_personas_stay_silent() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "G", &[id("ia")]).await;
    app.send_text(&alice, conv, "@venAIr tu es là ?").await;
    app.send_text(&alice, conv, "@ratafarAI, djaaa tu réponds").await;
    tokio::time::sleep(Duration::from_millis(400)).await;
    assert!(app.ai.calls().is_empty());
    assert_eq!(bot_message_count(&app, conv).await, 0);
}

#[tokio::test]
async fn several_personas_answer_one_after_the_other_capped_at_three() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let members = [bob.user_id, id("ia"), id("ratafarAI"), id("baudelAIre"), id("guardiolAI")];
    let conv = app.create_group(&alice, "G", &members).await;
    let mut ws_bob = app.ws(&bob).await;
    app.ai.set_delay(Duration::from_millis(100));

    app.send_text(&alice, conv, "@ratafarAI @venAIr @ia @baudelAIre @guardiolAI votre avis ?").await;
    let mut typing = Vec::new();
    for _ in 0..3 {
        typing.push(ws_bob.expect_type("typing", 3000).await["user_id"].as_str().unwrap().to_string());
    }
    let order: Vec<String> = ["ratafarAI", "ia", "baudelAIre"].iter().map(|h| id(h).to_string()).collect();
    assert_eq!(typing, order, "in mention order; venAIr is not a member, guardiolAI is past the cap");

    for handle in ["ratafarAI", "ia", "baudelAIre"] {
        wait_messages_by(&app, conv, id(handle), 1).await;
    }
    tokio::time::sleep(Duration::from_millis(300)).await;
    assert_eq!(bot_message_count(&app, conv).await, 3);
    let authors: Vec<(Uuid,)> = sqlx::query_as(
        "SELECT m.author_id FROM messages m JOIN users u ON u.id = m.author_id WHERE m.conversation_id = $1 AND u.kind = 'bot' ORDER BY m.seq",
    )
    .bind(conv).fetch_all(&app.db).await.unwrap();
    assert_eq!(authors.into_iter().map(|(a,)| a.to_string()).collect::<Vec<_>>(), order, "posted one after the other");

    let client_ids: Vec<(Option<String>,)> = sqlx::query_as(
        "SELECT m.client_id FROM messages m JOIN users u ON u.id = m.author_id WHERE m.conversation_id = $1 AND u.kind = 'bot'",
    )
    .bind(conv).fetch_all(&app.db).await.unwrap();
    let distinct: std::collections::HashSet<_> = client_ids.into_iter().map(|(c,)| c.unwrap()).collect();
    assert_eq!(distinct.len(), 3, "each reply has its own client_id: apps key rows by it");

    let calls = app.ai.calls();
    assert_eq!(calls.len(), 3);
    assert!(!calls[0].messages[0].content.contains("ratafarAI: Réponse de test"));
    assert!(calls[1].messages[0].content.contains("ratafarAI: Réponse de test"), "the next persona sees the reply before it");
    assert!(calls[0].messages[0].content.contains("Ce message s'adresse aussi à ia, baudelAIre"),
        "only the personas that answer: venAIr is not a member, guardiolAI is past the cap");
}

/// Sends `body` as `s`, in reply to `parent` (#161).
async fn send_reply(app: &TestApp, s: &common::Session, conv: Uuid, body: &str, parent: &str) -> serde_json::Value {
    let resp = app.auth_post(s, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": Uuid::new_v4(), "kind": "text", "body": body, "reply_to_id": parent }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 201);
    resp.json().await.unwrap()
}

#[tokio::test]
async fn replying_to_a_persona_calls_it_like_a_mention() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "G", &[bob.user_id, id("ia"), id("baudelAIre")]).await;
    app.send_text(&alice, conv, "@baudelAIre un mot sur la pluie ?").await;
    let poem = &wait_messages_by(&app, conv, id("baudelAIre"), 1).await[0];
    let poem_id: Uuid = sqlx::query_scalar("SELECT id FROM messages WHERE body = $1").bind(poem).fetch_one(&app.db).await.unwrap();

    // A reply without any mention: the persona replied to answers, quoting the reply.
    let reply = send_reply(&app, &bob, conv, "et sur le soleil ?", &poem_id.to_string()).await;
    let answers = wait_messages_by(&app, conv, id("baudelAIre"), 2).await;
    assert_eq!(answers.len(), 2);
    let reply_to: Option<Uuid> = sqlx::query_scalar("SELECT reply_to_id FROM messages WHERE author_id = $1 ORDER BY seq DESC LIMIT 1")
        .bind(id("baudelAIre")).fetch_one(&app.db).await.unwrap();
    assert_eq!(reply_to.unwrap().to_string(), reply["id"].as_str().unwrap());

    // Replied to and mentioned again: one answer, then @ia.
    send_reply(&app, &bob, conv, "@ia @baudelAIre départagez-vous", &poem_id.to_string()).await;
    wait_messages_by(&app, conv, id("ia"), 1).await;
    tokio::time::sleep(Duration::from_millis(200)).await;
    assert_eq!(wait_messages_by(&app, conv, id("baudelAIre"), 3).await.len(), 3, "the persona answers once");
    let calls = app.ai.calls();
    assert_eq!(calls.len(), 4);
    assert!(calls[2].system.contains("Ton personnage"), "the persona replied to goes first");
    assert!(!calls[3].system.contains("Ton personnage"), "then @ia, which has no character");
}

#[tokio::test]
async fn replying_to_a_human_or_an_absent_persona_calls_nobody() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "G", &[bob.user_id, id("ia")]).await;
    let human = app.send_text(&alice, conv, "salut").await;
    send_reply(&app, &bob, conv, "salut Alice", human["id"].as_str().unwrap()).await;

    app.send_text(&alice, conv, "@ia bonjour").await;
    let answer = &wait_messages_by(&app, conv, id("ia"), 1).await[0];
    let answer_id: Uuid = sqlx::query_scalar("SELECT id FROM messages WHERE body = $1").bind(answer).fetch_one(&app.db).await.unwrap();
    app.auth_delete(&alice, &format!("/conversations/{conv}/members/{}", id("ia"))).send().await.unwrap();
    send_reply(&app, &bob, conv, "merci", &answer_id.to_string()).await;
    tokio::time::sleep(Duration::from_millis(400)).await;
    assert_eq!(app.ai.calls().len(), 1, "only the mention");
}

#[tokio::test]
async fn a_persona_reply_never_triggers_another_persona() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "G", &[id("ia"), id("ratafarAI")]).await;
    let mut message: bijsender::dto::MessageDto = serde_json::from_value(app.send_text(&alice, conv, "salut").await).unwrap();
    message.author_id = id("ratafarAI");
    message.body = "@ia, ton avis donner tu dois".into();
    bijsender::ai::mention::maybe_spawn(&app.state, &message);
    tokio::time::sleep(Duration::from_millis(400)).await;
    assert!(app.ai.calls().is_empty());
}

#[tokio::test]
async fn a_group_gets_a_limited_number_of_ai_replies() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "G", &[id("ia")]).await;
    for i in 0..MAX_REPLIES_PER_GROUP {
        app.send_text(&alice, conv, &format!("@ia {i}")).await;
        wait_messages_by(&app, conv, id("ia"), i + 1).await;
    }
    app.send_text(&alice, conv, "@ia encore ?").await;
    tokio::time::sleep(Duration::from_millis(400)).await;
    assert_eq!(bot_message_count(&app, conv).await, MAX_REPLIES_PER_GROUP as i64);
}

#[tokio::test]
async fn a_busy_ai_gets_a_visible_answer() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "G", &[id("AIntiTang")]).await;
    app.ai.set_response(Err(AiError::Busy));
    app.send_text(&alice, conv, "@AIntiTang une blague ?").await;
    assert_eq!(wait_messages_by(&app, conv, id("AIntiTang"), 1).await, [REPLY_BUSY]);
    let (status, error): (String, Option<String>) = sqlx::query_as("SELECT status, error FROM ai_requests").fetch_one(&app.db).await.unwrap();
    assert_eq!((status.as_str(), error.as_deref()), ("failed", Some("ai provider busy")));
}
