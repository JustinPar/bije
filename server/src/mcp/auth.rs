//! Who calls `/mcp`: an agent's access token (`bije_at_…`), never an app's. Refusals carry the
//! `WWW-Authenticate` header that sends the agent to the OAuth flow (RFC 9728, RFC 6750).

use axum::http::{header::AUTHORIZATION, HeaderMap};
use uuid::Uuid;

use crate::{
    auth::hash_token,
    oauth::{resource_metadata_url, Scopes, ACCESS_PREFIX},
    state::AppState,
};

#[derive(Debug, Clone, Copy)]
pub struct AgentAuth {
    pub user_id: Uuid,
    pub device_id: Uuid,
    pub scopes: Scopes,
}

/// Why a request is refused, with the challenge header that goes with it.
#[derive(Debug, PartialEq, Eq)]
pub enum AuthFailure {
    /// No token at all: the agent has not connected yet.
    Missing,
    /// A token we do not accept: wrong format, an app's token, expired or revoked.
    Invalid,
}

/// `WWW-Authenticate` for a 401: where to find the authorization server, and which scopes to ask for.
pub fn challenge(state: &AppState, failure: &AuthFailure) -> String {
    let error = match failure {
        AuthFailure::Missing => String::new(),
        AuthFailure::Invalid => "error=\"invalid_token\", error_description=\"the access token is invalid, expired or revoked\", ".into(),
    };
    format!(
        "Bearer {error}resource_metadata=\"{}\", scope=\"{}\"",
        resource_metadata_url(&state.config),
        Scopes::ALL.as_str()
    )
}

/// `WWW-Authenticate` for a 403 on a write tool called with a read-only token (step-up authorization).
pub fn insufficient_scope(state: &AppState) -> String {
    format!(
        "Bearer error=\"insufficient_scope\", scope=\"{}\", resource_metadata=\"{}\", error_description=\"this tool needs the bije.write scope\"",
        Scopes::ALL.as_str(),
        resource_metadata_url(&state.config)
    )
}

/// The bearer token, when it has an agent token's shape: the prefix and 64 hex characters.
fn bearer(headers: &HeaderMap) -> Result<&str, AuthFailure> {
    let value = headers.get(AUTHORIZATION).ok_or(AuthFailure::Missing)?.to_str().map_err(|_| AuthFailure::Invalid)?;
    let (scheme, token) = value.split_once(' ').ok_or(AuthFailure::Invalid)?;
    if !scheme.eq_ignore_ascii_case("bearer") {
        return Err(AuthFailure::Invalid);
    }
    let token = token.trim();
    let hex = token.strip_prefix(ACCESS_PREFIX).ok_or(AuthFailure::Invalid)?;
    if hex.len() != 64 || !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(AuthFailure::Invalid);
    }
    Ok(token)
}

pub async fn authenticate(state: &AppState, headers: &HeaderMap) -> Result<AgentAuth, AuthFailure> {
    let token = bearer(headers)?;
    let row: Option<(Uuid, Uuid, String, bool)> = sqlx::query_as(
        "SELECT id, user_id, scopes, last_seen_at < now() - interval '1 minute'
         FROM devices WHERE session_token_hash = $1 AND kind = 'agent' AND access_expires_at > now()",
    )
    .bind(hash_token(token))
    .fetch_optional(&state.db)
    .await
    .map_err(|e| {
        tracing::error!(error = %e, "agent token lookup failed");
        AuthFailure::Invalid
    })?;
    let (device_id, user_id, scopes, stale) = row.ok_or(AuthFailure::Invalid)?;
    // « Dernière activité » to the minute: no write on every call of an agent.
    if stale {
        if let Err(e) = sqlx::query("UPDATE devices SET last_seen_at = now() WHERE id = $1").bind(device_id).execute(&state.db).await {
            tracing::warn!(error = %e, "agent last_seen_at not updated");
        }
    }
    Ok(AgentAuth { user_id, device_id, scopes: Scopes::parse(&scopes) })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn headers(value: &str) -> HeaderMap {
        let mut h = HeaderMap::new();
        h.insert(AUTHORIZATION, value.parse().unwrap());
        h
    }

    #[test]
    fn bearer_shapes() {
        let token = format!("bije_at_{}", "a".repeat(64));
        assert_eq!(bearer(&headers(&format!("Bearer {token}"))), Ok(token.as_str()));
        assert_eq!(bearer(&headers(&format!("bearer {token}"))), Ok(token.as_str()));
        assert_eq!(bearer(&HeaderMap::new()), Err(AuthFailure::Missing));
        // An app's token, a truncated one, another scheme.
        assert_eq!(bearer(&headers(&format!("Bearer {}", "a".repeat(64)))), Err(AuthFailure::Invalid));
        assert_eq!(bearer(&headers(&format!("Bearer bije_at_{}", "a".repeat(63)))), Err(AuthFailure::Invalid));
        assert_eq!(bearer(&headers(&format!("Bearer bije_at_{}", "z".repeat(64)))), Err(AuthFailure::Invalid));
        assert_eq!(bearer(&headers(&format!("Basic {token}"))), Err(AuthFailure::Invalid));
    }
}
