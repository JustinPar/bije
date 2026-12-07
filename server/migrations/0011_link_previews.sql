-- Link previews (#121): one row per URL, shared by every message that links to it.
-- 0011, after 0010_voice_messages: 0009 is reserved for the AI personas (#115).
-- status: ok (has a title, shown), empty (no title), failed (fetch error, retried after an hour).
CREATE TABLE link_previews (
    id UUID PRIMARY KEY,
    url TEXT NOT NULL UNIQUE,
    status TEXT NOT NULL CHECK (status IN ('ok', 'empty', 'failed')),
    site_name TEXT,
    title TEXT,
    description TEXT,
    image_media_id UUID REFERENCES media(id) ON DELETE SET NULL,
    fetched_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

ALTER TABLE messages ADD COLUMN link_preview_id UUID REFERENCES link_previews(id) ON DELETE SET NULL;
-- GET /media access check: preview image -> preview -> messages.
CREATE INDEX link_previews_image_media_id_idx ON link_previews (image_media_id) WHERE image_media_id IS NOT NULL;
CREATE INDEX messages_link_preview_id_idx ON messages (link_preview_id) WHERE link_preview_id IS NOT NULL;
