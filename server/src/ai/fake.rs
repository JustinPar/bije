use std::{
    sync::{
        atomic::{AtomicBool, AtomicUsize, Ordering},
        Mutex,
    },
    time::Duration,
};

use async_trait::async_trait;

use super::{AiError, AiProvider, AiRequest, AiResponse};

type Responder = Box<dyn Fn(&AiRequest) -> Option<Result<String, AiError>> + Send + Sync>;

/// Test double: a fixed answer, or one picked per request by a responder; records every request.
pub struct FakeAiProvider {
    response: Mutex<Result<String, AiError>>,
    delay: Mutex<Duration>,
    calls: Mutex<Vec<AiRequest>>,
    responder: Mutex<Option<Responder>>,
    /// `complete_if_idle` answers Busy, as when a mention holds the tower.
    idle_busy: AtomicBool,
    /// Calls `complete_if_idle` turned away with Busy.
    busy_refusals: AtomicUsize,
}

impl FakeAiProvider {
    pub fn new(text: &str) -> Self {
        Self {
            response: Mutex::new(Ok(text.to_string())),
            delay: Mutex::new(Duration::ZERO),
            calls: Mutex::new(Vec::new()),
            responder: Mutex::new(None),
            idle_busy: AtomicBool::new(false),
            busy_refusals: AtomicUsize::new(0),
        }
    }
    pub fn set_response(&self, r: Result<String, AiError>) {
        *self.response.lock().unwrap() = r;
    }
    pub fn set_delay(&self, d: Duration) {
        *self.delay.lock().unwrap() = d;
    }
    pub fn calls(&self) -> Vec<AiRequest> {
        self.calls.lock().unwrap().clone()
    }
    /// Answers the requests it recognizes (`Some`); the others get the fixed answer.
    pub fn set_responder(&self, f: impl Fn(&AiRequest) -> Option<Result<String, AiError>> + Send + Sync + 'static) {
        *self.responder.lock().unwrap() = Some(Box::new(f));
    }
    pub fn set_idle_busy(&self, busy: bool) {
        self.idle_busy.store(busy, Ordering::SeqCst);
    }
    /// How many background calls were turned away with Busy.
    pub fn busy_refusals(&self) -> usize {
        self.busy_refusals.load(Ordering::SeqCst)
    }
}

#[async_trait]
impl AiProvider for FakeAiProvider {
    async fn complete(&self, req: AiRequest) -> Result<AiResponse, AiError> {
        let scripted = self.responder.lock().unwrap().as_ref().and_then(|f| f(&req));
        self.calls.lock().unwrap().push(req);
        let delay = *self.delay.lock().unwrap();
        if !delay.is_zero() {
            tokio::time::sleep(delay).await;
        }
        let answer = match scripted {
            Some(answer) => answer,
            None => self.response.lock().unwrap().clone(),
        };
        answer.map(|content| AiResponse { content })
    }
    async fn complete_if_idle(&self, req: AiRequest) -> Result<AiResponse, AiError> {
        if self.idle_busy.load(Ordering::SeqCst) {
            self.busy_refusals.fetch_add(1, Ordering::SeqCst);
            return Err(AiError::Busy);
        }
        self.complete(req).await
    }
    fn model_name(&self) -> &str {
        "fake-model"
    }
}
