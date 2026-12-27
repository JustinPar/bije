mod common;
use common::TestApp;

/// A fresh server offers one invitation, the same at every start, and none once someone has signed up.
#[tokio::test]
async fn a_fresh_server_offers_one_first_invitation() {
    let app = TestApp::spawn().await;
    let first = bijsender::auth::first_invite(&app.db).await.unwrap().expect("no account yet");
    assert_eq!(first.len(), 16);
    let again = bijsender::auth::first_invite(&app.db).await.unwrap();
    assert_eq!(again.as_deref(), Some(first.as_str()), "a restart shows the same one");

    let resp = app
        .post("/auth/register")
        .json(&serde_json::json!({ "invite_code": first, "display_name": "Alice", "password": "correct horse", "device_name": "test" }))
        .send()
        .await
        .unwrap();
    assert!(resp.status().is_success(), "{}", resp.status());
    assert_eq!(bijsender::auth::first_invite(&app.db).await.unwrap(), None, "someone has an account");
}

/// The AI and system accounts made at startup are not people: they do not count.
#[tokio::test]
async fn bots_do_not_count_as_an_account() {
    let app = TestApp::spawn().await;
    let humans: i64 = sqlx::query_scalar("SELECT count(*) FROM users WHERE kind = 'human'").fetch_one(&app.db).await.unwrap();
    assert_eq!(humans, 0);
    assert!(bijsender::auth::first_invite(&app.db).await.unwrap().is_some());
}
