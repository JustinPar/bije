mod common;

use common::{assert_error, TestApp};
use serde_json::json;

#[tokio::test]
async fn register_with_valid_invite_returns_token_and_consumes_use() {
    let app = TestApp::spawn().await;
    let code = app.create_invite(2).await;
    let resp = app
        .post("/auth/register")
        .json(&json!({ "invite_code": code, "display_name": "Alice", "password": "correct horse", "device_name": "iPhone" }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 201);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["token"].as_str().unwrap().len(), 64);
    assert_eq!(body["user"]["display_name"], "Alice");
    assert_eq!(body["user"]["kind"], "human");
    assert!(body["device_id"].is_string());

    let uses: i32 = sqlx::query_scalar("SELECT uses_left FROM invites WHERE code = $1")
        .bind(&code)
        .fetch_one(&app.db)
        .await
        .unwrap();
    assert_eq!(uses, 1);
}

#[tokio::test]
async fn register_rejects_bad_expired_and_exhausted_invites() {
    let app = TestApp::spawn().await;
    let body = |code: &str| json!({ "invite_code": code, "display_name": "Bob", "password": "correct horse" });

    let resp = app.post("/auth/register").json(&body("nope")).send().await.unwrap();
    assert_error(resp, 400, "invalid_invite").await;

    sqlx::query("INSERT INTO invites (code, uses_left, expires_at) VALUES ('expired', 5, now() - interval '1 day')")
        .execute(&app.db).await.unwrap();
    let resp = app.post("/auth/register").json(&body("expired")).send().await.unwrap();
    assert_error(resp, 400, "invalid_invite").await;

    let code = app.create_invite(1).await;
    app.register_with(&code, "Carol").await;
    let resp = app.post("/auth/register").json(&body(&code)).send().await.unwrap();
    assert_error(resp, 400, "invalid_invite").await;
}

#[tokio::test]
async fn register_rejects_duplicate_name_case_insensitive_without_consuming_invite() {
    let app = TestApp::spawn().await;
    app.register("Alice").await;
    let code = app.create_invite(1).await;
    let resp = app
        .post("/auth/register")
        .json(&json!({ "invite_code": code, "display_name": "alice", "password": "correct horse" }))
        .send()
        .await
        .unwrap();
    assert_error(resp, 400, "bad_request").await;
    let uses: i32 = sqlx::query_scalar("SELECT uses_left FROM invites WHERE code = $1")
        .bind(&code).fetch_one(&app.db).await.unwrap();
    assert_eq!(uses, 1);
}

#[tokio::test]
async fn register_rejects_short_password_and_empty_name() {
    let app = TestApp::spawn().await;
    let code = app.create_invite(5).await;
    let resp = app.post("/auth/register")
        .json(&json!({ "invite_code": code, "display_name": "Dan", "password": "short" }))
        .send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.post("/auth/register")
        .json(&json!({ "invite_code": code, "display_name": "   ", "password": "long enough" }))
        .send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn login_logout_cycle() {
    let app = TestApp::spawn().await;
    let code = app.create_invite(1).await;
    app.register_with(&code, "Alice").await;

    let resp = app.post("/auth/login")
        .json(&json!({ "display_name": "alice", "password": "wrong" }))
        .send().await.unwrap();
    assert_error(resp, 401, "invalid_credentials").await;

    let resp = app.post("/auth/login")
        .json(&json!({ "display_name": "alice", "password": "correct horse" }))
        .send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    let token = body["token"].as_str().unwrap().to_string();

    let resp = app.get("/users").bearer_auth(&token).send().await.unwrap();
    assert_eq!(resp.status(), 200);

    let resp = app.post("/auth/logout").bearer_auth(&token).send().await.unwrap();
    assert_eq!(resp.status(), 204);

    let resp = app.get("/users").bearer_auth(&token).send().await.unwrap();
    assert_error(resp, 401, "invalid_credentials").await;
}

#[tokio::test]
async fn unauthenticated_and_garbage_tokens_are_rejected() {
    let app = TestApp::spawn().await;
    let resp = app.get("/users").send().await.unwrap();
    assert_error(resp, 401, "invalid_credentials").await;
    let resp = app.get("/users").bearer_auth("deadbeef").send().await.unwrap();
    assert_error(resp, 401, "invalid_credentials").await;
}

#[tokio::test]
async fn devices_push_token_list_and_revoke() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let resp = app.auth_post(&alice, "/devices/push-token")
        .json(&json!({ "apns_token": "abc123" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let token: Option<String> = sqlx::query_scalar("SELECT apns_token FROM devices WHERE id = $1")
        .bind(alice.device_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(token.as_deref(), Some("abc123"));

    // second device via login
    let resp = app.post("/auth/login")
        .json(&json!({ "display_name": "Alice", "password": "correct horse", "device_name": "iPad" }))
        .send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    let second_device = body["device_id"].as_str().unwrap().to_string();

    let resp = app.auth_get(&alice, "/devices").send().await.unwrap();
    let devices: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(devices["devices"].as_array().unwrap().len(), 2);
    let current = devices["devices"].as_array().unwrap().iter().find(|d| d["current"] == true).unwrap();
    assert_eq!(current["id"], alice.device_id.to_string());

    let resp = app.auth_delete(&alice, &format!("/devices/{second_device}")).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let resp = app.get("/users").bearer_auth(body["token"].as_str().unwrap()).send().await.unwrap();
    assert_error(resp, 401, "invalid_credentials").await;
}

#[tokio::test]
async fn users_directory_and_profile_update() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    app.register("Bob").await;
    let resp = app.auth_get(&alice, "/users").send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    let names: Vec<&str> = body["users"].as_array().unwrap().iter().map(|u| u["display_name"].as_str().unwrap()).collect();
    assert!(names.contains(&"Alice") && names.contains(&"Bob") && names.contains(&"ia"));

    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "display_name": "Alicia" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["display_name"], "Alicia");

    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "display_name": "bob" })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn auth_endpoints_are_rate_limited() {
    let app = TestApp::spawn_with(|c| { c.auth_rate_burst = 3; c.auth_rate_refill_secs = 3600; }).await;
    let mut last = None;
    for _ in 0..4 {
        let resp = app.post("/auth/login")
            .json(&json!({ "display_name": "nobody", "password": "x" })).send().await.unwrap();
        last = Some(resp);
    }
    assert_error(last.unwrap(), 429, "rate_limited").await;
}

#[tokio::test]
async fn update_me_is_atomic_and_handles_avatar_semantics() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let mine = app.insert_media(alice.user_id).await;
    let theirs = app.insert_media(bob.user_id).await;

    // Invalid avatar: 400 and the rename is not applied.
    let resp = app
        .auth_patch(&alice, "/users/me")
        .json(&json!({ "display_name": "X", "avatar_media_id": theirs }))
        .send()
        .await
        .unwrap();
    assert_error(resp, 400, "bad_request").await;
    let name: String = sqlx::query_scalar("SELECT display_name FROM users WHERE id = $1")
        .bind(alice.user_id)
        .fetch_one(&app.db)
        .await
        .unwrap();
    assert_eq!(name, "Alice");

    // Owned avatar is set.
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "avatar_media_id": mine })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["avatar_media_id"], mine.to_string());
    assert_eq!(body["display_name"], "Alice");

    // Absent field leaves the avatar untouched.
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "display_name": "Alicia" })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["avatar_media_id"], mine.to_string());
    assert_eq!(body["display_name"], "Alicia");

    // Explicit null clears it.
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "avatar_media_id": null })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert!(body["avatar_media_id"].is_null());
    assert_eq!(body["display_name"], "Alicia");
}


#[tokio::test]
async fn spoofed_leftmost_x_forwarded_for_does_not_evade_the_rate_limit() {
    // alwaysdata appends the real client last: "<client-supplied>, <real client>".
    let app = TestApp::spawn_with(|c| { c.auth_rate_burst = 3; c.auth_rate_refill_secs = 3600; }).await;
    let mut statuses = Vec::new();
    for i in 0..4 {
        let resp = app.post("/auth/login")
            .header("x-forwarded-for", format!("203.0.113.{i}, 198.51.100.50"))
            .json(&json!({ "display_name": "nobody", "password": "x" }))
            .send().await.unwrap();
        statuses.push(resp.status().as_u16());
    }
    assert_eq!(statuses, vec![401, 401, 401, 429]);
}

#[tokio::test]
async fn forged_x_real_ip_is_ignored() {
    // The test peer is loopback and sends no X-Forwarded-For: every request shares the peer bucket.
    let app = TestApp::spawn_with(|c| { c.auth_rate_burst = 2; c.auth_rate_refill_secs = 3600; }).await;
    let mut statuses = Vec::new();
    for i in 0..3 {
        let resp = app.post("/auth/login")
            .header("x-real-ip", format!("198.51.100.{i}"))
            .json(&json!({ "display_name": "nobody", "password": "x" }))
            .send().await.unwrap();
        statuses.push(resp.status().as_u16());
    }
    assert_eq!(statuses, vec![401, 401, 429]);
}

#[tokio::test]
async fn rate_limit_buckets_follow_the_rightmost_x_forwarded_for() {
    let app = TestApp::spawn_with(|c| { c.auth_rate_burst = 2; c.auth_rate_refill_secs = 3600; }).await;
    let login = |xff: &'static str| {
        app.post("/auth/login")
            .header("x-forwarded-for", xff)
            .json(&json!({ "display_name": "nobody", "password": "x" }))
            .send()
    };
    assert_eq!(login("198.51.100.1").await.unwrap().status(), 401);
    assert_eq!(login("9.9.9.9, 198.51.100.1").await.unwrap().status(), 401);
    assert_eq!(login("8.8.8.8, 198.51.100.1").await.unwrap().status(), 429);
    // Another client keeps its own bucket.
    assert_eq!(login("198.51.100.2").await.unwrap().status(), 401);
    // Same IPv6 /64, different interface ids: one bucket.
    assert_eq!(login("1.1.1.1, 2001:db8:1:2::a").await.unwrap().status(), 401);
    assert_eq!(login("2.2.2.2, [2001:db8:1:2::b]:443").await.unwrap().status(), 401);
    assert_eq!(login("3.3.3.3, 2001:db8:1:2::c").await.unwrap().status(), 429);
}

#[tokio::test]
async fn multiple_x_forwarded_for_headers_use_the_last_entry() {
    let app = TestApp::spawn_with(|c| { c.auth_rate_burst = 2; c.auth_rate_refill_secs = 3600; }).await;
    let mut statuses = Vec::new();
    for i in 0..3 {
        let resp = app.post("/auth/login")
            .header("x-forwarded-for", format!("203.0.113.{i}"))
            .header("x-forwarded-for", "198.51.100.50")
            .json(&json!({ "display_name": "nobody", "password": "x" }))
            .send().await.unwrap();
        statuses.push(resp.status().as_u16());
    }
    assert_eq!(statuses, vec![401, 401, 429]);
}

#[tokio::test]
async fn message_style_is_validated_shared_and_resettable() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let c0 = app.cursor(&bob).await;

    let style = json!({ "bubble_color": "#ffd60a", "text_color": "#1C1C1E", "font": "rounded" });
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "message_style": style })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["bubble_color"], "#FFD60A");
    assert_eq!(body["text_color"], "#1C1C1E");
    assert_eq!(body["font"], "rounded");
    assert_eq!(body["display_name"], "Alice");

    // Everyone gets it: user.updated, and the snapshot users.
    let events = app.events_since(&bob, c0).await;
    let updated = events.iter().find(|e| e["type"] == "user.updated").expect("user.updated");
    assert_eq!(updated["payload"]["user"]["bubble_color"], "#FFD60A");
    let snapshot = app.sync_from(&bob, 0).await;
    let users = snapshot["snapshot"]["users"].as_array().unwrap();
    let alice_row = users.iter().find(|u| u["id"] == alice.user_id.to_string()).unwrap();
    assert_eq!(alice_row["font"], "rounded");

    // Unreadable, malformed or unknown values are refused and change nothing.
    for bad in [
        json!({ "bubble_color": "#777777", "text_color": "#FFFFFF", "font": "default" }),   // 4.48:1
        json!({ "bubble_color": "FFD60A", "text_color": "#1C1C1E", "font": "default" }),
        json!({ "bubble_color": "#FFD60A", "text_color": "#1C1C1E", "font": "comic" }),
    ] {
        let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "message_style": bad })).send().await.unwrap();
        assert_error(resp, 400, "bad_request").await;
    }
    let bubble: Option<String> = sqlx::query_scalar("SELECT bubble_color FROM users WHERE id = $1")
        .bind(alice.user_id).fetch_one(&app.db).await.unwrap();
    assert_eq!(bubble.as_deref(), Some("#FFD60A"));

    // Absent leaves it, null resets it.
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "display_name": "Alicia" })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["bubble_color"], "#FFD60A");
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "message_style": null })).send().await.unwrap();
    let body: serde_json::Value = resp.json().await.unwrap();
    assert!(body["bubble_color"].is_null() && body["text_color"].is_null() && body["font"].is_null(), "{body}");
}

/// A stored value this binary does not know (`users.font` has no CHECK; a rolled-back release meets the same) is read
/// as the enum's fallback: the user lists keep answering instead of failing for everyone.
#[tokio::test]
async fn an_unknown_stored_value_reads_as_the_fallback() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    sqlx::query("UPDATE users SET font = 'comic' WHERE id = $1").bind(alice.user_id).execute(&app.db).await.unwrap();

    let resp = app.auth_get(&bob, "/users").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let users: serde_json::Value = resp.json().await.unwrap();
    let row = users["users"].as_array().unwrap().iter().find(|u| u["id"] == alice.user_id.to_string()).cloned().unwrap();
    assert_eq!(row["font"], "default");

    let snapshot = app.sync_from(&bob, 0).await;
    let users = snapshot["snapshot"]["users"].as_array().unwrap();
    assert_eq!(users.iter().find(|u| u["id"] == alice.user_id.to_string()).unwrap()["font"], "default");
}

#[tokio::test]
async fn the_reset_password_command_gives_a_new_password_and_keeps_the_devices() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice Martin").await;
    let out = bijsender::auth::reset_password_command(&app.db, "alice martin").await.unwrap();
    let password = out.lines().next().unwrap().rsplit(' ').next().unwrap().to_string();
    assert!(out.starts_with("Nouveau mot de passe de Alice Martin : "), "{out}");
    assert_eq!(password.len(), 14, "{password}");

    let login = |password: String| app.post("/auth/login").json(&json!({ "display_name": "Alice Martin", "password": password, "device_name": "new" }));
    assert_error(login("correct horse".into()).send().await.unwrap(), 401, "invalid_credentials").await;
    assert_eq!(login(password).send().await.unwrap().status(), 200);
    // The device already signed in stays signed in.
    assert_eq!(app.get("/users").bearer_auth(&alice.token).send().await.unwrap().status(), 200);

    // By id too; a missing, ambiguous or non-human account is refused.
    assert!(bijsender::auth::reset_password_command(&app.db, &alice.user_id.to_string()).await.unwrap().contains("Alice Martin"));
    assert!(bijsender::auth::reset_password_command(&app.db, "Personne").await.is_err());
    assert!(bijsender::auth::reset_password_command(&app.db, "  ").await.is_err());
    assert!(bijsender::auth::reset_password_command(&app.db, "ia").await.is_err(), "only a human account");
}
