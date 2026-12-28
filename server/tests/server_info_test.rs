//! The server's administrator and its appearance (docs/superpowers/specs/2026-12-27-multi-server-design.md):
//! `users.server_admin`, `GET/PATCH /server/info`, `GET/PUT/DELETE /server/icon`, `server.updated`, `server admin`.
mod common;

use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use uuid::Uuid;

fn png(width: u32, height: u32) -> Vec<u8> {
    let img = image::DynamicImage::ImageRgb8(image::RgbImage::from_pixel(width, height, image::Rgb([36, 80, 255])));
    let mut out = Vec::new();
    img.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).unwrap();
    out
}

async fn upload_avatar(app: &TestApp, s: &Session) -> Uuid {
    let part = reqwest::multipart::Part::bytes(png(600, 600)).file_name("logo.png").mime_str("image/png").unwrap();
    let form = reqwest::multipart::Form::new().text("purpose", "avatar").part("file", part);
    let resp = app.auth_post(s, "/media").multipart(form).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    resp.json::<Value>().await.unwrap()["id"].as_str().unwrap().parse().unwrap()
}

async fn info(app: &TestApp) -> Value {
    let resp = app.get("/server/info").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    resp.json().await.unwrap()
}

async fn me(app: &TestApp, s: &Session) -> Value {
    let resp = app.auth_get(s, "/users/me").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    resp.json().await.unwrap()
}

#[tokio::test]
async fn without_choices_the_info_comes_from_the_address_then_the_variables() {
    let app = TestApp::spawn_with(|c| c.public_url = "https://chat.example.org/".into()).await;
    let v = info(&app).await;
    assert_eq!(v["name"], "chat.example.org");
    assert_eq!(v["short_name"], "chat.example", "the first word, 12 characters at most");
    assert_eq!(v["color"], Value::Null);
    assert_eq!(v["icon_url"], Value::Null);
    assert!(v["updated_at"].is_string());

    let app = TestApp::spawn_with(|c| c.operator_name = Some("Asso du quartier".into())).await;
    let v = info(&app).await;
    assert_eq!((v["name"].as_str(), v["short_name"].as_str()), (Some("Asso du quartier"), Some("Asso")));

    let app = TestApp::spawn_with(|c| {
        c.operator_name = Some("Association des voisins".into());
        c.server_name = Some("Les voisins".into());
        c.server_short_name = Some("Voisinage du 12e".into());
        c.server_color = Some("#0f9f6e".into());
    })
    .await;
    let v = info(&app).await;
    assert_eq!(v["name"], "Les voisins");
    assert_eq!(v["short_name"], "Voisinage du", "cut at 12 characters");
    assert_eq!(v["color"], "#0f9f6e");
}

#[tokio::test]
async fn the_first_account_is_the_administrator_and_only_it_sees_so() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    assert_eq!(me(&app, &lea).await["server_admin"], true);
    assert_eq!(me(&app, &tom).await["server_admin"], false);
    assert_eq!(me(&app, &tom).await["display_name"], "Tom");

    // Sign-in and profile answers carry it; nothing about the others does.
    let login = app.post("/auth/login").json(&json!({ "display_name": "Léa", "password": "correct horse" })).send().await.unwrap();
    assert_eq!(login.json::<Value>().await.unwrap()["user"]["server_admin"], true);
    let patched = app.auth_patch(&tom, "/users/me").json(&json!({ "display_name": "Tommy" })).send().await.unwrap();
    assert_eq!(patched.json::<Value>().await.unwrap()["server_admin"], false);
    let users = app.auth_get(&tom, "/users").send().await.unwrap().json::<Value>().await.unwrap();
    assert!(users["users"].as_array().unwrap().iter().all(|u| u.get("server_admin").is_none()), "{users}");
    let snapshot = app.sync_from(&tom, 0).await;
    assert!(snapshot["snapshot"]["users"].as_array().unwrap().iter().all(|u| u.get("server_admin").is_none()));

    assert_eq!(app.get("/users/me").send().await.unwrap().status(), 401);
}

#[tokio::test]
async fn only_the_administrator_changes_the_info_and_everyone_hears_of_it() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let since = app.cursor(&tom).await;

    let change = json!({ "name": "Asso du quartier", "short_name": "Asso", "color": "#7C3AED" });
    assert_error(app.auth_patch(&tom, "/server/info").json(&change).send().await.unwrap(), 403, "forbidden").await;
    assert_eq!(app.patch("/server/info").json(&change).send().await.unwrap().status(), 401);

    for bad in [
        json!({ "name": "  " }),
        json!({ "name": "x".repeat(61) }),
        json!({ "short_name": "" }),
        json!({ "short_name": "x".repeat(13) }),
        json!({ "color": "#123456" }),
        json!({ "color": "blue" }),
    ] {
        assert_error(app.auth_patch(&lea, "/server/info").json(&bad).send().await.unwrap(), 400, "bad_request").await;
    }
    assert!(app.events_since(&tom, since).await.iter().all(|e| e["type"] != "server.updated"), "nothing changed yet");

    let resp = app.auth_patch(&lea, "/server/info").json(&change).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let v: Value = resp.json().await.unwrap();
    assert_eq!((v["name"].as_str(), v["short_name"].as_str(), v["color"].as_str()), (Some("Asso du quartier"), Some("Asso"), Some("#7c3aed")));
    assert_eq!(info(&app).await, v);
    let events = app.events_since(&tom, since).await;
    let updated: Vec<&Value> = events.iter().filter(|e| e["type"] == "server.updated").collect();
    assert_eq!(updated.len(), 1, "{events:?}");
    assert_eq!(updated[0]["conversation_id"], Value::Null);
    assert_eq!(updated[0]["payload"], json!({}));

    // An absent field stays; `color: null` removes the colour; the name length counts characters.
    let v: Value = app.auth_patch(&lea, "/server/info").json(&json!({ "color": null, "name": "é".repeat(60) })).send().await.unwrap().json().await.unwrap();
    assert_eq!(v["color"], Value::Null);
    assert_eq!(v["short_name"], "Asso");
    assert_eq!(v["name"].as_str().unwrap().chars().count(), 60);

    // `null` brings the name and the short name back to their defaults (the variables, else the host).
    let v: Value = app.auth_patch(&lea, "/server/info").json(&json!({ "name": null, "short_name": null })).send().await.unwrap().json().await.unwrap();
    let default = info(&TestApp::spawn().await).await;
    assert_eq!((&v["name"], &v["short_name"]), (&default["name"], &default["short_name"]));
}

#[tokio::test]
async fn the_administrator_sets_and_removes_the_icon_served_to_anyone() {
    let app = TestApp::spawn_with(|c| c.public_url = "https://bije.example.org".into()).await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    assert_error(app.get("/server/icon").send().await.unwrap(), 404, "not_found").await;

    let toms = upload_avatar(&app, &tom).await;
    assert_error(app.auth_put(&tom, "/server/icon").json(&json!({ "media_id": toms })).send().await.unwrap(), 403, "forbidden").await;
    // Léa may not use Tom's upload, nor a voice recording.
    assert_error(app.auth_put(&lea, "/server/icon").json(&json!({ "media_id": toms })).send().await.unwrap(), 400, "bad_request").await;
    let voice: Uuid = app.upload_voice(&lea).await["id"].as_str().unwrap().parse().unwrap();
    assert_error(app.auth_put(&lea, "/server/icon").json(&json!({ "media_id": voice })).send().await.unwrap(), 400, "bad_request").await;

    let since = app.cursor(&tom).await;
    let logo = upload_avatar(&app, &lea).await;
    let resp = app.auth_put(&lea, "/server/icon").json(&json!({ "media_id": logo })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let v: Value = resp.json().await.unwrap();
    let url = v["icon_url"].as_str().unwrap().to_string();
    assert_eq!(url, format!("https://bije.example.org/server/icon?v={}", logo.simple()));
    assert!(app.events_since(&tom, since).await.iter().any(|e| e["type"] == "server.updated"));

    // Public, revalidated with its ETag.
    let resp = app.get(&format!("/server/icon?v={}", logo.simple())).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["content-type"], "image/jpeg");
    assert_eq!(resp.headers()["cache-control"], "no-cache");
    let etag = resp.headers()["etag"].to_str().unwrap().to_string();
    let bytes = resp.bytes().await.unwrap();
    let img = image::load_from_memory(&bytes).unwrap();
    assert_eq!((img.width(), img.height()), (600, 600));
    let again = app.get("/server/icon").header("if-none-match", &etag).send().await.unwrap();
    assert_eq!(again.status(), 304);

    // The icon is never an orphan, even a day later.
    sqlx::query("UPDATE media SET created_at = now() - interval '2 days' WHERE id = $1").bind(logo).execute(&app.db).await.unwrap();
    bijsender::media::retention::purge_orphan_media(&app.state).await.unwrap();
    assert_eq!(app.get("/server/icon").send().await.unwrap().status(), 200);

    // A new icon: a new ETag.
    let second = upload_avatar(&app, &lea).await;
    app.auth_put(&lea, "/server/icon").json(&json!({ "media_id": second })).send().await.unwrap();
    let resp = app.get("/server/icon").header("if-none-match", &etag).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_ne!(resp.headers()["etag"].to_str().unwrap(), etag);

    assert_error(app.auth_delete(&tom, "/server/icon").send().await.unwrap(), 403, "forbidden").await;
    let since = app.cursor(&tom).await;
    let v: Value = app.auth_delete(&lea, "/server/icon").send().await.unwrap().json().await.unwrap();
    assert_eq!(v["icon_url"], Value::Null);
    assert!(app.events_since(&tom, since).await.iter().any(|e| e["type"] == "server.updated"));
    assert_error(app.get("/server/icon").send().await.unwrap(), 404, "not_found").await;
}

#[tokio::test]
async fn the_admin_command_shows_gives_and_removes_the_right() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom Durand").await;
    let db = app.db.clone();
    let cmd = |args: String| {
        let db = db.clone();
        async move { bijsender::server_info::admin_command(&db, &args).await }
    };
    assert_eq!(cmd("Tom Durand".into()).await.unwrap(), "Tom Durand n'est pas administrateur du serveur.");
    assert_eq!(cmd("tom durand on".into()).await.unwrap(), "Tom Durand est administrateur du serveur.");
    assert_eq!(me(&app, &tom).await["server_admin"], true);
    let resp = app.auth_patch(&tom, "/server/info").json(&json!({ "short_name": "Durand" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(cmd(format!("{} off", lea.user_id)).await.unwrap(), "Léa n'est pas administrateur du serveur.");
    assert_eq!(me(&app, &lea).await["server_admin"], false);
    assert!(cmd("Personne".into()).await.is_err());
    assert!(cmd("  ".into()).await.is_err());
    assert!(cmd("ia on".into()).await.is_err(), "only a human account");
}

#[tokio::test]
async fn the_admin_command_looks_by_id_first() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    // A name that is another account's id: the id wins.
    sqlx::query("UPDATE users SET display_name = $1 WHERE id = $2").bind(lea.user_id.to_string()).bind(tom.user_id).execute(&app.db).await.unwrap();
    let out = bijsender::server_info::admin_command(&app.db, &lea.user_id.to_string()).await.unwrap();
    assert_eq!(out, "Léa est administrateur du serveur.");
    let out = bijsender::server_info::admin_command(&app.db, &format!("{} on", tom.user_id)).await.unwrap();
    assert_eq!(out, format!("{} est administrateur du serveur.", lea.user_id), "Tom (named after Léa's id), by his own id");
    assert!(bijsender::server_info::admin_command(&app.db, &uuid::Uuid::new_v4().to_string()).await.is_err());
}

#[tokio::test]
async fn a_deleted_administrator_is_one_no_more() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let resp = app.auth_delete(&lea, "/users/me").json(&json!({ "password": "correct horse" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let admin: bool = sqlx::query_scalar("SELECT server_admin FROM users WHERE id = $1").bind(lea.user_id).fetch_one(&app.db).await.unwrap();
    assert!(!admin);
    // No human account left: the next one is the server's first again, and its administrator.
    let tom = app.register("Tom").await;
    assert_eq!(me(&app, &tom).await["server_admin"], true);
}
