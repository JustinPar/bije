-- A « Groupes publics » button next to « Nouvelle conversation », with a dot for the groups that became public since
-- my last visit (docs/superpowers/specs/2026-10-20-public-groups-discovery-design.md). Additive only: a rolled-back
-- binary ignores both columns.

-- When the group last became public (created public, or switched to public); NULL while private. Read as
-- COALESCE(public_since, created_at), for a group an older binary made public.
ALTER TABLE conversations ADD COLUMN public_since TIMESTAMPTZ;
UPDATE conversations SET public_since = created_at WHERE visibility = 'public';

-- When I last opened the list of public groups (PUT /conversations/public/seen); NULL: never.
ALTER TABLE users ADD COLUMN public_groups_seen_at TIMESTAMPTZ;

-- The activity of the public groups (GET /conversations/public) reads the messages of the last 8 weeks of each
-- group: by conversation, then by date, rather than every message of the server.
CREATE INDEX messages_conversation_created_at_idx ON messages (conversation_id, created_at);
