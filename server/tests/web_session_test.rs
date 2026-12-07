//! The web's cookie session (spec 2026-10-06-web-client-design.md, section 4.1).

mod common;

use common::{assert_error, TestApp};
use serde_json::json;
use tokio_tungstenite::tungstenite::{client::IntoClientRequest, Error as WsError};

fn cookie(token: &str) -> String {
    format!("bije_session={token}")
}

#[tokio::test]
async fn the_session_cookie_authenticates_reads() {
    let app = TestApp::spawn().await;
    let s = app.register("Alice").await;
    let resp = app.get("/devices").header("Cookie", cookie(&s.token)).send().await.unwrap();
    assert_eq!(resp.status(), 200);
}

#[tokio::test]
async fn the_cookie_is_found_among_other_cookies() {
    let app = TestApp::spawn().await;
    let s = app.register("Alice").await;
    let header = format!("theme=dark; {}; lang=fr", cookie(&s.token));
    let resp = app.get("/devices").header("Cookie", header).send().await.unwrap();
    assert_eq!(resp.status(), 200);
}

#[tokio::test]
async fn a_cookie_write_needs_the_web_client_header() {
    let app = TestApp::spawn().await;
    let s = app.register("Alice").await;
    let resp = app.post("/auth/logout").header("Cookie", cookie(&s.token)).send().await.unwrap();
    assert_error(resp, 403, "forbidden").await;
    let resp = app
        .post("/auth/logout")
        .header("Cookie", cookie(&s.token))
        .header("X-Bije-Client", "web")
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 204);
}

#[tokio::test]
async fn the_authorization_header_wins_over_the_cookie() {
    let app = TestApp::spawn().await;
    let s = app.register("Alice").await;
    let stale = "0".repeat(64);
    let resp = app
        .get("/devices")
        .bearer_auth(&stale)
        .header("Cookie", cookie(&s.token))
        .send()
        .await
        .unwrap();
    assert_error(resp, 401, "invalid_credentials").await;
}

#[tokio::test]
async fn a_bearer_write_needs_no_web_client_header() {
    let app = TestApp::spawn().await;
    let s = app.register("Alice").await;
    let resp = app.auth_post(&s, "/auth/logout").send().await.unwrap();
    assert_eq!(resp.status(), 204);
}

#[tokio::test]
async fn an_unknown_cookie_is_refused() {
    let app = TestApp::spawn().await;
    let resp = app.get("/devices").header("Cookie", cookie(&"a".repeat(64))).send().await.unwrap();
    assert_error(resp, 401, "invalid_credentials").await;
    let resp = app.get("/devices").header("Cookie", "bije_session=short").send().await.unwrap();
    assert_error(resp, 401, "invalid_credentials").await;
}

fn set_cookie(resp: &reqwest::Response) -> String {
    resp.headers().get("set-cookie").expect("Set-Cookie").to_str().unwrap().to_string()
}

#[tokio::test]
async fn web_registration_sets_the_cookie_and_never_returns_the_token() {
    let app = TestApp::spawn().await;
    let code = app.create_invite(1).await;
    let resp = app
        .post("/auth/web/register")
        .json(&json!({ "invite_code": code, "display_name": "Alice", "password": "correct horse", "device_name": "Firefox sur Windows" }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 201);
    let header = set_cookie(&resp);
    let token = header.strip_prefix("bije_session=").unwrap().split(';').next().unwrap();
    assert_eq!(token.len(), 64);
    for attribute in ["HttpOnly", "Secure", "SameSite=Strict", "Path=/", "Max-Age=31536000"] {
        assert!(header.contains(attribute), "{attribute} missing from {header}");
    }
    let body: serde_json::Value = resp.json().await.unwrap();
    assert!(body.get("token").is_none(), "the token stays in the cookie: {body}");
    assert_eq!(body["user"]["display_name"], "Alice");
    assert!(body["device_id"].is_string());
}

#[tokio::test]
async fn web_login_then_session() {
    let app = TestApp::spawn().await;
    app.register("Alice").await;
    let token = app.web_login("Alice").await;
    let resp = app.get("/auth/web/session").header("Cookie", TestApp::web_cookie(&token)).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["user"]["display_name"], "Alice");
    let resp = app.get("/auth/web/session").send().await.unwrap();
    assert_error(resp, 401, "invalid_credentials").await;
}

#[tokio::test]
async fn web_login_refuses_a_wrong_password() {
    let app = TestApp::spawn().await;
    app.register("Alice").await;
    let resp = app
        .post("/auth/web/login")
        .json(&json!({ "display_name": "Alice", "password": "wrong password" }))
        .send()
        .await
        .unwrap();
    assert!(resp.headers().get("set-cookie").is_none());
    assert_error(resp, 401, "invalid_credentials").await;
}

#[tokio::test]
async fn logout_clears_the_cookie_and_ends_the_session() {
    let app = TestApp::spawn().await;
    app.register("Alice").await;
    let token = app.web_login("Alice").await;
    let resp = app
        .post("/auth/logout")
        .header("Cookie", TestApp::web_cookie(&token))
        .header("X-Bije-Client", "web")
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 204);
    let header = set_cookie(&resp);
    assert!(header.starts_with("bije_session=;") && header.contains("Max-Age=0"), "{header}");
    let resp = app.get("/auth/web/session").header("Cookie", TestApp::web_cookie(&token)).send().await.unwrap();
    assert_error(resp, 401, "invalid_credentials").await;
}

#[tokio::test]
async fn web_auth_routes_are_rate_limited() {
    let app = TestApp::spawn_with(|c| c.auth_rate_burst = 1).await;
    let login = || app.post("/auth/web/login").json(&json!({ "display_name": "Nobody", "password": "whatever1" })).send();
    assert_eq!(login().await.unwrap().status(), 401);
    assert_eq!(login().await.unwrap().status(), 429);
}

async fn ws_with_cookie(app: &TestApp, token: &str, origin: Option<&str>) -> Result<(), u16> {
    let mut req = format!("ws://{}/ws", app.addr).into_client_request().unwrap();
    req.headers_mut().insert("Cookie", TestApp::web_cookie(token).parse().unwrap());
    if let Some(origin) = origin {
        req.headers_mut().insert("Origin", origin.parse().unwrap());
    }
    match tokio_tungstenite::connect_async(req).await {
        Ok(_) => Ok(()),
        Err(WsError::Http(resp)) => Err(resp.status().as_u16()),
        Err(other) => panic!("unexpected ws error: {other}"),
    }
}

#[tokio::test]
async fn a_cookie_websocket_must_come_from_the_site() {
    let app = TestApp::spawn().await;
    app.register("Alice").await;
    let token = app.web_login("Alice").await;
    assert_eq!(ws_with_cookie(&app, &token, Some("http://localhost")).await, Ok(()));
    assert_eq!(ws_with_cookie(&app, &token, Some("https://evil.example")).await, Err(403));
    assert_eq!(ws_with_cookie(&app, &token, None).await, Err(403));
}
