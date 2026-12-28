#![allow(dead_code)]

pub mod klipy;

use std::{net::SocketAddr, str::FromStr, sync::Arc};

use bijsender::{app::build_router, config::Config, db, presence::InMemoryPresence, state::AppState};
use sqlx::{
    postgres::{PgConnectOptions, PgPoolOptions},
    ConnectOptions, PgPool,
};
use futures::{SinkExt, StreamExt};
use tokio_tungstenite::{
    tungstenite::{client::IntoClientRequest, Message},
    MaybeTlsStream, WebSocketStream,
};
use tempfile::TempDir;
use tokio::net::TcpListener;

pub struct TestApp {
    pub addr: SocketAddr,
    pub base: String,
    pub http: reqwest::Client,
    pub db: PgPool,
    pub db_name: String,
    pub media_dir: TempDir,
    pub presence: Arc<InMemoryPresence>,
    pub ai: Arc<bijsender::ai::fake::FakeAiProvider>,
    /// Under `state.ai_service`: what « Mon serveur » tries, and the server's AI with `spawn_with_ai_service`.
    pub ai_engine: Arc<bijsender::ai::fake::FakeEngine>,
    pub whisper: Arc<bijsender::transcription::fake::FakeTranscriber>,
    pub push: Arc<bijsender::push::fake::FakePushSender>,
    /// The server's state, to call background jobs (push fan-out) directly in tests.
    pub state: AppState,
    /// Drops the test database when the test ends (last field: dropped after the pool).
    _db_guard: DropDatabase,
}

/// Drops its database on drop. Without it every test left a database behind: thousands on a dev
/// machine (tens of GB) and a CI Postgres that ran out of disk mid-run (#127).
pub struct DropDatabase(pub String);

impl Drop for DropDatabase {
    fn drop(&mut self) {
        let name = std::mem::take(&mut self.0);
        // Drop runs inside the test's runtime, which cannot be blocked on: a plain thread with its own.
        let done = std::thread::spawn(move || {
            let rt = tokio::runtime::Builder::new_current_thread().enable_all().build().unwrap();
            rt.block_on(async {
                let admin = PgConnectOptions::from_str(&admin_url()).expect("TEST_DATABASE_URL");
                if let Ok(mut conn) = admin.connect().await {
                    // FORCE closes the connections the server's background tasks still hold.
                    let _ = sqlx::query(&format!("DROP DATABASE IF EXISTS \"{name}\" WITH (FORCE)")).execute(&mut conn).await;
                }
            });
        });
        let _ = done.join();
    }
}

pub const BOT_ID: &str = "00000000-0000-4000-8000-000000000001";

/// The 2-second test recording (AAC in MP4), see server/tests/fixtures/.
pub const VOICE_M4A: &[u8] = include_bytes!("../fixtures/voice-2s.m4a");

/// A 32×24 animated WebP, 2 frames (red, then blue), lossless, 140 bytes. Made with libwebp 1.4:
/// `img2webp -loop 0 -lossless -d 100 rouge.png bleu.png -o anim-2f.webp` (two plain 32×24 PNG).
pub const ANIMATED_WEBP: &[u8] = include_bytes!("../fixtures/anim-2f.webp");
/// The same red frame alone, a still WebP (`cwebp -quiet -lossless rouge.png -o still.webp`), 36 bytes.
pub const STILL_WEBP: &[u8] = include_bytes!("../fixtures/still.webp");

#[derive(Clone, Debug)]
pub struct Session {
    pub token: String,
    pub user_id: uuid::Uuid,
    pub device_id: uuid::Uuid,
}

fn admin_url() -> String {
    std::env::var("TEST_DATABASE_URL").unwrap_or_else(|_| "postgres://localhost/postgres".to_string())
}

pub async fn create_fresh_database() -> (String, String) {
    let name = format!("bijsender_test_{}", hex::encode(rand::random::<[u8; 6]>()));
    let admin = PgConnectOptions::from_str(&admin_url()).expect("TEST_DATABASE_URL");
    let mut conn = admin.clone().connect().await.expect("connect admin db");
    sqlx::query(&format!("CREATE DATABASE \"{name}\""))
        .execute(&mut conn)
        .await
        .expect("create test database");
    let url = format!("{}/{}", admin_url().trim_end_matches('/').rsplit_once('/').map(|(a, _)| a).unwrap(), name);
    (name, url)
}

impl TestApp {
    /// Uploads `VOICE_M4A` as a voice recording (`purpose=voice`); returns the 201 body.
    pub async fn upload_voice(&self, s: &Session) -> serde_json::Value {
        let part = reqwest::multipart::Part::bytes(VOICE_M4A.to_vec()).file_name("vocal.m4a").mime_str("audio/mp4").unwrap();
        let form = reqwest::multipart::Form::new().text("purpose", "voice").part("file", part);
        let resp = self.auth_post(s, "/media").multipart(form).send().await.unwrap();
        assert_eq!(resp.status(), 201, "upload_voice failed");
        resp.json().await.unwrap()
    }

    /// Posts a voice message with `media_id` (fresh client_id); returns the raw response.
    pub async fn send_voice(&self, s: &Session, conv: uuid::Uuid, media_id: uuid::Uuid) -> reqwest::Response {
        self.auth_post(s, &format!("/conversations/{conv}/messages"))
            .json(&serde_json::json!({ "client_id": uuid::Uuid::new_v4(), "kind": "voice", "media_id": media_id }))
            .send()
            .await
            .unwrap()
    }

    pub async fn ws(&self, s: &Session) -> WsClient {
        let mut req = format!("ws://{}/ws", self.addr).into_client_request().unwrap();
        req.headers_mut().insert("Authorization", format!("Bearer {}", s.token).parse().unwrap());
        let (stream, _) = tokio_tungstenite::connect_async(req).await.expect("ws connect");
        // Give the server a moment to register presence.
        tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        WsClient { stream }
    }
    pub fn presence_is_device_online(&self, device_id: uuid::Uuid) -> bool {
        use bijsender::presence::PresenceStore;
        self.presence.is_device_online(device_id)
    }
    pub async fn spawn() -> TestApp {
        Self::spawn_with(|_| {}).await
    }

    pub async fn spawn_with(customize: impl FnOnce(&mut Config)) -> TestApp {
        Self::spawn_inner(customize, false).await
    }

    /// The real `AiService` answers (over `ai_engine`), instead of the fake `ai`.
    pub async fn spawn_with_ai_service(customize: impl FnOnce(&mut Config)) -> TestApp {
        Self::spawn_inner(customize, true).await
    }

    async fn spawn_inner(customize: impl FnOnce(&mut Config), real_ai: bool) -> TestApp {
        let (db_name, url) = create_fresh_database().await;
        let media_dir = TempDir::new().unwrap();
        let mut config = Config::for_tests(url.clone(), media_dir.path().to_path_buf());
        config.ai_settings_key_path = media_dir.path().join("ai-settings.key");
        customize(&mut config);
        // Small per-test pool: many tests run in parallel against one Postgres server.
        let pool = PgPoolOptions::new().max_connections(5).connect(&url).await.expect("connect test db");
        db::migrate(&pool).await.expect("migrate");
        bijsender::ai::personas::ensure_accounts(&pool).await.expect("persona accounts");
        bijsender::system_user::ensure_account(&pool).await.expect("system account");

        let presence = Arc::new(InMemoryPresence::default());
        let ai = Arc::new(bijsender::ai::fake::FakeAiProvider::new("Réponse de test"));
        let whisper = Arc::new(bijsender::transcription::fake::FakeTranscriber::new("Transcription de test"));
        let push = Arc::new(bijsender::push::fake::FakePushSender::default());
        let link_previews = Arc::new(bijsender::link_preview::Previewer::new(&config));
        let oauth = Arc::new(bijsender::oauth::OAuthState::new(&config));
        let gifs = Arc::new(bijsender::gifs::Gifs::new(&config));
        let web_push_key = bijsender::push::webpush::key_from_config(&config).map(|k| k.public_key());
        let relay = bijsender::push::relay::RelayClient::from_config(&config, pool.clone());
        let config = Arc::new(config);
        let ai_engine = Arc::new(bijsender::ai::fake::FakeEngine::default());
        let ai_service =
            bijsender::ai::service::AiService::load(pool.clone(), config.clone(), ai_engine.clone()).await.expect("ai service");
        let ai_service = Arc::new(ai_service);
        let state = AppState {
            relay,
            db: pool.clone(),
            config,
            presence: presence.clone(),
            media: Arc::new(bijsender::media::LocalMediaStore::new(media_dir.path().to_path_buf())),
            ai: if real_ai { ai_service.clone() } else { ai.clone() },
            ai_service,
            push: push.clone(),
            transcriber: whisper.clone(),
            link_previews,
            oauth,
            gifs,
            asks: Arc::default(),
            web_push_key,
        };
        let router = build_router(state.clone(), &bijsender::tasks::CancellationToken::new());
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        tokio::spawn(async move {
            axum::serve(listener, router.into_make_service_with_connect_info::<SocketAddr>()).await.unwrap();
        });
        TestApp {
            addr,
            base: format!("http://{addr}"),
            http: reqwest::Client::new(),
            db: pool,
            db_name: db_name.clone(),
            media_dir,
            presence,
            ai,
            ai_engine,
            whisper,
            push,
            state,
            _db_guard: DropDatabase(db_name),
        }
    }

    /// Inserts `n` text messages straight into the DB (no events), bodies `{prefix}000`, `{prefix}001`...
    pub async fn seed_messages(&self, conv: uuid::Uuid, author: uuid::Uuid, n: i64, prefix: &str) {
        sqlx::query(
            "WITH s AS (UPDATE conversations SET last_seq = last_seq + $3 WHERE id = $1 RETURNING last_seq)
             INSERT INTO messages (id, conversation_id, seq, author_id, kind, body)
             SELECT gen_random_uuid(), $1, (SELECT last_seq FROM s) - $3 + g, $2, 'text', $4 || lpad((g - 1)::text, 3, '0')
             FROM generate_series(1, $3) g",
        )
        .bind(conv).bind(author).bind(n).bind(prefix)
        .execute(&self.db).await.unwrap();
    }

    /// Polls up to 30 s until the bot has posted at least `n` messages in `conv`.
    /// Returns them oldest first as (body, reply_to_id).
    pub async fn wait_bot_messages(&self, conv: uuid::Uuid, n: usize) -> Vec<(String, Option<uuid::Uuid>)> {
        for _ in 0..1200 {
            let rows: Vec<(String, Option<uuid::Uuid>)> = sqlx::query_as(
                "SELECT body, reply_to_id FROM messages WHERE conversation_id = $1 AND author_id = $2 ORDER BY seq",
            )
            .bind(conv).bind(uuid::Uuid::parse_str(BOT_ID).unwrap())
            .fetch_all(&self.db).await.unwrap();
            if rows.len() >= n { return rows; }
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
        panic!("the bot did not post {n} message(s) within 30 s");
    }

    pub fn url(&self, path: &str) -> String {
        format!("{}{}", self.base, path)
    }

    pub fn get(&self, path: &str) -> reqwest::RequestBuilder {
        self.http.get(self.url(path))
    }

    pub fn post(&self, path: &str) -> reqwest::RequestBuilder {
        self.http.post(self.url(path))
    }

    pub fn put(&self, path: &str) -> reqwest::RequestBuilder {
        self.http.put(self.url(path))
    }

    pub fn patch(&self, path: &str) -> reqwest::RequestBuilder {
        self.http.patch(self.url(path))
    }

    pub fn delete(&self, path: &str) -> reqwest::RequestBuilder {
        self.http.delete(self.url(path))
    }

    /// Signs `name` (password "correct horse") in as the web does; returns the session cookie's token.
    pub async fn web_login(&self, name: &str) -> String {
        let resp = self
            .post("/auth/web/login")
            .json(&serde_json::json!({ "display_name": name, "password": "correct horse", "device_name": "web test" }))
            .send()
            .await
            .unwrap();
        assert_eq!(resp.status(), 200, "web login");
        let header = resp.headers().get("set-cookie").expect("Set-Cookie").to_str().unwrap().to_string();
        header.strip_prefix("bije_session=").unwrap().split(';').next().unwrap().to_string()
    }

    pub fn web_cookie(token: &str) -> String {
        format!("bije_session={token}")
    }

    pub async fn create_invite(&self, uses: i32) -> String {
        bijsender::auth::create_invite(&self.db, None, uses, 7).await.expect("create invite")
    }

    /// Registers `name` with password "correct horse" on a fresh invite.
    pub async fn register(&self, name: &str) -> Session {
        let code = self.create_invite(1).await;
        self.register_with(&code, name).await
    }

    pub async fn register_with(&self, code: &str, name: &str) -> Session {
        let resp = self
            .post("/auth/register")
            .json(&serde_json::json!({ "invite_code": code, "display_name": name, "password": "correct horse", "device_name": "test" }))
            .send()
            .await
            .unwrap();
        assert_eq!(resp.status(), 201, "register {name} failed");
        let body: serde_json::Value = resp.json().await.unwrap();
        Session {
            token: body["token"].as_str().unwrap().to_string(),
            user_id: body["user"]["id"].as_str().unwrap().parse().unwrap(),
            device_id: body["device_id"].as_str().unwrap().parse().unwrap(),
        }
    }

    /// Inserts a media row owned by `owner` directly in SQL.
    pub async fn insert_media(&self, owner: uuid::Uuid) -> uuid::Uuid {
        let id = uuid::Uuid::new_v4();
        sqlx::query("INSERT INTO media (id, owner_id, mime, size, width, height, path, thumb_path) VALUES ($1, $2, 'image/png', 1, 1, 1, 'p', 't')")
            .bind(id)
            .bind(owner)
            .execute(&self.db)
            .await
            .expect("insert media");
        id
    }

    /// Logs `s`'s user in again: a second device for the same user (password "correct horse").
    pub async fn second_device(&self, s: &Session, display_name: &str) -> Session {
        let resp = self.post("/auth/login")
            .json(&serde_json::json!({ "display_name": display_name, "password": "correct horse" }))
            .send().await.unwrap();
        assert_eq!(resp.status(), 200, "login {display_name} failed");
        let body: serde_json::Value = resp.json().await.unwrap();
        Session {
            token: body["token"].as_str().unwrap().into(),
            user_id: s.user_id,
            device_id: body["device_id"].as_str().unwrap().parse().unwrap(),
        }
    }

    pub async fn create_group(&self, admin: &Session, title: &str, member_ids: &[uuid::Uuid]) -> uuid::Uuid {
        let resp = self.auth_post(admin, "/conversations")
            .json(&serde_json::json!({ "kind": "group", "title": title, "member_ids": member_ids }))
            .send().await.unwrap();
        assert_eq!(resp.status(), 201, "create_group failed");
        let body: serde_json::Value = resp.json().await.unwrap();
        body["conversation"]["id"].as_str().unwrap().parse().unwrap()
    }

    /// `PATCH /conversations/{conv}/members/{user}` by an admin: members join groups as admins by default,
    /// tests about rights make one a plain member first.
    pub async fn set_role(&self, admin: &Session, conv: uuid::Uuid, user: uuid::Uuid, role: &str) {
        let resp = self.auth_patch(admin, &format!("/conversations/{conv}/members/{user}"))
            .json(&serde_json::json!({ "role": role }))
            .send().await.unwrap();
        assert_eq!(resp.status(), 204, "set_role failed");
    }

    pub async fn create_direct(&self, me: &Session, other: uuid::Uuid) -> uuid::Uuid {
        let resp = self.auth_post(me, "/conversations")
            .json(&serde_json::json!({ "kind": "direct", "member_ids": [other] }))
            .send().await.unwrap();
        assert!(resp.status() == 201 || resp.status() == 200, "create_direct failed");
        let body: serde_json::Value = resp.json().await.unwrap();
        body["conversation"]["id"].as_str().unwrap().parse().unwrap()
    }

    pub async fn sync_from(&self, s: &Session, since: i64) -> serde_json::Value {
        let resp = self.auth_get(s, &format!("/sync?since={since}")).send().await.unwrap();
        assert_eq!(resp.status(), 200, "sync failed");
        resp.json().await.unwrap()
    }

    /// Current head cursor as seen by this user (does a since=0 sync).
    pub async fn cursor(&self, s: &Session) -> i64 {
        self.sync_from(s, 0).await["cursor"].as_i64().unwrap()
    }

    /// All events after `since`, following has_more.
    pub async fn events_since(&self, s: &Session, mut since: i64) -> Vec<serde_json::Value> {
        let mut out = Vec::new();
        loop {
            let body = self.sync_from(s, since).await;
            out.extend(body["events"].as_array().unwrap().iter().cloned());
            since = body["cursor"].as_i64().unwrap();
            if body["has_more"] != true { break; }
        }
        out
    }

    pub async fn send_text(&self, s: &Session, conv: uuid::Uuid, body: &str) -> serde_json::Value {
        let resp = self.auth_post(s, &format!("/conversations/{conv}/messages"))
            .json(&serde_json::json!({ "client_id": uuid::Uuid::new_v4(), "kind": "text", "body": body }))
            .send().await.unwrap();
        assert_eq!(resp.status(), 201, "send_text failed");
        resp.json().await.unwrap()
    }

    /// Every message of `conv` as `s` sees it (`GET /conversations/{id}/messages`), oldest first.
    pub async fn messages(&self, s: &Session, conv: uuid::Uuid) -> Vec<serde_json::Value> {
        let resp = self.auth_get(s, &format!("/conversations/{conv}/messages?before=1000000&limit=100")).send().await.unwrap();
        assert_eq!(resp.status(), 200, "history failed");
        let body: serde_json::Value = resp.json().await.unwrap();
        body["messages"].as_array().unwrap().clone()
    }

    /// A client that does not follow redirects: the OAuth flow answers with them.
    pub fn no_redirect(&self) -> reqwest::Client {
        reqwest::Client::builder().redirect(reqwest::redirect::Policy::none()).build().unwrap()
    }

    /// An AI agent of `s`'s user, straight in SQL (no OAuth flow): returns its access token.
    pub async fn agent_token(&self, s: &Session, write: bool) -> String {
        let token = bijsender::oauth::new_secret(bijsender::oauth::ACCESS_PREFIX);
        let scopes = if write { "bije.read bije.write" } else { "bije.read" };
        sqlx::query(
            "INSERT INTO devices (id, user_id, name, session_token_hash, kind, oauth_client_id, scopes,
                                  access_expires_at, refresh_token_hash, refresh_expires_at)
             VALUES ($1, $2, 'Agent IA · Test', $3, 'agent', 'bije_cl_test', $4, now() + interval '1 hour', $5, now() + interval '90 days')",
        )
        .bind(uuid::Uuid::new_v4())
        .bind(s.user_id)
        .bind(bijsender::auth::hash_token(&token))
        .bind(scopes)
        .bind(bijsender::auth::hash_token(&bijsender::oauth::new_secret(bijsender::oauth::REFRESH_PREFIX)))
        .execute(&self.db)
        .await
        .expect("insert agent");
        token
    }

    /// `POST /mcp` as a legacy client (no version header): (status, body or Null when empty).
    pub async fn mcp(&self, token: &str, body: serde_json::Value) -> (u16, serde_json::Value) {
        let resp = self.post("/mcp").bearer_auth(token).json(&body).send().await.unwrap();
        let status = resp.status().as_u16();
        let text = resp.text().await.unwrap();
        (status, if text.is_empty() { serde_json::Value::Null } else { serde_json::from_str(&text).unwrap() })
    }

    /// Calls a tool (legacy era) and returns `(isError, the parsed JSON text or the error text)`.
    pub async fn mcp_tool(&self, token: &str, name: &str, args: serde_json::Value) -> (bool, serde_json::Value) {
        let (status, body) = self
            .mcp(token, serde_json::json!({ "jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": { "name": name, "arguments": args } }))
            .await;
        assert_eq!(status, 200, "tools/call {name}: {body}");
        let result = &body["result"];
        let text = result["content"][0]["text"].as_str().unwrap_or_else(|| panic!("no text content: {body}"));
        let is_error = result["isError"] == true;
        let value = if is_error { serde_json::Value::String(text.to_string()) } else { serde_json::from_str(text).unwrap() };
        (is_error, value)
    }

    /// Like `mcp_tool`, for a call that must succeed.
    pub async fn tool_ok(&self, token: &str, name: &str, args: serde_json::Value) -> serde_json::Value {
        let (is_error, value) = self.mcp_tool(token, name, args).await;
        assert!(!is_error, "{name} failed: {value}");
        value
    }

    /// Switches the AI memory of `conv` on in SQL (no system line, no backfill), its cursor at `seq`.
    pub async fn enable_memory(&self, conv: uuid::Uuid, seq: i64) {
        sqlx::query("UPDATE conversations SET ai_memory_enabled = true, ai_memory_seq = $2, ai_memory_updated_at = now() WHERE id = $1")
            .bind(conv).bind(seq).execute(&self.db).await.unwrap();
    }

    /// Inserts a memory line in SQL; returns its id.
    pub async fn insert_memory(&self, conv: uuid::Uuid, category: &str, subject: Option<uuid::Uuid>, text: &str, sources: &[i64]) -> uuid::Uuid {
        let id = uuid::Uuid::new_v4();
        sqlx::query("INSERT INTO ai_memories (id, conversation_id, category, subject_user_id, text, source_seqs) VALUES ($1, $2, $3, $4, $5, $6)")
            .bind(id).bind(conv).bind(category).bind(subject).bind(text).bind(sources)
            .execute(&self.db).await.unwrap();
        id
    }

    /// Every memory line of `conv` as `(category, text, sources, needs_review)`, by text.
    pub async fn memory_rows(&self, conv: uuid::Uuid) -> Vec<(String, String, Vec<i64>, bool)> {
        sqlx::query_as("SELECT category, text, source_seqs, needs_review FROM ai_memories WHERE conversation_id = $1 ORDER BY text")
            .bind(conv).fetch_all(&self.db).await.unwrap()
    }

    /// `ai_memory_seq` of `conv`.
    pub async fn memory_seq(&self, conv: uuid::Uuid) -> i64 {
        sqlx::query_scalar("SELECT ai_memory_seq FROM conversations WHERE id = $1").bind(conv).fetch_one(&self.db).await.unwrap()
    }

    /// Tasks alive on this test's own runtime (`#[tokio::test]` gives each test one), server tasks included.
    pub fn alive_tasks() -> usize {
        tokio::runtime::Handle::current().metrics().num_alive_tasks()
    }

    /// Waits until the tasks of this test's runtime are back to `baseline` (taken before the action): what the action
    /// spawned has run to its end. A per-test signal, unlike the process-wide `tasks::in_flight()`.
    pub async fn tasks_back_to(&self, baseline: usize) {
        self.eventually("the spawned tasks finished", || async move { Self::alive_tasks() <= baseline }).await;
    }

    /// Polls up to 30 s until `check` holds (a slow CI runner; a passing check returns at once).
    pub async fn eventually<F, Fut>(&self, what: &str, mut check: F)
    where
        F: FnMut() -> Fut,
        Fut: std::future::Future<Output = bool>,
    {
        for _ in 0..1200 {
            if check().await {
                return;
            }
            tokio::time::sleep(std::time::Duration::from_millis(25)).await;
        }
        panic!("{what}: still false after 30 s");
    }

    pub fn auth_get(&self, s: &Session, path: &str) -> reqwest::RequestBuilder { self.get(path).bearer_auth(&s.token) }
    pub fn auth_post(&self, s: &Session, path: &str) -> reqwest::RequestBuilder { self.post(path).bearer_auth(&s.token) }
    pub fn auth_put(&self, s: &Session, path: &str) -> reqwest::RequestBuilder { self.put(path).bearer_auth(&s.token) }
    pub fn auth_patch(&self, s: &Session, path: &str) -> reqwest::RequestBuilder { self.patch(path).bearer_auth(&s.token) }
    pub fn auth_delete(&self, s: &Session, path: &str) -> reqwest::RequestBuilder { self.delete(path).bearer_auth(&s.token) }
}

/// Assert an error body `{ error: { code } }` and the status.
pub async fn assert_error(resp: reqwest::Response, status: u16, code: &str) {
    assert_eq!(resp.status().as_u16(), status, "unexpected status");
    let body: serde_json::Value = resp.json().await.unwrap();
    assert_eq!(body["error"]["code"], code, "unexpected error code, body = {body}");
}

pub struct WsClient {
    pub stream: WebSocketStream<MaybeTlsStream<tokio::net::TcpStream>>,
}

impl WsClient {
    pub async fn send_json(&mut self, v: serde_json::Value) {
        self.stream.send(Message::Text(v.to_string().into())).await.unwrap();
    }

    pub async fn send_raw(&mut self, text: &str) {
        self.stream.send(Message::Text(text.to_string().into())).await.unwrap();
    }

    /// Next JSON text frame within `ms`, or None on timeout/close.
    pub async fn next_json(&mut self, ms: u64) -> Option<serde_json::Value> {
        let deadline = tokio::time::Instant::now() + std::time::Duration::from_millis(ms);
        loop {
            let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
            match tokio::time::timeout(remaining, self.stream.next()).await {
                Ok(Some(Ok(Message::Text(t)))) => return Some(serde_json::from_str(t.as_str()).unwrap()),
                Ok(Some(Ok(_))) => continue,
                _ => return None,
            }
        }
    }

    /// Skips frames until one of the given type arrives. Panics after `ms`.
    pub async fn expect_type(&mut self, kind: &str, ms: u64) -> serde_json::Value {
        let deadline = tokio::time::Instant::now() + std::time::Duration::from_millis(ms);
        loop {
            let remaining = deadline.saturating_duration_since(tokio::time::Instant::now()).as_millis() as u64;
            match self.next_json(remaining).await {
                Some(v) if v["type"] == kind => return v,
                Some(_) => continue,
                None => panic!("no `{kind}` frame within {ms} ms"),
            }
        }
    }

    /// Asserts that no frame of this type arrives within `ms`.
    pub async fn expect_no_type(&mut self, kind: &str, ms: u64) {
        let deadline = tokio::time::Instant::now() + std::time::Duration::from_millis(ms);
        loop {
            let remaining = deadline.saturating_duration_since(tokio::time::Instant::now()).as_millis() as u64;
            if remaining == 0 { return; }
            match self.next_json(remaining).await {
                Some(v) if v["type"] == kind => panic!("unexpected `{kind}` frame: {v}"),
                Some(_) => continue,
                None => return,
            }
        }
    }

    pub async fn close(mut self) {
        let _ = self.stream.close(None).await;
    }
}

/// Sets the duration of `mvhd` and `mdhd` (version 0 in the m4a fixtures) to `secs`.
pub fn with_duration_secs(bytes: &[u8], secs: u32) -> Vec<u8> {
    let mut out = bytes.to_vec();
    for kind in [b"mvhd", b"mdhd"] {
        let payload = out.windows(4).position(|w| w == kind).unwrap() + 4;
        assert_eq!(out[payload], 0, "fixture boxes are version 0");
        let scale = u32::from_be_bytes(out[payload + 12..payload + 16].try_into().unwrap());
        out[payload + 16..payload + 20].copy_from_slice(&(scale * secs).to_be_bytes());
    }
    out
}
