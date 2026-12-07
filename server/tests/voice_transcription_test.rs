mod common;

use std::{
    sync::Arc,
    time::{Duration, Instant},
};

use async_trait::async_trait;
use bijsender::{
    ai::AiError,
    transcription::{
        worker::run_once,
        TranscribeError, Transcriber, TranscriptionHealth,
    },
};
use common::{Session, TestApp, BOT_ID};
use serde_json::Value;
use tokio::sync::Notify;
use uuid::Uuid;

struct Sent {
    app: TestApp,
    alice: Session,
    id: Uuid,
}

/// Alice sends a voice message to Bob. `seconds`: the recorded duration, rewritten in the media row.
async fn sent_voice(seconds: Option<i32>) -> Sent {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    let upload = app.upload_voice(&alice).await;
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    if let Some(s) = seconds {
        sqlx::query("UPDATE media SET duration_ms = $2 WHERE id = $1").bind(media).bind(s * 1000).execute(&app.db).await.unwrap();
    }
    let msg: Value = app.send_voice(&alice, conv, media).await.json().await.unwrap();
    let id = msg["id"].as_str().unwrap().parse().unwrap();
    Sent { app, alice, id }
}

/// (status, transcript, summary, attempts, seconds until the next attempt)
async fn row(app: &TestApp, id: Uuid) -> (String, Option<String>, Option<String>, i32, f64) {
    sqlx::query_as(
        "SELECT status, transcript, summary, attempts, EXTRACT(EPOCH FROM next_attempt_at - now())::float8
         FROM voice_transcripts WHERE message_id = $1",
    )
    .bind(id)
    .fetch_one(&app.db)
    .await
    .unwrap()
}

async fn make_due(app: &TestApp, id: Uuid) {
    sqlx::query("UPDATE voice_transcripts SET next_attempt_at = now() WHERE message_id = $1").bind(id).execute(&app.db).await.unwrap();
}

fn updates(events: &[Value]) -> Vec<Value> {
    events.iter().filter(|e| e["type"] == "message.updated").map(|e| e["payload"]["message"].clone()).collect()
}

/// Polls `check` every 20 ms until it holds; panics after 5 s.
async fn wait_until<F, Fut>(what: &str, mut check: F)
where
    F: FnMut() -> Fut,
    Fut: std::future::Future<Output = bool>,
{
    let deadline = Instant::now() + Duration::from_secs(5);
    while !check().await {
        assert!(Instant::now() < deadline, "timed out waiting for {what}");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

#[tokio::test]
async fn a_transcript_arrives_as_message_updated_without_edited_at() {
    let s = sent_voice(None).await;
    s.app.whisper.set_response(Ok("Salut, je serai là samedi.".into()));
    let since = s.app.cursor(&s.alice).await;
    assert!(run_once(&s.app.state).await.unwrap());
    assert!(!run_once(&s.app.state).await.unwrap(), "nothing left");

    let (status, transcript, summary, attempts, _) = row(&s.app, s.id).await;
    assert_eq!((status.as_str(), transcript.as_deref(), summary, attempts), ("done", Some("Salut, je serai là samedi."), None, 1));
    assert_eq!(s.app.whisper.calls(), vec![common::VOICE_M4A.len()]);
    assert!(s.app.ai.calls().is_empty(), "under a minute: no summary");

    let updated = updates(&s.app.events_since(&s.alice, since).await);
    assert_eq!(updated.len(), 1);
    assert_eq!(updated[0]["voice"]["status"], "done");
    assert_eq!(updated[0]["voice"]["transcript"], "Salut, je serai là samedi.");
    assert!(updated[0]["edited_at"].is_null(), "not shown as edited");
}

#[tokio::test]
async fn over_a_minute_the_ai_writes_a_summary() {
    let s = sent_voice(Some(90)).await;
    s.app.whisper.set_response(Ok("Alors voilà, pour samedi on part à 8h, et on prend la voiture de Tom.".into()));
    s.app.ai.set_response(Ok("Départ samedi à 8h avec la voiture de Tom.".into()));
    let since = s.app.cursor(&s.alice).await;
    assert!(run_once(&s.app.state).await.unwrap());
    let (status, _, summary, _, _) = row(&s.app, s.id).await;
    assert_eq!(status, "done");
    assert_eq!(summary.as_deref(), Some("Départ samedi à 8h avec la voiture de Tom."));
    let calls = s.app.ai.calls();
    assert_eq!(calls.len(), 1);
    assert!(calls[0].system.contains("deux phrases au plus"));
    assert!(calls[0].system.contains("langue du message"));
    assert_eq!(calls[0].messages[0].content, "Alors voilà, pour samedi on part à 8h, et on prend la voiture de Tom.");
    let updated = updates(&s.app.events_since(&s.alice, since).await);
    assert_eq!(updated.len(), 1);
    assert_eq!(updated[0]["voice"]["summary"], "Départ samedi à 8h avec la voiture de Tom.");
}

#[tokio::test]
async fn exactly_a_minute_gets_no_summary() {
    let s = sent_voice(Some(60)).await;
    assert!(run_once(&s.app.state).await.unwrap());
    let (status, _, summary, _, _) = row(&s.app, s.id).await;
    assert_eq!((status.as_str(), summary), ("done", None));
    assert!(s.app.ai.calls().is_empty());
}

#[tokio::test]
async fn a_failed_summary_still_gives_the_transcript() {
    let s = sent_voice(Some(90)).await;
    s.app.ai.set_response(Err(AiError::Unavailable));
    assert!(run_once(&s.app.state).await.unwrap());
    let (status, transcript, summary, _, _) = row(&s.app, s.id).await;
    assert_eq!((status.as_str(), transcript.as_deref(), summary), ("done", Some("Transcription de test"), None));
}

#[tokio::test]
async fn silence_is_done_with_an_empty_text_and_no_summary() {
    let s = sent_voice(Some(90)).await;
    s.app.whisper.set_response(Ok(String::new()));
    assert!(run_once(&s.app.state).await.unwrap());
    let (status, transcript, summary, _, _) = row(&s.app, s.id).await;
    assert_eq!((status.as_str(), transcript.as_deref(), summary), ("done", Some(""), None));
    assert!(s.app.ai.calls().is_empty());
}

#[tokio::test]
async fn failures_retry_after_1_min_10_min_1_h_then_fail() {
    let s = sent_voice(None).await;
    s.app.whisper.set_response(Err(TranscribeError::Unavailable));
    let since = s.app.cursor(&s.alice).await;
    for (attempt, delay) in [(1, 60.0), (2, 600.0), (3, 3600.0)] {
        assert!(run_once(&s.app.state).await.unwrap());
        let (status, _, _, attempts, next) = row(&s.app, s.id).await;
        assert_eq!((status.as_str(), attempts), ("pending", attempt));
        assert!((delay - 10.0..=delay + 1.0).contains(&next), "attempt {attempt}: next in {next} s");
        assert!(!run_once(&s.app.state).await.unwrap(), "not due yet");
        make_due(&s.app, s.id).await;
    }
    assert!(updates(&s.app.events_since(&s.alice, since).await).is_empty(), "no event while retrying");
    assert!(run_once(&s.app.state).await.unwrap());
    let (status, transcript, _, attempts, _) = row(&s.app, s.id).await;
    assert_eq!((status.as_str(), transcript, attempts), ("failed", None, 4));
    let updated = updates(&s.app.events_since(&s.alice, since).await);
    assert_eq!(updated.len(), 1);
    assert_eq!(updated[0]["voice"]["status"], "failed");
    assert!(updated[0]["edited_at"].is_null());
    make_due(&s.app, s.id).await;
    assert!(!run_once(&s.app.state).await.unwrap(), "failed is final");
    assert_eq!(s.app.whisper.calls().len(), 4);
}

#[tokio::test]
async fn a_running_attempt_holds_a_lease_of_the_timeout_plus_a_minute() {
    let s = sent_voice(None).await;
    let blocking = Arc::new(BlockingTranscriber::default());
    let state = bijsender::state::AppState { transcriber: blocking.clone(), ..s.app.state.clone() };
    let job = tokio::spawn(async move { run_once(&state).await.unwrap() });
    blocking.started.notified().await;
    let (status, _, _, attempts, next) = row(&s.app, s.id).await;
    let lease = (s.app.state.config.whisper_timeout_secs + 60) as f64;
    assert_eq!((status.as_str(), attempts), ("pending", 1));
    assert!((lease - 10.0..=lease + 1.0).contains(&next), "lease ends in {next} s");
    assert!(!run_once(&s.app.state).await.unwrap(), "leased: not taken twice");
    blocking.release.notify_one();
    assert!(job.await.unwrap());
    assert_eq!(row(&s.app, s.id).await.0, "done");
}

#[tokio::test]
async fn an_attempt_cut_by_a_restart_resumes_after_its_lease() {
    let s = sent_voice(None).await;
    // What a crash leaves behind: one attempt counted, lease still running.
    sqlx::query("UPDATE voice_transcripts SET attempts = 1, next_attempt_at = now() + interval '5 minutes' WHERE message_id = $1")
        .bind(s.id)
        .execute(&s.app.db)
        .await
        .unwrap();
    assert!(!run_once(&s.app.state).await.unwrap(), "lease still running");
    sqlx::query("UPDATE voice_transcripts SET next_attempt_at = now() - interval '1 second' WHERE message_id = $1")
        .bind(s.id)
        .execute(&s.app.db)
        .await
        .unwrap();
    assert!(run_once(&s.app.state).await.unwrap());
    let (status, _, _, attempts, _) = row(&s.app, s.id).await;
    assert_eq!((status.as_str(), attempts), ("done", 2));
}

#[tokio::test]
async fn a_deleted_voice_message_is_never_transcribed() {
    let s = sent_voice(None).await;
    assert_eq!(s.app.auth_delete(&s.alice, &format!("/messages/{}", s.id)).send().await.unwrap().status(), 200);
    let since = s.app.cursor(&s.alice).await;
    assert!(!run_once(&s.app.state).await.unwrap());
    assert!(s.app.whisper.calls().is_empty());
    assert!(updates(&s.app.events_since(&s.alice, since).await).is_empty());
}

/// Blocks inside `transcribe` until `release` is notified; `started` fires when the call begins.
#[derive(Default)]
struct BlockingTranscriber {
    started: Notify,
    release: Notify,
}

#[async_trait]
impl Transcriber for BlockingTranscriber {
    async fn transcribe(&self, _audio: Vec<u8>) -> Result<String, TranscribeError> {
        self.started.notify_one();
        self.release.notified().await;
        Ok("Trop tard.".into())
    }
    async fn health(&self) -> TranscriptionHealth {
        TranscriptionHealth::Ok
    }
}

#[tokio::test]
async fn a_voice_message_deleted_during_its_attempt_gets_no_transcript() {
    let s = sent_voice(None).await;
    let blocking = Arc::new(BlockingTranscriber::default());
    let state = bijsender::state::AppState { transcriber: blocking.clone(), ..s.app.state.clone() };
    let job = tokio::spawn(async move { run_once(&state).await.unwrap() });
    blocking.started.notified().await;

    let since = s.app.cursor(&s.alice).await;
    assert_eq!(s.app.auth_delete(&s.alice, &format!("/messages/{}", s.id)).send().await.unwrap().status(), 200);
    blocking.release.notify_one();
    assert!(job.await.unwrap(), "the attempt ran");

    let rows: i64 = sqlx::query_scalar("SELECT count(*) FROM voice_transcripts WHERE message_id = $1")
        .bind(s.id)
        .fetch_one(&s.app.db)
        .await
        .unwrap();
    assert_eq!(rows, 0, "no transcript row brought back");
    let updated = updates(&s.app.events_since(&s.alice, since).await);
    assert_eq!(updated.len(), 1, "only the deletion: {updated:?}");
    assert!(updated[0]["deleted_at"].is_string());
    assert!(updated[0]["voice"].is_null());
    assert!(!updated.iter().any(|m| m.to_string().contains("Trop tard.")));
}

#[tokio::test]
async fn saying_ia_in_a_voice_message_does_not_call_the_bot() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    let group = app.create_group(&alice, "Famille", &[bot]).await;
    let upload = app.upload_voice(&alice).await;
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    app.whisper.set_response(Ok("@ia tu en penses quoi ?".into()));
    let msg: Value = {
        let resp = app.send_voice(&alice, group, media).await;
        assert_eq!(resp.status(), 201);
        resp.json().await.unwrap()
    };
    let id: Uuid = msg["id"].as_str().unwrap().parse().unwrap();

    bijsender::jobs::spawn_transcription(app.state.clone(), bijsender::tasks::CancellationToken::new());
    let db = app.db.clone();
    wait_until("the transcript", || {
        let db = db.clone();
        async move {
            let status: Option<String> = sqlx::query_scalar("SELECT status FROM voice_transcripts WHERE message_id = $1")
                .bind(id)
                .fetch_optional(&db)
                .await
                .unwrap();
            status.as_deref() == Some("done")
        }
    })
    .await;

    // Barrier: a real @ia in text gets its reply. A mention read from the transcript would have
    // been spawned before this one, so it would show as a second AI call.
    let resp = app
        .auth_post(&alice, &format!("/conversations/{group}/messages"))
        .json(&serde_json::json!({ "client_id": Uuid::new_v4(), "kind": "text", "body": "@ia et toi ?" }))
        .send()
        .await
        .unwrap();
    assert_eq!(resp.status(), 201);
    let bot_messages = || {
        let db = db.clone();
        async move {
            sqlx::query_scalar::<_, i64>("SELECT count(*) FROM messages WHERE author_id = $1")
                .bind(bot)
                .fetch_one(&db)
                .await
                .unwrap()
        }
    };
    let ai = app.ai.clone();
    wait_until("the bot reply to the text", || {
        let asked = ai.calls().iter().any(|c| c.messages.iter().any(|m| m.content.contains("@ia et toi ?")));
        let replied = bot_messages();
        async move { asked && replied.await >= 1 }
    })
    .await;
    assert_eq!(bot_messages().await, 1);
    let calls = app.ai.calls();
    assert_eq!(calls.len(), 1, "only the text mention reached the AI");
    assert!(calls[0].messages.iter().any(|m| m.content.contains("@ia et toi ?")));
}

#[tokio::test]
async fn without_whisper_nothing_is_attempted() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let conv = app.create_direct(&alice, bob.user_id).await;
    app.whisper.set_enabled(false);
    let upload = app.upload_voice(&alice).await;
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    app.send_voice(&alice, conv, media).await;
    assert!(!run_once(&app.state).await.unwrap());
    assert!(app.whisper.calls().is_empty());
}

#[tokio::test]
async fn ia_reads_the_transcript_of_earlier_voice_messages() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bot: Uuid = BOT_ID.parse().unwrap();
    let group = app.create_group(&alice, "Famille", &[bot]).await;
    let upload = app.upload_voice(&alice).await;
    let duration = bijsender::media::audio::format_duration(upload["duration_ms"].as_i64().unwrap());
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    app.send_voice(&alice, group, media).await;
    app.whisper.set_response(Ok("On part samedi à 8h.".into()));
    assert!(run_once(&app.state).await.unwrap());
    app.send_text(&alice, group, "@ia on part quand ?").await;
    app.wait_bot_messages(group, 1).await;
    let calls = app.ai.calls();
    let prompt = &calls.last().unwrap().messages[0].content;
    assert!(prompt.contains(&format!("Alice: [vocal {duration}] On part samedi à 8h.")), "{prompt}");
}

#[tokio::test]
async fn the_push_says_voice_message_and_the_transcript_sends_none() {
    let app = TestApp::spawn().await;
    let alice = app.register("Alice").await;
    let bob = app.register("Bob").await;
    let token = app.auth_post(&bob, "/devices/push-token").json(&serde_json::json!({ "apns_token": "tok-bob" })).send().await.unwrap();
    assert_eq!(token.status(), 204);
    let conv = app.create_direct(&alice, bob.user_id).await;
    let upload = app.upload_voice(&alice).await;
    let duration = bijsender::media::audio::format_duration(upload["duration_ms"].as_i64().unwrap());
    let media: Uuid = upload["id"].as_str().unwrap().parse().unwrap();
    app.send_voice(&alice, conv, media).await;
    let sent = app.push.wait_for(1, 2000).await;
    assert_eq!(sent[0].alert.as_ref().unwrap().body, format!("🎤 Message vocal ({duration})"));
    assert!(run_once(&app.state).await.unwrap());
    tokio::time::sleep(std::time::Duration::from_millis(200)).await;
    assert_eq!(app.push.sent().len(), 1, "no new notification when the transcript arrives");
}
