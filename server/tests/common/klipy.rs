//! A fake Klipy on 127.0.0.1 for the GIF tests: the API (`/api/v1/{key}/gifs/…`, in Klipy's answer format) and the
//! files (`/files/{name}`, always `ANIMATED_WEBP`). Every request is recorded.
//!
//! Content: trending pages hold `chat-{page}-{1..22}`, page 1 also `lourd` (its `md` announced at 9 MB) and
//! `ailleurs` (files on another host, refused by the server); a search returns `saute-1` for `saute`, else `trouve-{page}-{1..3}`, or nothing
//! for `rien`; `items` knows every slug but `inconnu`; the files of `saute-*` answer a 302 to another host name, those of `html-*` are HTML (a search for `html` lists `html-1`).

use std::{
    collections::HashMap,
    sync::{
        atomic::{AtomicU16, Ordering},
        Arc, Mutex,
    },
};

use axum::{
    body::Bytes,
    extract::{Path, Query, State},
    http::{header, StatusCode},
    response::{IntoResponse, Response},
    routing::{get, post},
    Json, Router,
};
use bijsender::config::{Config, Secret};
use serde_json::{json, Value};

use super::ANIMATED_WEBP;

pub const KEY: &str = "test-klipy-key";
/// A host the server must never download from.
const FOREIGN: &str = "https://evil.invalid";

#[derive(Debug, Clone)]
pub struct Call {
    /// `trending`, `search`, `items`, `share` or `file`.
    pub endpoint: String,
    /// Query parameters; `slug` for `share`, `name` for `file`.
    pub params: HashMap<String, String>,
    /// The JSON body of `share`.
    pub body: Option<Value>,
}

#[derive(Clone)]
struct Shared {
    base: String,
    calls: Arc<Mutex<Vec<Call>>>,
    /// Status of the API answers (200; 429 for a quota). Files always answer.
    status: Arc<AtomicU16>,
}

impl Shared {
    fn record(&self, endpoint: &str, params: HashMap<String, String>, body: Option<Value>) {
        self.calls.lock().unwrap().push(Call { endpoint: endpoint.into(), params, body });
    }
}

/// One GIF in Klipy's format, its files at `{files_base}/files/{slug}-{size}.webp`.
fn item(files_base: &str, slug: &str, md_bytes: u64) -> Value {
    // format_filter=webp: Klipy answers WebP files only.
    let file = |size: &str, width: u32, height: u32, bytes: u64| {
        json!({"webp": {"url": format!("{files_base}/files/{slug}-{size}.webp"), "width": width, "height": height, "size": bytes}})
    };
    json!({
        "id": 4821, "slug": slug, "title": format!("GIF {slug}"), "type": "gif", "tags": ["test"],
        "blur_preview": "data:image/jpeg;base64,AA==",
        "file": {"xs": file("xs", 90, 60, 20_000), "sm": file("sm", 180, 120, 80_000), "md": file("md", 360, 240, md_bytes)},
    })
}

async fn api(State(s): State<Shared>, Path((key, endpoint)): Path<(String, String)>, Query(params): Query<HashMap<String, String>>) -> Response {
    s.record(&endpoint, params.clone(), None);
    if key != KEY {
        return StatusCode::UNAUTHORIZED.into_response();
    }
    let status = s.status.load(Ordering::SeqCst);
    if status != 200 {
        return (StatusCode::from_u16(status).unwrap(), Json(json!({"result": false}))).into_response();
    }
    let page: u32 = params.get("page").and_then(|p| p.parse().ok()).unwrap_or(1);
    let (items, has_next): (Vec<Value>, bool) = match endpoint.as_str() {
        "trending" => {
            let mut items: Vec<Value> = (1..=22).map(|i| item(&s.base, &format!("chat-{page}-{i}"), 500_000)).collect();
            if page == 1 {
                items.push(item(&s.base, "lourd", 9_000_000));
                items.push(item(FOREIGN, "ailleurs", 500_000));
            }
            (items, true)
        }
        "search" if params.get("q").map(String::as_str) == Some("rien") => (vec![], false),
        "search" if params.get("q").map(String::as_str) == Some("saute") => (vec![item(&s.base, "saute-1", 500_000)], false),
        "search" if params.get("q").map(String::as_str) == Some("html") => (vec![item(&s.base, "html-1", 500_000)], false),
        "search" => ((1..=3).map(|i| item(&s.base, &format!("trouve-{page}-{i}"), 500_000)).collect(), true),
        "items" => match params.get("slugs").map(String::as_str) {
            None | Some("inconnu") => (vec![], false),
            Some("ailleurs") => (vec![item(FOREIGN, "ailleurs", 500_000)], false),
            Some(slug) => (vec![item(&s.base, slug, 500_000)], false),
        },
        _ => return StatusCode::NOT_FOUND.into_response(),
    };
    Json(json!({"result": true, "data": {"data": items, "current_page": page, "per_page": 24, "has_next": has_next}})).into_response()
}

async fn share(State(s): State<Shared>, Path((key, slug)): Path<(String, String)>, body: Bytes) -> Response {
    s.record("share", HashMap::from([("slug".to_string(), slug)]), serde_json::from_slice(&body).ok());
    if key != KEY {
        return StatusCode::UNAUTHORIZED.into_response();
    }
    Json(json!({"result": true})).into_response()
}

async fn file(State(s): State<Shared>, Path(name): Path<String>) -> Response {
    s.record("file", HashMap::from([("name".to_string(), name.clone())]), None);
    // `saute-*`: the file moved to another host (here, the same server under another name).
    if name.starts_with("saute") {
        let target = s.base.replace("127.0.0.1", "localhost");
        return (StatusCode::FOUND, [(header::LOCATION, format!("{target}/files/apres-redirection.webp"))]).into_response();
    }
    // `html-*`: a file that is not a WebP at all.
    if name.starts_with("html") {
        return ([(header::CONTENT_TYPE, "image/webp")], "<html><script>alert(1)</script></html>").into_response();
    }
    ([(header::CONTENT_TYPE, "image/webp")], ANIMATED_WEBP).into_response()
}

pub struct FakeKlipy {
    shared: Shared,
}

impl FakeKlipy {
    pub async fn start() -> FakeKlipy {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let shared = Shared { base: format!("http://{addr}"), calls: Arc::default(), status: Arc::new(AtomicU16::new(200)) };
        let app = Router::new()
            .route("/api/v1/{key}/gifs/{endpoint}", get(api))
            .route("/api/v1/{key}/gifs/share/{slug}", post(share))
            .route("/files/{name}", get(file))
            .with_state(shared.clone());
        tokio::spawn(async move { axum::serve(listener, app).await.unwrap() });
        FakeKlipy { shared }
    }

    /// Points the server at this fake: key, API root, file host, plain HTTP on 127.0.0.1.
    pub fn configure(&self, config: &mut Config) {
        config.klipy_api_key = Some(Secret::new(KEY));
        config.klipy_api_url = format!("{}/api/v1", self.shared.base);
        config.klipy_file_host = "127.0.0.1".into();
        config.klipy_allow_private = true;
    }

    pub fn set_status(&self, status: u16) {
        self.shared.status.store(status, Ordering::SeqCst);
    }

    pub fn calls(&self, endpoint: &str) -> Vec<Call> {
        self.shared.calls.lock().unwrap().iter().filter(|c| c.endpoint == endpoint).cloned().collect()
    }

    /// Names of the files downloaded, in order.
    pub fn file_names(&self) -> Vec<String> {
        self.calls("file").into_iter().map(|c| c.params["name"].clone()).collect()
    }
}
