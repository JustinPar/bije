-- Several servers at once (docs/superpowers/specs/2026-12-27-multi-server-design.md). Additive only: a rolled-back
-- binary ignores these columns and this table.

-- The server's administrator: sets its appearance (name, short name, colour, icon) from the apps. The first human
-- account becomes one at sign-up; `server admin <name> [on|off]` gives or removes the right.
ALTER TABLE users ADD COLUMN server_admin BOOLEAN NOT NULL DEFAULT false;
-- An existing instance: its oldest human account still there becomes the administrator.
UPDATE users SET server_admin = true
WHERE id = (SELECT id FROM users WHERE kind = 'human' AND deleted_at IS NULL ORDER BY created_at, id LIMIT 1)
  AND NOT EXISTS (SELECT 1 FROM users WHERE server_admin);

-- The server's appearance as its administrator chose it (`PATCH /server/info`, `PUT /server/icon`). Exactly one row;
-- a NULL field falls back on the environment (`SERVER_NAME`, `SERVER_SHORT_NAME`, `SERVER_COLOR`).
CREATE TABLE server_appearance (
    id BOOLEAN PRIMARY KEY DEFAULT true CHECK (id),
    name TEXT,
    short_name TEXT,
    color TEXT,
    -- A still image uploaded with `POST /media` (purpose=avatar). The media row stays while it is the icon.
    icon_media_id UUID REFERENCES media (id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
INSERT INTO server_appearance DEFAULT VALUES;

-- The app computes its own icon badge (the sum over every account): APNs notifications to this device carry no
-- `badge`. Sent with each `POST /devices/push-token`.
ALTER TABLE devices ADD COLUMN computes_badge BOOLEAN NOT NULL DEFAULT false;
