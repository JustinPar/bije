mod common;

use std::io::Cursor;

use common::{assert_error, TestApp};
use image::{DynamicImage, GenericImageView, ImageFormat, RgbImage};
use serde_json::json;

fn png(width: u32, height: u32) -> Vec<u8> {
    let img = DynamicImage::ImageRgb8(RgbImage::from_fn(width, height, |x, y| image::Rgb([(x % 255) as u8, (y % 255) as u8, 128])));
    let mut out = Vec::new();
    img.write_to(&mut Cursor::new(&mut out), ImageFormat::Png).unwrap();
    out
}

/// A JPEG with an APP1 "Exif" segment containing a fake GPS marker right after SOI.
fn jpeg_with_exif() -> Vec<u8> {
    let img = DynamicImage::ImageRgb8(RgbImage::from_pixel(64, 48, image::Rgb([200, 10, 10])));
    let mut plain = Vec::new();
    img.write_to(&mut Cursor::new(&mut plain), ImageFormat::Jpeg).unwrap();
    let payload = b"Exif\0\0GPSLatitude=48.8566;GPSLongitude=2.3522";
    let len = (payload.len() + 2) as u16;
    let mut out = vec![0xFF, 0xD8, 0xFF, 0xE1];
    out.extend_from_slice(&len.to_be_bytes());
    out.extend_from_slice(payload);
    out.extend_from_slice(&plain[2..]);
    out
}

async fn upload(app: &TestApp, s: &common::Session, bytes: Vec<u8>, mime: &str, purpose: Option<&str>) -> reqwest::Response {
    let part = reqwest::multipart::Part::bytes(bytes).file_name("upload").mime_str(mime).unwrap();
    let mut form = reqwest::multipart::Form::new().part("file", part);
    if let Some(p) = purpose {
        form = form.text("purpose", p.to_string());
    }
    app.auth_post(s, "/media").multipart(form).send().await.unwrap()
}

fn decode(bytes: &[u8]) -> DynamicImage {
    image::load_from_memory_with_format(bytes, ImageFormat::Jpeg).expect("server must return JPEG")
}

#[tokio::test]
async fn upload_resizes_and_serves_jpeg_full_and_thumb() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let resp = upload(&app, &alice, png(3000, 1000), "image/png", None).await;
    assert_eq!(resp.status(), 201);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["width"], 2048);
    assert_eq!(body["height"], 683);
    assert_eq!(body["mime"], "image/jpeg");
    let id = body["id"].as_str().unwrap();

    let resp = app.auth_get(&alice, &format!("/media/{id}")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["content-type"], "image/jpeg");
    assert!(resp.headers()["cache-control"].to_str().unwrap().contains("immutable"));
    let full = decode(&resp.bytes().await.unwrap());
    assert_eq!(full.dimensions(), (2048, 683));

    let resp = app.auth_get(&alice, &format!("/media/{id}/thumb")).send().await.unwrap();
    let thumb = decode(&resp.bytes().await.unwrap());
    assert_eq!(thumb.dimensions(), (400, 133));
}

#[tokio::test]
async fn small_images_are_not_upscaled() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let body: serde_json::Value = upload(&app, &alice, png(300, 200), "image/png", None).await.json().await.unwrap();
    assert_eq!(body["width"], 300);
    assert_eq!(body["height"], 200);
}

#[tokio::test]
async fn exif_and_gps_are_stripped() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let input = jpeg_with_exif();
    assert!(input.windows(4).any(|w| w == b"Exif"), "fixture must contain EXIF");
    let body: serde_json::Value = upload(&app, &alice, input, "image/jpeg", None).await.json().await.unwrap();
    let id = body["id"].as_str().unwrap();
    for path in [format!("/media/{id}"), format!("/media/{id}/thumb")] {
        let bytes = app.auth_get(&alice, &path).send().await.unwrap().bytes().await.unwrap();
        assert!(!bytes.windows(4).any(|w| w == b"Exif"), "{path} still has EXIF");
        assert!(!bytes.windows(3).any(|w| w == b"GPS"), "{path} still has GPS");
    }
}

#[tokio::test]
async fn rejects_heic_garbage_and_non_images() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    // HEIC "ftyp" box header: not decodable server-side, client must convert.
    let heic = b"\0\0\0\x18ftypheic\0\0\0\0mif1heic".to_vec();
    assert_error(upload(&app, &alice, heic, "image/heic", None).await, 400, "media_invalid").await;
    assert_error(upload(&app, &alice, b"hello".to_vec(), "text/plain", None).await, 400, "media_invalid").await;
    // PNG signature followed by garbage
    let mut broken = png(10, 10);
    broken.truncate(30);
    assert_error(upload(&app, &alice, broken, "image/png", None).await, 400, "media_invalid").await;
    // missing file part
    let form = reqwest::multipart::Form::new().text("purpose", "message");
    let resp = app.auth_post(&alice, "/media").multipart(form).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn rejects_files_over_20_mib() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let big = vec![0u8; 20 * 1024 * 1024 + 1];
    assert_error(upload(&app, &alice, big, "image/jpeg", None).await, 413, "media_too_large").await;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM media").fetch_one(&app.db).await.unwrap();
    assert_eq!(count, 0);
}

#[tokio::test]
async fn access_is_limited_to_owner_and_conversation_members() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let body: serde_json::Value = upload(&app, &alice, png(50, 50), "image/png", None).await.json().await.unwrap();
    let id = body["id"].as_str().unwrap().to_string();

    // not referenced yet: only the owner
    assert_error(app.auth_get(&bob, &format!("/media/{id}")).send().await.unwrap(), 403, "not_member").await;

    let conv = app.create_direct(&alice, bob.user_id).await;
    let resp = app.auth_post(&alice, &format!("/conversations/{conv}/messages"))
        .json(&json!({ "client_id": "img", "kind": "image", "media_id": id })).send().await.unwrap();
    assert_eq!(resp.status(), 201);

    assert_eq!(app.auth_get(&bob, &format!("/media/{id}")).send().await.unwrap().status(), 200);
    assert_eq!(app.auth_get(&bob, &format!("/media/{id}/thumb")).send().await.unwrap().status(), 200);
    assert_error(app.auth_get(&carol, &format!("/media/{id}")).send().await.unwrap(), 403, "not_member").await;
    assert_error(app.get(&format!("/media/{id}")).send().await.unwrap(), 401, "invalid_credentials").await;
    assert_error(app.auth_get(&bob, &format!("/media/{}", uuid::Uuid::new_v4())).send().await.unwrap(), 404, "not_found").await;
}

#[tokio::test]
async fn avatar_upload_is_square_thumb_and_visible_to_everyone() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let carol = app.register("Carol").await;
    let body: serde_json::Value = upload(&app, &alice, png(800, 400), "image/png", Some("avatar")).await.json().await.unwrap();
    let id = body["id"].as_str().unwrap().to_string();
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "avatar_media_id": id })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let resp = app.auth_get(&carol, &format!("/media/{id}/thumb")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(decode(&resp.bytes().await.unwrap()).dimensions(), (200, 200));
    // unknown purpose
    assert_error(upload(&app, &alice, png(10, 10), "image/png", Some("poster")).await, 400, "bad_request").await;
}

#[tokio::test]
async fn a_banner_upload_is_a_still_image() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let resp = upload(&app, &alice, png(3000, 1000), "image/png", Some("banner")).await;
    assert_eq!(resp.status(), 201);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert!(body["width"].as_u64().unwrap() <= 1600);
    let id = body["id"].as_str().unwrap();
    let thumb = app.auth_get(&alice, &format!("/media/{id}/thumb")).send().await.unwrap();
    assert_eq!(decode(&thumb.bytes().await.unwrap()).dimensions(), (200, 200));
}

/// A banner is readable by who sees the Bijou: public, invited, or member of a conversation holding its card.
#[tokio::test]
async fn a_bijou_banner_is_readable_by_who_sees_the_bijou() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let dave = app.register("Dave").await;
    let body: serde_json::Value = upload(&app, &alice, png(800, 400), "image/png", Some("banner")).await.json().await.unwrap();
    let media: uuid::Uuid = body["id"].as_str().unwrap().parse().unwrap();
    let discussion = app.create_group(&alice, "Fête", &[]).await;
    let bijou = uuid::Uuid::new_v4();
    sqlx::query(
        "INSERT INTO bijoux (id, conversation_id, owner_id, created_by, title, starts_at, visibility, banner_media_id)
         VALUES ($1, $2, $3, $3, 'Fête', now() + interval '1 day', 'private', $4)",
    )
    .bind(bijou).bind(discussion).bind(alice.user_id).bind(media)
    .execute(&app.db).await.unwrap();
    let status = |s: &common::Session, thumb: bool| {
        let path = format!("/media/{media}{}", if thumb { "/thumb" } else { "" });
        let req = app.auth_get(s, &path);
        async move { req.send().await.unwrap().status().as_u16() }
    };
    // a stranger sees nothing
    assert_eq!(status(&bob, false).await, 403);
    // a guest sees it, full image and thumb
    sqlx::query("INSERT INTO bijou_responses (bijou_id, user_id, status) VALUES ($1, $2, 'invited')")
        .bind(bijou).bind(bob.user_id).execute(&app.db).await.unwrap();
    assert_eq!((status(&bob, false).await, status(&bob, true).await), (200, 200));
    // a member of a conversation holding the card sees it
    assert_eq!(status(&carol, false).await, 403);
    let other = app.create_group(&alice, "Famille", &[carol.user_id]).await;
    let card = app.send_text(&alice, other, "carte").await["id"].as_str().unwrap().parse::<uuid::Uuid>().unwrap();
    sqlx::query("INSERT INTO bijou_cards (message_id, bijou_id, header) VALUES ($1, $2, 'shared')")
        .bind(card).bind(bijou).execute(&app.db).await.unwrap();
    assert_eq!(status(&carol, false).await, 200);
    assert_eq!(status(&dave, false).await, 403);
    // public: everyone
    sqlx::query("UPDATE bijoux SET visibility = 'public' WHERE id = $1").bind(bijou).execute(&app.db).await.unwrap();
    assert_eq!(status(&dave, false).await, 200);
}

/// Issue #27: a group photo is visible to the group's members, not to outsiders.
#[tokio::test]
async fn group_avatar_is_visible_to_members_only() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Groupe", &[bob.user_id]).await;
    let body: serde_json::Value = upload(&app, &alice, png(600, 300), "image/png", Some("avatar")).await.json().await.unwrap();
    let id = body["id"].as_str().unwrap().to_string();
    assert_error(app.auth_get(&bob, &format!("/media/{id}/thumb")).send().await.unwrap(), 403, "not_member").await;
    let resp = app.auth_patch(&alice, &format!("/conversations/{conv}")).json(&json!({ "avatar_media_id": id })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let resp = app.auth_get(&bob, &format!("/media/{id}/thumb")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(decode(&resp.bytes().await.unwrap()).dimensions(), (200, 200));
    assert_error(app.auth_get(&carol, &format!("/media/{id}/thumb")).send().await.unwrap(), 403, "not_member").await;
}

#[tokio::test]
async fn the_photo_of_a_public_group_is_visible_to_everyone() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let carol = app.register("Carol").await;
    let conv = app.create_group(&alice, "Vélo", &[]).await;
    let body: serde_json::Value = upload(&app, &alice, png(600, 300), "image/png", Some("avatar")).await.json().await.unwrap();
    let id = body["id"].as_str().unwrap().to_string();
    let path = format!("/conversations/{conv}");
    let resp = app.auth_patch(&alice, &path).json(&json!({ "avatar_media_id": id, "visibility": "public" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    // Shown in the list of public groups, to people who are not members.
    assert_eq!(app.auth_get(&carol, &format!("/media/{id}/thumb")).send().await.unwrap().status(), 200);

    app.auth_patch(&alice, &path).json(&json!({ "visibility": "private" })).send().await.unwrap();
    assert_error(app.auth_get(&carol, &format!("/media/{id}/thumb")).send().await.unwrap(), 403, "not_member").await;
}
