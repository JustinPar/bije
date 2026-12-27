//! Apple Push Notification service, with the team's token key (`.p8`).

use a2::{
    request::{notification::CollapseId, payload::PayloadLike},
    Client, ClientConfig, Endpoint, ErrorReason, NotificationOptions, Priority, PushType,
};
use async_trait::async_trait;
use serde::Serialize;
use serde_json::Value;

use crate::{ApnsTransport, SendError};

/// Apple's two services: a development build of the app registers its token with the sandbox.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ApnsEnvironment {
    Production,
    Sandbox,
}

/// `apns-push-type`: an alert (shown), or a background push (wakes the app, shows nothing).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ApnsPushType {
    Alert,
    Background,
}

/// One notification: the whole JSON payload (`aps` and the custom keys) and its headers.
#[derive(Debug, Clone, PartialEq)]
pub struct ApnsMessage {
    pub device_token: String,
    pub payload: Value,
    pub push_type: ApnsPushType,
    /// Priority 10 (now) rather than 5 (when convenient). Apple refuses 10 for a background push: ignored then.
    pub high_priority: bool,
    /// `apns-collapse-id` (64 bytes at most): a newer notification with the same one replaces the older.
    pub collapse_id: Option<String>,
}

pub struct ApnsClient {
    client: Client,
    topic: String,
}

impl ApnsClient {
    /// `key_pem`: the `.p8` key (PKCS#8 PEM) from the Apple developer account; `bundle_id`: the app's (the topic).
    pub fn new(key_pem: &[u8], key_id: &str, team_id: &str, bundle_id: &str, environment: ApnsEnvironment) -> anyhow::Result<Self> {
        let endpoint = match environment {
            ApnsEnvironment::Production => Endpoint::Production,
            ApnsEnvironment::Sandbox => Endpoint::Sandbox,
        };
        let client = Client::token(key_pem, key_id.to_string(), team_id.to_string(), ClientConfig::new(endpoint))?;
        Ok(Self { client, topic: bundle_id.to_string() })
    }
}

/// a2 sends any `PayloadLike`: ours is the ready-made JSON.
#[derive(Debug)]
struct RawPayload<'a> {
    json: &'a Value,
    options: NotificationOptions<'a>,
    device_token: &'a str,
}

impl Serialize for RawPayload<'_> {
    fn serialize<S: serde::Serializer>(&self, serializer: S) -> Result<S::Ok, S::Error> {
        self.json.serialize(serializer)
    }
}

impl<'a> PayloadLike for RawPayload<'a> {
    fn get_device_token(&self) -> &'a str {
        self.device_token
    }
    fn get_options(&self) -> &NotificationOptions<'_> {
        &self.options
    }
}

/// Apple's answer: an unknown token (or one of the other environment) is `InvalidToken`.
pub fn classify(code: u16, reason: Option<&ErrorReason>) -> SendError {
    match reason {
        Some(reason @ (ErrorReason::Unregistered | ErrorReason::BadDeviceToken)) => SendError::InvalidToken(format!("apns {code} {reason:?}")),
        Some(reason) => SendError::Other(format!("apns {code} {reason:?}")),
        None => SendError::Other(format!("apns {code}")),
    }
}

#[async_trait]
impl ApnsTransport for ApnsClient {
    async fn send(&self, m: ApnsMessage) -> Result<(), SendError> {
        let background = m.push_type == ApnsPushType::Background;
        let collapse_id = match m.collapse_id.as_deref().map(CollapseId::new).transpose() {
            Ok(c) => c,
            Err(e) => return Err(SendError::Other(e.to_string())),
        };
        let options = NotificationOptions {
            apns_topic: Some(&self.topic),
            apns_push_type: Some(if background { PushType::Background } else { PushType::Alert }),
            apns_priority: Some(if m.high_priority && !background { Priority::High } else { Priority::Normal }),
            apns_collapse_id: collapse_id,
            ..Default::default()
        };
        let payload = RawPayload { json: &m.payload, options, device_token: &m.device_token };
        match self.client.send(payload).await {
            Ok(_) => Ok(()),
            Err(a2::Error::ResponseError(resp)) => Err(classify(resp.code, resp.error.as_ref().map(|e| &e.reason))),
            Err(e) => Err(SendError::Other(e.to_string())),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_payload_is_sent_as_given() {
        let json = serde_json::json!({ "aps": { "content-available": 1 }, "server": "https://bije.example.org" });
        let p = RawPayload { json: &json, options: NotificationOptions::default(), device_token: "t" };
        assert_eq!(p.to_json_string().unwrap(), r#"{"aps":{"content-available":1},"server":"https://bije.example.org"}"#);
        assert_eq!(p.get_device_token(), "t");
    }

    #[test]
    fn only_token_errors_forget_the_token() {
        assert!(matches!(classify(410, Some(&ErrorReason::Unregistered)), SendError::InvalidToken(_)));
        assert!(matches!(classify(400, Some(&ErrorReason::BadDeviceToken)), SendError::InvalidToken(_)));
        assert!(matches!(classify(413, Some(&ErrorReason::PayloadTooLarge)), SendError::Other(_)));
        assert!(matches!(classify(500, None), SendError::Other(_)));
    }
}
