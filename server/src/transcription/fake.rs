use std::sync::{
    atomic::{AtomicBool, Ordering},
    Mutex,
};

use async_trait::async_trait;

use super::{TranscribeError, Transcriber, TranscriptionHealth};

/// Test double: fixed answer, records the size of every audio received.
pub struct FakeTranscriber {
    enabled: AtomicBool,
    healthy: AtomicBool,
    response: Mutex<Result<String, TranscribeError>>,
    calls: Mutex<Vec<usize>>,
}

impl FakeTranscriber {
    pub fn new(text: &str) -> Self {
        Self {
            enabled: AtomicBool::new(true),
            healthy: AtomicBool::new(true),
            response: Mutex::new(Ok(text.to_string())),
            calls: Mutex::new(Vec::new()),
        }
    }
    pub fn set_response(&self, r: Result<String, TranscribeError>) {
        *self.response.lock().unwrap() = r;
    }
    /// `false` behaves like a server without `WHISPER_URL`.
    pub fn set_enabled(&self, on: bool) {
        self.enabled.store(on, Ordering::SeqCst);
    }
    pub fn set_healthy(&self, ok: bool) {
        self.healthy.store(ok, Ordering::SeqCst);
    }
    /// Size in bytes of each audio received, in order.
    pub fn calls(&self) -> Vec<usize> {
        self.calls.lock().unwrap().clone()
    }
}

#[async_trait]
impl Transcriber for FakeTranscriber {
    fn enabled(&self) -> bool {
        self.enabled.load(Ordering::SeqCst)
    }
    async fn transcribe(&self, audio: Vec<u8>) -> Result<String, TranscribeError> {
        self.calls.lock().unwrap().push(audio.len());
        self.response.lock().unwrap().clone()
    }
    async fn health(&self) -> TranscriptionHealth {
        if !self.enabled() {
            TranscriptionHealth::Off
        } else if self.healthy.load(Ordering::SeqCst) {
            TranscriptionHealth::Ok
        } else {
            TranscriptionHealth::Down
        }
    }
}
