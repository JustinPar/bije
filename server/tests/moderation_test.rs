//! Report a message, block a person, terms of use, and the operator's commands (#3,
//! `docs/superpowers/specs/2026-12-26-report-block-design.md`).
mod common;

use bijsender::moderation::{delete_message_command, moderation_group_command, remove_user_command, reports_command};
use common::{assert_error, Session, TestApp, BOT_ID};
use serde_json::{json, Value};
use uuid::Uuid;

const SYSTEM_ID: &str = "00000000-0000-4000-8000-000000000100";

async fn settings(app: &TestApp, s: &Session) -> Value {
    app.auth_get(s, "/settings").send().await.unwrap().json().await.unwrap()
}

async fn report(app: &TestApp, s: &Session, message: &str, reason: Value) -> reqwest::Response {
    app.auth_post(s, &format!("/messages/{message}/report")).json(&json!({ "reason": reason })).send().await.unwrap()
}

async fn block(app: &TestApp, s: &Session, user: Uuid) -> reqwest::Response {
    app.auth_put(s, &format!("/users/{user}/block")).send().await.unwrap()
}

async fn send(app: &TestApp, s: &Session, conv: Uuid, body: &str) -> reqwest::Response {
    app.auth_post(s, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": Uuid::new_v4().to_string(), "kind": "text", "body": body }))
        .send()
        .await
        .unwrap()
}

/// bije_app's messages in `conv`, as `reader` sees them.
async fn system_bodies(app: &TestApp, reader: &Session, conv: Uuid) -> Vec<String> {
    app.messages(reader, conv)
        .await
        .into_iter()
        .filter(|m| m["author_id"] == SYSTEM_ID)
        .map(|m| m["body"].as_str().unwrap().to_string())
        .collect()
}

#[tokio::test]
async fn sign_up_records_the_terms_only_when_accepted() {
    let app = TestApp::spawn().await;
    let old_app = app.register("Alice").await;
    assert_eq!(settings(&app, &old_app).await["terms_accepted"], false, "an older app sends no field");

    let code = app.create_invite(1).await;
    let resp = app.post("/auth/register")
        .json(&json!({ "invite_code": code, "display_name": "Bob", "password": "correct horse", "accepted_terms": true }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let token = resp.json::<Value>().await.unwrap()["token"].as_str().unwrap().to_string();
    let bob: Value = app.get("/settings").bearer_auth(&token).send().await.unwrap().json().await.unwrap();
    assert_eq!(bob["terms_accepted"], true);
    assert_eq!(bob["blocked_user_ids"], json!([]));

    let code = app.create_invite(1).await;
    let resp = app.post("/auth/web/register")
        .json(&json!({ "invite_code": code, "display_name": "Carol", "password": "correct horse", "accepted_terms": false }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 201);
}

#[tokio::test]
async fn accepting_the_terms_once_tells_my_other_devices() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let c0 = app.cursor(&alice).await;
    let resp = app.auth_put(&alice, "/users/me/terms").send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(settings(&app, &alice).await["terms_accepted"], true);
    let changed = app.events_since(&alice, c0).await.into_iter().filter(|e| e["type"] == "settings.changed").count();
    assert_eq!(changed, 1);

    let c1 = app.cursor(&alice).await;
    assert_eq!(app.auth_put(&alice, "/users/me/terms").send().await.unwrap().status(), 204, "idempotent");
    assert!(app.events_since(&alice, c1).await.iter().all(|e| e["type"] != "settings.changed"));
}

#[tokio::test]
async fn a_report_goes_to_the_moderation_group_once() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let lea = app.register("Léa").await;
    let max = app.register("Max").await;
    let cousins = app.create_group(&lea, "Les cousins", &[max.user_id]).await;
    let moderation = app.create_group(&alice, "Modération", &[]).await;
    assert_eq!(
        moderation_group_command(&app.db, Some("modération")).await.unwrap(),
        format!("Modération : groupe « Modération » ({moderation})")
    );
    let message = app.send_text(&max, cousins, "un message vraiment déplacé").await;
    let id = message["id"].as_str().unwrap();

    assert_eq!(report(&app, &lea, id, json!("insulte")).await.status(), 204);
    let posted = system_bodies(&app, &alice, moderation).await;
    assert_eq!(posted, vec![format!(
        "🚩 Signalement\u{a0}: Léa signale un message de Max dans «\u{a0}Les cousins\u{a0}»\u{a0}: «\u{a0}un message vraiment déplacé\u{a0}» \
         (raison\u{a0}: «\u{a0}insulte\u{a0}»). Message n°\u{a0}{id}."
    )]);

    // Again: still one report, its reason replaced, nothing posted again.
    assert_eq!(report(&app, &lea, id, Value::Null).await.status(), 204);
    let rows: Vec<(Option<String>,)> = sqlx::query_as("SELECT reason FROM reports").fetch_all(&app.db).await.unwrap();
    assert_eq!(rows, vec![(None,)]);
    assert_eq!(system_bodies(&app, &alice, moderation).await.len(), 1);
    // The message stays as it is.
    let kept = app.messages(&lea, cousins).await;
    assert!(kept.iter().any(|m| m["id"] == id && m["deleted_at"].is_null()));
}

#[tokio::test]
async fn without_a_moderation_group_the_report_is_only_kept_never_sent_to_the_alert_group() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    let photo = app.insert_media(bob.user_id).await;
    let resp = app.auth_post(&bob, &format!("/conversations/{direct}/messages"))
        .json(&json!({ "client_id": "p1", "kind": "image", "media_id": photo, "body": "regarde ça" }))
        .send().await.unwrap();
    let photo_message: Value = resp.json().await.unwrap();
    let text = app.send_text(&bob, direct, "salut").await;

    // The disk alert's group may hold other people: it never gets a report.
    let tech = app.create_group(&alice, "Tech", &[]).await;
    bijsender::disk_alert::alert_group_command(&app.db, Some("Tech")).await.unwrap();
    assert_eq!(report(&app, &alice, text["id"].as_str().unwrap(), Value::Null).await.status(), 204);
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM reports").fetch_one(&app.db).await.unwrap();
    assert_eq!(count, 1);
    assert!(system_bodies(&app, &alice, tech).await.is_empty());

    let moderation = app.create_group(&alice, "Modération", &[]).await;
    moderation_group_command(&app.db, Some("Modération")).await.unwrap();
    assert_eq!(report(&app, &alice, photo_message["id"].as_str().unwrap(), json!("  ")).await.status(), 204);
    let posted = system_bodies(&app, &alice, moderation).await;
    assert_eq!(posted.len(), 1);
    assert!(
        posted[0].contains("Alice signale un message de Bob dans leur conversation à deux\u{a0}: une photo avec la légende «\u{a0}regarde ça\u{a0}». Message"),
        "{}",
        posted[0]
    );
}

#[tokio::test]
async fn system_lines_my_own_messages_and_strangers_cannot_report() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    let mine = app.send_text(&alice, group, "coucou").await;
    let mine = mine["id"].as_str().unwrap();
    assert_error(report(&app, &alice, mine, Value::Null).await, 400, "bad_request").await;
    assert_error(report(&app, &carol, mine, Value::Null).await, 403, "not_member").await;
    assert_error(report(&app, &bob, mine, json!("x".repeat(501))).await, 400, "bad_request").await;
    let dave = app.register("Dave").await;
    let resp = app.auth_post(&alice, &format!("/conversations/{group}/members")).json(&json!({ "user_id": dave.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let system = app.messages(&bob, group).await.into_iter().find(|m| m["kind"] == "system").expect("a join line");
    assert_error(report(&app, &bob, system["id"].as_str().unwrap(), Value::Null).await, 400, "bad_request").await;
    assert_error(report(&app, &bob, &Uuid::new_v4().to_string(), Value::Null).await, 404, "not_found").await;
}

#[tokio::test]
async fn blocking_closes_the_direct_conversation_both_ways() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    let hello = app.send_text(&bob, direct, "salut").await;
    let c0 = app.cursor(&alice).await;

    assert_eq!(block(&app, &alice, bob.user_id).await.status(), 204);
    assert_eq!(block(&app, &alice, bob.user_id).await.status(), 204, "idempotent");
    assert_eq!(settings(&app, &alice).await["blocked_user_ids"], json!([bob.user_id]));
    assert_eq!(settings(&app, &bob).await["blocked_user_ids"], json!([]), "never shown to them");
    let changed = app.events_since(&alice, c0).await.into_iter().filter(|e| e["type"] == "settings.changed").count();
    assert_eq!(changed, 1);

    assert_error(send(&app, &alice, direct, "tu es là ?").await, 403, "blocked").await;
    assert_error(send(&app, &bob, direct, "tu es là ?").await, 403, "blocked").await;
    let react = |s: &Session| app.auth_put(s, &format!("/messages/{}/reactions/%F0%9F%91%8D", hello["id"].as_str().unwrap())).send();
    assert_error(react(&bob).await.unwrap(), 403, "blocked").await;
    assert_error(react(&alice).await.unwrap(), 403, "blocked").await;
    // The conversation is still found, and its history stays.
    assert_eq!(app.create_direct(&bob, alice.user_id).await, direct);
    assert_eq!(app.messages(&alice, direct).await.len(), 1);

    assert_eq!(app.auth_delete(&alice, &format!("/users/{}/block", bob.user_id)).send().await.unwrap().status(), 204);
    assert_eq!(settings(&app, &alice).await["blocked_user_ids"], json!([]));
    assert_eq!(send(&app, &bob, direct, "re").await.status(), 201);
}

#[tokio::test]
async fn only_another_person_can_be_blocked() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    assert_error(block(&app, &alice, alice.user_id).await, 400, "bad_request").await;
    assert_error(block(&app, &alice, BOT_ID.parse().unwrap()).await, 400, "bad_request").await;
    assert_error(block(&app, &alice, SYSTEM_ID.parse().unwrap()).await, 400, "bad_request").await;
    assert_error(block(&app, &alice, Uuid::new_v4()).await, 404, "not_found").await;
}

#[tokio::test]
async fn in_a_group_nothing_changes_but_the_blocker_gets_no_push() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    for (s, t) in [(&alice, "tok-alice"), (&carol, "tok-carol")] {
        let resp = app.auth_post(s, "/devices/push-token").json(&json!({ "apns_token": t })).send().await.unwrap();
        assert_eq!(resp.status(), 204);
    }
    let group = app.create_group(&alice, "Famille", &[bob.user_id, carol.user_id]).await;
    block(&app, &alice, bob.user_id).await;

    let message = app.send_text(&bob, group, "Alice tu viens ?").await;
    app.push.wait_for(1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    let tokens: Vec<String> = app.push.sent().into_iter().map(|n| n.device_token).collect();
    assert_eq!(tokens, vec!["tok-carol".to_string()], "not even for the mention");
    // Alice still receives the message and may react and answer in the group.
    assert!(app.messages(&alice, group).await.iter().any(|m| m["id"] == message["id"]));
    let resp = app.auth_put(&alice, &format!("/messages/{}/reactions/%F0%9F%91%8D", message["id"].as_str().unwrap())).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(send(&app, &bob, group, "ok").await.status(), 201);
}

#[tokio::test]
async fn someone_i_blocked_cannot_add_me_to_a_group() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    block(&app, &alice, bob.user_id).await;

    let resp = app.auth_post(&bob, "/conversations")
        .json(&json!({ "kind": "group", "title": "Soirée", "member_ids": [alice.user_id, carol.user_id] }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let created: Value = resp.json().await.unwrap();
    assert_eq!(created["skipped_member_ids"], json!([alice.user_id]));
    let members: Vec<&str> = created["members"].as_array().unwrap().iter().map(|m| m["user_id"].as_str().unwrap()).collect();
    assert!(!members.contains(&alice.user_id.to_string().as_str()));
    assert!(members.contains(&carol.user_id.to_string().as_str()));

    let group: Uuid = created["conversation"]["id"].as_str().unwrap().parse().unwrap();
    let resp = app.auth_post(&bob, &format!("/conversations/{group}/members")).json(&json!({ "user_id": alice.user_id })).send().await.unwrap();
    assert_error(resp, 403, "blocked").await;
    // The other way round still works: Alice may add Bob to her group.
    let mine = app.create_group(&alice, "Chez Alice", &[]).await;
    let resp = app.auth_post(&alice, &format!("/conversations/{mine}/members")).json(&json!({ "user_id": bob.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    // Without a block, nothing is skipped.
    let resp = app.auth_post(&carol, "/conversations")
        .json(&json!({ "kind": "group", "title": "Libre", "member_ids": [alice.user_id] }))
        .send().await.unwrap();
    assert_eq!(resp.json::<Value>().await.unwrap()["skipped_member_ids"], json!([]));
}

#[tokio::test]
async fn the_operator_lists_reports_removes_a_message_and_a_user() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let lea = app.register("Léa").await;
    let max = app.register("Max").await;
    let cousins = app.create_group(&lea, "Les cousins", &[max.user_id]).await;
    let moderation = app.create_group(&alice, "Modération", &[]).await;
    moderation_group_command(&app.db, Some("Modération")).await.unwrap();
    assert_eq!(reports_command(&app.db).await.unwrap(), "Aucun signalement en attente.");

    let first = app.send_text(&max, cousins, "premier").await;
    let second = app.send_text(&max, cousins, "second").await;
    let first_id: Uuid = first["id"].as_str().unwrap().parse().unwrap();
    let second_id: Uuid = second["id"].as_str().unwrap().parse().unwrap();
    report(&app, &lea, &first_id.to_string(), json!("spam")).await;
    report(&app, &lea, &second_id.to_string(), Value::Null).await;

    let listed = reports_command(&app.db).await.unwrap();
    let lines: Vec<&str> = listed.lines().collect();
    assert_eq!(lines.len(), 2, "{listed}");
    assert!(lines[0].contains("Léa signale Max dans «\u{a0}Les cousins\u{a0}»\u{a0}: «\u{a0}premier\u{a0}» (raison\u{a0}: «\u{a0}spam\u{a0}»)"), "{listed}");
    assert!(lines[0].ends_with(&format!("message {first_id}")));
    assert!(lines[1].contains("«\u{a0}second\u{a0}»"));

    let out = delete_message_command(&app.state, first_id).await.unwrap();
    assert_eq!(out, format!("✅ Message n°\u{a0}{first_id} retiré. Signalements traités\u{a0}: 1."));
    let gone = app.messages(&lea, cousins).await.into_iter().find(|m| m["id"] == first["id"]).unwrap();
    assert!(!gone["deleted_at"].is_null());
    assert_eq!(gone["body"], "");
    assert_eq!(reports_command(&app.db).await.unwrap().lines().count(), 1);

    let out = remove_user_command(&app.state, "max").await.unwrap();
    assert_eq!(out, "✅ Compte de Max supprimé. Signalements traités\u{a0}: 1.");
    assert_eq!(reports_command(&app.db).await.unwrap(), "Aucun signalement en attente.");
    let deleted: (String, bool) = sqlx::query_as("SELECT display_name, deleted_at IS NOT NULL FROM users WHERE id = $1")
        .bind(max.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(deleted, ("Compte supprimé".to_string(), true));
    assert_eq!(app.auth_get(&max, "/settings").send().await.unwrap().status(), 401, "its devices are signed out");

    let confirmations: Vec<String> = system_bodies(&app, &alice, moderation).await.into_iter().filter(|b| b.starts_with('✅')).collect();
    assert_eq!(confirmations, vec![format!("✅ Message n°\u{a0}{first_id} retiré."), "✅ Compte de Max supprimé.".to_string()]);
    assert!(remove_user_command(&app.state, "personne").await.is_err());
    assert!(delete_message_command(&app.state, Uuid::new_v4()).await.is_err());
}

async fn schedule(app: &TestApp, s: &Session, conv: Uuid, text: &str) -> reqwest::Response {
    app.auth_post(s, &format!("/conversations/{conv}/reminders"))
        .json(&json!({ "client_id": Uuid::new_v4().to_string(), "text": text }))
        .send()
        .await
        .unwrap()
}

async fn due_now(app: &TestApp) {
    sqlx::query("UPDATE reminders SET due_at = now() - interval '1 minute'").execute(&app.db).await.unwrap();
}

async fn push_token(app: &TestApp, s: &Session, token: &str) {
    let resp = app.auth_post(s, "/devices/push-token").json(&json!({ "apns_token": token })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
}

#[tokio::test]
async fn a_blocked_direct_conversation_gets_no_reminder() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    assert_eq!(schedule(&app, &bob, direct, "/rappel demain Appeler Alice").await.status(), 201);
    let quoted = app.send_text(&bob, direct, "/rappelatous demain On se voit ?").await;
    assert!(!quoted["remind_at"].is_null());
    block(&app, &alice, bob.user_id).await;

    // Neither of us may schedule a shared one; a personal one goes to my own conversation.
    assert_error(schedule(&app, &bob, direct, "/rappel demain Encore").await, 403, "blocked").await;
    assert_error(schedule(&app, &alice, direct, "/rappel demain Encore").await, 403, "blocked").await;
    assert_eq!(schedule(&app, &alice, direct, "/rappelperso demain Penser à Bob").await.status(), 201);

    sqlx::query("UPDATE reminders SET due_at = now() - interval '1 minute' WHERE author_id = $1").bind(bob.user_id).execute(&app.db).await.unwrap();
    assert_eq!(bijsender::commands::remind::fire_due(&app.state).await.unwrap(), 0);
    assert!(system_bodies(&app, &alice, direct).await.is_empty(), "neither reminder is posted");
    let pending: i64 = sqlx::query_scalar("SELECT count(*) FROM reminders WHERE sent_at IS NULL AND author_id = $1")
        .bind(bob.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(pending, 0, "both are done with");
    let message = app.messages(&bob, direct).await.into_iter().find(|m| m["id"] == quoted["id"]).unwrap();
    assert!(message["remind_at"].is_null(), "the quoted message loses its mark");
}

#[tokio::test]
async fn in_a_group_a_reminder_for_someone_i_blocked_is_not_pushed_to_me() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    push_token(&app, &alice, "tok-alice").await;
    push_token(&app, &carol, "tok-carol").await;
    let group = app.create_group(&alice, "Famille", &[bob.user_id, carol.user_id]).await;
    block(&app, &alice, bob.user_id).await;

    assert_eq!(schedule(&app, &bob, group, "/rappel demain Le gâteau").await.status(), 201);
    due_now(&app).await;
    assert_eq!(bijsender::commands::remind::fire_due(&app.state).await.unwrap(), 1);
    assert_eq!(system_bodies(&app, &alice, group).await, vec!["⏰ Rappel de Bob : Le gâteau".to_string()], "posted for everyone");
    app.push.wait_for(1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    let tokens: Vec<String> = app.push.sent().into_iter().map(|n| n.device_token).collect();
    assert_eq!(tokens, vec!["tok-carol".to_string()]);
}

#[tokio::test]
async fn a_bijou_card_is_not_shared_in_a_blocked_direct_conversation() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    block(&app, &alice, bob.user_id).await;
    let draft = || json!({ "client_id": Uuid::new_v4().to_string(), "title": "Fête", "starts_at": in_days(3) });

    let mut with_origin = draft();
    with_origin["origin_conversation_id"] = json!(direct);
    assert_error(app.auth_post(&bob, "/bijoux").json(&with_origin).send().await.unwrap(), 403, "blocked").await;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM bijoux").fetch_one(&app.db).await.unwrap();
    assert_eq!(count, 0, "nothing is created");

    let resp = app.auth_post(&bob, "/bijoux").json(&draft()).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let bijou: Value = resp.json().await.unwrap();
    let resp = app.auth_post(&bob, &format!("/bijoux/{}/share", bijou["id"].as_str().unwrap()))
        .json(&json!({ "conversation_id": direct, "client_id": Uuid::new_v4().to_string() }))
        .send().await.unwrap();
    assert_error(resp, 403, "blocked").await;
    assert!(app.messages(&alice, direct).await.is_empty());
}

fn in_days(d: i64) -> String {
    use time::format_description::well_known::Rfc3339;
    let t = time::OffsetDateTime::now_utc() + time::Duration::days(d);
    t.replace_nanosecond(0).unwrap().format(&Rfc3339).unwrap()
}

fn invited_ids(bijou: &Value) -> Vec<String> {
    bijou["responses"].as_array().unwrap().iter().filter(|r| r["status"] == "invited").map(|r| r["user_id"].as_str().unwrap().to_string()).collect()
}

#[tokio::test]
async fn bijou_invitations_skip_who_blocked_me_silently() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let dave = app.register("Dave").await;
    push_token(&app, &alice, "tok-alice").await;
    block(&app, &alice, bob.user_id).await;

    // At creation.
    let resp = app.auth_post(&bob, "/bijoux")
        .json(&json!({ "client_id": "b1", "title": "Fête", "starts_at": in_days(3), "invite_user_ids": [alice.user_id, carol.user_id] }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let bijou: Value = resp.json().await.unwrap();
    assert_eq!(invited_ids(&bijou), vec![carol.user_id.to_string()]);
    let id = bijou["id"].as_str().unwrap();

    // By the invitations route: 200, Alice left out.
    let resp = app.auth_post(&bob, &format!("/bijoux/{id}/invitations")).json(&json!({ "user_ids": [alice.user_id, dave.user_id] })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let after: Value = resp.json().await.unwrap();
    let mut invited = invited_ids(&after);
    invited.sort();
    let mut want = vec![carol.user_id.to_string(), dave.user_id.to_string()];
    want.sort();
    assert_eq!(invited, want);

    // By sharing in a group with `invite_members`.
    let erin = app.register("Erin").await;
    // Alice may still add Bob to her group.
    let group = app.create_group(&alice, "Potes", &[bob.user_id, erin.user_id]).await;
    let resp = app.auth_post(&bob, &format!("/bijoux/{id}/share"))
        .json(&json!({ "conversation_id": group, "client_id": "s1", "invite_members": true }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let seen: Value = app.auth_get(&bob, &format!("/bijoux/{id}")).send().await.unwrap().json().await.unwrap();
    let invited = invited_ids(&seen);
    assert!(invited.contains(&erin.user_id.to_string()));
    assert!(!invited.contains(&alice.user_id.to_string()));
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().iter().all(|n| n.device_token != "tok-alice"), "no push either");
}

#[tokio::test]
async fn editing_and_voting_are_closed_in_a_blocked_direct_conversation() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let direct = app.create_direct(&alice, bob.user_id).await;
    let text = app.send_text(&bob, direct, "salut").await;
    let resp = app.auth_post(&bob, &format!("/conversations/{direct}/messages"))
        .json(&json!({ "client_id": "poll", "kind": "poll", "poll": { "question": "Où ?", "options": ["Ici", "Là"], "allow_add": true } }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let poll: Value = resp.json().await.unwrap();
    let option = poll["poll"]["options"][0]["id"].clone();
    let poll_id = poll["id"].as_str().unwrap();
    let vote = |s: &Session, options: Value| app.auth_put(s, &format!("/messages/{poll_id}/poll/votes")).json(&json!({ "option_ids": options })).send();
    assert_eq!(vote(&alice, json!([option])).await.unwrap().status(), 200);
    block(&app, &alice, bob.user_id).await;

    let edit = app.auth_patch(&bob, &format!("/messages/{}", text["id"].as_str().unwrap())).json(&json!({ "body": "insulte" })).send().await.unwrap();
    assert_error(edit, 403, "blocked").await;
    assert_error(vote(&bob, json!([option])).await.unwrap(), 403, "blocked").await;
    let add = app.auth_post(&alice, &format!("/messages/{poll_id}/poll/options")).json(&json!({ "text": "Ailleurs" })).send().await.unwrap();
    assert_error(add, 403, "blocked").await;
    // Taking a vote back stays possible, as removing a reaction.
    assert_eq!(vote(&alice, json!([])).await.unwrap().status(), 200);
}

#[tokio::test]
async fn adding_someone_who_blocked_me_to_a_bijou_tells_it_only_to_who_may_invite() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let resp = app.auth_post(&bob, "/bijoux")
        .json(&json!({ "client_id": "b1", "title": "Fête", "starts_at": in_days(3), "invite_user_ids": [carol.user_id] }))
        .send().await.unwrap();
    let bijou: Value = resp.json().await.unwrap();
    let resp = app.auth_put(&carol, &format!("/bijoux/{}/response", bijou["id"].as_str().unwrap())).json(&json!({ "status": "going" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let discussion = bijou["conversation_id"].as_str().unwrap();
    block(&app, &alice, bob.user_id).await;
    block(&app, &alice, carol.user_id).await;

    let add = |s: &Session| app.auth_post(s, &format!("/conversations/{discussion}/members")).json(&json!({ "user_id": alice.user_id })).send();
    // Carol, a guest, may not invite: she learns nothing of the block.
    assert_error(add(&carol).await.unwrap(), 403, "forbidden").await;
    assert_error(add(&bob).await.unwrap(), 403, "blocked").await;
}

#[tokio::test]
async fn a_deleted_account_cannot_be_blocked_but_can_be_unblocked() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    block(&app, &alice, carol.user_id).await;
    remove_user_command(&app.state, "Bob").await.unwrap();
    remove_user_command(&app.state, "Carol").await.unwrap();
    assert_error(block(&app, &alice, bob.user_id).await, 400, "bad_request").await;
    assert_eq!(app.auth_delete(&alice, &format!("/users/{}/block", carol.user_id)).send().await.unwrap().status(), 204);
    assert_eq!(settings(&app, &alice).await["blocked_user_ids"], json!([]));
}

#[tokio::test]
async fn a_command_whose_confirmation_cannot_be_posted_still_succeeds() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let max = app.register("Max").await;
    let group = app.create_group(&alice, "Famille", &[max.user_id]).await;
    app.create_group(&alice, "Modération", &[]).await;
    moderation_group_command(&app.db, Some("Modération")).await.unwrap();
    sqlx::query(
        "CREATE FUNCTION refuse_confirmation() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'refused'; END $$",
    ).execute(&app.db).await.unwrap();
    sqlx::query(
        "CREATE TRIGGER refuse_confirmation BEFORE INSERT ON messages FOR EACH ROW
         WHEN (NEW.body LIKE '✅%') EXECUTE FUNCTION refuse_confirmation()",
    ).execute(&app.db).await.unwrap();
    let message = app.send_text(&max, group, "déplacé").await;
    let id: Uuid = message["id"].as_str().unwrap().parse().unwrap();
    assert!(delete_message_command(&app.state, id).await.unwrap().starts_with("✅ Message"));
    assert!(remove_user_command(&app.state, "Max").await.unwrap().starts_with("✅ Compte de Max"));
}
