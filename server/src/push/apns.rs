use std::fs::File;

use a2::{
    request::payload::PayloadLike, Client, ClientConfig, Endpoint, ErrorReason, NotificationOptions, Priority, PushType,
};
use async_trait::async_trait;
use serde::Serialize;

use super::{PushError, PushNotification, PushSender};
use crate::config::ApnsConfig;

pub struct ApnsSender {
    client: Client,
    topic: String,
}

impl ApnsSender {
    pub fn new(cfg: &ApnsConfig) -> anyhow::Result<Self> {
        let mut key = File::open(&cfg.key_path)?;
        let endpoint = if cfg.sandbox { Endpoint::Sandbox } else { Endpoint::Production };
        let client = Client::token(&mut key, cfg.key_id.clone(), cfg.team_id.clone(), ClientConfig::new(endpoint))?;
        Ok(Self { client, topic: cfg.bundle_id.clone() })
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
    #[serde(skip_serializing)]
    options: NotificationOptions<'a>,
    #[serde(skip_serializing)]
    device_token: &'a str,
}

impl<'a> PayloadLike for Payload<'a> {
    fn get_device_token(&self) -> &'a str {
        self.device_token
    }
    fn get_options(&self) -> &NotificationOptions<'_> {
        &self.options
    }
}

#[async_trait]
impl PushSender for ApnsSender {
    async fn send(&self, n: PushNotification) -> Result<(), PushError> {
        debug_assert_eq!(n.provider, super::PushProvider::Apns);
        let options = NotificationOptions {
            apns_topic: Some(&self.topic),
            apns_push_type: Some(if n.silent { PushType::Background } else { PushType::Alert }),
            apns_priority: Some(if n.silent { Priority::Normal } else { Priority::High }),
            ..Default::default()
        };
        let payload = Payload {
            aps: Aps {
                alert: n.alert.as_ref().map(|a| ApsAlert { title: &a.title, body: &a.body }),
                badge: n.badge,
                sound: if n.silent { None } else { Some("default") },
                thread_id: n.thread_id.as_deref(),
                // Every push wakes the app in the background: it syncs, so a notification touched offline
                // opens on its message (#274).
                content_available: Some(1),
            },
            conversation_id: n.conversation_id.map(|c| c.to_string()),
            seq: n.seq,
            message_id: n.message_id.map(|m| m.to_string()),
            bijou_id: n.bijou_id.map(|b| b.to_string()),
            server: &n.server,
            options,
            device_token: &n.device_token,
        };
        match self.client.send(payload).await {
            Ok(_) => Ok(()),
            Err(a2::Error::ResponseError(resp)) => match resp.error.as_ref().map(|e| &e.reason) {
                Some(reason @ (ErrorReason::Unregistered | ErrorReason::BadDeviceToken)) => Err(PushError::InvalidToken(format!("{reason:?}"))),
                _ => Err(PushError::Other(format!("apns {}: {:?}", resp.code, resp.error))),
            },
            Err(e) => Err(PushError::Other(e.to_string())),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn payload_json_shape() {
        let p = Payload {
            aps: Aps { alert: Some(ApsAlert { title: "Alice", body: "hi" }), badge: Some(3), sound: Some("default"), thread_id: Some("c1"), content_available: Some(1) },
            conversation_id: Some("c1".into()),
            seq: Some(7),
            message_id: Some("m1".into()),
            bijou_id: None,
            server: "https://bije.example.org",
            options: NotificationOptions::default(),
            device_token: "t",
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
            aps: Aps { alert: Some(ApsAlert { title: "Alice", body: "hi" }), badge: None, sound: Some("default"), thread_id: None, content_available: Some(1) },
            conversation_id: None,
            seq: None,
            message_id: None,
            bijou_id: None,
            server: "https://bije.example.org",
            options: NotificationOptions::default(),
            device_token: "t",
        };
        let v = serde_json::to_value(&p).unwrap();
        assert!(v["aps"].get("badge").is_none(), "{v}");
        assert_eq!(v["server"], "https://bije.example.org");
    }

    #[test]
    fn silent_payload_has_no_seq() {
        let p = Payload {
            aps: Aps { alert: None, badge: Some(2), sound: None, thread_id: None, content_available: Some(1) },
            conversation_id: None,
            seq: None,
            message_id: None,
            bijou_id: None,
            server: "https://bije.example.org",
            options: NotificationOptions::default(),
            device_token: "t",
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
            aps: Aps { alert: Some(ApsAlert { title: "💎 T", body: "B" }), badge: Some(1), sound: Some("default"), thread_id: Some("bijou-b1"), content_available: Some(1) },
            conversation_id: None,
            seq: None,
            message_id: None,
            bijou_id: Some("b1".into()),
            server: "https://bije.example.org",
            options: NotificationOptions::default(),
            device_token: "t",
        };
        let v = serde_json::to_value(&p).unwrap();
        assert_eq!(v["bijou_id"], "b1");
        assert_eq!(v["aps"]["thread-id"], "bijou-b1");
        assert!(v.get("seq").is_none());
        assert!(v.get("message_id").is_none());
    }
}
