//! Message search (#31, spec docs/superpowers/specs/2026-11-05-message-search-design.md): `GET /search/messages`
//! and the shared rule (`contract/cases/message_search.json`).

mod common;

use common::{assert_error, Session, TestApp};
use serde_json::{json, Value};
use uuid::Uuid;

fn cases() -> Value {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../contract/cases/message_search.json");
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

async fn search(app: &TestApp, s: &Session, query: &str) -> reqwest::Response {
    app.auth_get(s, &format!("/search/messages?{query}")).send().await.unwrap()
}

async fn page(app: &TestApp, s: &Session, query: &str) -> Value {
    let resp = search(app, s, query).await;
    assert_eq!(resp.status(), 200, "{query}");
    resp.json().await.unwrap()
}

fn bodies(page: &Value) -> Vec<String> {
    page["messages"].as_array().unwrap().iter().map(|m| m["body"].as_str().unwrap().to_string()).collect()
}

fn q(text: &str) -> String {
    format!("q={}", urlencode(text))
}

fn urlencode(text: &str) -> String {
    text.bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => (b as char).to_string(),
            _ => format!("%{b:02X}"),
        })
        .collect()
}

#[tokio::test]
async fn the_database_folds_like_the_shared_cases() {
    let app = TestApp::spawn().await;
    for case in cases()["fold"].as_array().unwrap() {
        // Also under a "C" ctype, whose lower() only knows ASCII (a host may set it).
        for sql in ["SELECT bije_fold($1)", r#"SELECT bije_fold($1 COLLATE "C")"#] {
            let folded: String = sqlx::query_scalar(sql).bind(case["text"].as_str().unwrap()).fetch_one(&app.db).await.unwrap();
            assert_eq!(folded, case["folded"].as_str().unwrap(), "{sql}: {case}");
        }
    }
    let folded: String = sqlx::query_scalar(r#"SELECT bije_fold('ÉLÉA ŒUF ÆSOP STRAẞE' COLLATE "C")"#).fetch_one(&app.db).await.unwrap();
    assert_eq!(folded, "elea oeuf aesop strasse");
    for case in cases()["matches"].as_array().unwrap() {
        let found = bijsender::search::matches(&app.db, case["text"].as_str().unwrap(), case["query"].as_str().unwrap()).await.unwrap();
        assert_eq!(found, case["matches"].as_bool().unwrap(), "{}", case["name"]);
    }
}

#[tokio::test]
async fn finds_every_word_in_my_conversations_newest_first() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let bob = app.register("Bob").await;
    let family = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let direct = app.create_direct(&lea, tom.user_id).await;
    let elsewhere = app.create_direct(&bob, tom.user_id).await;
    app.send_text(&tom, family, "On se retrouve au Café de la gare ?").await;
    app.send_text(&lea, direct, "Le cafe de la GARE est fermé").await;
    app.send_text(&tom, family, "Rien à voir").await;
    app.send_text(&tom, elsewhere, "Café de la gare aussi").await;

    // Everywhere, newest first; never Bob's conversation.
    let all = page(&app, &lea, &q("gare café")).await;
    assert_eq!(bodies(&all), ["Le cafe de la GARE est fermé", "On se retrouve au Café de la gare ?"]);
    assert_eq!(all["next_before"], Value::Null);
    assert_eq!(all["messages"][0]["conversation_id"], direct.to_string(), "full MessageDto: {all}");
    // One conversation.
    let one = page(&app, &lea, &format!("{}&conversation_id={family}", q("GARE"))).await;
    assert_eq!(bodies(&one), ["On se retrouve au Café de la gare ?"]);
    // A word missing.
    assert!(bodies(&page(&app, &lea, &q("gare tour")).await).is_empty());
}

#[tokio::test]
async fn leaves_out_deleted_and_system_messages_and_follows_edits() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_group(&lea, "Anniversaire de Tom", &[tom.user_id]).await;
    let gone = app.send_text(&lea, conv, "anniversaire secret").await;
    let edited = app.send_text(&lea, conv, "première version").await;
    let id = gone["id"].as_str().unwrap();
    assert_eq!(app.auth_delete(&lea, &format!("/messages/{id}")).send().await.unwrap().status(), 200);
    let id = edited["id"].as_str().unwrap();
    let resp = app.auth_patch(&lea, &format!("/messages/{id}")).json(&json!({"body": "anniversaire surprise"})).send().await.unwrap();
    assert_eq!(resp.status(), 200);
    // A system line of the group, which holds the word.
    sqlx::query("INSERT INTO messages (id, conversation_id, seq, author_id, kind, body)
                 SELECT gen_random_uuid(), $1, last_seq + 1, $2, 'system', 'Léa a renommé le groupe « Anniversaire »' FROM conversations WHERE id = $1")
        .bind(conv).bind(lea.user_id).execute(&app.db).await.unwrap();

    assert_eq!(bodies(&page(&app, &tom, &q("anniversaire")).await), ["anniversaire surprise"]);
    assert!(bodies(&page(&app, &tom, &q("première")).await).is_empty(), "the edit replaced the text");
}

#[tokio::test]
async fn finds_transcripts_and_file_names() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_direct(&lea, tom.user_id).await;
    let media = app.upload_voice(&tom).await;
    let voice: Value = app.send_voice(&tom, conv, media["id"].as_str().unwrap().parse().unwrap()).await.json().await.unwrap();
    let voice_id = Uuid::parse_str(voice["id"].as_str().unwrap()).unwrap();
    // Not found while the transcript is pending.
    sqlx::query("UPDATE voice_transcripts SET transcript = 'à la Gare de Lyon' WHERE message_id = $1").bind(voice_id).execute(&app.db).await.unwrap();
    assert!(bodies(&page(&app, &lea, &q("lyon")).await).is_empty());
    sqlx::query("UPDATE voice_transcripts SET status = 'done' WHERE message_id = $1").bind(voice_id).execute(&app.db).await.unwrap();
    let found = page(&app, &lea, &q("gare lyon")).await;
    assert_eq!(found["messages"][0]["voice"]["transcript"], "à la Gare de Lyon", "{found}");

    let part = reqwest::multipart::Part::bytes(b"%PDF-1.7".to_vec()).file_name("Facture octobre.pdf").mime_str("application/pdf").unwrap();
    let form = reqwest::multipart::Form::new().text("purpose", "file").part("file", part);
    let upload: Value = app.auth_post(&tom, "/media").multipart(form).send().await.unwrap().json().await.unwrap();
    let send = json!({"client_id": Uuid::new_v4(), "kind": "file", "media_id": upload["id"], "body": "La facture"});
    assert_eq!(app.auth_post(&tom, &format!("/conversations/{conv}/messages")).json(&send).send().await.unwrap().status(), 201);
    // The caption and the name are one text: a word in each.
    let found = page(&app, &lea, &q("facture octobre")).await;
    assert_eq!(found["messages"][0]["file"]["name"], "Facture octobre.pdf", "{found}");
}

#[tokio::test]
async fn a_poll_is_found_by_its_question_and_answers_not_by_the_line_for_older_apps() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let poll = json!({"client_id": Uuid::new_v4(), "kind": "poll", "poll": {"question": "Resto samedi ?", "options": ["Pizzeria", "Crêperie"]}});
    assert_eq!(app.auth_post(&tom, &format!("/conversations/{conv}/messages")).json(&poll).send().await.unwrap().status(), 201);
    assert_eq!(page(&app, &lea, &q("resto")).await["messages"][0]["kind"], "poll");
    assert_eq!(page(&app, &lea, &q("creperie")).await["messages"][0]["kind"], "poll");
    // « (Mets Bije à jour pour voter.) » ends the stored body: « pour » or « jour » must not find every poll.
    assert!(bodies(&page(&app, &lea, &q("pour")).await).is_empty());
    assert!(bodies(&page(&app, &lea, &q("jour voter")).await).is_empty());
}

#[tokio::test]
async fn pages_go_back_with_before() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let conv = app.create_group(&lea, "Seule", &[]).await;
    let other = app.create_group(&lea, "Autre", &[]).await;
    // Seeded rows share a created_at: seq orders them.
    app.seed_messages(conv, lea.user_id, 5, "note ").await;
    app.seed_messages(other, lea.user_id, 2, "autre note ").await;

    let first = page(&app, &lea, &format!("{}&conversation_id={conv}&limit=2", q("note"))).await;
    assert_eq!(bodies(&first), ["note 004", "note 003"]);
    let before = first["next_before"].as_str().unwrap().to_string();
    assert_eq!(before, first["messages"][1]["id"].as_str().unwrap());
    let second = page(&app, &lea, &format!("{}&conversation_id={conv}&limit=2&before={before}", q("note"))).await;
    assert_eq!(bodies(&second), ["note 002", "note 001"]);
    let before = second["next_before"].as_str().unwrap();
    let last = page(&app, &lea, &format!("{}&conversation_id={conv}&limit=2&before={before}", q("note"))).await;
    assert_eq!(bodies(&last), ["note 000"]);
    assert_eq!(last["next_before"], Value::Null);

    // Everywhere: the 7 notes, newest first, over pages of 3.
    let mut seen = Vec::new();
    let mut query = format!("{}&limit=3", q("note"));
    loop {
        let p = page(&app, &lea, &query).await;
        seen.extend(bodies(&p));
        match p["next_before"].as_str() {
            Some(id) => query = format!("{}&limit=3&before={id}", q("note")),
            None => break,
        }
    }
    assert_eq!(seen, ["autre note 001", "autre note 000", "note 004", "note 003", "note 002", "note 001", "note 000"]);
}

#[tokio::test]
async fn a_member_finds_what_was_said_before_they_joined() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_group(&lea, "Famille", &[]).await;
    app.send_text(&lea, conv, "le code du portail est 1234").await;
    let resp = app.auth_post(&lea, &format!("/conversations/{conv}/members")).json(&json!({"user_id": tom.user_id})).send().await.unwrap();
    assert!(resp.status().is_success());
    assert_eq!(bodies(&page(&app, &tom, &q("portail")).await), ["le code du portail est 1234"]);
}

#[tokio::test]
async fn a_group_left_is_no_longer_searched() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let tom = app.register("Tom").await;
    let conv = app.create_group(&lea, "Famille", &[tom.user_id]).await;
    let said = app.send_text(&lea, conv, "le code du portail est 1234").await;
    assert_eq!(bodies(&page(&app, &tom, &q("portail")).await), ["le code du portail est 1234"]);

    let resp = app.auth_delete(&tom, &format!("/conversations/{conv}/members/{}", tom.user_id)).send().await.unwrap();
    assert_eq!(resp.status(), 204);
    assert!(bodies(&page(&app, &tom, &q("portail")).await).is_empty());
    // A cursor taken in the group no longer tells where its messages sit in time.
    let id = said["id"].as_str().unwrap();
    assert_error(search(&app, &tom, &format!("{}&before={id}", q("code"))).await, 400, "bad_request").await;
}

#[tokio::test]
async fn percent_and_underscore_are_only_themselves() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let conv = app.create_group(&lea, "Seule", &[]).await;
    app.send_text(&lea, conv, "50% de réduction").await;
    app.send_text(&lea, conv, "500 euros").await;
    app.send_text(&lea, conv, "fichier a_b.txt").await;
    app.send_text(&lea, conv, "fichier axb.txt").await;

    assert_eq!(bodies(&page(&app, &lea, &q("50%")).await), ["50% de réduction"]);
    assert_eq!(bodies(&page(&app, &lea, &q("a_b")).await), ["fichier a_b.txt"]);
    // Alone, they still find only themselves, not every message.
    assert_eq!(bodies(&page(&app, &lea, &q("%%")).await), Vec::<String>::new());
    assert_eq!(bodies(&page(&app, &lea, &q("__")).await), Vec::<String>::new());
}

#[tokio::test]
async fn a_word_of_accents_alone_is_left_out() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let conv = app.create_group(&lea, "Seule", &[]).await;
    app.send_text(&lea, conv, "la gare").await;
    app.send_text(&lea, conv, "rien à voir").await;

    // Two combining accents: 2 characters, but nothing once folded; they would find every message.
    let accents = "\u{301}\u{301}";
    assert_error(search(&app, &lea, &q(accents)).await, 400, "bad_request").await;
    assert_error(search(&app, &lea, &q(&format!("{accents} {accents}\u{300}"))).await, 400, "bad_request").await;
    // Beside a real word, it is ignored.
    assert_eq!(bodies(&page(&app, &lea, &q(&format!("gare {accents}"))).await), ["la gare"]);
    assert!(bijsender::search::matches(&app.db, "rien", accents).await.is_err());
    assert!(bijsender::search::matches(&app.db, "la gare", &format!("{accents} gare")).await.unwrap());
}

#[tokio::test]
async fn refuses_bad_requests() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    let bob = app.register("Bob").await;
    let theirs = app.create_group(&bob, "Bob", &[]).await;
    assert_error(search(&app, &lea, "q=x").await, 400, "bad_request").await;
    assert_error(search(&app, &lea, "").await, 400, "bad_request").await;
    assert_error(search(&app, &lea, &format!("q={}", "a".repeat(101))).await, 400, "bad_request").await;
    assert_error(search(&app, &lea, "q=ab&limit=0").await, 400, "bad_request").await;
    assert_error(search(&app, &lea, "q=ab&limit=51").await, 400, "bad_request").await;
    assert_error(search(&app, &lea, &format!("q=ab&before={}", Uuid::new_v4())).await, 400, "bad_request").await;
    // A message of a conversation that is not mine is not a cursor either.
    let stranger = app.send_text(&bob, theirs, "ab").await;
    assert_error(search(&app, &lea, &format!("q=ab&before={}", stranger["id"].as_str().unwrap())).await, 400, "bad_request").await;
    assert_error(search(&app, &lea, &format!("q=ab&conversation_id={theirs}")).await, 403, "not_member").await;
    assert_error(search(&app, &lea, &format!("q=ab&conversation_id={}", Uuid::new_v4())).await, 403, "not_member").await;
    assert_eq!(app.get("/search/messages?q=ab").send().await.unwrap().status(), 401);
}

#[tokio::test]
async fn sixty_searches_a_minute() {
    let app = TestApp::spawn().await;
    let lea = app.register("Léa").await;
    for _ in 0..bijsender::search::SEARCHES_PER_USER_PER_MINUTE {
        assert_eq!(search(&app, &lea, "q=ab").await.status(), 200);
    }
    assert_error(search(&app, &lea, "q=ab").await, 429, "rate_limited").await;
    // A bad request does not count.
    let tom = app.register("Tom").await;
    assert_error(search(&app, &tom, "q=a").await, 400, "bad_request").await;
    assert_eq!(search(&app, &tom, "q=ab").await.status(), 200);
}
