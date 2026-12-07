-- Private translation (docs/superpowers/specs/2026-11-04-translate-command-design.md, « Traduction privée »): one
-- translation per message and language, shared by the members who ask (they all see the message), so a second
-- request does not call the AI. Forgotten when the message is edited or deleted.
CREATE TABLE message_translations (
    message_id UUID NOT NULL REFERENCES messages (id) ON DELETE CASCADE,
    lang TEXT NOT NULL,
    -- The detected language (ISO 639-1), NULL when not in the list.
    source TEXT,
    body TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (message_id, lang)
);
