mod common;

use std::io::Cursor;

use common::TestApp;
use image::{DynamicImage, ImageFormat, RgbImage};

fn png() -> Vec<u8> {
    let img = DynamicImage::ImageRgb8(RgbImage::from_pixel(32, 32, image::Rgb([10, 120, 200])));
    let mut out = Vec::new();
    img.write_to(&mut Cursor::new(&mut out), ImageFormat::Png).unwrap();
    out
}

#[tokio::test]
async fn json_responses_are_no_store_and_media_stays_immutable() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;

    let resp = app.auth_get(&alice, "/users").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["cache-control"], "no-store");

    let resp = app.get("/health").send().await.unwrap();
    assert_eq!(resp.headers()["cache-control"], "no-store");

    // Errors rewritten to JSON by the json_errors middleware too.
    let resp = app.get("/nope").send().await.unwrap();
    assert_eq!(resp.status(), 404);
    assert_eq!(resp.headers()["cache-control"], "no-store");

    let part = reqwest::multipart::Part::bytes(png()).file_name("a.png").mime_str("image/png").unwrap();
    let resp = app.auth_post(&alice, "/media").multipart(reqwest::multipart::Form::new().part("file", part)).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    assert_eq!(resp.headers()["cache-control"], "no-store");
    let id = resp.json::<serde_json::Value>().await.unwrap()["id"].as_str().unwrap().to_string();

    let resp = app.auth_get(&alice, &format!("/media/{id}")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["cache-control"], "private, max-age=31536000, immutable");
}
