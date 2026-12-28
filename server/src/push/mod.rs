pub mod apns;
pub mod fake;
pub mod fanout;
pub mod fcm;
pub mod relay;
pub mod seal;
pub mod webpush;

use std::sync::Arc;

use async_trait::async_trait;
use uuid::Uuid;

#[derive(Debug, Clone, PartialEq)]
pub struct Alert {
    pub title: String,
    pub body: String,
}

/// Which service delivers to the device: Apple (iPhone, Mac), Firebase (Android) or the browser's
/// push service (web, Web Push: the token is the subscription, JSON).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PushProvider {
    Apns,
    Fcm,
    WebPush,
}

impl PushProvider {
    /// The `devices` column holding this provider's token.
    pub fn token_column(self) -> &'static str {
        match self {
            PushProvider::Apns => "apns_token",
            PushProvider::Fcm => "fcm_token",
            PushProvider::WebPush => "web_push",
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct PushNotification {
    pub provider: PushProvider,
    pub device_token: String,
    pub alert: Option<Alert>,
    /// The app's icon badge: my unread messages. `None` for an iPhone or Mac app that computes it itself, over all
    /// its accounts (`computes_badge` of `POST /devices/push-token`): APNs then gets no `badge`.
    pub badge: Option<u32>,
    /// The server's address (`PUBLIC_URL` without its final `/`): with several accounts, the app finds the one the
    /// notification is for.
    pub server: String,
    pub thread_id: Option<String>,
    pub conversation_id: Option<Uuid>,
    /// The message's `seq`: the device removes the notification once its read position reaches it.
    pub seq: Option<i64>,
    /// The message itself: touching the notification opens the conversation on it (#50).
    pub message_id: Option<Uuid>,
    /// Set for a Bijou notice (invitation, reminder...): touching it opens the Bijou.
    pub bijou_id: Option<Uuid>,
    /// What happened to the Bijou (`changed`, `cancelled`, `invited`, `reminder`), for the web's service worker: a
    /// change offers « Mettre à jour dans mon agenda » (#255). Not sent to APNs nor FCM.
    pub bijou_event: Option<&'static str>,
    /// `content-available: 1`, no alert, no sound.
    pub silent: bool,
}

#[derive(Debug, Clone, PartialEq, thiserror::Error)]
pub enum PushError {
    #[error("device token is invalid or unregistered: {0}")]
    InvalidToken(String),
    #[error("push failed: {0}")]
    Other(String),
}

impl From<bije_push::SendError> for PushError {
    fn from(e: bije_push::SendError) -> Self {
        match e {
            bije_push::SendError::InvalidToken(reason) => PushError::InvalidToken(reason),
            bije_push::SendError::Other(reason) => PushError::Other(reason),
        }
    }
}

#[async_trait]
pub trait PushSender: Send + Sync {
    async fn send(&self, n: PushNotification) -> Result<(), PushError>;
}

/// Used when a provider is not configured (local development, or no key for it).
pub struct NoopPushSender;

#[async_trait]
impl PushSender for NoopPushSender {
    async fn send(&self, n: PushNotification) -> Result<(), PushError> {
        tracing::debug!(token = %n.device_token, provider = ?n.provider, "push disabled, dropping notification");
        Ok(())
    }
}

/// The server's sender: each notification goes to its provider's sender.
pub struct ProviderRouter {
    pub apns: Arc<dyn PushSender>,
    pub fcm: Arc<dyn PushSender>,
    pub web: Arc<dyn PushSender>,
}

#[async_trait]
impl PushSender for ProviderRouter {
    async fn send(&self, n: PushNotification) -> Result<(), PushError> {
        match n.provider {
            PushProvider::Apns => self.apns.send(n).await,
            PushProvider::Fcm => self.fcm.send(n).await,
            PushProvider::WebPush => self.web.send(n).await,
        }
    }
}

/// Direct sends to Apple and Google (devices without a `push_key`) since the start. Once none happened for two
/// weeks, the server's own APNs and FCM keys can go (push relay spec, « Migration »).
static DIRECT_SENDS: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
/// Sends counted since the last log line, and when it was written.
static DIRECT_LOG: std::sync::Mutex<Option<(std::time::Instant, u64)>> = std::sync::Mutex::new(None);
/// At most one log line about direct sends this often.
const DIRECT_LOG_EVERY: std::time::Duration = std::time::Duration::from_secs(3600);

pub fn direct_sends() -> u64 {
    DIRECT_SENDS.load(std::sync::atomic::Ordering::Relaxed)
}

/// The server's own APNs or FCM sender, counted: the logs say when direct sends still happen.
pub struct CountedDirect(pub Arc<dyn PushSender>);

#[async_trait]
impl PushSender for CountedDirect {
    async fn send(&self, n: PushNotification) -> Result<(), PushError> {
        let total = DIRECT_SENDS.fetch_add(1, std::sync::atomic::Ordering::Relaxed) + 1;
        let line = {
            let mut log = DIRECT_LOG.lock().unwrap();
            match log.as_mut() {
                Some((at, count)) if at.elapsed() < DIRECT_LOG_EVERY => {
                    *count += 1;
                    None
                }
                Some((at, count)) => {
                    let since_last = *count + 1;
                    *at = std::time::Instant::now();
                    *count = 0;
                    Some(since_last)
                }
                None => {
                    *log = Some((std::time::Instant::now(), 0));
                    Some(1)
                }
            }
        };
        if let Some(since_last) = line {
            tracing::info!(direct_sends_total = total, direct_sends_since_last_line = since_last, provider = ?n.provider,
                "direct push sends (devices without push_key): the server still needs its APNs and FCM keys");
        }
        self.0.send(n).await
    }
}
