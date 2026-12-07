//! Own test binary: it installs a global tracing subscriber that captures every log line.
mod common;

use std::{
    io::Write,
    sync::{Arc, Mutex},
};

use common::TestApp;
use serde_json::json;

#[derive(Clone, Default)]
struct Captured(Arc<Mutex<Vec<u8>>>);

impl Write for Captured {
    fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
        self.0.lock().unwrap().extend_from_slice(buf);
        Ok(buf.len())
    }
    fn flush(&mut self) -> std::io::Result<()> {
        Ok(())
    }
}

#[tokio::test]
async fn a_429_on_an_auth_route_logs_the_limiter_key() {
    let logs = Captured::default();
    let writer = logs.clone();
    // Same format as production (main.rs): JSON, filter info.
    tracing_subscriber::fmt()
        .with_env_filter("info")
        .json()
        .with_writer(move || writer.clone())
        .init();

    let app = TestApp::spawn_with(|c| {
        c.auth_rate_burst = 1;
        c.auth_rate_refill_secs = 3600;
    })
    .await;
    let mut statuses = Vec::new();
    for i in 0..2 {
        let resp = app
            .post("/auth/login")
            .header("x-forwarded-for", format!("203.0.113.{i}, 198.51.100.77"))
            .json(&json!({ "display_name": "nobody", "password": "x" }))
            .send()
            .await
            .unwrap();
        statuses.push(resp.status().as_u16());
    }
    assert_eq!(statuses, vec![401, 429]);

    let text = String::from_utf8(logs.0.lock().unwrap().clone()).unwrap();
    let lines: Vec<&str> = text.lines().filter(|l| l.contains("rate_limited key=")).collect();
    assert_eq!(lines.len(), 1, "exactly one rate_limited line expected, logs:\n{text}");
    assert!(lines[0].contains("rate_limited key=198.51.100.77"), "{}", lines[0]);
    assert!(lines[0].contains("\"level\":\"INFO\""), "{}", lines[0]);
}
