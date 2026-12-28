//! « L'IA » of « Mon serveur »: the administrator chooses the provider, its model and its key, and tries them. The key
//! goes in, never out.

use std::time::Instant;

use axum::{extract::State, Json};
use serde::{Deserialize, Serialize};
use serde_json::json;
use time::OffsetDateTime;

use super::{
    bridge::FailureKind,
    catalog::{self, Provider, Service, Web},
    service::{AiService, Settings},
};
use crate::{
    auth::extractor::AuthUser,
    config::Secret,
    dto::double_option,
    error::{AppError, AppResult},
    events::{self, EventType},
    server_info::require_server_admin,
    state::AppState,
};

const MAX_MODEL_CHARS: usize = 200;
const MAX_KEY_CHARS: usize = 500;
const MAX_URL_CHARS: usize = 300;

/// The company the AI's requests go to.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
pub struct AiServiceDto {
    /// What `ai_cloud_provider` of a group must equal: `anthropic`, `openai`, `google`, `mistral`, `openrouter`,
    /// `gateway`, `ollama-cloud`, or `openai-compatible:<host>`.
    pub id: String,
    /// « Anthropic », or the host of an OpenAI-compatible server.
    pub name: String,
}

impl From<Service> for AiServiceDto {
    fn from(s: Service) -> Self {
        Self { id: s.id, name: s.name }
    }
}

/// A provider « Mon serveur » offers.
#[derive(Serialize, utoipa::ToSchema)]
pub struct AiProviderDto {
    pub id: &'static str,
    pub name: &'static str,
    /// Refused without a key; else the key is optional.
    pub needs_key: bool,
    /// `base_url` is asked for.
    pub needs_url: bool,
    /// `search`: searches the internet; `pages`: only reads the pages whose link is in the conversation.
    pub web: &'static str,
    /// Runs code in the provider's own sandbox.
    pub code: bool,
    /// Suggested models, the default first; any other id is accepted.
    pub models: &'static [&'static str],
}

/// The last failed call, until one works or the settings change.
#[derive(Serialize, utoipa::ToSchema)]
pub struct AiFailureDto {
    pub kind: FailureKind,
    /// The provider's HTTP status.
    #[schema(required = true)]
    pub status: Option<u16>,
    #[serde(with = "time::serde::rfc3339")]
    pub at: OffsetDateTime,
}

/// Calls to an outside service; those of a self-hosted model are not counted.
#[derive(Serialize, utoipa::ToSchema)]
pub struct AiUsageDto {
    /// Calls since midnight UTC.
    pub today: i64,
    /// `AI_DAILY_REQUESTS`; `null`: no limit.
    #[schema(required = true)]
    pub daily_limit: Option<i64>,
    /// The last 30 days, today included.
    pub month: i64,
    pub month_input_tokens: i64,
    pub month_output_tokens: i64,
}

/// The server's AI, for its administrator. Never the key.
#[derive(Serialize, utoipa::ToSchema)]
pub struct AiSettingsDto {
    /// True: chosen here; false: from the server's variables (`AI_PROVIDER`…).
    pub saved: bool,
    /// One of `providers`, or `none`.
    pub provider: &'static str,
    pub model: String,
    #[schema(required = true)]
    pub base_url: Option<String>,
    pub has_key: bool,
    /// The saved key cannot be read any more (the server's own key file changed): enter it again.
    pub key_lost: bool,
    pub web: bool,
    pub code: bool,
    /// The company that reads the requests; `null`: a self-hosted model, or no AI.
    #[schema(required = true)]
    pub service: Option<AiServiceDto>,
    #[schema(required = true)]
    pub last_failure: Option<AiFailureDto>,
    pub usage: AiUsageDto,
    pub providers: Vec<AiProviderDto>,
}

#[derive(Deserialize, utoipa::ToSchema)]
pub struct AiSettingsReq {
    /// One of `providers` of `GET /server/ai`, or `none` for no AI.
    pub provider: String,
    /// The provider's id of the model, 1 to 200 characters; ignored with `none`.
    #[serde(default)]
    pub model: String,
    /// For `ollama` and `openai-compatible` only: `https://…`, or `http://…` on a private network.
    #[serde(default)]
    pub base_url: Option<String>,
    /// Absent: the current key, if neither the provider nor the address changes. `null`: none.
    #[serde(default, deserialize_with = "double_option")]
    #[schema(value_type = Option<String>)]
    pub api_key: Option<Option<String>>,
    /// @ia may search the internet or read pages.
    pub web: bool,
    /// @ia may run code, where the provider has a sandbox.
    pub code: bool,
}

/// What a try gave.
#[derive(Serialize, utoipa::ToSchema)]
pub struct AiTestDto {
    pub ok: bool,
    /// Why it failed; `null` when `ok`.
    #[schema(required = true)]
    pub kind: Option<FailureKind>,
    /// The provider's HTTP status.
    #[schema(required = true)]
    pub status: Option<u16>,
    /// The provider's own words, or what is missing on the server.
    #[schema(required = true)]
    pub detail: Option<String>,
    pub duration_ms: i64,
    /// The internet and code were accepted: a model may refuse them.
    pub web: bool,
    pub code: bool,
}

/// `req` as settings, with the current key when it says nothing of it and it is still for the same use.
fn parse(req: AiSettingsReq, current: &Settings) -> AppResult<Settings> {
    if req.provider == "none" {
        return Ok(Settings { web: req.web, code: req.code, ..Settings::off() });
    }
    let provider = Provider::by_id(&req.provider).ok_or_else(|| AppError::bad_request("unknown provider"))?;
    let model = req.model.trim().to_string();
    if model.is_empty() || model.chars().count() > MAX_MODEL_CHARS || model.chars().any(|c| c.is_control() || c.is_whitespace()) {
        return Err(AppError::bad_request(format!("model must be 1 to {MAX_MODEL_CHARS} characters, without spaces")));
    }
    let base_url = match (provider.needs_url(), req.base_url.as_deref().map(str::trim).filter(|u| !u.is_empty())) {
        (true, Some(url)) => Some(parse_url(url)?),
        (true, None) => return Err(AppError::bad_request("base_url is required for this provider")),
        (false, Some(_)) => return Err(AppError::bad_request("base_url is only for ollama and openai-compatible")),
        (false, None) => None,
    };
    let mut settings = Settings { provider: Some(provider), model, base_url, api_key: None, web: req.web, code: req.code, key_lost: false };
    settings.api_key = match req.api_key {
        Some(key) => key.as_deref().map(str::trim).filter(|k| !k.is_empty()).map(parse_key).transpose()?,
        // Never sent to another address than the one it was given for.
        None if settings.key_use() == current.key_use() && !current.key_lost => current.api_key.clone(),
        None if current.api_key.is_some() || current.key_lost => {
            return Err(AppError::bad_request("api_key is required: the provider or its address changed, or the saved key is lost"));
        }
        None => None,
    };
    if provider.needs_key() && settings.api_key.is_none() {
        return Err(AppError::bad_request("api_key is required for this provider"));
    }
    Ok(settings)
}

fn parse_key(key: &str) -> AppResult<Secret> {
    // Goes into an HTTP header.
    if key.len() > MAX_KEY_CHARS || !key.chars().all(|c| c.is_ascii_graphic()) {
        return Err(AppError::bad_request(format!("api_key must be at most {MAX_KEY_CHARS} characters, without spaces")));
    }
    Ok(Secret::new(key))
}

fn parse_url(url: &str) -> AppResult<String> {
    let bad = |why: &str| AppError::bad_request(format!("base_url {why}"));
    let parsed = reqwest::Url::parse(url).map_err(|_| bad("is not a valid address"))?;
    let host = catalog::host(url).ok_or_else(|| bad("is not a valid address"))?;
    if url.chars().count() > MAX_URL_CHARS || !parsed.username().is_empty() || parsed.password().is_some() || parsed.query().is_some() || parsed.fragment().is_some() {
        return Err(bad("must be a plain address, without a password nor parameters"));
    }
    match parsed.scheme() {
        "https" => {}
        "http" if catalog::is_private_host(&host) => {}
        // The messages and the key would travel in clear.
        "http" => return Err(bad("must use https outside a private network")),
        _ => return Err(bad("must start with https:// or http://")),
    }
    Ok(parsed.as_str().trim_end_matches('/').to_string())
}

fn providers() -> Vec<AiProviderDto> {
    Provider::ALL
        .into_iter()
        .map(|p| AiProviderDto {
            id: p.id(),
            name: p.name(),
            needs_key: p.needs_key(),
            needs_url: p.needs_url(),
            web: match p.web() {
                Web::Search => "search",
                Web::Pages => "pages",
            },
            code: p.code(),
            models: p.models(),
        })
        .collect()
}

async fn dto(ai: &AiService) -> AppResult<AiSettingsDto> {
    let usage = ai.usage().await?;
    let active = ai.active();
    let s = &active.settings;
    Ok(AiSettingsDto {
        saved: active.saved,
        provider: s.provider.map_or("none", Provider::id),
        model: s.model.clone(),
        base_url: s.base_url.clone(),
        has_key: s.api_key.is_some(),
        key_lost: s.key_lost,
        web: s.web,
        code: s.code,
        service: s.service().map(Into::into),
        last_failure: ai.last_failure().map(|f| AiFailureDto { kind: f.kind, status: f.status, at: f.at }),
        usage: AiUsageDto {
            today: usage.today,
            daily_limit: Some(ai.daily_limit()).filter(|l| *l > 0),
            month: usage.month,
            month_input_tokens: usage.month_input_tokens,
            month_output_tokens: usage.month_output_tokens,
        },
        providers: providers(),
    })
}

/// Saves, switches, and tells every app (`ai_service` of `GET /server/info` may change). `edit` gives the new settings
/// from the current ones; None: the environment's.
async fn change(state: AppState, edit: impl FnOnce(&Settings) -> AppResult<Option<Settings>> + Send + 'static) -> AppResult<Json<AiSettingsDto>> {
    // To the end even if the client leaves: the database and the settings in use never differ.
    let task = tokio::spawn(async move {
        let ai = &state.ai_service;
        let _one_at_a_time = ai.changing.lock().await;
        let settings = edit(&ai.active().settings)?;
        let mut tx = events::begin(&state.db).await?;
        ai.store(&mut tx, settings.as_ref()).await?;
        events::emit(&mut tx, None, EventType::ServerUpdated, &json!({})).await?;
        tx.commit().await?;
        ai.switch(settings)?;
        events::poke_everyone(&state);
        Ok(Json(dto(ai).await?))
    });
    task.await.map_err(AppError::internal)?
}

#[utoipa::path(
    get,
    path = "/server/ai",
    operation_id = "getServerAi",
    tag = "Server",
    summary = r#"The server's AI"#,
    description = r#"For the server's administrator, in « Mon serveur »: which provider and model answer @ia, the summaries, the translations and everything else the AI does, with the providers offered. Never the key: only whether there is one."#,
    responses(
        (status = 200, description = r#"The settings in use."#, body = crate::ai::settings::AiSettingsDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`: not the server's administrator."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn get_ai(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<AiSettingsDto>> {
    require_server_admin(&state.db, auth.user_id).await?;
    Ok(Json(dto(&state.ai_service).await?))
}

#[utoipa::path(
    put,
    path = "/server/ai",
    operation_id = "setServerAi",
    tag = "Server",
    summary = r#"Choose the server's AI"#,
    description = r#"For the server's administrator. Replaces the server's variables (`AI_PROVIDER`…) from the next call on, without a restart. The key is stored encrypted and never given back; without `api_key`, the current one is kept as long as neither the provider nor the address changes. Try first with `POST /server/ai/test`. An outside service reads a group only once one of its admins allows it (`ai_cloud_provider` of `PATCH /conversations/{id}`), and never a direct conversation. Emits `server.updated` for everyone."#,
    responses(
        (status = 200, description = r#"The settings in use."#, body = crate::ai::settings::AiSettingsDto),
        (status = 400, description = r#"`bad_request`: unknown provider, missing key, model or address, an address in `http` outside a private network."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`: not the server's administrator."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn set_ai(State(state): State<AppState>, auth: AuthUser, Json(req): Json<AiSettingsReq>) -> AppResult<Json<AiSettingsDto>> {
    require_server_admin(&state.db, auth.user_id).await?;
    change(state, |current| parse(req, current).map(Some)).await
}

#[utoipa::path(
    delete,
    path = "/server/ai",
    operation_id = "resetServerAi",
    tag = "Server",
    summary = r#"Back to the server's variables"#,
    description = r#"For the server's administrator: forgets the provider and the key chosen here, and uses the server's variables again (`AI_PROVIDER`…; none: no AI). Emits `server.updated` for everyone."#,
    responses(
        (status = 200, description = r#"The settings in use."#, body = crate::ai::settings::AiSettingsDto),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`: not the server's administrator."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn reset_ai(State(state): State<AppState>, auth: AuthUser) -> AppResult<Json<AiSettingsDto>> {
    require_server_admin(&state.db, auth.user_id).await?;
    change(state, |_| Ok(None)).await
}

#[utoipa::path(
    post,
    path = "/server/ai/test",
    operation_id = "testServerAi",
    tag = "Server",
    summary = r#"Try an AI before choosing it"#,
    description = r#"For the server's administrator: asks the provider for one word with these settings, saving nothing and sending nobody's messages. A provider's refusal is a 200 with `ok: false`, its reason (`kind`) and its own words (`detail`). Can take as long as an answer (`AI_TIMEOUT_SECS`, 120 seconds by default)."#,
    responses(
        (status = 200, description = r#"What the provider answered."#, body = crate::ai::settings::AiTestDto),
        (status = 400, description = r#"`bad_request`: as `PUT /server/ai`, and `none`, which has nothing to try."#, body = crate::error::ErrorBody),
        (status = 401, description = r#"`invalid_credentials`: no token, or an invalid or revoked one."#, body = crate::error::ErrorBody),
        (status = 403, description = r#"`forbidden`: not the server's administrator."#, body = crate::error::ErrorBody),
    ),
)]
pub async fn test_ai(State(state): State<AppState>, auth: AuthUser, Json(req): Json<AiSettingsReq>) -> AppResult<Json<AiTestDto>> {
    require_server_admin(&state.db, auth.user_id).await?;
    let settings = parse(req, &state.ai_service.active().settings)?;
    if settings.provider.is_none() {
        return Err(AppError::bad_request("nothing to try"));
    }
    let start = Instant::now();
    let result = state.ai_service.try_out(&settings).await;
    let duration_ms = start.elapsed().as_millis() as i64;
    Ok(Json(match result {
        Ok(g) => AiTestDto { ok: true, kind: None, status: None, detail: None, duration_ms, web: g.web, code: g.code },
        Err(f) => AiTestDto { ok: false, kind: Some(f.kind), status: f.status, detail: f.detail, duration_ms, web: false, code: false },
    }))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn req(provider: &str, base_url: Option<&str>, api_key: Option<Option<&str>>) -> AiSettingsReq {
        AiSettingsReq {
            provider: provider.into(),
            model: " m ".into(),
            base_url: base_url.map(Into::into),
            api_key: api_key.map(|k| k.map(Into::into)),
            web: true,
            code: true,
        }
    }

    fn key(s: &Settings) -> Option<&str> {
        s.api_key.as_ref().map(Secret::expose)
    }

    #[test]
    fn the_current_key_stays_only_for_the_same_use() {
        let current = parse(req("openai-compatible", Some("https://api.example.com/v1/"), Some(Some("sk-1"))), &Settings::off()).unwrap();
        assert_eq!((current.model.as_str(), current.base_url.as_deref(), key(&current)), ("m", Some("https://api.example.com/v1"), Some("sk-1")));
        assert_eq!(key(&parse(req("openai-compatible", Some("https://api.example.com/v1"), None), &current).unwrap()), Some("sk-1"));
        for other in [
            req("openai-compatible", Some("https://evil.example.com/v1"), None),
            req("ollama", Some("https://api.example.com/v1"), None),
            req("anthropic", None, None),
        ] {
            assert!(parse(other, &current).is_err(), "never sent elsewhere, nor silently dropped");
        }
        assert_eq!(key(&parse(req("openai-compatible", Some("https://api.example.com/v1"), Some(None)), &current).unwrap()), None);
        let lost = Settings { api_key: None, key_lost: true, ..current };
        assert!(parse(req("openai-compatible", Some("https://api.example.com/v1"), None), &lost).is_err());
    }

    #[test]
    fn what_cannot_work_is_refused() {
        let off = Settings::off();
        assert!(parse(req("anthropic", None, None), &off).is_err(), "no key");
        assert!(parse(req("anthropic", None, Some(Some("  "))), &off).is_err());
        assert!(parse(req("anthropic", None, Some(Some("sk 1"))), &off).is_err(), "a space");
        assert!(parse(req("anthropic", Some("https://x.example"), Some(Some("sk"))), &off).is_err(), "no address of its own");
        assert!(parse(req("gpt", None, Some(Some("sk"))), &off).is_err());
        assert!(parse(req("ollama", None, None), &off).is_err(), "no address");
        assert!(parse(AiSettingsReq { model: " ".into(), ..req("anthropic", None, Some(Some("sk"))) }, &off).is_err());
        assert_eq!(parse(req("none", None, None), &off).unwrap().provider, None);
    }

    #[test]
    fn clear_http_only_at_home() {
        for ok in ["http://localhost:11434", "http://100.101.102.103:11434", "https://ollama.example.org", "http://gpu.local/v1"] {
            assert_eq!(parse_url(ok).unwrap(), ok);
        }
        for bad in ["http://ollama.example.org", "ftp://localhost", "localhost:11434", "https://user:pw@example.org", "https://example.org/?k=1", ""] {
            assert!(parse_url(bad).is_err(), "{bad}");
        }
    }
}
