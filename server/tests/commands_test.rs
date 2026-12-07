//! Slash commands (#267): `GET /commands`, `/qui` and `/rappel` run at send time.

mod common;

use bijsender::commands::remind;
use common::{assert_error, Session, TestApp, BOT_ID};
use serde_json::{json, Value};
use uuid::Uuid;


struct World {
    app: TestApp,
    rob: Session,
    justin: Session,
    group: Uuid,
}

/// Rob and Justin in a group with the AI.
async fn world() -> World {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let justin = app.register("Justin").await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    let group = app.create_group(&rob, "Coloc", &[justin.user_id, bot]).await;
    World { app, rob, justin, group }
}

async fn send(app: &TestApp, s: &Session, conv: Uuid, client_id: &str, body: &str) -> reqwest::Response {
    app.auth_post(s, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": client_id, "kind": "text", "body": body }))
        .send()
        .await
        .unwrap()
}

async fn sent(app: &TestApp, s: &Session, conv: Uuid, client_id: &str, body: &str) -> Value {
    let resp = send(app, s, conv, client_id, body).await;
    assert_eq!(resp.status(), 201, "send {body:?}");
    resp.json().await.unwrap()
}

/// (author_id, kind, body, reply_to_id) of every message, oldest first.
async fn rows(app: &TestApp, conv: Uuid) -> Vec<(Uuid, String, String, Option<Uuid>)> {
    sqlx::query_as("SELECT author_id, kind, body, reply_to_id FROM messages WHERE conversation_id = $1 ORDER BY seq")
        .bind(conv)
        .fetch_all(&app.db)
        .await
        .unwrap()
}

fn system() -> Uuid {
    "00000000-0000-4000-8000-000000000100".parse().unwrap()
}

#[tokio::test]
async fn list_commands() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let resp = app.auth_get(&rob, "/commands").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body, json!([
        { "name": "qui", "usage": "[question]", "description": "Tire quelqu'un au sort dans la conversation", "kind": "server", "aliases": [] },
        { "name": "rappel", "usage": "<quand> <texte>", "description": "Rappel pour la conversation", "kind": "server", "aliases": ["remind"] },
        { "name": "rappelperso", "usage": "<quand> <texte>", "description": "Rappel pour toi seul", "kind": "app", "aliases": [] },
        { "name": "rappelatous", "usage": "<quand> <texte>", "description": "Fait revenir ce message dans la conversation, ta demande visible de tous", "kind": "server", "aliases": [] },
        { "name": "traduire", "usage": "<langue> [texte]", "description": "Traduit ton message, ou le message cité", "kind": "server", "aliases": ["translate"] },
        { "name": "reecrire", "usage": "<langue> <texte>", "description": "Écrit ton message dans une autre langue, sans marque", "kind": "server", "aliases": ["réécrire", "rewrite"] },
        { "name": "sondage", "usage": "[question]", "description": "Crée un sondage", "kind": "app", "aliases": [] },
        { "name": "bijou", "usage": "[titre]", "description": "Crée un Bijou", "kind": "app", "aliases": [] },
    ]));
    assert_eq!(app.get("/commands").send().await.unwrap().status(), 401);
}

#[tokio::test]
async fn qui_with_question() {
    let w = world().await;
    let message = sent(&w.app, &w.rob, w.group, "c1", "/qui fait la vaisselle ?").await;
    assert_eq!(message["body"], "Qui fait la vaisselle ?");
    assert_eq!(message["client_id"], "c1");
    let id: Uuid = message["id"].as_str().unwrap().parse().unwrap();
    let rows = rows(&w.app, w.group).await;
    let last = rows.last().unwrap();
    assert_eq!((last.0, last.1.as_str(), last.3), (system(), "text", Some(id)));
    assert!(last.2 == "🎯 Rob" || last.2 == "🎯 Justin", "{}", last.2);
    // The author asked: the answer is read for them.
    let read: i64 = sqlx::query_scalar("SELECT last_read_seq FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(w.group).bind(w.rob.user_id).fetch_one(&w.app.db).await.unwrap();
    let last_seq: i64 = sqlx::query_scalar("SELECT last_seq FROM conversations WHERE id = $1").bind(w.group).fetch_one(&w.app.db).await.unwrap();
    assert_eq!(read, last_seq);
}

#[tokio::test]
async fn qui_alone() {
    let w = world().await;
    let before = rows(&w.app, w.group).await.len();
    let message = sent(&w.app, &w.rob, w.group, "c-alone", "/QUI").await;
    // The author's message, with the app's client_id: the send queue replaces its pending bubble with it.
    assert_eq!(message["author_id"], w.rob.user_id.to_string());
    assert_eq!(message["client_id"], "c-alone");
    assert_eq!(message["body"], "Qui ?");
    let id: Uuid = message["id"].as_str().unwrap().parse().unwrap();
    let all = rows(&w.app, w.group).await;
    assert_eq!(all.len(), before + 2);
    let answer = all.last().unwrap();
    assert_eq!((answer.0, answer.3), (system(), Some(id)));
    assert!(answer.2 == "🎯 Rob" || answer.2 == "🎯 Justin", "{}", answer.2);
    // The send queue's retry gets the same message back, with no second draw.
    let again = send(&w.app, &w.rob, w.group, "c-alone", "/qui").await;
    assert_eq!(again.status(), 200);
    let again: Value = again.json().await.unwrap();
    assert_eq!(again["id"], message["id"]);
    assert_eq!(rows(&w.app, w.group).await.len(), before + 2);
}

/// bije_app's answers in `conv`, oldest first.
async fn draws(app: &TestApp, conv: Uuid) -> Vec<String> {
    rows(app, conv).await.into_iter().filter(|r| r.0 == system()).map(|r| r.2).collect()
}

#[tokio::test]
async fn qui_never_picks_ai() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let justin = app.register("Justin").await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    // Justin's account is deleted: only Rob (and the AI) can be drawn.
    let group = app.create_group(&rob, "Seul", &[justin.user_id, bot]).await;
    sqlx::query("UPDATE users SET deleted_at = now() WHERE id = $1").bind(justin.user_id).execute(&app.db).await.unwrap();
    for i in 0..15 {
        sent(&app, &rob, group, &format!("q{i}"), "/qui").await;
    }
    assert_eq!(draws(&app, group).await, vec!["🎯 Rob".to_string(); 15]);
}

#[tokio::test]
async fn remind_schedules() {
    let w = world().await;
    let message = sent(&w.app, &w.rob, w.group, "r1", "/rappel 1 an Le PSG gagne la LDC").await;
    assert_eq!(message["body"], "Le PSG gagne la LDC");
    assert_eq!(message["client_id"], "r1");
    // No line in the conversation: the date rides on the message.
    assert_eq!(rows(&w.app, w.group).await.last().unwrap().2, "Le PSG gagne la LDC");
    let remind_at = time::OffsetDateTime::parse(message["remind_at"].as_str().unwrap(), &time::format_description::well_known::Rfc3339).unwrap();
    let due: time::OffsetDateTime = sqlx::query_scalar("SELECT due_at FROM reminders").fetch_one(&w.app.db).await.unwrap();
    assert_eq!(remind_at.unix_timestamp(), due.unix_timestamp());
    // Everyone else learns it with message.updated.
    let page = w.app.messages(&w.justin, w.group).await;
    assert_eq!(page.last().unwrap()["remind_at"], message["remind_at"]);
    let (due_in_days,): (f64,) = sqlx::query_as("SELECT extract(epoch FROM due_at - now())::float8 / 86400 FROM reminders")
        .fetch_one(&w.app.db).await.unwrap();
    assert!((364.0..367.0).contains(&due_in_days), "{due_in_days}");
}

#[tokio::test]
async fn remind_tomorrow_is_8h_paris() {
    let w = world().await;
    sent(&w.app, &w.rob, w.group, "r1", "/rappel demain Acheter du pain").await;
    let (hour, minute, days): (i32, i32, i32) = sqlx::query_as(
        "SELECT extract(hour FROM due_at AT TIME ZONE 'Europe/Paris')::int, extract(minute FROM due_at AT TIME ZONE 'Europe/Paris')::int,
                (due_at AT TIME ZONE 'Europe/Paris')::date - (now() AT TIME ZONE 'Europe/Paris')::date FROM reminders",
    )
    .fetch_one(&w.app.db).await.unwrap();
    assert_eq!((hour, minute, days), (8, 0, 1));
}

#[tokio::test]
async fn remind_on_a_date_is_8h_paris() {
    let w = world().await;
    let day = time::OffsetDateTime::now_utc().date() + time::Duration::days(10);
    let body = format!("/rappel {}/{}/{} Dentiste", day.day(), u8::from(day.month()), day.year());
    let message = sent(&w.app, &w.rob, w.group, "d1", &body).await;
    assert_eq!(message["body"], "Dentiste");
    let (date, hour): (time::Date, i32) = sqlx::query_as(
        "SELECT (due_at AT TIME ZONE 'Europe/Paris')::date, extract(hour FROM due_at AT TIME ZONE 'Europe/Paris')::int FROM reminders",
    )
    .fetch_one(&w.app.db).await.unwrap();
    assert_eq!((date, hour), (day, 8));
    let resp = send(&w.app, &w.rob, w.group, "d2", "/rappel 31/02/2027 Jamais").await;
    let error: Value = resp.json().await.unwrap();
    assert_eq!(error["error"]["message"], "usage: /rappel <délai ou date> <texte>");
}

#[tokio::test]
async fn remind_fires_once() {
    let w = world().await;
    let message = sent(&w.app, &w.rob, w.group, "r1", "/remind 2h Appeler Léa").await;
    let id: Uuid = message["id"].as_str().unwrap().parse().unwrap();
    assert_eq!(remind::fire_due(&w.app.state).await.unwrap(), 0, "not due yet");
    sqlx::query("UPDATE reminders SET due_at = now() - interval '1 minute'").execute(&w.app.db).await.unwrap();
    sqlx::query("UPDATE messages SET created_at = now() - interval '2 hours' WHERE id = $1").bind(id).execute(&w.app.db).await.unwrap();
    // Two servers at once (a restart overlapping), then a later pass: one message.
    let (a, b) = tokio::join!(remind::fire_due(&w.app.state), remind::fire_due(&w.app.state));
    assert_eq!(a.unwrap() + b.unwrap(), 1);
    assert_eq!(remind::fire_due(&w.app.state).await.unwrap(), 0);
    let from_bije: Vec<_> = rows(&w.app, w.group).await.into_iter().filter(|r| r.0 == system()).collect();
    assert_eq!(from_bije.len(), 1);
    assert_eq!(from_bije[0].2, "⏰ Rappel de Rob, il y a 2 heures");
    assert_eq!(from_bije[0].3, Some(id));
    let page = w.app.messages(&w.rob, w.group).await;
    let original = page.iter().find(|m| m["id"] == message["id"]).unwrap();
    assert!(original["remind_at"].is_null(), "{original}");
}

#[tokio::test]
async fn remind_after_a_crash_between_post_and_mark_posts_once() {
    let w = world().await;
    sent(&w.app, &w.rob, w.group, "r1", "/remind 2h Appeler Léa").await;
    sqlx::query("UPDATE reminders SET due_at = now() - interval '1 minute'").execute(&w.app.db).await.unwrap();
    remind::fire_due(&w.app.state).await.unwrap();
    // As if the commit marking it sent had been lost.
    sqlx::query("UPDATE reminders SET sent_at = NULL").execute(&w.app.db).await.unwrap();
    assert_eq!(remind::fire_due(&w.app.state).await.unwrap(), 1);
    let from_bije = rows(&w.app, w.group).await.into_iter().filter(|r| r.0 == system()).count();
    assert_eq!(from_bije, 1);
    let pending: i64 = sqlx::query_scalar("SELECT count(*) FROM reminders WHERE sent_at IS NULL").fetch_one(&w.app.db).await.unwrap();
    assert_eq!(pending, 0);
}

#[tokio::test]
async fn remind_deleted_message_cancels() {
    let w = world().await;
    let message = sent(&w.app, &w.rob, w.group, "r1", "/rappel 2h Appeler Léa").await;
    let id = message["id"].as_str().unwrap();
    assert!(message["remind_at"].is_string());
    let deleted: Value = w.app.auth_delete(&w.rob, &format!("/messages/{id}")).send().await.unwrap().json().await.unwrap();
    assert!(deleted["remind_at"].is_null(), "{deleted}");
    sqlx::query("UPDATE reminders SET due_at = now() - interval '1 minute'").execute(&w.app.db).await.unwrap();
    assert_eq!(remind::fire_due(&w.app.state).await.unwrap(), 0);
    assert_eq!(rows(&w.app, w.group).await.into_iter().filter(|r| r.0 == system()).count(), 0);
    let pending: i64 = sqlx::query_scalar("SELECT count(*) FROM reminders WHERE sent_at IS NULL").fetch_one(&w.app.db).await.unwrap();
    assert_eq!(pending, 0);
}

#[tokio::test]
async fn remind_bad_usage_400() {
    let w = world().await;
    let before = rows(&w.app, w.group).await.len();
    for (i, body) in ["/rappel", "/rappel 2h", "/remind Appeler Léa", "/rappel 6 ans Trop loin", "/REMIND 0h Rien"].iter().enumerate() {
        assert_error(send(&w.app, &w.rob, w.group, &format!("b{i}"), body).await, 400, "bad_request").await;
    }
    assert_eq!(rows(&w.app, w.group).await.len(), before);
}

#[tokio::test]
async fn remind_limit_50() {
    let w = world().await;
    for i in 0..50 {
        sent(&w.app, &w.rob, w.group, &format!("r{i}"), "/rappel 1j Test").await;
    }
    let resp = send(&w.app, &w.rob, w.group, "r50", "/rappel 1j Test").await;
    assert_eq!(resp.status(), 400);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["error"], json!({ "code": "bad_request", "message": "too many pending reminders" }));
    // Justin has his own 50.
    sent(&w.app, &w.justin, w.group, "j0", "/rappel 1j Test").await;
    // A deleted message frees its place.
    let id: Uuid = sqlx::query_scalar("SELECT message_id FROM reminders WHERE author_id = $1 LIMIT 1")
        .bind(w.rob.user_id).fetch_one(&w.app.db).await.unwrap();
    assert_eq!(w.app.auth_delete(&w.rob, &format!("/messages/{id}")).send().await.unwrap().status(), 200);
    sent(&w.app, &w.rob, w.group, "r51", "/rappel 1j Test").await;
}

#[tokio::test]
async fn unknown_slash_is_plain_text() {
    let w = world().await;
    for (i, body) in ["/etc/hosts", "/quiz du jour", "/shrug", "/", "salut /rappel 2h x", "10/11 et/ou", "/sondage On mange où ?", "/bijou"].iter().enumerate() {
        let message = sent(&w.app, &w.rob, w.group, &format!("p{i}"), body).await;
        assert_eq!(message["body"], *body);
        assert_eq!(message["author_id"], w.rob.user_id.to_string());
    }
    assert_eq!(rows(&w.app, w.group).await.into_iter().filter(|r| r.0 == system()).count(), 0);
}

#[tokio::test]
async fn qui_in_the_middle_of_a_sentence() {
    let w = world().await;
    let message = sent(&w.app, &w.rob, w.group, "m1", "À /qui de payer la tournée ?").await;
    assert_eq!(message["body"], "À qui de payer la tournée ?");
    let answer = draws(&w.app, w.group).await;
    assert!(answer == ["🎯 Rob"] || answer == ["🎯 Justin"], "{answer:?}");
}

#[tokio::test]
async fn two_qui_draw_two_people() {
    let w = world().await;
    let message = sent(&w.app, &w.rob, w.group, "m2", "/qui et /qui font la vaisselle").await;
    assert_eq!(message["body"], "Qui et qui font la vaisselle");
    let answer = draws(&w.app, w.group).await;
    assert!(answer == ["🎯 Rob, Justin"] || answer == ["🎯 Justin, Rob"], "{answer:?}");
    // More « qui » than people: everyone, once.
    sent(&w.app, &w.rob, w.group, "m3", "/qui /qui /qui ?").await;
    let last = draws(&w.app, w.group).await.pop().unwrap();
    assert!(last == "🎯 Rob, Justin" || last == "🎯 Justin, Rob", "{last}");
}

#[tokio::test]
async fn a_double_slash_writes_a_command_as_text() {
    let w = world().await;
    let message = sent(&w.app, &w.rob, w.group, "m1", "tape //qui pour tirer au sort").await;
    assert_eq!(message["body"], "tape /qui pour tirer au sort");
    assert!(draws(&w.app, w.group).await.is_empty());
    // The first real command still runs, the escaped one stays text.
    let message = sent(&w.app, &w.rob, w.group, "m2", "je teste //qui puis /qui").await;
    assert_eq!(message["body"], "je teste /qui puis qui");
    assert_eq!(draws(&w.app, w.group).await.len(), 1);
    let message = sent(&w.app, &w.rob, w.group, "m3", "//rappel 2h Appeler Léa").await;
    assert_eq!(message["body"], "/rappel 2h Appeler Léa");
    assert!(message["remind_at"].is_null());
}

/// The author's message as if the first send stored it and lost the command's effect (no reminder, no answer).
async fn store_without_effect(app: &TestApp, s: &Session, conv: Uuid, client_id: &str, body: &str) {
    sqlx::query(
        "WITH c AS (UPDATE conversations SET last_seq = last_seq + 1 WHERE id = $1 RETURNING last_seq)
         INSERT INTO messages (id, conversation_id, seq, author_id, kind, body, client_id)
         SELECT gen_random_uuid(), $1, (SELECT last_seq FROM c), $2, 'text', $3, $4",
    )
    .bind(conv).bind(s.user_id).bind(body).bind(client_id)
    .execute(&app.db).await.unwrap();
}

#[tokio::test]
async fn a_retry_redoes_a_lost_effect_once() {
    let w = world().await;
    store_without_effect(&w.app, &w.rob, w.group, "lost-r", "Appeler Léa").await;
    store_without_effect(&w.app, &w.rob, w.group, "lost-q", "Qui paie ?").await;
    for _ in 0..2 {
        assert_eq!(send(&w.app, &w.rob, w.group, "lost-r", "/rappel 2h Appeler Léa").await.status(), 200);
        assert_eq!(send(&w.app, &w.rob, w.group, "lost-q", "/qui paie ?").await.status(), 200);
    }
    let reminders: i64 = sqlx::query_scalar("SELECT count(*) FROM reminders").fetch_one(&w.app.db).await.unwrap();
    assert_eq!(reminders, 1);
    let rows = rows(&w.app, w.group).await;
    assert_eq!(rows.iter().filter(|r| r.0 == system() && r.2.starts_with("🎯 ")).count(), 1);
    let again: Value = send(&w.app, &w.rob, w.group, "lost-r", "/rappel 2h Appeler Léa").await.json().await.unwrap();
    assert!(again["remind_at"].is_string(), "{again}");
}

#[tokio::test]
async fn the_author_is_not_pushed_their_own_draw() {
    let w = world().await;
    for (s, token) in [(&w.rob, "tok-rob"), (&w.justin, "tok-justin")] {
        let resp = w.app.auth_post(s, "/devices/push-token").json(&json!({ "apns_token": token })).send().await.unwrap();
        assert_eq!(resp.status(), 204);
    }
    sent(&w.app, &w.rob, w.group, "a1", "/qui").await;
    sent(&w.app, &w.rob, w.group, "a2", "/qui paie ?").await;
    // Justin: Rob's two messages and the two draws.
    w.app.push.wait_for(4, 3000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    let alerts: Vec<String> = w.app.push.sent().into_iter().filter(|n| n.alert.is_some()).map(|n| n.device_token).collect();
    assert!(!alerts.iter().any(|t| t == "tok-rob"), "{alerts:?}");
    assert_eq!(alerts.iter().filter(|t| *t == "tok-justin").count(), 4, "{alerts:?}");
}

#[tokio::test]
async fn edit_never_runs_a_command() {
    let w = world().await;
    let message = sent(&w.app, &w.rob, w.group, "e1", "bonjour").await;
    let id = message["id"].as_str().unwrap();
    let resp = w.app.auth_patch(&w.rob, &format!("/messages/{id}")).json(&json!({ "body": "/qui" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(rows(&w.app, w.group).await.into_iter().filter(|r| r.0 == system()).count(), 0);
}

#[tokio::test]
async fn agent_text_not_executed() {
    let w = world().await;
    let token = w.app.agent_token(&w.rob, true).await;
    w.app.tool_ok(&token, "send_message", json!({ "conversation_id": w.group, "text": "/rappel 2h Appeler Léa", "idempotency_key": "k1" })).await;
    w.app.tool_ok(&token, "send_message", json!({ "conversation_id": w.group, "text": "/qui", "idempotency_key": "k2" })).await;
    let bodies: Vec<String> = rows(&w.app, w.group).await.into_iter().filter(|r| r.0 == w.rob.user_id).map(|r| r.2).collect();
    assert_eq!(bodies, ["/rappel 2h Appeler Léa", "/qui"]);
    let reminders: i64 = sqlx::query_scalar("SELECT count(*) FROM reminders").fetch_one(&w.app.db).await.unwrap();
    assert_eq!(reminders, 0);
}

#[tokio::test]
async fn client_id_retry_no_duplicate() {
    let w = world().await;
    let first = sent(&w.app, &w.rob, w.group, "same", "/rappel 2h Appeler Léa").await;
    let n = rows(&w.app, w.group).await.len();
    let again = send(&w.app, &w.rob, w.group, "same", "/rappel 2h Appeler Léa").await;
    assert_eq!(again.status(), 200);
    let again: Value = again.json().await.unwrap();
    assert_eq!(again["id"], first["id"]);
    let q = sent(&w.app, &w.rob, w.group, "q", "/qui paie ?").await;
    let again = send(&w.app, &w.rob, w.group, "q", "/qui paie ?").await;
    assert_eq!(again.status(), 200);
    assert_eq!(again.json::<Value>().await.unwrap()["id"], q["id"]);
    assert_eq!(rows(&w.app, w.group).await.len(), n + 2);
    let reminders: i64 = sqlx::query_scalar("SELECT count(*) FROM reminders").fetch_one(&w.app.db).await.unwrap();
    assert_eq!(reminders, 1);
}

#[tokio::test]
async fn commands_work_in_a_direct_conversation() {
    let w = world().await;
    let direct = w.app.create_direct(&w.rob, w.justin.user_id).await;
    let message = sent(&w.app, &w.justin, direct, "d1", "/qui").await;
    assert_eq!(message["body"], "Qui ?");
    let draws = draws(&w.app, direct).await;
    assert!(draws == ["🎯 Rob"] || draws == ["🎯 Justin"], "{draws:?}");
}

async fn schedule(app: &TestApp, s: &Session, conv: Uuid, client_id: &str, text: &str, reply_to: Option<Uuid>) -> reqwest::Response {
    app.auth_post(s, &format!("/conversations/{conv}/reminders"))
        .json(&json!({ "client_id": client_id, "text": text, "reply_to_id": reply_to }))
        .send()
        .await
        .unwrap()
}

async fn due_now(app: &TestApp) {
    sqlx::query("UPDATE reminders SET due_at = now() - interval '1 minute', created_at = now() - interval '3 days'").execute(&app.db).await.unwrap();
}

#[tokio::test]
async fn rappel_is_unseen_then_shared() {
    let w = world().await;
    let quoted = sent(&w.app, &w.justin, w.group, "x", "Qui ramène le gâteau ?").await;
    let quoted_id: Uuid = quoted["id"].as_str().unwrap().parse().unwrap();
    let before = rows(&w.app, w.group).await.len();
    let resp = schedule(&w.app, &w.rob, w.group, "s1", "/rappel demain 14h Acheter le gâteau", Some(quoted_id)).await;
    assert_eq!(resp.status(), 201);
    let reminder: Value = resp.json().await.unwrap();
    assert_eq!(reminder["kind"], "shared");
    assert_eq!(reminder["text"], "Acheter le gâteau");
    assert_eq!(reminder["reply_to_id"], quoted["id"]);
    assert!(reminder["message_id"].is_null());
    // Nothing in the conversation.
    assert_eq!(rows(&w.app, w.group).await.len(), before);
    let (hour, days): (i32, i32) = sqlx::query_as(
        "SELECT extract(hour FROM due_at AT TIME ZONE 'Europe/Paris')::int,
                (due_at AT TIME ZONE 'Europe/Paris')::date - (now() AT TIME ZONE 'Europe/Paris')::date FROM reminders",
    )
    .fetch_one(&w.app.db).await.unwrap();
    assert_eq!((hour, days), (14, 1));
    // A retry of the same request: the same reminder.
    let again = schedule(&w.app, &w.rob, w.group, "s1", "/rappel demain 14h Acheter le gâteau", Some(quoted_id)).await;
    assert_eq!(again.status(), 200);
    assert_eq!(again.json::<Value>().await.unwrap()["id"], reminder["id"]);
    due_now(&w.app).await;
    assert_eq!(remind::fire_due(&w.app.state).await.unwrap(), 1);
    let last = rows(&w.app, w.group).await.pop().unwrap();
    assert_eq!((last.0, last.2.as_str(), last.3), (system(), "⏰ Rappel de Rob : Acheter le gâteau", Some(quoted_id)));
    assert_eq!(remind::fire_due(&w.app.state).await.unwrap(), 0);
}

#[tokio::test]
async fn rappelperso_reaches_its_author_only() {
    let w = world().await;
    for (s, token) in [(&w.rob, "tok-rob"), (&w.justin, "tok-justin")] {
        let resp = w.app.auth_post(s, "/devices/push-token").json(&json!({ "apns_token": token })).send().await.unwrap();
        assert_eq!(resp.status(), 204);
    }
    let before = rows(&w.app, w.group).await.len();
    let resp = schedule(&w.app, &w.rob, w.group, "p1", "/rappelperso lundi en 8 Appeler le plombier", None).await;
    assert_eq!(resp.status(), 201);
    let reminder: Value = resp.json().await.unwrap();
    assert_eq!(reminder["kind"], "personal");
    due_now(&w.app).await;
    assert_eq!(remind::fire_due(&w.app.state).await.unwrap(), 1);
    assert_eq!(rows(&w.app, w.group).await.len(), before, "nothing in the conversation");
    // In Rob's « Toi », created then: Rob its only member, Bije App the author.
    let toi = self_conversation(&w.app, &w.rob).await.expect("« Toi » created");
    let members: Vec<(Uuid,)> = sqlx::query_as("SELECT user_id FROM members WHERE conversation_id = $1").bind(toi).fetch_all(&w.app.db).await.unwrap();
    assert_eq!(members, [(w.rob.user_id,)]);
    let posted = rows(&w.app, toi).await;
    assert_eq!(posted.len(), 1);
    assert_eq!((posted[0].0, posted[0].2.as_str()), (system(), "⏰ Rappel : Appeler le plombier\nProgrammé dans Coloc"));
    assert!(self_conversation(&w.app, &w.justin).await.is_none());
    w.app.push.wait_for(1, 3000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    let pushed: Vec<_> = w.app.push.sent().into_iter().filter(|n| n.alert.is_some()).collect();
    assert_eq!(pushed.len(), 1, "{pushed:?}");
    assert_eq!(pushed[0].device_token, "tok-rob");
    // Scheduled in « Toi »: no « Programmé dans » line, the same conversation.
    schedule(&w.app, &w.rob, toi, "p2", "/rappelperso 2h Arroser les plantes", None).await;
    due_now(&w.app).await;
    assert_eq!(remind::fire_due(&w.app.state).await.unwrap(), 1);
    assert_eq!(rows(&w.app, toi).await.last().unwrap().2, "⏰ Rappel : Arroser les plantes");
}

async fn self_conversation(app: &TestApp, s: &Session) -> Option<Uuid> {
    sqlx::query_scalar("SELECT id FROM conversations WHERE direct_key = $1")
        .bind(format!("{0}:{0}", s.user_id))
        .fetch_optional(&app.db)
        .await
        .unwrap()
}

#[tokio::test]
async fn a_conversation_with_oneself() {
    let w = world().await;
    let resp = w.app.auth_post(&w.rob, "/conversations").json(&json!({ "kind": "direct", "member_ids": [w.rob.user_id] })).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let created: Value = resp.json().await.unwrap();
    assert_eq!(created["conversation"]["kind"], "direct");
    assert_eq!(created["members"].as_array().unwrap().len(), 1);
    let again = w.app.auth_post(&w.rob, "/conversations").json(&json!({ "kind": "direct", "member_ids": [w.rob.user_id] })).send().await.unwrap();
    assert_eq!(again.status(), 200);
    let again: Value = again.json().await.unwrap();
    assert_eq!(again["conversation"]["id"], created["conversation"]["id"]);
    let toi: Uuid = created["conversation"]["id"].as_str().unwrap().parse().unwrap();
    let note = sent(&w.app, &w.rob, toi, "n1", "Acheter du pain").await;
    assert_eq!(note["body"], "Acheter du pain");
    // Nobody else sees it.
    let resp = send(&w.app, &w.justin, toi, "n2", "coucou").await;
    assert!(resp.status().is_client_error(), "{}", resp.status());
}

#[tokio::test]
async fn rappelatous_and_an_older_apps_rappel_are_quoted() {
    let w = world().await;
    for (i, body) in ["/rappelatous 2h Appeler Léa", "/rappel 2h Appeler Léa", "/remind 2h Appeler Léa"].iter().enumerate() {
        let message = sent(&w.app, &w.rob, w.group, &format!("q{i}"), body).await;
        assert_eq!(message["body"], "Appeler Léa");
        assert!(message["remind_at"].is_string());
    }
    let kinds: Vec<String> = sqlx::query_scalar("SELECT kind FROM reminders").fetch_all(&w.app.db).await.unwrap();
    assert_eq!(kinds, ["quoted"; 3]);
}

#[tokio::test]
async fn rappelperso_as_a_message_is_refused() {
    let w = world().await;
    let before = rows(&w.app, w.group).await.len();
    assert_error(send(&w.app, &w.rob, w.group, "x1", "/rappelperso 2h Secret").await, 400, "bad_request").await;
    assert_eq!(rows(&w.app, w.group).await.len(), before);
}

#[tokio::test]
async fn schedule_refuses_what_is_not_a_hidden_reminder() {
    let w = world().await;
    for (i, text) in ["/rappelatous 2h x", "/qui", "salut /rappel 2h x", "/rappel", "/rappel lundi", "/rappelperso 6 ans Trop loin", "Appeler"]
        .iter()
        .enumerate()
    {
        assert_error(schedule(&w.app, &w.rob, w.group, &format!("n{i}"), text, None).await, 400, "bad_request").await;
    }
    // Not a member.
    let other = w.app.register("Max").await;
    let resp = schedule(&w.app, &other, w.group, "m", "/rappel 2h x", None).await;
    assert!(resp.status() == 403 || resp.status() == 404, "{}", resp.status());
    let n: i64 = sqlx::query_scalar("SELECT count(*) FROM reminders").fetch_one(&w.app.db).await.unwrap();
    assert_eq!(n, 0);
}

#[tokio::test]
async fn my_reminders_list_and_cancel() {
    let w = world().await;
    let quoted = sent(&w.app, &w.rob, w.group, "a", "/rappelatous 3j Bilan").await;
    schedule(&w.app, &w.rob, w.group, "b", "/rappel 2h Gâteau", None).await;
    schedule(&w.app, &w.rob, w.group, "c", "/rappelperso 1j Plombier", None).await;
    schedule(&w.app, &w.justin, w.group, "d", "/rappel 2h Pas à Rob", None).await;
    let list: Vec<Value> = w.app.auth_get(&w.rob, "/me/reminders").send().await.unwrap().json().await.unwrap();
    let texts: Vec<(&str, &str)> = list.iter().map(|r| (r["kind"].as_str().unwrap(), r["text"].as_str().unwrap())).collect();
    assert_eq!(texts, [("shared", "Gâteau"), ("personal", "Plombier"), ("quoted", "Bilan")]);
    assert_eq!(list[2]["message_id"], quoted["id"]);
    // Justin cannot cancel Rob's.
    let id = list[0]["id"].as_str().unwrap();
    assert_eq!(w.app.auth_delete(&w.justin, &format!("/reminders/{id}")).send().await.unwrap().status(), 404);
    assert_eq!(w.app.auth_delete(&w.rob, &format!("/reminders/{id}")).send().await.unwrap().status(), 204);
    assert_eq!(w.app.auth_delete(&w.rob, &format!("/reminders/{id}")).send().await.unwrap().status(), 404);
    // Cancelling the quoted one takes its mark away.
    let quoted_reminder = list[2]["id"].as_str().unwrap();
    assert_eq!(w.app.auth_delete(&w.rob, &format!("/reminders/{quoted_reminder}")).send().await.unwrap().status(), 204);
    let page = w.app.messages(&w.justin, w.group).await;
    assert!(page.iter().find(|m| m["id"] == quoted["id"]).unwrap()["remind_at"].is_null());
    let left: Vec<Value> = w.app.auth_get(&w.rob, "/me/reminders").send().await.unwrap().json().await.unwrap();
    assert_eq!(left.len(), 1);
    due_now(&w.app).await;
    // Only Justin's shared one and Rob's personal one are left to fire.
    assert_eq!(remind::fire_due(&w.app.state).await.unwrap(), 2);
}

#[tokio::test]
async fn the_limit_of_50_counts_the_three_kinds() {
    let w = world().await;
    for i in 0..25 {
        schedule(&w.app, &w.rob, w.group, &format!("s{i}"), "/rappelperso 1j Test", None).await;
        sent(&w.app, &w.rob, w.group, &format!("m{i}"), "/rappelatous 1j Test").await;
    }
    let resp = schedule(&w.app, &w.rob, w.group, "over", "/rappel 1j Test", None).await;
    assert_eq!(resp.status(), 400);
    assert_eq!(resp.json::<Value>().await.unwrap()["error"]["message"], "too many pending reminders");
}

#[tokio::test]
async fn bijou_draft() {
    let app = TestApp::spawn().await;
    let rob = app.register("Rob").await;
    let resp = app.auth_post(&rob, "/commands/bijou-draft").json(&json!({ "text": "Soirée chez Max /bijou demain 21h" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let draft: Value = resp.json().await.unwrap();
    assert_eq!(draft["title"], "Soirée chez Max");
    let starts = time::OffsetDateTime::parse(draft["starts_at"].as_str().unwrap(), &time::format_description::well_known::Rfc3339).unwrap();
    let local = bijsender::bijoux::text::to_paris(starts);
    assert_eq!((local.hour(), local.minute()), (21, 0));
    let plain: Value = app.auth_post(&rob, "/commands/bijou-draft").json(&json!({ "text": "/bijou Resto" })).send().await.unwrap().json().await.unwrap();
    assert_eq!(plain, json!({ "title": "Resto", "starts_at": null }));
}

#[tokio::test]
async fn an_author_who_left_or_deleted_their_account_cancels_their_reminders() {
    let w = world().await;
    schedule(&w.app, &w.justin, w.group, "j1", "/rappel 2h Gâteau", None).await;
    schedule(&w.app, &w.justin, w.group, "j2", "/rappelperso 2h Perso", None).await;
    sent(&w.app, &w.justin, w.group, "j3", "/rappelatous 2h Cité").await;
    schedule(&w.app, &w.rob, w.group, "r1", "/rappel 2h Compte supprimé", None).await;
    sqlx::query("DELETE FROM members WHERE conversation_id = $1 AND user_id = $2").bind(w.group).bind(w.justin.user_id).execute(&w.app.db).await.unwrap();
    // Justin no longer sees them (nor counts them).
    let mine: Vec<Value> = w.app.auth_get(&w.justin, "/me/reminders").send().await.unwrap().json().await.unwrap();
    assert!(mine.is_empty(), "{mine:?}");
    sqlx::query("UPDATE users SET deleted_at = now() WHERE id = $1").bind(w.rob.user_id).execute(&w.app.db).await.unwrap();
    let before = rows(&w.app, w.group).await.len();
    due_now(&w.app).await;
    assert_eq!(remind::fire_due(&w.app.state).await.unwrap(), 0);
    assert_eq!(rows(&w.app, w.group).await.len(), before, "nothing posted");
    let pending: i64 = sqlx::query_scalar("SELECT count(*) FROM reminders WHERE sent_at IS NULL").fetch_one(&w.app.db).await.unwrap();
    assert_eq!(pending, 0, "cancelled, never looked at again");
}

#[tokio::test]
async fn schedule_refuses_a_reply_to_a_deleted_message() {
    let w = world().await;
    let message = sent(&w.app, &w.rob, w.group, "x", "Bientôt supprimé").await;
    let id: Uuid = message["id"].as_str().unwrap().parse().unwrap();
    w.app.auth_delete(&w.rob, &format!("/messages/{id}")).send().await.unwrap();
    assert_error(schedule(&w.app, &w.rob, w.group, "s", "/rappel 2h x", Some(id)).await, 400, "bad_request").await;
}
