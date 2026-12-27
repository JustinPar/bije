pub mod apns;
pub mod fake;
pub mod fanout;
pub mod fcm;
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
