//! Direct sending to Apple (devices without a `push_key`): the payload in clear. The transport is `bije_push`'s,
//! shared with the relay.

use async_trait::async_trait;
use bije_push::{
    apns::{ApnsClient, ApnsEnvironment, ApnsMessage, ApnsPushType},
    ApnsTransport,
};
use serde::Serialize;

use super::{PushError, PushNotification, PushSender};
use crate::config::ApnsConfig;

pub struct ApnsSender {
    client: ApnsClient,
}

impl ApnsSender {
    pub fn new(cfg: &ApnsConfig) -> anyhow::Result<Self> {
        let key = std::fs::read(&cfg.key_path)?;
        let environment = if cfg.sandbox { ApnsEnvironment::Sandbox } else { ApnsEnvironment::Production };
        Ok(Self { client: ApnsClient::new(&key, &cfg.key_id, &cfg.team_id, &cfg.bundle_id, environment)? })
    }
}

#[derive(Serialize, Debug)]
struct ApsAlert<'a> {
    title: &'a str,
    body: &'a str,
}

#[derive(Serialize, Debug)]
#[serde(rename_all = "kebab-case")]
struct Aps<'a> {
    #[serde(skip_serializing_if = "Option::is_none")]
    alert: Option<ApsAlert<'a>>,
    #[serde(skip_serializing_if = "Option::is_none")]
    badge: Option<u32>,
    #[serde(skip_serializing_if = "Option::is_none")]
    sound: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    thread_id: Option<&'a str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    content_available: Option<u8>,
    #[serde(skip_serializing_if = "Option::is_none")]
    mutable_content: Option<u8>,
}

/// Our own payload: a2's default builder cannot set `thread-id`.
#[derive(Serialize, Debug)]
struct Payload<'a> {
    aps: Aps<'a>,
    #[serde(skip_serializing_if = "Option::is_none")]
    conversation_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    seq: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    message_id: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    bijou_id: Option<String>,
    /// The server's address: the app's account for this notification.
    server: &'a str,
}

/// The payload sent to Apple for `n`.
fn payload(n: &PushNotification) -> serde_json::Value {
    let payload = Payload {
        aps: Aps {
            alert: n.alert.as_ref().map(|a| ApsAlert { title: &a.title, body: &a.body }),
            badge: n.badge,
            sound: if n.silent { None } else { Some("default") },
            thread_id: n.thread_id.as_deref(),
            // Every push wakes the app in the background: it syncs, so a notification touched offline
            // opens on its message (#274).
            content_available: Some(1),
            // On every alert: an app with the notification extension (#4, #13) computes the badge over its accounts
            // and finds the account of a notification in clear; an older app has no extension, and Apple ignores the
            // key. Not decided per device (`computes_badge`): an app is updated before it says so, and the key costs
            // nothing.
            mutable_content: n.alert.as_ref().map(|_| 1),
        },
        conversation_id: n.conversation_id.map(|c| c.to_string()),
        seq: n.seq,
        message_id: n.message_id.map(|m| m.to_string()),
        bijou_id: n.bijou_id.map(|b| b.to_string()),
        server: &n.server,
    };
    serde_json::to_value(&payload).unwrap_or_default()
}

#[async_trait]
impl PushSender for ApnsSender {
    async fn send(&self, n: PushNotification) -> Result<(), PushError> {
        debug_assert_eq!(n.provider, super::PushProvider::Apns);
        let message = ApnsMessage {
            payload: payload(&n),
            device_token: n.device_token,
            push_type: if n.silent { ApnsPushType::Background } else { ApnsPushType::Alert },
            high_priority: !n.silent,
            collapse_id: None,
        };
        self.client.send(message).await.map_err(PushError::from)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn notification(silent: bool) -> PushNotification {
        PushNotification {
            provider: super::super::PushProvider::Apns,
            device_token: "t".into(),
            alert: (!silent).then(|| super::super::Alert { title: "Alice".into(), body: "hi".into() }),
            badge: None,
            server: "https://bije.example.org".into(),
            thread_id: None,
            conversation_id: None,
            seq: None,
            message_id: None,
            bijou_id: None,
            bijou_event: None,
            silent,
        }
    }

    #[test]
    fn an_alert_is_mutable_for_the_app_s_extension_a_silent_push_is_not() {
        let v = payload(&notification(false));
        assert_eq!(v["aps"]["mutable-content"], 1);
        assert_eq!(v["aps"]["alert"]["body"], "hi");
        let v = payload(&notification(true));
        assert!(v["aps"].get("mutable-content").is_none(), "{v}");
        assert_eq!(v["aps"]["content-available"], 1);
    }

    #[test]
    fn payload_json_shape() {
        let p = Payload {
            aps: Aps { alert: Some(ApsAlert { title: "Alice", body: "hi" }), badge: Some(3), sound: Some("default"), thread_id: Some("c1"), content_available: Some(1), mutable_content: None },
            conversation_id: Some("c1".into()),
            seq: Some(7),
            message_id: Some("m1".into()),
            bijou_id: None,
            server: "https://bije.example.org",
        };
        let v = serde_json::to_value(&p).unwrap();
        assert_eq!(v["aps"]["thread-id"], "c1");
        assert_eq!(v["aps"]["alert"]["title"], "Alice");
        assert_eq!(v["aps"]["badge"], 3);
        assert_eq!(v["aps"]["content-available"], 1);
        assert_eq!(v["conversation_id"], "c1");
        assert_eq!(v["seq"], 7);
        assert_eq!(v["message_id"], "m1");
        assert_eq!(v["server"], "https://bije.example.org");
        assert!(v.get("device_token").is_none());
    }

    #[test]
    fn an_app_that_computes_its_badge_gets_none() {
        let p = Payload {
            aps: Aps { alert: Some(ApsAlert { title: "Alice", body: "hi" }), badge: None, sound: Some("default"), thread_id: None, content_available: Some(1), mutable_content: None },
            conversation_id: None,
            seq: None,
            message_id: None,
            bijou_id: None,
            server: "https://bije.example.org",
        };
        let v = serde_json::to_value(&p).unwrap();
        assert!(v["aps"].get("badge").is_none(), "{v}");
        assert_eq!(v["server"], "https://bije.example.org");
    }

    #[test]
    fn silent_payload_has_no_seq() {
        let p = Payload {
            aps: Aps { alert: None, badge: Some(2), sound: None, thread_id: None, content_available: Some(1), mutable_content: None },
            conversation_id: None,
            seq: None,
            message_id: None,
            bijou_id: None,
            server: "https://bije.example.org",
        };
        let v = serde_json::to_value(&p).unwrap();
        assert_eq!(v["aps"]["content-available"], 1);
        assert!(v.get("seq").is_none());
        assert!(v.get("conversation_id").is_none());
        assert!(v.get("message_id").is_none());
    }

    #[test]
    fn bijou_id_is_a_custom_key() {
        let p = Payload {
            aps: Aps { alert: Some(ApsAlert { title: "💎 T", body: "B" }), badge: Some(1), sound: Some("default"), thread_id: Some("bijou-b1"), content_available: Some(1), mutable_content: None },
            conversation_id: None,
            seq: None,
            message_id: None,
            bijou_id: Some("b1".into()),
            server: "https://bije.example.org",
        };
        let v = serde_json::to_value(&p).unwrap();
        assert_eq!(v["bijou_id"], "b1");
        assert_eq!(v["aps"]["thread-id"], "bijou-b1");
        assert!(v.get("seq").is_none());
        assert!(v.get("message_id").is_none());
    }
}
