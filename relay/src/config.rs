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
    /// `RELAY_ALLOW_HTTP`: tests and local trials only, servers at an `http://` address, on any port, even at a
    /// private or loopback address.
    pub allow_http: bool,
    /// `RELAY_TRUST_PROXY`: behind a proxy (Railway), the caller's address is the last one of `X-Forwarded-For`.
    pub trust_proxy: bool,
    /// `RELAY_DEVICE_RATE_PER_MINUTE`: notifications a minute per device token (and as many at once).
    pub device_rate_per_minute: u32,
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
            .field("trust_proxy", &self.trust_proxy)
            .field("device_rate_per_minute", &self.device_rate_per_minute)
            .finish()
    }
}

impl Config {
    /// Settings for tests: any `http://` server, a generous rate.
    pub fn for_tests(secret: &str) -> Self {
        Self {
            port: 0,
            secret: secret.into(),
            deny: Vec::new(),
            rate_per_minute: 600,
            token_max_age_secs: 180 * 86_400,
            allow_http: true,
            trust_proxy: false,
            device_rate_per_minute: 600,
        }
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
            allow_http: parse_bool("RELAY_ALLOW_HTTP")?,
            trust_proxy: parse_bool("RELAY_TRUST_PROXY")?,
            device_rate_per_minute: parse("RELAY_DEVICE_RATE_PER_MINUTE", 60)?,
        })
    }

    /// The server's host is in `RELAY_DENY`, or is a subdomain of a host there.
    pub fn is_denied(&self, server: &str) -> bool {
        let Some(host) = host_of(server) else { return true };
        self.deny.iter().any(|d| host == *d || host.strip_suffix(d.as_str()).is_some_and(|sub| sub.ends_with('.')))
    }
}

/// A host as the relay compares them: in lowercase, without its final `.`.
pub fn normalize_host(host: &str) -> String {
    host.trim().trim_end_matches('.').to_lowercase()
}

/// The normalized host of an address (`https://Bije.Example.org./x` → `bije.example.org`).
pub fn host_of(address: &str) -> Option<String> {
    let url = reqwest::Url::parse(address).ok()?;
    Some(normalize_host(url.host_str()?)).filter(|h| !h.is_empty())
}

/// `1`, `true`, `yes` (any case) are true; unset or blank is false.
fn parse_bool(key: &str) -> anyhow::Result<bool> {
    match std::env::var(key) {
        Ok(v) if !v.trim().is_empty() => match v.trim().to_lowercase().as_str() {
            "1" | "true" | "yes" | "on" => Ok(true),
            "0" | "false" | "no" | "off" => Ok(false),
            other => bail!("{key}: {other} is neither 1 nor 0"),
        },
        _ => Ok(false),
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

/// `RELAY_DENY`: hosts, or addresses whose host is kept.
pub fn parse_deny(raw: &str) -> Vec<String> {
    raw.split([',', ' ', '\n'])
        .map(str::trim)
        .filter(|d| !d.is_empty())
        .map(|d| if d.contains("://") { host_of(d).unwrap_or_default() } else { normalize_host(d.trim_end_matches('/')) })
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
    fn deny_matches_a_host_its_subdomains_or_an_address() {
        let mut c = Config::for_tests("x");
        c.deny = parse_deny("Spam.Example.org., https://other.example.net/ ");
        assert_eq!(c.deny, ["spam.example.org", "other.example.net"]);
        assert!(c.is_denied("https://spam.example.org"));
        assert!(c.is_denied("https://SPAM.example.org."));
        assert!(c.is_denied("https://a.b.spam.example.org"));
        assert!(c.is_denied("https://spam.example.org:8443"));
        assert!(c.is_denied("https://other.example.net"));
        assert!(!c.is_denied("https://notspam.example.org"));
        assert!(!c.is_denied("https://bije.example.org"));
    }
}
