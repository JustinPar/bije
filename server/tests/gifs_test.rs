//! GIF search (#13, docs/superpowers/specs/2026-10-15-gif-design.md): `/gifs/*` and `POST /media` purpose=gif
//! against a fake Klipy (`common::klipy`).

mod common;

use common::{assert_error, klipy::FakeKlipy, Session, TestApp, ANIMATED_WEBP};
use serde_json::{json, Value};

async fn spawn() -> (TestApp, FakeKlipy, Session) {
    let klipy = FakeKlipy::start().await;
    let app = TestApp::spawn_with(|c| klipy.configure(c)).await;
    let lea = app.register("Léa").await;
    (app, klipy, lea)
}

async fn get_json(app: &TestApp, s: &Session, path: &str) -> Value {
    let resp = app.auth_get(s, path).send().await.unwrap();
    assert_eq!(resp.status(), 200, "{path}");
    resp.json().await.unwrap()
}

#[tokio::test]
async fn without_a_key_every_gif_route_is_unavailable() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    for path in ["/gifs/trending", "/gifs/search?q=chat", "/gifs/preview/chat-1-1"] {
        assert_error(app.auth_get(&lea, path).send().await.unwrap(), 503, "gifs_unavailable").await;
    }
}

#[tokio::test]
async fn trending_is_read_from_klipy_then_from_the_cache() {
    let (app, klipy, lea) = spawn().await;
    let page = get_json(&app, &lea, "/gifs/trending").await;
    let items = page["items"].as_array().unwrap();
    assert_eq!(items.len(), 23, "22 + lourd; ailleurs (files on another host) is left out");
    assert_eq!(items[0], json!({"id": "chat-1-1", "title": "GIF chat-1-1", "width": 90, "height": 60}));
    assert_eq!(page["has_next"], true);
    let calls = klipy.calls("trending");
    assert_eq!(calls.len(), 1);
    let p = &calls[0].params;
    assert_eq!((p["page"].as_str(), p["per_page"].as_str(), p["locale"].as_str(), p["content_filter"].as_str()), ("1", "24", "fr", "medium"));
    assert_eq!(p["format_filter"], "webp");
    assert!(!p.contains_key("customer_id"));

    get_json(&app, &lea, "/gifs/trending?page=1").await;
    assert_eq!(klipy.calls("trending").len(), 1, "cached");
    assert_eq!(get_json(&app, &lea, "/gifs/trending?page=2").await["items"][0]["id"], "chat-2-1");
    assert_eq!(klipy.calls("trending").len(), 2, "per page");
    assert_eq!(get_json(&app, &lea, "/gifs/trending?page=20").await["has_next"], false, "page 20 is the last");
}

#[tokio::test]
async fn search_checks_its_text_and_page_and_folds_the_cache() {
    let (app, klipy, lea) = spawn().await;
    let page = get_json(&app, &lea, "/gifs/search?q=%20Chat%20qui%20danse%20").await;
    assert_eq!(page["items"][0]["id"], "trouve-1-1");
    assert_eq!(klipy.calls("search")[0].params["q"], "chat qui danse", "trimmed and folded");
    assert_eq!(klipy.calls("search")[0].params["format_filter"], "webp");
    get_json(&app, &lea, "/gifs/search?q=chat%20QUI%20danse").await;
    assert_eq!(klipy.calls("search").len(), 1, "same text in another case: cached");
    assert_eq!(get_json(&app, &lea, "/gifs/search?q=rien").await, json!({"items": [], "has_next": false}));
    get_json(&app, &lea, &format!("/gifs/search?q={}", "é".repeat(100))).await;

    let long = format!("/gifs/search?q={}", "é".repeat(101));
    for bad in ["/gifs/search", "/gifs/search?q=%20%20", long.as_str(), "/gifs/search?q=chat&page=0", "/gifs/search?q=chat&page=21", "/gifs/search?q=chat&page=deux", "/gifs/trending?page=21"] {
        assert_error(app.auth_get(&lea, bad).send().await.unwrap(), 400, "bad_request").await;
    }
}

#[tokio::test]
async fn a_klipy_error_is_503_and_the_cache_keeps_serving() {
    let (app, klipy, lea) = spawn().await;
    get_json(&app, &lea, "/gifs/trending").await;
    klipy.set_status(429);
    assert_eq!(get_json(&app, &lea, "/gifs/trending").await["items"][0]["id"], "chat-1-1", "the cached page");
    assert_error(app.auth_get(&lea, "/gifs/trending?page=2").send().await.unwrap(), 503, "gifs_unavailable").await;
    assert_error(app.auth_get(&lea, "/gifs/search?q=chat").send().await.unwrap(), 503, "gifs_unavailable").await;
    klipy.set_status(500);
    assert_error(app.auth_get(&lea, "/gifs/trending?page=3").send().await.unwrap(), 503, "gifs_unavailable").await;
    klipy.set_status(200);
    get_json(&app, &lea, "/gifs/trending?page=2").await;
}

#[tokio::test]
async fn previews_are_served_for_ids_seen_in_a_cached_page() {
    let (app, klipy, lea) = spawn().await;
    assert_error(app.auth_get(&lea, "/gifs/preview/chat-1-1").send().await.unwrap(), 404, "not_found").await;
    get_json(&app, &lea, "/gifs/trending").await;
    let resp = app.auth_get(&lea, "/gifs/preview/chat-1-1").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["content-type"], "image/webp");
    assert_eq!(resp.headers()["cache-control"], "private, max-age=3600");
    assert_eq!(resp.headers()["content-security-policy"], "sandbox");
    assert_eq!(resp.bytes().await.unwrap().to_vec(), ANIMATED_WEBP);
    assert_eq!(klipy.file_names(), ["chat-1-1-xs.webp"], "the smallest WebP");
    app.auth_get(&lea, "/gifs/preview/chat-1-1").send().await.unwrap();
    assert_eq!(klipy.file_names().len(), 1, "bytes cached");
    for unknown in ["ailleurs", "inconnu", "..%2Fetc", "a%20b"] {
        assert_error(app.auth_get(&lea, &format!("/gifs/preview/{unknown}")).send().await.unwrap(), 404, "not_found").await;
    }
    assert_eq!(app.get("/gifs/preview/chat-1-1").send().await.unwrap().status(), 401, "authenticated");
}

#[tokio::test]
async fn a_user_gets_60_searches_a_minute() {
    let (app, _klipy, lea) = spawn().await;
    let tom = app.register("Tom").await;
    for _ in 0..60 {
        get_json(&app, &lea, "/gifs/trending").await;
    }
    assert_error(app.auth_get(&lea, "/gifs/search?q=chat").send().await.unwrap(), 429, "rate_limited").await;
    get_json(&app, &tom, "/gifs/trending").await;
    let preview = app.auth_get(&lea, "/gifs/preview/chat-1-1").send().await.unwrap();
    assert_eq!(preview.status(), 200, "previews do not count");
}

async fn send_gif(app: &TestApp, s: &Session, gif_id: Option<&str>) -> reqwest::Response {
    let mut form = reqwest::multipart::Form::new().text("purpose", "gif");
    if let Some(id) = gif_id {
        form = form.text("gif_id", id.to_string());
    }
    app.auth_post(s, "/media").multipart(form).send().await.unwrap()
}

async fn media_count(app: &TestApp) -> i64 {
    sqlx::query_scalar("SELECT count(*) FROM media").fetch_one(&app.db).await.unwrap()
}

#[tokio::test]
async fn without_a_key_a_gif_cannot_be_sent() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    assert_error(send_gif(&app, &lea, Some("chat-1-1")).await, 503, "gifs_unavailable").await;
}

#[tokio::test]
async fn a_gif_from_a_search_is_copied_and_shared() {
    let (app, klipy, lea) = spawn().await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    get_json(&app, &lea, "/gifs/search?q=Chat").await;
    let resp = send_gif(&app, &lea, Some("trouve-1-2")).await;
    assert_eq!(resp.status(), 201);
    let body: Value = resp.json().await.unwrap();
    assert_eq!(body["mime"], "image/webp");
    assert_eq!((body["width"].as_u64(), body["height"].as_u64()), (Some(32), Some(24)), "the file's own size");
    assert!(body["duration_ms"].is_null() && body["file_name"].is_null());
    assert_eq!(klipy.file_names(), ["trouve-1-2-md.webp"]);
    assert!(klipy.calls("items").is_empty(), "known from the search");
    let id = body["id"].as_str().unwrap();
    let full = app.auth_get(&lea, &format!("/media/{id}")).send().await.unwrap().bytes().await.unwrap();
    assert_eq!(full.to_vec(), ANIMATED_WEBP, "a copy on our server");

    let k = &klipy;
    app.eventually("share sent to Klipy", || async move { !k.calls("share").is_empty() }).await;
    let share = &klipy.calls("share")[0];
    assert_eq!(share.params["slug"], "trouve-1-2");
    assert_eq!(share.body, Some(json!({"q": "chat"})), "the search text, no customer_id");

    // Then an ordinary image message.
    let sent = app.auth_post(&lea, &format!("/conversations/{conv}/messages"))
        .json(&json!({"client_id": "gif-1", "kind": "image", "media_id": id})).send().await.unwrap();
    assert_eq!(sent.status(), 201);
    let sent: Value = sent.json().await.unwrap();
    assert_eq!(sent["image"], json!({"mime": "image/webp", "width": 32, "height": 24, "animated": true}));
}

#[tokio::test]
async fn an_id_out_of_the_cache_is_read_again_from_klipy() {
    let (app, klipy, lea) = spawn().await;
    assert_eq!(send_gif(&app, &lea, Some("direct-7")).await.status(), 201);
    let items = &klipy.calls("items")[0].params;
    assert_eq!(items["slugs"], "direct-7");
    assert_eq!((items["format_filter"].as_str(), items["locale"].as_str(), items["content_filter"].as_str()), ("webp", "fr", "medium"));
    let k = &klipy;
    app.eventually("share sent to Klipy", || async move { !k.calls("share").is_empty() }).await;
    assert_eq!(klipy.calls("share")[0].body, Some(json!({})), "no search text known");

    assert_error(send_gif(&app, &lea, Some("inconnu")).await, 404, "not_found").await;
    assert_error(send_gif(&app, &lea, Some("ailleurs")).await, 404, "not_found").await;
    assert_error(send_gif(&app, &lea, Some("../x")).await, 400, "bad_request").await;
    assert_error(send_gif(&app, &lea, None).await, 400, "bad_request").await;

    // `md` announced over 8 MB: `sm` is downloaded.
    get_json(&app, &lea, "/gifs/trending").await;
    assert_eq!(send_gif(&app, &lea, Some("lourd")).await.status(), 201);
    assert!(klipy.file_names().contains(&"lourd-sm.webp".to_string()));
    assert!(!klipy.file_names().contains(&"lourd-md.webp".to_string()));

    // Klipy over quota, id not cached: 503, nothing stored.
    klipy.set_status(429);
    assert_error(send_gif(&app, &lea, Some("direct-8")).await, 503, "gifs_unavailable").await;
    assert_eq!(media_count(&app).await, 2, "direct-7 and lourd only");
}

#[tokio::test]
async fn a_klipy_file_that_redirects_to_another_host_is_refused() {
    let (app, klipy, lea) = spawn().await;
    // Not followed: 503 `gifs_unavailable` (a file Klipy cannot give), nothing stored, the target never asked.
    assert_error(send_gif(&app, &lea, Some("saute-1")).await, 503, "gifs_unavailable").await;
    assert_eq!(media_count(&app).await, 0);
    get_json(&app, &lea, "/gifs/search?q=saute").await;
    assert_error(app.auth_get(&lea, "/gifs/preview/saute-1").send().await.unwrap(), 503, "gifs_unavailable").await;
    assert!(!klipy.file_names().contains(&"apres-redirection.webp".to_string()), "the redirect was not followed");
}

#[tokio::test]
async fn a_preview_that_is_not_a_webp_is_refused_and_not_cached() {
    let (app, klipy, lea) = spawn().await;
    get_json(&app, &lea, "/gifs/search?q=html").await;
    assert_error(app.auth_get(&lea, "/gifs/preview/html-1").send().await.unwrap(), 503, "gifs_unavailable").await;
    assert_error(app.auth_get(&lea, "/gifs/preview/html-1").send().await.unwrap(), 503, "gifs_unavailable").await;
    assert_eq!(klipy.file_names().len(), 2, "never cached: downloaded again");
}

#[tokio::test]
async fn a_user_gets_20_gif_uploads_a_minute() {
    let (app, _klipy, lea) = spawn().await;
    let tom = app.register("Tom").await;
    for _ in 0..20 {
        assert_eq!(send_gif(&app, &lea, Some("direct-1")).await.status(), 201);
    }
    assert_error(send_gif(&app, &lea, Some("direct-1")).await, 429, "rate_limited").await;
    assert_eq!(send_gif(&app, &tom, Some("direct-1")).await.status(), 201, "per user");
    get_json(&app, &lea, "/gifs/trending").await;
}
