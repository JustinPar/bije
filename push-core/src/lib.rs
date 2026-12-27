//! Sending notifications to Apple (APNs: iPhone, Mac) and Google (FCM: Android).
//!
//! The transport only: the caller builds what the notification says. The Bije server uses it for its direct
//! sending (devices without a `push_key`, during the transition), the relay (`relay/`) for every server's
//! encrypted notifications (docs/superpowers/specs/2026-12-27-push-relay-design.md).

pub mod apns;
pub mod fake;
pub mod fcm;

use async_trait::async_trait;

#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum SendError {
    /// The device token is unknown or expired: the caller forgets the device's token.
    #[error("device token is invalid or unregistered: {0}")]
    InvalidToken(String),
    #[error("push failed: {0}")]
    Other(String),
}

/// Sends to Apple (one environment: production or sandbox).
#[async_trait]
pub trait ApnsTransport: Send + Sync {
    async fn send(&self, message: apns::ApnsMessage) -> Result<(), SendError>;
}

/// Sends to Firebase Cloud Messaging.
#[async_trait]
pub trait FcmTransport: Send + Sync {
    async fn send(&self, message: fcm::FcmMessage) -> Result<(), SendError>;
}
