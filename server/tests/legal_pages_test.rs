//! The operator's pages, served by the server with its own name and contact (`legal.rs`, spec
//! 2026-12-26-app-store-prep-design.md, section 2).
mod common;

use common::TestApp;

const PAGES: [&str; 3] = ["/confidentialite.html", "/support.html", "/conditions.html"];

#[tokio::test]
async fn the_pages_name_the_operator_with_or_without_the_web_site() {
    let site = tempfile::TempDir::new().unwrap();
    std::fs::write(site.path().join("index.html"), "<!doctype html><title>Bije</title>").unwrap();
    // A raw template left in an older web build must not be served.
    std::fs::write(site.path().join("support.html"), "{{operator_name}}").unwrap();
    let dir = site.path().to_path_buf();
    for web_dir in [None, Some(dir)] {
        let app = TestApp::spawn_with(|c| {
            c.web_dir = web_dir;
            c.public_url = "https://chat.example.com/".into();
            c.operator_name = Some("Les <Amis>".into());
            c.operator_contact = Some("contact@amis.example".into());
        })
        .await;
        for path in PAGES {
            let resp = app.get(path).send().await.unwrap();
            assert_eq!(resp.status(), 200, "{path}");
            assert_eq!(resp.headers()["content-type"], "text/html; charset=utf-8", "{path}");
            assert_eq!(resp.headers()["cache-control"], "no-cache", "{path}");
            for (name, value) in bijsender::web::SECURITY_HEADERS {
                assert_eq!(resp.headers()[name.as_str()], *value, "{path} {name}");
            }
            let html = resp.text().await.unwrap();
            assert!(!html.contains("{{"), "{path}: a marker left");
            assert!(html.contains("<html lang=\"fr\">"), "{path}");
        }
        let privacy = app.get("/confidentialite.html").send().await.unwrap().text().await.unwrap();
        assert!(privacy.contains("exploité par Les &lt;Amis&gt;"));
        assert!(privacy.contains(r#"<a href="mailto:contact@amis.example">contact@amis.example</a>"#));
        assert!(privacy.contains("<code>https://chat.example.com/mcp</code>"));
        let support = app.get("/support.html").send().await.unwrap().text().await.unwrap();
        assert!(support.contains("Réponse sous 24 heures"));
        assert!(privacy.contains(r#"<img src="/bije-logo.svg""#));
        let logo = app.get("/bije-logo.svg").send().await.unwrap();
        assert_eq!(logo.status(), 200, "the pages' logo, with or without the web site");
        assert_eq!(logo.headers()["content-type"], "image/svg+xml");
        assert_eq!(logo.bytes().await.unwrap(), bijsender::legal::LOGO);
    }
}

#[tokio::test]
async fn without_the_variables_the_pages_use_their_fallback_sentences() {
    let app = TestApp::spawn().await;
    let privacy = app.get("/confidentialite.html").send().await.unwrap().text().await.unwrap();
    assert!(privacy.contains("l'exploitant de ce serveur"));
    assert!(!privacy.contains("mailto:") && !privacy.contains("Contact :"));
    let support = app.get("/support.html").send().await.unwrap().text().await.unwrap();
    assert!(!support.contains("Réponse sous 24 heures"));
    assert!(support.contains("personne qui t'a invité"));
}

#[tokio::test]
async fn a_web_contact_becomes_a_link() {
    let app = TestApp::spawn_with(|c| c.operator_contact = Some("https://amis.example/contact".into())).await;
    let terms = app.get("/conditions.html").send().await.unwrap().text().await.unwrap();
    assert!(terms.contains(r#"Contact : <a href="https://amis.example/contact">https://amis.example/contact</a>."#), "{terms}");
}
