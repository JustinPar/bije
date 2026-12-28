//! The Node process that speaks to the AI providers with the AI SDK (`ai/`): started on the first call, watched,
//! started again when it dies. One JSON object per line on its stdin and stdout (`ai/src/protocol.ts`): no port that
//! another account of a shared host could call, and the provider's key is neither in its arguments nor in its
//! environment. Node's permission model leaves it the network only: no file but its own, no child process.

use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    process::Stdio,
    sync::{
        atomic::{AtomicU64, Ordering},
        Arc, Mutex, Weak,
    },
    time::{Duration, Instant},
};

use async_trait::async_trait;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    process::{Child, Command},
    sync::{mpsc, oneshot},
};

use super::{catalog::Provider, AiRequest};
use crate::config::Secret;

/// `node --permission` exists from this version.
pub const MIN_NODE: (u32, u32) = (22, 13);
/// From the start of the process to its first line.
const START_TIMEOUT: Duration = Duration::from_secs(15);
/// Without a usable Node or without the program, starting is tried again this often at most.
const NO_RUNTIME_RETRY: Duration = Duration::from_secs(30);
/// After a crash: doubled each time, up to `CRASH_RETRY_MAX`; back to the first once a process lived `STABLE_AFTER`.
const CRASH_RETRY: Duration = Duration::from_millis(500);
const CRASH_RETRY_MAX: Duration = Duration::from_secs(60);
const STABLE_AFTER: Duration = Duration::from_secs(60);

/// Why a call failed. The first ones are the Node process's (`ErrorKind` in `ai/src/protocol.ts`), the last ones ours.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, utoipa::ToSchema)]
#[serde(rename_all = "snake_case")]
pub enum FailureKind {
    /// No credit left, or a spending limit reached.
    Quota,
    /// The key is wrong, revoked or not allowed to do this.
    Auth,
    /// Too many requests for now.
    RateLimited,
    /// The provider answers but is overloaded or down (5xx).
    Overloaded,
    /// No answer at all: network, DNS, TLS.
    Unreachable,
    /// The provider does not know this model, or this key has no access to it.
    Model,
    /// More text than the model can read.
    TooLong,
    /// The provider's safety rules stopped the answer.
    Refused,
    /// Any other refusal of the request.
    Rejected,
    /// An answer, but unusable.
    Malformed,
    Cancelled,
    /// No answer within `AI_TIMEOUT_SECS`.
    Timeout,
    /// The server has no usable Node.js, or its AI program is missing (`detail`).
    NoRuntime,
    /// The AI program stopped.
    Crashed,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct Failure {
    pub kind: FailureKind,
    /// The provider's HTTP status.
    #[serde(default)]
    pub status: Option<u16>,
    /// The provider's own words, only when asked for (the administrator's test).
    #[serde(default)]
    pub detail: Option<String>,
}

impl Failure {
    pub fn new(kind: FailureKind) -> Self {
        Self { kind, status: None, detail: None }
    }

    fn because(kind: FailureKind, detail: impl Into<String>) -> Self {
        Self { kind, status: None, detail: Some(detail.into()) }
    }
}

/// Which model to call, and how. `Debug` hides the key.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ModelConfig {
    pub provider: Provider,
    pub model: String,
    pub api_key: Option<Secret>,
    pub base_url: Option<String>,
    /// HTTP proxy to a self-hosted model (`AI_PROXY`).
    pub proxy: Option<String>,
    pub num_ctx: u32,
}

impl ModelConfig {
    fn json(&self) -> Value {
        let mut out = json!({ "provider": self.provider.id(), "model": self.model });
        if let Some(key) = &self.api_key {
            out["apiKey"] = json!(key.expose());
        }
        if let Some(url) = &self.base_url {
            out["baseUrl"] = json!(url);
        }
        if let Some(proxy) = &self.proxy {
            out["proxy"] = json!(proxy);
        }
        if self.provider == Provider::Ollama {
            out["numCtx"] = json!(self.num_ctx);
        }
        out
    }
}

/// What the model may use while it answers.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Tools {
    pub web: bool,
    pub code: bool,
    /// Added to the prompt only when the model really gets them.
    pub notice: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Deserialize)]
pub struct Source {
    pub url: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Generated {
    pub text: String,
    /// The pages the answer relies on.
    pub sources: Vec<Source>,
    pub input_tokens: u64,
    pub output_tokens: u64,
    /// Tools really given to the model.
    pub web: bool,
    pub code: bool,
}

/// One call to a model: the Node process, or a fake in the tests.
#[async_trait]
pub trait Engine: Send + Sync {
    /// `with_detail`: a failure carries the provider's own words. Only for a request that holds nobody's messages.
    async fn generate(&self, config: &ModelConfig, req: &AiRequest, tools: Option<&Tools>, with_detail: bool) -> Result<Generated, Failure>;
    /// Whether a self-hosted model's server answers.
    async fn reachable(&self, config: &ModelConfig) -> Result<bool, Failure>;
    /// Whether calls can be made at all (Node and the program are there).
    async fn ready(&self) -> Result<(), Failure>;
}

// --- The process ----------------------------------------------------------------------------------------------------

type Waiting = HashMap<u64, oneshot::Sender<Result<Value, Failure>>>;

/// A running process.
struct Link {
    lines: mpsc::UnboundedSender<String>,
    /// None once the process is gone.
    waiting: Mutex<Option<Waiting>>,
}

impl Link {
    fn waiting(&self) -> std::sync::MutexGuard<'_, Option<Waiting>> {
        self.waiting.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn alive(&self) -> bool {
        self.waiting().is_some()
    }

    /// The process is gone: every call under way fails (its sender is dropped).
    fn close(&self) {
        self.waiting().take();
    }
}

/// A call under way; dropped before its answer (timeout, a newer question…), it tells the process to stop.
struct Call {
    link: Arc<Link>,
    id: u64,
}

impl Drop for Call {
    fn drop(&mut self) {
        let unanswered = self.link.waiting().as_mut().is_some_and(|w| w.remove(&self.id).is_some());
        if unanswered {
            let _ = self.link.lines.send(json!({ "id": self.id, "op": "cancel" }).to_string());
        }
    }
}

#[derive(Default)]
struct Current {
    link: Option<Arc<Link>>,
    started: Option<Instant>,
    crashes: u32,
    /// No new start before this instant, and what to answer until then.
    blocked: Option<(Instant, Failure)>,
}

pub struct Bridge {
    node: PathBuf,
    /// The folder of `bridge.mjs`; None: not found next to the executable, nor `AI_DIR`.
    dir: Option<PathBuf>,
    current: tokio::sync::Mutex<Current>,
    next_id: AtomicU64,
}

impl Bridge {
    pub fn new(node: PathBuf, dir: Option<PathBuf>) -> Self {
        Self { node, dir, current: Default::default(), next_id: AtomicU64::new(1) }
    }

    /// The running process, started if needed.
    async fn link(&self) -> Result<Arc<Link>, Failure> {
        let mut current = self.current.lock().await;
        if let Some(link) = current.link.as_ref().filter(|l| l.alive()) {
            return Ok(link.clone());
        }
        if current.link.take().is_some() {
            let lived = current.started.map_or(Duration::ZERO, |t| t.elapsed());
            current.crashes = if lived >= STABLE_AFTER { 1 } else { current.crashes + 1 };
            // The first restart is immediate.
            if current.crashes > 1 {
                let wait = CRASH_RETRY.saturating_mul(1 << (current.crashes - 2).min(10)).min(CRASH_RETRY_MAX);
                current.blocked = Some((Instant::now() + wait, Failure::new(FailureKind::Crashed)));
            }
        }
        if let Some((until, failure)) = &current.blocked {
            if Instant::now() < *until {
                return Err(failure.clone());
            }
        }
        match self.start().await {
            Ok(link) => {
                current.link = Some(link.clone());
                current.started = Some(Instant::now());
                current.blocked = None;
                Ok(link)
            }
            Err(failure) => {
                tracing::error!(kind = ?failure.kind, detail = failure.detail.as_deref(), "the AI process did not start");
                current.blocked = Some((Instant::now() + NO_RUNTIME_RETRY, failure.clone()));
                Err(failure)
            }
        }
    }

    async fn start(&self) -> Result<Arc<Link>, Failure> {
        let no_runtime = |detail: String| Failure::because(FailureKind::NoRuntime, detail);
        let bundle = self
            .dir
            .as_ref()
            // Resolved: Node checks the real path against the folder it may read.
            .and_then(|dir| dir.join("bridge.mjs").canonicalize().ok())
            .ok_or_else(|| no_runtime("bridge.mjs not found (AI_DIR)".into()))?;
        let version = node_version(&self.node).await.map_err(&no_runtime)?;
        let args = permission_args(&version, bundle.parent().unwrap_or(Path::new("/"))).map_err(&no_runtime)?;
        let mut command = Command::new(&self.node);
        command.args(args).arg("--max-old-space-size=256").arg(&bundle);
        command.env_clear().envs(kept_env()).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped()).kill_on_drop(true);
        // Its own group: a Ctrl-C or a stop sent to ours leaves the last answers time to come.
        #[cfg(unix)]
        command.process_group(0);
        let mut child = command.spawn().map_err(|e| no_runtime(format!("{}: {e}", self.node.display())))?;

        let (Some(mut stdin), Some(stdout), Some(stderr)) = (child.stdin.take(), child.stdout.take(), child.stderr.take()) else {
            return Err(Failure::new(FailureKind::Crashed));
        };
        // It writes what it cannot answer: never a message nor a key (`ai/src/main.ts`).
        tokio::spawn(async move {
            let mut lines = BufReader::new(stderr).lines();
            while let Ok(Some(line)) = lines.next_line().await {
                tracing::warn!(line = %line.chars().take(500).collect::<String>(), "ai process");
            }
        });
        let mut lines = BufReader::new(stdout).lines();
        let first = tokio::time::timeout(START_TIMEOUT, lines.next_line()).await;
        let ready = matches!(&first, Ok(Ok(Some(line))) if serde_json::from_str::<Value>(line).is_ok_and(|v| v["ready"] == true));
        if !ready {
            return Err(Failure::because(FailureKind::Crashed, "the AI process stopped before it was ready"));
        }
        tracing::info!(node = %version, "AI process started");

        let (tx, mut rx) = mpsc::unbounded_channel::<String>();
        let link = Arc::new(Link { lines: tx, waiting: Mutex::new(Some(Waiting::new())) });
        // Ends when the link is dropped or the process gone; its stdin then closes, which stops it.
        tokio::spawn(async move {
            while let Some(mut line) = rx.recv().await {
                line.push('\n');
                if stdin.write_all(line.as_bytes()).await.is_err() {
                    break;
                }
            }
        });
        tokio::spawn(read(child, lines, Arc::downgrade(&link)));
        Ok(link)
    }

    async fn call(&self, op: &str, mut body: Value) -> Result<Value, Failure> {
        let link = self.link().await?;
        let id = self.next_id.fetch_add(1, Ordering::Relaxed);
        body["id"] = json!(id);
        body["op"] = json!(op);
        let (tx, rx) = oneshot::channel();
        match link.waiting().as_mut() {
            Some(waiting) => waiting.insert(id, tx),
            None => return Err(Failure::new(FailureKind::Crashed)),
        };
        let call = Call { link, id };
        let _ = call.link.lines.send(body.to_string());
        rx.await.unwrap_or_else(|_| Err(Failure::new(FailureKind::Crashed)))
    }
}

/// Gives each answer to its call, until the process ends.
async fn read(mut child: Child, mut lines: tokio::io::Lines<BufReader<tokio::process::ChildStdout>>, link: Weak<Link>) {
    #[derive(Deserialize)]
    struct Answer {
        id: u64,
        ok: Option<Value>,
        error: Option<Failure>,
    }
    while let Ok(Some(line)) = lines.next_line().await {
        let Some(link) = link.upgrade() else { break };
        let Ok(answer) = serde_json::from_str::<Answer>(&line) else {
            tracing::warn!("unreadable line from the AI process");
            continue;
        };
        // None: the call was given up meanwhile.
        let Some(tx) = link.waiting().as_mut().and_then(|w| w.remove(&answer.id)) else { continue };
        let _ = tx.send(match (answer.ok, answer.error) {
            (Some(ok), _) => Ok(ok),
            (None, Some(failure)) => Err(failure),
            (None, None) => Err(Failure::new(FailureKind::Malformed)),
        });
    }
    if let Some(link) = link.upgrade() {
        link.close();
        let _ = child.start_kill();
        let status = child.wait().await.map(|s| s.to_string()).unwrap_or_default();
        tracing::error!(%status, "the AI process stopped; the next call starts another one");
    }
}

/// `v22.13.0`, from `node --version`.
async fn node_version(node: &Path) -> Result<String, String> {
    let mut command = Command::new(node);
    command.arg("--version").env_clear().envs(kept_env()).stdin(Stdio::null()).kill_on_drop(true);
    match tokio::time::timeout(START_TIMEOUT, command.output()).await {
        Ok(Ok(out)) if out.status.success() => Ok(String::from_utf8_lossy(&out.stdout).trim().to_string()),
        Ok(Ok(out)) => Err(format!("{} --version: {}", node.display(), out.status)),
        Ok(Err(e)) => Err(format!("{}: {e}", node.display())),
        Err(_) => Err(format!("{} --version: no answer", node.display())),
    }
}

/// The flags that leave Node the network and its own folder, nothing else. Err: too old to have them.
fn permission_args(version: &str, dir: &Path) -> Result<Vec<String>, String> {
    let mut numbers = version.trim_start_matches('v').split('.').map(|n| n.parse::<u32>().unwrap_or(0));
    let (major, minor) = (numbers.next().unwrap_or(0), numbers.next().unwrap_or(0));
    if (major, minor) < MIN_NODE || (major == 23 && minor < 5) {
        return Err(format!("Node.js {version} is too old, {}.{} or later is needed (AI_NODE)", MIN_NODE.0, MIN_NODE.1));
    }
    let mut args = vec!["--permission".to_string(), format!("--allow-fs-read={}/*", dir.display())];
    if major >= 25 {
        args.push("--allow-net".into());
    }
    Ok(args)
}

/// The few variables Node needs, or the host's `node` launcher to pick its version (`NODEJS_VERSION`: alwaysdata); never
/// ours (`DATABASE_URL`, the keys).
fn kept_env() -> impl Iterator<Item = (&'static str, std::ffi::OsString)> {
    ["PATH", "TZ", "LANG", "NODEJS_VERSION", "NODE_EXTRA_CA_CERTS"].into_iter().filter_map(|name| Some((name, std::env::var_os(name)?)))
}

#[async_trait]
impl Engine for Bridge {
    async fn generate(&self, config: &ModelConfig, req: &AiRequest, tools: Option<&Tools>, with_detail: bool) -> Result<Generated, Failure> {
        #[derive(Deserialize)]
        struct Usage {
            input: u64,
            output: u64,
        }
        #[derive(Deserialize)]
        struct Given {
            web: bool,
            code: bool,
        }
        #[derive(Deserialize)]
        struct Ok_ {
            text: String,
            sources: Vec<Source>,
            usage: Usage,
            tools: Given,
        }
        let mut request = json!({ "system": req.system, "messages": req.messages, "maxTokens": req.max_tokens });
        if let Some(format) = &req.format {
            request["format"] = format.clone();
        }
        if let Some(tools) = tools {
            request["tools"] = json!({ "web": tools.web, "code": tools.code });
            request["toolsNotice"] = json!(tools.notice);
        }
        let answer = self.call("generate", json!({ "config": config.json(), "request": request, "withDetail": with_detail })).await?;
        let ok: Ok_ = serde_json::from_value(answer).map_err(|_| Failure::new(FailureKind::Malformed))?;
        Ok(Generated {
            text: ok.text,
            sources: ok.sources,
            input_tokens: ok.usage.input,
            output_tokens: ok.usage.output,
            web: ok.tools.web,
            code: ok.tools.code,
        })
    }

    async fn reachable(&self, config: &ModelConfig) -> Result<bool, Failure> {
        Ok(self.call("reachable", json!({ "config": config.json() })).await?["reachable"] == true)
    }

    async fn ready(&self) -> Result<(), Failure> {
        self.link().await.map(|_| ())
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use crate::ai::{AiMessage, Role};

    /// A stand-in for `node`: `--version`, then one answer per line by `case` on the line.
    fn node(dir: &Path, version: &str, answers: &str) -> PathBuf {
        use std::os::unix::fs::PermissionsExt;
        let path = dir.join("node");
        let script = format!(
            "#!/bin/sh\n[ \"$1\" = --version ] && {{ echo {version}; exit 0; }}\necho \"$@\" >> '{log}'\nenv >> '{log}.env'\n\
             echo '{{\"ready\":true}}'\nwhile read -r line; do\n  echo \"$line\" >> '{log}'\n  \
             id=$(echo \"$line\" | sed 's/.*\"id\":\\([0-9]*\\).*/\\1/')\n  case \"$line\" in\n{answers}\n  esac\ndone\n",
            log = dir.join("log").display(),
        );
        std::fs::write(&path, script).unwrap();
        std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o755)).unwrap();
        std::fs::write(dir.join("bridge.mjs"), "").unwrap();
        path
    }

    const OK: &str = r#"*'"generate"'*) echo "{\"id\":$id,\"ok\":{\"text\":\"salut\",\"sources\":[{\"url\":\"https://a.example\",\"title\":\"A\"}],\"usage\":{\"input\":3,\"output\":2},\"tools\":{\"web\":true,\"code\":false}}}";;"#;

    fn bridge(dir: &Path, version: &str, answers: &str) -> Bridge {
        Bridge::new(node(dir, version, answers), Some(dir.to_path_buf()))
    }

    fn config() -> ModelConfig {
        ModelConfig {
            provider: Provider::Anthropic,
            model: "m".into(),
            api_key: Some(Secret::new("sk-very-secret")),
            base_url: None,
            proxy: None,
            num_ctx: 16384,
        }
    }

    fn request(text: &str) -> AiRequest {
        AiRequest { system: "s".into(), messages: vec![AiMessage { role: Role::User, content: text.into() }], max_tokens: 10, ..Default::default() }
    }

    fn log(dir: &Path) -> String {
        std::fs::read_to_string(dir.join("log")).unwrap_or_default()
    }

    async fn until(what: &str, done: impl Fn() -> bool) {
        for _ in 0..200 {
            if done() {
                return;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        panic!("never happened: {what}");
    }

    #[tokio::test]
    async fn answers_come_back_and_the_key_stays_out_of_arguments_and_environment() {
        let dir = tempfile::tempdir().unwrap();
        let b = bridge(dir.path(), "v22.13.0", OK);
        let tools = Tools { web: true, code: true, notice: "outils".into() };
        let out = b.generate(&config(), &request("bonjour"), Some(&tools), false).await.unwrap();
        assert_eq!((out.text.as_str(), out.input_tokens, out.output_tokens, out.web, out.code), ("salut", 3, 2, true, false));
        assert_eq!(out.sources, [Source { url: "https://a.example".into() }]);
        let log = log(dir.path());
        let (args, sent) = log.split_once('\n').unwrap();
        assert!(args.contains("--permission") && args.contains("--allow-fs-read=") && !args.contains("--allow-net"), "{args}");
        assert!(!args.contains("sk-very-secret"));
        let sent: Value = serde_json::from_str(sent.trim()).unwrap();
        assert_eq!(sent["config"], json!({ "provider": "anthropic", "model": "m", "apiKey": "sk-very-secret" }));
        assert_eq!(sent["request"]["tools"], json!({ "web": true, "code": true }));
        assert_eq!(sent["request"]["toolsNotice"], "outils");
        assert_eq!(sent["request"]["messages"], json!([{ "role": "user", "content": "bonjour" }]));
        let env = std::fs::read_to_string(dir.path().join("log.env")).unwrap();
        assert!(!env.contains("sk-very-secret") && !env.contains("DATABASE_URL") && !env.contains("HOME="), "{env}");
        assert!(!format!("{:?}", config()).contains("sk-very-secret"));
    }

    #[tokio::test]
    async fn a_failure_keeps_its_kind_and_status() {
        let dir = tempfile::tempdir().unwrap();
        let b = bridge(dir.path(), "v24.1.0", r#"*) echo "{\"id\":$id,\"error\":{\"kind\":\"quota\",\"status\":402}}";;"#);
        let failure = b.generate(&config(), &request("x"), None, false).await.unwrap_err();
        assert_eq!(failure, Failure { kind: FailureKind::Quota, status: Some(402), detail: None });
    }

    #[tokio::test]
    async fn a_call_given_up_is_cancelled() {
        let dir = tempfile::tempdir().unwrap();
        let b = bridge(dir.path(), "v22.13.0", "*slow*) ;;");
        let given_up = tokio::time::timeout(Duration::from_millis(300), b.generate(&config(), &request("slow"), None, false)).await;
        assert!(given_up.is_err());
        until("cancel", || log(dir.path()).contains(r#"{"id":1,"op":"cancel"}"#)).await;
    }

    #[tokio::test]
    async fn a_crash_fails_the_call_and_the_next_one_starts_again() {
        let dir = tempfile::tempdir().unwrap();
        let b = bridge(dir.path(), "v22.13.0", &format!("*boom*) exit 3;;\n{OK}"));
        let failure = b.generate(&config(), &request("boom"), None, false).await.unwrap_err();
        assert_eq!(failure.kind, FailureKind::Crashed);
        assert!(b.generate(&config(), &request("ok"), None, false).await.is_ok(), "restarted at once the first time");
        // A process that keeps dying is not started again and again.
        assert!(b.generate(&config(), &request("boom"), None, false).await.is_err());
        let started = log(dir.path()).matches("--permission").count();
        assert_eq!(b.generate(&config(), &request("ok"), None, false).await.unwrap_err().kind, FailureKind::Crashed);
        assert_eq!(log(dir.path()).matches("--permission").count(), started, "no start during the pause");
        tokio::time::sleep(CRASH_RETRY).await;
        assert!(b.generate(&config(), &request("ok"), None, false).await.is_ok());
    }

    #[tokio::test]
    async fn without_a_usable_node_every_call_says_so() {
        let dir = tempfile::tempdir().unwrap();
        let old = bridge(dir.path(), "v20.11.0", OK);
        let failure = old.ready().await.unwrap_err();
        assert_eq!(failure.kind, FailureKind::NoRuntime);
        assert!(failure.detail.unwrap().contains("v20.11.0"));
        let missing = Bridge::new(dir.path().join("nowhere"), Some(dir.path().to_path_buf()));
        assert_eq!(missing.ready().await.unwrap_err().kind, FailureKind::NoRuntime);
        let no_program = Bridge::new(dir.path().join("node"), None);
        assert_eq!(no_program.ready().await.unwrap_err().kind, FailureKind::NoRuntime);
    }

    #[test]
    fn node_gets_the_network_and_its_folder_only() {
        let dir = Path::new("/srv/ai");
        assert_eq!(permission_args("v22.13.1", dir).unwrap(), ["--permission", "--allow-fs-read=/srv/ai/*"]);
        assert_eq!(permission_args("v25.2.0", dir).unwrap(), ["--permission", "--allow-fs-read=/srv/ai/*", "--allow-net"]);
        for old in ["v18.20.0", "v22.12.0", "v23.4.0", ""] {
            assert!(permission_args(old, dir).is_err(), "{old}");
        }
    }
}
