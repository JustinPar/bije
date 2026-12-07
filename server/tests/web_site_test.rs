//! The server serves the web app (spec 2026-10-06-web-client-design.md, section 4.3).

mod common;

use common::TestApp;
use tempfile::TempDir;

fn site() -> TempDir {
    let dir = TempDir::new().unwrap();
    std::fs::write(dir.path().join("index.html"), "<!doctype html><title>Bije</title>").unwrap();
    std::fs::create_dir(dir.path().join("assets")).unwrap();
    std::fs::write(dir.path().join("assets/app-abc123.js"), "console.log('bije')").unwrap();
    dir
}

async fn spawn_with_site(dir: &TempDir) -> TestApp {
    let path = dir.path().to_path_buf();
    TestApp::spawn_with(move |c| c.web_dir = Some(path)).await
}

const BROWSER: &str = "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8";

#[tokio::test]
async fn a_browser_navigation_gets_the_app() {
    let dir = site();
    let app = spawn_with_site(&dir).await;
    for path in ["/", "/invite/9f86d081884c7d65", "/c/7c3a1d0e-0000-4000-8000-000000000000"] {
        let resp = app.get(path).header("Accept", BROWSER).send().await.unwrap();
        assert_eq!(resp.status(), 200, "{path}");
        assert_eq!(resp.headers()["cache-control"], "no-cache");
        assert!(resp.headers()["content-security-policy"].to_str().unwrap().contains("default-src 'self'"));
        assert!(resp.text().await.unwrap().contains("<title>Bije</title>"));
    }
}

/// #312: the page and its files carry every header of `web::SECURITY_HEADERS`, the API and its 404 `nosniff`.
#[tokio::test]
async fn the_site_sends_its_security_headers() {
    let dir = site();
    let app = spawn_with_site(&dir).await;
    for (path, accept) in [("/", BROWSER), ("/c/7c3a1d0e-0000-4000-8000-000000000000", BROWSER), ("/assets/app-abc123.js", "*/*")] {
        let resp = app.get(path).header("Accept", accept).send().await.unwrap();
        assert_eq!(resp.status(), 200, "{path}");
        for (name, value) in bijsender::web::SECURITY_HEADERS {
            assert_eq!(resp.headers()[name.as_str()], *value, "{path} {name}");
        }
    }
    let resp = app.get("/").header("Accept", BROWSER).send().await.unwrap();
    let h = resp.headers();
    let csp = h["content-security-policy"].to_str().unwrap();
    assert!(csp.contains("object-src 'none'") && csp.contains("default-src 'self'"), "{csp}");
    // The voice recording is listened to before sending from a `blob:` URL (Composer.svelte).
    assert!(csp.contains("media-src 'self' blob:"), "{csp}");
    assert_eq!(h["referrer-policy"], "no-referrer");
    assert_eq!(h["x-content-type-options"], "nosniff");
    assert_eq!(h["permissions-policy"], "microphone=(self), camera=(), geolocation=()");
    assert!(h["strict-transport-security"].to_str().unwrap().starts_with("max-age="));
    for path in ["/health", "/nowhere"] {
        let resp = app.get(path).send().await.unwrap();
        assert_eq!(resp.headers()["x-content-type-options"], "nosniff", "{path}");
    }
}

#[tokio::test]
async fn hashed_assets_are_cached_for_good_and_a_missing_one_is_404() {
    let dir = site();
    let app = spawn_with_site(&dir).await;
    let resp = app.get("/assets/app-abc123.js").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert_eq!(resp.headers()["cache-control"], "public, max-age=31536000, immutable");
    assert!(resp.headers()["content-type"].to_str().unwrap().contains("javascript"));
    let resp = app.get("/assets/app-old999.js").header("Accept", BROWSER).send().await.unwrap();
    assert_eq!(resp.status(), 404, "never index.html in place of a script");
}

#[tokio::test]
async fn the_api_keeps_priority_and_its_json_404() {
    let dir = site();
    let app = spawn_with_site(&dir).await;
    let resp = app.get("/health").header("Accept", BROWSER).send().await.unwrap();
    assert!(resp.headers()["content-type"].to_str().unwrap().starts_with("application/json"));
    let resp = app.get("/auth/login").header("Accept", BROWSER).send().await.unwrap();
    assert_eq!(resp.status(), 405, "an API path without GET stays the API's");
    let resp = app.get("/nowhere").send().await.unwrap();
    assert_eq!(resp.status(), 404);
    assert!(resp.headers()["content-type"].to_str().unwrap().starts_with("application/json"), "apps still get JSON");
}

#[tokio::test]
async fn without_a_site_the_server_answers_as_before() {
    let app = TestApp::spawn().await;
    let resp = app.get("/").header("Accept", BROWSER).send().await.unwrap();
    assert_eq!(resp.status(), 404);
    assert!(resp.headers()["content-type"].to_str().unwrap().starts_with("application/json"));
}

#[tokio::test]
async fn a_reload_revalidates_instead_of_failing() {
    let dir = site();
    let app = spawn_with_site(&dir).await;
    for path in ["/", "/assets/app-abc123.js"] {
        let first = app.get(path).header("Accept", BROWSER).send().await.unwrap();
        let modified = first.headers()["last-modified"].to_str().unwrap().to_string();
        let again = app.get(path).header("Accept", BROWSER).header("If-Modified-Since", modified).send().await.unwrap();
        assert_eq!(again.status(), 304, "{path}: not modified, not an error");
    }
}

/// Android checks this file before opening `/invite/…` links in the app (Digital Asset Links). It
/// ships with the site (`web/public/.well-known/`), so it must be served as JSON from its dot folder.
#[tokio::test]
async fn the_android_app_links_file_is_served_as_json() {
    let dir = site();
    let source = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../web/public/.well-known/assetlinks.json");
    std::fs::create_dir(dir.path().join(".well-known")).unwrap();
    std::fs::copy(&source, dir.path().join(".well-known/assetlinks.json")).unwrap();
    let app = spawn_with_site(&dir).await;
    let resp = app.get("/.well-known/assetlinks.json").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert!(resp.headers()["content-type"].to_str().unwrap().starts_with("application/json"));
    let links: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(links[0]["target"]["package_name"], "com.riento.bije");
    assert_eq!(links[0]["relation"][0], "delegate_permission/common.handle_all_urls");
}

/// Apple reads this file before opening `/b/<id>` links in the iPhone and Mac app. Its name has no extension, so the
/// server answers it itself, as JSON, with or without the site.
#[tokio::test]
async fn the_apple_app_site_association_is_served_as_json_without_the_site() {
    let app = TestApp::spawn().await;
    let resp = app.get("/.well-known/apple-app-site-association").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    assert!(resp.headers()["content-type"].to_str().unwrap().starts_with("application/json"));
    let association: serde_json::Value = resp.json().await.unwrap();
    let details = &association["applinks"]["details"][0];
    assert_eq!(details["appIDs"][0], "L4P667F5UD.com.riento.bije");
    assert_eq!(details["components"][0]["/"], "/b/????????-????-????-????-????????????");
    assert_eq!(details["components"].as_array().unwrap().len(), 1, "only a Bijou's page opens the app");
}
