-- The push relay (#13, docs/superpowers/specs/2026-12-27-push-relay-design.md). Additive only: a rolled-back binary
-- ignores these columns and this table.

-- The device's X25519 public key (32 bytes, base64) and its short name: notifications to it go through the relay,
-- sealed for this key. NULL (older apps): sent directly, if the server has its own APNs and FCM keys.
ALTER TABLE devices ADD COLUMN push_key TEXT;
ALTER TABLE devices ADD COLUMN push_key_id TEXT;
-- Its APNs token is from Apple's sandbox (a development build): the relay sends it there.
ALTER TABLE devices ADD COLUMN apns_sandbox BOOLEAN NOT NULL DEFAULT false;

-- The server token each relay gave this server (`POST /v1/servers`), renewed when the relay refuses it.
CREATE TABLE push_relay (
    relay_url TEXT PRIMARY KEY,
    token TEXT NOT NULL,
    registered_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
