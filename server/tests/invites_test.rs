//! Invitations made from the app (docs/superpowers/specs/2026-12-27-one-click-server-design.md): `POST /invites`,
//! `GET /invites`, `DELETE /invites/{code}`, who invited whom.
mod common;

use common::{assert_error, TestApp};
use serde_json::{json, Value};
use uuid::Uuid;

async fn create(app: &TestApp, s: &common::Session, body: Value) -> reqwest::Response {
    app.auth_post(s, "/invites").json(&body).send().await.unwrap()
}

async fn list(app: &TestApp, s: &common::Session) -> Vec<Value> {
    let resp = app.auth_get(s, "/invites").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: Value = resp.json().await.unwrap();
    body["invites"].as_array().unwrap().clone()
}

fn days_between(invite: &Value) -> i64 {
    let parse = |k: &str| time::OffsetDateTime::parse(invite[k].as_str().unwrap(), &time::format_description::well_known::Rfc3339).unwrap();
    (parse("expires_at") - parse("created_at")).whole_hours().div_euclid(24)
}

#[tokio::test]
async fn an_invitation_made_in_the_app_signs_someone_up() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let resp = create(&app, &lea, json!({})).await;
    assert_eq!(resp.status(), 201);
    let invite: Value = resp.json().await.unwrap();
    let code = invite["code"].as_str().unwrap().to_string();
    assert_eq!(code.len(), 16);
    assert_eq!(invite["link"], format!("http://localhost/invite/{code}"));
    assert_eq!(invite["uses_left"], 1);
    assert_eq!(days_between(&invite), 7);

    let max = app.register_with(&code, "Max").await;
    let invited_by: Option<Uuid> = sqlx::query_scalar("SELECT invited_by FROM users WHERE id = $1").bind(max.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(invited_by, Some(lea.user_id));
    // Used up: no longer listed, no longer valid.
    assert!(list(&app, &lea).await.is_empty());
    let again = app
        .post("/auth/register")
        .json(&json!({ "invite_code": code, "display_name": "Zoé", "password": "correct horse" }))
        .send()
        .await
        .unwrap();
    assert_error(again, 400, "invalid_invite").await;
    // `server invite` leaves it empty.
    let tom = app.register("Tom").await;
    let invited_by: Option<Uuid> = sqlx::query_scalar("SELECT invited_by FROM users WHERE id = $1").bind(tom.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(invited_by, None);
}

#[tokio::test]
async fn uses_and_days_are_bounded() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let many: Value = create(&app, &lea, json!({ "uses": 20, "days": 30 })).await.json().await.unwrap();
    assert_eq!(many["uses_left"], 20);
    assert_eq!(days_between(&many), 30);
    let nulls = create(&app, &lea, json!({ "uses": null, "days": null })).await;
    assert_eq!(nulls.status(), 201);
    for body in [json!({ "uses": 0 }), json!({ "uses": 21 }), json!({ "days": 0 }), json!({ "days": 31 }), json!({ "uses": -3 })] {
        assert_error(create(&app, &lea, body.clone()).await, 400, "bad_request").await;
    }
    assert_eq!(list(&app, &lea).await.len(), 2);
}

#[tokio::test]
async fn twenty_active_invitations_at_most() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    for _ in 0..20 {
        assert_eq!(create(&app, &lea, json!({})).await.status(), 201);
    }
    assert_error(create(&app, &lea, json!({})).await, 400, "bad_request").await;
    // Someone else's count is their own.
    assert_eq!(create(&app, &tom, json!({})).await.status(), 201);
    // An expired one no longer counts.
    sqlx::query("UPDATE invites SET expires_at = now() - interval '1 minute' WHERE code = (SELECT code FROM invites WHERE created_by = $1 LIMIT 1)")
        .bind(lea.user_id)
        .execute(&app.db)
        .await
        .unwrap();
    assert_eq!(list(&app, &lea).await.len(), 19);
    assert_eq!(create(&app, &lea, json!({})).await.status(), 201);
}

#[tokio::test]
async fn the_list_holds_my_active_invitations_most_recent_first() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let mut codes = Vec::new();
    for uses in [1, 10, 3] {
        let invite: Value = create(&app, &lea, json!({ "uses": uses })).await.json().await.unwrap();
        codes.push(invite["code"].as_str().unwrap().to_string());
        tokio::time::sleep(std::time::Duration::from_millis(5)).await;
    }
    create(&app, &tom, json!({})).await;
    app.create_invite(1).await;
    let listed = list(&app, &lea).await;
    let listed_codes: Vec<&str> = listed.iter().map(|i| i["code"].as_str().unwrap()).collect();
    assert_eq!(listed_codes, vec![codes[2].as_str(), codes[1].as_str(), codes[0].as_str()]);
    assert_eq!(listed[1]["uses_left"], 10);
    assert!(listed[0]["link"].as_str().unwrap().ends_with(&codes[2]));
}

#[tokio::test]
async fn i_withdraw_only_my_own_invitations() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let invite: Value = create(&app, &lea, json!({})).await.json().await.unwrap();
    let code = invite["code"].as_str().unwrap();
    assert_error(app.auth_delete(&tom, &format!("/invites/{code}")).send().await.unwrap(), 404, "not_found").await;
    let operator = app.create_invite(1).await;
    assert_error(app.auth_delete(&lea, &format!("/invites/{operator}")).send().await.unwrap(), 404, "not_found").await;
    assert_error(app.auth_delete(&lea, "/invites/0000000000000000").send().await.unwrap(), 404, "not_found").await;

    assert_eq!(app.auth_delete(&lea, &format!("/invites/{code}")).send().await.unwrap().status(), 204);
    assert!(list(&app, &lea).await.is_empty());
    let resp = app
        .post("/auth/register")
        .json(&json!({ "invite_code": code, "display_name": "Max", "password": "correct horse" }))
        .send()
        .await
        .unwrap();
    assert_error(resp, 400, "invalid_invite").await;
}

#[tokio::test]
async fn a_deleted_account_takes_its_invitations_along() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let used: Value = create(&app, &lea, json!({})).await.json().await.unwrap();
    let max = app.register_with(used["code"].as_str().unwrap(), "Max").await;
    let pending: Value = create(&app, &lea, json!({ "uses": 5 })).await.json().await.unwrap();

    let resp = app.auth_delete(&lea, "/users/me").json(&json!({ "password": "correct horse" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM invites WHERE code = $1").bind(pending["code"].as_str().unwrap()).fetch_one(&app.db).await.unwrap();
    assert_eq!(left, 0);
    let invited_by: Option<Uuid> = sqlx::query_scalar("SELECT invited_by FROM users WHERE id = $1").bind(max.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(invited_by, Some(lea.user_id), "who invited whom stays");
}

#[tokio::test]
async fn the_reports_name_who_invited_the_author() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let invite: Value = create(&app, &lea, json!({})).await.json().await.unwrap();
    let max = app.register_with(invite["code"].as_str().unwrap(), "Max").await;
    let tom = app.register("Tom").await;
    let group = app.create_group(&lea, "Les cousins", &[max.user_id, tom.user_id]).await;
    let by_max = app.send_text(&max, group, "déplacé").await;
    let by_tom = app.send_text(&tom, group, "aussi").await;
    for m in [&by_max, &by_tom] {
        let resp = app.auth_post(&lea, &format!("/messages/{}/report", m["id"].as_str().unwrap())).json(&json!({})).send().await.unwrap();
        assert_eq!(resp.status(), 204);
    }
    let listed = bijsender::moderation::reports_command(&app.db).await.unwrap();
    let lines: Vec<&str> = listed.lines().collect();
    assert!(lines[0].contains("Léa signale Max (invité par Léa) dans"), "{listed}");
    assert!(lines[1].contains("Léa signale Tom dans"), "{listed}");
}

#[tokio::test]
async fn an_invitation_asked_while_the_account_is_being_deleted_is_refused() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    // A deletion in progress: it holds the account's row, as `delete_account` does, and commits after the request.
    let mut deletion = app.db.begin().await.unwrap();
    sqlx::query("SELECT 1 FROM users WHERE id = $1 FOR UPDATE").bind(lea.user_id).execute(&mut *deletion).await.unwrap();
    let request = {
        let req = app.auth_post(&lea, "/invites").json(&json!({}));
        tokio::spawn(async move { req.send().await.unwrap() })
    };
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    sqlx::query("UPDATE users SET deleted_at = now() WHERE id = $1").bind(lea.user_id).execute(&mut *deletion).await.unwrap();
    deletion.commit().await.unwrap();

    assert_error(request.await.unwrap(), 401, "invalid_credentials").await;
    let invites: i64 = sqlx::query_scalar("SELECT count(*) FROM invites WHERE created_by = $1").bind(lea.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(invites, 0);
}

async fn invite_info(app: &TestApp, code: &str) -> Value {
    let resp = app.get(&format!("/auth/invite/{code}")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    resp.json().await.unwrap()
}

#[tokio::test]
async fn invite_info_names_the_inviter_of_a_valid_code_only() {
    let app = TestApp::spawn_with(|c| c.setup_code = Some(bijsender::config::Secret::new("Setup-Code-0123"))).await;
    let invalid = json!({ "valid": false, "inviter_name": null });
    // No account yet: the setup code is valid (any case), without inviter.
    assert_eq!(invite_info(&app, "setup-code-0123").await, json!({ "valid": true, "inviter_name": null }));
    let lea = app.register("Léa").await;
    assert_eq!(invite_info(&app, "setup-code-0123").await, invalid, "only for the first account");

    let code = create(&app, &lea, json!({ "uses": 1 })).await.json::<Value>().await.unwrap()["code"].as_str().unwrap().to_string();
    assert_eq!(invite_info(&app, &code).await, json!({ "valid": true, "inviter_name": "Léa" }));
    let operator = bijsender::auth::create_invite(&app.db, None, 1, 7).await.unwrap();
    assert_eq!(invite_info(&app, &operator).await, json!({ "valid": true, "inviter_name": null }), "server invite");

    // Used up, expired, unknown, absurd: not valid, still 200.
    let resp = app
        .post("/auth/register")
        .json(&json!({ "invite_code": code, "display_name": "Tom", "password": "correct horse" }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 201);
    assert_eq!(invite_info(&app, &code).await, invalid);
    sqlx::query("UPDATE invites SET expires_at = now() - interval '1 minute' WHERE code = $1").bind(&operator).execute(&app.db).await.unwrap();
    assert_eq!(invite_info(&app, &operator).await, invalid);
    assert_eq!(invite_info(&app, "0123456789abcdef").await, invalid);
    assert_eq!(invite_info(&app, &"x".repeat(500)).await, invalid);

    // The inviter's account is deleted: still valid if the code survived, but without a name.
    let code = create(&app, &lea, json!({})).await.json::<Value>().await.unwrap()["code"].as_str().unwrap().to_string();
    sqlx::query("UPDATE users SET deleted_at = now() WHERE id = $1").bind(lea.user_id).execute(&app.db).await.unwrap();
    assert_eq!(invite_info(&app, &code).await, json!({ "valid": true, "inviter_name": null }));
}

#[tokio::test]
async fn invite_info_is_rate_limited_with_the_sign_in() {
    let app = TestApp::spawn_with(|c| {
        c.auth_rate_burst = 2;
        c.auth_rate_refill_secs = 60;
    })
    .await;
    for _ in 0..2 {
        assert_eq!(app.get("/auth/invite/0123456789abcdef").send().await.unwrap().status(), 200);
    }
    assert_error(app.get("/auth/invite/0123456789abcdef").send().await.unwrap(), 429, "rate_limited").await;
}
