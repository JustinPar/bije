use std::time::Duration;

use async_trait::async_trait;
use serde::{Deserialize, Serialize};
use tokio::sync::Semaphore;

use super::{AiError, AiHealth, AiMessage, AiProvider, AiRequest, AiResponse, Role};

const KEEP_ALIVE: &str = "30m";
/// Default for `AI_QUEUE_TIMEOUT_SECS`.
const DEFAULT_QUEUE_TIMEOUT: Duration = Duration::from_secs(60);

pub struct OllamaProvider {
    client: reqwest::Client,
    /// Bearer token for the gate in front of Ollama (`AI_TOKEN`).
    token: Option<String>,
    base_url: String,
    model: String,
    num_ctx: u32,
    semaphore: Semaphore,
    timeout: Duration,
    /// Longest wait for a slot when AI_CONCURRENCY requests are already running.
    queue_timeout: Duration,
}

#[derive(Serialize)]
struct ChatOptions {
    num_predict: u32,
    num_ctx: u32,
}

#[derive(Serialize)]
struct ChatRequest<'a> {
    model: &'a str,
    messages: Vec<AiMessage>,
    stream: bool,
    /// Thinking models (qwen3.5, gemma4) would reason first: we want the answer only.
    think: bool,
    /// Keeps the model loaded (a cold load of a 27B model takes ~95 s).
    keep_alive: &'a str,
    options: ChatOptions,
    /// JSON schema of the answer (structured outputs); absent for free text.
    #[serde(skip_serializing_if = "Option::is_none")]
    format: Option<serde_json::Value>,
}

#[derive(Deserialize)]
struct ChatResponseMessage {
    content: String,
}

#[derive(Deserialize)]
struct ChatResponse {
    message: ChatResponseMessage,
}

impl OllamaProvider {
    /// Direct connection to Ollama (no proxy).
    pub fn new(base_url: &str, model: &str, concurrency: usize, timeout_secs: u64, num_ctx: u32) -> Self {
        Self::with_options(base_url, model, concurrency, timeout_secs, num_ctx, None, None).expect("reqwest client")
    }

    /// `proxy` is an explicit HTTP proxy for Ollama traffic only (`AI_PROXY`: the Tailscale
    /// userspace proxy in production). Proxy variables from the environment (`HTTP_PROXY`,
    /// `ALL_PROXY`) are always ignored, so setting one never reroutes this client.
    /// `token` (`AI_TOKEN`) is sent as `Authorization: Bearer` to the gate in front of Ollama.
    pub fn with_options(
        base_url: &str,
        model: &str,
        concurrency: usize,
        timeout_secs: u64,
        num_ctx: u32,
        proxy: Option<&str>,
        token: Option<&str>,
    ) -> anyhow::Result<Self> {
        let mut builder = reqwest::Client::builder().connect_timeout(Duration::from_secs(3)).no_proxy();
        if let Some(url) = proxy {
            let proxy = reqwest::Proxy::all(url).map_err(|e| anyhow::anyhow!("AI_PROXY `{url}`: {e}"))?;
            builder = builder.proxy(proxy);
        }
        let client = builder.build()?;
        Ok(Self {
            client,
            token: token.map(str::to_string),
            base_url: base_url.trim_end_matches('/').to_string(),
            model: model.to_string(),
            num_ctx,
            semaphore: Semaphore::new(concurrency.max(1)),
            timeout: Duration::from_secs(timeout_secs),
            queue_timeout: DEFAULT_QUEUE_TIMEOUT,
        })
    }

    /// `AI_QUEUE_TIMEOUT_SECS`: past it, a waiting request gives up with `AiError::Busy`.
    pub fn with_queue_timeout(mut self, queue_timeout: Duration) -> Self {
        self.queue_timeout = queue_timeout;
        self
    }

    /// Adds the gate's bearer token when one is configured.
    fn authorized(&self, request: reqwest::RequestBuilder) -> reqwest::RequestBuilder {
        match &self.token {
            Some(token) => request.bearer_auth(token),
            None => request,
        }
    }
}

/// Removes a leading `<think>…</think>` block, in case the model emits one despite `think: false`.
fn strip_think(content: &str) -> &str {
    let trimmed = content.trim_start();
    match trimmed.strip_prefix("<think>").and_then(|rest| rest.split_once("</think>")) {
        Some((_, answer)) => answer,
        None => content,
    }
}

fn map_reqwest(e: reqwest::Error) -> AiError {
    if e.is_timeout() {
        AiError::Timeout
    } else if e.is_decode() {
        AiError::Malformed(e.to_string())
    } else {
        AiError::Unavailable
    }
}

impl OllamaProvider {
    /// One `/api/chat` call, given up after `timeout`; the caller holds a slot of the semaphore.
    async fn chat(&self, req: AiRequest, timeout: Duration) -> Result<AiResponse, AiError> {
        let mut messages = Vec::with_capacity(req.messages.len() + 1);
        messages.push(AiMessage { role: Role::System, content: req.system });
        messages.extend(req.messages);
        let body = ChatRequest {
            model: &self.model,
            messages,
            stream: false,
            think: false,
            keep_alive: KEEP_ALIVE,
            options: ChatOptions { num_predict: req.max_tokens, num_ctx: self.num_ctx },
            format: req.format,
        };
        let resp = self
            .authorized(self.client.post(format!("{}/api/chat", self.base_url)))
            .timeout(timeout)
            .json(&body)
            .send()
            .await
            .map_err(map_reqwest)?;
        if !resp.status().is_success() {
            let status = resp.status();
            let text = resp.text().await.unwrap_or_default();
            return Err(AiError::Malformed(format!("ollama returned {status}: {text}")));
        }
        let parsed: ChatResponse = resp.json().await.map_err(map_reqwest)?;
        let content = strip_think(&parsed.message.content).trim().to_string();
        if content.is_empty() {
            return Err(AiError::Malformed("empty response".into()));
        }
        Ok(AiResponse { content })
    }
}

/// The timeout of a background (memory) call: `BACKGROUND_TIMEOUT`, or `AI_TIMEOUT_SECS` when that is shorter.
fn background_timeout(timeout: Duration) -> Duration {
    timeout.min(super::BACKGROUND_TIMEOUT)
}

#[async_trait]
impl AiProvider for OllamaProvider {
    async fn complete(&self, req: AiRequest) -> Result<AiResponse, AiError> {
        // Requests beyond AI_CONCURRENCY wait here, up to the queue timeout.
        let _permit = tokio::time::timeout(self.queue_timeout, self.semaphore.acquire())
            .await
            .map_err(|_| AiError::Busy)?
            .map_err(|_| AiError::Unavailable)?;
        self.chat(req, self.timeout).await
    }

    async fn complete_if_idle(&self, req: AiRequest) -> Result<AiResponse, AiError> {
        // tokio's semaphore is fair: a freed slot goes straight to a waiting `complete`, so this never
        // overtakes a mention.
        let _permit = self.semaphore.try_acquire().map_err(|e| match e {
            tokio::sync::TryAcquireError::NoPermits => AiError::Busy,
            tokio::sync::TryAcquireError::Closed => AiError::Unavailable,
        })?;
        // Never longer than a mention would wait for the slot.
        self.chat(req, background_timeout(self.timeout)).await
    }

    fn model_name(&self) -> &str {
        &self.model
    }

    async fn health(&self) -> AiHealth {
        let ok = self
            .authorized(self.client.get(format!("{}/api/tags", self.base_url)))
            .timeout(Duration::from_secs(2))
            .send()
            .await
            .map(|r| r.status().is_success())
            .unwrap_or(false);
        if ok { AiHealth::Ok } else { AiHealth::Down }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_background_call_gives_the_slot_back_before_a_mention_gives_up() {
        assert_eq!(super::super::BACKGROUND_TIMEOUT, Duration::from_secs(45));
        assert!(super::super::BACKGROUND_TIMEOUT < DEFAULT_QUEUE_TIMEOUT);
        assert_eq!(background_timeout(Duration::from_secs(120)), Duration::from_secs(45), "the default AI_TIMEOUT_SECS");
        assert_eq!(background_timeout(Duration::from_secs(30)), Duration::from_secs(30));
    }

    #[test]
    fn strips_a_leading_think_block_only() {
        assert_eq!(strip_think("<think>\nhmm\n</think>\n\nSalut").trim(), "Salut");
        assert_eq!(strip_think("  <think>a</think>Salut"), "Salut");
        assert_eq!(strip_think("Salut"), "Salut");
        assert_eq!(strip_think("Salut <think>a</think> toi"), "Salut <think>a</think> toi");
        assert_eq!(strip_think("<think>jamais fermé"), "<think>jamais fermé");
        assert_eq!(strip_think("<think>a</think>").trim(), "");
    }
}
