//! Transcription of voice messages (#14): a service behind a trait, like `AiProvider`.
pub mod fake;
pub mod whisper;
pub mod worker;

use std::sync::Arc;

use async_trait::async_trait;

use crate::config::{Config, Secret};

#[derive(Debug, Clone, PartialEq, thiserror::Error)]
pub enum TranscribeError {
    #[error("transcription service unavailable")]
    Unavailable,
    #[error("transcription timed out")]
    Timeout,
    #[error("malformed transcription response: {0}")]
    Malformed(String),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TranscriptionHealth {
    Ok,
    Down,
    /// No service configured (`WHISPER_URL` empty).
    Off,
}

impl TranscriptionHealth {
    pub fn as_str(&self) -> &'static str {
        match self {
            TranscriptionHealth::Ok => "ok",
            TranscriptionHealth::Down => "down",
            TranscriptionHealth::Off => "off",
        }
    }
}

#[async_trait]
pub trait Transcriber: Send + Sync {
    /// False when no service is configured: voice messages are stored with a `failed` transcript.
    fn enabled(&self) -> bool {
        true
    }
    /// The spoken text of an m4a file; an empty string when nothing was said.
    async fn transcribe(&self, audio: Vec<u8>) -> Result<String, TranscribeError>;
    async fn health(&self) -> TranscriptionHealth;
}

/// Used without `WHISPER_URL`: voice messages work, without transcription.
pub struct NoTranscriber;

#[async_trait]
impl Transcriber for NoTranscriber {
    fn enabled(&self) -> bool {
        false
    }
    async fn transcribe(&self, _audio: Vec<u8>) -> Result<String, TranscribeError> {
        Err(TranscribeError::Unavailable)
    }
    async fn health(&self) -> TranscriptionHealth {
        TranscriptionHealth::Off
    }
}

pub fn build_transcriber(config: &Config) -> anyhow::Result<Arc<dyn Transcriber>> {
    match &config.whisper_url {
        Some(url) => Ok(Arc::new(whisper::WhisperClient::new(
            url,
            config.whisper_timeout_secs,
            config.ai_proxy.as_deref(),
            config.ai_token.as_ref().map(Secret::expose),
        )?)),
        None => Ok(Arc::new(NoTranscriber)),
    }
}
