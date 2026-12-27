//! The relay's settings, from the environment (relay/README.md).

use std::sync::Arc;

use anyhow::{bail, Context};
use bije_push::{
    apns::{ApnsClient, ApnsEnvironment},
    fcm::FcmClient,
};

use crate::Senders;

/// `RELAY_SECRET` signs the server tokens: at least this many bytes.
pub const MIN_SECRET_BYTES: usize = 32;

#[derive(Clone)]
pub struct Config {
    pub port: u16,
    pub secret: String,
    /// `RELAY_DENY`: servers refused, each a host (`bije.example.org`) or an address (`https://bije.example.org`).
    pub deny: Vec<String>,
    /// `RELAY_RATE_PER_MINUTE`: notifications a minute per server (and as many at once).
    pub rate_per_minute: u32,
    /// `RELAY_TOKEN_MAX_AGE_DAYS`: a server token is refused after this long; the server registers again.
    pub token_max_age_secs: u64,
    /// `RELAY_ALLOW_HTTP`: tests and local trials only, servers at an `http://` address.
    pub allow_http: bool,
}

impl std::fmt::Debug for Config {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Config")
            .field("port", &self.port)
            .field("secret", &"***")
            .field("deny", &self.deny)
            .field("rate_per_minute", &self.rate_per_minute)
            .field("token_max_age_secs", &self.token_max_age_secs)
            .field("allow_http", &self.allow_http)
            .finish()
    }
}

impl Config {
    /// Settings for tests: any `http://` server, a generous rate.
    pub fn for_tests(secret: &str) -> Self {
        Self { port: 0, secret: secret.into(), deny: Vec::new(), rate_per_minute: 600, token_max_age_secs: 180 * 86_400, allow_http: true }
    }

    pub fn from_env() -> anyhow::Result<Self> {
        let secret = std::env::var("RELAY_SECRET").unwrap_or_default();
        if secret.len() < MIN_SECRET_BYTES {
            bail!("RELAY_SECRET must be set, {MIN_SECRET_BYTES} characters at least (openssl rand -hex 32)");
        }
        Ok(Self {
            port: parse("PORT", 8080)?,
            secret,
            deny: parse_deny(&std::env::var("RELAY_DENY").unwrap_or_default()),
            rate_per_minute: parse("RELAY_RATE_PER_MINUTE", 600)?,
            token_max_age_secs: parse::<u64>("RELAY_TOKEN_MAX_AGE_DAYS", 180)? * 86_400,
            allow_http: parse("RELAY_ALLOW_HTTP", false)?,
        })
    }

    /// The server is in `RELAY_DENY`, by its address or its host.
    pub fn is_denied(&self, server: &str) -> bool {
        let host = reqwest::Url::parse(server).ok().and_then(|u| u.host_str().map(str::to_lowercase));
        self.deny.iter().any(|d| d == &server.to_lowercase() || Some(d) == host.as_ref())
    }
}

fn parse<T: std::str::FromStr>(key: &str, default: T) -> anyhow::Result<T>
where
    T::Err: std::fmt::Display,
{
    match std::env::var(key) {
        Ok(v) if !v.trim().is_empty() => v.trim().parse().map_err(|e| anyhow::anyhow!("{key}: {e}")),
        _ => Ok(default),
    }
}

pub fn parse_deny(raw: &str) -> Vec<String> {
    raw.split([',', ' ', '\n'])
        .map(|d| d.trim().trim_end_matches('/').to_lowercase())
        .filter(|d| !d.is_empty())
        .collect()
}

/// A key given in a variable: its contents (Railway), or a file path in the `_PATH` variant.
fn secret_file(content_key: &str, path_key: &str) -> anyhow::Result<Option<Vec<u8>>> {
    if let Ok(v) = std::env::var(content_key) {
        if !v.trim().is_empty() {
            // A one-line variable may carry its line breaks as `\n`.
            return Ok(Some(v.replace("\\n", "\n").into_bytes()));
        }
    }
    match std::env::var(path_key) {
        Ok(p) if !p.trim().is_empty() => Ok(Some(std::fs::read(p.trim()).with_context(|| path_key.to_string())?)),
        _ => Ok(None),
    }
}

/// Apple (production and sandbox) and Google, for the keys that are set.
pub fn senders_from_env() -> anyhow::Result<Senders> {
    let mut senders = Senders::default();
    if let Some(key) = secret_file("APNS_KEY", "APNS_KEY_PATH")? {
        let var = |k: &str| std::env::var(k).ok().filter(|v| !v.trim().is_empty()).with_context(|| format!("{k} must be set with APNS_KEY"));
        let (key_id, team_id, bundle_id) = (var("APNS_KEY_ID")?, var("APNS_TEAM_ID")?, var("APNS_BUNDLE_ID")?);
        senders.apns = Some(Arc::new(ApnsClient::new(&key, &key_id, &team_id, &bundle_id, ApnsEnvironment::Production)?));
        senders.apns_sandbox = Some(Arc::new(ApnsClient::new(&key, &key_id, &team_id, &bundle_id, ApnsEnvironment::Sandbox)?));
    } else {
        tracing::warn!("APNS_KEY not set: no notification to iPhone and Mac");
    }
    if let Some(account) = secret_file("FCM_SERVICE_ACCOUNT", "FCM_SERVICE_ACCOUNT_PATH")? {
        senders.fcm = Some(Arc::new(FcmClient::new(&account)?));
    } else {
        tracing::warn!("FCM_SERVICE_ACCOUNT not set: no notification to Android");
    }
    Ok(senders)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn deny_matches_a_host_or_an_address() {
        let mut c = Config::for_tests("x");
        c.deny = parse_deny("spam.example.org, https://other.example.net/ ");
        assert!(c.is_denied("https://spam.example.org"));
        assert!(c.is_denied("https://spam.example.org/bije"));
        assert!(c.is_denied("https://other.example.net"));
        assert!(!c.is_denied("https://bije.example.org"));
    }
}
