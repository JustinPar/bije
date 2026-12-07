//! The Bijoux of a conversation (spec docs/superpowers/specs/2026-11-20-conversation-bijoux-design.md):
//! `GET /conversations/{id}/bijoux` for its page of details, and `include_bijoux` of `GET /search/messages`.

mod common;

use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use time::{format_description::well_known::Rfc3339, Duration, OffsetDateTime};
use uuid::Uuid;

fn in_days(d: i64) -> String {
    let t = OffsetDateTime::now_utc() + Duration::days(d);
    let t = t.replace_minute(0).unwrap().replace_second(0).unwrap().replace_nanosecond(0).unwrap();
    t.format(&Rfc3339).unwrap()
}

async fn create_bijou(app: &TestApp, s: &Session, title: &str, extra: Value) -> Value {
    let mut body = json!({ "client_id": Uuid::new_v4().to_string(), "title": title, "starts_at": in_days(3) });
    for (k, v) in extra.as_object().unwrap() {
        body[k] = v.clone();
    }
    let resp = app.auth_post(s, "/bijoux").json(&body).send().await.unwrap();
    assert_eq!(resp.status(), 201, "create bijou failed");
    resp.json().await.unwrap()
}

fn id_of(v: &Value) -> Uuid {
    v["id"].as_str().unwrap().parse().unwrap()
}

fn discussion(b: &Value) -> Uuid {
    b["conversation_id"].as_str().unwrap().parse().unwrap()
}

async fn bijoux_of(app: &TestApp, s: &Session, conv: Uuid) -> Vec<String> {
    let resp = app.auth_get(s, &format!("/conversations/{conv}/bijoux")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let page: Value = resp.json().await.unwrap();
    page["bijoux"].as_array().unwrap().iter().map(|b| b["title"].as_str().unwrap().to_string()).collect()
}

async fn respond(app: &TestApp, s: &Session, b: &Value, status: &str) {
    let resp = app.auth_put(s, &format!("/bijoux/{}/response", b["id"].as_str().unwrap())).json(&json!({ "status": status })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
}

#[tokio::test]
async fn a_conversation_lists_the_bijoux_born_in_it_that_i_see() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    let famille = app.create_group(&tony, "Famille", &[justin.user_id, rob.user_id]).await;
    let amis = app.create_group(&tony, "Amis", &[justin.user_id]).await;
    let origin = |c: Uuid| json!({ "origin_conversation_id": c });

    let later = create_bijou(&app, &tony, "Plus tard", json!({ "origin_conversation_id": famille, "starts_at": in_days(9), "visibility": "public" })).await;
    let soon = create_bijou(&app, &tony, "Bientôt", json!({ "origin_conversation_id": famille, "starts_at": in_days(2), "invite_user_ids": [justin.user_id] })).await;
    let old = create_bijou(&app, &tony, "Passé", json!({ "origin_conversation_id": famille, "visibility": "public" })).await;
    let older = create_bijou(&app, &tony, "Plus ancien", json!({ "origin_conversation_id": famille, "visibility": "public" })).await;
    sqlx::query("UPDATE bijoux SET starts_at = now() - interval '7 hours', ends_at = NULL WHERE id = $1").bind(id_of(&old)).execute(&app.db).await.unwrap();
    sqlx::query("UPDATE bijoux SET starts_at = now() - interval '3 days', ends_at = NULL WHERE id = $1").bind(id_of(&older)).execute(&app.db).await.unwrap();
    let cancelled = create_bijou(&app, &tony, "Annulé", json!({ "origin_conversation_id": famille, "starts_at": in_days(4), "visibility": "public" })).await;
    let resp = app.auth_post(&tony, &format!("/bijoux/{}/cancel", cancelled["id"].as_str().unwrap())).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    create_bijou(&app, &tony, "Ailleurs", origin(amis)).await;
    create_bijou(&app, &tony, "Sans origine", json!({})).await;
    // A Bijou created from a Bijou's discussion belongs to that discussion, not to its grandparent.
    create_bijou(&app, &tony, "Petit-enfant", json!({ "origin_conversation_id": discussion(&later), "visibility": "public" })).await;

    // Upcoming soonest first (the cancelled one at its date), then past latest first.
    assert_eq!(bijoux_of(&app, &tony, famille).await, ["Bientôt", "Annulé", "Plus tard", "Passé", "Plus ancien"]);
    assert_eq!(bijoux_of(&app, &justin, famille).await, ["Bientôt", "Annulé", "Plus tard", "Passé", "Plus ancien"]);
    // Rob is in the conversation but not invited to the private one.
    assert_eq!(bijoux_of(&app, &rob, famille).await, ["Annulé", "Plus tard", "Passé", "Plus ancien"]);
    // Whoever said no still sees it, as on the Bijoux tab.
    respond(&app, &justin, &soon, "declined").await;
    assert_eq!(bijoux_of(&app, &justin, famille).await.first().map(String::as_str), Some("Bientôt"));
    assert_eq!(bijoux_of(&app, &tony, discussion(&later)).await, ["Petit-enfant"]);

    // Full BijouDto, my answer included.
    let resp = app.auth_get(&rob, &format!("/conversations/{famille}/bijoux")).send().await.unwrap();
    let page: Value = resp.json().await.unwrap();
    let first = &page["bijoux"][0];
    assert_eq!(first["origin_conversation_id"], famille.to_string());
    assert!(first["my_status"].is_null() && first["counts"]["going"] == 1, "{first}");

    // Outside the conversation: 403, as for its messages.
    let bob = app.register("Bob").await;
    assert_error(app.auth_get(&bob, &format!("/conversations/{famille}/bijoux")).send().await.unwrap(), 403, "not_member").await;
    assert_error(app.auth_get(&bob, &format!("/conversations/{}/bijoux", Uuid::new_v4())).send().await.unwrap(), 403, "not_member").await;
    assert_eq!(app.get(&format!("/conversations/{famille}/bijoux")).send().await.unwrap().status(), 401);
}

async fn search(app: &TestApp, s: &Session, query: &str) -> Vec<(String, String)> {
    let resp = app.auth_get(s, &format!("/search/messages?{query}")).send().await.unwrap();
    assert_eq!(resp.status(), 200, "{query}");
    let page: Value = resp.json().await.unwrap();
    page["messages"]
        .as_array()
        .unwrap()
        .iter()
        .map(|m| (m["conversation_id"].as_str().unwrap().to_string(), m["body"].as_str().unwrap().to_string()))
        .collect()
}

#[tokio::test]
async fn searching_a_conversation_can_include_the_discussions_of_its_bijoux() {
    let app = TestApp::spawn().await;
    let tony = app.register("Tony").await;
    let justin = app.register("Justin").await;
    let rob = app.register("Rob").await;
    let famille = app.create_group(&tony, "Famille", &[justin.user_id, rob.user_id]).await;
    let amis = app.create_group(&tony, "Amis", &[justin.user_id]).await;
    let child = create_bijou(&app, &tony, "Pique-nique", json!({ "origin_conversation_id": famille, "invite_user_ids": [justin.user_id, rob.user_id] })).await;
    let elsewhere = create_bijou(&app, &tony, "Resto", json!({ "origin_conversation_id": amis, "invite_user_ids": [justin.user_id] })).await;
    let grandchild = create_bijou(&app, &tony, "Après le pique-nique", json!({ "origin_conversation_id": discussion(&child), "invite_user_ids": [justin.user_id] })).await;
    respond(&app, &justin, &child, "going").await;
    respond(&app, &justin, &elsewhere, "going").await;
    respond(&app, &justin, &grandchild, "going").await;

    app.send_text(&tony, famille, "On apporte une nappe ?").await;
    app.send_text(&tony, discussion(&child), "Qui apporte la nappe ?").await;
    app.send_text(&tony, discussion(&elsewhere), "nappe en papier").await;
    app.send_text(&tony, discussion(&grandchild), "la nappe est sale").await;

    let (f, c) = (famille.to_string(), discussion(&child).to_string());
    let q = format!("q=nappe&conversation_id={famille}");
    // Without the flag: the conversation only, as before.
    assert_eq!(search(&app, &justin, &q).await, [(f.clone(), "On apporte une nappe ?".to_string())]);
    assert_eq!(search(&app, &justin, &format!("{q}&include_bijoux=false")).await.len(), 1);
    // With it: its Bijoux' discussions too, newest first, each message with its own conversation; never a
    // Bijou of another conversation, nor a grandchild.
    let both = search(&app, &justin, &format!("{q}&include_bijoux=true")).await;
    assert_eq!(both, [(c.clone(), "Qui apporte la nappe ?".to_string()), (f.clone(), "On apporte une nappe ?".to_string())]);
    // Only the discussions I am a member of: Rob has not answered yet.
    assert_eq!(search(&app, &rob, &format!("{q}&include_bijoux=true")).await, [(f.clone(), "On apporte une nappe ?".to_string())]);
    // Saying no leaves the discussion, and its messages leave the results.
    respond(&app, &justin, &child, "declined").await;
    assert_eq!(search(&app, &justin, &format!("{q}&include_bijoux=true")).await.len(), 1);
    // Ignored without a conversation: everywhere, as before.
    assert_eq!(search(&app, &tony, "q=nappe&include_bijoux=true").await.len(), 4);
    assert_eq!(app.auth_get(&tony, &format!("/search/messages?{q}&include_bijoux=maybe")).send().await.unwrap().status(), 400);
}
