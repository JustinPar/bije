mod common;

use common::{assert_error, with_duration_secs, Session, TestApp, VOICE_M4A};
use uuid::Uuid;

const FRAGMENTED: &[u8] = include_bytes!("fixtures/voice-2s-fragmented.m4a");

async fn upload(app: &TestApp, s: &Session, bytes: Vec<u8>, purpose: &str) -> reqwest::Response {
    let part = reqwest::multipart::Part::bytes(bytes).file_name("vocal.m4a").mime_str("audio/mp4").unwrap();
    // `purpose` after `file`: the order of the parts must not matter.
    let form = reqwest::multipart::Form::new().part("file", part).text("purpose", purpose.to_string());
    app.auth_post(s, "/media").multipart(form).send().await.unwrap()
}

#[tokio::test]
async fn voice_upload_is_stored_as_is_and_served_as_audio() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let body = app.upload_voice(&alice).await;
    assert_eq!(body["mime"], "audio/mp4");
    assert_eq!(body["width"], 0);
    assert_eq!(body["height"], 0);
    assert_eq!(body["size"], VOICE_M4A.len() as i64);
    let duration = body["duration_ms"].as_i64().unwrap();
    assert!((1500..=3000).contains(&duration), "{duration}");
    let id = body["id"].as_str().unwrap();

    let resp = app.auth_get(&alice, &format!("/media/{id}")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["content-type"], "audio/mp4");
    assert_eq!(resp.headers()["accept-ranges"], "bytes");
    assert_eq!(resp.headers()["x-content-type-options"], "nosniff");
    assert_eq!(resp.headers()["content-security-policy"], "sandbox");
    assert_eq!(&resp.bytes().await.unwrap()[..], VOICE_M4A, "never re-encoded");

    let (path, thumb, stored): (String, String, Option<i32>) = sqlx::query_as("SELECT path, thumb_path, duration_ms FROM media WHERE id = $1")
        .bind(Uuid::parse_str(id).unwrap()).fetch_one(&app.db).await.unwrap();
    assert!(path.ends_with(".m4a"));
    assert_eq!(thumb, path, "no thumbnail: same key");
    assert_eq!(stored, Some(duration as i32));
}

#[tokio::test]
async fn browser_recordings_in_fragmented_mp4_are_accepted() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let resp = upload(&app, &alice, FRAGMENTED.to_vec(), "voice").await;
    assert_eq!(resp.status(), 201);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert!((1500..=3000).contains(&body["duration_ms"].as_i64().unwrap()));
}

#[tokio::test]
async fn ranges_give_206_and_416() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let id = app.upload_voice(&alice).await["id"].as_str().unwrap().to_string();
    let len = VOICE_M4A.len();

    let resp = app.auth_get(&alice, &format!("/media/{id}")).header("Range", "bytes=0-99").send().await.unwrap();
    assert_eq!(resp.status(), 206);
    assert_eq!(resp.headers()["content-range"], format!("bytes 0-99/{len}").as_str());
    assert_eq!(resp.headers()["content-type"], "audio/mp4");
    assert_eq!(&resp.bytes().await.unwrap()[..], &VOICE_M4A[..100]);

    let resp = app.auth_get(&alice, &format!("/media/{id}")).header("Range", "bytes=-10").send().await.unwrap();
    assert_eq!(resp.status(), 206);
    assert_eq!(&resp.bytes().await.unwrap()[..], &VOICE_M4A[len - 10..]);

    let resp = app.auth_get(&alice, &format!("/media/{id}")).header("Range", format!("bytes={len}-")).send().await.unwrap();
    assert_eq!(resp.status(), 416);
    assert_eq!(resp.headers()["content-range"], format!("bytes */{len}").as_str());

    // Several ranges: the whole file, as RFC 9110 allows.
    let resp = app.auth_get(&alice, &format!("/media/{id}")).header("Range", "bytes=0-1,5-6").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.bytes().await.unwrap().len(), len);
}

#[tokio::test]
async fn photos_also_answer_ranges() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let png = {
        let img = image::DynamicImage::ImageRgb8(image::RgbImage::from_pixel(20, 20, image::Rgb([1, 2, 3])));
        let mut out = Vec::new();
        img.write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).unwrap();
        out
    };
    let part = reqwest::multipart::Part::bytes(png).file_name("p.png").mime_str("image/png").unwrap();
    let body: serde_json::Value = app.auth_post(&alice, "/media").multipart(reqwest::multipart::Form::new().part("file", part))
        .send().await.unwrap().json().await.unwrap();
    assert!(body["duration_ms"].is_null(), "present and null for photos: {body}");
    let id = body["id"].as_str().unwrap();
    let resp = app.auth_get(&alice, &format!("/media/{id}")).header("Range", "bytes=0-1").send().await.unwrap();
    assert_eq!(resp.status(), 206);
    assert_eq!(resp.headers()["content-type"], "image/jpeg");
    assert_eq!(&resp.bytes().await.unwrap()[..], &[0xFF, 0xD8]);
}

#[tokio::test]
async fn invalid_long_and_large_recordings_are_refused() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    assert_error(upload(&app, &alice, b"just text renamed .m4a".to_vec(), "voice").await, 400, "invalid_audio").await;
    assert_error(upload(&app, &alice, with_duration_secs(VOICE_M4A, 306), "voice").await, 400, "audio_too_long").await;
    assert_eq!(upload(&app, &alice, with_duration_secs(VOICE_M4A, 300), "voice").await.status(), 201);
    assert_error(upload(&app, &alice, vec![0u8; 5 * 1024 * 1024 + 1], "voice").await, 413, "media_too_large").await;
    assert_error(upload(&app, &alice, VOICE_M4A.to_vec(), "podcast").await, 400, "bad_request").await;
    // An m4a sent as a photo is still refused by the image decoder.
    assert_error(upload(&app, &alice, VOICE_M4A.to_vec(), "message").await, 400, "media_invalid").await;
}

#[tokio::test]
async fn expired_audio_answers_410() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let id = app.upload_voice(&alice).await["id"].as_str().unwrap().to_string();
    sqlx::query("UPDATE media SET expired_at = now() WHERE id = $1").bind(Uuid::parse_str(&id).unwrap()).execute(&app.db).await.unwrap();
    assert_error(app.auth_get(&alice, &format!("/media/{id}")).send().await.unwrap(), 410, "gone").await;
}

#[tokio::test]
async fn strangers_cannot_listen() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let eve = app.register("Eve").await;
    let id = app.upload_voice(&alice).await["id"].as_str().unwrap().to_string();
    assert_error(app.auth_get(&eve, &format!("/media/{id}")).send().await.unwrap(), 403, "not_member").await;
}
