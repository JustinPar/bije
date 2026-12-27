//! In-memory Apple and Google, for tests: they keep what they got, and answer « invalid token » for the tokens
//! marked so.

use std::{collections::HashSet, sync::Mutex};

use async_trait::async_trait;

use crate::{apns::ApnsMessage, fcm::FcmMessage, ApnsTransport, FcmTransport, SendError};

#[derive(Default)]
pub struct FakeApns {
    sent: Mutex<Vec<ApnsMessage>>,
    invalid: Mutex<HashSet<String>>,
    failing: Mutex<bool>,
}

impl FakeApns {
    pub fn sent(&self) -> Vec<ApnsMessage> {
        self.sent.lock().unwrap().clone()
    }
    pub fn mark_invalid(&self, token: &str) {
        self.invalid.lock().unwrap().insert(token.to_string());
    }
    /// Every send fails with a non-token error (Apple down).
    pub fn set_failing(&self, failing: bool) {
        *self.failing.lock().unwrap() = failing;
    }
}

#[async_trait]
impl ApnsTransport for FakeApns {
    async fn send(&self, m: ApnsMessage) -> Result<(), SendError> {
        let invalid = self.invalid.lock().unwrap().contains(&m.device_token);
        let failing = *self.failing.lock().unwrap();
        self.sent.lock().unwrap().push(m);
        if invalid {
            Err(SendError::InvalidToken("fake apns: Unregistered".into()))
        } else if failing {
            Err(SendError::Other("fake apns: ServiceUnavailable".into()))
        } else {
            Ok(())
        }
    }
}

#[derive(Default)]
pub struct FakeFcm {
    sent: Mutex<Vec<FcmMessage>>,
    invalid: Mutex<HashSet<String>>,
}

impl FakeFcm {
    pub fn sent(&self) -> Vec<FcmMessage> {
        self.sent.lock().unwrap().clone()
    }
    pub fn mark_invalid(&self, token: &str) {
        self.invalid.lock().unwrap().insert(token.to_string());
    }
}

#[async_trait]
impl FcmTransport for FakeFcm {
    async fn send(&self, m: FcmMessage) -> Result<(), SendError> {
        let invalid = self.invalid.lock().unwrap().contains(&m.token);
        self.sent.lock().unwrap().push(m);
        if invalid { Err(SendError::InvalidToken("fake fcm: UNREGISTERED".into())) } else { Ok(()) }
    }
}
