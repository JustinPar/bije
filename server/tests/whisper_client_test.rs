use std::{
    sync::{Arc, Mutex},
    time::Duration,
};

use axum::{
    extract::Multipart,
    http::{HeaderMap, StatusCode},
    routing::{get, post},
    Json, Router,
};
use bijsender::transcription::{whisper::WhisperClient, TranscribeError, Transcriber, TranscriptionHealth};
use serde_json::{json, Value};

#[derive(Clone, Debug, Default)]
struct Seen {
    auth: Option<String>,
    file_len: usize,
    file_type: Option<String>,
    response_format: Option<String>,
}

/// A fake whisper-server behind the gate's paths. Returns the inference URL and what it received.
async fn spawn_fake(status: StatusCode, reply: Value, delay: Duration) -> (String, Arc<Mutex<Vec<Seen>>>) {
    let seen = Arc::new(Mutex::new(Vec::new()));
    let log = seen.clone();
    let app = Router::new()
        .route(
            "/whisper/inference",
            post(move |headers: HeaderMap, mut multipart: Multipart| {
                let log = log.clone();
                let reply = reply.clone();
                async move {
                    let mut s = Seen { auth: headers.get("authorization").and_then(|v| v.to_str().ok()).map(str::to_string), ..Default::default() };
                    while let Some(field) = multipart.next_field().await.unwrap() {
                        let name = field.name().map(str::to_string);
                        match name.as_deref() {
                            Some("file") => {
                                s.file_type = field.content_type().map(str::to_string);
                                s.file_len = field.bytes().await.unwrap().len();
                            }
                            Some("response_format") => s.response_format = Some(field.text().await.unwrap()),
                            _ => {}
                        }
                    }
                    log.lock().unwrap().push(s);
                    tokio::time::sleep(delay).await;
                    (status, Json(reply))
                }
            }),
        )
        .route("/whisper/health", get(|| async { Json(json!({"status": "ok"})) }));
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
    (format!("http://{addr}/whisper/inference"), seen)
}

/// An address where nothing listens.
async fn closed_url() -> String {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    drop(listener);
    format!("http://{addr}/whisper/inference")
}

#[tokio::test]
async fn sends_the_file_with_the_token_and_cleans_the_text() {
    let (url, seen) = spawn_fake(StatusCode::OK, json!({"text": " Bonjour [BLANK_AUDIO]  tout le monde\n"}), Duration::ZERO).await;
    let client = WhisperClient::new(&url, 5, None, Some("secret")).unwrap();
    assert_eq!(client.transcribe(vec![1, 2, 3, 4]).await, Ok("Bonjour tout le monde".to_string()));
    let seen = seen.lock().unwrap()[0].clone();
    assert_eq!(seen.auth.as_deref(), Some("Bearer secret"));
    assert_eq!(seen.file_len, 4);
    assert_eq!(seen.file_type.as_deref(), Some("audio/mp4"));
    assert_eq!(seen.response_format.as_deref(), Some("json"));
}

#[tokio::test]
async fn silence_is_an_empty_text_not_an_error() {
    let (url, _) = spawn_fake(StatusCode::OK, json!({"text": " [BLANK_AUDIO]\n"}), Duration::ZERO).await;
    let client = WhisperClient::new(&url, 5, None, None).unwrap();
    assert_eq!(client.transcribe(vec![0]).await, Ok(String::new()));
}

#[tokio::test]
async fn failures_are_typed() {
    let (url, _) = spawn_fake(StatusCode::OK, json!({"error": "failed to read audio"}), Duration::ZERO).await;
    let client = WhisperClient::new(&url, 5, None, None).unwrap();
    assert!(matches!(client.transcribe(vec![0]).await, Err(TranscribeError::Malformed(m)) if m.contains("failed to read audio")));

    let (url, _) = spawn_fake(StatusCode::BAD_GATEWAY, json!({}), Duration::ZERO).await;
    let client = WhisperClient::new(&url, 5, None, None).unwrap();
    assert_eq!(client.transcribe(vec![0]).await, Err(TranscribeError::Unavailable));

    let (url, _) = spawn_fake(StatusCode::OK, json!({"text": "trop tard"}), Duration::from_secs(3)).await;
    let client = WhisperClient::new(&url, 1, None, None).unwrap();
    assert_eq!(client.transcribe(vec![0]).await, Err(TranscribeError::Timeout));

    let client = WhisperClient::new(&closed_url().await, 5, None, None).unwrap();
    assert_eq!(client.transcribe(vec![0]).await, Err(TranscribeError::Unavailable));
}

#[tokio::test]
async fn health_uses_the_health_path_next_to_inference() {
    let (url, _) = spawn_fake(StatusCode::OK, json!({}), Duration::ZERO).await;
    assert_eq!(WhisperClient::new(&url, 5, None, None).unwrap().health().await, TranscriptionHealth::Ok);
    assert_eq!(WhisperClient::new(&closed_url().await, 5, None, None).unwrap().health().await, TranscriptionHealth::Down);
}
