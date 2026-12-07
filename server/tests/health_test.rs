mod common;

use common::TestApp;

#[tokio::test]
async fn health_reports_db_ok() {
    let app = TestApp::spawn().await;
    let resp = app.get("/health").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["status"], "ok");
    assert_eq!(body["db"], "ok");
}

#[tokio::test]
async fn health_reports_build_and_start_time_and_live_needs_nothing() {
    let app = TestApp::spawn().await;
    let body: serde_json::Value = app.get("/health").send().await.unwrap().json().await.unwrap();
    assert_eq!(body["version"], bijsender::health::BUILD_ID);
    let started = body["started_at"].as_str().expect("started_at").to_string();
    time::OffsetDateTime::parse(&started, &time::format_description::well_known::Rfc3339).expect("RFC 3339");

    let resp = app.get("/health/live").send().await.unwrap();
    assert_eq!(resp.status(), 200);
    let live: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(live["status"], "alive");
    assert_eq!(live["version"], bijsender::health::BUILD_ID);
    assert_eq!(live["started_at"], started.as_str());
}

#[tokio::test]
async fn migration_creates_bot_user_and_tables() {
    let app = TestApp::spawn().await;
    let (name, kind): (String, String) =
        sqlx::query_as("SELECT display_name, kind FROM users WHERE id = '00000000-0000-4000-8000-000000000001'")
            .fetch_one(&app.db)
            .await
            .unwrap();
    assert_eq!(name, "ia");
    assert_eq!(kind, "bot");
    for table in ["invites", "devices", "conversations", "members", "messages", "reactions", "media", "events", "ai_requests", "voice_transcripts"] {
        sqlx::query(&format!("SELECT 1 FROM {table} LIMIT 1")).execute(&app.db).await.unwrap();
    }
}

#[tokio::test]
async fn health_reports_transcription_without_changing_status() {
    let app = TestApp::spawn().await;
    let body: serde_json::Value = app.get("/health").send().await.unwrap().json().await.unwrap();
    assert_eq!(body["transcription"], "ok");

    app.whisper.set_healthy(false);
    let body: serde_json::Value = app.get("/health").send().await.unwrap().json().await.unwrap();
    assert_eq!(body["transcription"], "down");
    assert_eq!(body["status"], "ok", "Whisper down does not degrade the server");

    app.whisper.set_enabled(false);
    let body: serde_json::Value = app.get("/health").send().await.unwrap().json().await.unwrap();
    assert_eq!(body["transcription"], "off");
}
