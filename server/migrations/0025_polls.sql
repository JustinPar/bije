-- Polls (docs/superpowers/specs/2026-10-17-polls-design.md). Additive only: a rolled-back binary ignores the new
-- tables and functions, and the apps read `kind` as a plain string (an older app shows the fallback `body`).

ALTER TABLE messages DROP CONSTRAINT messages_kind_check;
ALTER TABLE messages ADD CONSTRAINT messages_kind_check CHECK (kind IN ('text', 'image', 'system', 'voice', 'file', 'poll'));

-- One row per poll message. Deleting the message (soft delete) removes this row, its options and its votes.
CREATE TABLE polls (
    message_id UUID PRIMARY KEY REFERENCES messages (id) ON DELETE CASCADE,
    question TEXT NOT NULL,
    multiple BOOLEAN NOT NULL,
    -- Anonymous: who voted is kept (one vote each, changeable) but never shown to anyone.
    anonymous BOOLEAN NOT NULL,
    -- Members may add answers.
    allow_add BOOLEAN NOT NULL,
    closes_at TIMESTAMPTZ,
    closed_at TIMESTAMPTZ,
    closed_by UUID REFERENCES users (id) ON DELETE SET NULL
);
-- The closing task looks for open polls past their date.
CREATE INDEX polls_to_close_idx ON polls (closes_at) WHERE closed_at IS NULL AND closes_at IS NOT NULL;

CREATE TABLE poll_options (
    id UUID PRIMARY KEY,
    message_id UUID NOT NULL REFERENCES polls (message_id) ON DELETE CASCADE,
    position INT NOT NULL,
    text TEXT NOT NULL,
    -- A member who added this answer; NULL for the creator's answers.
    added_by UUID REFERENCES users (id) ON DELETE SET NULL,
    UNIQUE (message_id, position)
);

CREATE TABLE poll_votes (
    option_id UUID NOT NULL REFERENCES poll_options (id) ON DELETE CASCADE,
    message_id UUID NOT NULL REFERENCES polls (message_id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (option_id, user_id)
);
CREATE INDEX poll_votes_by_message_idx ON poll_votes (message_id, user_id);

CREATE FUNCTION poll_utc(at TIMESTAMPTZ) RETURNS TEXT
LANGUAGE sql IMMUTABLE AS $$
    SELECT to_char(at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')
$$;

-- The `poll` object of MessageDto, NULL for any other message and for a deleted poll. Called from MESSAGE_COLUMNS.
-- Never names the voters of an anonymous poll; `my_votes` is added by the server for the reader only.
CREATE FUNCTION message_poll(msg_kind TEXT, msg_id UUID) RETURNS JSONB
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'question', p.question,
        'multiple', p.multiple,
        'anonymous', p.anonymous,
        'allow_add', p.allow_add,
        'closes_at', poll_utc(p.closes_at),
        'closed_at', poll_utc(p.closed_at),
        'voter_count', (SELECT count(DISTINCT v.user_id) FROM poll_votes v WHERE v.message_id = p.message_id),
        'options', COALESCE((
            SELECT jsonb_agg(jsonb_build_object(
                'id', o.id,
                'text', o.text,
                'votes', (SELECT count(*) FROM poll_votes v WHERE v.option_id = o.id),
                'voters', CASE WHEN p.anonymous THEN NULL ELSE COALESCE(
                    (SELECT jsonb_agg(v.user_id ORDER BY v.created_at, v.user_id) FROM poll_votes v WHERE v.option_id = o.id),
                    '[]'::jsonb) END,
                'added_by', o.added_by
            ) ORDER BY o.position)
            FROM poll_options o WHERE o.message_id = p.message_id), '[]'::jsonb)
    )
    FROM polls p
    WHERE msg_kind = 'poll' AND p.message_id = msg_id
$$;

-- What the AI reads of a poll: « Où dîner ? — Pizza 2, Sushis 1 (terminé) », totals only, never names.
CREATE FUNCTION poll_summary(msg_kind TEXT, msg_id UUID) RETURNS TEXT
LANGUAGE sql STABLE AS $$
    SELECT p.question || ' — ' || COALESCE((
        SELECT string_agg(o.text || ' ' || (SELECT count(*) FROM poll_votes v WHERE v.option_id = o.id), ', ' ORDER BY o.position)
        FROM poll_options o WHERE o.message_id = p.message_id), '')
        || CASE WHEN p.closed_at IS NOT NULL THEN ' (terminé)' ELSE '' END
    FROM polls p
    WHERE msg_kind = 'poll' AND p.message_id = msg_id
$$;
