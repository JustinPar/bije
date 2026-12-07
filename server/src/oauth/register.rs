//! `POST /oauth/register`: Dynamic Client Registration (RFC 7591), for the MCP clients that do not publish a
//! metadata document. Open to anyone (rate limited): a registered client proves nothing, and the consent
//! page says so (« application non vérifiée »).

use axum::{
    body::Bytes,
    extract::State,
    http::StatusCode,
    response::{IntoResponse, Response},
    Json,
};
use rand::RngCore;
use serde_json::{json, Value};
use time::OffsetDateTime;

use super::{
    clients::{clean_name, validate_redirect_uri, MAX_REDIRECT_URIS},
    CLIENT_PREFIX,
};
use crate::state::AppState;

/// An RFC 7591 / RFC 6749 error: `{ error, error_description }`, not the API's `{ error: { code } }`.
pub fn oauth_error(status: StatusCode, error: &str, description: impl Into<String>) -> Response {
    (status, Json(json!({ "error": error, "error_description": description.into() }))).into_response()
}

/// Registered clients never used (no code, no agent) kept at most: past it, the oldest go. Bounds what
/// registrations from many addresses can write (a row is at most ~6 KB), without ever refusing one: a cap
/// that refused would let a single address lock everyone out.
pub const MAX_UNUSED_CLIENTS: i64 = 5000;

#[utoipa::path(
    post,
    path = "/oauth/register",
    operation_id = "oauthRegister",
    tag = "AI agents",
    summary = r#"Register a client"#,
    description = r#"Dynamic registration (RFC 7591). A client never used is forgotten after 30 days. Rate-limited like the sign-in."#,
    request_body(content = crate::openapi::schemas::ClientRegistrationRequest, content_type = "application/json"),
    responses(
        (status = 201, description = r#"The client."#, body = crate::openapi::schemas::ClientRegistration),
        (status = 400, description = r#"`invalid_redirect_uri` or `invalid_client_metadata`."#, body = crate::openapi::schemas::OAuthError),
        (status = 429, description = r#"`rate_limited` (the API's error shape, not OAuth's)."#, body = crate::error::ErrorBody),
    ),
    security(()),
)]
pub async fn register(State(state): State<AppState>, body: Bytes) -> Response {
    let invalid = |description: &str| oauth_error(StatusCode::BAD_REQUEST, "invalid_client_metadata", description);
    let Ok(req) = serde_json::from_slice::<Value>(&body) else {
        return invalid("the body must be a JSON object");
    };
    let Some(uris) = req.get("redirect_uris").and_then(Value::as_array) else {
        return oauth_error(StatusCode::BAD_REQUEST, "invalid_redirect_uri", "redirect_uris is required");
    };
    if uris.is_empty() || uris.len() > MAX_REDIRECT_URIS {
        return oauth_error(StatusCode::BAD_REQUEST, "invalid_redirect_uri", format!("send 1 to {MAX_REDIRECT_URIS} redirect_uris"));
    }
    let mut redirect_uris = Vec::with_capacity(uris.len());
    for uri in uris {
        let Some(uri) = uri.as_str() else {
            return oauth_error(StatusCode::BAD_REQUEST, "invalid_redirect_uri", "redirect_uris must be strings");
        };
        if let Err(e) = validate_redirect_uri(uri) {
            return oauth_error(StatusCode::BAD_REQUEST, "invalid_redirect_uri", format!("{e}: {uri}"));
        }
        redirect_uris.push(uri.to_string());
    }
    let name = clean_name(req.get("client_name").and_then(Value::as_str).unwrap_or_default());

    let mut bytes = [0u8; 16];
    rand::thread_rng().fill_bytes(&mut bytes);
    let client_id = format!("{CLIENT_PREFIX}{}", hex::encode(bytes));
    let inserted = sqlx::query("INSERT INTO oauth_clients (id, client_name, redirect_uris) VALUES ($1, $2, $3)")
        .bind(&client_id)
        .bind(&name)
        .bind(&redirect_uris)
        .execute(&state.db)
        .await;
    if let Err(e) = inserted {
        tracing::error!(error = %e, "oauth client registration failed");
        return oauth_error(StatusCode::INTERNAL_SERVER_ERROR, "server_error", "internal error");
    }
    tracing::info!(client_id, client_name = name, "oauth client registered");
    let evicted = sqlx::query(
        "DELETE FROM oauth_clients WHERE id IN (
           SELECT c.id FROM oauth_clients c
           WHERE starts_with(c.id, $1)
             AND NOT EXISTS (SELECT 1 FROM devices d WHERE d.oauth_client_id = c.id)
             AND NOT EXISTS (SELECT 1 FROM oauth_codes o WHERE o.client_id = c.id)
           ORDER BY c.created_at DESC, c.id OFFSET $2)",
    )
    .bind(CLIENT_PREFIX)
    .bind(MAX_UNUSED_CLIENTS)
    .execute(&state.db)
    .await;
    match evicted {
        Ok(r) if r.rows_affected() > 0 => tracing::warn!(evicted = r.rows_affected(), "unused oauth clients over the cap evicted"),
        Ok(_) => {}
        Err(e) => tracing::error!(error = %e, "unused oauth clients not evicted"),
    }
    // Every client is public: whatever authentication it asked for, it gets none (PKCE protects the code).
    let body = json!({
        "client_id": client_id,
        "client_id_issued_at": OffsetDateTime::now_utc().unix_timestamp(),
        "client_name": name,
        "redirect_uris": redirect_uris,
        "grant_types": ["authorization_code", "refresh_token"],
        "response_types": ["code"],
        "token_endpoint_auth_method": "none",
    });
    (StatusCode::CREATED, Json(body)).into_response()
}
