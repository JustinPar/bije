mod common;

use common::{assert_error, TestApp};

#[tokio::test]
async fn malformed_json_and_unknown_routes_use_the_standard_error_body() {
    let app = TestApp::spawn().await;
    let resp = app
        .post("/auth/login")
        .header("content-type", "application/json")
        .body("{not json")
        .send()
        .await
        .unwrap();
    assert!(resp.status().is_client_error());
    assert_error(resp, 400, "bad_request").await;

    let resp = app.get("/nope").send().await.unwrap();
    assert_eq!(resp.headers()["content-type"], "application/json");
    assert_error(resp, 404, "not_found").await;

    // Wrong method keeps its status.
    let resp = app.get("/auth/login").send().await.unwrap();
    assert_error(resp, 405, "bad_request").await;

    // Handler-produced JSON errors pass through untouched.
    let resp = app.get("/users").send().await.unwrap();
    assert_error(resp, 401, "invalid_credentials").await;
}
