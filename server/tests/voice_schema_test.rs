mod common;

use common::TestApp;
use serde_json::json;
use uuid::Uuid;

#[tokio::test]
async fn text_messages_carry_a_null_voice_field() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let sent = app.send_text(&alice, conv, "salut").await;
    assert!(sent.as_object().unwrap().contains_key("voice"), "voice is always present: {sent}");
    assert!(sent["voice"].is_null());
    assert!(app.messages(&alice, conv).await[0]["voice"].is_null());
}

#[tokio::test]
async fn message_voice_reads_the_media_and_the_transcript() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let media = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path, duration_ms)
         VALUES ($1, $2, 'audio/mp4', 10, 0, 0, 'v.m4a', 'v.m4a', 42000)",
    )
    .bind(media).bind(alice.user_id).execute(&app.db).await.unwrap();
    let id = Uuid::new_v4();
    sqlx::query(
        "WITH s AS (UPDATE conversations SET last_seq = last_seq + 1 WHERE id = $2 RETURNING last_seq)
         INSERT INTO messages (id, conversation_id, seq, author_id, kind, media_id)
         SELECT $1, $2, s.last_seq, $3, 'voice', $4 FROM s",
    )
    .bind(id).bind(conv).bind(alice.user_id).bind(media).execute(&app.db).await.unwrap();

    // No transcript row yet: pending.
    let voice = app.messages(&bob, conv).await[0]["voice"].clone();
    assert_eq!(voice, json!({"duration_ms": 42000, "status": "pending", "transcript": null, "summary": null, "audio_expired": false}));

    sqlx::query("INSERT INTO voice_transcripts (message_id, status, transcript, summary) VALUES ($1, 'done', 'salut', 'court')")
        .bind(id).execute(&app.db).await.unwrap();
    sqlx::query("UPDATE media SET expired_at = now() WHERE id = $1").bind(media).execute(&app.db).await.unwrap();
    let voice = app.messages(&bob, conv).await[0]["voice"].clone();
    assert_eq!(voice, json!({"duration_ms": 42000, "status": "done", "transcript": "salut", "summary": "court", "audio_expired": true}));
}

fn is_check_violation(r: Result<sqlx::postgres::PgQueryResult, sqlx::Error>) -> bool {
    match r {
        Err(sqlx::Error::Database(e)) => e.code().as_deref() == Some("23514"),
        _ => false,
    }
}

#[tokio::test]
async fn transcript_rows_follow_their_message() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let sent = app.send_text(&alice, conv, "salut").await;
    let id: Uuid = sent["id"].as_str().unwrap().parse().unwrap();
    sqlx::query("INSERT INTO voice_transcripts (message_id, status) VALUES ($1, 'pending')").bind(id).execute(&app.db).await.unwrap();
    // Valid message id, so only the status CHECK can fail.
    let bad_status = sqlx::query("UPDATE voice_transcripts SET status = 'weird' WHERE message_id = $1").bind(id).execute(&app.db).await;
    assert!(is_check_violation(bad_status), "unknown status refused by the CHECK");
    // Unknown message id, valid status: foreign key violation (23503).
    let bad_fk = sqlx::query("INSERT INTO voice_transcripts (message_id, status) VALUES ($1, 'pending')").bind(Uuid::new_v4()).execute(&app.db).await;
    match bad_fk {
        Err(sqlx::Error::Database(e)) => assert_eq!(e.code().as_deref(), Some("23503")),
        other => panic!("expected FK violation, got {other:?}"),
    }
    // Unknown message kind with a real conversation and user: only the kind CHECK can fail.
    let bad_kind = sqlx::query(
        "INSERT INTO messages (id, conversation_id, seq, author_id, kind) VALUES ($1, $2, 999, $3, 'bogus')",
    )
    .bind(Uuid::new_v4()).bind(conv).bind(alice.user_id).execute(&app.db).await;
    assert!(is_check_violation(bad_kind), "unknown kind refused by the CHECK");
    sqlx::query("DELETE FROM conversations WHERE id = $1").bind(conv).execute(&app.db).await.unwrap();
    let left: i64 = sqlx::query_scalar("SELECT count(*) FROM voice_transcripts").fetch_one(&app.db).await.unwrap();
    assert_eq!(left, 0, "ON DELETE CASCADE");
}
