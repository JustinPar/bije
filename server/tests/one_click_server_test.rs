//! A server set up without a terminal (docs/superpowers/specs/2026-12-27-one-click-server-design.md): the setup code
//! (`SETUP_CODE`), `GET /auth/setup`, and the moderation group made for the first account.
mod common;

use bijsender::config::Secret;
use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use uuid::Uuid;

const SETUP_CODE: &str = "0123456789abcdef";
const SYSTEM_ID: &str = "00000000-0000-4000-8000-000000000100";

async fn spawn_with_setup_code() -> TestApp {
    TestApp::spawn_with(|c| c.setup_code = Some(Secret::new(SETUP_CODE))).await
}

async fn register_raw(app: &TestApp, path: &str, code: &str, name: &str) -> reqwest::Response {
    app.post(path)
        .json(&json!({ "invite_code": code, "display_name": name, "password": "correct horse", "accepted_terms": true }))
        .send()
        .await
        .unwrap()
}

async fn setup_state(app: &TestApp) -> Value {
    let resp = app.get("/auth/setup").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    resp.json().await.unwrap()
}

#[tokio::test]
async fn the_setup_code_signs_up_the_first_account_only() {
    let app = spawn_with_setup_code().await;
    assert_eq!(setup_state(&app).await, json!({ "needs_first_account": true, "setup_code": true }));

    assert_error(register_raw(&app, "/auth/register", "setup-code-wrong-one", "Alice").await, 400, "invalid_invite").await;
    let resp = register_raw(&app, "/auth/register", &format!(" {} ", SETUP_CODE.to_uppercase()), "Alice").await;
    assert_eq!(resp.status(), 201, "the setup code works (trimmed, any case) while nobody has an account");
    let body: Value = resp.json().await.unwrap();
    let alice: Uuid = body["user"]["id"].as_str().unwrap().parse().unwrap();
    let invited_by: Option<Uuid> = sqlx::query_scalar("SELECT invited_by FROM users WHERE id = $1").bind(alice).fetch_one(&app.db).await.unwrap();
    assert_eq!(invited_by, None);

    assert_eq!(setup_state(&app).await, json!({ "needs_first_account": false, "setup_code": true }));
    assert_error(register_raw(&app, "/auth/register", SETUP_CODE, "Bob").await, 400, "invalid_invite").await;
    assert_error(register_raw(&app, "/auth/web/register", SETUP_CODE, "Bob").await, 400, "invalid_invite").await;
}

#[tokio::test]
async fn the_web_sign_up_accepts_the_setup_code() {
    let app = spawn_with_setup_code().await;
    let resp = register_raw(&app, "/auth/web/register", SETUP_CODE, "Alice").await;
    assert_eq!(resp.status(), 201);
    assert!(resp.headers().get("set-cookie").is_some());
}

#[tokio::test]
async fn the_setup_code_set_in_uppercase_matches_the_lowercase_one_of_the_apps() {
    let app = TestApp::spawn_with(|c| c.setup_code = Some(Secret::new(SETUP_CODE.to_uppercase()))).await;
    assert_eq!(register_raw(&app, "/auth/register", SETUP_CODE, "Alice").await.status(), 201);
}

#[tokio::test]
async fn without_a_setup_code_nothing_else_signs_up() {
    let app = TestApp::spawn().await;
    assert_eq!(setup_state(&app).await, json!({ "needs_first_account": true, "setup_code": false }));
    // An empty code never matches an unset setup code.
    assert_error(register_raw(&app, "/auth/register", "", "Alice").await, 400, "invalid_invite").await;
    // The first invitation of the logs still works.
    let first = bijsender::auth::first_invite(&app.db).await.unwrap().unwrap();
    assert_eq!(register_raw(&app, "/auth/register", &first, "Alice").await.status(), 201);
    assert_eq!(setup_state(&app).await["needs_first_account"], false);
}

#[tokio::test]
async fn the_setup_route_is_rate_limited_with_the_sign_in() {
    let app = TestApp::spawn_with(|c| {
        c.auth_rate_burst = 2;
        c.auth_rate_refill_secs = 60;
    })
    .await;
    assert_eq!(app.get("/auth/setup").send().await.unwrap().status(), 200);
    assert_eq!(app.get("/auth/setup").send().await.unwrap().status(), 200);
    assert_error(app.get("/auth/setup").send().await.unwrap(), 429, "rate_limited").await;
}

async fn spawn_with_auto_moderation() -> TestApp {
    TestApp::spawn_with(|c| {
        c.setup_code = Some(Secret::new(SETUP_CODE));
        c.auto_moderation_group = true;
    })
    .await
}

async fn session_of(resp: reqwest::Response) -> Session {
    assert_eq!(resp.status(), 201);
    let body: Value = resp.json().await.unwrap();
    Session {
        token: body["token"].as_str().unwrap().into(),
        user_id: body["user"]["id"].as_str().unwrap().parse().unwrap(),
        device_id: body["device_id"].as_str().unwrap().parse().unwrap(),
    }
}

#[tokio::test]
async fn the_first_account_gets_the_moderation_group() {
    let app = spawn_with_auto_moderation().await;
    let alice = session_of(register_raw(&app, "/auth/register", SETUP_CODE, "Alice").await).await;

    let group = bijsender::moderation::moderation_group(&app.db).await.unwrap().expect("a moderation group is chosen");
    let (title, kind, owner, visibility): (String, String, Uuid, String) =
        sqlx::query_as("SELECT title, kind, owner_user_id, visibility FROM conversations WHERE id = $1")
            .bind(group)
            .fetch_one(&app.db)
            .await
            .unwrap();
    assert_eq!((title.as_str(), kind.as_str(), owner, visibility.as_str()), ("Modération", "group", alice.user_id, "private"));
    let members: Vec<(Uuid, String)> = sqlx::query_as("SELECT user_id, role FROM members WHERE conversation_id = $1")
        .bind(group)
        .fetch_all(&app.db)
        .await
        .unwrap();
    assert_eq!(members, vec![(alice.user_id, "admin".to_string())]);
    let posted: Vec<String> = app
        .messages(&alice, group)
        .await
        .into_iter()
        .filter(|m| m["author_id"] == SYSTEM_ID)
        .map(|m| m["body"].as_str().unwrap().to_string())
        .collect();
    assert_eq!(posted, vec![bijsender::moderation::WELCOME.to_string()]);
    assert!(posted[0].starts_with("Les messages signalés arrivent ici, à examiner sous 24"));

    // The second account changes nothing.
    let bob = app.register("Bob").await;
    let groups: i64 = sqlx::query_scalar("SELECT count(*) FROM conversations WHERE kind = 'group'").fetch_one(&app.db).await.unwrap();
    assert_eq!(groups, 1);
    let bob_in: bool = sqlx::query_scalar("SELECT EXISTS (SELECT 1 FROM members WHERE user_id = $1)").bind(bob.user_id).fetch_one(&app.db).await.unwrap();
    assert!(!bob_in);
}

#[tokio::test]
async fn an_orphaned_moderation_group_is_replaced() {
    let app = spawn_with_auto_moderation().await;
    // A server whose accounts were all deleted, with another moderation group chosen meanwhile: nobody is left in it.
    let old = app.register("Ancien").await;
    let orphan = app.create_group(&old, "Les modos", &[]).await;
    let count = || async {
        sqlx::query_scalar::<_, i64>("SELECT count(*) FROM conversations WHERE title = 'Modération'").fetch_one(&app.db).await.unwrap()
    };
    assert_eq!(count().await, 1, "the first account got one");
    bijsender::moderation::moderation_group_command(&app.db, Some("Les modos")).await.unwrap();
    assert!(bijsender::moderation::has_moderator(&app.db, orphan).await.unwrap());
    bijsender::auth::routes::delete_account(&app.state, old.user_id).await.unwrap();
    assert!(!bijsender::moderation::has_moderator(&app.db, orphan).await.unwrap(), "its last member is gone");

    let alice = session_of(register_raw(&app, "/auth/register", SETUP_CODE, "Alice").await).await;
    let group = bijsender::moderation::moderation_group(&app.db).await.unwrap().expect("a moderation group is chosen");
    assert_ne!(group, orphan);
    assert_eq!(count().await, 2, "a new one");
    assert!(bijsender::moderation::has_moderator(&app.db, group).await.unwrap());
    let owner: Uuid = sqlx::query_scalar("SELECT owner_user_id FROM conversations WHERE id = $1").bind(group).fetch_one(&app.db).await.unwrap();
    assert_eq!(owner, alice.user_id);
}

#[tokio::test]
async fn a_moderation_group_that_no_longer_exists_is_replaced() {
    let app = spawn_with_auto_moderation().await;
    sqlx::query("INSERT INTO server_settings (key, value) VALUES ('moderation_group', $1)")
        .bind(Uuid::new_v4().to_string())
        .execute(&app.db)
        .await
        .unwrap();
    let alice = session_of(register_raw(&app, "/auth/register", SETUP_CODE, "Alice").await).await;
    let group = bijsender::moderation::moderation_group(&app.db).await.unwrap().expect("a moderation group is chosen");
    let members: Vec<Uuid> =
        sqlx::query_scalar("SELECT user_id FROM members WHERE conversation_id = $1").bind(group).fetch_all(&app.db).await.unwrap();
    assert_eq!(members, vec![alice.user_id]);
}

#[tokio::test]
async fn a_moderation_group_with_a_moderator_is_kept() {
    let app = spawn_with_auto_moderation().await;
    let alice = session_of(register_raw(&app, "/auth/register", SETUP_CODE, "Alice").await).await;
    let chosen = app.create_group(&alice, "Les modos", &[]).await;
    bijsender::moderation::moderation_group_command(&app.db, Some("Les modos")).await.unwrap();
    // Called again (a second first account cannot happen, but the choice is what counts).
    assert_eq!(bijsender::moderation::ensure_moderation_group(&app.state, alice.user_id).await.unwrap(), None);
    assert_eq!(bijsender::moderation::moderation_group(&app.db).await.unwrap(), Some(chosen));
}

#[tokio::test]
async fn a_failed_moderation_group_does_not_fail_the_sign_up() {
    let app = spawn_with_auto_moderation().await;
    // The group cannot be created: its insert fails.
    sqlx::raw_sql(
        "CREATE FUNCTION refuse_groups() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'no groups'; END $$;
         CREATE TRIGGER refuse_groups BEFORE INSERT ON conversations FOR EACH ROW WHEN (NEW.kind = 'group') EXECUTE FUNCTION refuse_groups();",
    )
    .execute(&app.db)
    .await
    .unwrap();
    session_of(register_raw(&app, "/auth/register", SETUP_CODE, "Alice").await).await;
    assert_eq!(bijsender::moderation::moderation_group(&app.db).await.unwrap(), None);
}
