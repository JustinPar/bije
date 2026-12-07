//! `POST /oauth/token`: a code (with its PKCE verifier) becomes an agent device and its tokens; a refresh
//! token is exchanged for new ones, each use replacing it (rotation). Errors follow RFC 6749 §5.2.

use std::collections::HashMap;

use axum::{
    extract::State,
    http::{header::AUTHORIZATION, HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    Form, Json,
};
use base64::Engine;
use serde_json::json;
use sha2::{Digest, Sha256};
use uuid::Uuid;

use super::{
    new_secret, register::oauth_error, Scopes, ACCESS_PREFIX, ACCESS_TTL, REFRESH_PREFIX, REFRESH_REUSE_GRACE,
    REFRESH_TTL,
};
use crate::{auth::hash_token, state::AppState};

/// RFC 7636: 43 to 128 unreserved characters.
fn is_code_verifier(s: &str) -> bool {
    (43..=128).contains(&s.len()) && s.bytes().all(|b| b.is_ascii_alphanumeric() || b"-._~".contains(&b))
}

/// S256: BASE64URL(SHA256(verifier)) equals the challenge sent with the authorization request.
pub fn pkce_matches(verifier: &str, challenge: &str) -> bool {
    is_code_verifier(verifier)
        && base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes())) == challenge
}

/// `client_id` from the form, else from HTTP Basic (a client may send it there; any secret is ignored:
/// every client is public).
fn client_id(params: &HashMap<String, String>, headers: &HeaderMap) -> Option<String> {
    if let Some(id) = params.get("client_id").filter(|v| !v.is_empty()) {
        return Some(id.clone());
    }
    let basic = headers.get(AUTHORIZATION)?.to_str().ok()?.strip_prefix("Basic ")?;
    let decoded = base64::engine::general_purpose::STANDARD.decode(basic.trim()).ok()?;
    let decoded = String::from_utf8(decoded).ok()?;
    let encoded = decoded.split(':').next()?;
    // Form-urlencoded inside Basic (RFC 6749 §2.3.1).
    let url = reqwest::Url::parse(&format!("http://x/?id={encoded}")).ok()?;
    let (_, id) = url.query_pairs().next()?;
    (!id.is_empty()).then(|| id.into_owned())
}

fn tokens_response(access: &str, refresh: &str, scopes: Scopes) -> Response {
    let body = json!({
        "access_token": access,
        "token_type": "Bearer",
        "expires_in": ACCESS_TTL.as_secs(),
        "refresh_token": refresh,
        "scope": scopes.as_str(),
    });
    // Cache-Control: no-store comes from the API's JSON middleware.
    (StatusCode::OK, Json(body)).into_response()
}

fn invalid_grant(description: &str) -> Response {
    oauth_error(StatusCode::BAD_REQUEST, "invalid_grant", description)
}

fn server_error(e: impl std::fmt::Display) -> Response {
    tracing::error!(error = %e, "oauth token endpoint failed");
    oauth_error(StatusCode::INTERNAL_SERVER_ERROR, "server_error", "internal error")
}

#[utoipa::path(
    post,
    path = "/oauth/token",
    operation_id = "oauthToken",
    tag = "AI agents",
    summary = r#"Get or refresh an agent's token"#,
    description = r#"`authorization_code` creates the agent's device; `refresh_token` replaces both tokens (the old ones stop working)."#,
    request_body(content = crate::openapi::schemas::TokenForm, content_type = "application/x-www-form-urlencoded"),
    responses(
        (status = 200, description = r#"The tokens."#, body = crate::openapi::schemas::TokenResponse),
        (status = 400, description = r#"`invalid_request`, `invalid_grant`, `unsupported_grant_type`."#, body = crate::openapi::schemas::OAuthError),
        (status = 401, description = r#"`invalid_client`."#, body = crate::openapi::schemas::OAuthError),
    ),
    security(()),
)]
pub async fn token(State(state): State<AppState>, headers: HeaderMap, Form(params): Form<HashMap<String, String>>) -> Response {
    let Some(client_id) = client_id(&params, &headers) else {
        return oauth_error(StatusCode::UNAUTHORIZED, "invalid_client", "client_id is required");
    };
    let result = match params.get("grant_type").map(String::as_str) {
        Some("authorization_code") => exchange_code(&state, &client_id, &params).await,
        Some("refresh_token") => refresh(&state, &client_id, &params).await,
        _ => return oauth_error(StatusCode::BAD_REQUEST, "unsupported_grant_type", "grant_type must be authorization_code or refresh_token"),
    };
    result.unwrap_or_else(server_error)
}

type CodeRow = (String, String, Uuid, String, String, String);

async fn exchange_code(state: &AppState, client_id: &str, params: &HashMap<String, String>) -> Result<Response, sqlx::Error> {
    let (Some(code), Some(redirect_uri), Some(verifier)) =
        (params.get("code"), params.get("redirect_uri"), params.get("code_verifier"))
    else {
        return Ok(oauth_error(StatusCode::BAD_REQUEST, "invalid_request", "code, redirect_uri and code_verifier are required"));
    };
    let code_hash = hash_token(code);
    let mut tx = state.db.begin().await?;
    // Single use: the first exchange marks it, whatever comes next.
    let row: Option<CodeRow> = sqlx::query_as(
        "UPDATE oauth_codes SET used_at = now()
         WHERE code_hash = $1 AND used_at IS NULL AND expires_at > now()
         RETURNING client_id, client_name, user_id, redirect_uri, code_challenge, scopes",
    )
    .bind(&code_hash)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((code_client, device_name, user_id, code_redirect, challenge, scopes)) = row else {
        // A replayed code means someone else holds it: the agent it created loses its access (RFC 6749 §4.1.2).
        let revoked = sqlx::query("DELETE FROM devices WHERE id = (SELECT device_id FROM oauth_codes WHERE code_hash = $1 AND used_at IS NOT NULL)")
            .bind(&code_hash)
            .execute(&mut *tx)
            .await?;
        tx.commit().await?;
        if revoked.rows_affected() > 0 {
            tracing::warn!("authorization code replayed: agent revoked");
        }
        return Ok(invalid_grant("the code is invalid, expired or already used"));
    };
    if code_client != client_id || code_redirect != *redirect_uri {
        tx.commit().await?;
        return Ok(invalid_grant("the code was issued to another client or redirect_uri"));
    }
    if !pkce_matches(verifier, &challenge) {
        tx.commit().await?;
        return Ok(invalid_grant("code_verifier does not match the code_challenge"));
    }
    let scopes = Scopes::parse(&scopes);
    let (access, refresh) = (new_secret(ACCESS_PREFIX), new_secret(REFRESH_PREFIX));
    let device_id = Uuid::new_v4();
    sqlx::query(
        "INSERT INTO devices (id, user_id, name, session_token_hash, kind, oauth_client_id, scopes,
                              access_expires_at, refresh_token_hash, refresh_expires_at)
         VALUES ($1, $2, $3, $4, 'agent', $5, $6, now() + make_interval(secs => $7), $8, now() + make_interval(secs => $9))",
    )
    .bind(device_id)
    .bind(user_id)
    .bind(&device_name)
    .bind(hash_token(&access))
    .bind(client_id)
    .bind(scopes.as_str())
    .bind(ACCESS_TTL.as_secs() as f64)
    .bind(hash_token(&refresh))
    .bind(REFRESH_TTL.as_secs() as f64)
    .execute(&mut *tx)
    .await?;
    sqlx::query("UPDATE oauth_codes SET device_id = $2 WHERE code_hash = $1").bind(&code_hash).bind(device_id).execute(&mut *tx).await?;
    tx.commit().await?;
    tracing::info!(user = %user_id, device = %device_id, client_id, scopes = scopes.as_str(), "agent connected");
    Ok(tokens_response(&access, &refresh, scopes))
}

async fn refresh(state: &AppState, client_id: &str, params: &HashMap<String, String>) -> Result<Response, sqlx::Error> {
    let Some(presented) = params.get("refresh_token") else {
        return Ok(oauth_error(StatusCode::BAD_REQUEST, "invalid_request", "refresh_token is required"));
    };
    let presented_hash = hash_token(presented);
    let mut tx = state.db.begin().await?;
    let row: Option<(Uuid, String, String)> = sqlx::query_as(
        "SELECT id, oauth_client_id, scopes FROM devices
         WHERE refresh_token_hash = $1 AND kind = 'agent' AND refresh_expires_at > now() FOR UPDATE",
    )
    .bind(&presented_hash)
    .fetch_optional(&mut *tx)
    .await?;
    let Some((device_id, device_client, granted)) = row else {
        // The token rotated out at the last refresh. Just after it, a twin process of the agent racing
        // this one; later, a stolen copy: the agent is revoked.
        let previous: Option<(Uuid, bool)> = sqlx::query_as(
            "SELECT id, refreshed_at > now() - make_interval(secs => $2) FROM devices
             WHERE previous_refresh_token_hash = $1 AND kind = 'agent'",
        )
        .bind(&presented_hash)
        .bind(REFRESH_REUSE_GRACE.as_secs() as f64)
        .fetch_optional(&mut *tx)
        .await?;
        if let Some((device_id, false)) = previous {
            sqlx::query("DELETE FROM devices WHERE id = $1").bind(device_id).execute(&mut *tx).await?;
            tracing::warn!(device = %device_id, "old refresh token replayed: agent revoked");
        }
        tx.commit().await?;
        return Ok(invalid_grant("the refresh token is invalid, expired or already used"));
    };
    if device_client != client_id {
        return Ok(invalid_grant("the refresh token was issued to another client"));
    }
    // A refresh may narrow the scopes, never widen them. A scope naming none of ours keeps them: narrowing
    // is stored, so a client adding `offline_access` would otherwise lose writing for good.
    let granted = Scopes::parse(&granted);
    let scopes = match params.get("scope").and_then(|s| Scopes::requested(s)) {
        Some(asked) => Scopes { write: granted.write && asked.write },
        None => granted,
    };
    if granted.write && !scopes.write {
        tracing::info!(device = %device_id, client_id, requested = ?params.get("scope"), "agent narrowed to read-only by a refresh");
    }
    let (access, refresh) = (new_secret(ACCESS_PREFIX), new_secret(REFRESH_PREFIX));
    sqlx::query(
        "UPDATE devices SET session_token_hash = $2, access_expires_at = now() + make_interval(secs => $3),
                previous_refresh_token_hash = refresh_token_hash, refresh_token_hash = $4,
                refresh_expires_at = now() + make_interval(secs => $5), refreshed_at = now(), scopes = $6
         WHERE id = $1",
    )
    .bind(device_id)
    .bind(hash_token(&access))
    .bind(ACCESS_TTL.as_secs() as f64)
    .bind(hash_token(&refresh))
    .bind(REFRESH_TTL.as_secs() as f64)
    .bind(scopes.as_str())
    .execute(&mut *tx)
    .await?;
    tx.commit().await?;
    Ok(tokens_response(&access, &refresh, scopes))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pkce() {
        // RFC 7636 appendix B.
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk";
        assert!(pkce_matches(verifier, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"));
        assert!(!pkce_matches(verifier, "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cX"));
        assert!(!pkce_matches("short", "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM"));
    }

    #[test]
    fn client_id_from_form_or_basic() {
        let mut params = HashMap::new();
        let mut headers = HeaderMap::new();
        assert_eq!(client_id(&params, &headers), None);
        let basic = base64::engine::general_purpose::STANDARD.encode("bije_cl_1:secret");
        headers.insert(AUTHORIZATION, format!("Basic {basic}").parse().unwrap());
        assert_eq!(client_id(&params, &headers).as_deref(), Some("bije_cl_1"));
        let encoded = base64::engine::general_purpose::STANDARD.encode("https%3A%2F%2Fa.example%2Fc.json:");
        headers.insert(AUTHORIZATION, format!("Basic {encoded}").parse().unwrap());
        assert_eq!(client_id(&params, &headers).as_deref(), Some("https://a.example/c.json"));
        params.insert("client_id".to_string(), "from-form".to_string());
        assert_eq!(client_id(&params, &headers).as_deref(), Some("from-form"));
    }
}
