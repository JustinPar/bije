mod common;
mod contract;

use std::{
    io::Cursor,
    sync::{
        atomic::{AtomicBool, AtomicUsize, Ordering},
        Arc,
    },
    time::Duration,
};

use axum::{
    http::{header, StatusCode},
    response::IntoResponse,
    routing::get,
    Router,
};
use bijsender::{
    dto::MessageDto,
    link_preview::{Limits, Previewer},
    state::AppState,
};
use common::{assert_error, Session, TestApp};
use image::{DynamicImage, ImageFormat, RgbImage};
use serde_json::{json, Value};

fn png(width: u32, height: u32) -> Vec<u8> {
    let img = DynamicImage::ImageRgb8(RgbImage::from_pixel(width, height, image::Rgb([20, 120, 200])));
    let mut out = Vec::new();
    img.write_to(&mut Cursor::new(&mut out), ImageFormat::Png).unwrap();
    out
}

/// A fake web site on 127.0.0.1 counting its requests; `set_failing(true)` makes it answer 500.
struct FakeSite {
    base: String,
    hits: Arc<AtomicUsize>,
    failing: Arc<AtomicBool>,
}

impl FakeSite {
    async fn start() -> FakeSite {
        let hits = Arc::new(AtomicUsize::new(0));
        let counter = hits.clone();
        let failing = Arc::new(AtomicBool::new(false));
        let fail = failing.clone();
        let article = r#"<html><head><title>ignored</title>
            <meta property="og:title" content="Titre de la page">
            <meta property="og:description" content="Début de la description.">
            <meta property="og:site_name" content="Exemple">
            <meta property="og:image" content="/cover.png"></head><body></body></html>"#;
        let app = Router::new()
            .route("/article", get(move || async move { ([(header::CONTENT_TYPE, "text/html; charset=utf-8")], article) }))
            .route("/notitle", get(|| async { ([(header::CONTENT_TYPE, "text/html")], "<p>rien</p>") }))
            .route("/video", get(|| async {
                ([(header::CONTENT_TYPE, "text/html")], r#"<head><title>Vidéos</title>
                    <link rel="alternate" type="application/json+oembed" href="/oembed?url=video"></head>"#)
            }))
            .route("/oembed", get(|| async {
                ([(header::CONTENT_TYPE, "application/json")],
                 r#"{"type":"video","title":"Ma vidéo","author_name":"Ana","provider_name":"Vidéos","thumbnail_url":"/cover.png"}"#)
            }))
            .route("/challenge", get(|| async { ([(header::CONTENT_TYPE, "text/html")], "<title>Just a moment...</title>") }))
            .route("/slow", get(move || async move {
                tokio::time::sleep(Duration::from_millis(800)).await;
                ([(header::CONTENT_TYPE, "text/html")], "<title>Lente</title>")
            }))
            .route("/cover.png", get(|| async { ([(header::CONTENT_TYPE, "image/png")], png(120, 63)) }))
            .layer(axum::middleware::from_fn(move |req, next: axum::middleware::Next| {
                counter.fetch_add(1, Ordering::SeqCst);
                let fail = fail.load(Ordering::SeqCst);
                async move { if fail { StatusCode::INTERNAL_SERVER_ERROR.into_response() } else { next.run(req).await } }
            }));
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
        FakeSite { base: format!("http://{addr}"), hits, failing }
    }

    fn set_failing(&self, failing: bool) {
        self.failing.store(failing, Ordering::SeqCst);
    }

    fn url(&self, path: &str) -> String {
        format!("{}{}", self.base, path)
    }

    fn hits(&self) -> usize {
        self.hits.load(Ordering::SeqCst)
    }
}

async fn spawn(allow_private: bool, enabled: bool) -> TestApp {
    TestApp::spawn_with(|c| {
        c.link_previews_allow_private = allow_private;
        c.link_previews_enabled = enabled;
    })
    .await
}

/// Polls up to 3 s for a `message.updated` of `id` after `since` matching `pred`; returns its message.
async fn wait_updated(app: &TestApp, s: &Session, since: i64, id: &Value, pred: impl Fn(&Value) -> bool) -> Value {
    for _ in 0..60 {
        let found = app.events_since(s, since).await.into_iter().rev().find(|e| {
            e["type"] == "message.updated" && e["payload"]["message"]["id"] == *id && pred(&e["payload"]["message"])
        });
        if let Some(e) = found {
            return e["payload"]["message"].clone();
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("no matching message.updated for {id} within 3 s");
}

/// Polls up to 3 s until `done` holds (background fetches run late on a loaded CI machine).
async fn wait_until(what: &str, mut done: impl AsyncFnMut() -> bool) {
    for _ in 0..60 {
        if done().await {
            return;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    panic!("{what} within 3 s");
}

/// The status stored for `url`, once its fetch has ended.
async fn preview_status(app: &TestApp, url: &str) -> Option<String> {
    sqlx::query_scalar("SELECT status FROM link_previews WHERE url = $1")
        .bind(url).fetch_optional(&app.db).await.unwrap()
}

/// No preview is attached to `id` within `ms`, and no `message.updated` for it after `since`.
async fn assert_no_preview(app: &TestApp, s: &Session, since: i64, id: &Value, ms: u64) {
    tokio::time::sleep(Duration::from_millis(ms)).await;
    let updated = app.events_since(s, since).await.into_iter()
        .any(|e| e["type"] == "message.updated" && e["payload"]["message"]["id"] == *id);
    assert!(!updated, "unexpected message.updated for {id}");
    let attached: Option<uuid::Uuid> = sqlx::query_scalar("SELECT link_preview_id FROM messages WHERE id = $1::uuid")
        .bind(id.as_str().unwrap()).fetch_one(&app.db).await.unwrap();
    assert_eq!(attached, None);
}

#[tokio::test]
async fn a_link_gets_a_card_everywhere_and_the_image_follows_membership() {
    let app = spawn(true, true).await;
    let site = FakeSite::start().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let carol = app.register("Carol").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let c0 = app.cursor(&bob).await;

    let sent = app.send_text(&alice, conv, &format!("regarde {} !", site.url("/article"))).await;
    assert!(sent["link_preview"].is_null(), "the card arrives later: {sent}");
    let m = wait_updated(&app, &bob, c0, &sent["id"], |m| !m["link_preview"].is_null()).await;
    let lp = &m["link_preview"];
    assert_eq!(lp["url"], site.url("/article"));
    assert_eq!(lp["title"], "Titre de la page");
    assert_eq!(lp["description"], "Début de la description.");
    assert_eq!(lp["site_name"], "Exemple");
    assert_eq!(lp["image_width"], 120);
    assert_eq!(lp["image_height"], 63);
    let image = lp["image_media_id"].as_str().unwrap();
    assert!(m["edited_at"].is_null());
    // The card has the exact shape of the contract's example.
    contract::assert_matches_fixture("message", &m);
    assert!(contract::fixture("message")["link_preview"].is_object());

    // Image: members only.
    let resp = app.auth_get(&bob, &format!("/media/{image}/thumb")).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let resp = app.auth_get(&carol, &format!("/media/{image}/thumb")).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;

    // Snapshot and history carry the card too.
    let snap = app.sync_from(&bob, 0).await;
    let in_snapshot = snap["snapshot"]["messages"].as_array().unwrap().iter().find(|x| x["id"] == sent["id"]).unwrap().clone();
    assert_eq!(in_snapshot["link_preview"], *lp);
    let history: Value = app.auth_get(&bob, &format!("/conversations/{conv}/messages?before=100")).send().await.unwrap().json().await.unwrap();
    assert_eq!(history["messages"][0]["link_preview"], *lp);

    // Same URL again: served from the cache, the site is not asked again.
    let hits = site.hits();
    let again = app.send_text(&bob, conv, &site.url("/article")).await;
    let m2 = wait_updated(&app, &alice, c0, &again["id"], |m| !m["link_preview"].is_null()).await;
    assert_eq!(m2["link_preview"], *lp);
    assert_eq!(site.hits(), hits);

    // Edit keeping the URL: the card stays (the edit answer carries it).
    let resp = app.auth_patch(&alice, &format!("/messages/{}", sent["id"].as_str().unwrap()))
        .json(&json!({ "body": format!("{} encore", site.url("/article")) })).send().await.unwrap();
    let edited: Value = resp.json().await.unwrap();
    assert_eq!(edited["link_preview"], *lp);

    // Edit removing the URL: the card goes.
    let c1 = app.cursor(&bob).await;
    let resp = app.auth_patch(&alice, &format!("/messages/{}", sent["id"].as_str().unwrap()))
        .json(&json!({ "body": "plus de lien" })).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    wait_updated(&app, &bob, c1, &sent["id"], |m| m["link_preview"].is_null() && m["body"] == "plus de lien").await;

    // Delete: no card on a deleted message.
    let resp = app.auth_delete(&bob, &format!("/messages/{}", again["id"].as_str().unwrap())).send().await.unwrap();
    let deleted: Value = resp.json().await.unwrap();
    assert!(deleted["link_preview"].is_null());
    // No message shows the card any more: its image is no longer readable.
    let resp = app.auth_get(&bob, &format!("/media/{image}/thumb")).send().await.unwrap();
    assert_error(resp, 403, "not_member").await;
}

/// Makes the cached preview of `url` stale, as if fetched 8 days ago.
async fn expire(app: &TestApp, url: &str) {
    sqlx::query("UPDATE link_previews SET fetched_at = now() - interval '8 days' WHERE url = $1")
        .bind(url).execute(&app.db).await.unwrap();
}

async fn attached_preview(app: &TestApp, id: &Value) -> Option<uuid::Uuid> {
    sqlx::query_scalar("SELECT link_preview_id FROM messages WHERE id = $1::uuid")
        .bind(id.as_str().unwrap()).fetch_one(&app.db).await.unwrap()
}

#[tokio::test]
async fn a_failed_refresh_keeps_the_card() {
    let app = spawn(true, true).await;
    let site = FakeSite::start().await;
    let alice = app.register("Alice").await;
    let conv = app.create_direct(&alice, app.register("Bob").await.user_id).await;
    let c0 = app.cursor(&alice).await;
    let first = app.send_text(&alice, conv, &site.url("/article")).await;
    let card = wait_updated(&app, &alice, c0, &first["id"], |m| !m["link_preview"].is_null()).await["link_preview"].clone();

    expire(&app, &site.url("/article")).await;
    site.set_failing(true);
    let hits = site.hits();
    let c1 = app.cursor(&alice).await;
    let second = app.send_text(&alice, conv, &site.url("/article")).await;
    // The site was asked again and failed: the new message gets the card kept from before.
    let m = wait_updated(&app, &alice, c1, &second["id"], |m| !m["link_preview"].is_null()).await;
    assert_eq!(m["link_preview"], card);
    assert_eq!(site.hits(), hits + 1);
    // The old message still shows its card.
    let history: Value = app.auth_get(&alice, &format!("/conversations/{conv}/messages?before=100")).send().await.unwrap().json().await.unwrap();
    let old = history["messages"].as_array().unwrap().iter().find(|x| x["id"] == first["id"]).unwrap().clone();
    assert_eq!(old["link_preview"], card);
    // Retried only after the failed TTL: a third message does not ask the site.
    let c2 = app.cursor(&alice).await;
    let third = app.send_text(&alice, conv, &site.url("/article")).await;
    wait_updated(&app, &alice, c2, &third["id"], |m| !m["link_preview"].is_null()).await;
    assert_eq!(site.hits(), hits + 1);
}

#[tokio::test]
async fn a_refresh_deletes_the_replaced_image() {
    let app = spawn(true, true).await;
    let site = FakeSite::start().await;
    let alice = app.register("Alice").await;
    let conv = app.create_direct(&alice, app.register("Bob").await.user_id).await;
    let c0 = app.cursor(&alice).await;
    let first = app.send_text(&alice, conv, &site.url("/article")).await;
    let m = wait_updated(&app, &alice, c0, &first["id"], |m| !m["link_preview"].is_null()).await;
    let old_image = uuid::Uuid::parse_str(m["link_preview"]["image_media_id"].as_str().unwrap()).unwrap();
    let (old_full, old_thumb): (String, String) = sqlx::query_as("SELECT path, thumb_path FROM media WHERE id = $1")
        .bind(old_image).fetch_one(&app.db).await.unwrap();
    assert!(app.media_dir.path().join(&old_full).exists());

    expire(&app, &site.url("/article")).await;
    let c1 = app.cursor(&alice).await;
    let second = app.send_text(&alice, conv, &site.url("/article")).await;
    let m = wait_updated(&app, &alice, c1, &second["id"], |m| !m["link_preview"].is_null()).await;
    let new_image = m["link_preview"]["image_media_id"].as_str().unwrap();
    assert_ne!(new_image, old_image.to_string());
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM media WHERE id = $1").bind(old_image).fetch_one(&app.db).await.unwrap();
    assert_eq!(left, 0, "the replaced image row is deleted");
    assert!(!app.media_dir.path().join(&old_full).exists());
    assert!(!app.media_dir.path().join(&old_thumb).exists());
    let images: i64 = sqlx::query_scalar("SELECT count(*) FROM media").fetch_one(&app.db).await.unwrap();
    assert_eq!(images, 1);
}

/// The app's state with previews on and a previewer with `limits` (the app itself runs with previews off,
/// so only explicit `maybe_spawn` calls on this state fetch).
fn limited(app: &TestApp, limits: Limits) -> AppState {
    let mut config = (*app.state.config).clone();
    config.link_previews_enabled = true;
    let mut state = app.state.clone();
    state.link_previews = Arc::new(Previewer::with_limits(&config, limits));
    state.config = Arc::new(config);
    state
}

/// Sends `body` (previews off on the app) and spawns its preview task on `state`.
async fn send_and_preview(app: &TestApp, state: &AppState, s: &Session, conv: uuid::Uuid, body: &str) -> Value {
    let sent = app.send_text(s, conv, body).await;
    let dto: MessageDto = serde_json::from_value(sent.clone()).unwrap();
    bijsender::link_preview::maybe_spawn(state, &dto);
    sent
}

#[tokio::test]
async fn an_author_gets_a_limited_number_of_new_fetches_per_minute() {
    let app = spawn(true, false).await;
    let site = FakeSite::start().await;
    let state = limited(&app, Limits { per_author_per_minute: 2, ..Limits::default() });
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let c0 = app.cursor(&alice).await;
    for n in 1..=2 {
        let sent = send_and_preview(&app, &state, &alice, conv, &site.url(&format!("/article?n={n}"))).await;
        wait_updated(&app, &alice, c0, &sent["id"], |m| !m["link_preview"].is_null()).await;
    }
    // Third new URL in the minute: no fetch, no card.
    let hits = site.hits();
    let c1 = app.cursor(&alice).await;
    let third = send_and_preview(&app, &state, &alice, conv, &site.url("/article?n=3")).await;
    assert_no_preview(&app, &alice, c1, &third["id"], 400).await;
    assert_eq!(site.hits(), hits);
    // A cached URL still gets its card, and another author has their own quota.
    let cached = send_and_preview(&app, &state, &alice, conv, &site.url("/article?n=1")).await;
    wait_updated(&app, &alice, c1, &cached["id"], |m| !m["link_preview"].is_null()).await;
    let from_bob = send_and_preview(&app, &state, &bob, conv, &site.url("/article?n=4")).await;
    wait_updated(&app, &alice, c1, &from_bob["id"], |m| !m["link_preview"].is_null()).await;
}

#[tokio::test]
async fn fetches_past_the_pending_cap_are_skipped() {
    let app = spawn(true, false).await;
    let site = FakeSite::start().await;
    let state = limited(&app, Limits { max_pending: 1, ..Limits::default() });
    let alice = app.register("Alice").await;
    let conv = app.create_direct(&alice, app.register("Bob").await.user_id).await;
    let c0 = app.cursor(&alice).await;
    let slow = send_and_preview(&app, &state, &alice, conv, &site.url("/slow")).await;
    wait_until("the slow page was never requested", async || site.hits() == 1).await;
    // The slow fetch holds the only slot: this one is dropped, not queued.
    let skipped = send_and_preview(&app, &state, &alice, conv, &site.url("/article")).await;
    wait_updated(&app, &alice, c0, &slow["id"], |m| !m["link_preview"].is_null()).await;
    assert_eq!(attached_preview(&app, &skipped["id"]).await, None);
    let pages: i64 = sqlx::query_scalar("SELECT count(*) FROM link_previews WHERE url = $1")
        .bind(site.url("/article")).fetch_one(&app.db).await.unwrap();
    assert_eq!(pages, 0, "the skipped page was never fetched");
    // The slot is free again.
    let c1 = app.cursor(&alice).await;
    let later = send_and_preview(&app, &state, &alice, conv, &site.url("/article")).await;
    wait_updated(&app, &alice, c1, &later["id"], |m| !m["link_preview"].is_null()).await;
}

#[tokio::test]
async fn a_page_without_title_gives_no_card() {
    let app = spawn(true, true).await;
    let site = FakeSite::start().await;
    let alice = app.register("Alice").await;
    let conv = app.create_direct(&alice, app.register("Bob").await.user_id).await;
    let c0 = app.cursor(&alice).await;
    let sent = app.send_text(&alice, conv, &site.url("/notitle")).await;
    assert_no_preview(&app, &alice, c0, &sent["id"], 500).await;
    assert_eq!(site.hits(), 1);
    let status: String = sqlx::query_scalar("SELECT status FROM link_previews WHERE url = $1")
        .bind(site.url("/notitle")).fetch_one(&app.db).await.unwrap();
    assert_eq!(status, "empty");
}

#[tokio::test]
async fn a_page_without_opengraph_title_gets_its_card_from_oembed() {
    let app = spawn(true, true).await;
    let site = FakeSite::start().await;
    let alice = app.register("Alice").await;
    let conv = app.create_direct(&alice, app.register("Bob").await.user_id).await;
    let c0 = app.cursor(&alice).await;
    let sent = app.send_text(&alice, conv, &site.url("/video")).await;
    let m = wait_updated(&app, &alice, c0, &sent["id"], |m| !m["link_preview"].is_null()).await;
    let lp = &m["link_preview"];
    assert_eq!(lp["url"], site.url("/video"));
    assert_eq!(lp["title"], "Ma vidéo");
    assert_eq!(lp["description"], "Ana");
    assert_eq!(lp["site_name"], "Vidéos");
    assert_eq!(lp["image_width"], 120);
    // The page, its oEmbed, the thumbnail.
    assert_eq!(site.hits(), 3);
}

#[tokio::test]
async fn an_anti_bot_wall_gives_no_card_and_no_retry_soon() {
    let app = spawn(true, true).await;
    let site = FakeSite::start().await;
    let alice = app.register("Alice").await;
    let conv = app.create_direct(&alice, app.register("Bob").await.user_id).await;
    let c0 = app.cursor(&alice).await;
    let sent = app.send_text(&alice, conv, &site.url("/challenge")).await;
    wait_until("the wall was never recorded", async || preview_status(&app, &site.url("/challenge")).await.is_some()).await;
    assert_no_preview(&app, &alice, c0, &sent["id"], 100).await;
    // Asked as BijeBot, then once as the fallback bot.
    assert_eq!(site.hits(), 2);
    assert_eq!(preview_status(&app, &site.url("/challenge")).await.as_deref(), Some("empty"));
}

#[tokio::test]
async fn private_addresses_are_never_fetched() {
    let app = spawn(false, true).await;
    let site = FakeSite::start().await;
    let alice = app.register("Alice").await;
    let conv = app.create_direct(&alice, app.register("Bob").await.user_id).await;
    let c0 = app.cursor(&alice).await;
    let sent = app.send_text(&alice, conv, &site.url("/article")).await;
    assert_no_preview(&app, &alice, c0, &sent["id"], 500).await;
    assert_eq!(site.hits(), 0);
}

#[tokio::test]
async fn disabled_means_no_request() {
    let app = spawn(true, false).await;
    let site = FakeSite::start().await;
    let alice = app.register("Alice").await;
    let conv = app.create_direct(&alice, app.register("Bob").await.user_id).await;
    let c0 = app.cursor(&alice).await;
    let sent = app.send_text(&alice, conv, &site.url("/article")).await;
    assert_no_preview(&app, &alice, c0, &sent["id"], 500).await;
    assert_eq!(site.hits(), 0);
}

#[tokio::test]
async fn system_messages_are_never_previewed() {
    let app = spawn(true, true).await;
    let site = FakeSite::start().await;
    let alice = app.register("Alice").await;
    let conv = app.create_direct(&alice, app.register("Bob").await.user_id).await;
    let mut tx = bijsender::events::begin(&app.db).await.unwrap();
    let line = bijsender::messages::insert_system_message(&mut tx, conv, alice.user_id, &site.url("/article")).await.unwrap();
    tx.commit().await.unwrap();
    bijsender::link_preview::maybe_spawn(&app.state, &line);
    tokio::time::sleep(Duration::from_millis(500)).await;
    assert_eq!(site.hits(), 0);
}
