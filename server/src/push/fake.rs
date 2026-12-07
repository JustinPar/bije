use std::{collections::HashSet, sync::Mutex, time::Duration};

use async_trait::async_trait;

use super::{PushError, PushNotification, PushSender};

#[derive(Default)]
pub struct FakePushSender {
    sent: Mutex<Vec<PushNotification>>,
    invalid: Mutex<HashSet<String>>,
}

impl FakePushSender {
    pub fn sent(&self) -> Vec<PushNotification> {
        self.sent.lock().unwrap().clone()
    }
    pub fn clear(&self) {
        self.sent.lock().unwrap().clear();
    }
    pub fn mark_invalid(&self, token: &str) {
        self.invalid.lock().unwrap().insert(token.to_string());
    }
    /// Polls until at least `n` notifications were sent. Panics after `ms`.
    pub async fn wait_for(&self, n: usize, ms: u64) -> Vec<PushNotification> {
        let deadline = tokio::time::Instant::now() + Duration::from_millis(ms);
        loop {
            let sent = self.sent();
            if sent.len() >= n {
                return sent;
            }
            if tokio::time::Instant::now() >= deadline {
                panic!("expected {n} push(es), got {}: {sent:?}", sent.len());
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
    }
}

#[async_trait]
impl PushSender for FakePushSender {
    async fn send(&self, n: PushNotification) -> Result<(), PushError> {
        let invalid = self.invalid.lock().unwrap().contains(&n.device_token);
        self.sent.lock().unwrap().push(n);
        if invalid { Err(PushError::InvalidToken("fake: marked invalid".into())) } else { Ok(()) }
    }
}
