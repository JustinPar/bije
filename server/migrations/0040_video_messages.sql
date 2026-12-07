-- Video messages (docs/superpowers/specs/2026-11-12-video-messages-design.md). Additive only: a rolled-back binary
-- ignores the new kind and function, and the apps read `kind` as a plain string (a video message shows as an empty
-- bubble, or its caption, there).
ALTER TABLE messages DROP CONSTRAINT messages_kind_check;
ALTER TABLE messages ADD CONSTRAINT messages_kind_check
    CHECK (kind IN ('text', 'image', 'system', 'voice', 'file', 'poll', 'bijou', 'video'));

-- « Médias » now lists photos and videos.
DROP INDEX messages_shared_idx;
CREATE INDEX messages_shared_idx ON messages (conversation_id, kind, seq)
    WHERE deleted_at IS NULL AND kind IN ('image', 'video', 'file');

-- The `video` object of MessageDto, NULL for any other message (and for a deleted video message, whose media_id is
-- cleared). `poster`: the app sent one, served by GET /media/{id}/thumb (without one, thumb_path is the video's own
-- key). Called from MESSAGE_COLUMNS, so every message read carries it.
CREATE FUNCTION message_video(msg_kind TEXT, msg_media_id UUID) RETURNS JSONB
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('duration_ms', md.duration_ms, 'width', md.width, 'height', md.height,
                              'size', md.size, 'mime', md.mime, 'poster', md.thumb_path <> md.path)
    FROM media md
    WHERE msg_kind = 'video' AND md.id = msg_media_id AND md.mime LIKE 'video/%'
$$;
