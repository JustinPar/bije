use std::{
    sync::{
        atomic::{AtomicBool, AtomicUsize, Ordering},
        Mutex,
    },
    time::Duration,
};

use async_trait::async_trait;

use super::{
    bridge::{Engine, Failure, Generated, ModelConfig, Tools},
    catalog::Service, service::check_consent, AiError, AiProvider, AiRequest, AiResponse,
};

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
    /// The outside service it stands for; None: a self-hosted model.
    service: Mutex<Option<Service>>,
    off: AtomicBool,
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
            service: Mutex::new(None),
            off: AtomicBool::new(false),
        }
    }
    /// As if the server had no AI.
    pub fn set_off(&self, off: bool) {
        self.off.store(off, Ordering::SeqCst);
    }
    /// Stands for an outside service: like the real one, it refuses a request nobody allowed it to read.
    pub fn set_service(&self, id: &str, name: &str) {
        *self.service.lock().unwrap() = Some(Service { id: id.into(), name: name.into() });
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
        check_consent(self.service().as_ref(), &req)?;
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
    fn model_name(&self) -> String {
        "fake-model".into()
    }
    fn is_off(&self) -> bool {
        self.off.load(Ordering::SeqCst)
    }
    fn service(&self) -> Option<Service> {
        self.service.lock().unwrap().clone()
    }
}

type Answer = Box<dyn Fn(&ModelConfig, &AiRequest) -> Result<Generated, Failure> + Send + Sync>;

/// Stands for the Node process under the real `AiService`.
pub struct FakeEngine {
    answer: Mutex<Answer>,
    delay: Mutex<Duration>,
    calls: Mutex<Vec<(ModelConfig, AiRequest, Option<Tools>)>>,
    /// Calls to `reachable`.
    checks: AtomicUsize,
    running: AtomicUsize,
    most_running: AtomicUsize,
}

impl Default for FakeEngine {
    fn default() -> Self {
        Self {
            answer: Mutex::new(Box::new(|_, _| Ok(Generated { text: "ok".into(), input_tokens: 10, output_tokens: 2, ..Default::default() }))),
            delay: Mutex::new(Duration::ZERO),
            calls: Mutex::new(Vec::new()),
            checks: AtomicUsize::new(0),
            running: AtomicUsize::new(0),
            most_running: AtomicUsize::new(0),
        }
    }
}

impl FakeEngine {
    pub fn set_answer(&self, f: impl Fn(&ModelConfig, &AiRequest) -> Result<Generated, Failure> + Send + Sync + 'static) {
        *self.answer.lock().unwrap() = Box::new(f);
    }
    pub fn set_delay(&self, d: Duration) {
        *self.delay.lock().unwrap() = d;
    }
    pub fn calls(&self) -> Vec<(ModelConfig, AiRequest, Option<Tools>)> {
        self.calls.lock().unwrap().clone()
    }
    pub fn checks(&self) -> usize {
        self.checks.load(Ordering::SeqCst)
    }
    /// The most calls ever under way together.
    pub fn most_running(&self) -> usize {
        self.most_running.load(Ordering::SeqCst)
    }
}

#[async_trait]
impl Engine for FakeEngine {
    async fn generate(&self, config: &ModelConfig, req: &AiRequest, tools: Option<&Tools>, _with_detail: bool) -> Result<Generated, Failure> {
        self.calls.lock().unwrap().push((config.clone(), req.clone(), tools.cloned()));
        let running = self.running.fetch_add(1, Ordering::SeqCst) + 1;
        self.most_running.fetch_max(running, Ordering::SeqCst);
        let delay = *self.delay.lock().unwrap();
        tokio::time::sleep(delay).await;
        self.running.fetch_sub(1, Ordering::SeqCst);
        let answer = self.answer.lock().unwrap();
        answer(config, req)
    }
    async fn reachable(&self, _config: &ModelConfig) -> Result<bool, Failure> {
        self.checks.fetch_add(1, Ordering::SeqCst);
        Ok(true)
    }
    async fn ready(&self) -> Result<(), Failure> {
        Ok(())
    }
}
