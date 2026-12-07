//! Release notes posted by bije_app in the chosen group, once per version.
mod common;

use bijsender::release_notes::{announce_notes, body, newest, release_group_command};
use common::TestApp;

const NOTES: &str = "# Notes de version\n\n## 2026-10-17\n\n- Branche ton assistant IA.\n\n## 2026-10-16\n\n- Partage vers Bije.\n";

#[tokio::test]
async fn bije_app_posts_each_version_s_notes_once_in_the_chosen_group() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let group = app.create_group(&alice, "Improve Bije", &[]).await;

    assert!(!announce_notes(&app.state, NOTES).await.unwrap(), "no group chosen yet");
    assert_eq!(
        release_group_command(&app.db, Some("improve bije")).await.unwrap(),
        format!("Annonce des versions : groupe « Improve Bije » ({group})")
    );
    assert!(announce_notes(&app.state, NOTES).await.unwrap());
    assert!(!announce_notes(&app.state, NOTES).await.unwrap(), "a restart of the same version posts nothing");

    let messages = app.messages(&alice, group).await;
    let posted: Vec<_> = messages.iter().filter(|m| m["body"].as_str().unwrap().starts_with("🆕 Nouvelle version")).collect();
    assert_eq!(posted.len(), 1);
    assert_eq!(posted[0]["body"], body(&newest(NOTES).unwrap()));
    assert_eq!(posted[0]["author_id"], "00000000-0000-4000-8000-000000000100", "written by bije_app");

    // The next version, merged but not released: never announced.
    let unreleased = format!("# Notes de version\n\n## Prochaine version\n\n- Bientôt.\n\n{}", &NOTES[20..]);
    assert!(!announce_notes(&app.state, &unreleased).await.unwrap());
    // A new version: announced, after the previous one.
    let next = NOTES.replace("## 2026-10-17", "## 2026-10-24\n\n- Nouveau.\n\n## 2026-10-17");
    assert!(announce_notes(&app.state, &next).await.unwrap());
    let messages = app.messages(&alice, group).await;
    assert_eq!(messages.iter().filter(|m| m["body"].as_str().unwrap().starts_with("🆕 Nouvelle version")).count(), 2);
    assert!(messages.iter().any(|m| m["body"] == "🆕 Nouvelle version de Bije (24 octobre 2026)\n\n- Nouveau."));

    assert_eq!(release_group_command(&app.db, Some("off")).await.unwrap(), "Annonce des versions : désactivée");
    assert_eq!(
        release_group_command(&app.db, None).await.unwrap(),
        "Annonce des versions : aucun groupe choisi (server release-group <nom du groupe>)"
    );
}

/// Notes @ia posted before bije_app took over (#213) are not posted again.
#[tokio::test]
async fn notes_already_posted_by_the_ai_are_not_posted_again() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let group = app.create_group(&alice, "Improve Bije", &[]).await;
    release_group_command(&app.db, Some("Improve Bije")).await.unwrap();
    assert!(announce_notes(&app.state, NOTES).await.unwrap());
    sqlx::query("UPDATE messages SET author_id = '00000000-0000-4000-8000-000000000001' WHERE client_id LIKE 'release-notes-%'")
        .execute(&app.db)
        .await
        .unwrap();
    assert!(!announce_notes(&app.state, NOTES).await.unwrap());
    let messages = app.messages(&alice, group).await;
    assert_eq!(messages.iter().filter(|m| m["body"].as_str().unwrap().starts_with("🆕 Nouvelle version")).count(), 1);
}

/// A member's message cannot stand in for the announcement, even with its `client_id`.
#[tokio::test]
async fn a_member_cannot_block_the_announcement() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let group = app.create_group(&alice, "Improve Bije", &[]).await;
    release_group_command(&app.db, Some("Improve Bije")).await.unwrap();
    let resp = app
        .auth_post(&alice, &format!("/conversations/{group}/messages"))
        .json(&serde_json::json!({ "client_id": "release-notes-2026-10-17", "kind": "text", "body": "déjà annoncé" }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 201);
    assert!(announce_notes(&app.state, NOTES).await.unwrap());
}

/// Notes naming the AI never wake it: bije_app's messages are not a human's.
#[tokio::test]
async fn notes_mentioning_the_ai_do_not_wake_it() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bot = uuid::Uuid::parse_str(common::BOT_ID).unwrap();
    app.create_group(&alice, "Improve Bije", &[bot]).await;
    release_group_command(&app.db, Some("Improve Bije")).await.unwrap();
    let notes = "# Notes de version\n\n## 2026-10-18\n\n- @ia résume mieux les non-lus.\n";
    assert!(announce_notes(&app.state, notes).await.unwrap());
    tokio::time::sleep(std::time::Duration::from_millis(400)).await;
    assert!(app.ai.calls().is_empty());
}
