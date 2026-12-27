//! Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md).

mod common;

use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use time::{format_description::well_known::Rfc3339, Duration, OffsetDateTime};
use uuid::Uuid;

#[tokio::test]
async fn conversations_and_messages_carry_empty_bijou_fields() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let sent = app.send_text(&lea, group, "salut").await;
    assert!(sent["bijou"].is_null());
    let snap = app.sync_from(&lea, 0).await;
    let conv = snap["snapshot"]["conversations"].as_array().unwrap().iter().find(|c| c["id"] == group.to_string()).unwrap().clone();
    assert!(conv.get("bijou_id").is_some_and(Value::is_null));
}

const IA: &str = "00000000-0000-4000-8000-000000000001";
const BIJE_APP: &str = "00000000-0000-4000-8000-000000000100";

/// Now plus `d` days, on the hour, as RFC 3339.
fn in_days(d: i64) -> String {
    let t = OffsetDateTime::now_utc() + Duration::days(d);
    let t = t.replace_minute(0).unwrap().replace_second(0).unwrap().replace_nanosecond(0).unwrap();
    t.format(&Rfc3339).unwrap()
}

fn draft(title: &str) -> Value {
    json!({ "client_id": Uuid::new_v4().to_string(), "title": title, "starts_at": in_days(3) })
}

async fn create_bijou(app: &TestApp, s: &Session, body: Value) -> Value {
    let resp = app.auth_post(s, "/bijoux").json(&body).send().await.unwrap();
    assert_eq!(resp.status(), 201, "create bijou failed");
    resp.json().await.unwrap()
}

fn with(mut body: Value, extra: Value) -> Value {
    for (k, v) in extra.as_object().unwrap() {
        body[k] = v.clone();
    }
    body
}

fn response_of(bijou: &Value, user: Uuid) -> Option<&Value> {
    bijou["responses"].as_array().unwrap().iter().find(|r| r["user_id"] == user.to_string())
}

async fn list(app: &TestApp, s: &Session, query: &str) -> Value {
    let resp = app.auth_get(s, &format!("/bijoux{query}")).send().await.unwrap();
    assert_eq!(resp.status(), 200, "list bijoux failed");
    resp.json().await.unwrap()
}

fn ids(page: &Value) -> Vec<String> {
    page["bijoux"].as_array().unwrap().iter().map(|b| b["id"].as_str().unwrap().to_string()).collect()
}

#[tokio::test]
async fn creating_a_bijou_makes_its_discussion_and_the_creator_goes() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let since = app.cursor(&tony).await;
    let body = with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }));
    let b = create_bijou(&app, &tony, body.clone()).await;
    let events = app.events_since(&tony, since).await;
    let last = events.iter().rev().find(|e| e["type"] == "conversation.updated").unwrap();
    assert_eq!(last["payload"]["conversation"]["bijou_id"], b["id"], "the discussion is announced with its Bijou");
    assert_eq!(b["my_status"], "going");
    assert_eq!(b["owner_id"], tony.user_id.to_string());
    assert_eq!(b["organizer_ids"], json!([tony.user_id]));
    assert_eq!(b["counts"], json!({ "going": 1, "maybe": 0, "invited": 1 }));
    assert_eq!(b["visibility"], "private");
    assert_eq!(b["guests_can_invite"], false);
    assert!(b["cancelled_at"].is_null() && b["banner"].is_null() && b["origin_conversation_id"].is_null());
    let j = response_of(&b, justin.user_id).unwrap();
    assert_eq!((j["status"].as_str(), j["invited_by"].as_str()), (Some("invited"), Some(tony.user_id.to_string().as_str())));
    assert_eq!(response_of(&b, tony.user_id).unwrap()["status"], "going");

    let conv_id = b["conversation_id"].as_str().unwrap().to_string();
    let snap = app.sync_from(&tony, 0).await;
    let conv = snap["snapshot"]["conversations"].as_array().unwrap().iter().find(|c| c["id"] == conv_id.as_str()).unwrap().clone();
    assert_eq!(conv["kind"], "group");
    assert_eq!(conv["title"], "Les 30 ans de Rob");
    assert_eq!(conv["bijou_id"], b["id"]);
    assert_eq!(conv["new_member_role"], "member");
    assert_eq!(conv["visibility"], "private");
    assert_eq!(conv["owner_user_id"], tony.user_id.to_string());
    let mut members: Vec<(String, String)> = snap["snapshot"]["members"].as_array().unwrap().iter()
        .filter(|m| m["conversation_id"] == conv_id.as_str())
        .map(|m| (m["user_id"].as_str().unwrap().to_string(), m["role"].as_str().unwrap().to_string()))
        .collect();
    members.sort();
    let mut expected = vec![(tony.user_id.to_string(), "admin".to_string()), (IA.to_string(), "member".to_string())];
    expected.sort();
    assert_eq!(members, expected);
    let jsnap = app.sync_from(&justin, 0).await;
    assert!(!jsnap["snapshot"]["conversations"].as_array().unwrap().iter().any(|c| c["id"] == conv_id.as_str()), "Justin did not answer yet");

    // The same client_id again: the same Bijou, 200, no second discussion.
    let resp = app.auth_post(&tony, "/bijoux").json(&body).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let again: Value = resp.json().await.unwrap();
    assert_eq!(again["id"], b["id"]);
    let n: i64 = sqlx::query_scalar("SELECT count(*) FROM bijoux").fetch_one(&app.db).await.unwrap();
    assert_eq!(n, 1);
}

#[tokio::test]
async fn a_private_bijou_is_hidden_from_the_uninvited() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    let id = b["id"].as_str().unwrap();
    assert_error(app.auth_get(&rob, &format!("/bijoux/{id}")).send().await.unwrap(), 404, "not_found").await;
    assert_error(app.auth_get(&rob, &format!("/bijoux/{}", Uuid::new_v4())).send().await.unwrap(), 404, "not_found").await;
    assert!(ids(&list(&app, &rob, "").await).is_empty());
    let resp = app.auth_get(&justin, &format!("/bijoux/{id}")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let seen: Value = resp.json().await.unwrap();
    assert_eq!(seen["my_status"], "invited");
    assert_eq!(ids(&list(&app, &justin, "").await), vec![id.to_string()]);
}

#[tokio::test]
async fn a_public_bijou_is_listed_for_everyone_with_a_null_status() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let rob = app.register("Rob").await;
    let b = create_bijou(&app, &tony, with(draft("Pique-nique"), json!({ "visibility": "public" }))).await;
    let id = b["id"].as_str().unwrap();
    let page = list(&app, &rob, "").await;
    assert_eq!(ids(&page), vec![id.to_string()]);
    assert!(page["bijoux"][0]["my_status"].is_null());
    let seen: Value = app.auth_get(&rob, &format!("/bijoux/{id}")).send().await.unwrap().json().await.unwrap();
    assert_eq!(seen["visibility"], "public");
    assert!(seen.get("my_status").is_some_and(Value::is_null));
}

#[tokio::test]
async fn creation_rejects_bad_fields_and_foreign_origins() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let rob = app.register("Rob").await;
    let justin = app.register("Justin").await;
    let bad = |extra: Value| with(draft("Fête"), extra);
    let past = (OffsetDateTime::now_utc() - Duration::hours(1)).format(&Rfc3339).unwrap();
    for body in [
        bad(json!({ "title": "  " })),
        bad(json!({ "starts_at": past })),
        bad(json!({ "ends_at": in_days(2) })),
        bad(json!({ "visibility": "secret" })),
        bad(json!({ "client_id": "" })),
    ] {
        assert_error(app.auth_post(&tony, "/bijoux").json(&body).send().await.unwrap(), 400, "bad_request").await;
    }
    let robs_media = app.insert_media(rob.user_id).await;
    assert_error(app.auth_post(&tony, "/bijoux").json(&bad(json!({ "banner_media_id": robs_media }))).send().await.unwrap(), 400, "bad_request").await;
    let robs_group = app.create_group(&rob, "Chez Rob", &[justin.user_id]).await;
    assert_error(app.auth_post(&tony, "/bijoux").json(&bad(json!({ "origin_conversation_id": robs_group }))).send().await.unwrap(), 403, "not_member").await;
    assert_error(app.auth_post(&tony, "/bijoux").json(&bad(json!({ "invite_user_ids": [Uuid::new_v4()] }))).send().await.unwrap(), 400, "bad_request").await;
    let n: i64 = sqlx::query_scalar("SELECT count(*) FROM bijoux").fetch_one(&app.db).await.unwrap();
    assert_eq!(n, 0, "nothing was created");

    // The AI and bije_app are never invited.
    let b = create_bijou(&app, &tony, bad(json!({ "invite_user_ids": [IA, BIJE_APP, justin.user_id] }))).await;
    let invited: Vec<&str> = b["responses"].as_array().unwrap().iter().map(|r| r["user_id"].as_str().unwrap()).collect();
    assert_eq!(invited.len(), 2, "{invited:?}");
    assert!(!invited.contains(&IA) && !invited.contains(&BIJE_APP));
    // A banner of one's own is kept.
    let mine = app.insert_media(tony.user_id).await;
    let b = create_bijou(&app, &tony, bad(json!({ "banner_media_id": mine }))).await;
    assert_eq!(b["banner"], json!({ "id": mine, "width": 1, "height": 1 }));
}

#[tokio::test]
async fn invite_origin_members_invites_the_humans_of_the_conversation() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    let ia: Uuid = IA.parse().unwrap();
    let famille = app.create_group(&tony, "Famille", &[justin.user_id, gabou.user_id, ia]).await;
    let b = create_bijou(&app, &tony, with(draft("Raclette"), json!({
        "origin_conversation_id": famille, "invite_origin_members": true, "invite_user_ids": [justin.user_id],
    }))).await;
    assert_eq!(b["origin_conversation_id"], famille.to_string());
    let responses = b["responses"].as_array().unwrap();
    assert_eq!(responses.len(), 3, "{responses:?}");
    assert_eq!(response_of(&b, tony.user_id).unwrap()["status"], "going");
    assert_eq!(response_of(&b, justin.user_id).unwrap()["status"], "invited");
    assert_eq!(response_of(&b, gabou.user_id).unwrap()["status"], "invited");
    assert!(response_of(&b, ia).is_none());
}

#[tokio::test]
async fn upcoming_and_past_are_split_and_paged() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let later = create_bijou(&app, &tony, with(draft("Plus tard"), json!({ "starts_at": in_days(5) }))).await;
    let sooner = create_bijou(&app, &tony, with(draft("Bientôt"), json!({ "starts_at": in_days(2) }))).await;
    let old = create_bijou(&app, &tony, draft("Passé")).await;
    sqlx::query("UPDATE bijoux SET starts_at = now() - interval '7 hours', ends_at = NULL WHERE id = $1")
        .bind(old["id"].as_str().unwrap().parse::<Uuid>().unwrap())
        .execute(&app.db).await.unwrap();
    let up = list(&app, &tony, "").await;
    assert_eq!(ids(&up), vec![sooner["id"].as_str().unwrap().to_string(), later["id"].as_str().unwrap().to_string()]);
    assert!(up["next"].is_null());
    assert_eq!(ids(&list(&app, &tony, "?when=upcoming").await), ids(&up));
    let past = list(&app, &tony, "?when=past").await;
    assert_eq!(ids(&past), vec![old["id"].as_str().unwrap().to_string()]);
    assert_error(app.auth_get(&tony, "/bijoux?when=someday").send().await.unwrap(), 400, "bad_request").await;
    assert_error(app.auth_get(&tony, "/bijoux?before=nope").send().await.unwrap(), 400, "bad_request").await;

    // Paging: 51 upcoming in all.
    for i in 0..49 {
        create_bijou(&app, &tony, with(draft(&format!("B{i}")), json!({ "starts_at": in_days(10 + i) }))).await;
    }
    let first = list(&app, &tony, "").await;
    assert_eq!(ids(&first).len(), 50);
    let next = first["next"].as_str().expect("a next cursor");
    let second = list(&app, &tony, &format!("?before={next}")).await;
    assert_eq!(ids(&second).len(), 1);
    assert!(second["next"].is_null());
    assert_eq!(second["bijoux"][0]["title"], "B48", "the furthest one comes last");
}

#[tokio::test]
async fn invitees_are_notified_and_get_a_private_event() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    let resp = app.auth_post(&justin, "/devices/push-token").json(&json!({ "apns_token": "tok-justin", "computes_badge": true })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let (jc, rc) = (app.cursor(&justin).await, app.cursor(&rob).await);
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent.len(), 1);
    let n = &sent[0];
    assert_eq!(n.device_token, "tok-justin");
    assert_eq!(n.alert.as_ref().unwrap().title, "💎 Tony t'invite");
    assert_eq!(n.bijou_id.map(|id| id.to_string()), b["id"].as_str().map(str::to_string));
    assert_eq!(n.server, "http://localhost", "the app finds the account by the server's address");
    assert_eq!(n.badge, None, "Justin's app computes its own badge");

    let changed = |events: &[Value]| events.iter().any(|e| e["type"] == "bijou.changed" && e["payload"] == json!({ "bijou_id": b["id"] }));
    assert!(changed(&app.events_since(&justin, jc).await));
    assert!(!changed(&app.events_since(&rob, rc).await), "Rob is not invited");
}

async fn last_message(app: &TestApp, s: &Session, conv: Uuid) -> Value {
    app.messages(s, conv).await.last().unwrap().clone()
}

fn bijou_id(b: &Value) -> Uuid {
    b["id"].as_str().unwrap().parse().unwrap()
}

async fn share(app: &TestApp, s: &Session, b: &Value, body: Value) -> reqwest::Response {
    app.auth_post(s, &format!("/bijoux/{}/share", b["id"].as_str().unwrap())).json(&body).send().await.unwrap()
}

#[tokio::test]
async fn a_bijou_from_a_conversation_posts_its_card() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let famille = app.create_group(&tony, "Famille", &[justin.user_id]).await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "origin_conversation_id": famille }))).await;
    let card = last_message(&app, &tony, famille).await;
    assert_eq!(card["kind"], "bijou");
    assert_eq!(card["author_id"], tony.user_id.to_string());
    let lines: Vec<&str> = card["body"].as_str().unwrap().lines().collect();
    assert_eq!(lines.len(), 3, "{lines:?}");
    assert_eq!(lines[0], "💎 Bijou : Les 30 ans de Rob");
    assert_eq!(lines[2], "(Mets Bije à jour pour répondre.)");
    let c = &card["bijou"];
    assert_eq!(c["id"], b["id"]);
    assert_eq!(c["header"], "created");
    assert_eq!(c["visible"], true);
    assert_eq!(c["counts"]["going"], 1);
    assert_eq!(c["going_preview"], json!([tony.user_id]));
    assert_eq!(c["my_status"], "going");
}

#[tokio::test]
async fn a_private_card_never_leaks_in_shared_events() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    let famille = app.create_group(&tony, "Famille", &[justin.user_id, rob.user_id]).await;
    let (rc, jc) = (app.cursor(&rob).await, app.cursor(&justin).await);
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({
        "origin_conversation_id": famille, "location": "Le Perchoir", "invite_user_ids": [justin.user_id],
    }))).await;
    let rob_events = app.events_since(&rob, rc).await;
    let new = rob_events.iter().find(|e| e["type"] == "message.new" && e["payload"]["message"]["kind"] == "bijou").expect("the card");
    let c = &new["payload"]["message"]["bijou"];
    assert_eq!(c["id"], b["id"]);
    assert_eq!(c["visible"], false);
    assert_eq!(c["title"], "Les 30 ans de Rob");
    assert!(c["location"].is_null() && c["counts"].is_null() && c["ends_at"].is_null());
    assert_eq!(c["going_preview"], json!([]));
    assert!(c.get("my_status").is_none(), "events carry no answer");
    // Justin is invited but reads Famille's events like Rob: nothing in them names the place.
    for e in rob_events.iter().chain(app.events_since(&justin, jc).await.iter()) {
        assert!(!e.to_string().contains("Le Perchoir"), "leak: {e}");
    }
}

#[tokio::test]
async fn history_gives_the_invitee_the_full_card() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    let famille = app.create_group(&tony, "Famille", &[justin.user_id, rob.user_id]).await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({
        "origin_conversation_id": famille, "location": "Le Perchoir", "invite_user_ids": [justin.user_id],
    }))).await;
    let check_justin = |c: &Value| {
        assert_eq!(c["id"], b["id"]);
        assert_eq!(c["visible"], true);
        assert_eq!(c["location"], "Le Perchoir");
        assert_eq!(c["counts"], json!({ "going": 1, "maybe": 0, "invited": 1 }));
        assert_eq!(c["my_status"], "invited");
    };
    let check_rob = |c: &Value| {
        assert_eq!(c["visible"], false);
        assert!(c["location"].is_null());
        assert!(c.get("my_status").is_some_and(Value::is_null), "{c}");
    };
    check_justin(&last_message(&app, &justin, famille).await["bijou"]);
    check_rob(&last_message(&app, &rob, famille).await["bijou"]);
    let card_in_snapshot = |snap: Value| {
        snap["snapshot"]["messages"].as_array().unwrap().iter().find(|m| m["kind"] == "bijou").unwrap()["bijou"].clone()
    };
    check_justin(&card_in_snapshot(app.sync_from(&justin, 0).await));
    check_rob(&card_in_snapshot(app.sync_from(&rob, 0).await));
}

#[tokio::test]
async fn sharing_follows_the_rights_and_can_invite_everyone() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    let rob = app.register("Rob").await;
    let ia: Uuid = IA.parse().unwrap();
    let potes = app.create_group(&tony, "Potes", &[justin.user_id, gabou.user_id, ia]).await;
    let chez_rob = app.create_group(&rob, "Chez Rob", &[justin.user_id]).await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    let req = |conv: Uuid, invite: bool| json!({ "conversation_id": conv, "client_id": Uuid::new_v4(), "invite_members": invite });

    assert_error(share(&app, &justin, &b, req(potes, false)).await, 403, "forbidden").await;
    assert_error(share(&app, &rob, &b, req(chez_rob, false)).await, 404, "not_found").await;
    assert_error(share(&app, &tony, &b, req(chez_rob, false)).await, 403, "not_member").await;
    let discussion: Uuid = b["conversation_id"].as_str().unwrap().parse().unwrap();
    assert_error(share(&app, &tony, &b, req(discussion, false)).await, 400, "bad_request").await;

    let body = req(potes, true);
    let resp = share(&app, &tony, &b, body.clone()).await;
    assert_eq!(resp.status(), 201);
    let card: Value = resp.json().await.unwrap();
    assert_eq!(card["kind"], "bijou");
    assert_eq!(card["conversation_id"], potes.to_string());
    assert_eq!(card["bijou"]["header"], "shared");
    assert_eq!(card["bijou"]["visible"], true);
    assert_eq!(card["bijou"]["my_status"], "going");
    let seen: Value = app.auth_get(&tony, &format!("/bijoux/{}", b["id"].as_str().unwrap())).send().await.unwrap().json().await.unwrap();
    let g = response_of(&seen, gabou.user_id).expect("Gabou is invited");
    assert_eq!((g["status"].as_str(), g["invited_by"].as_str()), (Some("invited"), Some(tony.user_id.to_string().as_str())));
    assert_eq!(response_of(&seen, justin.user_id).unwrap()["status"], "invited");
    assert!(response_of(&seen, ia).is_none());
    assert_eq!(seen["responses"].as_array().unwrap().len(), 3);
    // Gabou now sees the full card in Potes.
    assert_eq!(last_message(&app, &gabou, potes).await["bijou"]["my_status"], "invited");

    // The same client_id: the same card, 200.
    let resp = share(&app, &tony, &b, body).await;
    assert_eq!(resp.status(), 200);
    let again: Value = resp.json().await.unwrap();
    assert_eq!(again["id"], card["id"]);

    // A public Bijou: anyone who sees it shares, and no one is invited.
    let open = create_bijou(&app, &tony, with(draft("Pique-nique"), json!({ "visibility": "public" }))).await;
    let resp = share(&app, &rob, &open, req(chez_rob, true)).await;
    assert_eq!(resp.status(), 201);
    let card: Value = resp.json().await.unwrap();
    assert_eq!(card["bijou"]["visible"], true);
    assert!(card["bijou"]["my_status"].is_null());
    let seen: Value = app.auth_get(&tony, &format!("/bijoux/{}", open["id"].as_str().unwrap())).send().await.unwrap().json().await.unwrap();
    assert_eq!(seen["responses"].as_array().unwrap().len(), 1, "invite_members is ignored for a public Bijou");

    // Cancelled: closed.
    sqlx::query("UPDATE bijoux SET cancelled_at = now() WHERE id = $1").bind(bijou_id(&b)).execute(&app.db).await.unwrap();
    assert_error(share(&app, &tony, &b, req(potes, false)).await, 409, "bijou_closed").await;
}

#[tokio::test]
async fn a_card_is_not_sent_by_hand_nor_edited_and_pushes_like_a_message() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let gabou = app.register("Gabou").await;
    let famille = app.create_group(&tony, "Famille", &[gabou.user_id]).await;
    let resp = app.auth_post(&tony, &format!("/conversations/{famille}/messages"))
        .json(&json!({ "client_id": Uuid::new_v4(), "kind": "bijou", "body": "x" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;

    let resp = app.auth_post(&gabou, "/devices/push-token").json(&json!({ "apns_token": "tok-gabou" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "origin_conversation_id": famille }))).await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent.len(), 1);
    let alert = sent[0].alert.as_ref().unwrap();
    assert_eq!((alert.title.as_str(), alert.body.as_str()), ("Tony dans Famille", "💎 Les 30 ans de Rob"));

    let card = last_message(&app, &tony, famille).await;
    let id = card["id"].as_str().unwrap();
    let resp = app.auth_patch(&tony, &format!("/messages/{id}")).json(&json!({ "body": "autre" })).send().await.unwrap();
    assert_error(resp, 400, "not_editable").await;

    let since = app.cursor(&gabou).await;
    let resp = app.auth_delete(&tony, &format!("/messages/{id}")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let events = app.events_since(&gabou, since).await;
    let updated = events.iter().find(|e| e["type"] == "message.updated").expect("message.updated");
    assert!(updated["payload"]["message"]["deleted_at"].is_string());
    assert!(updated["payload"]["message"]["bijou"].is_null());
    let n: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_cards").fetch_one(&app.db).await.unwrap();
    assert_eq!(n, 0);
}

async fn respond(app: &TestApp, s: &Session, b: &Value, status: &str) -> reqwest::Response {
    app.auth_put(s, &format!("/bijoux/{}/response", b["id"].as_str().unwrap())).json(&json!({ "status": status })).send().await.unwrap()
}

async fn invite(app: &TestApp, s: &Session, b: &Value, users: &[Uuid]) -> reqwest::Response {
    app.auth_post(s, &format!("/bijoux/{}/invitations", b["id"].as_str().unwrap())).json(&json!({ "user_ids": users })).send().await.unwrap()
}

async fn member_role(app: &TestApp, b: &Value, user: Uuid) -> Option<String> {
    let conv: Uuid = b["conversation_id"].as_str().unwrap().parse().unwrap();
    sqlx::query_scalar("SELECT role FROM members WHERE conversation_id = $1 AND user_id = $2")
        .bind(conv)
        .bind(user)
        .fetch_optional(&app.db)
        .await
        .unwrap()
}

async fn fetch(app: &TestApp, s: &Session, b: &Value) -> Value {
    let resp = app.auth_get(s, &format!("/bijoux/{}", b["id"].as_str().unwrap())).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    resp.json().await.unwrap()
}

#[tokio::test]
async fn going_or_maybe_joins_the_discussion_and_declined_leaves_it() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let resp = app.auth_post(&tony, "/devices/push-token").json(&json!({ "apns_token": "tok-tony" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    let conv: Uuid = b["conversation_id"].as_str().unwrap().parse().unwrap();
    assert_eq!(member_role(&app, &b, justin.user_id).await, None);

    let resp = respond(&app, &justin, &b, "going").await;
    assert_eq!(resp.status(), 200);
    let dto: Value = resp.json().await.unwrap();
    assert_eq!(dto["my_status"], "going");
    assert_eq!(dto["counts"], json!({ "going": 2, "maybe": 0, "invited": 0 }));
    assert_eq!(member_role(&app, &b, justin.user_id).await.as_deref(), Some("member"));
    let line = last_message(&app, &tony, conv).await;
    assert_eq!(line["body"], "Justin a rejoint la conversation");

    let dto: Value = respond(&app, &justin, &b, "maybe").await.json().await.unwrap();
    assert_eq!(dto["counts"], json!({ "going": 1, "maybe": 1, "invited": 0 }));
    assert_eq!(member_role(&app, &b, justin.user_id).await.as_deref(), Some("member"));

    let since = app.cursor(&justin).await;
    let dto: Value = respond(&app, &justin, &b, "declined").await.json().await.unwrap();
    assert_eq!(dto["my_status"], "declined");
    assert_eq!(member_role(&app, &b, justin.user_id).await, None);
    let events = app.events_since(&justin, since).await;
    assert!(events.iter().any(|e| e["type"] == "member.removed" && e["payload"]["user_id"] == justin.user_id.to_string()));
    assert_eq!(fetch(&app, &justin, &b).await["my_status"], "declined");

    respond(&app, &justin, &b, "going").await;
    assert_eq!(member_role(&app, &b, justin.user_id).await.as_deref(), Some("member"));
    // Same answer again: nothing changes.
    let events_before = app.cursor(&tony).await;
    assert_eq!(respond(&app, &justin, &b, "going").await.status(), 200);
    let changed = app.events_since(&tony, events_before).await;
    assert!(!changed.iter().any(|e| e["type"] == "bijou.changed"), "no change, no event");

    assert_error(respond(&app, &justin, &b, "invited").await, 400, "bad_request").await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty(), "answers notify nobody");
}

/// The system lines of the discussion, oldest first.
async fn system_lines(app: &TestApp, s: &Session, conv: Uuid) -> Vec<String> {
    app.messages(s, conv).await.iter().filter(|m| m["kind"] == "system").map(|m| m["body"].as_str().unwrap().to_string()).collect()
}

#[tokio::test]
async fn saying_no_after_yes_posts_a_left_line_between_the_joins() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    register_push(&app, &tony, "tok-tony").await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id, gabou.user_id] }))).await;
    let conv = conversation_of(&b);

    respond(&app, &justin, &b, "going").await;
    let since = app.cursor(&tony).await;
    respond(&app, &justin, &b, "declined").await;
    let events = app.events_since(&tony, since).await;
    let left = events.iter().find(|e| e["type"] == "message.new").expect("the members get the line");
    assert_eq!(left["payload"]["message"]["kind"], "system");
    assert_eq!(left["payload"]["message"]["body"], "Justin a quitté la conversation");
    respond(&app, &justin, &b, "going").await;
    assert_eq!(
        system_lines(&app, &tony, conv).await,
        ["Justin a rejoint la conversation", "Justin a quitté la conversation", "Justin a rejoint la conversation"]
    );

    // Gabou says no without ever having been a member: no line.
    respond(&app, &gabou, &b, "declined").await;
    // « Peut-être » then « Non » leaves too.
    respond(&app, &justin, &b, "maybe").await;
    respond(&app, &justin, &b, "declined").await;
    // Declining again changes nothing.
    respond(&app, &justin, &b, "declined").await;
    assert_eq!(
        system_lines(&app, &tony, conv).await,
        [
            "Justin a rejoint la conversation",
            "Justin a quitté la conversation",
            "Justin a rejoint la conversation",
            "Justin a quitté la conversation"
        ]
    );
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.push.sent().is_empty(), "the lines are never pushed");
}

#[tokio::test]
async fn leaving_the_discussion_posts_the_left_line_but_being_removed_does_not() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id, gabou.user_id] }))).await;
    let conv = conversation_of(&b);

    // « Quitter la discussion » is answering « Non »: same line as the answer.
    respond(&app, &justin, &b, "going").await;
    assert_eq!(remove_member(&app, &justin, &b, justin.user_id).await.status(), 204);
    respond(&app, &justin, &b, "going").await;
    // An organizer removing someone says nothing in the discussion.
    respond(&app, &gabou, &b, "going").await;
    assert_eq!(remove_member(&app, &tony, &b, gabou.user_id).await.status(), 204);
    // Once the Bijou is cancelled, leaving only drops the membership, with the same line.
    assert_eq!(cancel(&app, &tony, &b).await.status(), 200);
    assert_eq!(remove_member(&app, &justin, &b, justin.user_id).await.status(), 204);
    assert_eq!(
        system_lines(&app, &tony, conv).await,
        [
            "Justin a rejoint la conversation",
            "Justin a quitté la conversation",
            "Justin a rejoint la conversation",
            "Gabou a rejoint la conversation",
            "Tony a annulé le Bijou",
            "Justin a quitté la conversation"
        ]
    );
}

#[tokio::test]
async fn the_owner_cannot_decline_and_an_organizer_who_declines_loses_the_role() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    let conv: Uuid = b["conversation_id"].as_str().unwrap().parse().unwrap();
    assert_error(respond(&app, &tony, &b, "declined").await, 403, "forbidden").await;
    assert_eq!(fetch(&app, &tony, &b).await["my_status"], "going");

    respond(&app, &justin, &b, "going").await;
    app.set_role(&tony, conv, justin.user_id, "admin").await;
    assert_eq!(fetch(&app, &tony, &b).await["organizer_ids"], json!([tony.user_id, justin.user_id]));
    respond(&app, &justin, &b, "declined").await;
    assert_eq!(fetch(&app, &tony, &b).await["organizer_ids"], json!([tony.user_id]));
    respond(&app, &justin, &b, "going").await;
    assert_eq!(member_role(&app, &b, justin.user_id).await.as_deref(), Some("member"));
}

#[tokio::test]
async fn a_closed_bijou_takes_no_answer_nor_invitation() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    sqlx::query("UPDATE bijoux SET starts_at = now() - interval '7 hours' WHERE id = $1").bind(bijou_id(&b)).execute(&app.db).await.unwrap();
    assert_error(respond(&app, &justin, &b, "going").await, 409, "bijou_closed").await;
    assert_error(invite(&app, &tony, &b, &[rob.user_id]).await, 409, "bijou_closed").await;

    let c = create_bijou(&app, &tony, with(draft("Annulé"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    sqlx::query("UPDATE bijoux SET cancelled_at = now() WHERE id = $1").bind(bijou_id(&c)).execute(&app.db).await.unwrap();
    assert_error(respond(&app, &justin, &c, "maybe").await, 409, "bijou_closed").await;
    assert_error(respond(&app, &rob, &c, "maybe").await, 404, "not_found").await;
}

#[tokio::test]
async fn anyone_answers_a_public_bijou_and_re_inviting_a_no_changes_nothing() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    let gabou = app.register("Gabou").await;
    let open = create_bijou(&app, &tony, with(draft("Portes ouvertes"), json!({ "visibility": "public" }))).await;
    let dto: Value = respond(&app, &rob, &open, "going").await.json().await.unwrap();
    assert_eq!(member_role(&app, &open, rob.user_id).await.as_deref(), Some("member"));
    assert!(response_of(&dto, rob.user_id).unwrap()["invited_by"].is_null());

    let resp = app.auth_post(&justin, "/devices/push-token").json(&json!({ "apns_token": "tok-justin" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    assert_eq!(app.push.wait_for(1, 2000).await.len(), 1);
    respond(&app, &justin, &b, "declined").await;
    let dto: Value = invite(&app, &tony, &b, &[justin.user_id]).await.json().await.unwrap();
    assert_eq!(response_of(&dto, justin.user_id).unwrap()["status"], "declined");
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(app.push.sent().len(), 1, "no second notification");

    assert_error(respond(&app, &gabou, &b, "going").await, 404, "not_found").await;
    // A guest invites only when the Bijou allows it.
    respond(&app, &justin, &b, "maybe").await;
    assert_error(invite(&app, &justin, &b, &[gabou.user_id]).await, 403, "forbidden").await;
    sqlx::query("UPDATE bijoux SET guests_can_invite = true WHERE id = $1").bind(bijou_id(&b)).execute(&app.db).await.unwrap();
    let resp = invite(&app, &justin, &b, &[gabou.user_id, Uuid::parse_str(IA).unwrap(), Uuid::parse_str(BIJE_APP).unwrap()]).await;
    assert_eq!(resp.status(), 200);
    let dto: Value = resp.json().await.unwrap();
    let r = response_of(&dto, gabou.user_id).unwrap();
    assert_eq!((r["status"].as_str(), r["invited_by"].as_str()), (Some("invited"), Some(justin.user_id.to_string().as_str())));
    assert_eq!(dto["responses"].as_array().unwrap().len(), 3, "the AI and bije_app are ignored");
    assert_error(invite(&app, &rob, &b, &[gabou.user_id]).await, 404, "not_found").await;
}

#[tokio::test]
async fn answers_update_the_cards() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let famille = app.create_group(&tony, "Famille", &[justin.user_id]).await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "origin_conversation_id": famille, "visibility": "public" }))).await;
    let since = app.cursor(&tony).await;
    respond(&app, &justin, &b, "going").await;
    let events = app.events_since(&tony, since).await;
    let updated = events.iter().find(|e| e["type"] == "message.updated").expect("card refreshed");
    assert_eq!(updated["payload"]["message"]["bijou"]["counts"]["going"], 2);
    let since = app.cursor(&tony).await;
    let rob = app.register("Rob").await;
    invite(&app, &tony, &b, &[rob.user_id]).await;
    let events = app.events_since(&tony, since).await;
    assert_eq!(
        events.iter().find(|e| e["type"] == "message.updated").expect("card refreshed")["payload"]["message"]["bijou"]["counts"]["invited"],
        1
    );
}

async fn patch(app: &TestApp, s: &Session, b: &Value, body: Value) -> reqwest::Response {
    app.auth_patch(s, &format!("/bijoux/{}", b["id"].as_str().unwrap())).json(&body).send().await.unwrap()
}

async fn cancel(app: &TestApp, s: &Session, b: &Value) -> reqwest::Response {
    app.auth_post(s, &format!("/bijoux/{}/cancel", b["id"].as_str().unwrap())).send().await.unwrap()
}

fn conversation_of(b: &Value) -> Uuid {
    b["conversation_id"].as_str().unwrap().parse().unwrap()
}

async fn register_push(app: &TestApp, s: &Session, token: &str) {
    let resp = app.auth_post(s, "/devices/push-token").json(&json!({ "apns_token": token })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
}

#[tokio::test]
async fn moving_a_bijou_posts_a_line_rearms_and_notifies_the_concerned() {
    use bijsender::bijoux::text::change_date;
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    let rob = app.register("Rob").await;
    for (s, t) in [(&justin, "tok-justin"), (&gabou, "tok-gabou"), (&rob, "tok-rob"), (&tony, "tok-tony")] {
        register_push(&app, s, t).await;
    }
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id, gabou.user_id, rob.user_id] }))).await;
    assert_eq!(app.push.wait_for(3, 2000).await.len(), 3);
    respond(&app, &justin, &b, "going").await;
    respond(&app, &rob, &b, "declined").await;
    sqlx::query("UPDATE bijoux SET eve_reminded_at = now(), soon_reminded_at = now() WHERE id = $1").bind(bijou_id(&b)).execute(&app.db).await.unwrap();

    let new_start = OffsetDateTime::now_utc() + Duration::days(5);
    let new_start = new_start.replace_second(0).unwrap().replace_nanosecond(0).unwrap();
    let since = app.cursor(&tony).await;
    let resp = patch(&app, &tony, &b, json!({ "starts_at": new_start.format(&Rfc3339).unwrap() })).await;
    assert_eq!(resp.status(), 200);
    let dto: Value = resp.json().await.unwrap();
    assert_eq!(OffsetDateTime::parse(dto["starts_at"].as_str().unwrap(), &Rfc3339).unwrap(), new_start);

    let line = last_message(&app, &tony, conversation_of(&b)).await;
    assert_eq!(line["kind"], "system");
    assert_eq!(line["body"], format!("Tony a déplacé le Bijou à {}", change_date(new_start)));
    let (eve, soon): (Option<OffsetDateTime>, Option<OffsetDateTime>) =
        sqlx::query_as("SELECT eve_reminded_at, soon_reminded_at FROM bijoux WHERE id = $1").bind(bijou_id(&b)).fetch_one(&app.db).await.unwrap();
    assert!(eve.is_none() && soon.is_none(), "reminders re-armed");
    assert!(app.events_since(&tony, since).await.iter().any(|e| e["type"] == "bijou.changed"));

    app.push.wait_for(5, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    let sent: Vec<_> = app.push.sent().into_iter().skip(3).collect();
    assert_eq!(sent.len(), 2, "Justin and Gabou only: {sent:?}");
    let mut tokens: Vec<_> = sent.iter().map(|n| n.device_token.clone()).collect();
    tokens.sort();
    assert_eq!(tokens, ["tok-gabou", "tok-justin"]);
    for n in &sent {
        let alert = n.alert.as_ref().unwrap();
        assert_eq!(alert.title, "💎 Bijou modifié");
        assert!(alert.body.starts_with("Les 30 ans de Rob · Nouvelle heure : "), "{}", alert.body);
    }
}

#[tokio::test]
async fn changing_the_place_posts_a_line_and_one_notification_for_both() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    register_push(&app, &justin, "tok-justin").await;
    let b = create_bijou(&app, &tony, with(draft("Apéro"), json!({ "invite_user_ids": [justin.user_id], "location": "Chez Rob" }))).await;
    assert_eq!(app.push.wait_for(1, 2000).await.len(), 1);
    let resp = patch(&app, &tony, &b, json!({ "location": "Au bar" })).await;
    assert_eq!(resp.status(), 200);
    assert_eq!(last_message(&app, &tony, conversation_of(&b)).await["body"], "Tony a changé le lieu : Au bar");
    let sent = app.push.wait_for(2, 2000).await;
    assert_eq!(sent[1].alert.as_ref().unwrap().body, "Apéro · Nouveau lieu : Au bar");
    patch(&app, &tony, &b, json!({ "location": null })).await;
    assert_eq!(last_message(&app, &tony, conversation_of(&b)).await["body"], "Tony a retiré le lieu");
    // Both at once: one notification, joined by « · ».
    let later = (OffsetDateTime::now_utc() + Duration::days(6)).replace_nanosecond(0).unwrap().format(&Rfc3339).unwrap();
    patch(&app, &tony, &b, json!({ "location": "Ici", "starts_at": later })).await;
    let sent = app.push.wait_for(4, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(app.push.sent().len(), 4);
    let body = &sent[3].alert.as_ref().unwrap().body;
    assert!(body.starts_with("Apéro · Nouvelle heure : ") && body.ends_with(" · Nouveau lieu : Ici"), "{body}");
}

#[tokio::test]
async fn renaming_follows_in_the_discussion_without_a_line() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    register_push(&app, &justin, "tok-justin").await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    assert_eq!(app.push.wait_for(1, 2000).await.len(), 1);
    let conv = conversation_of(&b);
    let before = app.messages(&tony, conv).await.len();
    let description = "é".repeat(1500);
    let resp = patch(&app, &tony, &b, json!({ "title": "  Les 31 ans de Rob ", "description": description })).await;
    assert_eq!(resp.status(), 200);
    let dto: Value = resp.json().await.unwrap();
    assert_eq!(dto["title"], "Les 31 ans de Rob");
    let (title, desc): (String, Option<String>) =
        sqlx::query_as("SELECT title, description FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!((title.as_str(), desc.as_deref()), ("Les 31 ans de Rob", Some(description.as_str())));
    assert_eq!(app.messages(&tony, conv).await.len(), before, "no system line");
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(app.push.sent().len(), 1, "no notification");
    // null clears the description; the discussion follows.
    patch(&app, &tony, &b, json!({ "description": null })).await;
    let desc: Option<String> = sqlx::query_scalar("SELECT description FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap();
    assert!(desc.is_none());
}

#[tokio::test]
async fn editing_validates_and_a_started_bijou_keeps_its_start() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let b = create_bijou(&app, &tony, draft("Fête")).await;
    assert_error(patch(&app, &tony, &b, json!({ "title": " " })).await, 400, "bad_request").await;
    let past = (OffsetDateTime::now_utc() - Duration::days(1)).format(&Rfc3339).unwrap();
    assert_error(patch(&app, &tony, &b, json!({ "starts_at": past })).await, 400, "bad_request").await;
    assert_error(patch(&app, &tony, &b, json!({ "visibility": "secret" })).await, 400, "bad_request").await;
    let end_before = (OffsetDateTime::now_utc() + Duration::days(1)).format(&Rfc3339).unwrap();
    assert_error(patch(&app, &tony, &b, json!({ "ends_at": end_before })).await, 400, "bad_request").await;
    // Started an hour ago: renaming works, the start stays.
    sqlx::query("UPDATE bijoux SET starts_at = now() - interval '1 hour' WHERE id = $1").bind(bijou_id(&b)).execute(&app.db).await.unwrap();
    assert_eq!(patch(&app, &tony, &b, json!({ "title": "Fête 2" })).await.status(), 200);
    let end = (OffsetDateTime::now_utc() + Duration::hours(2)).format(&Rfc3339).unwrap();
    let dto: Value = patch(&app, &tony, &b, json!({ "ends_at": end, "visibility": "public", "guests_can_invite": true })).await.json().await.unwrap();
    assert_eq!((dto["visibility"].as_str(), dto["guests_can_invite"].as_bool()), (Some("public"), Some(true)));
}

#[tokio::test]
async fn cancelling_closes_everything() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    register_push(&app, &justin, "tok-justin").await;
    register_push(&app, &rob, "tok-rob").await;
    let famille = app.create_group(&tony, "Famille", &[justin.user_id]).await;
    let b = create_bijou(
        &app,
        &tony,
        with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id, rob.user_id], "origin_conversation_id": famille })),
    )
    .await;
    // Two invitations; the card is not pushed to Justin, whom the invitation just told.
    app.push.wait_for(2, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    let before = app.push.sent().len();
    respond(&app, &rob, &b, "declined").await;
    let resp = cancel(&app, &tony, &b).await;
    assert_eq!(resp.status(), 200);
    let dto: Value = resp.json().await.unwrap();
    assert!(dto["cancelled_at"].is_string(), "{dto}");
    let row: (Option<OffsetDateTime>, Option<Uuid>) =
        sqlx::query_as("SELECT cancelled_at, cancelled_by FROM bijoux WHERE id = $1").bind(bijou_id(&b)).fetch_one(&app.db).await.unwrap();
    assert!(row.0.is_some());
    assert_eq!(row.1, Some(tony.user_id));
    assert_eq!(last_message(&app, &tony, conversation_of(&b)).await["body"], "Tony a annulé le Bijou");
    let card = app.messages(&tony, famille).await.into_iter().find(|m| m["bijou"].is_object()).expect("card");
    assert_eq!(card["bijou"]["cancelled"], true);

    let sent = app.push.wait_for(before + 1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(app.push.sent().len(), before + 1, "Justin only (Rob declined, Tony is the author)");
    assert_eq!(sent[before].device_token, "tok-justin");
    assert_eq!(sent[before].alert.as_ref().unwrap().title, "💎 Bijou annulé");

    assert_error(respond(&app, &justin, &b, "going").await, 409, "bijou_closed").await;
    assert_error(patch(&app, &tony, &b, json!({ "title": "x" })).await, 409, "bijou_closed").await;
    assert_error(cancel(&app, &tony, &b).await, 409, "bijou_closed").await;
}

#[tokio::test]
async fn only_organizers_edit_or_cancel() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    let b = create_bijou(&app, &tony, with(draft("Fête"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    respond(&app, &justin, &b, "going").await;
    assert_error(patch(&app, &justin, &b, json!({ "title": "Autre" })).await, 403, "forbidden").await;
    assert_error(cancel(&app, &justin, &b).await, 403, "forbidden").await;
    assert_error(patch(&app, &rob, &b, json!({ "title": "Autre" })).await, 404, "not_found").await;
    assert_error(cancel(&app, &rob, &b).await, 404, "not_found").await;
}

#[tokio::test]
async fn going_private_tells_everyone_who_saw_it() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let rob = app.register("Rob").await;
    let b = create_bijou(&app, &tony, with(draft("Portes ouvertes"), json!({ "visibility": "public" }))).await;
    assert_eq!(fetch(&app, &rob, &b).await["title"], "Portes ouvertes");
    let since = app.cursor(&rob).await;
    assert_eq!(patch(&app, &tony, &b, json!({ "visibility": "private" })).await.status(), 200);
    assert!(
        app.events_since(&rob, since).await.iter().any(|e| e["type"] == "bijou.changed" && e["payload"] == json!({ "bijou_id": b["id"] })),
        "Rob is told"
    );
    let resp = app.auth_get(&rob, &format!("/bijoux/{}", b["id"].as_str().unwrap())).send().await.unwrap();
    assert_error(resp, 404, "not_found").await;
}

async fn remove_member(app: &TestApp, s: &Session, b: &Value, user: Uuid) -> reqwest::Response {
    app.auth_delete(s, &format!("/conversations/{}/members/{user}", conversation_of(b))).send().await.unwrap()
}

#[tokio::test]
async fn the_discussion_settings_are_managed_by_the_bijou() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let rob = app.register("Rob").await;
    let b = create_bijou(&app, &tony, draft("Les 30 ans de Rob")).await;
    let conv = conversation_of(&b);
    let media = app.insert_media(tony.user_id).await;
    for body in [
        json!({ "title": "Autre" }),
        json!({ "description": "Autre" }),
        json!({ "avatar_media_id": media }),
        json!({ "avatar_media_id": null }),
        json!({ "avatar_emoji": "🎂" }),
        json!({ "visibility": "public" }),
        json!({ "new_member_role": "admin" }),
        json!({ "title": "Autre", "quick_reactions": ["👍"] }),
    ] {
        let resp = app.auth_patch(&tony, &format!("/conversations/{conv}")).json(&body).send().await.unwrap();
        assert_error(resp, 400, "bijou_managed").await;
    }
    let qr: Option<Vec<String>> =
        sqlx::query_scalar("SELECT quick_reactions FROM conversations WHERE id = $1").bind(conv).fetch_one(&app.db).await.unwrap();
    assert_eq!(qr, None, "nothing was written");
    let resp = app.auth_patch(&tony, &format!("/conversations/{conv}")).json(&json!({ "quick_reactions": ["👍"] })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let resp = app.auth_post(&rob, &format!("/conversations/{conv}/join")).send().await.unwrap();
    assert_eq!(resp.status(), 404);
}

#[tokio::test]
async fn adding_from_the_settings_invites_and_removing_uninvites() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    let rob = app.register("Rob").await;
    let famille = app.create_group(&tony, "Famille", &[justin.user_id]).await;
    let b = create_bijou(
        &app,
        &tony,
        with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id], "origin_conversation_id": famille })),
    )
    .await;
    let conv = conversation_of(&b);
    let resp = app.auth_post(&tony, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": gabou.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let dto = fetch(&app, &tony, &b).await;
    let g = response_of(&dto, gabou.user_id).expect("Gabou invited");
    assert_eq!((g["status"].as_str(), g["invited_by"].as_str()), (Some("invited"), Some(tony.user_id.to_string().as_str())));
    assert_eq!(member_role(&app, &b, gabou.user_id).await, None, "invited, not in the discussion");
    // A guest of a private Bijou may not add anyone by default.
    respond(&app, &justin, &b, "going").await;
    let resp = app.auth_post(&justin, &format!("/conversations/{conv}/members")).json(&json!({ "user_id": rob.user_id })).send().await.unwrap();
    assert_error(resp, 403, "forbidden").await;

    let since = app.cursor(&justin).await;
    assert_eq!(remove_member(&app, &tony, &b, justin.user_id).await.status(), 204);
    assert_eq!(member_role(&app, &b, justin.user_id).await, None);
    assert!(response_of(&fetch(&app, &tony, &b).await, justin.user_id).is_none(), "uninvited");
    assert!(app.events_since(&justin, since).await.iter().any(|e| e["type"] == "bijou.changed"), "Justin is told");
    assert_error(app.auth_get(&justin, &format!("/bijoux/{}", b["id"].as_str().unwrap())).send().await.unwrap(), 404, "not_found").await;
    let card = app.messages(&tony, famille).await.into_iter().find(|m| m["bijou"].is_object()).expect("card");
    assert_eq!(card["bijou"]["going_preview"], json!([tony.user_id]), "the card follows");

    let p = create_bijou(&app, &tony, with(draft("Pique-nique"), json!({ "visibility": "public" }))).await;
    assert_eq!(respond(&app, &rob, &p, "going").await.status(), 200);
    assert_eq!(remove_member(&app, &tony, &p, rob.user_id).await.status(), 204);
    assert_eq!(fetch(&app, &rob, &p).await["my_status"], "declined");
    assert_eq!(member_role(&app, &p, rob.user_id).await, None);
    assert_eq!(respond(&app, &rob, &p, "going").await.status(), 200);
    assert_eq!(member_role(&app, &p, rob.user_id).await.as_deref(), Some("member"));

    // Leaving by oneself is answering « Non ».
    assert_eq!(remove_member(&app, &rob, &p, rob.user_id).await.status(), 204);
    assert_eq!(fetch(&app, &rob, &p).await["my_status"], "declined");
}

#[tokio::test]
async fn the_owner_cannot_leave_by_any_door() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    assert_error(remove_member(&app, &tony, &b, tony.user_id).await, 403, "forbidden").await;
    assert_error(respond(&app, &tony, &b, "declined").await, 403, "forbidden").await;
    respond(&app, &justin, &b, "going").await;
    app.set_role(&tony, conversation_of(&b), justin.user_id, "admin").await;
    assert_error(remove_member(&app, &justin, &b, tony.user_id).await, 403, "forbidden").await;
    let dto = fetch(&app, &tony, &b).await;
    assert_eq!(dto["my_status"], "going");
    assert_eq!(dto["owner_id"], tony.user_id.to_string());
    assert_eq!(member_role(&app, &b, tony.user_id).await.as_deref(), Some("admin"));
}

#[tokio::test]
async fn transferring_the_discussion_moves_the_bijou() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    respond(&app, &justin, &b, "going").await;
    let since = app.cursor(&justin).await;
    let resp = app.auth_put(&tony, &format!("/conversations/{}/owner", conversation_of(&b))).json(&json!({ "user_id": justin.user_id })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert!(app.events_since(&justin, since).await.iter().any(|e| e["type"] == "bijou.changed"));
    let dto = fetch(&app, &justin, &b).await;
    assert_eq!(dto["owner_id"], justin.user_id.to_string());
    assert_eq!(dto["organizer_ids"], json!([justin.user_id, tony.user_id]));
    assert_error(respond(&app, &justin, &b, "declined").await, 403, "forbidden").await;
    assert_eq!(respond(&app, &tony, &b, "declined").await.status(), 200);
}

#[tokio::test]
async fn a_deleted_owner_hands_over_or_cancels() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    register_push(&app, &justin, "tok-justin").await;
    let a = create_bijou(&app, &tony, with(draft("Apéro"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    respond(&app, &justin, &a, "going").await;
    respond(&app, &justin, &b, "going").await;
    app.set_role(&tony, conversation_of(&a), justin.user_id, "admin").await;
    let token: String = sqlx::query_scalar("UPDATE users SET calendar_feed_token = 'abc' WHERE id = $1 RETURNING calendar_feed_token")
        .bind(tony.user_id)
        .fetch_one(&app.db)
        .await
        .unwrap();
    assert_eq!(token, "abc");
    app.push.wait_for(2, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    let before = app.push.sent().len();

    let resp = app.auth_delete(&tony, "/users/me").json(&json!({ "password": "correct horse" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);

    let a_dto = fetch(&app, &justin, &a).await;
    assert_eq!(a_dto["owner_id"], justin.user_id.to_string());
    assert!(a_dto["cancelled_at"].is_null());
    assert!(response_of(&a_dto, tony.user_id).is_none());
    let owner: Option<Uuid> = sqlx::query_scalar("SELECT owner_user_id FROM conversations WHERE id = $1")
        .bind(conversation_of(&a))
        .fetch_one(&app.db)
        .await
        .unwrap();
    assert_eq!(owner, Some(justin.user_id));

    let b_dto = fetch(&app, &justin, &b).await;
    assert!(b_dto["cancelled_at"].is_string(), "{b_dto}");
    assert!(response_of(&b_dto, tony.user_id).is_none());
    // Cancelled for want of an organizer: the Bijou keeps its owner, even though the discussion passes to Justin.
    assert_eq!(b_dto["owner_id"], tony.user_id.to_string(), "{b_dto}");
    let owner: Option<Uuid> = sqlx::query_scalar("SELECT owner_user_id FROM conversations WHERE id = $1")
        .bind(conversation_of(&b))
        .fetch_one(&app.db)
        .await
        .unwrap();
    assert_eq!(owner, Some(justin.user_id));
    let lines: Vec<String> = app.messages(&justin, conversation_of(&b)).await.iter().filter_map(|m| m["body"].as_str().map(str::to_string)).collect();
    assert!(lines.iter().any(|l| l == "Tony a annulé le Bijou"), "{lines:?}");
    let sent = app.push.wait_for(before + 1, 2000).await;
    assert_eq!(sent[before].alert.as_ref().unwrap().title, "💎 Bijou annulé");

    let token: Option<String> = sqlx::query_scalar("SELECT calendar_feed_token FROM users WHERE id = $1").bind(tony.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(token, None);
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM bijou_responses WHERE user_id = $1").bind(tony.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(rows, 0);
}

/// Pins a Bijou's start and creation date straight in the database (the API only takes dates from now on).
async fn set_times(app: &TestApp, b: &Value, starts_at: OffsetDateTime, created_at: OffsetDateTime) {
    sqlx::query("UPDATE bijoux SET starts_at = $2, created_at = $3, eve_reminded_at = NULL, soon_reminded_at = NULL WHERE id = $1")
        .bind(bijou_id(b))
        .bind(starts_at)
        .bind(created_at)
        .execute(&app.db)
        .await
        .unwrap();
}

fn paris(date: time::Date, hour: u8) -> OffsetDateTime {
    bijsender::bijoux::text::from_paris(time::PrimitiveDateTime::new(date, time::Time::from_hms(hour, 0, 0).unwrap()))
}

#[tokio::test]
async fn the_eve_reminder_goes_to_those_who_did_not_answer() {
    use bijsender::bijoux::reminders::run_due_at;
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    register_push(&app, &justin, "tok-justin").await;
    register_push(&app, &gabou, "tok-gabou").await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id, gabou.user_id] }))).await;
    respond(&app, &gabou, &b, "going").await;
    assert_eq!(app.push.wait_for(2, 2000).await.len(), 2);

    let day = time::macros::date!(2026 - 11 - 14);
    let starts = paris(day, 21);
    set_times(&app, &b, starts, starts - Duration::days(3)).await;
    let before = paris(day.previous_day().unwrap(), 17);
    assert_eq!(run_due_at(&app.state, before).await.unwrap(), 0, "not yet 18 h");
    let evening = paris(day.previous_day().unwrap(), 18);
    assert_eq!(run_due_at(&app.state, evening).await.unwrap(), 1);
    let sent = app.push.wait_for(3, 2000).await;
    assert_eq!(sent.len(), 3);
    assert_eq!(sent[2].device_token, "tok-justin");
    let alert = sent[2].alert.as_ref().unwrap();
    assert_eq!((alert.title.as_str(), alert.body.as_str()), ("💎 Demain", "Les 30 ans de Rob · Tu n'as pas encore répondu"));

    assert_eq!(run_due_at(&app.state, evening + Duration::minutes(1)).await.unwrap(), 0);
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(app.push.sent().len(), 3, "once only");
}

#[tokio::test]
async fn the_soon_reminder_goes_to_going_and_maybe() {
    use bijsender::bijoux::reminders::run_due_at;
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    let rob = app.register("Rob").await;
    for (s, t) in [(&justin, "tok-justin"), (&gabou, "tok-gabou"), (&rob, "tok-rob")] {
        register_push(&app, s, t).await;
    }
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "location": "Chez Rob", "invite_user_ids": [justin.user_id, gabou.user_id, rob.user_id] }))).await;
    respond(&app, &justin, &b, "going").await;
    respond(&app, &gabou, &b, "maybe").await;
    assert_eq!(app.push.wait_for(3, 2000).await.len(), 3);

    let now = OffsetDateTime::now_utc();
    set_times(&app, &b, now + Duration::minutes(110), now - Duration::days(1)).await;
    assert_eq!(run_due_at(&app.state, now).await.unwrap(), 1);
    let sent = app.push.wait_for(5, 2000).await;
    assert_eq!(sent.len(), 5);
    let mut tokens: Vec<_> = sent[3..].iter().map(|n| n.device_token.clone()).collect();
    tokens.sort();
    assert_eq!(tokens, ["tok-gabou", "tok-justin"]);
    let alert = sent[3].alert.as_ref().unwrap();
    assert_eq!((alert.title.as_str(), alert.body.as_str()), ("💎 Dans 2 h", "Les 30 ans de Rob · Chez Rob"));
}

#[tokio::test]
async fn a_bijou_created_too_late_gets_no_reminder() {
    use bijsender::bijoux::reminders::run_due_at;
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    register_push(&app, &justin, "tok-justin").await;
    let b = create_bijou(&app, &tony, with(draft("Apéro"), json!({ "invite_user_ids": [justin.user_id] }))).await;
    respond(&app, &justin, &b, "going").await;
    assert_eq!(app.push.wait_for(1, 2000).await.len(), 1);

    let now = OffsetDateTime::now_utc();
    set_times(&app, &b, now + Duration::minutes(100), now - Duration::minutes(10)).await;
    assert_eq!(run_due_at(&app.state, now).await.unwrap(), 0);
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(app.push.sent().len(), 1);
    let (eve, soon): (Option<OffsetDateTime>, Option<OffsetDateTime>) =
        sqlx::query_as("SELECT eve_reminded_at, soon_reminded_at FROM bijoux WHERE id = $1").bind(bijou_id(&b)).fetch_one(&app.db).await.unwrap();
    assert!(eve.is_none() && soon.is_none());
}

#[tokio::test]
async fn a_late_move_skips_the_reminders() {
    use bijsender::bijoux::reminders::run_due_at;
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    register_push(&app, &justin, "tok-justin").await;
    register_push(&app, &gabou, "tok-gabou").await;
    let b = create_bijou(&app, &tony, with(draft("Apéro"), json!({ "invite_user_ids": [justin.user_id, gabou.user_id] }))).await;
    respond(&app, &gabou, &b, "going").await;
    let created = OffsetDateTime::now_utc() - Duration::days(3);
    sqlx::query("UPDATE bijoux SET created_at = $2 WHERE id = $1").bind(bijou_id(&b)).bind(created).execute(&app.db).await.unwrap();
    let now = OffsetDateTime::now_utc();
    let moved = (now + Duration::minutes(60)).replace_second(0).unwrap().replace_nanosecond(0).unwrap();
    assert_eq!(patch(&app, &tony, &b, json!({ "starts_at": moved.format(&Rfc3339).unwrap() })).await.status(), 200);
    assert_eq!(app.push.wait_for(4, 2000).await.len(), 4); // two invitations, two « Nouvelle heure »

    assert_eq!(run_due_at(&app.state, now).await.unwrap(), 0);
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(app.push.sent().len(), 4, "no reminder");
    let (eve, soon): (Option<OffsetDateTime>, Option<OffsetDateTime>) =
        sqlx::query_as("SELECT eve_reminded_at, soon_reminded_at FROM bijoux WHERE id = $1").bind(bijou_id(&b)).fetch_one(&app.db).await.unwrap();
    assert!(eve.is_some() && soon.is_some(), "marked done without sending");
}

async fn calendar_feed(app: &TestApp, s: &Session) -> Value {
    let resp = app.auth_get(s, "/me/calendar-feed").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    resp.json().await.unwrap()
}

/// The path of a subscription address, from its `https_url`.
fn feed_path(feed: &Value) -> String {
    let url = feed["https_url"].as_str().unwrap();
    url[url.find("/agenda/").unwrap()..].to_string()
}

fn sequence_of(ics: &str) -> i32 {
    ics.lines().find_map(|l| l.strip_prefix("SEQUENCE:")).unwrap().trim().parse().unwrap()
}

#[tokio::test]
async fn the_calendar_feed_lists_my_going_bijoux_and_its_link_can_be_changed() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let feed = calendar_feed(&app, &tony).await;
    assert!(feed["url"].as_str().unwrap().starts_with("webcal://"));
    assert!(feed["https_url"].as_str().unwrap().ends_with(".ics"));
    assert_eq!(feed["offered"], false);
    assert_eq!(calendar_feed(&app, &tony).await["url"], feed["url"], "the address is kept");
    let resp = app.auth_post(&tony, "/me/calendar-feed/offered").send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert_eq!(calendar_feed(&app, &tony).await["offered"], true);

    let body = with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id], "location": "Chez Rob, Lyon" }));
    let a = create_bijou(&app, &tony, body).await;
    assert_eq!(respond(&app, &justin, &a, "maybe").await.status(), 200);
    let justin_feed = calendar_feed(&app, &justin).await;

    let resp = app.get(&feed_path(&feed)).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["content-type"], "text/calendar; charset=utf-8");
    assert_eq!(resp.headers()["cache-control"], "no-cache");
    let ics = resp.text().await.unwrap();
    let id = a["id"].as_str().unwrap();
    assert!(ics.starts_with("BEGIN:VCALENDAR\r\n") && ics.ends_with("END:VCALENDAR\r\n"));
    assert!(ics.contains(&format!("UID:{id}@")));
    assert!(ics.contains("SUMMARY:💎 Les 30 ans de Rob\r\n"));
    assert!(ics.contains("LOCATION:Chez Rob\\, Lyon\r\n"));
    assert!(ics.contains("STATUS:CONFIRMED\r\n"));
    let justin_ics = app.get(&feed_path(&justin_feed)).send().await.unwrap().text().await.unwrap();
    assert!(!justin_ics.contains(id), "a maybe is not in the feed");
    assert_eq!(respond(&app, &justin, &a, "going").await.status(), 200);
    let justin_ics = app.get(&feed_path(&justin_feed)).send().await.unwrap().text().await.unwrap();
    assert!(justin_ics.contains(id));

    for path in ["/agenda/unknown.ics", &format!("{}x", feed_path(&feed)), &feed_path(&feed).replace(".ics", ""), "/agenda/.ics"] {
        let resp = app.get(path).send().await.unwrap();
        assert_eq!(resp.status(), 404, "{path}");
        assert!(resp.headers()["content-type"].to_str().unwrap().starts_with("application/json"));
    }

    let before = sequence_of(&ics);
    assert_eq!(app.auth_post(&tony, &format!("/bijoux/{id}/cancel")).send().await.unwrap().status(), 200);
    let ics = app.get(&feed_path(&feed)).send().await.unwrap().text().await.unwrap();
    assert!(ics.contains("STATUS:CANCELLED\r\n"));
    assert!(ics.contains("SUMMARY:❌ Annulé · 💎 ") && ics.contains("TRANSP:TRANSPARENT\r\n"), "{ics}");
    assert!(sequence_of(&ics) > before);

    let resp = app.auth_post(&tony, "/me/calendar-feed/reset").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let renewed: Value = resp.json().await.unwrap();
    assert_ne!(renewed["url"], feed["url"]);
    assert_eq!(app.get(&feed_path(&feed)).send().await.unwrap().status(), 404);
    assert_eq!(app.get(&feed_path(&renewed)).send().await.unwrap().status(), 200);
    assert_eq!(renewed["offered"], true);
}

#[tokio::test]
async fn the_calendar_feed_needs_a_sign_in_to_get_its_address() {
    let app = TestApp::spawn().await;
    assert_eq!(app.get("/me/calendar-feed").send().await.unwrap().status(), 401);
}

#[tokio::test]
async fn the_ai_reads_cards_and_the_discussion_head_line() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let bot = Uuid::parse_str(common::BOT_ID).unwrap();
    let famille = app.create_group(&tony, "Famille", &[justin.user_id, bot]).await;

    // A card alone calls no one.
    let public = create_bijou(&app, &tony, with(draft("Pique-nique"), json!({
        "origin_conversation_id": famille, "location": "Le Parc", "visibility": "public",
    }))).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.ai.calls().is_empty(), "a card is not a mention");

    // A public card: the AI reads the place and the counts.
    app.send_text(&tony, famille, "@ia c'est quand ?").await;
    app.wait_bot_messages(famille, 1).await;
    let prompt = app.ai.calls().last().unwrap().messages[0].content.clone();
    assert!(prompt.contains("Tony: [bijou] Pique-nique, ") && prompt.contains("Le Parc, 1 participe"), "{prompt}");

    // A private card: the shared form only, never the place.
    create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({
        "origin_conversation_id": famille, "location": "Le Perchoir", "invite_user_ids": [justin.user_id],
    }))).await;
    app.send_text(&tony, famille, "@ia et l'autre ?").await;
    app.wait_bot_messages(famille, 2).await;
    let call = app.ai.calls().last().unwrap().clone();
    let prompt = &call.messages[0].content;
    assert!(prompt.contains("[bijou] Les 30 ans de Rob, ") && prompt.contains("sur invitation"), "{prompt}");
    assert!(!prompt.contains("Perchoir") && !call.system.contains("Perchoir"), "the private place leaked: {prompt}");
    assert!(!call.system.contains("Bijou de cette discussion"), "Famille is not a discussion");

    // In the discussion of the public Bijou: the full line comes first in the system prompt.
    let discussion = conversation_of(&public);
    app.send_text(&tony, discussion, "@ia on apporte quoi ?").await;
    app.wait_bot_messages(discussion, 1).await;
    let system = app.ai.calls().last().unwrap().system.clone();
    assert!(system.contains("Bijou de cette discussion : [bijou] Pique-nique, "), "{system}");
    assert!(system.contains("Le Parc"), "{system}");
    assert!(system.find("Membres :").unwrap() < system.find("Bijou de cette discussion").unwrap());
}

// Final review fixes.

#[tokio::test]
async fn ends_at_only_keeps_the_reminders() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let b = create_bijou(&app, &tony, draft("Apéro")).await;
    sqlx::query("UPDATE bijoux SET eve_reminded_at = now(), soon_reminded_at = now() WHERE id = $1").bind(bijou_id(&b)).execute(&app.db).await.unwrap();
    let starts = OffsetDateTime::parse(b["starts_at"].as_str().unwrap(), &Rfc3339).unwrap();
    let ends = (starts + Duration::hours(3)).format(&Rfc3339).unwrap();
    assert_eq!(patch(&app, &tony, &b, json!({ "ends_at": ends })).await.status(), 200);
    let (eve, soon): (Option<OffsetDateTime>, Option<OffsetDateTime>) =
        sqlx::query_as("SELECT eve_reminded_at, soon_reminded_at FROM bijoux WHERE id = $1").bind(bijou_id(&b)).fetch_one(&app.db).await.unwrap();
    assert!(eve.is_some() && soon.is_some(), "a new end alone does not re-arm the reminders");
}

#[tokio::test]
async fn going_private_takes_the_place_out_of_the_card_body() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let rob = app.register("Rob").await;
    let famille = app.create_group(&tony, "Famille", &[rob.user_id]).await;
    let b = create_bijou(&app, &tony, with(draft("Apéro"), json!({
        "origin_conversation_id": famille, "visibility": "public", "location": "Le Perchoir",
    }))).await;
    assert!(last_message(&app, &rob, famille).await["body"].as_str().unwrap().contains("Le Perchoir"));
    let since = app.cursor(&rob).await;
    assert_eq!(patch(&app, &tony, &b, json!({ "visibility": "private", "title": "Apéro surprise" })).await.status(), 200);
    let card = last_message(&app, &rob, famille).await;
    let body = card["body"].as_str().unwrap();
    assert!(!body.contains("Le Perchoir"), "{body}");
    assert!(body.starts_with("💎 Bijou : Apéro surprise"), "{body}");
    let stored: Vec<String> = sqlx::query_scalar("SELECT body FROM messages WHERE kind = 'bijou'").fetch_all(&app.db).await.unwrap();
    assert!(stored.iter().all(|b| !b.contains("Le Perchoir")), "{stored:?}");
    for e in app.events_since(&rob, since).await {
        assert!(!e.to_string().contains("Le Perchoir"), "leak: {e}");
    }
}

#[tokio::test]
async fn an_invitation_and_its_card_push_once() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    register_push(&app, &justin, "tok-justin").await;
    register_push(&app, &gabou, "tok-gabou").await;
    let famille = app.create_group(&tony, "Famille", &[justin.user_id, gabou.user_id]).await;
    let b = create_bijou(&app, &tony, with(draft("Apéro"), json!({ "origin_conversation_id": famille, "invite_user_ids": [justin.user_id] }))).await;
    app.push.wait_for(2, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    let mut got: Vec<_> = app.push.sent().iter().map(|n| (n.device_token.clone(), n.alert.as_ref().unwrap().title.clone())).collect();
    got.sort();
    assert_eq!(got, [("tok-gabou".to_string(), "Tony dans Famille".to_string()), ("tok-justin".to_string(), "💎 Tony t'invite".to_string())]);

    // Shared with « invite everyone »: the newly invited get the invitation only.
    let rob = app.register("Rob").await;
    register_push(&app, &rob, "tok-rob").await;
    let potes = app.create_group(&tony, "Potes", &[justin.user_id, rob.user_id]).await;
    let resp = share(&app, &tony, &b, json!({ "conversation_id": potes, "client_id": Uuid::new_v4(), "invite_members": true })).await;
    assert_eq!(resp.status(), 201);
    app.push.wait_for(4, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    let mut got: Vec<_> = app.push.sent().iter().skip(2).map(|n| (n.device_token.clone(), n.alert.as_ref().unwrap().title.clone())).collect();
    got.sort();
    assert_eq!(got, [("tok-justin".to_string(), "Tony dans Potes".to_string()), ("tok-rob".to_string(), "💎 Tony t'invite".to_string())]);
}

#[tokio::test]
async fn a_guest_who_said_no_may_not_invite_nor_share() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    let potes = app.create_group(&justin, "Potes", &[gabou.user_id]).await;
    let b = create_bijou(&app, &tony, with(draft("Apéro"), json!({ "invite_user_ids": [justin.user_id], "guests_can_invite": true }))).await;
    respond(&app, &justin, &b, "declined").await;
    assert_error(invite(&app, &justin, &b, &[gabou.user_id]).await, 403, "forbidden").await;
    let body = json!({ "conversation_id": potes, "client_id": Uuid::new_v4(), "invite_members": false });
    assert_error(share(&app, &justin, &b, body.clone()).await, 403, "forbidden").await;
    respond(&app, &justin, &b, "maybe").await;
    assert_eq!(invite(&app, &justin, &b, &[gabou.user_id]).await.status(), 200);
    assert_eq!(share(&app, &justin, &b, body).await.status(), 201);
}

#[tokio::test]
async fn the_ai_is_never_removed_from_a_discussion() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let b = create_bijou(&app, &tony, draft("Apéro")).await;
    let ia: Uuid = IA.parse().unwrap();
    assert_error(remove_member(&app, &tony, &b, ia).await, 403, "forbidden").await;
    assert_eq!(member_role(&app, &b, ia).await.as_deref(), Some("member"));
}

#[tokio::test]
async fn create_trims_client_id_and_caps_invitations() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let mut body = draft("Apéro");
    body["client_id"] = json!("  abc  ");
    let b = create_bijou(&app, &tony, body.clone()).await;
    body["client_id"] = json!("abc");
    let resp = app.auth_post(&tony, "/bijoux").json(&body).send().await.unwrap();
    assert_eq!(resp.status(), 200, "the same client_id once trimmed");
    let again: Value = resp.json().await.unwrap();
    assert_eq!(again["id"], b["id"]);
    body["client_id"] = json!("   ");
    assert_error(app.auth_post(&tony, "/bijoux").json(&body).send().await.unwrap(), 400, "bad_request").await;

    // A real person 201 times: only the count is refused.
    let rob = app.register("Rob").await;
    let many = vec![rob.user_id; 201];
    let resp = app.auth_post(&tony, "/bijoux").json(&with(draft("Fête"), json!({ "invite_user_ids": many }))).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    assert_error(invite(&app, &tony, &b, &many).await, 400, "bad_request").await;
}

async fn uninvite(app: &TestApp, s: &Session, b: &Value, user: Uuid) -> reqwest::Response {
    app.auth_delete(s, &format!("/bijoux/{}/invitations/{user}", b["id"].as_str().unwrap())).send().await.unwrap()
}

#[tokio::test]
async fn an_organizer_uninvites_whoever_and_only_going_or_maybe_are_told() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    let rob = app.register("Rob").await;
    let lea = app.register("Léa").await;
    for (s, t) in [(&justin, "tok-justin"), (&gabou, "tok-gabou"), (&rob, "tok-rob"), (&lea, "tok-lea")] {
        register_push(&app, s, t).await;
    }
    let invited = [justin.user_id, gabou.user_id, rob.user_id, lea.user_id];
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": invited }))).await;
    app.push.wait_for(4, 2000).await;
    respond(&app, &gabou, &b, "going").await;
    respond(&app, &rob, &b, "declined").await;
    respond(&app, &lea, &b, "maybe").await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    let before = app.push.sent().len();

    // No answer yet: gone, the Bijou is hidden from them, nobody is told.
    let since = app.cursor(&justin).await;
    let resp = uninvite(&app, &tony, &b, justin.user_id).await;
    assert_eq!(resp.status(), 200);
    let dto: Value = resp.json().await.unwrap();
    assert!(response_of(&dto, justin.user_id).is_none(), "uninvited");
    assert_eq!(dto["my_status"], "going", "seen by the caller");
    assert!(app.events_since(&justin, since).await.iter().any(|e| e["type"] == "bijou.changed"), "Justin is told");
    assert_error(app.auth_get(&justin, &format!("/bijoux/{}", b["id"].as_str().unwrap())).send().await.unwrap(), 404, "not_found").await;
    assert_error(uninvite(&app, &tony, &b, justin.user_id).await, 404, "not_found").await;

    // « Non »: gone, not told.
    assert_eq!(uninvite(&app, &tony, &b, rob.user_id).await.status(), 200);
    assert!(response_of(&fetch(&app, &tony, &b).await, rob.user_id).is_none());

    // « Je participe »: leaves the discussion and is told.
    assert_eq!(member_role(&app, &b, gabou.user_id).await.as_deref(), Some("member"));
    assert_eq!(uninvite(&app, &tony, &b, gabou.user_id).await.status(), 200);
    assert_eq!(member_role(&app, &b, gabou.user_id).await, None);
    let dto = fetch(&app, &tony, &b).await;
    assert!(response_of(&dto, gabou.user_id).is_none());
    assert_eq!(dto["counts"], json!({ "going": 1, "maybe": 1, "invited": 0 }));

    // « Peut-être »: told too.
    assert_eq!(uninvite(&app, &tony, &b, lea.user_id).await.status(), 200);

    let sent = app.push.wait_for(before + 2, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(app.push.sent().len(), before + 2, "Gabou and Léa only: {sent:?}");
    let mut tokens: Vec<_> = sent[before..].iter().map(|n| n.device_token.clone()).collect();
    tokens.sort();
    assert_eq!(tokens, ["tok-gabou", "tok-lea"]);
    for n in &sent[before..] {
        let alert = n.alert.as_ref().unwrap();
        assert_eq!(alert.title, "💎 Retiré du Bijou");
        assert_eq!(alert.body, "Les 30 ans de Rob · Tony t'a retiré");
    }
}

#[tokio::test]
async fn uninviting_from_a_public_bijou_answers_no_for_them() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let rob = app.register("Rob").await;
    let p = create_bijou(&app, &tony, with(draft("Pique-nique"), json!({ "visibility": "public" }))).await;
    assert_eq!(respond(&app, &rob, &p, "going").await.status(), 200);
    let resp = uninvite(&app, &tony, &p, rob.user_id).await;
    assert_eq!(resp.status(), 200);
    let dto: Value = resp.json().await.unwrap();
    assert_eq!(response_of(&dto, rob.user_id).unwrap()["status"], "declined");
    assert_eq!(member_role(&app, &p, rob.user_id).await, None);
    assert_eq!(fetch(&app, &rob, &p).await["my_status"], "declined");
    assert_error(uninvite(&app, &tony, &p, rob.user_id).await, 404, "not_found").await;
    // Someone never invited, or an unknown id: nothing to take back, and no « Non » made up for them.
    let gabou = app.register("Gabou").await;
    assert_error(uninvite(&app, &tony, &p, gabou.user_id).await, 404, "not_found").await;
    assert!(fetch(&app, &gabou, &p).await["my_status"].is_null());
    assert_error(uninvite(&app, &tony, &p, Uuid::new_v4()).await, 404, "not_found").await;
}

#[tokio::test]
async fn uninviting_takes_an_organizer_never_the_owner_nor_the_ai_and_an_open_bijou() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    let rob = app.register("Rob").await;
    let b = create_bijou(&app, &tony, with(draft("Fête"), json!({ "invite_user_ids": [justin.user_id, gabou.user_id] }))).await;
    respond(&app, &justin, &b, "going").await;
    assert_error(uninvite(&app, &justin, &b, gabou.user_id).await, 403, "forbidden").await;
    assert_error(uninvite(&app, &rob, &b, gabou.user_id).await, 404, "not_found").await;
    assert_error(uninvite(&app, &tony, &b, tony.user_id).await, 403, "forbidden").await;
    assert_error(uninvite(&app, &tony, &b, IA.parse().unwrap()).await, 403, "forbidden").await;
    app.set_role(&tony, conversation_of(&b), justin.user_id, "admin").await;
    assert_error(uninvite(&app, &justin, &b, tony.user_id).await, 403, "forbidden").await;
    assert_eq!(uninvite(&app, &justin, &b, gabou.user_id).await.status(), 200, "any organizer");
    assert_error(uninvite(&app, &tony, &b, rob.user_id).await, 404, "not_found").await;

    let c = create_bijou(&app, &tony, with(draft("Annulé"), json!({ "invite_user_ids": [rob.user_id] }))).await;
    assert_eq!(cancel(&app, &tony, &c).await.status(), 200);
    assert_error(uninvite(&app, &tony, &c, rob.user_id).await, 409, "bijou_closed").await;
}

#[tokio::test]
async fn removing_from_the_discussion_tells_the_same_way() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let gabou = app.register("Gabou").await;
    register_push(&app, &justin, "tok-justin").await;
    register_push(&app, &gabou, "tok-gabou").await;
    let b = create_bijou(&app, &tony, with(draft("Les 30 ans de Rob"), json!({ "invite_user_ids": [justin.user_id, gabou.user_id] }))).await;
    app.push.wait_for(2, 2000).await;
    respond(&app, &justin, &b, "maybe").await;
    respond(&app, &gabou, &b, "going").await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    let before = app.push.sent().len();

    // Leaving by oneself tells nobody.
    assert_eq!(remove_member(&app, &gabou, &b, gabou.user_id).await.status(), 204);
    assert_eq!(remove_member(&app, &tony, &b, justin.user_id).await.status(), 204);
    let sent = app.push.wait_for(before + 1, 2000).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert_eq!(app.push.sent().len(), before + 1, "Justin only: {sent:?}");
    assert_eq!(sent[before].device_token, "tok-justin");
    let alert = sent[before].alert.as_ref().unwrap();
    assert_eq!((alert.title.as_str(), alert.body.as_str()), ("💎 Retiré du Bijou", "Les 30 ans de Rob · Tony t'a retiré"));
}
