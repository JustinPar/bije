-- Bijoux (docs/superpowers/specs/2026-10-20-bijoux-design.md). Additive only: a rolled-back binary ignores the new
-- tables, columns and functions, and the apps read `kind` as a plain string (an older app shows the fallback `body`).

ALTER TABLE messages DROP CONSTRAINT messages_kind_check;
ALTER TABLE messages ADD CONSTRAINT messages_kind_check CHECK (kind IN ('text', 'image', 'system', 'voice', 'file', 'poll', 'bijou'));

-- One row per Bijou (an event). Its own group conversation holds the discussion; the Bijou outlives the
-- conversation it was created from (`origin_conversation_id` goes NULL when that one is deleted).
CREATE TABLE bijoux (
    id UUID PRIMARY KEY,
    conversation_id UUID NOT NULL UNIQUE REFERENCES conversations (id) ON DELETE CASCADE,
    origin_conversation_id UUID REFERENCES conversations (id) ON DELETE SET NULL,
    owner_id UUID NOT NULL REFERENCES users (id),
    created_by UUID NOT NULL REFERENCES users (id),
    -- Lets a client retry a creation without making a second Bijou.
    client_id TEXT,
    title TEXT NOT NULL,
    description TEXT,
    location TEXT,
    starts_at TIMESTAMPTZ NOT NULL,
    ends_at TIMESTAMPTZ,
    banner_media_id UUID REFERENCES media (id) ON DELETE SET NULL,
    visibility TEXT NOT NULL CHECK (visibility IN ('private', 'public')),
    -- Guests may invite other people.
    guests_can_invite BOOLEAN NOT NULL DEFAULT false,
    cancelled_at TIMESTAMPTZ,
    cancelled_by UUID REFERENCES users (id),
    -- Reminder bookkeeping: each reminder is sent once.
    eve_reminded_at TIMESTAMPTZ,
    soon_reminded_at TIMESTAMPTZ,
    -- Bumped on every change of the date, place or title (calendar feeds read it).
    sequence INT NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (created_by, client_id)
);
CREATE INDEX bijoux_starts_at_idx ON bijoux (starts_at);

-- Who is invited and what they answered.
CREATE TABLE bijou_responses (
    bijou_id UUID NOT NULL REFERENCES bijoux (id) ON DELETE CASCADE,
    user_id UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    status TEXT NOT NULL CHECK (status IN ('invited', 'going', 'maybe', 'declined')),
    invited_by UUID REFERENCES users (id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (bijou_id, user_id)
);
CREATE INDEX bijou_responses_by_user_idx ON bijou_responses (user_id);

-- The `bijou` message of a conversation: a card pointing at a Bijou (the header says why it was posted).
CREATE TABLE bijou_cards (
    message_id UUID PRIMARY KEY REFERENCES messages (id) ON DELETE CASCADE,
    bijou_id UUID NOT NULL REFERENCES bijoux (id),
    header TEXT NOT NULL CHECK (header IN ('created', 'shared'))
);
CREATE INDEX bijou_cards_by_bijou_idx ON bijou_cards (bijou_id);

-- « Et si on en faisait un Bijou ? »: private suggestions made to the person who proposed an outing in a chat.
CREATE TABLE bijou_suggestions (
    id UUID PRIMARY KEY,
    conversation_id UUID NOT NULL REFERENCES conversations (id) ON DELETE CASCADE,
    proposer_id UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    source_message_id UUID NOT NULL UNIQUE REFERENCES messages (id) ON DELETE CASCADE,
    trigger_message_id UUID NOT NULL REFERENCES messages (id) ON DELETE CASCADE,
    title TEXT NOT NULL,
    starts_at TIMESTAMPTZ,
    location TEXT,
    yes_user_ids UUID[] NOT NULL DEFAULT '{}',
    ready_at TIMESTAMPTZ,
    abandoned_at TIMESTAMPTZ,
    dismissed_at TIMESTAMPTZ,
    used_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- What the proposer is offered.
CREATE INDEX bijou_suggestions_ready_idx ON bijou_suggestions (proposer_id)
    WHERE ready_at IS NOT NULL AND dismissed_at IS NULL AND used_at IS NULL;

-- Calendar subscription: a secret URL token per user, and when the app offered it once.
ALTER TABLE users ADD COLUMN calendar_feed_token TEXT UNIQUE;
ALTER TABLE users ADD COLUMN calendar_feed_offered_at TIMESTAMPTZ;

-- The Bijou a conversation is the discussion of, NULL for any other conversation. Called from CONVERSATION_COLUMNS.
CREATE FUNCTION conversation_bijou(conv_id UUID) RETURNS UUID
LANGUAGE sql STABLE AS $$
    SELECT b.id FROM bijoux b WHERE b.conversation_id = conv_id
$$;

-- The card of a Bijou (the body reads `full` as `$3`: a reserved word in SQL). `full = false` hides what only invited people (or anyone, for a public Bijou)
-- may read: place, end, counts and who goes.
CREATE FUNCTION bijou_card(b_id UUID, header TEXT, full BOOLEAN) RETURNS JSONB
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'id', b.id,
        'title', b.title,
        'starts_at', poll_utc(b.starts_at),
        'ends_at', CASE WHEN $3 THEN poll_utc(b.ends_at) END,
        'location', CASE WHEN $3 THEN b.location END,
        'banner', (SELECT jsonb_build_object('id', m.id, 'width', m.width, 'height', m.height)
                     FROM media m WHERE m.id = b.banner_media_id),
        'visibility', b.visibility,
        'cancelled', b.cancelled_at IS NOT NULL,
        'counts', CASE WHEN $3 THEN jsonb_build_object(
            'going', (SELECT count(*) FROM bijou_responses r WHERE r.bijou_id = b.id AND r.status = 'going'),
            'maybe', (SELECT count(*) FROM bijou_responses r WHERE r.bijou_id = b.id AND r.status = 'maybe'),
            'invited', (SELECT count(*) FROM bijou_responses r WHERE r.bijou_id = b.id AND r.status = 'invited')
        ) END,
        'going_preview', CASE WHEN $3 THEN COALESCE((
            SELECT jsonb_agg(g.user_id ORDER BY g.updated_at, g.user_id)
              FROM (SELECT r.user_id, r.updated_at FROM bijou_responses r
                     WHERE r.bijou_id = b.id AND r.status = 'going'
                     ORDER BY r.updated_at, r.user_id LIMIT 3) g), '[]'::jsonb)
            ELSE '[]'::jsonb END,
        'header', header,
        'visible', $3
    )
    FROM bijoux b
    WHERE b.id = b_id
$$;

-- The `bijou` object of MessageDto, NULL for any other message. Called from MESSAGE_COLUMNS.
-- `my_status` is added by the server for the reader only.
CREATE FUNCTION message_bijou(msg_kind TEXT, msg_id UUID) RETURNS JSONB
LANGUAGE sql STABLE AS $$
    SELECT bijou_card(bc.bijou_id, bc.header, b.visibility = 'public')
    FROM bijou_cards bc
    JOIN bijoux b ON b.id = bc.bijou_id
    JOIN messages m ON m.id = bc.message_id AND m.deleted_at IS NULL
    WHERE msg_kind = 'bijou' AND bc.message_id = msg_id
$$;

-- Gemma reading a suggestion candidate is logged like the other AI calls (drop + re-add, as in 0018).
ALTER TABLE ai_requests DROP CONSTRAINT ai_requests_kind_check;
ALTER TABLE ai_requests ADD CONSTRAINT ai_requests_kind_check
    CHECK (kind IN ('mention', 'summary', 'memory', 'memory_purge', 'memory_forget', 'bijou_detect'));
