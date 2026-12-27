use std::sync::OnceLock;

use axum::{extract::State, http::StatusCode, Json};
use serde::Serialize;
use time::{format_description::well_known::Rfc3339, OffsetDateTime};

use crate::state::AppState;

/// Build identifier baked in by `deploy/build.sh` (`git rev-parse --short=12 HEAD`), `dev` otherwise.
pub const BUILD_ID: &str = match option_env!("BIJE_BUILD_ID") {
    Some(v) => v,
    None => "dev",
};

static STARTED_AT: OnceLock<String> = OnceLock::new();

/// Start time of this process, RFC 3339. `main` calls it once at boot; `deploy.sh` compares it
/// before and after a restart to tell the new process from the old one.
pub fn started_at() -> &'static str {
    STARTED_AT.get_or_init(|| OffsetDateTime::now_utc().format(&Rfc3339).unwrap_or_default())
}

/// The server's state.
#[derive(Serialize, utoipa::ToSchema)]
pub struct Health {
    /// `ok`, `degraded` (the AI is down: messaging still works) or `down` (the database is).
    pub status: &'static str,
    /// `ok` or `down`.
    pub db: &'static str,
    /// `ok`, `down` or `disabled`.
    pub ai: &'static str,
    /// Transcription of voice messages: `ok`, `down` or `off`.
    pub transcription: &'static str,
    /// Build id of the server.
    pub version: &'static str,
    /// When this process started, RFC 3339.
    pub started_at: &'static str,
    /// Bytes of stored media at the last daily measure; null right after a start.
    #[schema(required = true)]
    pub media_bytes: Option<u64>,
    /// Notifications to the iPhone, Mac and Android apps: `relay` (through the push relay, sealed; devices without a
    /// `push_key` still directly if the server has its own keys), `direct` (only the server's own APNs or FCM keys) or
    /// `off`.
    pub push: &'static str,
}

/// `Health::push`.
pub fn push_mode(state: &AppState) -> &'static str {
    if state.relay.is_some() {
        "relay"
    } else if state.config.apns.is_some() || state.config.fcm_service_account.is_some() {
        "direct"
    } else {
        "off"
    }
}

/// The process answers.
#[derive(Serialize, utoipa::ToSchema)]
pub struct Liveness {
    /// Always `alive`.
    pub status: &'static str,
    pub version: &'static str,
    pub started_at: &'static str,
}

#[utoipa::path(
    get,
    path = "/health",
    operation_id = "getHealth",
    tag = "Health",
    summary = r#"Server state"#,
    description = r#"Database, AI and transcription. 503 when the database is down; the AI being down gives `degraded` with a 200: messaging works without it."#,
    responses(
        (status = 200, description = r#"The server runs."#, body = crate::health::Health),
        (status = 503, description = r#"The database is down (`status: down`)."#, body = crate::health::Health),
    ),
    security(()),
)]
pub async fn health(State(state): State<AppState>) -> (StatusCode, Json<Health>) {
    let db_ok = sqlx::query_scalar::<_, i32>("SELECT 1").fetch_one(&state.db).await.is_ok();
    let (ai, transcription) = tokio::join!(state.ai.health(), state.transcriber.health());
    let status = if db_ok { StatusCode::OK } else { StatusCode::SERVICE_UNAVAILABLE };
    // The AI being down does not make the server unhealthy: messaging still works.
    let overall = if !db_ok { "down" } else if ai == crate::ai::AiHealth::Down { "degraded" } else { "ok" };
    let body = Health {
        status: overall,
        db: if db_ok { "ok" } else { "down" },
        ai: ai.as_str(),
        transcription: transcription.as_str(),
        version: BUILD_ID,
        started_at: started_at(),
        // Size of `media/` at the last daily measure (#147), null right after a start.
        media_bytes: crate::media::retention::media_bytes(),
        push: push_mode(&state),
    };
    (status, Json(body))
}

/// Liveness only: no database, no AI. Used by the alwaysdata Service monitoring command.
#[utoipa::path(
    get,
    path = "/health/live",
    operation_id = "getLiveness",
    tag = "Health",
    summary = r#"The process answers"#,
    description = r#"Answers while the process runs, without touching the database or the AI."#,
    responses(
        (status = 200, description = r#"Alive."#, body = crate::health::Liveness),
    ),
    security(()),
)]
pub async fn live() -> Json<Liveness> {
    Json(Liveness { status: "alive", version: BUILD_ID, started_at: started_at() })
}
