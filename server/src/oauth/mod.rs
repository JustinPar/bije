//! The OAuth 2.1 authorization server that lets a user connect their own AI agent (Claude, ChatGPT,
//! Cursor…) to Bije over MCP (docs/superpowers/specs/2026-10-14-mcp-agents-design.md).
//!
//! The issuer is `PUBLIC_URL`, the protected resource `{PUBLIC_URL}/mcp`. Clients identify themselves by a
//! metadata document (their `client_id` is its https URL) or register (`POST /oauth/register`). The user
//! signs in and consents on a page of the server, PKCE (S256) is mandatory, and the token endpoint creates
//! an agent device: one row of `devices` with `kind = 'agent'`, listed and revoked like any device.

pub mod authorize;
pub mod clients;
pub mod metadata;
pub mod page;
pub mod register;
pub mod token;

use std::{
    collections::HashMap,
    sync::Mutex,
    time::{Duration, Instant},
};

use sqlx::PgPool;

use crate::{auth::generate_token, config::Config, error::AppResult, link_preview::fetch::Fetcher};

pub const SCOPE_READ: &str = "bije.read";
pub const SCOPE_WRITE: &str = "bije.write";
pub const SCOPES_SUPPORTED: [&str; 2] = [SCOPE_READ, SCOPE_WRITE];

pub const ACCESS_TTL: Duration = Duration::from_secs(3600);
pub const CODE_TTL: Duration = Duration::from_secs(5 * 60);
/// Sliding: every refresh starts a new period. An agent unused for this long is forgotten.
pub const REFRESH_TTL: Duration = Duration::from_secs(90 * 24 * 3600);
/// Two processes of one agent (two Claude Code windows) may refresh at once: the loser's replay of the
/// token just rotated out is refused, but does not revoke the agent within this delay.
pub const REFRESH_REUSE_GRACE: Duration = Duration::from_secs(2 * 60);

/// Access token: the prefix and 64 hex characters (72 in all), so the REST API's 64-character check
/// refuses it even in a server older than agents.
pub const ACCESS_PREFIX: &str = "bije_at_";
pub const REFRESH_PREFIX: &str = "bije_rt_";
pub const CODE_PREFIX: &str = "bije_ac_";
pub const CLIENT_PREFIX: &str = "bije_cl_";

/// What an agent may do. Reading is always granted; `bije.write` implies `bije.read`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Scopes {
    pub write: bool,
}

impl Scopes {
    pub const READ: Scopes = Scopes { write: false };
    pub const ALL: Scopes = Scopes { write: true };

    /// A space-separated OAuth `scope`; unknown scopes are ignored.
    pub fn parse(scope: &str) -> Scopes {
        Scopes { write: scope.split_ascii_whitespace().any(|s| s == SCOPE_WRITE) }
    }

    /// What a client's `scope` parameter asks for; `None` when it names none of ours (empty, `openid`,
    /// `offline_access`…): that is no request at all, not a request for read-only (RFC 6749 §3.3, §6).
    pub fn requested(scope: &str) -> Option<Scopes> {
        scope.split_ascii_whitespace().any(|s| SCOPES_SUPPORTED.contains(&s)).then(|| Scopes::parse(scope))
    }

    pub fn as_str(self) -> &'static str {
        if self.write { "bije.read bije.write" } else { SCOPE_READ }
    }
}

/// `PUBLIC_URL` without its trailing slash: the issuer, and the base of every OAuth and MCP URL.
pub fn issuer(config: &Config) -> String {
    config.public_url.trim_end_matches('/').to_string()
}

/// The MCP server's canonical URI (RFC 8707 `resource`).
pub fn resource(config: &Config) -> String {
    format!("{}/mcp", issuer(config))
}

pub fn resource_metadata_url(config: &Config) -> String {
    format!("{}/.well-known/oauth-protected-resource/mcp", issuer(config))
}

/// A new secret with its prefix (`bije_at_…`). Sent once, only its hash is stored.
pub fn new_secret(prefix: &str) -> String {
    format!("{prefix}{}", generate_token())
}

/// The client metadata documents fetched lately, and how to fetch them.
pub struct OAuthState {
    fetcher: Fetcher,
    /// Tests only: `http://127.0.0.1:…` documents.
    allow_insecure: bool,
    documents: Mutex<HashMap<String, (Instant, clients::ClientInfo)>>,
}

impl OAuthState {
    pub fn new(config: &Config) -> OAuthState {
        OAuthState {
            fetcher: Fetcher::new(config.oauth_allow_insecure_clients),
            allow_insecure: config.oauth_allow_insecure_clients,
            documents: Mutex::new(HashMap::new()),
        }
    }
}

/// Daily cleanup: codes expired for a day, agents unused past their refresh period, and registered clients
/// left unused for 30 days. (The agents' sending records: `mcp::limits::purge`.)
pub async fn purge(db: &PgPool) -> AppResult<u64> {
    let mut purged = 0;
    for sql in [
        "DELETE FROM oauth_codes WHERE expires_at < now() - interval '1 day'",
        "DELETE FROM devices WHERE kind = 'agent' AND refresh_expires_at < now()",
        "DELETE FROM oauth_clients c WHERE created_at < now() - interval '30 days'
           AND NOT EXISTS (SELECT 1 FROM devices d WHERE d.oauth_client_id = c.id)
           AND NOT EXISTS (SELECT 1 FROM oauth_codes o WHERE o.client_id = c.id)",
    ] {
        purged += sqlx::query(sql).execute(db).await?.rows_affected();
    }
    Ok(purged)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn scopes() {
        assert_eq!(Scopes::parse("bije.read"), Scopes::READ);
        assert_eq!(Scopes::parse("bije.read bije.write"), Scopes::ALL);
        // Write implies read; unknown scopes are ignored.
        assert_eq!(Scopes::parse("bije.write"), Scopes::ALL);
        assert_eq!(Scopes::parse("openid  offline_access"), Scopes::READ);
        assert_eq!(Scopes::ALL.as_str(), "bije.read bije.write");
        assert_eq!(Scopes::READ.as_str(), "bije.read");
    }

    #[test]
    fn requested_scopes() {
        assert_eq!(Scopes::requested("bije.read"), Some(Scopes::READ));
        assert_eq!(Scopes::requested("bije.read offline_access"), Some(Scopes::READ));
        assert_eq!(Scopes::requested("openid bije.write"), Some(Scopes::ALL));
        // Naming none of ours asks for nothing in particular.
        assert_eq!(Scopes::requested(""), None);
        assert_eq!(Scopes::requested("  "), None);
        assert_eq!(Scopes::requested("openid offline_access"), None);
    }

    #[test]
    fn secrets_are_prefixed_and_72_chars() {
        let token = new_secret(ACCESS_PREFIX);
        assert!(token.starts_with("bije_at_"));
        assert_eq!(token.len(), 72);
    }

    #[test]
    fn urls_drop_the_trailing_slash() {
        let mut config = Config::for_tests("postgres://x".into(), "/tmp".into());
        config.public_url = "https://bije.example/".into();
        assert_eq!(issuer(&config), "https://bije.example");
        assert_eq!(resource(&config), "https://bije.example/mcp");
        assert_eq!(resource_metadata_url(&config), "https://bije.example/.well-known/oauth-protected-resource/mcp");
    }
}
