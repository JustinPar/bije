use axum::{routing::post, Json, Router};
use bijsender::ai::{ollama::OllamaProvider, AiMessage, AiProvider, AiRequest, Role};
use serde_json::json;

#[tokio::test]
async fn ollama_ignores_proxy_environment_variables() {
    // A closed port: anything sent to this "proxy" fails to connect.
    let closed = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let dead_proxy = format!("http://{}", closed.local_addr().unwrap());
    drop(closed);
    for var in ["HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"] {
        std::env::set_var(var, &dead_proxy);
    }
    std::env::remove_var("NO_PROXY");
    std::env::remove_var("no_proxy");

    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
    let addr = listener.local_addr().unwrap();
    let router = Router::new().route("/api/chat", post(|| async { Json(json!({ "message": { "content": "direct" } })) }));
    tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });

    let p = OllamaProvider::with_options(&format!("http://{addr}"), "m", 1, 5, 16384, None, None).unwrap();
    let req = AiRequest { system: "sys".into(), messages: vec![AiMessage { role: Role::User, content: "hello".into() }], max_tokens: 10, format: None };
    assert_eq!(p.complete(req).await.unwrap().content, "direct");
}
