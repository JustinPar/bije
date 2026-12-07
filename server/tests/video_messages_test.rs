//! Video messages (docs/superpowers/specs/2026-11-12-video-messages-design.md).

mod common;

use bijsender::media::retention::expire_voice_audio;
use common::{assert_error, Session, TestApp, BOT_ID};
use serde_json::{json, Value};
use uuid::Uuid;

const VIDEO: &[u8] = include_bytes!("fixtures/video-2s.mp4");
const PORTRAIT: &[u8] = include_bytes!("fixtures/video-2s-portrait.mov");
const HEVC: &[u8] = include_bytes!("fixtures/video-2s-hevc.mp4");
const FRAGMENTED: &[u8] = include_bytes!("fixtures/video-2s-fragmented.mp4");
const MPEG4: &[u8] = include_bytes!("fixtures/video-mpeg4.mp4");
const TOO_LONG: &[u8] = include_bytes!("fixtures/video-306s.mp4");

fn png(width: u32, height: u32) -> Vec<u8> {
    let mut out = Vec::new();
    image::DynamicImage::ImageRgb8(image::RgbImage::new(width, height))
        .write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png)
        .unwrap();
    out
}

/// `POST /media` purpose=video, with a poster when given (the order the apps use: purpose, poster, file).
async fn upload_video(app: &TestApp, s: &Session, bytes: &[u8], poster: Option<Vec<u8>>) -> reqwest::Response {
    let mut form = reqwest::multipart::Form::new().text("purpose", "video");
    if let Some(poster) = poster {
        form = form.part("poster", reqwest::multipart::Part::bytes(poster).file_name("poster.png").mime_str("image/png").unwrap());
    }
    let part = reqwest::multipart::Part::bytes(bytes.to_vec()).file_name("clip.mov").mime_str("video/quicktime").unwrap();
    app.auth_post(s, "/media").multipart(form.part("file", part)).send().await.unwrap()
}

async fn uploaded(app: &TestApp, s: &Session, poster: bool) -> Uuid {
    let resp = upload_video(app, s, VIDEO, poster.then(|| png(64, 36))).await;
    assert_eq!(resp.status(), 201);
    let body: Value = resp.json().await.unwrap();
    body["id"].as_str().unwrap().parse().unwrap()
}

async fn send(app: &TestApp, s: &Session, conv: Uuid, body: Value) -> reqwest::Response {
    app.auth_post(s, &format!("/conversations/{conv}/messages")).json(&body).send().await.unwrap()
}

async fn send_video(app: &TestApp, s: &Session, conv: Uuid, media: Uuid, caption: &str) -> Value {
    let resp = send(app, s, conv, json!({ "client_id": Uuid::new_v4(), "kind": "video", "media_id": media, "body": caption })).await;
    assert_eq!(resp.status(), 201);
    resp.json().await.unwrap()
}

#[tokio::test]
async fn a_video_is_stored_as_is_with_its_poster_and_served_by_ranges() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let resp = upload_video(&app, &alice, VIDEO, Some(png(64, 36))).await;
    assert_eq!(resp.status(), 201);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["mime"], "video/mp4");
    assert_eq!((body["width"].clone(), body["height"].clone()), (json!(320), json!(180)));
    assert_eq!(body["size"], VIDEO.len());
    assert_eq!(body["file_name"], Value::Null);
    let ms = body["duration_ms"].as_u64().unwrap();
    assert!((1900..=2100).contains(&ms), "{ms}");
    let id = body["id"].as_str().unwrap();

    let full = app.auth_get(&alice, &format!("/media/{id}")).send().await.unwrap();
    assert_eq!(full.status(), 200);
    let headers = full.headers().clone();
    assert_eq!(headers["content-type"], "video/mp4");
    assert_eq!(headers["content-length"], VIDEO.len().to_string().as_str());
    assert_eq!(headers["accept-ranges"], "bytes");
    assert!(headers.get("content-disposition").is_none(), "played in place, not downloaded");
    assert_eq!(full.bytes().await.unwrap().as_ref(), VIDEO, "never transformed");

    let part = app.auth_get(&alice, &format!("/media/{id}")).header("Range", "bytes=100-199").send().await.unwrap();
    assert_eq!(part.status(), 206);
    assert_eq!(part.headers()["content-range"], format!("bytes 100-199/{}", VIDEO.len()).as_str());
    assert_eq!(part.headers()["content-length"], "100");
    assert_eq!(part.bytes().await.unwrap().as_ref(), &VIDEO[100..200]);
    let tail = app.auth_get(&alice, &format!("/media/{id}")).header("Range", "bytes=-10").send().await.unwrap();
    assert_eq!(tail.status(), 206);
    assert_eq!(tail.bytes().await.unwrap().as_ref(), &VIDEO[VIDEO.len() - 10..]);
    let outside = app.auth_get(&alice, &format!("/media/{id}")).header("Range", format!("bytes={}-", VIDEO.len())).send().await.unwrap();
    assert_eq!(outside.status(), 416);

    let thumb = app.auth_get(&alice, &format!("/media/{id}/thumb")).send().await.unwrap();
    assert_eq!(thumb.status(), 200);
    assert_eq!(thumb.headers()["content-type"], "image/jpeg");
    let poster = image::load_from_memory(&thumb.bytes().await.unwrap()).unwrap();
    assert_eq!((poster.width(), poster.height()), (64, 36));

    let (path, thumb_path): (String, String) = sqlx::query_as("SELECT path, thumb_path FROM media WHERE id = $1")
        .bind(Uuid::parse_str(id).unwrap()).fetch_one(&app.db).await.unwrap();
    assert!(path.ends_with(".mp4") && thumb_path.ends_with("_thumb.jpg"), "{path} {thumb_path}");
    let leftovers = std::fs::read_dir(app.media_dir.path().join(".tmp")).unwrap().count();
    assert_eq!(leftovers, 0, "the temporary upload was moved in place");
}

#[tokio::test]
async fn portrait_hevc_and_fragmented_videos_are_accepted() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let portrait: Value = upload_video(&app, &alice, PORTRAIT, None).await.json().await.unwrap();
    assert_eq!((portrait["width"].clone(), portrait["height"].clone()), (json!(180), json!(320)), "the rotation is applied");
    let hevc = upload_video(&app, &alice, HEVC, None).await;
    assert_eq!(hevc.status(), 201);
    let fragmented: Value = upload_video(&app, &alice, FRAGMENTED, None).await.json().await.unwrap();
    let ms = fragmented["duration_ms"].as_u64().unwrap();
    assert!((1900..=2100).contains(&ms), "{ms}");
}

#[tokio::test]
async fn bad_videos_posters_and_sizes_are_refused() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    assert_error(upload_video(&app, &alice, MPEG4, None).await, 400, "media_invalid").await;
    assert_error(upload_video(&app, &alice, b"not a video", None).await, 400, "media_invalid").await;
    assert_error(upload_video(&app, &alice, &png(8, 8), None).await, 400, "media_invalid").await;
    assert_error(upload_video(&app, &alice, TOO_LONG, None).await, 400, "video_too_long").await;
    assert_error(upload_video(&app, &alice, VIDEO, Some(b"not an image".to_vec())).await, 400, "media_invalid").await;
    let huge = vec![0u8; 100_000_001];
    assert_error(upload_video(&app, &alice, &huge, None).await, 413, "media_too_large").await;
    // A file of 25 MB + 1 sent with purpose=file is still refused at its own limit.
    let form = reqwest::multipart::Form::new()
        .text("purpose", "file")
        .part("file", reqwest::multipart::Part::bytes(vec![0u8; 25_000_001]).file_name("big.bin"));
    assert_error(app.auth_post(&alice, "/media").multipart(form).send().await.unwrap(), 413, "media_too_large").await;
    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM media").fetch_one(&app.db).await.unwrap();
    assert_eq!(rows, 0);
    let leftovers = std::fs::read_dir(app.media_dir.path().join(".tmp")).unwrap().count();
    assert_eq!(leftovers, 0, "refused uploads are deleted");
}

#[tokio::test]
async fn a_video_message_carries_its_video_and_a_caption_like_a_photo() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = uploaded(&app, &alice, true).await;
    let msg = send_video(&app, &alice, conv, media, "Le premier pas de Jules").await;
    assert_eq!(msg["kind"], "video");
    assert_eq!(msg["body"], "Le premier pas de Jules");
    let video = &msg["video"];
    assert_eq!((video["width"].clone(), video["height"].clone(), video["mime"].clone()), (json!(320), json!(180), json!("video/mp4")));
    assert_eq!(video["size"], VIDEO.len());
    assert_eq!(video["poster"], true);
    assert!(video["duration_ms"].as_i64().unwrap() > 1900);
    assert_eq!((msg["file"].clone(), msg["image"].clone(), msg["voice"].clone()), (Value::Null, Value::Null, Value::Null));

    // Bob, a member, can play it and see its poster.
    assert_eq!(app.auth_get(&bob, &format!("/media/{media}")).send().await.unwrap().status(), 200);
    assert_eq!(app.auth_get(&bob, &format!("/media/{media}/thumb")).send().await.unwrap().status(), 200);

    let id = msg["id"].as_str().unwrap();
    let edited = app.auth_patch(&alice, &format!("/messages/{id}")).json(&json!({ "body": "Jules marche !" })).send().await.unwrap();
    assert_eq!(edited.status(), 200);
    let deleted: Value = app.auth_delete(&alice, &format!("/messages/{id}")).send().await.unwrap().json().await.unwrap();
    assert_eq!(deleted["video"], Value::Null);
}

#[tokio::test]
async fn without_a_poster_the_thumbnail_is_not_found() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = uploaded(&app, &alice, false).await;
    let msg = send_video(&app, &alice, conv, media, "").await;
    assert_eq!(msg["video"]["poster"], false);
    assert_error(app.auth_get(&bob, &format!("/media/{media}/thumb")).send().await.unwrap(), 404, "not_found").await;
}

#[tokio::test]
async fn a_video_serves_only_a_video_message() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let video = uploaded(&app, &alice, true).await;
    for kind in ["image", "voice", "file"] {
        let resp = send(&app, &alice, conv, json!({ "client_id": Uuid::new_v4(), "kind": kind, "media_id": video })).await;
        assert_error(resp, 400, "bad_request").await;
    }
    let resp = app.auth_patch(&alice, "/users/me").json(&json!({ "avatar_media_id": video })).send().await.unwrap();
    assert_error(resp, 400, "bad_request").await;

    // Someone else's video, a photo or a voice recording cannot be sent as a video.
    let bobs = uploaded(&app, &bob, false).await;
    let photo: Value = {
        let part = reqwest::multipart::Part::bytes(png(8, 8)).file_name("p.png").mime_str("image/png").unwrap();
        app.auth_post(&alice, "/media").multipart(reqwest::multipart::Form::new().part("file", part)).send().await.unwrap().json().await.unwrap()
    };
    let voice = app.upload_voice(&alice).await;
    for media in [json!(bobs), photo["id"].clone(), voice["id"].clone()] {
        let resp = send(&app, &alice, conv, json!({ "client_id": Uuid::new_v4(), "kind": "video", "media_id": media })).await;
        assert_error(resp, 400, "bad_request").await;
    }
    let resp = send(&app, &alice, conv, json!({ "client_id": Uuid::new_v4(), "kind": "video" })).await;
    assert_error(resp, 400, "bad_request").await;
}

#[tokio::test]
async fn videos_are_listed_with_the_photos_in_media() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = uploaded(&app, &alice, true).await;
    let msg = send_video(&app, &alice, conv, media, "").await;
    let page: Value = app.auth_get(&bob, &format!("/conversations/{conv}/shared?tab=media")).send().await.unwrap().json().await.unwrap();
    assert_eq!(page["messages"][0]["id"], msg["id"]);
    let files: Value = app.auth_get(&bob, &format!("/conversations/{conv}/shared?tab=files")).send().await.unwrap().json().await.unwrap();
    assert_eq!(files["messages"], json!([]));
}

#[tokio::test]
async fn the_voice_retention_never_expires_a_video() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = uploaded(&app, &alice, true).await;
    send_video(&app, &alice, conv, media, "").await;
    sqlx::query("UPDATE media SET created_at = now() - interval '400 days' WHERE id = $1").bind(media).execute(&app.db).await.unwrap();
    assert_eq!(expire_voice_audio(&app.state, 30).await.unwrap(), 0);
    assert_eq!(app.auth_get(&bob, &format!("/media/{media}")).send().await.unwrap().status(), 200);
}

#[tokio::test]
async fn the_ai_reads_a_video_by_its_duration_and_a_caption_never_calls_it() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    let conv = app.create_group(&alice, "G", &[bot]).await;
    let media = uploaded(&app, &alice, true).await;
    send_video(&app, &alice, conv, media, "@ia regarde").await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await;
    assert!(app.ai.calls().is_empty());

    app.send_text(&alice, conv, "@ia qu'est-ce que j'ai envoyé ?").await;
    app.wait_bot_messages(conv, 1).await;
    let prompt = &app.ai.calls()[0].messages[0].content;
    assert!(prompt.contains("Alice: [vidéo 0:02] @ia regarde"), "{prompt}");
}
