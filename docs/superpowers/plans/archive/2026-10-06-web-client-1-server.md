# Client web, partie 1 : serveur — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the Rust server what a browser needs: a cookie session, an older-history route and the web app's static files, without changing anything for the iPhone and Mac apps.

**Architecture:** Additions only. The auth extractor also reads a `bije_session` cookie (the `Authorization` header keeps priority); cookie-authenticated writes must carry `X-Bije-Client: web`, and a cookie-authenticated WebSocket must come from `PUBLIC_URL`. New routes: `/auth/web/{login,register,session}`, `GET /conversations/{id}/messages`. The router's fallback serves `web/dist` (an `index.html` for browser navigations, files with an extension as they are).

**Tech Stack:** Rust, axum 0.8, sqlx/Postgres, tower-http 0.6 (`fs` feature added), integration tests with reqwest and tokio-tungstenite (`server/tests/`).

**Spec:** `docs/superpowers/specs/2026-10-06-web-client-design.md` (sections 3, 4, 11). Part 2 (`2026-10-06-web-client-2-web.md`, written after this one ships) builds `web/` and the deployment.

## Global Constraints

- The API changes only by addition: no route, field or behaviour the apps rely on changes (`contract/README.md`).
- The `Authorization: Bearer` header always wins over the cookie; the apps never see `forbidden`.
- Cookie: `bije_session=<64 hex>; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=31536000`; cleared with `Max-Age=0`.
- Cookie-authenticated requests other than `GET`/`HEAD` need `X-Bije-Client: web`, else 403 `forbidden`.
- Cookie-authenticated `GET /ws` needs `Origin` equal to `PUBLIC_URL` (no trailing slash), else 403 `forbidden`.
- History: `GET /conversations/{id}/messages?before=<seq>&limit=<n>`, limit 50 by default, 1 to 100, ascending `seq`, deleted messages included.
- Every API change updates `docs/superpowers/research/2026-09-30-server-api.md` and `contract/fixtures/` in the same PR.
- Tests: `cd server && cargo test` and `cargo clippy --all-targets -- -D warnings` green (needs the local Postgres, see `server/README.md`).
- Code, identifiers and commits in English; docs in French.

## Review Focus

- A request with both a stale `Authorization` header and a valid cookie: must be 401 (header wins), never silently the cookie's user. Test in Task 1.
- A browser navigation to an API path that has no `GET` (e.g. `/auth/login`) or to `/invite/{code}`: the page for the latter, the API's own answer (405 JSON) for the former. Tests in Task 5.
- A missing asset (`/assets/old-hash.js` after a deploy): 404, never `index.html` served as JavaScript. Test in Task 5.
- `before` at or below 1 (nothing older) and a `limit` out of range: empty list, and 400 `bad_request`. Tests in Task 4.
- An app hitting an unknown route without `Accept: text/html`: still the 404 JSON it gets today. Test in Task 5.

---

### Task 1: Cookie sessions in the auth extractor

**Files:**
- Modify: `server/src/error.rs` (new `ErrorCode::Forbidden`)
- Modify: `server/src/auth/extractor.rs`
- Test: `server/tests/web_session_test.rs` (new)

**Interfaces:**
- Produces: `bijsender::auth::extractor::{SESSION_COOKIE: &str = "bije_session", WEB_CLIENT_HEADER: &str = "x-bije-client", session_cookie(&HeaderMap) -> Option<&str>}`; `AuthUser { user_id: Uuid, device_id: Uuid, via_cookie: bool }`; `ErrorCode::Forbidden` (403, JSON code `forbidden`).

- [ ] **Step 1: Write the failing tests**

Create `server/tests/web_session_test.rs`:

```rust
//! The web's cookie session (spec 2026-10-06-web-client-design.md, section 4.1).

mod common;

use common::{assert_error, TestApp};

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
```

- [ ] **Step 2: Run the tests to see them fail**

Run: `cd server && cargo test --test web_session_test`
Expected: the cookie tests FAIL with 401 where 200/204/403 is expected; `a_bearer_write_needs_no_web_client_header` and `the_authorization_header_wins_over_the_cookie` may already pass.

- [ ] **Step 3: Add the error code**

In `server/src/error.rs`, add `Forbidden` to `ErrorCode` (after `NotAuthor`) and map it in `status()`:

```rust
            NotMember | NotAdmin | NotAuthor | Forbidden => StatusCode::FORBIDDEN,
```

- [ ] **Step 4: Read the cookie in the extractor**

Replace `server/src/auth/extractor.rs` with:

```rust
use axum::{
    extract::FromRequestParts,
    http::{
        header::{AUTHORIZATION, COOKIE},
        request::Parts,
        HeaderMap, Method,
    },
};
use uuid::Uuid;

use crate::{
    auth::hash_token,
    error::{AppError, ErrorCode},
    state::AppState,
};

/// The web's session cookie (`POST /auth/web/login`); the apps send the `Authorization` header.
pub const SESSION_COOKIE: &str = "bije_session";
/// Required on cookie-authenticated requests other than GET and HEAD: another site cannot add it
/// without a CORS permission the server never gives, so a forged cross-site write is refused.
pub const WEB_CLIENT_HEADER: &str = "x-bije-client";

#[derive(Clone, Debug)]
pub struct AuthUser {
    pub user_id: Uuid,
    pub device_id: Uuid,
    /// Signed in by the session cookie, not by the `Authorization` header.
    pub via_cookie: bool,
}

fn unauthorized() -> AppError {
    AppError::new(ErrorCode::InvalidCredentials, "invalid or missing token")
}

/// The session cookie's token, among the request's cookies.
pub fn session_cookie(headers: &HeaderMap) -> Option<&str> {
    headers
        .get_all(COOKIE)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .flat_map(|v| v.split(';'))
        .filter_map(|pair| pair.trim().split_once('='))
        .find(|(name, _)| *name == SESSION_COOKIE)
        .map(|(_, value)| value.trim())
}

impl FromRequestParts<AppState> for AuthUser {
    type Rejection = AppError;

    async fn from_request_parts(parts: &mut Parts, state: &AppState) -> Result<Self, Self::Rejection> {
        // The header wins: an app never falls back on a cookie it did not set.
        let (token, via_cookie) = match parts.headers.get(AUTHORIZATION) {
            Some(header) => {
                let header = header.to_str().map_err(|_| unauthorized())?;
                (header.strip_prefix("Bearer ").ok_or_else(unauthorized)?.trim().to_string(), false)
            }
            None => (session_cookie(&parts.headers).ok_or_else(unauthorized)?.to_string(), true),
        };
        if token.len() != 64 {
            return Err(unauthorized());
        }
        let writes = parts.method != Method::GET && parts.method != Method::HEAD;
        let from_web = parts.headers.get(WEB_CLIENT_HEADER).and_then(|v| v.to_str().ok()) == Some("web");
        if via_cookie && writes && !from_web {
            return Err(AppError::new(ErrorCode::Forbidden, "a cookie session must send X-Bije-Client: web"));
        }
        let row: Option<(Uuid, Uuid)> = sqlx::query_as(
            "UPDATE devices SET last_seen_at = now()
             WHERE session_token_hash = $1
             RETURNING id, user_id",
        )
        .bind(hash_token(&token))
        .fetch_optional(&state.db)
        .await?;
        let (device_id, user_id) = row.ok_or_else(unauthorized)?;
        Ok(AuthUser { user_id, device_id, via_cookie })
    }
}
```

- [ ] **Step 5: Run the tests**

Run: `cd server && cargo test --test web_session_test && cargo test`
Expected: PASS, whole suite green (the apps' Bearer paths are unchanged). If the compiler reports another `AuthUser { .. }` construction, add `via_cookie: false` there.

- [ ] **Step 6: Commit**

```bash
git add server/src/error.rs server/src/auth/extractor.rs server/tests/web_session_test.rs
git commit -m "feat(server): cookie sessions for the web client, writes need X-Bije-Client"
```

---

### Task 2: Web login, registration, session and logout

**Files:**
- Modify: `server/src/auth/routes.rs`
- Modify: `server/src/app.rs` (routes)
- Modify: `server/tests/common/mod.rs` (helper `web_login`)
- Test: `server/tests/web_session_test.rs`

**Interfaces:**
- Consumes: `SESSION_COOKIE`, `AuthUser` (Task 1).
- Produces: `POST /auth/web/register` (201) and `POST /auth/web/login` (200) → `{"user": UserDto, "device_id": uuid}` + `Set-Cookie`; `GET /auth/web/session` → same body, 401 without a session; `POST /auth/logout` now also sends the clearing `Set-Cookie`. Test helper `TestApp::web_login(&self, name: &str) -> String` (the cookie's token), and `TestApp::web_cookie(token: &str) -> String`.

- [ ] **Step 1: Write the failing tests**

Append to `server/tests/web_session_test.rs`:

```rust
use serde_json::json;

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
```

In `server/tests/common/mod.rs`, inside `impl TestApp`, add:

```rust
    /// Signs `name` (password "correct horse") in as the web does; returns the session cookie's token.
    pub async fn web_login(&self, name: &str) -> String {
        let resp = self
            .post("/auth/web/login")
            .json(&serde_json::json!({ "display_name": name, "password": "correct horse", "device_name": "web test" }))
            .send()
            .await
            .unwrap();
        assert_eq!(resp.status(), 200, "web login");
        let header = resp.headers().get("set-cookie").expect("Set-Cookie").to_str().unwrap().to_string();
        header.strip_prefix("bije_session=").unwrap().split(';').next().unwrap().to_string()
    }

    pub fn web_cookie(token: &str) -> String {
        format!("bije_session={token}")
    }
```

- [ ] **Step 2: Run the tests to see them fail**

Run: `cd server && cargo test --test web_session_test`
Expected: FAIL, the `/auth/web/*` routes answer 404 / 405.

- [ ] **Step 3: Implement the routes**

In `server/src/auth/routes.rs`, extend the imports:

```rust
use axum::{
    extract::{Path, State},
    http::{
        header::{HeaderName, SET_COOKIE},
        HeaderValue, StatusCode,
    },
    Json,
};
```

and `use crate::auth::extractor::SESSION_COOKIE;` (next to the existing `auth::{extractor::AuthUser, …}` import). Then add, after `login`:

```rust
/// The web's answer to a sign-in: the token travels in the cookie, never in the body.
#[derive(Serialize)]
pub struct WebSessionResp {
    pub user: UserDto,
    pub device_id: Uuid,
}

type CookieHeader = [(HeaderName, HeaderValue); 1];

fn session_cookie(token: &str) -> CookieHeader {
    let value = format!("{SESSION_COOKIE}={token}; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=31536000");
    [(SET_COOKIE, HeaderValue::from_str(&value).expect("hex token"))]
}

fn cleared_session_cookie() -> CookieHeader {
    let value = format!("{SESSION_COOKIE}=; HttpOnly; Secure; SameSite=Strict; Path=/; Max-Age=0");
    [(SET_COOKIE, HeaderValue::from_str(&value).expect("static cookie"))]
}

pub async fn web_register(State(state): State<AppState>, Json(req): Json<RegisterReq>)
    -> AppResult<(StatusCode, CookieHeader, Json<WebSessionResp>)> {
    let (status, Json(session)) = register(State(state), Json(req)).await?;
    let cookie = session_cookie(&session.token);
    Ok((status, cookie, Json(WebSessionResp { user: session.user, device_id: session.device_id })))
}

pub async fn web_login(State(state): State<AppState>, Json(req): Json<LoginReq>)
    -> AppResult<(CookieHeader, Json<WebSessionResp>)> {
    let Json(session) = login(State(state), Json(req)).await?;
    let cookie = session_cookie(&session.token);
    Ok((cookie, Json(WebSessionResp { user: session.user, device_id: session.device_id })))
}

/// Who the cookie (or the header) signs in: the web asks at load time whether to show the sign-in.
pub async fn web_session(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<WebSessionResp>> {
    let user = fetch_user(&state.db, auth.user_id).await?;
    Ok(Json(WebSessionResp { user, device_id: auth.device_id }))
}
```

Replace `logout` with:

```rust
/// Also clears the web's cookie; the apps ignore the header.
pub async fn logout(State(state): State<AppState>, auth: AuthUser) -> AppResult<(StatusCode, CookieHeader)> {
    sqlx::query("DELETE FROM devices WHERE id = $1").bind(auth.device_id).execute(&state.db).await?;
    Ok((StatusCode::NO_CONTENT, cleared_session_cookie()))
}
```

In `server/src/app.rs`, add to the `rate_limited` router:

```rust
        .route("/auth/web/register", post(auth_routes::web_register))
        .route("/auth/web/login", post(auth_routes::web_login))
```

and to the main router, after `/auth/logout`:

```rust
        .route("/auth/web/session", get(auth_routes::web_session))
```

- [ ] **Step 4: Run the tests**

Run: `cd server && cargo test --test web_session_test && cargo test --test auth_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src/auth/routes.rs server/src/app.rs server/tests/common/mod.rs server/tests/web_session_test.rs
git commit -m "feat(server): web sign-in, registration and session routes with the session cookie"
```

---

### Task 3: WebSocket origin check for cookie sessions

**Files:**
- Modify: `server/src/ws.rs:33-35` (`ws_handler`)
- Test: `server/tests/web_session_test.rs`

**Interfaces:**
- Consumes: `AuthUser.via_cookie` (Task 1), `TestApp::web_login`, `TestApp::web_cookie` (Task 2), `state.config.public_url` (tests: `"http://localhost"`).
- Produces: `GET /ws` with a cookie is accepted only with `Origin: <PUBLIC_URL>`.

- [ ] **Step 1: Write the failing tests**

Append to `server/tests/web_session_test.rs`:

```rust
use tokio_tungstenite::tungstenite::{client::IntoClientRequest, Error as WsError};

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
```

(The apps' Bearer WebSocket without `Origin` stays covered by `tests/ws_test.rs`.)

- [ ] **Step 2: Run the test to see it fail**

Run: `cd server && cargo test --test web_session_test a_cookie_websocket`
Expected: FAIL, the foreign origin is upgraded (`Ok(())` instead of `Err(403)`).

- [ ] **Step 3: Check the origin**

In `server/src/ws.rs`, extend the imports with `axum::http::{header::ORIGIN, HeaderMap}` and `crate::error::{AppError, ErrorCode}` (keep `AppResult`), and replace `ws_handler`:

```rust
/// A cookie session's socket must come from the site itself: another site's page would carry the
/// cookie too (cross-site WebSocket hijacking). The apps' Bearer sockets send no Origin.
pub async fn ws_handler(
    auth: AuthUser,
    State(state): State<AppState>,
    headers: HeaderMap,
    ws: WebSocketUpgrade,
) -> Result<Response, AppError> {
    if auth.via_cookie && !origin_is_site(&headers, &state.config.public_url) {
        return Err(AppError::new(ErrorCode::Forbidden, "websocket origin not allowed"));
    }
    Ok(ws.on_upgrade(move |socket| handle_socket(socket, state, auth)))
}

fn origin_is_site(headers: &HeaderMap, public_url: &str) -> bool {
    headers.get(ORIGIN).and_then(|v| v.to_str().ok()) == Some(public_url.trim_end_matches('/'))
}
```

- [ ] **Step 4: Run the tests**

Run: `cd server && cargo test --test web_session_test && cargo test --test ws_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src/ws.rs server/tests/web_session_test.rs
git commit -m "feat(server): a cookie session's WebSocket must come from PUBLIC_URL"
```

---

### Task 4: Older history route

**Files:**
- Modify: `server/src/messages.rs` (handler `history`)
- Modify: `server/src/app.rs` (`.get` on `/conversations/{id}/messages`)
- Test: `server/tests/history_test.rs` (new)

**Interfaces:**
- Consumes: `authz::require_member`, `MESSAGE_COLUMNS`, `REACTION_COLUMNS`, `MessageDto`, `ReactionDto`.
- Produces: `GET /conversations/{id}/messages?before=<seq>&limit=<n>` → 200 `{"messages":[MessageDto],"reactions":[ReactionDto]}`.

- [ ] **Step 1: Write the failing tests**

Create `server/tests/history_test.rs`:

```rust
//! Older history for the web (spec 2026-10-06-web-client-design.md, section 4.2).

mod common;

use common::{assert_error, TestApp};
use serde_json::Value;

async fn page(app: &TestApp, s: &common::Session, conv: uuid::Uuid, query: &str) -> reqwest::Response {
    app.auth_get(s, &format!("/conversations/{conv}/messages?{query}")).send().await.unwrap()
}

fn seqs(body: &Value) -> Vec<i64> {
    body["messages"].as_array().unwrap().iter().map(|m| m["seq"].as_i64().unwrap()).collect()
}

#[tokio::test]
async fn returns_the_messages_just_before_in_ascending_order() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    app.seed_messages(conv, alice.user_id, 120, "m").await;
    let last: i64 = sqlx::query_scalar("SELECT last_seq FROM conversations WHERE id = $1")
        .bind(conv).fetch_one(&app.db).await.unwrap();

    let resp = page(&app, &bob, conv, &format!("before={}", last - 49)).await;
    assert_eq!(resp.status(), 200);
    let body: Value = resp.json().await.unwrap();
    let got = seqs(&body);
    assert_eq!(got.len(), 50, "50 by default");
    assert_eq!(*got.last().unwrap(), last - 50, "strictly before `before`");
    assert!(got.windows(2).all(|w| w[0] + 1 == w[1]), "ascending, no gap: {got:?}");

    let body: Value = page(&app, &bob, conv, &format!("before={}&limit=3", last - 49)).await.json().await.unwrap();
    assert_eq!(seqs(&body), vec![last - 52, last - 51, last - 50]);
}

#[tokio::test]
async fn nothing_older_is_an_empty_page() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Seule", &[]).await;
    let body: Value = page(&app, &alice, conv, "before=1").await.json().await.unwrap();
    assert_eq!(body["messages"], serde_json::json!([]));
    assert_eq!(body["reactions"], serde_json::json!([]));
}

#[tokio::test]
async fn includes_deleted_messages_and_the_reactions_of_the_page() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Famille", &[]).await;
    let first = app.send_text(&alice, conv, "premier").await;
    let second = app.send_text(&alice, conv, "second").await;
    let id = first["id"].as_str().unwrap();
    app.auth_put(&alice, &format!("/messages/{id}/reactions/👍")).send().await.unwrap();
    let doomed = second["id"].as_str().unwrap();
    app.auth_delete(&alice, &format!("/messages/{doomed}")).send().await.unwrap();

    let before = second["seq"].as_i64().unwrap() + 1;
    let body: Value = page(&app, &alice, conv, &format!("before={before}")).await.json().await.unwrap();
    let ids: Vec<&str> = body["messages"].as_array().unwrap().iter().map(|m| m["id"].as_str().unwrap()).collect();
    assert!(ids.contains(&id) && ids.contains(&doomed), "deleted messages included: {ids:?}");
    assert_eq!(body["reactions"][0]["message_id"], id);
}

#[tokio::test]
async fn refuses_non_members_and_bad_parameters() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let eve = app.register("Eve").await;
    let conv = app.create_group(&alice, "Famille", &[]).await;
    assert_error(page(&app, &eve, conv, "before=10").await, 403, "not_member").await;
    assert_error(page(&app, &alice, conv, "before=10&limit=0").await, 400, "bad_request").await;
    assert_error(page(&app, &alice, conv, "before=10&limit=101").await, 400, "bad_request").await;
    assert_error(page(&app, &alice, conv, "limit=10").await, 400, "bad_request").await;
}
```

- [ ] **Step 2: Run the tests to see them fail**

Run: `cd server && cargo test --test history_test`
Expected: FAIL with 405 (the path has only `POST` today).

- [ ] **Step 3: Implement**

In `server/src/messages.rs`, add (extend the imports with `axum::extract::Query`, `crate::dto::{ReactionDto, REACTION_COLUMNS}` and `crate::authz` as needed):

```rust
pub const HISTORY_DEFAULT_LIMIT: i64 = 50;
pub const HISTORY_MAX_LIMIT: i64 = 100;

#[derive(Deserialize)]
pub struct HistoryQuery {
    pub before: i64,
    #[serde(default)]
    pub limit: Option<i64>,
}

/// Older messages than the snapshot's last 50: the web keeps nothing between page loads.
pub async fn history(
    State(state): State<AppState>,
    auth: AuthUser,
    Path(conversation_id): Path<Uuid>,
    Query(query): Query<HistoryQuery>,
) -> AppResult<Json<serde_json::Value>> {
    authz::require_member(&state.db, conversation_id, auth.user_id).await?;
    let limit = query.limit.unwrap_or(HISTORY_DEFAULT_LIMIT);
    if !(1..=HISTORY_MAX_LIMIT).contains(&limit) {
        return Err(AppError::bad_request(format!("limit must be 1 to {HISTORY_MAX_LIMIT}")));
    }
    let messages = sqlx::query_as::<_, MessageDto>(&format!(
        "SELECT {MESSAGE_COLUMNS} FROM (
             SELECT * FROM messages WHERE conversation_id = $1 AND seq < $2 ORDER BY seq DESC LIMIT $3
         ) page ORDER BY seq"
    ))
    .bind(conversation_id)
    .bind(query.before)
    .bind(limit)
    .fetch_all(&state.db)
    .await?;
    let ids: Vec<Uuid> = messages.iter().map(|m| m.id).collect();
    let reactions = sqlx::query_as::<_, ReactionDto>(&format!(
        "SELECT {REACTION_COLUMNS} FROM reactions WHERE message_id = ANY($1) ORDER BY created_at"
    ))
    .bind(&ids)
    .fetch_all(&state.db)
    .await?;
    Ok(Json(serde_json::json!({ "messages": messages, "reactions": reactions })))
}
```

A missing `before` is a `Query` rejection: axum answers 400 plain text, which `json_errors` (`app.rs`) rewrites to `bad_request`.

In `server/src/app.rs`, replace the messages route:

```rust
        .route("/conversations/{id}/messages", post(messages::send).get(messages::history))
```

- [ ] **Step 4: Run the tests**

Run: `cd server && cargo test --test history_test && cargo test --test messages_test`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add server/src/messages.rs server/src/app.rs server/tests/history_test.rs
git commit -m "feat(server): GET /conversations/{id}/messages serves older history"
```

---

### Task 5: Serve the web app

**Files:**
- Modify: `server/Cargo.toml` (tower-http feature `fs`)
- Modify: `server/src/config.rs` (field `web_dir`)
- Create: `server/src/web.rs`
- Modify: `server/src/lib.rs` (`pub mod web;`), `server/src/app.rs` (fallback)
- Test: `server/tests/web_site_test.rs` (new)

**Interfaces:**
- Produces: `Config.web_dir: Option<PathBuf>` (env `WEB_DIR`, else `<directory of the executable>/web` when it holds an `index.html`; `None` in `Config::for_tests`); `bijsender::web::fallback(dir: PathBuf) -> Router<AppState>`; constant `bijsender::web::CONTENT_SECURITY_POLICY`.

- [ ] **Step 1: Write the failing tests**

Create `server/tests/web_site_test.rs`:

```rust
//! The server serves the web app (spec 2026-10-06-web-client-design.md, section 4.3).

mod common;

use common::TestApp;
use tempfile::TempDir;

fn site() -> TempDir {
    let dir = TempDir::new().unwrap();
    std::fs::write(dir.path().join("index.html"), "<!doctype html><title>Bije</title>").unwrap();
    std::fs::create_dir(dir.path().join("assets")).unwrap();
    std::fs::write(dir.path().join("assets/app-abc123.js"), "console.log('bije')").unwrap();
    dir
}

async fn spawn_with_site(dir: &TempDir) -> TestApp {
    let path = dir.path().to_path_buf();
    TestApp::spawn_with(move |c| c.web_dir = Some(path)).await
}

const BROWSER: &str = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8";

#[tokio::test]
async fn a_browser_navigation_gets_the_app() {
    let dir = site();
    let app = spawn_with_site(&dir).await;
    for path in ["/", "/invite/9f86d081884c7d65", "/c/7c3a1d0e-0000-4000-8000-000000000000"] {
        let resp = app.get(path).header("Accept", BROWSER).send().await.unwrap();
        assert_eq!(resp.status(), 200, "{path}");
        assert_eq!(resp.headers()["cache-control"], "no-cache");
        assert!(resp.headers()["content-security-policy"].to_str().unwrap().contains("default-src 'self'"));
        assert!(resp.text().await.unwrap().contains("<title>Bije</title>"));
    }
}

#[tokio::test]
async fn hashed_assets_are_cached_for_good_and_a_missing_one_is_404() {
    let dir = site();
    let app = spawn_with_site(&dir).await;
    let resp = app.get("/assets/app-abc123.js").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["cache-control"], "public, max-age=31536000, immutable");
    assert!(resp.headers()["content-type"].to_str().unwrap().contains("javascript"));
    let resp = app.get("/assets/app-old999.js").header("Accept", BROWSER).send().await.unwrap();
    assert_eq!(resp.status(), 404, "never index.html in place of a script");
}

#[tokio::test]
async fn the_api_keeps_priority_and_its_json_404() {
    let dir = site();
    let app = spawn_with_site(&dir).await;
    let resp = app.get("/health").header("Accept", BROWSER).send().await.unwrap();
    assert!(resp.headers()["content-type"].to_str().unwrap().starts_with("application/json"));
    let resp = app.get("/auth/login").header("Accept", BROWSER).send().await.unwrap();
    assert_eq!(resp.status(), 405, "an API path without GET stays the API's");
    let resp = app.get("/nowhere").send().await.unwrap();
    assert_eq!(resp.status(), 404);
    assert!(resp.headers()["content-type"].to_str().unwrap().starts_with("application/json"), "apps still get JSON");
}

#[tokio::test]
async fn without_a_site_the_server_answers_as_before() {
    let app = TestApp::spawn().await;
    let resp = app.get("/").header("Accept", BROWSER).send().await.unwrap();
    assert_eq!(resp.status(), 404);
    assert!(resp.headers()["content-type"].to_str().unwrap().starts_with("application/json"));
}
```

- [ ] **Step 2: Run the tests to see them fail**

Run: `cd server && cargo test --test web_site_test`
Expected: compile error, `Config` has no field `web_dir`.

- [ ] **Step 3: Configuration**

In `server/Cargo.toml`: `tower-http = { version = "0.6", features = ["trace", "limit", "fs"] }`.

In `server/src/config.rs`, add to `Config` (after `media_dir`):

```rust
    /// The web app's built files (`web/dist`), served for browser navigations. `None`: no site.
    pub web_dir: Option<PathBuf>,
```

In `from_env`, after `media_dir`:

```rust
            web_dir: web_dir_from_env(),
```

in `for_tests`: `web_dir: None,` and add the function:

```rust
/// `WEB_DIR`, else `web/` next to the executable (where the release archive puts it), if it holds
/// an `index.html`.
fn web_dir_from_env() -> Option<PathBuf> {
    let dir = match env_nonempty("WEB_DIR") {
        Some(dir) => PathBuf::from(dir),
        None => std::env::current_exe().ok()?.parent()?.join("web"),
    };
    dir.join("index.html").is_file().then_some(dir)
}
```

- [ ] **Step 4: The site module**

Create `server/src/web.rs`:

```rust
//! The web app's files (spec 2026-10-06-web-client-design.md, section 4.3): a fallback behind every
//! API route. A path with an extension is a file (404 if missing: never `index.html` in place of a
//! script); any other path is the app's `index.html`, for a browser navigation only (`Accept:
//! text/html`), so that the apps keep their JSON 404 on an unknown route.

use std::path::PathBuf;

use axum::{
    body::Body,
    http::{
        header::{ACCEPT, CACHE_CONTROL, CONTENT_SECURITY_POLICY as CSP},
        HeaderValue, Request,
    },
    response::{IntoResponse, Response},
    Router,
};
use tower::ServiceExt;
use tower_http::services::{ServeDir, ServeFile};

use crate::{error::AppError, state::AppState};

/// Scripts and styles from the site only; images from the site (media) or from the page itself
/// (`blob:` previews of a photo about to be sent).
pub const CONTENT_SECURITY_POLICY: &str = "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; \
     img-src 'self' blob: data:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'";

pub fn fallback(dir: PathBuf) -> Router<AppState> {
    Router::new().fallback(move |req: Request<Body>| serve(dir.clone(), req))
}

async fn serve(dir: PathBuf, req: Request<Body>) -> Response {
    let path = req.uri().path().to_string();
    let is_file = path.rsplit('/').next().is_some_and(|last| last.contains('.'));
    let navigation = req
        .headers()
        .get(ACCEPT)
        .and_then(|v| v.to_str().ok())
        .is_some_and(|v| v.contains("text/html"));
    let mut resp = if is_file {
        ServeDir::new(&dir).oneshot(req).await.into_response()
    } else if navigation {
        ServeFile::new(dir.join("index.html")).oneshot(req).await.into_response()
    } else {
        return AppError::not_found("no route").into_response();
    };
    if !resp.status().is_success() {
        return AppError::not_found("no such file").into_response();
    }
    let cache = if path.starts_with("/assets/") { "public, max-age=31536000, immutable" } else { "no-cache" };
    let headers = resp.headers_mut();
    headers.insert(CACHE_CONTROL, HeaderValue::from_static(cache));
    headers.insert(CSP, HeaderValue::from_static(CONTENT_SECURITY_POLICY));
    resp
}
```

Add `pub mod web;` to `server/src/lib.rs`. In `server/src/app.rs`, in `build_router`, keep the `Router::new()…` chain in a variable and add the fallback before the layers:

```rust
    let mut router = Router::new()
        .route("/health", get(health::health))
        // … every existing route, unchanged …
        .route("/messages/{id}/reactions/{emoji}", put(messages::set_reaction).delete(messages::unset_reaction));
    if let Some(dir) = state.config.web_dir.clone() {
        router = router.merge(crate::web::fallback(dir));
    }
    router
        .layer(middleware::from_fn(json_errors))
        // Outside json_errors, so it also sees the errors rewritten to JSON.
        .layer(middleware::from_fn(no_store_json))
        .layer(TraceLayer::new_for_http())
        .with_state(state)
```

- [ ] **Step 5: Run the tests**

Run: `cd server && cargo test --test web_site_test && cargo test`
Expected: PASS, whole suite green.

- [ ] **Step 6: Commit**

```bash
git add server/Cargo.toml server/Cargo.lock server/src/config.rs server/src/web.rs server/src/lib.rs server/src/app.rs server/tests/web_site_test.rs
git commit -m "feat(server): serve the web app's files behind the API routes"
```

---

### Task 6: Contract, fixtures and docs

**Files:**
- Create: `contract/fixtures/web_session.json`, `contract/fixtures/messages_page.json`
- Modify: `server/tests/contract_test.rs`
- Modify: `docs/superpowers/research/2026-09-30-server-api.md`
- Modify: `server/README.md` (variable `WEB_DIR`), `deploy/deploy.env.example` if it lists the server's variables

**Interfaces:**
- Consumes: every route above; `assert_matches_fixture`, `json_of` (in `contract_test.rs`).

- [ ] **Step 1: Write the fixtures**

`contract/fixtures/web_session.json` (the `user` copied from `contract/fixtures/session.json`'s `user`, so the two stay alike):

```json
{
  "user": "<copy of session.json's user object>",
  "device_id": "5b0c8f3e-2f6a-4c55-9a51-8c1f0b6f2d11"
}
```

Write the real object, not the placeholder string: open `contract/fixtures/session.json`, copy its `"user": {…}` value verbatim.

`contract/fixtures/messages_page.json`: `{"messages": [<one message>], "reactions": [<one reaction>]}`, the message copied verbatim from `contract/fixtures/message.json`, the reaction from the first item of `sync_snapshot.json`'s `reactions` (with `message_id` set to that message's `id`).

- [ ] **Step 2: Check them against the server**

In `server/tests/contract_test.rs`, add a scenario (it fails until both fixtures match):

```rust
#[tokio::test]
async fn web_session_and_history_match_the_contract() {
    let w = world().await;
    let app = &w.app;
    let token = app.web_login("Léa").await;
    let session = app.get("/auth/web/session").header("Cookie", TestApp::web_cookie(&token)).send().await.unwrap();
    assert_matches_fixture("web_session", &json_of(session, 200).await);

    let message = app.send_text(&w.lea, w.group, "Bonjour").await;
    react(app, &w.tom, &message, "👍").await;
    let before = message["seq"].as_i64().unwrap() + 1;
    let page = app.auth_get(&w.lea, &format!("/conversations/{}/messages?before={before}", w.group)).send().await.unwrap();
    assert_matches_fixture("messages_page", &json_of(page, 200).await);
}
```

Run: `cd server && cargo test --test contract_test`
Expected: PASS, including `every_fixture_is_checked_against_the_server`.

- [ ] **Step 3: Update the written contract**

In `docs/superpowers/research/2026-09-30-server-api.md`:
- §1 Auth: public routes gain `POST /auth/web/register`, `POST /auth/web/login` (rate-limited like the others). Add a paragraph « Web session (cookie) »: the cookie and its attributes, the header's priority, `X-Bije-Client: web` required on cookie writes (403 `forbidden`), `Origin` = `PUBLIC_URL` on a cookie `GET /ws` (403 `forbidden`), `GET /auth/web/session`, and `POST /auth/logout` now also clearing the cookie.
- §2 Routes: the three `/auth/web/*` routes and `GET /conversations/{id}/messages` with their bodies and errors (as in this plan's Global Constraints).
- §4: replace « Older history is NOT served by any endpoint » with a pointer to the new route.
- §6: « No query-string token is supported » stays; add that a browser authenticates by the cookie.
- §8 Errors: `forbidden` (403).
- §9: the invite link now opens the web app's registration page when the site is installed (`GET /invite/{code}` with `Accept: text/html`); apps still extract the code themselves.

- [ ] **Step 4: Variables**

`server/README.md`, list of environment variables: `WEB_DIR` (optional, the web app's built files; default `web/` next to the executable; no site when absent). Same line in `deploy/deploy.env.example` if that file lists the server's variables.

- [ ] **Step 5: Full check and commit**

Run: `cd server && cargo test && cargo clippy --all-targets -- -D warnings`
Expected: PASS, no warning.

```bash
git add contract/fixtures/web_session.json contract/fixtures/messages_page.json server/tests/contract_test.rs docs/superpowers/research/2026-09-30-server-api.md server/README.md deploy/deploy.env.example
git commit -m "docs(contract): web session, cookie rules and older history"
```

---

## After this plan

- Open the PR `feat/web-client → develop` with the spec, this plan and the server changes, `Refs #68` (not `Closes`: the web app itself is part 2). Server tests green; the iOS suite untouched (`swift test` in `ios/BijeKit` still green as a check).
- Then write part 2 (`docs/superpowers/plans/archive/2026-10-06-web-client-2-web.md`): `web/` (Svelte), deployment (`deploy/build.sh`, `package.sh`, workflow), rules and `docs/fonctionnalites.md`, the catch-up issue.
