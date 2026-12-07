//! « Médias, liens et fichiers » of a conversation (spec 2026-10-20-media-links-files-design.md).

mod common;

use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use uuid::Uuid;

async fn page(app: &TestApp, s: &Session, conv: Uuid, query: &str) -> reqwest::Response {
    app.auth_get(s, &format!("/conversations/{conv}/shared?{query}")).send().await.unwrap()
}

async fn bodies(app: &TestApp, s: &Session, conv: Uuid, query: &str) -> Vec<String> {
    let resp = page(app, s, conv, query).await;
    assert_eq!(resp.status(), 200, "{query}");
    let body: Value = resp.json().await.unwrap();
    body["messages"].as_array().unwrap().iter().map(|m| m["body"].as_str().unwrap().to_string()).collect()
}

async fn send(app: &TestApp, s: &Session, conv: Uuid, body: Value) -> Value {
    let resp = app.auth_post(s, &format!("/conversations/{conv}/messages")).json(&body).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    resp.json().await.unwrap()
}

async fn upload(app: &TestApp, s: &Session, purpose: &str, bytes: Vec<u8>, name: &str, mime: &str) -> String {
    let part = reqwest::multipart::Part::bytes(bytes).file_name(name.to_string()).mime_str(mime).unwrap();
    let form = reqwest::multipart::Form::new().text("purpose", purpose.to_string()).part("file", part);
    let resp = app.auth_post(s, "/media").multipart(form).send().await.unwrap();
    assert_eq!(resp.status(), 201);
    resp.json::<Value>().await.unwrap()["id"].as_str().unwrap().to_string()
}

fn png() -> Vec<u8> {
    let mut out = Vec::new();
    image::DynamicImage::ImageRgb8(image::RgbImage::new(8, 8)).write_to(&mut std::io::Cursor::new(&mut out), image::ImageFormat::Png).unwrap();
    out
}

async fn send_photo(app: &TestApp, s: &Session, conv: Uuid, caption: &str) -> Value {
    let media_id = upload(app, s, "message", png(), "photo.png", "image/png").await;
    send(app, s, conv, json!({"client_id": Uuid::new_v4(), "kind": "image", "media_id": media_id, "body": caption})).await
}

async fn send_file(app: &TestApp, s: &Session, conv: Uuid, caption: &str) -> Value {
    let media_id = upload(app, s, "file", b"%PDF-1.7".to_vec(), "devis.pdf", "application/pdf").await;
    send(app, s, conv, json!({"client_id": Uuid::new_v4(), "kind": "file", "media_id": media_id, "body": caption})).await
}

#[tokio::test]
async fn each_tab_lists_its_messages_newest_first() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[bob.user_id]).await;
    send_photo(&app, &alice, conv, "photo 1").await;
    app.send_text(&alice, conv, "voir https://exemple.fr/a").await;
    send_file(&app, &bob, conv, "fichier 1").await;
    app.send_text(&bob, conv, "sans lien. Vraiment").await;
    send_photo(&app, &bob, conv, "photo 2").await;
    app.send_text(&bob, conv, "www.exemple.com et exemple.fr/page").await;
    send_file(&app, &alice, conv, "fichier 2").await;

    assert_eq!(bodies(&app, &bob, conv, "tab=media").await, ["photo 2", "photo 1"]);
    assert_eq!(bodies(&app, &bob, conv, "tab=links").await, ["www.exemple.com et exemple.fr/page", "voir https://exemple.fr/a"]);
    assert_eq!(bodies(&app, &bob, conv, "tab=files").await, ["fichier 2", "fichier 1"]);

    let media: Value = page(&app, &bob, conv, "tab=media").await.json().await.unwrap();
    assert_eq!(media["messages"][0]["image"]["mime"], "image/jpeg", "full MessageDto: {media}");
    let files: Value = page(&app, &bob, conv, "tab=files").await.json().await.unwrap();
    assert_eq!(files["messages"][0]["file"]["name"], "devis.pdf");
}

/// Links by the clients' rules (`contract/cases/links.json`): not in code, not an e-mail address.
#[tokio::test]
async fn a_link_follows_the_clients_rules() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Seule", &[]).await;
    for body in ["`https://code.fr`", "écris à moi@exemple.fr", "fichier.txt", "fin. Début", "```\nhttps://bloc.fr\n```"] {
        app.send_text(&alice, conv, body).await;
    }
    app.send_text(&alice, conv, "[le site](https://exemple.fr)").await;
    app.send_text(&alice, conv, "HTTP://EXEMPLE.FR").await;
    assert_eq!(bodies(&app, &alice, conv, "tab=links").await, ["HTTP://EXEMPLE.FR", "[le site](https://exemple.fr)"]);
}

#[tokio::test]
async fn deleted_messages_are_left_out() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Seule", &[]).await;
    let photo = send_photo(&app, &alice, conv, "partie").await;
    let link = app.send_text(&alice, conv, "https://exemple.fr").await;
    let file = send_file(&app, &alice, conv, "partie aussi").await;
    for message in [&photo, &link, &file] {
        let id = message["id"].as_str().unwrap();
        assert_eq!(app.auth_delete(&alice, &format!("/messages/{id}")).send().await.unwrap().status(), 200);
    }
    for tab in ["media", "links", "files"] {
        assert!(bodies(&app, &alice, conv, &format!("tab={tab}")).await.is_empty(), "{tab}");
    }
}

#[tokio::test]
async fn pages_go_back_with_before() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Seule", &[]).await;
    let mut links = Vec::new();
    for n in 0..5 {
        links.push(app.send_text(&alice, conv, &format!("lien {n} https://exemple.fr/{n}")).await);
        // Text that SQL keeps and `first_url` refuses between them, more than one scan batch in all.
        app.seed_messages(conv, alice.user_id, 90, &format!("bavardage {n} fichier.txt ")).await;
    }
    assert_eq!(bodies(&app, &alice, conv, "tab=links&limit=2").await, ["lien 4 https://exemple.fr/4", "lien 3 https://exemple.fr/3"]);
    let before = links[3]["seq"].as_i64().unwrap();
    assert_eq!(
        bodies(&app, &alice, conv, &format!("tab=links&limit=2&before={before}")).await,
        ["lien 2 https://exemple.fr/2", "lien 1 https://exemple.fr/1"]
    );
    let before = links[1]["seq"].as_i64().unwrap();
    assert_eq!(bodies(&app, &alice, conv, &format!("tab=links&limit=2&before={before}")).await, ["lien 0 https://exemple.fr/0"]);

    let first = send_photo(&app, &alice, conv, "a").await;
    send_photo(&app, &alice, conv, "b").await;
    let before = first["seq"].as_i64().unwrap();
    assert!(bodies(&app, &alice, conv, &format!("tab=media&before={before}")).await.is_empty());
    assert_eq!(bodies(&app, &alice, conv, "tab=media&limit=1").await, ["b"]);
}

/// Links without a dot before a letter: a scheme is enough for SQL to keep them.
#[tokio::test]
async fn a_link_to_a_host_without_a_name() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Seule", &[]).await;
    app.send_text(&alice, conv, "http://localhost:8080/x").await;
    app.send_text(&alice, conv, "https://192.168.1.10/").await;
    assert_eq!(bodies(&app, &alice, conv, "tab=links").await, ["https://192.168.1.10/", "http://localhost:8080/x"]);
}

/// `next_before`: the seq to go on from, null at the end. A full page has one; so does a page of « Liens » cut
/// short by the scan limit, and following it finds the older links.
#[tokio::test]
async fn next_before_goes_on_past_the_scan_limit() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let conv = app.create_group(&alice, "Seule", &[]).await;
    let old = app.send_text(&alice, conv, "ancien https://exemple.fr/ancien").await;
    // More than the 8 × 500 messages one request reads, all kept by SQL and refused by `first_url`.
    app.seed_messages(conv, alice.user_id, 4200, "bavardage fichier.txt ").await;
    let recent = app.send_text(&alice, conv, "récent https://exemple.fr/récent").await;

    let first: Value = page(&app, &alice, conv, "tab=links&limit=2").await.json().await.unwrap();
    assert_eq!(first["messages"].as_array().unwrap().len(), 1, "cut short: {}", first["next_before"]);
    assert_eq!(first["messages"][0]["id"], recent["id"]);
    let next = first["next_before"].as_i64().expect("more to read");
    assert!(next > old["seq"].as_i64().unwrap());

    let second: Value = page(&app, &alice, conv, &format!("tab=links&limit=2&before={next}")).await.json().await.unwrap();
    assert_eq!(second["messages"][0]["id"], old["id"], "{second}");
    assert!(second["next_before"].is_null(), "{second}");

    // Media: a full page points at its oldest message, a short one ends.
    let a = send_photo(&app, &alice, conv, "a").await;
    send_photo(&app, &alice, conv, "b").await;
    let full: Value = page(&app, &alice, conv, "tab=media&limit=2").await.json().await.unwrap();
    assert_eq!(full["next_before"], a["seq"]);
    let short: Value = page(&app, &alice, conv, "tab=media&limit=3").await.json().await.unwrap();
    assert!(short["next_before"].is_null());
}

/// Like the history: the whole conversation, from before I joined too.
#[tokio::test]
async fn a_newcomer_sees_what_was_shared_before() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_group(&alice, "Famille", &[]).await;
    send_photo(&app, &alice, conv, "avant").await;
    assert_eq!(app.auth_post(&alice, &format!("/conversations/{conv}/members")).json(&json!({"user_id": bob.user_id})).send().await.unwrap().status(), 204);
    assert_eq!(bodies(&app, &bob, conv, "tab=media").await, ["avant"]);
}

#[tokio::test]
async fn refuses_non_members_and_bad_parameters() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let eve = app.register("Eve").await;
    let conv = app.create_group(&alice, "Famille", &[]).await;
    assert_error(page(&app, &eve, conv, "tab=media").await, 403, "not_member").await;
    assert_error(page(&app, &alice, conv, "tab=photos").await, 400, "bad_request").await;
    assert_error(page(&app, &alice, conv, "tab=media&limit=0").await, 400, "bad_request").await;
    assert_error(page(&app, &alice, conv, "tab=media&limit=101").await, 400, "bad_request").await;
    assert_eq!(page(&app, &alice, conv, "before=10").await.status(), 400, "tab is required");
}
