//! Animated GIF and WebP (#13, docs/superpowers/specs/2026-10-15-gif-design.md): kept as sent, thumbnail, limits,
//! avatars, `MessageDto.image`.

mod common;

use common::{assert_error, Session, TestApp, ANIMATED_WEBP, STILL_WEBP};
use image::{
    codecs::gif::{GifEncoder, Repeat},
    Delay, Frame, GenericImageView, ImageFormat, Rgba, RgbaImage,
};
use serde_json::{json, Value};
use uuid::Uuid;

/// An animated GIF: `frames` frames of `w`×`h`, the first red, the others blue.
fn gif(w: u32, h: u32, frames: usize) -> Vec<u8> {
    let mut out = Vec::new();
    {
        let mut enc = GifEncoder::new(&mut out);
        enc.set_repeat(Repeat::Infinite).unwrap();
        let all = (0..frames).map(|i| {
            let color = if i == 0 { Rgba([255, 0, 0, 255]) } else { Rgba([0, 0, 255, 255]) };
            Frame::from_parts(RgbaImage::from_pixel(w, h, color), 0, 0, Delay::from_numer_denom_ms(100, 1))
        });
        enc.encode_frames(all).unwrap();
    }
    out
}

/// The same GIF padded to at least `len` bytes with a comment extension, which every decoder skips.
fn padded(mut gif: Vec<u8>, len: usize) -> Vec<u8> {
    assert_eq!(gif.pop(), Some(0x3B), "GIF trailer");
    gif.extend_from_slice(&[0x21, 0xFE]);
    while gif.len() < len {
        gif.push(255);
        gif.extend_from_slice(&[b'x'; 255]);
    }
    gif.extend_from_slice(&[0x00, 0x3B]);
    gif
}

fn png(w: u32, h: u32) -> Vec<u8> {
    let mut out = Vec::new();
    image::DynamicImage::ImageRgb8(image::RgbImage::new(w, h))
        .write_to(&mut std::io::Cursor::new(&mut out), ImageFormat::Png)
        .unwrap();
    out
}

async fn upload(app: &TestApp, s: &Session, bytes: Vec<u8>, purpose: &str) -> reqwest::Response {
    let part = reqwest::multipart::Part::bytes(bytes).file_name("image").mime_str("application/octet-stream").unwrap();
    let form = reqwest::multipart::Form::new().text("purpose", purpose.to_string()).part("file", part);
    app.auth_post(s, "/media").multipart(form).send().await.unwrap()
}

async fn uploaded(app: &TestApp, s: &Session, bytes: Vec<u8>, purpose: &str) -> Value {
    let resp = upload(app, s, bytes, purpose).await;
    assert_eq!(resp.status(), 201);
    resp.json().await.unwrap()
}

async fn is_animated(app: &TestApp, media: &Value) -> bool {
    let id: Uuid = media["id"].as_str().unwrap().parse().unwrap();
    sqlx::query_scalar("SELECT animated FROM media WHERE id = $1").bind(id).fetch_one(&app.db).await.unwrap()
}

/// A JPEG whose top-left corner is red (the first frame of `gif`).
fn red_first(jpeg: &[u8]) -> bool {
    let img = image::load_from_memory_with_format(jpeg, ImageFormat::Jpeg).expect("a JPEG");
    let [r, _, b] = img.to_rgb8().get_pixel(1, 1).0;
    r > 200 && b < 60
}

#[tokio::test]
async fn animated_gif_and_webp_are_kept_as_sent() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    for (bytes, mime, w, h) in [(gif(64, 48, 3), "image/gif", 64, 48), (ANIMATED_WEBP.to_vec(), "image/webp", 32, 24)] {
        let body = uploaded(&app, &lea, bytes.clone(), "message").await;
        assert_eq!(body["mime"], mime);
        assert_eq!((body["width"].as_u64(), body["height"].as_u64()), (Some(w), Some(h)));
        assert_eq!(body["size"], bytes.len());
        assert!(body["duration_ms"].is_null() && body["file_name"].is_null());
        assert!(is_animated(&app, &body).await);
        let id = body["id"].as_str().unwrap();
        let full = app.auth_get(&lea, &format!("/media/{id}")).send().await.unwrap();
        assert_eq!(full.headers()["content-type"], mime);
        assert_eq!(full.bytes().await.unwrap().to_vec(), bytes, "stored as sent");
        let thumb = app.auth_get(&lea, &format!("/media/{id}/thumb")).send().await.unwrap();
        assert_eq!(thumb.headers()["content-type"], "image/jpeg");
        assert!(red_first(&thumb.bytes().await.unwrap()), "the first frame");
    }
}

#[tokio::test]
async fn still_gif_and_webp_become_jpeg_photos() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    for bytes in [gif(40, 30, 1), STILL_WEBP.to_vec()] {
        let body = uploaded(&app, &lea, bytes, "message").await;
        assert_eq!(body["mime"], "image/jpeg");
        assert!(!is_animated(&app, &body).await);
    }
    // A still GIF is held to the photo limit (20 MiB), not to the animation one (15 MB).
    let big_still = padded(gif(40, 30, 1), 16_000_000);
    assert_eq!(uploaded(&app, &lea, big_still, "message").await["mime"], "image/jpeg");
}

#[tokio::test]
async fn animations_over_the_limits_are_refused() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let resp = upload(&app, &lea, gif(1025, 8, 2), "message").await;
    assert_eq!(resp.status(), 400);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["error"], json!({"code": "media_invalid", "message": "animated image too large"}));
    assert_error(upload(&app, &lea, gif(2, 2, 501), "message").await, 400, "media_invalid").await;
    assert_error(upload(&app, &lea, padded(gif(8, 8, 2), 15_000_001), "message").await, 413, "media_too_large").await;
    let mut cut = gif(64, 48, 3);
    cut.truncate(cut.len() - 10);
    assert_error(upload(&app, &lea, cut, "message").await, 400, "media_invalid").await;
    let count: i64 = sqlx::query_scalar("SELECT count(*) FROM media").fetch_one(&app.db).await.unwrap();
    assert_eq!(count, 0, "nothing stored");
}

#[tokio::test]
async fn avatars_are_never_animated() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let avatar = uploaded(&app, &lea, gif(300, 300, 3), "avatar").await;
    assert_eq!(avatar["mime"], "image/jpeg");
    assert!(!is_animated(&app, &avatar).await);
    let id = avatar["id"].as_str().unwrap();
    let full = app.auth_get(&lea, &format!("/media/{id}")).send().await.unwrap().bytes().await.unwrap();
    assert!(red_first(&full), "flattened to the first frame");
    let thumb = app.auth_get(&lea, &format!("/media/{id}/thumb")).send().await.unwrap().bytes().await.unwrap();
    assert_eq!(image::load_from_memory(&thumb).unwrap().dimensions(), (200, 200));

    // A GIF uploaded for a message cannot become a profile or group photo.
    let message_gif = uploaded(&app, &lea, gif(64, 48, 3), "message").await;
    let resp = app.auth_patch(&lea, "/users/me").json(&json!({ "avatar_media_id": message_gif["id"] })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    let group = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let resp = app.auth_patch(&lea, &format!("/conversations/{group}")).json(&json!({ "avatar_media_id": message_gif["id"] })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;
    // The flattened one can.
    let resp = app.auth_patch(&lea, "/users/me").json(&json!({ "avatar_media_id": id })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let png_avatar = uploaded(&app, &lea, png(50, 50), "avatar").await;
    let resp = app.auth_patch(&lea, &format!("/conversations/{group}")).json(&json!({ "avatar_media_id": png_avatar["id"] })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
}

async fn send_image(app: &TestApp, s: &Session, conv: Uuid, media: &Value) -> Value {
    let body = json!({ "client_id": Uuid::new_v4(), "kind": "image", "media_id": media["id"] });
    let resp = app.auth_post(s, &format!("/conversations/{conv}/messages")).json(&body).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    resp.json().await.unwrap()
}

#[tokio::test]
async fn image_messages_carry_their_picture() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    let animated = uploaded(&app, &lea, gif(64, 48, 3), "message").await;
    let sent = send_image(&app, &lea, conv, &animated).await;
    assert_eq!(sent["image"], json!({ "mime": "image/gif", "width": 64, "height": 48, "animated": true }));
    let photo = uploaded(&app, &lea, png(30, 20), "message").await;
    let sent_photo = send_image(&app, &lea, conv, &photo).await;
    assert_eq!(sent_photo["image"], json!({ "mime": "image/jpeg", "width": 30, "height": 20, "animated": false }));
    let text = app.send_text(&lea, conv, "salut").await;
    assert!(text["image"].is_null());

    // Every read carries it: history (sync shares MESSAGE_COLUMNS with it).
    let history = app.messages(&tom, conv).await;
    assert_eq!(history.iter().filter(|m| m["image"]["animated"] == true).count(), 1);

    // Deleted: null, like `file` and `voice`.
    let id = sent["id"].as_str().unwrap();
    let deleted: Value = app.auth_delete(&lea, &format!("/messages/{id}")).send().await.unwrap().json().await.unwrap();
    assert!(deleted["image"].is_null());
}

/// The animated WebP fixture with an `EXIF` chunk holding `payload`, flagged in its VP8X chunk.
fn webp_with_exif(payload: &[u8]) -> Vec<u8> {
    let mut out = ANIMATED_WEBP.to_vec();
    out.extend_from_slice(b"EXIF");
    out.extend_from_slice(&(payload.len() as u32).to_le_bytes());
    out.extend_from_slice(payload);
    if payload.len() % 2 == 1 {
        out.push(0);
    }
    let riff = (out.len() - 8) as u32;
    out[4..8].copy_from_slice(&riff.to_le_bytes());
    out[20] |= 0x08;
    out
}

#[tokio::test]
async fn animation_metadata_is_not_stored() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let body = uploaded(&app, &lea, webp_with_exif(b"GPSLatitude 48.8566"), "message").await;
    assert_eq!(body["mime"], "image/webp");
    let id = body["id"].as_str().unwrap();
    let served = app.auth_get(&lea, &format!("/media/{id}")).send().await.unwrap().bytes().await.unwrap().to_vec();
    assert!(!served.windows(11).any(|w| w == b"GPSLatitude"), "EXIF removed");
    assert_eq!((&served[..4], &served[8..12]), (&b"RIFF"[..], &b"WEBP"[..]));
    assert_eq!(body["size"], served.len(), "size of the stored file");
}
