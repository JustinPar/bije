//! File messages (docs/superpowers/specs/2026-10-14-file-attachments-design.md).

mod common;

use common::{assert_error, Session, TestApp, BOT_ID};
use serde_json::{json, Value};
use uuid::Uuid;

/// `POST /media` purpose=file; `file_name`, when given, is sent as its own text part.
async fn upload_file(app: &TestApp, s: &Session, bytes: Vec<u8>, part_name: &str, mime: &str, file_name: Option<&str>) -> reqwest::Response {
    let part = reqwest::multipart::Part::bytes(bytes).file_name(part_name.to_string()).mime_str(mime).unwrap();
    let mut form = reqwest::multipart::Form::new().text("purpose", "file");
    if let Some(name) = file_name {
        form = form.text("file_name", name.to_string());
    }
    let form = form.part("file", part);
    app.auth_post(s, "/media").multipart(form).send().await.unwrap()
}

async fn uploaded(app: &TestApp, s: &Session, name: &str) -> Value {
    let resp = upload_file(app, s, b"%PDF-1.7 contenu".to_vec(), name, "application/pdf", None).await;
    assert_eq!(resp.status(), 201);
    resp.json().await.unwrap()
}

async fn send(app: &TestApp, s: &Session, conv: Uuid, body: Value) -> reqwest::Response {
    app.auth_post(s, &format!("/conversations/{conv}/messages")).json(&body).send().await.unwrap()
}

async fn upload_photo(app: &TestApp, s: &Session) -> Value {
    let mut png = Vec::new();
    image::DynamicImage::ImageRgb8(image::RgbImage::new(8, 8))
        .write_to(&mut std::io::Cursor::new(&mut png), image::ImageFormat::Png)
        .unwrap();
    let part = reqwest::multipart::Part::bytes(png).file_name("photo.png").mime_str("image/png").unwrap();
    let form = reqwest::multipart::Form::new().part("file", part);
    let resp = app.auth_post(s, "/media").multipart(form).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    resp.json().await.unwrap()
}

#[tokio::test]
async fn a_file_is_stored_as_is_and_downloaded_as_an_attachment() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bytes = b"PK\x03\x04 any bytes \x00\xff".to_vec();
    let resp = upload_file(&app, &alice, bytes.clone(), "C:\\Docs\\archive.zip", "Application/ZIP; charset=x", None).await;
    assert_eq!(resp.status(), 201);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["file_name"], "archive.zip", "the last element of the part's path");
    assert_eq!(body["mime"], "application/zip");
    assert_eq!(body["size"], bytes.len());
    assert_eq!((body["width"].clone(), body["height"].clone(), body["duration_ms"].clone()), (json!(0), json!(0), Value::Null));
    let id = body["id"].as_str().unwrap();

    for path in [format!("/media/{id}"), format!("/media/{id}/thumb")] {
        let got = app.auth_get(&alice, &path).send().await.unwrap();
        assert_eq!(got.status(), 200);
        let headers = got.headers().clone();
        assert_eq!(headers["content-type"], "application/zip");
        assert_eq!(headers["content-disposition"], "attachment; filename=\"archive.zip\"; filename*=UTF-8''archive.zip");
        assert_eq!(headers["x-content-type-options"], "nosniff");
        assert_eq!(headers["content-security-policy"], "sandbox");
        assert_eq!(got.bytes().await.unwrap().to_vec(), bytes, "never transformed");
    }
    let (path, thumb, name): (String, String, Option<String>) =
        sqlx::query_as("SELECT path, thumb_path, file_name FROM media WHERE id = $1")
            .bind(Uuid::parse_str(id).unwrap()).fetch_one(&app.db).await.unwrap();
    assert!(path.ends_with(".bin"), "{path}");
    assert_eq!(path, thumb, "no thumbnail");
    assert_eq!(name.as_deref(), Some("archive.zip"));
}

#[tokio::test]
async fn the_name_field_wins_and_names_and_types_are_cleaned() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let resp = upload_file(&app, &alice, b"x".to_vec(), "upload", "text/html", Some("  Été 2026.html ")).await;
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["file_name"], "Été 2026.html");
    assert_eq!(body["mime"], "text/html");
    let got = app.auth_get(&alice, &format!("/media/{}", body["id"].as_str().unwrap())).send().await.unwrap();
    // Even an HTML page is never shown by the browser on the API's origin.
    assert_eq!(got.headers()["content-disposition"], "attachment; filename=\"_t_ 2026.html\"; filename*=UTF-8''%C3%89t%C3%A9%202026.html");

    // Hand-built: reqwest refuses to send a malformed type.
    let raw = "--b\r\nContent-Disposition: form-data; name=\"purpose\"\r\n\r\nfile\r\n\
               --b\r\nContent-Disposition: form-data; name=\"file_name\"\r\n\r\n / \r\n\
               --b\r\nContent-Disposition: form-data; name=\"file\"; filename=\"x\"\r\nContent-Type: not a type\r\n\r\nx\r\n\
               --b--\r\n";
    let resp = app.auth_post(&alice, "/media").header("content-type", "multipart/form-data; boundary=b").body(raw).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["file_name"], "fichier");
    assert_eq!(body["mime"], "application/octet-stream");
}

#[tokio::test]
async fn empty_and_oversized_files_are_refused() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    assert_error(upload_file(&app, &alice, Vec::new(), "vide.txt", "text/plain", None).await, 400, "media_invalid").await;
    let limit = bijsender::media::file::MAX_FILE_BYTES;
    assert_error(upload_file(&app, &alice, vec![0u8; limit + 1], "gros.bin", "application/octet-stream", None).await, 413, "media_too_large").await;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM media").fetch_one(&app.db).await.unwrap();
    assert_eq!(count, 0);
    assert_eq!(upload_file(&app, &alice, vec![0u8; limit], "juste.bin", "application/octet-stream", None).await.status(), 201);
    // Photos keep their own limit, checked once the purpose is known.
    let part = reqwest::multipart::Part::bytes(vec![0u8; 20 * 1024 * 1024 + 1]).file_name("p.jpg").mime_str("image/jpeg").unwrap();
    let form = reqwest::multipart::Form::new().part("file", part).text("purpose", "message");
    assert_error(app.auth_post(&alice, "/media").multipart(form).send().await.unwrap(), 413, "media_too_large").await;
}

#[tokio::test]
async fn a_file_message_carries_its_file_and_reaches_the_members() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let file = uploaded(&app, &alice, "rapport.pdf").await;
    let id = file["id"].as_str().unwrap();
    // Not sent yet: only the sender.
    assert_error(app.auth_get(&bob, &format!("/media/{id}")).send().await.unwrap(), 403, "not_member").await;

    let resp = send(&app, &alice, conv, json!({"client_id": "f1", "kind": "file", "media_id": id, "body": "  le compte rendu "})).await;
    assert_eq!(resp.status(), 201);
    let msg: Value = resp.json().await.unwrap();
    assert_eq!(msg["kind"], "file");
    assert_eq!(msg["body"], "le compte rendu");
    assert_eq!(msg["file"], json!({"name": "rapport.pdf", "size": file["size"], "mime": "application/pdf"}));
    assert!(msg["voice"].is_null());

    let listed = app.messages(&bob, conv).await;
    assert_eq!(listed.last().unwrap()["file"]["name"], "rapport.pdf");
    assert_eq!(app.auth_get(&bob, &format!("/media/{id}")).send().await.unwrap().status(), 200);
    assert_error(app.auth_get(&carol, &format!("/media/{id}")).send().await.unwrap(), 403, "not_member").await;

    // Other messages carry `file: null`.
    let text = app.send_text(&alice, conv, "salut").await;
    assert!(text.as_object().unwrap().contains_key("file"));
    assert!(text["file"].is_null());
}

#[tokio::test]
async fn file_rules_are_enforced() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "G", &[bob.user_id]).await;
    let mine = uploaded(&app, &alice, "a.pdf").await;
    let his = uploaded(&app, &bob, "b.pdf").await;
    let photo = upload_photo(&app, &alice).await;
    let voice = app.upload_voice(&alice).await;

    assert_error(send(&app, &alice, conv, json!({"client_id": "a", "kind": "file"})).await, 400, "bad_request").await;
    assert_error(send(&app, &alice, conv, json!({"client_id": "b", "kind": "file", "media_id": his["id"]})).await, 400, "bad_request").await;
    // A photo or a voice recording is not a file, and a file is not a photo, a voice recording nor an avatar.
    assert_error(send(&app, &alice, conv, json!({"client_id": "c", "kind": "file", "media_id": photo["id"]})).await, 400, "bad_request").await;
    assert_error(send(&app, &alice, conv, json!({"client_id": "d", "kind": "file", "media_id": voice["id"]})).await, 400, "bad_request").await;
    assert_error(send(&app, &alice, conv, json!({"client_id": "e", "kind": "image", "media_id": mine["id"]})).await, 400, "bad_request").await;
    assert_error(send(&app, &alice, conv, json!({"client_id": "f", "kind": "voice", "media_id": mine["id"]})).await, 400, "bad_request").await;
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({"avatar_media_id": mine["id"]})).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({"avatar_media_id": mine["id"]})).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let long = "é".repeat(4001);
    assert_error(send(&app, &alice, conv, json!({"client_id": "g", "kind": "file", "media_id": mine["id"], "body": long})).await, 400, "bad_request").await;

    // No caption is fine, and a file can be sent again (forwarded) like a photo.
    let first: Value = send(&app, &alice, conv, json!({"client_id": "h", "kind": "file", "media_id": mine["id"]})).await.json().await.unwrap();
    assert_eq!(first["body"], "");
    assert_eq!(send(&app, &alice, conv, json!({"client_id": "i", "kind": "file", "media_id": mine["id"]})).await.status(), 201);
}

#[tokio::test]
async fn the_caption_is_editable_and_a_deleted_file_is_gone() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let file = uploaded(&app, &alice, "plan.pdf").await;
    let msg: Value = send(&app, &alice, conv, json!({"client_id": "f", "kind": "file", "media_id": file["id"], "body": "v1"})).await.json().await.unwrap();
    let id = msg["id"].as_str().unwrap();

    let edited: Value = app.auth_patch(&alice, &format!("/messages/{id}")).json(&json!({"body": "  "})).send().await.unwrap().json().await.unwrap();
    assert_eq!(edited["body"], "", "a caption can be emptied");
    assert_eq!(edited["file"]["name"], "plan.pdf");
    assert!(edited["edited_at"].is_string());

    let deleted: Value = app.auth_delete(&alice, &format!("/messages/{id}")).send().await.unwrap().json().await.unwrap();
    assert!(deleted["file"].is_null());
    assert!(deleted["media_id"].is_null());
    let media = file["id"].as_str().unwrap();
    assert_error(app.auth_get(&bob, &format!("/media/{media}")).send().await.unwrap(), 403, "not_member").await;
}

#[tokio::test]
async fn the_notification_shows_the_file_name() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let resp = app.auth_post(&bob, "/devices/push-token").json(&json!({ "apns_token": "tok-bob" })).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    let conv = app.create_direct(&alice, bob.user_id).await;
    let file = uploaded(&app, &alice, "facture.pdf").await;
    send(&app, &alice, conv, json!({"client_id": "f", "kind": "file", "media_id": file["id"], "body": "à payer"})).await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].alert.as_ref().unwrap().body, "📎 facture.pdf");
}

#[tokio::test]
async fn the_ai_sees_the_name_and_the_caption() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    let conv = app.create_group(&alice, "G", &[bot]).await;
    let file = uploaded(&app, &alice, "menu.pdf").await;
    // A caption never calls the AI, even with « @ia ».
    send(&app, &alice, conv, json!({"client_id": "f", "kind": "file", "media_id": file["id"], "body": "@ia le menu"})).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.ai.calls().is_empty());

    app.send_text(&alice, conv, "@ia qu'est-ce que j'ai envoyé ?").await;
    app.wait_bot_messages(conv, 1).await;
    let prompt = &app.ai.calls()[0].messages[0].content;
    assert!(prompt.contains("Alice: [fichier menu.pdf] @ia le menu"), "{prompt}");
}
