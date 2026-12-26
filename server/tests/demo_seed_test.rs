//! `server demo-seed`: the demonstration server's accounts and conversations (spec
//! 2026-12-26-app-store-prep-design.md, section 4).
mod common;

use bijsender::demo::demo_seed_command;
use common::TestApp;
use serde_json::{json, Value};
use uuid::Uuid;

/// `name`'s password in the command's report, if it printed one.
fn password_of(report: &str, name: &str) -> Option<String> {
    report
        .lines()
        .find(|l| l.starts_with(&format!("- {name} : mot de passe ")))
        .and_then(|l| l.rsplit(' ').next())
        .filter(|p| p.len() == 14)
        .map(str::to_string)
}

async fn login(app: &TestApp, name: &str, password: &str) -> reqwest::Response {
    app.post("/auth/login").json(&json!({ "display_name": name, "password": password })).send().await.unwrap()
}

async fn user_id(app: &TestApp, name: &str) -> Uuid {
    sqlx::query_scalar("SELECT id FROM users WHERE display_name = $1").bind(name).fetch_one(&app.db).await.unwrap()
}

/// (conversation kind, title, unread for `user`) of each conversation of `user`.
async fn unread_of(app: &TestApp, user: Uuid) -> Vec<(String, Option<String>, i64)> {
    sqlx::query_as(
        "SELECT c.kind, c.title, c.last_seq - m.last_read_seq FROM members m JOIN conversations c ON c.id = m.conversation_id
         WHERE m.user_id = $1 ORDER BY c.kind",
    )
    .bind(user)
    .fetch_all(&app.db)
    .await
    .unwrap()
}

#[tokio::test]
async fn demo_seed_creates_the_demonstration_once() {
    let app = TestApp::spawn().await;
    let operator = app.register("Opérateur").await;
    let moderators = app.create_group(&operator, "Modération", &[]).await;
    bijsender::moderation::moderation_group_command(&app.db, Some("Modération")).await.unwrap();

    let report = demo_seed_command(&app.state, false).await.unwrap();
    let password = password_of(&report, "Apple Review").expect(&report);
    assert!(password_of(&report, "Camille").is_some() && password_of(&report, "Hugo").is_some(), "{report}");
    assert!(report.contains("Groupe « Les copains » (avec l'IA) : créé."), "{report}");

    let resp = login(&app, "Apple Review", &password).await;
    assert_eq!(resp.status(), 200);
    let token = resp.json::<Value>().await.unwrap()["token"].as_str().unwrap().to_string();
    let settings: Value = app.get("/settings").bearer_auth(&token).send().await.unwrap().json().await.unwrap();
    assert_eq!(settings["terms_accepted"], true, "no « J'accepte » sheet for the reviewer");

    let reviewer = user_id(&app, "Apple Review").await;
    let conversations = unread_of(&app, reviewer).await;
    assert_eq!(conversations.len(), 2, "{conversations:?}");
    let (_, _, direct_unread) = &conversations[0];
    assert_eq!(conversations[0].0, "direct");
    assert_eq!(*direct_unread, 2);
    assert_eq!(conversations[1].1.as_deref(), Some("Les copains"));
    assert!(conversations[1].2 >= 5, "unread messages to summarize: {conversations:?}");

    let group: Uuid = sqlx::query_scalar("SELECT id FROM conversations WHERE title = 'Les copains'").fetch_one(&app.db).await.unwrap();
    let members: Vec<String> = sqlx::query_scalar(
        "SELECT u.display_name FROM members m JOIN users u ON u.id = m.user_id WHERE m.conversation_id = $1 ORDER BY 1",
    )
    .bind(group)
    .fetch_all(&app.db)
    .await
    .unwrap();
    assert_eq!(members, ["Apple Review", "Camille", "Hugo", "ia"]);
    let kinds: Vec<String> = sqlx::query_scalar("SELECT kind FROM messages WHERE conversation_id = $1 ORDER BY seq").bind(group).fetch_all(&app.db).await.unwrap();
    assert!(kinds.contains(&"poll".to_string()), "{kinds:?}");
    let ai_messages: i64 = sqlx::query_scalar("SELECT count(*) FROM messages WHERE conversation_id = $1 AND author_id = $2")
        .bind(group).bind(Uuid::parse_str(common::BOT_ID).unwrap()).fetch_one(&app.db).await.unwrap();
    assert_eq!(ai_messages, 1);
    let reactions: i64 = sqlx::query_scalar("SELECT count(*) FROM reactions r JOIN messages m ON m.id = r.message_id WHERE m.conversation_id = $1")
        .bind(group).fetch_one(&app.db).await.unwrap();
    assert!(reactions >= 4, "{reactions}");
    let votes: i64 = sqlx::query_scalar("SELECT count(*) FROM poll_votes v JOIN messages m ON m.id = v.message_id WHERE m.conversation_id = $1")
        .bind(group).fetch_one(&app.db).await.unwrap();
    assert_eq!(votes, 2);

    // Again: nothing new, the passwords stay.
    let messages_before: i64 = sqlx::query_scalar("SELECT count(*) FROM messages").fetch_one(&app.db).await.unwrap();
    let again = demo_seed_command(&app.state, false).await.unwrap();
    assert!(password_of(&again, "Apple Review").is_none(), "{again}");
    assert!(again.contains("mot de passe inchangé") && again.contains("déjà là"), "{again}");
    let messages_after: i64 = sqlx::query_scalar("SELECT count(*) FROM messages").fetch_one(&app.db).await.unwrap();
    assert_eq!(messages_before, messages_after);
    assert_eq!(sqlx::query_scalar::<_, i64>("SELECT count(*) FROM conversations WHERE title = 'Les copains'").fetch_one(&app.db).await.unwrap(), 1);
    assert_eq!(login(&app, "Apple Review", &password).await.status(), 200);

    // --reset-passwords: new ones, the old one no longer works, and its sessions are closed.
    assert_eq!(app.get("/settings").bearer_auth(&token).send().await.unwrap().status(), 200);
    let reset = demo_seed_command(&app.state, true).await.unwrap();
    let new_password = password_of(&reset, "Apple Review").expect(&reset);
    assert_ne!(new_password, password);
    assert_eq!(login(&app, "Apple Review", &password).await.status(), 401);
    assert_eq!(app.get("/settings").bearer_auth(&token).send().await.unwrap().status(), 401, "the old session is closed");
    assert_eq!(login(&app, "Apple Review", &new_password).await.status(), 200);

    assert_eq!(bijsender::moderation::moderation_group(&app.db).await.unwrap(), Some(moderators), "the moderation group is left alone");
    let in_moderation: i64 = sqlx::query_scalar("SELECT count(*) FROM members WHERE conversation_id = $1").bind(moderators).fetch_one(&app.db).await.unwrap();
    assert_eq!(in_moderation, 1);
}

/// The messages of the demonstration, by their seed key (`demo-<conversation>-<key>`).
async fn demo_message(app: &TestApp, key: &str) -> Option<Uuid> {
    sqlx::query_scalar("SELECT id FROM messages WHERE client_id LIKE '%-' || $1 AND client_id LIKE 'demo-%' AND deleted_at IS NULL")
        .bind(key)
        .fetch_optional(&app.db)
        .await
        .unwrap()
}

#[tokio::test]
async fn demo_seed_completes_an_interrupted_run() {
    let app = TestApp::spawn().await;
    demo_seed_command(&app.state, false).await.unwrap();
    let group: Uuid = sqlx::query_scalar("SELECT id FROM conversations WHERE title = 'Les copains'").fetch_one(&app.db).await.unwrap();
    let direct: Uuid = sqlx::query_scalar("SELECT id FROM conversations WHERE kind = 'direct'").fetch_one(&app.db).await.unwrap();
    let hugo = user_id(&app, "Hugo").await;
    let count = |conversation: Uuid| {
        let db = app.db.clone();
        async move {
            sqlx::query_scalar::<_, i64>("SELECT count(*) FROM messages WHERE conversation_id = $1")
                .bind(conversation)
                .fetch_one(&db)
                .await
                .unwrap()
        }
    };
    let (group_messages, direct_messages) = (count(group).await, count(direct).await);

    // As if the first run had stopped before its last steps: the last messages, a reaction and a vote are missing.
    sqlx::query("DELETE FROM messages WHERE client_id IN ($1, $2)")
        .bind(format!("demo-{group}-8"))
        .bind(format!("demo-{direct}-2"))
        .execute(&app.db)
        .await
        .unwrap();
    let booking = demo_message(&app, "7").await.unwrap();
    sqlx::query("DELETE FROM reactions WHERE message_id = $1").bind(booking).execute(&app.db).await.unwrap();
    sqlx::query("DELETE FROM poll_votes WHERE user_id = $1").bind(hugo).execute(&app.db).await.unwrap();
    // And a message deleted since (by moderation): a run again does not fail on it.
    let welcome = sqlx::query_scalar::<_, Uuid>("SELECT id FROM messages WHERE client_id = $1")
        .bind(format!("demo-{group}-1"))
        .fetch_one(&app.db)
        .await
        .unwrap();
    sqlx::query("UPDATE messages SET deleted_at = now() WHERE id = $1").bind(welcome).execute(&app.db).await.unwrap();

    let report = demo_seed_command(&app.state, false).await.unwrap();
    assert!(report.contains("déjà là"), "{report}");
    assert_eq!(count(group).await, group_messages, "the missing group message is back");
    assert_eq!(count(direct).await, direct_messages, "the missing direct message is back");
    let reactions: i64 = sqlx::query_scalar("SELECT count(*) FROM reactions WHERE message_id = $1").bind(booking).fetch_one(&app.db).await.unwrap();
    assert_eq!(reactions, 1);
    let votes: i64 = sqlx::query_scalar("SELECT count(*) FROM poll_votes v JOIN messages m ON m.id = v.message_id WHERE m.conversation_id = $1")
        .bind(group).fetch_one(&app.db).await.unwrap();
    assert_eq!(votes, 2);

    // Complete: one more run adds nothing.
    demo_seed_command(&app.state, false).await.unwrap();
    assert_eq!(count(group).await, group_messages);
    assert_eq!(count(direct).await, direct_messages);
}
