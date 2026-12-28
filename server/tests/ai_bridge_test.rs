//! The server with the real Node process (`ai/dist/bridge.mjs`) against providers played by local HTTP servers. What
//! each provider is sent, and each of its errors, is tested on the Node side (`ai/test/`).
//!
//! Build the program first: `cd ai && npm ci && npm run build`.
mod common;

use std::{
    path::PathBuf,
    sync::{Arc, Mutex},
    time::{Duration, Instant},
};

use axum::{
    http::{header::AUTHORIZATION, HeaderMap, StatusCode},
    routing::{get, post},
    Json, Router,
};
use bijsender::ai::{
    bridge::{Bridge, Engine, FailureKind, ModelConfig, Tools},
    catalog::Provider,
    AiMessage, AiRequest, Role,
};
use bijsender::config::Secret;
use serde_json::{json, Value};

fn bridge() -> Bridge {
    let dir = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../ai/dist");
    assert!(dir.join("bridge.mjs").is_file(), "build the AI process first: cd ai && npm ci && npm run build");
    Bridge::new("node".into(), Some(dir))
}

async fn serve(router: Router) -> String {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
    format!("http://{addr}")
}

fn ollama(url: &str) -> ModelConfig {
    ModelConfig {
        provider: Provider::Ollama,
        model: "gemma4:31b".into(),
        api_key: Some(Secret::new("t0k3n")),
        base_url: Some(url.into()),
        proxy: None,
        num_ctx: 16384,
    }
}

fn request() -> AiRequest {
    AiRequest { system: "sys".into(), messages: vec![AiMessage { role: Role::User, content: "bonjour".into() }], max_tokens: 50, ..Default::default() }
}

/// The production set-up: Ollama behind a gate that wants the bearer token and lets two routes through, with the
/// shared host's proxy variables around (they are for others).
#[tokio::test]
async fn ollama_answers_as_before_through_its_gate() {
    // Read when the process starts, like in production.
    for var in ["HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"] {
        std::env::set_var(var, "http://127.0.0.1:9");
    }
    let seen = Arc::new(Mutex::new(Vec::<Value>::new()));
    let bodies = seen.clone();
    let allowed = |h: &HeaderMap| h.get(AUTHORIZATION).is_some_and(|v| v == "Bearer t0k3n");
    let url = serve(
        Router::new()
            .route("/api/chat", post(move |headers: HeaderMap, Json(body): Json<Value>| async move {
                if !allowed(&headers) {
                    return Err(StatusCode::UNAUTHORIZED);
                }
                bodies.lock().unwrap().push(body);
                Ok(Json(json!({
                    "model": "gemma4:31b", "created_at": "2026-12-28T10:00:00Z",
                    "message": { "role": "assistant", "content": "  Salut  " }, "done": true, "done_reason": "stop",
                    "prompt_eval_count": 12, "eval_count": 5,
                })))
            }))
            .route("/api/tags", get(move |headers: HeaderMap| async move {
                if allowed(&headers) { Ok(Json(json!({ "models": [] }))) } else { Err(StatusCode::UNAUTHORIZED) }
            })),
    )
    .await;
    let bridge = bridge();
    let config = ollama(&url);
    let answer = bridge.generate(&config, &request(), None, false).await.unwrap();
    assert_eq!((answer.text.as_str(), answer.input_tokens, answer.output_tokens), ("Salut", 12, 5));
    assert!(bridge.reachable(&config).await.unwrap());
    let format = json!({ "type": "object", "properties": { "a": { "type": "string" } } });
    bridge.generate(&config, &AiRequest { format: Some(format.clone()), ..request() }, None, false).await.unwrap();
    {
        let seen = seen.lock().unwrap();
        let body = &seen[0];
        assert_eq!((&body["model"], &body["stream"], &body["think"], &body["keep_alive"]), (&json!("gemma4:31b"), &json!(false), &json!(false), &json!("30m")));
        assert_eq!((&body["options"]["num_predict"], &body["options"]["num_ctx"]), (&json!(50), &json!(16384)));
        assert_eq!((&body["messages"][0]["content"], &body["messages"][1]["content"]), (&json!("sys"), &json!("bonjour")));
        assert!(body.get("format").is_none());
        assert_eq!(seen[1]["format"], format);
    }

    let wrong = ModelConfig { api_key: Some(Secret::new("wrong")), ..config };
    let refused = bridge.generate(&wrong, &request(), None, false).await.unwrap_err();
    assert_eq!((refused.kind, refused.status, refused.detail), (FailureKind::Auth, Some(401), None));
    assert!(!bridge.reachable(&wrong).await.unwrap());
}

#[tokio::test]
async fn a_closed_port_is_unreachable_and_a_call_given_up_frees_the_process() {
    let closed = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}", closed.local_addr().unwrap());
    drop(closed);
    let bridge = bridge();
    let failure = bridge.generate(&ollama(&url), &request(), None, false).await.unwrap_err();
    assert_eq!(failure.kind, FailureKind::Unreachable);
    assert!(!bridge.reachable(&ollama(&url)).await.unwrap());

    // The provider sees the connection close when the server stops waiting.
    let gone = Arc::new(Mutex::new(false));
    struct Noticed(Arc<Mutex<bool>>);
    impl Drop for Noticed {
        fn drop(&mut self) {
            *self.0.lock().unwrap() = true;
        }
    }
    let flag = gone.clone();
    let slow = serve(Router::new().route("/api/chat", post(move || {
        let noticed = Noticed(flag.clone());
        async move {
            let _noticed = noticed;
            tokio::time::sleep(Duration::from_secs(30)).await;
            ""
        }
    })))
    .await;
    let given_up = tokio::time::timeout(Duration::from_millis(500), bridge.generate(&ollama(&slow), &request(), None, false)).await;
    assert!(given_up.is_err());
    let start = Instant::now();
    while !*gone.lock().unwrap() {
        assert!(start.elapsed() < Duration::from_secs(5), "the call to the model went on");
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
}

/// An OpenAI-compatible server that takes no tools still answers, and one out of credit says so.
#[tokio::test]
async fn a_compatible_server_answers_and_its_errors_are_named() {
    let answer = json!({
        "id": "1", "object": "chat.completion", "created": 1, "model": "m",
        "choices": [{ "index": 0, "message": { "role": "assistant", "content": "ok" }, "finish_reason": "stop" }],
        "usage": { "prompt_tokens": 3, "completion_tokens": 1, "total_tokens": 4 },
    });
    let url = serve(
        Router::new()
            .route("/v1/chat/completions", post(move || async move { Json(answer) }))
            .route("/poor/chat/completions", post(|| async {
                (StatusCode::PAYMENT_REQUIRED, Json(json!({ "error": { "message": "Insufficient credits", "code": "insufficient_quota" } })))
            })),
    )
    .await;
    let bridge = bridge();
    let at = |path: &str| ModelConfig { provider: Provider::OpenaiCompatible, model: "m".into(), base_url: Some(format!("{url}/{path}")), ..ollama("") };
    let tools = Tools { web: true, code: false, notice: "Tu peux lire une page.".into() };
    assert_eq!(bridge.generate(&at("v1"), &request(), Some(&tools), false).await.unwrap().text, "ok");
    let failure = bridge.generate(&at("poor"), &request(), None, true).await.unwrap_err();
    assert_eq!((failure.kind, failure.status), (FailureKind::Quota, Some(402)));
    assert!(failure.detail.unwrap().contains("Insufficient credits"));
}
