-- Voice messages (#14, docs/superpowers/specs/2026-10-12-voice-messages-design.md). 0009 is reserved
-- for the AI personas. Additive only: a rolled-back binary ignores the new columns, table and function,
-- and the apps read `kind` as a plain string (a voice message shows as an empty bubble there).
ALTER TABLE media
    ADD COLUMN duration_ms INTEGER NULL,   -- set for voice recordings only
    ADD COLUMN expired_at TIMESTAMPTZ NULL; -- the file was deleted by VOICE_AUDIO_RETENTION_DAYS

ALTER TABLE messages DROP CONSTRAINT messages_kind_check;
ALTER TABLE messages ADD CONSTRAINT messages_kind_check CHECK (kind IN ('text', 'image', 'system', 'voice'));

CREATE TABLE voice_transcripts (
    message_id UUID PRIMARY KEY REFERENCES messages(id) ON DELETE CASCADE,
    status TEXT NOT NULL CHECK (status IN ('pending', 'done', 'failed')),
    transcript TEXT,
    summary TEXT,
    attempts INTEGER NOT NULL DEFAULT 0,
    next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX voice_transcripts_due_idx ON voice_transcripts (next_attempt_at) WHERE status = 'pending';
CREATE INDEX media_voice_expiry_idx ON media (created_at) WHERE duration_ms IS NOT NULL AND expired_at IS NULL;

-- The `voice` object of MessageDto, NULL for any other message (and for a deleted voice message,
-- whose media_id is cleared). Called from MESSAGE_COLUMNS, so every message read carries it.
CREATE FUNCTION message_voice(msg_kind TEXT, msg_media_id UUID, msg_id UUID) RETURNS JSONB
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object(
        'duration_ms', COALESCE(md.duration_ms, 0),
        'status', COALESCE(vt.status, 'pending'),
        'transcript', vt.transcript,
        'summary', vt.summary,
        'audio_expired', md.expired_at IS NOT NULL)
    FROM media md
    LEFT JOIN voice_transcripts vt ON vt.message_id = msg_id
    WHERE msg_kind = 'voice' AND md.id = msg_media_id
$$;
