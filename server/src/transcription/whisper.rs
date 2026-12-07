//! Client of whisper.cpp's `whisper-server` (`POST /inference`), reached through the gate on tourllm
//! (`POST /whisper/inference`, same `AI_PROXY` and `AI_TOKEN` as Ollama).
use std::time::Duration;

use async_trait::async_trait;
use serde::Deserialize;

use super::{TranscribeError, Transcriber, TranscriptionHealth};

pub struct WhisperClient {
    client: reqwest::Client,
    url: String,
    health_url: String,
    token: Option<String>,
    timeout: Duration,
}

#[derive(Deserialize)]
struct InferenceResponse {
    text: Option<String>,
    error: Option<String>,
}

/// `…/inference` → `…/health` (whisper-server answers 200 once its model is loaded).
pub fn health_url(inference_url: &str) -> String {
    let trimmed = inference_url.trim_end_matches('/');
    let base = trimmed.strip_suffix("/inference").unwrap_or(trimmed);
    format!("{base}/health")
}

/// One line of text: whisper's segments joined, `[BLANK_AUDIO]` (silence) dropped.
pub fn clean_transcript(raw: &str) -> String {
    raw.replace("[BLANK_AUDIO]", " ").split_whitespace().collect::<Vec<_>>().join(" ")
}

fn map_reqwest(e: reqwest::Error) -> TranscribeError {
    if e.is_timeout() {
        TranscribeError::Timeout
    } else if e.is_decode() {
        TranscribeError::Malformed(e.to_string())
    } else {
        TranscribeError::Unavailable
    }
}

impl WhisperClient {
    /// `proxy` is `AI_PROXY` (Tailscale userspace proxy in production); environment proxy variables
    /// are ignored, as for Ollama. `token` (`AI_TOKEN`) goes as `Authorization: Bearer` to the gate.
    pub fn new(url: &str, timeout_secs: u64, proxy: Option<&str>, token: Option<&str>) -> anyhow::Result<Self> {
        let mut builder = reqwest::Client::builder().connect_timeout(Duration::from_secs(3)).no_proxy();
        if let Some(p) = proxy {
            builder = builder.proxy(reqwest::Proxy::all(p).map_err(|e| anyhow::anyhow!("AI_PROXY `{p}`: {e}"))?);
        }
        Ok(Self {
            client: builder.build()?,
            url: url.to_string(),
            health_url: health_url(url),
            token: token.map(str::to_string),
            timeout: Duration::from_secs(timeout_secs),
        })
    }

    fn authorized(&self, request: reqwest::RequestBuilder) -> reqwest::RequestBuilder {
        match &self.token {
            Some(token) => request.bearer_auth(token),
            None => request,
        }
    }
}

#[async_trait]
impl Transcriber for WhisperClient {
    async fn transcribe(&self, audio: Vec<u8>) -> Result<String, TranscribeError> {
        let file = reqwest::multipart::Part::bytes(audio)
            .file_name("voice.m4a")
            .mime_str("audio/mp4")
            .map_err(|e| TranscribeError::Malformed(e.to_string()))?;
        let form = reqwest::multipart::Form::new().part("file", file).text("response_format", "json");
        let resp = self
            .authorized(self.client.post(&self.url))
            .timeout(self.timeout)
            .multipart(form)
            .send()
            .await
            .map_err(map_reqwest)?;
        let status = resp.status();
        if status.is_server_error() {
            return Err(TranscribeError::Unavailable); // the gate's 502 while whisper-server restarts
        }
        if !status.is_success() {
            let text = resp.text().await.unwrap_or_default();
            return Err(TranscribeError::Malformed(format!("whisper returned {status}: {text}")));
        }
        let parsed: InferenceResponse = resp.json().await.map_err(map_reqwest)?;
        match parsed.text {
            Some(text) => Ok(clean_transcript(&text)),
            None => Err(TranscribeError::Malformed(parsed.error.unwrap_or_else(|| "no text in the response".into()))),
        }
    }

    async fn health(&self) -> TranscriptionHealth {
        let ok = self
            .authorized(self.client.get(&self.health_url))
            .timeout(Duration::from_secs(2))
            .send()
            .await
            .map(|r| r.status().is_success())
            .unwrap_or(false);
        if ok {
            TranscriptionHealth::Ok
        } else {
            TranscriptionHealth::Down
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{clean_transcript, health_url};

    #[test]
    fn health_sits_next_to_inference() {
        assert_eq!(health_url("http://100.1.2.3:11435/whisper/inference"), "http://100.1.2.3:11435/whisper/health");
        assert_eq!(health_url("http://127.0.0.1:8178/inference/"), "http://127.0.0.1:8178/health");
        assert_eq!(health_url("http://127.0.0.1:8178"), "http://127.0.0.1:8178/health");
    }

    #[test]
    fn transcripts_are_trimmed_and_blank_markers_dropped() {
        assert_eq!(clean_transcript(" Salut.\n Ça va ?\n"), "Salut. Ça va ?");
        assert_eq!(clean_transcript(" [BLANK_AUDIO]\n"), "");
        assert_eq!(clean_transcript(""), "");
    }
}
