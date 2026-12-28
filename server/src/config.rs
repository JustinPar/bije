use std::{
    net::{IpAddr, SocketAddr},
    path::{Path, PathBuf},
};

use anyhow::Context;

#[derive(Clone, Debug)]
pub struct ApnsConfig {
    pub key_path: PathBuf,
    pub key_id: String,
    pub team_id: String,
    pub bundle_id: String,
    pub sandbox: bool,
}

/// A value that must never reach the logs: `Debug` prints `***` (`Config` derives `Debug`).
#[derive(Clone, PartialEq, Eq)]
pub struct Secret(String);

impl Secret {
    pub fn new(value: impl Into<String>) -> Self {
        Self(value.into())
    }

    pub fn expose(&self) -> &str {
        &self.0
    }
}

impl std::fmt::Debug for Secret {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("***")
    }
}

#[derive(Clone, Debug)]
pub struct Config {
    pub database_url: String,
    pub bind_addr: SocketAddr,
    pub public_url: String,
    pub media_dir: PathBuf,
    /// The web app's built files (`web/dist`), served for browser navigations. `None`: no site.
    pub web_dir: Option<PathBuf>,
    pub ai_provider: String,
    pub ai_url: String,
    pub ai_proxy: Option<String>,
    pub ai_token: Option<Secret>,
    pub ai_model: String,
    pub ai_concurrency: usize,
    pub ai_timeout_secs: u64,
    /// Longest wait for a free AI slot before giving up (`AiError::Busy`).
    pub ai_queue_timeout_secs: u64,
    pub ai_num_ctx: u32,
    /// The key of a hosted provider or an OpenAI-compatible server (`AI_API_KEY`); Ollama's is `AI_TOKEN`.
    pub ai_api_key: Option<Secret>,
    /// Whether @ia may use the internet and run code (`AI_WEB`, `AI_CODE`), on by default.
    pub ai_web: bool,
    pub ai_code: bool,
    /// Calls per day (UTC) to an outside AI service, all people together (`AI_DAILY_REQUESTS`); 0: no limit.
    pub ai_daily_requests: i64,
    /// The program that speaks to the providers (`AI_DIR`), else `ai/` next to the executable. None: not found.
    pub ai_dir: Option<PathBuf>,
    /// The Node.js that runs it (`AI_NODE`), `node` by default.
    pub ai_node: PathBuf,
    /// The key that seals the provider's key in the database (`AI_SETTINGS_KEY_PATH`), created on first use.
    pub ai_settings_key_path: PathBuf,
    /// whisper-server's `/inference` behind the gate (`WHISPER_URL`); None: voice messages are not transcribed.
    pub whisper_url: Option<String>,
    pub whisper_timeout_secs: u64,
    /// Voice audio files older than this many days are deleted (transcript kept); 0 keeps them forever.
    pub voice_audio_retention_days: u32,
    pub apns: Option<ApnsConfig>,
    /// The Firebase service account key (JSON) for Android push (#74); None: no push to Android.
    pub fcm_service_account: Option<PathBuf>,
    /// The push relay (#13, `PUSH_RELAY_URL`): devices that sent a `push_key` get their notifications through it,
    /// sealed. Unset: `DEFAULT_PUSH_RELAY_URL`; `off`: none.
    pub push_relay_url: Option<String>,
    pub auth_rate_burst: u32,
    pub auth_rate_refill_secs: u64,
    pub event_retention_days: i64,
    pub shutdown_grace_secs: u64,
    /// Link preview cards under messages (#121).
    pub link_previews_enabled: bool,
    /// Tests only (no variable, #302): lets link previews reach private IPs and any port (a fake site on 127.0.0.1).
    pub link_previews_allow_private: bool,
    /// AI agents over MCP: `/mcp`, `/oauth/*` and `/.well-known/oauth-*` (`MCP_ENABLED`, on by default).
    pub mcp_enabled: bool,
    /// Tests only (no variable): accepts an `http://127.0.0.1:…` client metadata document.
    pub oauth_allow_insecure_clients: bool,
    /// Alert (#187) when the folder `disk_alert_dir` (the account's home) holds more than this many
    /// GB (10⁹ bytes); 0 = no alert. The group is chosen with `server alert-group` (`disk_alert`).
    pub disk_alert_gb: f64,
    pub disk_alert_dir: PathBuf,
    /// Klipy's API key (`KLIPY_API_KEY`, #13); None: `/gifs/*` and `POST /media` purpose=gif answer 503
    /// `gifs_unavailable`.
    pub klipy_api_key: Option<Secret>,
    /// Klipy's API root (`KLIPY_API_URL`). Tests and e2e only: a fake Klipy.
    pub klipy_api_url: String,
    /// The only host Klipy's files are downloaded from (`KLIPY_FILE_HOST`). Tests and e2e only.
    pub klipy_file_host: String,
    /// Tests and e2e only (`KLIPY_ALLOW_PRIVATE`): Klipy's files over `http://` and from private IPs (127.0.0.1).
    /// Refused with an `https` `PUBLIC_URL` (#302).
    pub klipy_allow_private: bool,
    /// The VAPID private key of Web Push (#70, `WEB_PUSH_KEY_PATH`, PKCS#8 PEM), created at startup when
    /// missing. Default `secrets/web-push-vapid.pem` in the working directory. None (tests): no Web Push.
    pub web_push_key_path: Option<PathBuf>,
    /// The contact given to the push services (`WEB_PUSH_SUBJECT`, `mailto:` or `https://`). Default `PUBLIC_URL`.
    pub web_push_subject: String,
    /// Tests and e2e only (`WEB_PUSH_ALLOW_ANY_ENDPOINT`): any subscription endpoint, `http://127.0.0.1` included.
    /// Refused with an `https` `PUBLIC_URL` (#302).
    pub web_push_allow_any_endpoint: bool,
    /// The person or association running this server (`OPERATOR_NAME`), named on the privacy, help and terms pages
    /// (`legal.rs`). None: « l'exploitant de ce serveur ».
    pub operator_name: Option<String>,
    /// Their contact (`OPERATOR_CONTACT`): an e-mail address or a web address. None: the pages give no contact, and
    /// the server warns at startup.
    pub operator_contact: Option<String>,
    /// The setup code (`SETUP_CODE`): an invitation as long as the server has no human account, so that the first one
    /// is made from a browser. None: not set, or shorter than `MIN_SETUP_CODE_CHARS` (ignored, with a warning).
    pub setup_code: Option<Secret>,
    /// The server's name before its administrator chooses one (`SERVER_NAME`, `server_info.rs`). None: `OPERATOR_NAME`,
    /// else the host of `PUBLIC_URL`.
    pub server_name: Option<String>,
    /// Its short name (`SERVER_SHORT_NAME`), 12 characters at most. None: the first word of the name.
    pub server_short_name: Option<String>,
    /// Its colour (`SERVER_COLOR`), one of `server_info::PALETTE`. None: no colour (an unknown one is ignored).
    pub server_color: Option<String>,
    /// The first human account gets a « Modération » group, chosen as the moderation group when none is. On outside
    /// the tests (no variable): most tests do not expect that group.
    pub auto_moderation_group: bool,
}

/// A shorter `SETUP_CODE` is ignored: it could be guessed while the server waits for its first account.
pub const MIN_SETUP_CODE_CHARS: usize = 12;

/// `SETUP_CODE`, trimmed and in lowercase (the code typed is too, `auth::routes::register`): `Ok(None)` when absent
/// or blank, `Err(len)` when too short to be used.
pub fn setup_code_from(raw: Option<&str>) -> Result<Option<Secret>, usize> {
    match raw.map(str::trim).filter(|v| !v.is_empty()) {
        None => Ok(None),
        Some(code) if code.chars().count() < MIN_SETUP_CODE_CHARS => Err(code.chars().count()),
        Some(code) => Ok(Some(Secret::new(code.to_lowercase()))),
    }
}

/// The apps accept only an invitation code of 16 lowercase hexadecimal characters (`InviteCode.parse`), the format
/// of `auth::generate_invite_code`: another setup code works only from a browser.
pub fn is_app_invite_code(code: &str) -> bool {
    code.len() == 16 && code.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

/// The push relay every server uses unless `PUSH_RELAY_URL` says otherwise (`relay/`, run by the project). Until it
/// answers, a server that holds its own APNs/FCM keys falls back to sending directly.
pub const DEFAULT_PUSH_RELAY_URL: Option<&str> = Some("https://push.bije.dev");

/// `PUSH_RELAY_URL`: unset or blank gives the default relay, `off` none, anything else that address (no final `/`).
pub fn push_relay_url_from(raw: Option<&str>) -> Option<String> {
    match raw.map(str::trim).filter(|v| !v.is_empty()) {
        None => DEFAULT_PUSH_RELAY_URL.map(str::to_string),
        Some(v) if v.eq_ignore_ascii_case("off") => None,
        Some(v) => Some(v.trim_end_matches('/').to_string()),
    }
}

pub const DEFAULT_AI_SETTINGS_KEY_PATH: &str = "secrets/ai-settings.key";
pub const DEFAULT_WEB_PUSH_KEY_PATH: &str = "secrets/web-push-vapid.pem";

fn env_or(key: &str, default: &str) -> String {
    std::env::var(key).ok().filter(|v| !v.is_empty()).unwrap_or_else(|| default.to_string())
}

fn env_nonempty(key: &str) -> Option<String> {
    std::env::var(key).ok().filter(|v| !v.is_empty())
}

fn env_parse<T: std::str::FromStr>(key: &str, default: T) -> anyhow::Result<T>
where
    T::Err: std::fmt::Display,
{
    match std::env::var(key) {
        Ok(v) if !v.is_empty() => v.parse::<T>().map_err(|e| anyhow::anyhow!("{key}: {e}")),
        _ => Ok(default),
    }
}

/// Listen address. When alwaysdata runs the binary as a "User program" site it provides `IP`
/// (an IPv6 address) and `PORT`: when both are set they win. Otherwise `BIND_ADDR`
/// (an `ip:port`). Otherwise `PORT` alone (Railway and most container hosts give only it): every
/// interface, `0.0.0.0:PORT`. Default `127.0.0.1:8080`.
pub fn resolve_bind_addr(ip: Option<&str>, port: Option<&str>, bind_addr: Option<&str>) -> anyhow::Result<SocketAddr> {
    let ip = ip.map(str::trim).filter(|s| !s.is_empty());
    let port = port.map(str::trim).filter(|s| !s.is_empty());
    if let (Some(ip), Some(port)) = (ip, port) {
        let ip = ip.trim_start_matches('[').trim_end_matches(']');
        let ip: IpAddr = ip.parse().with_context(|| format!("IP `{ip}` is not an IP address"))?;
        let port: u16 = port.parse().with_context(|| format!("PORT `{port}` is not a port number"))?;
        return Ok(SocketAddr::new(ip, port));
    }
    let bind_addr = bind_addr.map(str::trim).filter(|s| !s.is_empty());
    if let (None, Some(port)) = (bind_addr, port) {
        let port: u16 = port.parse().with_context(|| format!("PORT `{port}` is not a port number"))?;
        return Ok(SocketAddr::from(([0, 0, 0, 0], port)));
    }
    let raw = bind_addr.unwrap_or("127.0.0.1:8080");
    raw.parse()
        .with_context(|| format!("BIND_ADDR `{raw}` must be ip:port, e.g. 127.0.0.1:8300 or [::]:8300"))
}

/// Loads `.env` from the working directory (or a parent) when there is one. A missing file is
/// fine; a malformed one is an error: silently starting on the code defaults would be worse.
pub fn load_dotenv() -> anyhow::Result<()> {
    match dotenvy::dotenv() {
        Ok(_) => Ok(()),
        Err(e) if e.not_found() => Ok(()),
        Err(e) => Err(anyhow::anyhow!("invalid .env: {e}")),
    }
}

/// Same rule for an explicit file. Returns whether the file existed.
pub fn load_dotenv_file(path: &Path) -> anyhow::Result<bool> {
    match dotenvy::from_path(path) {
        Ok(()) => Ok(true),
        Err(e) if e.not_found() => Ok(false),
        Err(e) => Err(anyhow::anyhow!("invalid {}: {e}", path.display())),
    }
}

/// Creates a file only its owner reads (mode 600). Err: it already exists.
#[cfg(unix)]
pub fn write_private(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    use std::{io::Write, os::unix::fs::OpenOptionsExt};
    let mut file = std::fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(path)?;
    file.write_all(bytes)
}

#[cfg(not(unix))]
pub fn write_private(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    std::fs::write(path, bytes)
}

impl Config {
    pub fn from_env() -> anyhow::Result<Self> {
        let database_url = std::env::var("DATABASE_URL").context("DATABASE_URL is required")?;
        let apns = match std::env::var("APNS_KEY_PATH") {
            Ok(p) if !p.is_empty() => Some(ApnsConfig {
                key_path: PathBuf::from(p),
                key_id: std::env::var("APNS_KEY_ID").context("APNS_KEY_ID")?,
                team_id: std::env::var("APNS_TEAM_ID").context("APNS_TEAM_ID")?,
                bundle_id: std::env::var("APNS_BUNDLE_ID").context("APNS_BUNDLE_ID")?,
                sandbox: env_parse("APNS_SANDBOX", true)?,
            }),
            _ => None,
        };
        let (ip, port) = (env_nonempty("IP"), env_nonempty("PORT"));
        if ip.is_some() && port.is_none() {
            tracing::warn!("IP is set without PORT: ignored, using BIND_ADDR");
        }
        for name in removed_env_vars(|name| std::env::var_os(name).is_some()) {
            tracing::warn!("{name} is set but no longer read from the environment (tests only): ignored");
        }
        let bind_addr = resolve_bind_addr(ip.as_deref(), port.as_deref(), env_nonempty("BIND_ADDR").as_deref())?;
        let setup_code = setup_code_from(env_nonempty("SETUP_CODE").as_deref()).unwrap_or_else(|len| {
            tracing::warn!("SETUP_CODE has {len} characters, at least {MIN_SETUP_CODE_CHARS} are needed: ignored");
            None
        });
        if setup_code.as_ref().is_some_and(|code| !is_app_invite_code(code.expose())) {
            tracing::warn!(
                "SETUP_CODE is not 16 hexadecimal characters: the apps will not accept it, only the browser will"
            );
        }
        let config = Self {
            database_url,
            bind_addr,
            public_url: public_url_from_env(),
            media_dir: PathBuf::from(env_or("MEDIA_DIR", "./media")),
            web_dir: dir_from_env("WEB_DIR", "web", "index.html"),
            ai_provider: env_or("AI_PROVIDER", "none"),
            ai_url: env_or("AI_URL", "http://localhost:11434"),
            ai_proxy: env_nonempty("AI_PROXY"),
            ai_token: env_nonempty("AI_TOKEN").map(Secret::new),
            ai_model: env_nonempty("AI_MODEL").unwrap_or_else(|| {
                let provider = crate::ai::catalog::Provider::by_id(&env_or("AI_PROVIDER", "none"));
                provider.unwrap_or(crate::ai::catalog::Provider::Ollama).default_model().to_string()
            }),
            ai_concurrency: env_parse("AI_CONCURRENCY", 1usize)?,
            ai_timeout_secs: env_parse("AI_TIMEOUT_SECS", 120u64)?,
            ai_queue_timeout_secs: env_parse("AI_QUEUE_TIMEOUT_SECS", 60u64)?,
            ai_num_ctx: env_parse("AI_NUM_CTX", 16384u32)?,
            ai_api_key: env_nonempty("AI_API_KEY").map(|v| Secret::new(v.trim())),
            ai_web: env_parse("AI_WEB", true)?,
            ai_code: env_parse("AI_CODE", true)?,
            ai_daily_requests: env_parse("AI_DAILY_REQUESTS", 1000i64)?,
            ai_dir: dir_from_env("AI_DIR", "ai", "bridge.mjs"),
            ai_node: PathBuf::from(env_or("AI_NODE", "node")),
            ai_settings_key_path: PathBuf::from(env_or("AI_SETTINGS_KEY_PATH", DEFAULT_AI_SETTINGS_KEY_PATH)),
            whisper_url: env_nonempty("WHISPER_URL"),
            whisper_timeout_secs: env_parse("WHISPER_TIMEOUT_SECS", 300u64)?,
            voice_audio_retention_days: env_parse("VOICE_AUDIO_RETENTION_DAYS", 0u32)?,
            apns,
            fcm_service_account: env_nonempty("FCM_SERVICE_ACCOUNT_PATH").map(PathBuf::from),
            push_relay_url: push_relay_url_from(std::env::var("PUSH_RELAY_URL").ok().as_deref()),
            auth_rate_burst: env_parse("AUTH_RATE_BURST", 10u32)?,
            auth_rate_refill_secs: env_parse("AUTH_RATE_REFILL_SECS", 6u64)?,
            event_retention_days: env_parse("EVENT_RETENTION_DAYS", 90i64)?,
            shutdown_grace_secs: env_parse("SHUTDOWN_GRACE_SECS", 30u64)?,
            link_previews_enabled: env_parse("LINK_PREVIEWS_ENABLED", true)?,
            link_previews_allow_private: false,
            mcp_enabled: env_parse("MCP_ENABLED", true)?,
            oauth_allow_insecure_clients: false,
            disk_alert_gb: env_parse("DISK_ALERT_GB", 12f64)?,
            disk_alert_dir: PathBuf::from(env_nonempty("DISK_ALERT_DIR").or_else(|| env_nonempty("HOME")).unwrap_or_else(|| ".".into())),
            klipy_api_key: env_nonempty("KLIPY_API_KEY").map(Secret::new),
            klipy_api_url: env_or("KLIPY_API_URL", crate::gifs::klipy::API_URL),
            klipy_file_host: env_or("KLIPY_FILE_HOST", crate::gifs::klipy::FILE_HOST),
            klipy_allow_private: env_parse("KLIPY_ALLOW_PRIVATE", false)?,
            web_push_key_path: Some(PathBuf::from(env_or("WEB_PUSH_KEY_PATH", DEFAULT_WEB_PUSH_KEY_PATH))),
            web_push_subject: env_nonempty("WEB_PUSH_SUBJECT").unwrap_or_else(public_url_from_env),
            web_push_allow_any_endpoint: env_parse("WEB_PUSH_ALLOW_ANY_ENDPOINT", false)?,
            operator_name: env_nonempty("OPERATOR_NAME").map(|v| v.trim().to_string()).filter(|v| !v.is_empty()),
            operator_contact: env_nonempty("OPERATOR_CONTACT").map(|v| v.trim().to_string()).filter(|v| !v.is_empty()),
            setup_code,
            server_name: env_nonempty("SERVER_NAME").map(|v| v.trim().to_string()).filter(|v| !v.is_empty()),
            server_short_name: env_nonempty("SERVER_SHORT_NAME").map(|v| v.trim().to_string()).filter(|v| !v.is_empty()),
            server_color: env_nonempty("SERVER_COLOR").and_then(|v| {
                let color = crate::server_info::palette_color(&v);
                if color.is_none() {
                    tracing::warn!("SERVER_COLOR {v} is not one of the palette's colours: ignored");
                }
                color
            }),
            auto_moderation_group: true,
        };
        config.check_test_only_switches()?;
        Ok(config)
    }

    /// The switches that lift a protection (anti-SSRF, push endpoints) exist for the tests and the e2e
    /// server on `http://localhost`. With an `https` `PUBLIC_URL` (a real deployment, e.g. a test `.env`
    /// copied to production), one of them on stops the startup (#302).
    pub fn check_test_only_switches(&self) -> anyhow::Result<()> {
        if !self.public_url.trim_start().to_ascii_lowercase().starts_with("https://") {
            return Ok(());
        }
        let on: Vec<&str> = [
            ("KLIPY_ALLOW_PRIVATE", self.klipy_allow_private),
            ("WEB_PUSH_ALLOW_ANY_ENDPOINT", self.web_push_allow_any_endpoint),
            ("link_previews_allow_private", self.link_previews_allow_private),
            ("oauth_allow_insecure_clients", self.oauth_allow_insecure_clients),
        ]
        .into_iter()
        .filter_map(|(name, value)| value.then_some(name))
        .collect();
        if on.is_empty() {
            return Ok(());
        }
        anyhow::bail!(
            "{} must stay off with an https PUBLIC_URL ({}): tests and e2e only, remove it from the environment / .env",
            on.join(", "),
            self.public_url
        )
    }

    /// Config for tests: everything local, AI disabled, push disabled, generous rate limit.
    pub fn for_tests(database_url: String, media_dir: PathBuf) -> Self {
        Self {
            database_url,
            bind_addr: SocketAddr::from(([127, 0, 0, 1], 0)),
            public_url: "http://localhost".into(),
            media_dir,
            web_dir: None,
            ai_provider: "none".into(),
            ai_url: String::new(),
            ai_proxy: None,
            ai_token: None,
            ai_model: "fake-model".into(),
            ai_concurrency: 1,
            ai_timeout_secs: 5,
            ai_queue_timeout_secs: 5,
            ai_num_ctx: 16384,
            ai_api_key: None,
            ai_web: true,
            ai_code: true,
            ai_daily_requests: 1000,
            ai_dir: None,
            ai_node: PathBuf::from("node"),
            ai_settings_key_path: PathBuf::from(DEFAULT_AI_SETTINGS_KEY_PATH),
            whisper_url: None,
            whisper_timeout_secs: 5,
            voice_audio_retention_days: 0,
            apns: None,
            fcm_service_account: None,
            push_relay_url: None,
            auth_rate_burst: 10_000,
            auth_rate_refill_secs: 1,
            event_retention_days: 90,
            shutdown_grace_secs: 5,
            link_previews_enabled: true,
            link_previews_allow_private: false,
            mcp_enabled: true,
            oauth_allow_insecure_clients: false,
            disk_alert_gb: 12.0,
            disk_alert_dir: PathBuf::from("."),
            klipy_api_key: None,
            klipy_api_url: crate::gifs::klipy::API_URL.into(),
            klipy_file_host: crate::gifs::klipy::FILE_HOST.into(),
            klipy_allow_private: false,
            web_push_key_path: None,
            web_push_subject: "http://localhost".into(),
            web_push_allow_any_endpoint: false,
            operator_name: None,
            operator_contact: None,
            setup_code: None,
            server_name: None,
            server_short_name: None,
            server_color: None,
            auto_moderation_group: false,
        }
    }
}

/// Variables the server used to read and now ignores, still set in the environment (#302): worth a
/// warning, so that a local debugging session is not misled.
fn removed_env_vars(is_set: impl Fn(&str) -> bool) -> Vec<&'static str> {
    ["LINK_PREVIEWS_ALLOW_PRIVATE"].into_iter().filter(|name| is_set(name)).collect()
}

/// `PUBLIC_URL`; else, on Railway, `https://` + the domain it gives the service (`RAILWAY_PUBLIC_DOMAIN`), so a
/// one-click deployment needs no address typed in; else `http://localhost:8080`.
fn public_url_from_env() -> String {
    public_url_from(env_nonempty("PUBLIC_URL").as_deref(), env_nonempty("RAILWAY_PUBLIC_DOMAIN").as_deref())
}

pub fn public_url_from(public_url: Option<&str>, railway_domain: Option<&str>) -> String {
    let trimmed = |v: Option<&str>| v.map(str::trim).filter(|v| !v.is_empty()).map(str::to_string);
    trimmed(public_url)
        .or_else(|| trimmed(railway_domain).map(|domain| format!("https://{domain}")))
        .unwrap_or_else(|| "http://localhost:8080".into())
}

/// The folder named by `var`, else `name/` next to the executable (where the release archive puts it), if it holds
/// `file`.
fn dir_from_env(var: &str, name: &str, file: &str) -> Option<PathBuf> {
    let dir = match env_nonempty(var) {
        Some(dir) => PathBuf::from(dir),
        None => std::env::current_exe().ok()?.parent()?.join(name),
    };
    dir.join(file).is_file().then_some(dir)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn push_relay_url_default_off_or_given() {
        assert_eq!(push_relay_url_from(None), DEFAULT_PUSH_RELAY_URL.map(str::to_string));
        assert_eq!(push_relay_url_from(Some("  ")), DEFAULT_PUSH_RELAY_URL.map(str::to_string));
        assert_eq!(push_relay_url_from(Some("off")), None);
        assert_eq!(push_relay_url_from(Some("OFF")), None);
        assert_eq!(push_relay_url_from(Some("https://relay.example.org/")), Some("https://relay.example.org".into()));
    }

    #[test]
    fn removed_variables_still_set_are_reported() {
        assert_eq!(removed_env_vars(|_| false), Vec::<&str>::new());
        assert_eq!(removed_env_vars(|name| name == "LINK_PREVIEWS_ALLOW_PRIVATE"), vec!["LINK_PREVIEWS_ALLOW_PRIVATE"]);
    }

    #[test]
    fn klipy_defaults_and_key_never_in_debug() {
        let mut c = Config::for_tests("postgres://x".into(), PathBuf::from("/tmp"));
        assert!(c.klipy_api_key.is_none(), "no GIF search in tests unless a test asks for it");
        assert_eq!(c.klipy_api_url, "https://api.klipy.com/api/v1");
        assert_eq!(c.klipy_file_host, "static.klipy.com");
        assert!(!c.klipy_allow_private);
        c.klipy_api_key = Some(Secret::new("klipy-very-secret"));
        assert!(!format!("{c:?}").contains("klipy-very-secret"));
    }

    /// #302: a test-only switch copied into the production `.env` stops the server.
    #[test]
    fn test_only_switches_refuse_an_https_public_url() {
        let mut c = Config::for_tests("postgres://x".into(), PathBuf::from("/tmp"));
        c.public_url = "https://bije.example.org".into();
        assert!(c.check_test_only_switches().is_ok(), "all off: fine");
        c.klipy_allow_private = true;
        let err = c.check_test_only_switches().unwrap_err().to_string();
        assert!(err.contains("KLIPY_ALLOW_PRIVATE") && !err.contains("WEB_PUSH"), "{err}");
        c.web_push_allow_any_endpoint = true;
        let err = c.check_test_only_switches().unwrap_err().to_string();
        assert!(err.contains("KLIPY_ALLOW_PRIVATE") && err.contains("WEB_PUSH_ALLOW_ANY_ENDPOINT"), "{err}");
        c.public_url = "HTTPS://bije.example.org".into();
        assert!(c.check_test_only_switches().is_err(), "scheme in capitals");
        c.klipy_allow_private = false;
        c.web_push_allow_any_endpoint = false;
        c.link_previews_allow_private = true;
        assert!(c.check_test_only_switches().unwrap_err().to_string().contains("link_previews_allow_private"));
        // The e2e server: http://localhost.
        c.public_url = "http://localhost:8399".into();
        c.klipy_allow_private = true;
        c.web_push_allow_any_endpoint = true;
        assert!(c.check_test_only_switches().is_ok());
    }

    #[test]
    fn setup_code_is_trimmed_and_ignored_when_too_short() {
        assert_eq!(setup_code_from(None), Ok(None));
        assert_eq!(setup_code_from(Some("   ")), Ok(None));
        assert_eq!(setup_code_from(Some("short")), Err(5));
        assert_eq!(setup_code_from(Some("12345678901")), Err(11));
        assert_eq!(setup_code_from(Some(" 123456789012 ")).unwrap().unwrap().expose(), "123456789012");
        assert_eq!(setup_code_from(Some(" 0123456789ABCDEF ")).unwrap().unwrap().expose(), "0123456789abcdef");
        let mut c = Config::for_tests("postgres://x".into(), PathBuf::from("/tmp"));
        c.setup_code = Some(Secret::new("setup-very-secret"));
        assert!(!format!("{c:?}").contains("setup-very-secret"));
    }

    #[test]
    fn only_16_lowercase_hex_characters_make_an_app_invite_code() {
        assert!(is_app_invite_code("0123456789abcdef"));
        assert!(!is_app_invite_code("0123456789ABCDEF"));
        assert!(!is_app_invite_code("0123456789abcde"));
        assert!(!is_app_invite_code("0123456789abcdef0"));
        assert!(!is_app_invite_code("setup-code-01234"));
        assert!(is_app_invite_code(&crate::auth::generate_invite_code()));
    }

    #[test]
    fn ai_token_never_shows_in_debug() {
        let mut c = Config::for_tests("postgres://x".into(), PathBuf::from("/tmp"));
        c.ai_token = Some(Secret::new("t0k3n-very-secret"));
        c.ai_api_key = Some(Secret::new("sk-very-secret"));
        let dbg = format!("{c:?}");
        assert!(!dbg.contains("t0k3n-very-secret"), "{dbg}");
        assert!(dbg.contains("ai_token: Some(***)"), "{dbg}");
        assert!(dbg.contains("ai_api_key: Some(***)") && !dbg.contains("sk-very-secret"), "{dbg}");
        assert_eq!(c.ai_token.as_ref().unwrap().expose(), "t0k3n-very-secret");
    }

    #[test]
    fn ip_and_port_win_over_bind_addr() {
        let addr = resolve_bind_addr(Some("127.0.0.2"), Some("9000"), Some("127.0.0.1:8080")).unwrap();
        assert_eq!(addr, "127.0.0.2:9000".parse::<SocketAddr>().unwrap());
    }

    #[test]
    fn ipv6_ip_is_parsed_with_or_without_brackets() {
        let addr = resolve_bind_addr(Some("2a00:b6e0:1:20:3::1"), Some("8100"), None).unwrap();
        assert!(addr.is_ipv6());
        assert_eq!(addr, SocketAddr::new("2a00:b6e0:1:20:3::1".parse().unwrap(), 8100));
        let addr = resolve_bind_addr(Some("[::1]"), Some(" 8100 "), None).unwrap();
        assert_eq!(addr, "[::1]:8100".parse::<SocketAddr>().unwrap());
    }

    #[test]
    fn falls_back_to_bind_addr_then_default() {
        assert_eq!(resolve_bind_addr(None, None, Some("[::]:8300")).unwrap(), "[::]:8300".parse::<SocketAddr>().unwrap());
        assert_eq!(resolve_bind_addr(None, None, None).unwrap(), "127.0.0.1:8080".parse::<SocketAddr>().unwrap());
        assert_eq!(resolve_bind_addr(Some(""), Some(""), Some("")).unwrap(), "127.0.0.1:8080".parse::<SocketAddr>().unwrap());
        // Only one of the pair: ignored, BIND_ADDR is used.
        assert_eq!(resolve_bind_addr(Some("::1"), None, Some("127.0.0.1:8300")).unwrap(), "127.0.0.1:8300".parse::<SocketAddr>().unwrap());
        assert_eq!(resolve_bind_addr(None, Some("9000"), Some("127.0.0.1:8300")).unwrap(), "127.0.0.1:8300".parse::<SocketAddr>().unwrap());
    }

    /// Railway and most container hosts give `PORT` alone: every interface, on that port.
    #[test]
    fn port_alone_listens_on_every_interface() {
        assert_eq!(resolve_bind_addr(None, Some("8080"), None).unwrap(), "0.0.0.0:8080".parse::<SocketAddr>().unwrap());
        assert_eq!(resolve_bind_addr(Some(""), Some(" 3000 "), Some("")).unwrap(), "0.0.0.0:3000".parse::<SocketAddr>().unwrap());
        assert!(resolve_bind_addr(None, Some("http"), None).is_err());
    }

    #[test]
    fn public_url_falls_back_to_the_railway_domain() {
        assert_eq!(public_url_from(Some("https://bije.example.org"), Some("x.up.railway.app")), "https://bije.example.org");
        assert_eq!(public_url_from(None, Some("bije-production.up.railway.app")), "https://bije-production.up.railway.app");
        assert_eq!(public_url_from(Some(" "), Some(" ")), "http://localhost:8080");
        assert_eq!(public_url_from(None, None), "http://localhost:8080");
    }

    #[test]
    fn rejects_garbage() {
        assert!(resolve_bind_addr(Some("not-an-ip"), Some("80"), None).is_err());
        assert!(resolve_bind_addr(Some("::1"), Some("99999"), None).is_err());
        assert!(resolve_bind_addr(None, None, Some("localhost:8080")).is_err());
    }

    #[test]
    fn dotenv_missing_is_ok_and_broken_is_an_error() {
        let dir = tempfile::tempdir().unwrap();
        assert!(!load_dotenv_file(&dir.path().join(".env")).unwrap());

        let good = dir.path().join("good.env");
        std::fs::write(&good, "BIJE_TEST_DOTENV_OK='a$b'\n").unwrap();
        assert!(load_dotenv_file(&good).unwrap());
        // Single quotes: no `$` expansion (the production DATABASE_URL relies on it).
        assert_eq!(std::env::var("BIJE_TEST_DOTENV_OK").unwrap(), "a$b");

        let bad = dir.path().join("bad.env");
        std::fs::write(&bad, "BIJE_TEST_DOTENV_BAD=1\n<><><>\n").unwrap();
        assert!(load_dotenv_file(&bad).is_err());
    }
}
