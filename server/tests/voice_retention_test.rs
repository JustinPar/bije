mod common;

use bijsender::{media::retention::expire_voice_audio, transcription::worker::run_once};
use common::{assert_error, Session, TestApp};
use uuid::Uuid;

/// Alice sends a voice message in `conv`, transcribed; returns its media id.
async fn voice(app: &TestApp, alice: &Session, conv: Uuid) -> Uuid {
    let upload = app.upload_voice(alice).await;
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    assert_eq!(app.send_voice(alice, conv, media).await.status(), 201);
    assert!(run_once(&app.state).await.unwrap());
    media
}

async fn backdate(app: &TestApp, media: Uuid, days: i32) {
    sqlx::query("UPDATE media SET created_at = now() - make_interval(days => $2) WHERE id = $1")
        .bind(media).bind(days).execute(&app.db).await.unwrap();
}

async fn file_exists(app: &TestApp, media: Uuid) -> bool {
    let path: String = sqlx::query_scalar("SELECT path FROM media WHERE id = $1").bind(media).fetch_one(&app.db).await.unwrap();
    app.media_dir.path().join(path).exists()
}

#[tokio::test]
async fn audio_is_kept_forever_by_default() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = voice(&app, &alice, conv).await;
    backdate(&app, media, 4000).await;
    assert_eq!(expire_voice_audio(&app.state, app.state.config.voice_audio_retention_days).await.unwrap(), 0);
    assert!(file_exists(&app, media).await);
    assert_eq!(app.auth_get(&bob, &format!("/media/{media}")).send().await.unwrap().status(), 200);
}

#[tokio::test]
async fn old_audio_expires_and_the_transcript_stays() {
    let app = TestApp::spawn_with(|c| c.voice_audio_retention_days = 30).await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let old = voice(&app, &alice, conv).await;
    let recent = voice(&app, &alice, conv).await;
    backdate(&app, old, 31).await;
    backdate(&app, recent, 29).await;

    assert_eq!(expire_voice_audio(&app.state, 30).await.unwrap(), 1);
    assert_eq!(expire_voice_audio(&app.state, 30).await.unwrap(), 0, "once only");
    assert!(!file_exists(&app, old).await);
    assert!(file_exists(&app, recent).await);
    assert_error(app.auth_get(&bob, &format!("/media/{old}")).send().await.unwrap(), 410, "gone").await;
    assert_error(app.auth_get(&alice, &format!("/media/{old}")).send().await.unwrap(), 410, "gone").await;
    assert_eq!(app.auth_get(&bob, &format!("/media/{recent}")).send().await.unwrap().status(), 200);

    let messages = app.messages(&bob, conv).await;
    assert_eq!(messages[0]["voice"]["audio_expired"], true);
    assert_eq!(messages[0]["voice"]["status"], "done");
    assert_eq!(messages[0]["voice"]["transcript"], "Transcription de test");
    assert!(messages[0]["voice"]["duration_ms"].as_i64().unwrap() > 0);
    assert_eq!(messages[1]["voice"]["audio_expired"], false);
}

#[tokio::test]
async fn a_file_already_missing_is_still_marked_expired() {
    let app = TestApp::spawn_with(|c| c.voice_audio_retention_days = 30).await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = voice(&app, &alice, conv).await;
    backdate(&app, media, 31).await;
    let path: String = sqlx::query_scalar("SELECT path FROM media WHERE id = $1").bind(media).fetch_one(&app.db).await.unwrap();
    std::fs::remove_file(app.media_dir.path().join(path)).unwrap();
    assert_eq!(expire_voice_audio(&app.state, 30).await.unwrap(), 1);
    assert_error(app.auth_get(&bob, &format!("/media/{media}")).send().await.unwrap(), 410, "gone").await;
}

#[tokio::test]
async fn a_failed_delete_is_retried_at_the_next_run() {
    let app = TestApp::spawn_with(|c| c.voice_audio_retention_days = 30).await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = voice(&app, &alice, conv).await;
    backdate(&app, media, 31).await;
    let path: String = sqlx::query_scalar("SELECT path FROM media WHERE id = $1").bind(media).fetch_one(&app.db).await.unwrap();
    let full = app.media_dir.path().join(&path);
    let saved = std::fs::read(&full).unwrap();
    // A directory in place of the file makes remove_file fail.
    std::fs::remove_file(&full).unwrap();
    std::fs::create_dir(&full).unwrap();
    assert_eq!(expire_voice_audio(&app.state, 30).await.unwrap(), 0);
    let expired: bool = sqlx::query_scalar("SELECT expired_at IS NOT NULL FROM media WHERE id = $1").bind(media).fetch_one(&app.db).await.unwrap();
    assert!(!expired, "not marked while the file is still there");
    std::fs::remove_dir(&full).unwrap();
    std::fs::write(&full, saved).unwrap();
    assert_eq!(expire_voice_audio(&app.state, 30).await.unwrap(), 1);
    assert!(!file_exists(&app, media).await);
}

#[tokio::test]
async fn photos_never_expire() {
    let app = TestApp::spawn_with(|c| c.voice_audio_retention_days = 1).await;
    let alice = app.register("Alice").await;
    let photo = app.insert_media(alice.user_id).await;
    backdate(&app, photo, 400).await;
    assert_eq!(expire_voice_audio(&app.state, 1).await.unwrap(), 0);
}
