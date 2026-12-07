-- « /remind <délai> <texte> » (#267, docs/superpowers/specs/2026-10-21-slash-commands-design.md): the message comes
-- back in the conversation, quoted by bije_app, once `due_at` is past. Additive only: a rolled-back binary ignores
-- the table (no reminder is posted until the new one is back).
CREATE TABLE reminders (
    id UUID PRIMARY KEY,
    -- One per message: a retry of the send finds it instead of adding a second one.
    message_id UUID NOT NULL UNIQUE REFERENCES messages(id) ON DELETE CASCADE,
    conversation_id UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    author_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    due_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    -- Posted, or cancelled (message deleted): never looked at again.
    sent_at TIMESTAMPTZ
);

-- The minute loop: what is due and not sent yet.
CREATE INDEX reminders_due_idx ON reminders (due_at) WHERE sent_at IS NULL;
-- The 50 pending reminders per person.
CREATE INDEX reminders_pending_author_idx ON reminders (author_id) WHERE sent_at IS NULL;

-- MessageDto.remind_at: when the message's pending reminder brings it back, NULL without one, once posted or
-- cancelled, and for a deleted message. Called from MESSAGE_COLUMNS (deleted_at passed in: an UPDATE's RETURNING
-- would read the row as it was).
CREATE FUNCTION message_remind_at(msg_id UUID, msg_deleted_at TIMESTAMPTZ) RETURNS TIMESTAMPTZ
LANGUAGE sql STABLE AS $$
    SELECT due_at FROM reminders WHERE message_id = msg_id AND sent_at IS NULL AND msg_deleted_at IS NULL
$$;
