//! « Qui est chaud ? »: a Bijou suggested to the author of a proposal (spec « Détection des propositions »).

mod common;

use std::sync::{Arc, Mutex};

use bijsender::{
    ai::AiError,
    bijoux::{detect::DETECT_INTRO, suggestions, text},
};
use common::{Session, TestApp};
use serde_json::{json, Value};
use time::{format_description::well_known::Rfc3339, macros::format_description, Duration, OffsetDateTime};
use uuid::Uuid;

/// Tomorrow at 20:00, Paris time, as Gemma writes it.
fn tomorrow_evening() -> String {
    let day = text::to_paris(OffsetDateTime::now_utc()).date().next_day().unwrap();
    format!("{}T20:00", day.format(format_description!("[year]-[month]-[day]")).unwrap())
}

/// The fake Gemma answers detection prompts with `answer(target_seq, seqs shown)`.
fn gemma(app: &TestApp, answer: impl Fn(i64) -> Value + Send + Sync + 'static) {
    app.ai.set_responder(move |req| {
        if !req.system.starts_with(DETECT_INTRO) {
            return None;
        }
        let user = &req.messages[0].content;
        let target = user.split("Message cible : [seq ").nth(1)?.split(']').next()?.parse::<i64>().ok()?;
        Some(Ok(answer(target).to_string()))
    });
}

fn outing(yes_seqs: Value) -> Value {
    json!({ "is_outing": true, "title": "Bière", "starts_at": tomorrow_evening(), "location": null, "yes_seqs": yes_seqs })
}

fn detect_calls(app: &TestApp) -> usize {
    app.ai.calls().iter().filter(|r| r.system.starts_with(DETECT_INTRO)).count()
}

async fn detect_logs(app: &TestApp) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM ai_requests WHERE kind = 'bijou_detect' AND status <> 'pending'")
        .fetch_one(&app.db)
        .await
        .unwrap()
}

/// Every `bijou_detect` row of the AI log, pending ones included.
async fn detect_rows(app: &TestApp) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM ai_requests WHERE kind = 'bijou_detect'").fetch_one(&app.db).await.unwrap()
}

async fn suggestions_of(app: &TestApp, s: &Session) -> Vec<Value> {
    let resp = app.auth_get(s, "/bijoux/suggestions").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: Value = resp.json().await.unwrap();
    body["suggestions"].as_array().unwrap().clone()
}

async fn reply(app: &TestApp, s: &Session, conv: Uuid, body: &str, to: &Value) -> Value {
    let resp = app
        .auth_post(s, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": Uuid::new_v4().to_string(), "kind": "text", "body": body, "reply_to_id": to["id"] }))
        .send()
        .await
        .unwrap();
    assert!(resp.status().is_success());
    resp.json().await.unwrap()
}

async fn set_token(app: &TestApp, s: &Session, token: &str) {
    let resp = app.auth_post(s, "/devices/push-token").json(&json!({ "apns_token": token })).send().await.unwrap();
    assert!(resp.status().is_success());
}

/// Bijou notices (body starts with 💎) sent to this token.
fn diamond_pushes(app: &TestApp, token: &str) -> Vec<bijsender::push::PushNotification> {
    app.push
        .sent()
        .into_iter()
        .filter(|n| n.device_token == token && n.alert.as_ref().is_some_and(|a| a.body.starts_with('💎')))
        .collect()
}

async fn ready_count(app: &TestApp) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions WHERE ready_at IS NOT NULL").fetch_one(&app.db).await.unwrap()
}

struct Group {
    tony: Session,
    justin: Session,
    gabou: Session,
    conv: Uuid,
}

async fn group(app: &TestApp) -> Group {
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    let conv = app.create_group(&tony, "Les potes", &[justin.user_id, gabou.user_id]).await;
    Group { tony, justin, gabou, conv }
}

#[tokio::test]
async fn a_yes_to_a_proposal_suggests_a_bijou_to_its_author_only() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    set_token(&app, &g.tony, "tok-tony").await;
    set_token(&app, &g.justin, "tok-justin").await;
    let justin_seq = Arc::new(Mutex::new(0i64));
    let seq = justin_seq.clone();
    gemma(&app, move |_| outing(json!([*seq.lock().unwrap()])));
    let tony_cursor = app.cursor(&g.tony).await;
    let justin_cursor = app.cursor(&g.justin).await;

    let proposal = app.send_text(&g.tony, g.conv, "Qui est chaud pour une bière demain soir ?").await;
    // set before the answer is stored: the task may run as soon as it is
    *justin_seq.lock().unwrap() = proposal["seq"].as_i64().unwrap() + 1;
    let yes = app.send_text(&g.justin, g.conv, "chaud").await;
    assert_eq!(yes["seq"].as_i64().unwrap(), *justin_seq.lock().unwrap());
    app.eventually("suggestion ready", || async { ready_count(&app).await == 1 }).await;

    let mine = suggestions_of(&app, &g.tony).await;
    assert_eq!(mine.len(), 1);
    let s = &mine[0];
    assert_eq!(s["title"], "Bière");
    assert_eq!(s["conversation_id"], g.conv.to_string());
    assert_eq!(s["source_message_id"], proposal["id"]);
    assert_eq!(s["yes_user_ids"], json!([g.justin.user_id]));
    assert!(s["location"].is_null());
    let starts = OffsetDateTime::parse(s["starts_at"].as_str().unwrap(), &Rfc3339).unwrap();
    assert_eq!(text::to_paris(starts).hour(), 20);
    assert!(s["created_at"].is_string());
    assert!(suggestions_of(&app, &g.justin).await.is_empty());

    let pushes = diamond_pushes(&app, "tok-tony");
    assert_eq!(pushes.len(), 1);
    let alert = pushes[0].alert.as_ref().unwrap();
    assert_eq!(alert.title, "Les potes");
    assert_eq!(alert.body, "💎 1 personne est chaude pour « Bière ». Créer le Bijou ?");
    assert_eq!(pushes[0].conversation_id, Some(g.conv));
    assert!(diamond_pushes(&app, "tok-justin").is_empty());

    let changed = |events: Vec<Value>| events.into_iter().filter(|e| e["type"] == "bijou_suggestion.changed").collect::<Vec<_>>();
    let tony_events = changed(app.events_since(&g.tony, tony_cursor).await);
    assert!(!tony_events.is_empty());
    assert_eq!(tony_events[0]["payload"], json!({ "conversation_id": g.conv }));
    assert!(changed(app.events_since(&g.justin, justin_cursor).await).is_empty());
}

#[tokio::test]
async fn the_detection_log_keeps_no_text() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let conv = app.create_direct(&tony, justin.user_id).await;
    gemma(&app, |_| outing(json!([])));
    app.send_text(&tony, conv, "Un resto rue des Martyrs vendredi ?").await;
    app.send_text(&justin, conv, "chaud").await;
    app.eventually("suggestion ready", || async { ready_count(&app).await == 1 }).await;
    // Nobody asked the AI: the log says a detection ran, never what it read or answered.
    let (status, prompt, response, error): (String, String, Option<String>, Option<String>) =
        sqlx::query_as("SELECT status, prompt, response, error FROM ai_requests WHERE kind = 'bijou_detect'")
            .fetch_one(&app.db)
            .await
            .unwrap();
    assert_eq!(status, "done");
    assert_eq!(prompt, "");
    assert_eq!(response, None);
    assert_eq!(error, None);
    let log: String = sqlx::query_scalar("SELECT row_to_json(r)::text FROM ai_requests r").fetch_one(&app.db).await.unwrap();
    assert!(!log.contains("Martyrs") && !log.contains("Bière"), "{log}");
}

#[tokio::test]
async fn the_same_proposal_never_asks_twice() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    set_token(&app, &g.tony, "tok-tony").await;
    let proposal = app.send_text(&g.tony, g.conv, "Une bière ce soir ?").await;
    let justin_seq = proposal["seq"].as_i64().unwrap() + 1;
    gemma(&app, move |_| outing(json!([justin_seq])));
    app.send_text(&g.justin, g.conv, "chaud").await;
    app.eventually("suggestion ready", || async { ready_count(&app).await == 1 }).await;
    app.send_text(&g.gabou, g.conv, "Grave 🍻").await;
    // the proposer saying yes to his own proposal changes nothing
    app.send_text(&g.tony, g.conv, "chaud").await;
    let gabou = g.gabou.user_id;
    app.eventually("Gabou added", || async {
        let mine = suggestions_of(&app, &g.tony).await;
        mine.len() == 1 && mine[0]["yes_user_ids"].as_array().unwrap().len() == 2
    })
    .await;
    let mine = suggestions_of(&app, &g.tony).await;
    assert_eq!(mine[0]["yes_user_ids"], json!([g.justin.user_id, gabou]));
    // Tony's « chaud » took its own task: give it time to (not) do anything
    app.eventually("detections settled", || async { detect_logs(&app).await >= 1 }).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(detect_calls(&app), 1);
    assert_eq!(diamond_pushes(&app, "tok-tony").len(), 1);
    assert!(suggestions_of(&app, &g.justin).await.is_empty());
    assert!(suggestions_of(&app, &g.gabou).await.is_empty());
}

#[tokio::test]
async fn two_yes_at_once_make_one_candidate() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    let proposal = app.send_text(&g.tony, g.conv, "Ciné samedi ?").await;
    gemma(&app, |_| outing(json!([])));
    app.ai.set_delay(std::time::Duration::from_millis(300));
    let msg = |s: &Session, seq: i64| bijsender::dto::MessageDto {
        id: Uuid::nil(),
        conversation_id: g.conv,
        seq,
        author_id: s.user_id,
        kind: bijsender::dto::MessageKind::Text,
        body: "chaud".into(),
        media_id: None,
        reply_to_id: None,
        client_id: None,
        created_at: OffsetDateTime::now_utc(),
        edited_at: None,
        deleted_at: None,
        voice: None,
        link_preview: None,
        file: None,
        image: None,
        video: None,
        via_agent: false,
        poll: None,
        bijou: None,
        remind_at: None,
        translation: None,
    };
    // real messages for the trigger rows, considered by hand at the same time
    app.seed_messages(g.conv, g.justin.user_id, 1, "chaud").await;
    let ids: Vec<(Uuid, i64)> = sqlx::query_as("SELECT id, seq FROM messages WHERE conversation_id = $1 AND seq > $2 ORDER BY seq")
        .bind(g.conv)
        .bind(proposal["seq"].as_i64().unwrap())
        .fetch_all(&app.db)
        .await
        .unwrap();
    app.seed_messages(g.conv, g.gabou.user_id, 1, "chaud").await;
    let ids2: Vec<(Uuid, i64)> = sqlx::query_as("SELECT id, seq FROM messages WHERE conversation_id = $1 AND author_id = $2")
        .bind(g.conv)
        .bind(g.gabou.user_id)
        .fetch_all(&app.db)
        .await
        .unwrap();
    let mut justin = msg(&g.justin, ids[0].1);
    justin.id = ids[0].0;
    let mut gabou = msg(&g.gabou, ids2[0].1);
    gabou.id = ids2[0].0;
    let (r1, r2) = tokio::join!(suggestions::consider(&app.state, &justin), suggestions::consider(&app.state, &gabou));
    r1.unwrap();
    r2.unwrap();
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions").fetch_one(&app.db).await.unwrap();
    assert_eq!(rows, 1);
    assert_eq!(detect_calls(&app), 1);
    let mine = suggestions_of(&app, &g.tony).await;
    let mut yes: Vec<String> = mine[0]["yes_user_ids"].as_array().unwrap().iter().map(|v| v.as_str().unwrap().to_string()).collect();
    yes.sort();
    let mut want = vec![g.justin.user_id.to_string(), g.gabou.user_id.to_string()];
    want.sort();
    assert_eq!(yes, want);
}

#[tokio::test]
async fn no_suggestion_from_your_own_reply_nor_an_agent_nor_without_ai() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    gemma(&app, |_| outing(json!([])));
    let proposal = app.send_text(&g.tony, g.conv, "Qui est chaud pour un resto demain ?").await;
    // Tony answers his own question, quoted or not
    reply(&app, &g.tony, g.conv, "chaud", &proposal).await;
    app.send_text(&g.tony, g.conv, "moi aussi").await;
    // Justin's agent says yes for him
    let token = app.agent_token(&g.justin, true).await;
    app.tool_ok(&token, "send_message", json!({ "conversation_id": g.conv, "text": "chaud", "idempotency_key": "k1" })).await;
    tokio::time::sleep(std::time::Duration::from_millis(400)).await;
    assert_eq!(detect_calls(&app), 0);
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions").fetch_one(&app.db).await.unwrap();
    assert_eq!(rows, 0);

    // Without AI (AI_PROVIDER=none): nothing, not even a candidate.
    let mut state = app.state.clone();
    let off = bijsender::ai::fake::FakeAiProvider::new("");
    off.set_off(true);
    state.ai = Arc::new(off);
    let yes = app.send_text(&g.gabou, g.conv, "chaud").await;
    let message: bijsender::dto::MessageDto = serde_json::from_value(yes).unwrap();
    // the real task already ran with the fake AI: start over from a clean table and run the none one by hand
    app.eventually("fake detection done", || async { detect_logs(&app).await == 1 }).await;
    sqlx::query("DELETE FROM bijou_suggestions").execute(&app.db).await.unwrap();
    suggestions::consider(&state, &message).await.unwrap();
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions").fetch_one(&app.db).await.unwrap();
    assert_eq!(rows, 0);
    assert_eq!(detect_calls(&app), 1);
}

#[tokio::test]
async fn a_busy_tower_is_retried_then_given_up_after_30_minutes() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    gemma(&app, |_| outing(json!([])));
    app.ai.set_idle_busy(true);
    app.send_text(&g.tony, g.conv, "Une bière ce soir ?").await;
    app.send_text(&g.justin, g.conv, "chaud").await;
    app.eventually("first try turned away", || async { app.ai.busy_refusals() == 1 }).await;
    // A busy try leaves no trace in the AI log: it is tried again every minute.
    app.eventually("no log row", || async { detect_rows(&app).await == 0 }).await;
    let pending: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions WHERE ready_at IS NULL AND abandoned_at IS NULL")
        .fetch_one(&app.db)
        .await
        .unwrap();
    assert_eq!(pending, 1);
    assert!(suggestions_of(&app, &g.tony).await.is_empty());

    app.ai.set_idle_busy(false);
    assert_eq!(suggestions::retry_pending(&app.state).await.unwrap(), 1);
    assert_eq!(suggestions_of(&app, &g.tony).await.len(), 1);
    assert_eq!(detect_calls(&app), 1);

    // Another candidate, still busy, then 31 minutes old: given up without a call.
    app.ai.set_idle_busy(true);
    app.send_text(&g.gabou, g.conv, "Footing dimanche matin ?").await;
    app.send_text(&g.justin, g.conv, "go").await;
    app.eventually("second try turned away", || async { app.ai.busy_refusals() == 2 }).await;
    app.eventually("only the done row", || async { detect_rows(&app).await == 1 }).await;
    sqlx::query("UPDATE bijou_suggestions SET created_at = now() - interval '31 minutes' WHERE ready_at IS NULL")
        .execute(&app.db)
        .await
        .unwrap();
    app.ai.set_idle_busy(false);
    assert_eq!(suggestions::retry_pending(&app.state).await.unwrap(), 0);
    assert_eq!(detect_calls(&app), 1);
    let abandoned: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions WHERE abandoned_at IS NOT NULL")
        .fetch_one(&app.db)
        .await
        .unwrap();
    assert_eq!(abandoned, 1);
    assert!(suggestions_of(&app, &g.gabou).await.is_empty());
}

#[tokio::test]
async fn not_an_outing_is_dropped() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    gemma(&app, |_| json!({ "is_outing": false, "title": "", "starts_at": null, "location": null, "yes_seqs": [] }));
    app.send_text(&g.tony, g.conv, "Tu as vu le match hier ?").await;
    app.send_text(&g.justin, g.conv, "oui").await;
    app.eventually("abandoned", || async {
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM bijou_suggestions WHERE abandoned_at IS NOT NULL")
            .fetch_one(&app.db)
            .await
            .unwrap()
            == 1
    })
    .await;
    assert!(suggestions_of(&app, &g.tony).await.is_empty());
    // An unreadable answer is dropped the same way.
    app.ai.set_responder(|req| req.system.starts_with(DETECT_INTRO).then(|| Ok::<_, AiError>("Oui !".to_string())));
    app.send_text(&g.gabou, g.conv, "Resto demain ?").await;
    app.send_text(&g.justin, g.conv, "chaud").await;
    app.eventually("abandoned again", || async {
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM bijou_suggestions WHERE abandoned_at IS NOT NULL")
            .fetch_one(&app.db)
            .await
            .unwrap()
            == 2
    })
    .await;
}

/// Tony proposes `body`, Justin says « chaud »: the ready suggestion's id.
async fn ready_suggestion(app: &TestApp, g: &Group, body: &str) -> String {
    let before = ready_count(app).await;
    app.send_text(&g.tony, g.conv, body).await;
    app.send_text(&g.justin, g.conv, "chaud").await;
    app.eventually("suggestion ready", || async { ready_count(app).await == before + 1 }).await;
    sqlx::query_scalar::<_, Uuid>("SELECT id FROM bijou_suggestions ORDER BY created_at DESC LIMIT 1")
        .fetch_one(&app.db)
        .await
        .unwrap()
        .to_string()
}

#[tokio::test]
async fn a_suggestion_ends_when_dismissed_used_or_old() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    gemma(&app, |_| outing(json!([])));

    let dismissed = ready_suggestion(&app, &g, "Bière ce soir ?").await;
    // not Justin's to dismiss
    let resp = app.auth_delete(&g.justin, &format!("/bijoux/suggestions/{dismissed}")).send().await.unwrap();
    assert_eq!(resp.status(), 404);
    let cursor = app.cursor(&g.tony).await;
    let resp = app.auth_delete(&g.tony, &format!("/bijoux/suggestions/{dismissed}")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert!(suggestions_of(&app, &g.tony).await.is_empty());
    let events = app.events_since(&g.tony, cursor).await;
    assert!(events.iter().any(|e| e["type"] == "bijou_suggestion.changed"));
    let resp = app.auth_delete(&g.tony, &format!("/bijoux/suggestions/{}", Uuid::new_v4())).send().await.unwrap();
    assert_eq!(resp.status(), 404);

    let used = ready_suggestion(&app, &g, "Ciné demain ?").await;
    let starts = (OffsetDateTime::now_utc() + Duration::days(1)).format(&Rfc3339).unwrap();
    let create = |suggestion: &str| {
        json!({ "client_id": Uuid::new_v4().to_string(), "title": "Ciné", "starts_at": starts, "suggestion_id": suggestion })
    };
    // only the proposer may use it
    let resp = app.auth_post(&g.justin, "/bijoux").json(&create(&used)).send().await.unwrap();
    assert_eq!(resp.status(), 400);
    let resp = app.auth_post(&g.tony, "/bijoux").json(&create(&used)).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    assert!(suggestions_of(&app, &g.tony).await.is_empty());
    // used once
    let resp = app.auth_post(&g.tony, "/bijoux").json(&create(&used)).send().await.unwrap();
    assert_eq!(resp.status(), 400);
    // a dismissed one cannot be used either
    let resp = app.auth_post(&g.tony, "/bijoux").json(&create(&dismissed)).send().await.unwrap();
    assert_eq!(resp.status(), 400);

    let old = ready_suggestion(&app, &g, "Resto samedi ?").await;
    assert_eq!(suggestions_of(&app, &g.tony).await.len(), 1);
    sqlx::query("UPDATE bijou_suggestions SET created_at = now() - interval '49 hours' WHERE id = $1::uuid")
        .bind(&old)
        .execute(&app.db)
        .await
        .unwrap();
    assert!(suggestions_of(&app, &g.tony).await.is_empty());

    let past = ready_suggestion(&app, &g, "Footing dimanche ?").await;
    assert_eq!(suggestions_of(&app, &g.tony).await.len(), 1);
    sqlx::query("UPDATE bijou_suggestions SET starts_at = now() - interval '1 minute' WHERE id = $1::uuid")
        .bind(&past)
        .execute(&app.db)
        .await
        .unwrap();
    assert!(suggestions_of(&app, &g.tony).await.is_empty());
}

#[tokio::test]
async fn a_direct_conversation_names_the_other_person() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    set_token(&app, &tony, "tok-tony").await;
    let conv = app.create_direct(&tony, justin.user_id).await;
    gemma(&app, |_| outing(json!([])));
    let proposal = app.send_text(&tony, conv, "Bière demain ?").await;
    // quoted, after other messages
    app.send_text(&justin, conv, "Attends je regarde").await;
    reply(&app, &justin, conv, "👍", &proposal).await;
    app.eventually("notice sent", || async { diamond_pushes(&app, "tok-tony").len() == 1 }).await;
    let pushes = diamond_pushes(&app, "tok-tony");
    assert_eq!(pushes[0].alert.as_ref().unwrap().title, "Justin");
    let mine = suggestions_of(&app, &tony).await;
    assert_eq!(mine[0]["source_message_id"], proposal["id"]);
    assert_eq!(mine[0]["yes_user_ids"], json!([justin.user_id]));
}

async fn leave(app: &TestApp, s: &Session, conv: Uuid) {
    let resp = app.auth_delete(s, &format!("/conversations/{conv}/members/{}", s.user_id)).send().await.unwrap();
    assert!(resp.status().is_success(), "leave failed: {}", resp.status());
}

#[tokio::test]
async fn no_suggestion_for_a_proposer_who_left() {
    let app = TestApp::spawn().await;
    let mut g = group(&app).await;
    // Justin owns this one: Tony and Gabou may leave it
    g.conv = app.create_group(&g.justin, "Sans Tony", &[g.tony.user_id, g.gabou.user_id]).await;
    set_token(&app, &g.tony, "tok-tony").await;
    gemma(&app, |_| outing(json!([])));
    // Tony left before the yes: not a candidate.
    app.send_text(&g.tony, g.conv, "Bière ce soir ?").await;
    leave(&app, &g.tony, g.conv).await;
    app.send_text(&g.justin, g.conv, "chaud").await;
    tokio::time::sleep(std::time::Duration::from_millis(400)).await;
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions").fetch_one(&app.db).await.unwrap();
    assert_eq!(rows, 0);
    assert_eq!(detect_calls(&app), 0);

    // Gabou leaves while Gemma could not read yet: given up, no event, no push.
    set_token(&app, &g.gabou, "tok-gabou").await;
    app.ai.set_idle_busy(true);
    app.send_text(&g.gabou, g.conv, "Ciné demain ?").await;
    app.send_text(&g.justin, g.conv, "go").await;
    app.eventually("first try turned away", || async { app.ai.busy_refusals() == 1 }).await;
    let cursor = app.cursor(&g.gabou).await;
    leave(&app, &g.gabou, g.conv).await;
    app.ai.set_idle_busy(false);
    assert_eq!(suggestions::retry_pending(&app.state).await.unwrap(), 0);
    assert_eq!(ready_count(&app).await, 0);
    let abandoned: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions WHERE abandoned_at IS NOT NULL")
        .fetch_one(&app.db)
        .await
        .unwrap();
    assert_eq!(abandoned, 1);
    assert!(app.events_since(&g.gabou, cursor).await.iter().all(|e| e["type"] != "bijou_suggestion.changed"));
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    assert!(diamond_pushes(&app, "tok-tony").is_empty());
    assert!(diamond_pushes(&app, "tok-gabou").is_empty());
}

async fn react(app: &TestApp, s: &Session, message: &Value, emoji: &str) {
    let id = message["id"].as_str().unwrap();
    let resp = app.auth_put(s, &format!("/messages/{id}/reactions/{emoji}")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
}

fn detect_prompts(app: &TestApp) -> Vec<String> {
    app.ai.calls().into_iter().filter(|r| r.system.starts_with(DETECT_INTRO)).map(|r| r.messages[0].content.clone()).collect()
}

#[tokio::test]
async fn a_positive_reaction_on_a_proposal_counts_as_a_yes() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    set_token(&app, &g.tony, "tok-tony").await;
    set_token(&app, &g.justin, "tok-justin").await;
    gemma(&app, |_| outing(json!([])));
    let proposal = app.send_text(&g.tony, g.conv, "Qui est chaud pour une bière demain soir ?").await;
    // said after the proposal: like for a quoted yes, Gemma reads up to the last message
    app.send_text(&g.gabou, g.conv, "Attends je regarde mon agenda").await;
    let cursor = app.cursor(&g.tony).await;
    react(&app, &g.justin, &proposal, "👍🏽").await;
    app.eventually("suggestion ready", || async { ready_count(&app).await == 1 }).await;

    let mine = suggestions_of(&app, &g.tony).await;
    assert_eq!(mine.len(), 1);
    assert_eq!(mine[0]["source_message_id"], proposal["id"]);
    assert_eq!(mine[0]["title"], "Bière");
    assert_eq!(mine[0]["yes_user_ids"], json!([g.justin.user_id]));
    assert!(suggestions_of(&app, &g.justin).await.is_empty());
    let pushes = diamond_pushes(&app, "tok-tony");
    assert_eq!(pushes.len(), 1);
    assert_eq!(pushes[0].alert.as_ref().unwrap().body, "💎 1 personne est chaude pour « Bière ». Créer le Bijou ?");
    assert!(diamond_pushes(&app, "tok-justin").is_empty());
    assert!(app.events_since(&g.tony, cursor).await.iter().any(|e| e["type"] == "bijou_suggestion.changed"));

    let prompts = detect_prompts(&app);
    assert_eq!(prompts.len(), 1);
    let user = &prompts[0];
    assert!(user.contains(&format!("Message cible : [seq {}]", proposal["seq"])), "{user}");
    assert!(user.contains("Attends je regarde mon agenda"), "{user}");
    assert!(user.contains("Ont aussi dit oui au message cible, par une réaction ou plus tard : Justin"), "{user}");
}

#[tokio::test]
async fn no_suggestion_from_a_reaction_on_a_non_proposal_your_own_an_old_one_another_emoji_or_an_agent() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    gemma(&app, |_| outing(json!([])));
    // not a proposal
    let news = app.send_text(&g.tony, g.conv, "J'ai fini mon rapport").await;
    react(&app, &g.justin, &news, "👍").await;
    let proposal = app.send_text(&g.tony, g.conv, "Ciné samedi ?").await;
    // Tony likes his own proposal
    react(&app, &g.tony, &proposal, "👍").await;
    // not a yes
    react(&app, &g.justin, &proposal, "😂").await;
    react(&app, &g.gabou, &proposal, "👎").await;
    // Justin's agent reacts for him
    let token = app.agent_token(&g.justin, true).await;
    app.tool_ok(&token, "react", json!({ "message_id": proposal["id"], "emoji": "🔥" })).await;
    // a proposal more than 24 hours old
    let old = app.send_text(&g.tony, g.conv, "Resto demain ?").await;
    sqlx::query("UPDATE messages SET created_at = now() - interval '25 hours' WHERE id = $1::uuid")
        .bind(old["id"].as_str().unwrap())
        .execute(&app.db)
        .await
        .unwrap();
    react(&app, &g.gabou, &old, "🙋").await;
    tokio::time::sleep(std::time::Duration::from_millis(400)).await;
    assert_eq!(detect_calls(&app), 0);
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions").fetch_one(&app.db).await.unwrap();
    assert_eq!(rows, 0);
}

#[tokio::test]
async fn a_later_reaction_adds_a_yes_without_asking_again() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    set_token(&app, &g.tony, "tok-tony").await;
    gemma(&app, |_| outing(json!([])));
    let proposal = app.send_text(&g.tony, g.conv, "Une bière ce soir ?").await;
    react(&app, &g.justin, &proposal, "👍").await;
    app.eventually("suggestion ready", || async { ready_count(&app).await == 1 }).await;

    let cursor = app.cursor(&g.tony).await;
    react(&app, &g.gabou, &proposal, "❤️").await;
    app.eventually("Gabou added", || async {
        let mine = suggestions_of(&app, &g.tony).await;
        mine.len() == 1 && mine[0]["yes_user_ids"].as_array().unwrap().len() == 2
    })
    .await;
    assert_eq!(suggestions_of(&app, &g.tony).await[0]["yes_user_ids"], json!([g.justin.user_id, g.gabou.user_id]));
    assert!(app.events_since(&g.tony, cursor).await.iter().any(|e| e["type"] == "bijou_suggestion.changed"));

    // Removing a reaction removes no one; another yes from Justin, by emoji or quote, adds nothing.
    let id = proposal["id"].as_str().unwrap();
    let resp = app.auth_delete(&g.justin, &format!("/messages/{id}/reactions/👍")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    react(&app, &g.justin, &proposal, "🔥").await;
    reply(&app, &g.justin, g.conv, "chaud", &proposal).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(suggestions_of(&app, &g.tony).await[0]["yes_user_ids"], json!([g.justin.user_id, g.gabou.user_id]));
    assert_eq!(detect_calls(&app), 1);
    assert_eq!(diamond_pushes(&app, "tok-tony").len(), 1);
}

// A poll (#247): its first vote by another member makes the candidate, Gemma says which answers mean yes, and their
// voters are the « chauds ».

const ANSWERS: [&str; 3] = ["Evidenntttttt", "Ptin j'peux pas en faitttt", "J'ai la chiassssse"];

/// The fake Gemma answers poll prompts with `answer`, and no other.
fn poll_gemma(app: &TestApp, answer: impl Fn() -> Value + Send + Sync + 'static) {
    app.ai.set_responder(move |req| {
        let poll = req.system.starts_with(DETECT_INTRO) && req.messages[0].content.contains("Sondage cible : [seq ");
        poll.then(|| Ok(answer().to_string()))
    });
}

fn poll_outing(yes_options: Value) -> Value {
    json!({ "is_outing": true, "title": "Ciné", "starts_at": tomorrow_evening(), "location": null, "yes_options": yes_options })
}

async fn create_poll(app: &TestApp, s: &Session, conv: Uuid, question: &str, anonymous: bool) -> Value {
    let poll = json!({ "question": question, "options": ANSWERS, "anonymous": anonymous });
    let resp = app
        .auth_post(s, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": Uuid::new_v4().to_string(), "kind": "poll", "poll": poll }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 201);
    resp.json().await.unwrap()
}

/// Votes for the answers at these indexes of `ANSWERS` (none takes the vote back).
async fn vote(app: &TestApp, s: &Session, poll: &Value, answers: &[usize]) {
    let ids: Vec<Value> = answers.iter().map(|&i| poll["poll"]["options"][i]["id"].clone()).collect();
    let resp = app
        .auth_put(s, &format!("/messages/{}/poll/votes", poll["id"].as_str().unwrap()))
        .json(&json!({ "option_ids": ids }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 200);
}

async fn abandoned_count(app: &TestApp) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions WHERE abandoned_at IS NOT NULL").fetch_one(&app.db).await.unwrap()
}

#[tokio::test]
async fn a_vote_for_a_yes_answer_suggests_a_bijou_with_its_voters() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    set_token(&app, &g.tony, "tok-tony").await;
    set_token(&app, &g.justin, "tok-justin").await;
    poll_gemma(&app, || poll_outing(json!([1])));
    let cursor = app.cursor(&g.tony).await;
    let poll = create_poll(&app, &g.tony, g.conv, "Ciné samedi soir ?", false).await;
    vote(&app, &g.justin, &poll, &[0]).await;
    app.eventually("suggestion ready", || async { ready_count(&app).await == 1 }).await;

    let mine = suggestions_of(&app, &g.tony).await;
    assert_eq!(mine.len(), 1);
    assert_eq!(mine[0]["source_message_id"], poll["id"]);
    assert_eq!(mine[0]["conversation_id"], g.conv.to_string());
    assert_eq!(mine[0]["title"], "Ciné");
    assert_eq!(mine[0]["yes_user_ids"], json!([g.justin.user_id]));
    assert!(suggestions_of(&app, &g.justin).await.is_empty());
    let pushes = diamond_pushes(&app, "tok-tony");
    assert_eq!(pushes.len(), 1);
    assert_eq!(pushes[0].alert.as_ref().unwrap().body, "💎 1 personne est chaude pour « Ciné ». Créer le Bijou ?");
    assert!(diamond_pushes(&app, "tok-justin").is_empty());
    assert!(app.events_since(&g.tony, cursor).await.iter().any(|e| e["type"] == "bijou_suggestion.changed"));
    let prompts = detect_prompts(&app);
    assert_eq!(prompts.len(), 1);
    let want = format!(
        "Sondage cible : [seq {}] Ciné samedi soir ?\nRéponses du sondage :\n1. Evidenntttttt\n2. Ptin j'peux pas en faitttt\n3. J'ai la chiassssse\n",
        poll["seq"]
    );
    assert!(prompts[0].contains(&want), "{}", prompts[0]);

    // A « no » answer and the author's own yes add no one.
    vote(&app, &g.gabou, &poll, &[2]).await;
    vote(&app, &g.tony, &poll, &[0]).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(suggestions_of(&app, &g.tony).await[0]["yes_user_ids"], json!([g.justin.user_id]));
    // A later yes vote joins; taking it back removes no one.
    vote(&app, &g.gabou, &poll, &[0]).await;
    app.eventually("Gabou added", || async { suggestions_of(&app, &g.tony).await[0]["yes_user_ids"].as_array().unwrap().len() == 2 }).await;
    vote(&app, &g.gabou, &poll, &[]).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(suggestions_of(&app, &g.tony).await[0]["yes_user_ids"], json!([g.justin.user_id, g.gabou.user_id]));
    assert_eq!(detect_calls(&app), 1);
    assert_eq!(diamond_pushes(&app, "tok-tony").len(), 1);
}

#[tokio::test]
async fn a_vote_for_a_no_answer_offers_nothing_until_a_yes_vote() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    set_token(&app, &g.tony, "tok-tony").await;
    poll_gemma(&app, || poll_outing(json!([1])));
    let poll = create_poll(&app, &g.tony, g.conv, "Ciné samedi soir ?", false).await;
    let cursor = app.cursor(&g.tony).await;
    vote(&app, &g.justin, &poll, &[2]).await;
    app.eventually("candidate read", || async { ready_count(&app).await == 1 }).await;
    assert!(suggestions_of(&app, &g.tony).await.is_empty());
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    assert!(diamond_pushes(&app, "tok-tony").is_empty());
    assert!(app.events_since(&g.tony, cursor).await.iter().all(|e| e["type"] != "bijou_suggestion.changed"));

    // The poll was asked about once: the first yes vote offers it.
    vote(&app, &g.gabou, &poll, &[0]).await;
    app.eventually("offered", || async { suggestions_of(&app, &g.tony).await.len() == 1 }).await;
    assert_eq!(suggestions_of(&app, &g.tony).await[0]["yes_user_ids"], json!([g.gabou.user_id]));
    app.eventually("notice sent", || async { diamond_pushes(&app, "tok-tony").len() == 1 }).await;
    assert_eq!(diamond_pushes(&app, "tok-tony")[0].alert.as_ref().unwrap().body, "💎 1 personne est chaude pour « Ciné ». Créer le Bijou ?");
    assert!(app.events_since(&g.tony, cursor).await.iter().any(|e| e["type"] == "bijou_suggestion.changed"));
    assert_eq!(detect_calls(&app), 1);
}

#[tokio::test]
async fn no_suggestion_from_an_anonymous_old_or_plain_poll_nor_the_authors_vote() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    poll_gemma(&app, || poll_outing(json!([1])));
    let anonymous = create_poll(&app, &g.tony, g.conv, "Ciné samedi soir ?", true).await;
    vote(&app, &g.justin, &anonymous, &[0]).await;
    let own = create_poll(&app, &g.tony, g.conv, "Resto demain ?", false).await;
    vote(&app, &g.tony, &own, &[0]).await;
    // neither a « ? » nor a moment
    let plain = create_poll(&app, &g.tony, g.conv, "Pizza ou sushis", false).await;
    vote(&app, &g.justin, &plain, &[0]).await;
    let old = create_poll(&app, &g.tony, g.conv, "Footing dimanche ?", false).await;
    sqlx::query("UPDATE messages SET created_at = now() - interval '25 hours' WHERE id = $1::uuid")
        .bind(old["id"].as_str().unwrap())
        .execute(&app.db)
        .await
        .unwrap();
    vote(&app, &g.justin, &old, &[0]).await;
    tokio::time::sleep(std::time::Duration::from_millis(400)).await;
    assert_eq!(detect_calls(&app), 0);
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions").fetch_one(&app.db).await.unwrap();
    assert_eq!(rows, 0);
}

#[tokio::test]
async fn a_poll_read_as_no_outing_or_without_a_yes_answer_is_dropped() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    poll_gemma(&app, || json!({ "is_outing": false, "title": "", "starts_at": null, "location": null, "yes_options": [] }));
    let poll = create_poll(&app, &g.tony, g.conv, "Vous préférez quoi ?", false).await;
    vote(&app, &g.justin, &poll, &[0]).await;
    app.eventually("abandoned", || async { abandoned_count(&app).await == 1 }).await;
    poll_gemma(&app, || poll_outing(json!([])));
    let poll = create_poll(&app, &g.tony, g.conv, "Ciné demain ?", false).await;
    vote(&app, &g.justin, &poll, &[0]).await;
    app.eventually("abandoned again", || async { abandoned_count(&app).await == 2 }).await;
    assert_eq!(ready_count(&app).await, 0);
    assert!(suggestions_of(&app, &g.tony).await.is_empty());
}

#[tokio::test]
async fn a_busy_tower_retries_a_poll_and_counts_the_votes_cast_meanwhile() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    poll_gemma(&app, || poll_outing(json!([1])));
    app.ai.set_idle_busy(true);
    let poll = create_poll(&app, &g.tony, g.conv, "Ciné samedi soir ?", false).await;
    vote(&app, &g.justin, &poll, &[0]).await;
    app.eventually("first try turned away", || async { app.ai.busy_refusals() == 1 }).await;
    vote(&app, &g.gabou, &poll, &[0]).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    assert_eq!(app.ai.busy_refusals(), 1, "a later vote never asks again");
    app.ai.set_idle_busy(false);
    assert_eq!(suggestions::retry_pending(&app.state).await.unwrap(), 1);
    assert_eq!(suggestions_of(&app, &g.tony).await[0]["yes_user_ids"], json!([g.justin.user_id, g.gabou.user_id]));
    assert_eq!(detect_calls(&app), 1);
}

#[tokio::test]
async fn a_voter_who_left_before_the_reading_is_not_keen() {
    let app = TestApp::spawn().await;
    let g = group(&app).await;
    poll_gemma(&app, || poll_outing(json!([1])));
    app.ai.set_idle_busy(true);
    let poll = create_poll(&app, &g.tony, g.conv, "Ciné samedi soir ?", false).await;
    vote(&app, &g.justin, &poll, &[0]).await;
    app.eventually("first try turned away", || async { app.ai.busy_refusals() == 1 }).await;
    vote(&app, &g.gabou, &poll, &[0]).await;
    // Justin leaves the group: his vote stays on the poll, but he is not offered as a guest.
    let resp = app.auth_delete(&g.justin, &format!("/conversations/{}/members/{}", g.conv, g.justin.user_id)).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    app.ai.set_idle_busy(false);
    assert_eq!(suggestions::retry_pending(&app.state).await.unwrap(), 1);
    assert_eq!(suggestions_of(&app, &g.tony).await[0]["yes_user_ids"], json!([g.gabou.user_id]));
}

#[tokio::test]
async fn no_suggestion_in_the_discussion_of_a_bijou() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    gemma(&app, |target| outing(json!([target + 1])));
    let starts = (OffsetDateTime::now_utc() + Duration::days(3)).format(&Rfc3339).unwrap();
    let resp = app
        .auth_post(&tony, "/bijoux")
        .json(&json!({ "client_id": Uuid::new_v4().to_string(), "title": "Les 30 ans de Rob", "starts_at": starts, "invite_user_ids": [justin.user_id] }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 201);
    let bijou: Value = resp.json().await.unwrap();
    let conv: Uuid = bijou["conversation_id"].as_str().unwrap().parse().unwrap();
    let going = app.auth_put(&justin, &format!("/bijoux/{}/response", bijou["id"].as_str().unwrap())).json(&json!({ "status": "going" }));
    assert!(going.send().await.unwrap().status().is_success());

    let proposal = app.send_text(&tony, conv, "Qui est chaud pour une bière avant ?").await;
    reply(&app, &justin, conv, "chaud", &proposal).await;
    react(&app, &justin, &proposal, "👍").await;
    tokio::time::sleep(std::time::Duration::from_millis(400)).await;
    assert_eq!(detect_calls(&app), 0);
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_suggestions").fetch_one(&app.db).await.unwrap();
    assert_eq!(rows, 0);
}
