use std::{
    collections::HashMap,
    time::{Duration, Instant},
    sync::{
        atomic::{AtomicU64, Ordering},
        Mutex,
    },
};

use serde::{Deserialize, Serialize};
use tokio::sync::mpsc::UnboundedSender;
use uuid::Uuid;

/// Frames sent server -> client over the WebSocket. Never carries persistent data.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, utoipa::ToSchema)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ServerMessage {
    /// Something changed: call `GET /sync?since=<cursor>`.
    Poke,
    /// The answer to `ping`.
    Pong,
    /// Someone is typing in the conversation (forget it after about 5 s).
    Typing { conversation_id: Uuid, user_id: Uuid },
    /// Someone's first device connected, or last one left. There is no initial list.
    Presence { user_id: Uuid, online: bool },
}

/// Ephemeral state: which devices are connected. In-process for now; the trait
/// is the seam for a Redis-backed version if we ever run several instances.
pub trait PresenceStore: Send + Sync {
    /// Registers a connection and returns its id. A newer connection of the same
    /// device replaces the older one.
    fn connect(&self, device_id: Uuid, user_id: Uuid, tx: UnboundedSender<ServerMessage>) -> u64;
    /// Removes the connection only if `conn_id` is still the current one for that device,
    /// so a late disconnect of an old socket never drops a fresh reconnection.
    fn disconnect(&self, device_id: Uuid, conn_id: u64);
    /// Records that a frame just arrived on this connection (no-op if `conn_id` is stale).
    fn touch(&self, device_id: Uuid, conn_id: u64);
    fn is_device_online(&self, device_id: Uuid) -> bool;
    /// Connected AND sent a frame within `max_age`. Used to decide whether a push is needed:
    /// a suspended app keeps its socket open but stops pinging.
    fn is_device_active(&self, device_id: Uuid, max_age: Duration) -> bool;
    fn is_user_online(&self, user_id: Uuid) -> bool;
    fn online_user_ids(&self) -> Vec<Uuid>;
    fn send_to_users(&self, user_ids: &[Uuid], msg: ServerMessage);
}

struct Conn {
    user_id: Uuid,
    conn_id: u64,
    tx: UnboundedSender<ServerMessage>,
    last_frame: Instant,
}

#[derive(Default)]
pub struct InMemoryPresence {
    devices: Mutex<HashMap<Uuid, Conn>>,
    next_id: AtomicU64,
}

impl InMemoryPresence {
    /// Test hook: pretend the device's last frame arrived `age` ago.
    pub fn backdate_last_frame(&self, device_id: Uuid, age: Duration) {
        if let Some(c) = self.devices.lock().unwrap().get_mut(&device_id) {
            c.last_frame = Instant::now().checked_sub(age).expect("age within process uptime");
        }
    }
}

impl PresenceStore for InMemoryPresence {
    fn connect(&self, device_id: Uuid, user_id: Uuid, tx: UnboundedSender<ServerMessage>) -> u64 {
        let conn_id = self.next_id.fetch_add(1, Ordering::Relaxed) + 1;
        self.devices.lock().unwrap().insert(device_id, Conn { user_id, conn_id, tx, last_frame: Instant::now() });
        conn_id
    }

    fn disconnect(&self, device_id: Uuid, conn_id: u64) {
        let mut guard = self.devices.lock().unwrap();
        if guard.get(&device_id).map(|c| c.conn_id) == Some(conn_id) {
            guard.remove(&device_id);
        }
    }

    fn touch(&self, device_id: Uuid, conn_id: u64) {
        if let Some(c) = self.devices.lock().unwrap().get_mut(&device_id).filter(|c| c.conn_id == conn_id) {
            c.last_frame = Instant::now();
        }
    }

    fn is_device_online(&self, device_id: Uuid) -> bool {
        self.devices.lock().unwrap().contains_key(&device_id)
    }

    fn is_device_active(&self, device_id: Uuid, max_age: Duration) -> bool {
        self.devices.lock().unwrap().get(&device_id).is_some_and(|c| c.last_frame.elapsed() <= max_age)
    }

    fn is_user_online(&self, user_id: Uuid) -> bool {
        self.devices.lock().unwrap().values().any(|c| c.user_id == user_id)
    }

    fn online_user_ids(&self) -> Vec<Uuid> {
        let mut ids: Vec<Uuid> = self.devices.lock().unwrap().values().map(|c| c.user_id).collect();
        ids.sort();
        ids.dedup();
        ids
    }

    fn send_to_users(&self, user_ids: &[Uuid], msg: ServerMessage) {
        let mut guard = self.devices.lock().unwrap();
        // Drop channels whose receiver is gone (socket task ended without disconnect()).
        guard.retain(|_, c| if user_ids.contains(&c.user_id) { c.tx.send(msg.clone()).is_ok() } else { true });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::sync::mpsc::unbounded_channel;

    #[test]
    fn routes_messages_to_all_devices_of_targeted_users_only() {
        let p = InMemoryPresence::default();
        let (alice, bob) = (Uuid::new_v4(), Uuid::new_v4());
        let (tx1, mut rx1) = unbounded_channel();
        let (tx2, mut rx2) = unbounded_channel();
        let (tx3, mut rx3) = unbounded_channel();
        p.connect(Uuid::new_v4(), alice, tx1);
        p.connect(Uuid::new_v4(), alice, tx2);
        p.connect(Uuid::new_v4(), bob, tx3);
        p.send_to_users(&[alice], ServerMessage::Poke);
        assert_eq!(rx1.try_recv().unwrap(), ServerMessage::Poke);
        assert_eq!(rx2.try_recv().unwrap(), ServerMessage::Poke);
        assert!(rx3.try_recv().is_err());
        assert!(p.is_user_online(bob));
    }

    #[test]
    fn dead_receivers_are_evicted_on_send() {
        let p = InMemoryPresence::default();
        let alice = Uuid::new_v4();
        let device = Uuid::new_v4();
        let (tx, rx) = unbounded_channel();
        drop(rx);
        p.connect(device, alice, tx);
        assert!(p.is_device_online(device));
        p.send_to_users(&[alice], ServerMessage::Poke);
        assert!(!p.is_device_online(device));
        assert!(!p.is_user_online(alice));
    }

    #[test]
    fn stale_disconnect_does_not_drop_a_reconnection() {
        let p = InMemoryPresence::default();
        let (alice, device) = (Uuid::new_v4(), Uuid::new_v4());
        let (tx1, _rx1) = unbounded_channel();
        let (tx2, _rx2) = unbounded_channel();
        let old = p.connect(device, alice, tx1);
        let new = p.connect(device, alice, tx2);
        p.disconnect(device, old);
        assert!(p.is_device_online(device));
        p.disconnect(device, new);
        assert!(!p.is_device_online(device));
    }

    #[test]
    fn activity_is_tracked_per_connection() {
        let p = InMemoryPresence::default();
        let (alice, device) = (Uuid::new_v4(), Uuid::new_v4());
        let (tx, _rx) = unbounded_channel();
        let conn = p.connect(device, alice, tx);
        let limit = Duration::from_secs(40);
        assert!(p.is_device_active(device, limit));
        p.backdate_last_frame(device, Duration::from_secs(60));
        assert!(p.is_device_online(device));
        assert!(!p.is_device_active(device, limit));
        p.touch(device, conn + 1); // stale connection id: ignored
        assert!(!p.is_device_active(device, limit));
        p.touch(device, conn);
        assert!(p.is_device_active(device, limit));
        assert!(!p.is_device_active(Uuid::new_v4(), limit));
    }

    #[test]
    fn server_message_json_shape() {
        assert_eq!(serde_json::to_string(&ServerMessage::Poke).unwrap(), r#"{"type":"poke"}"#);
    }
}
