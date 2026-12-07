use axum::{
    extract::FromRequestParts,
    http::{
        header::{AUTHORIZATION, COOKIE},
        request::Parts,
        HeaderMap, Method,
    },
};
use uuid::Uuid;

use crate::{
    auth::hash_token,
    error::{AppError, ErrorCode},
    state::AppState,
};

/// The web's session cookie (`POST /auth/web/login`); the apps send the `Authorization` header.
pub const SESSION_COOKIE: &str = "bije_session";
/// Required on cookie-authenticated requests other than GET and HEAD: another site cannot add it
/// without a CORS permission the server never gives, so a forged cross-site write is refused.
pub const WEB_CLIENT_HEADER: &str = "x-bije-client";

#[derive(Clone, Debug)]
pub struct AuthUser {
    pub user_id: Uuid,
    pub device_id: Uuid,
    /// Signed in by the session cookie, not by the `Authorization` header.
    pub via_cookie: bool,
}

fn unauthorized() -> AppError {
    AppError::new(ErrorCode::InvalidCredentials, "invalid or missing token")
}

/// The session cookie's token, among the request's cookies.
pub fn session_cookie(headers: &HeaderMap) -> Option<&str> {
    headers
        .get_all(COOKIE)
        .iter()
        .filter_map(|v| v.to_str().ok())
        .flat_map(|v| v.split(';'))
        .filter_map(|pair| pair.trim().split_once('='))
        .find(|(name, _)| *name == SESSION_COOKIE)
        .map(|(_, value)| value.trim())
}

impl FromRequestParts<AppState> for AuthUser {
    type Rejection = AppError;

    async fn from_request_parts(parts: &mut Parts, state: &AppState) -> Result<Self, Self::Rejection> {
        // The header wins: an app never falls back on a cookie it did not set.
        let (token, via_cookie) = match parts.headers.get(AUTHORIZATION) {
            Some(header) => {
                let header = header.to_str().map_err(|_| unauthorized())?;
                (header.strip_prefix("Bearer ").ok_or_else(unauthorized)?.trim().to_string(), false)
            }
            None => (session_cookie(&parts.headers).ok_or_else(unauthorized)?.to_string(), true),
        };
        if token.len() != 64 {
            return Err(unauthorized());
        }
        let writes = parts.method != Method::GET && parts.method != Method::HEAD;
        let from_web = parts.headers.get(WEB_CLIENT_HEADER).and_then(|v| v.to_str().ok()) == Some("web");
        if via_cookie && writes && !from_web {
            return Err(AppError::new(ErrorCode::Forbidden, "a cookie session must send X-Bije-Client: web"));
        }
        // An AI agent's token never opens the REST API (its own format already fails the length check
        // above; `kind` is the second lock): agents only reach `/mcp`, with their scopes.
        let row: Option<(Uuid, Uuid)> = sqlx::query_as(
            "UPDATE devices SET last_seen_at = now()
             WHERE session_token_hash = $1 AND kind = 'app'
             RETURNING id, user_id",
        )
        .bind(hash_token(&token))
        .fetch_optional(&state.db)
        .await?;
        let (device_id, user_id) = row.ok_or_else(unauthorized)?;
        Ok(AuthUser { user_id, device_id, via_cookie })
    }
}
