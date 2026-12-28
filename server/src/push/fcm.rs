//! Firebase Cloud Messaging (HTTP v1) for the Android app (#74).
//!
//! Every push is a data message: the app builds the notification itself, so that it can remove it
//! once read (same `seq` rule as APNs) and sync on a silent read update. The access token comes
//! from the service account's key (OAuth 2 JWT bearer, RS256), cached until shortly before expiry.

use std::{collections::BTreeMap, path::Path};

use async_trait::async_trait;
use bije_push::{
    fcm::{FcmClient, FcmMessage},
    FcmTransport,
};
#[cfg(test)]
use serde_json::json;
use serde_json::Value;

use super::{PushError, PushNotification, PushSender};

pub struct FcmSender {
    client: FcmClient,
}

impl FcmSender {
    /// `path`: the service account key downloaded from the Firebase console (JSON).
    pub fn new(path: &Path) -> anyhow::Result<Self> {
        Ok(Self { client: FcmClient::from_path(path)? })
    }
}

/// The data message for `n`. Data values must be strings.
pub fn message(n: &PushNotification) -> FcmMessage {
    let mut data = BTreeMap::new();
    let kind = if n.silent { "read" } else if n.bijou_id.is_some() { "bijou" } else { "message" };
    data.insert("type".into(), kind.to_string());
    if let Some(badge) = n.badge {
        data.insert("badge".into(), badge.to_string());
    }
    data.insert("server".into(), n.server.clone());
    if let Some(alert) = &n.alert {
        data.insert("title".into(), alert.title.clone());
        data.insert("body".into(), alert.body.clone());
    }
    if let Some(id) = n.conversation_id {
        data.insert("conversation_id".into(), id.to_string());
    }
    if let Some(seq) = n.seq {
        data.insert("seq".into(), seq.to_string());
    }
    if let Some(id) = n.message_id {
        data.insert("message_id".into(), id.to_string());
    }
    if let Some(id) = n.bijou_id {
        data.insert("bijou_id".into(), id.to_string());
    }
    // High priority wakes the app to show a message; a read update can wait for the next window.
    FcmMessage { token: n.device_token.clone(), data, high_priority: !n.silent, collapse_key: None }
}

/// The HTTP v1 request body.
pub fn message_body(n: &PushNotification) -> Value {
    message(n).body()
}

#[async_trait]
impl PushSender for FcmSender {
    async fn send(&self, n: PushNotification) -> Result<(), PushError> {
        self.client.send(message(&n)).await.map_err(PushError::from)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::push::{Alert, PushProvider};

    fn notification(silent: bool) -> PushNotification {
        PushNotification {
            provider: PushProvider::Fcm,
            device_token: "t".into(),
            alert: (!silent).then(|| Alert { title: "Alice".into(), body: "salut".into() }),
            badge: Some(3),
            server: "https://bije.example.org".into(),
            thread_id: None,
            conversation_id: (!silent).then(uuid::Uuid::nil),
            seq: (!silent).then_some(7),
            message_id: (!silent).then(uuid::Uuid::max),
            bijou_id: None,
            bijou_event: None,
            silent,
        }
    }

    #[test]
    fn a_message_is_a_high_priority_data_message() {
        let v = message_body(&notification(false));
        assert_eq!(v["message"]["token"], "t");
        assert_eq!(v["message"]["android"]["priority"], "high");
        assert_eq!(v["message"]["data"], json!({
            "type": "message", "badge": "3", "server": "https://bije.example.org", "title": "Alice", "body": "salut",
            "conversation_id": "00000000-0000-0000-0000-000000000000", "seq": "7",
            "message_id": "ffffffff-ffff-ffff-ffff-ffffffffffff"
        }));
        assert!(v["message"].get("notification").is_none(), "the app builds the notification");
    }

    #[test]
    fn a_bijou_notice_has_its_type_and_id() {
        let mut n = notification(false);
        n.conversation_id = None;
        n.seq = None;
        n.message_id = None;
        n.bijou_id = Some(uuid::Uuid::max());
        let v = message_body(&n);
        assert_eq!(v["message"]["data"], json!({
            "type": "bijou", "badge": "3", "server": "https://bije.example.org", "title": "Alice", "body": "salut",
            "bijou_id": "ffffffff-ffff-ffff-ffff-ffffffffffff"
        }));
    }

    #[test]
    fn a_read_update_carries_only_the_badge_and_the_server() {
        let v = message_body(&notification(true));
        assert_eq!(v["message"]["android"]["priority"], "normal");
        assert_eq!(v["message"]["data"], json!({ "type": "read", "badge": "3", "server": "https://bije.example.org" }));
    }
}
