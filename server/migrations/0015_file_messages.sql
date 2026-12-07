-- File messages (docs/superpowers/specs/2026-10-14-file-attachments-design.md). 0015, after the group owner (0012),
-- the user settings (0013) and the group visibility (0014).
-- Additive only: a rolled-back binary ignores the new column and function, and the apps read `kind` as a plain
-- string (a file message shows as an empty bubble, or its caption, there).
ALTER TABLE media ADD COLUMN file_name TEXT NULL; -- set for files (`POST /media` purpose=file) only

ALTER TABLE messages DROP CONSTRAINT messages_kind_check;
ALTER TABLE messages ADD CONSTRAINT messages_kind_check CHECK (kind IN ('text', 'image', 'system', 'voice', 'file'));

-- The `file` object of MessageDto, NULL for any other message (and for a deleted file message, whose media_id is
-- cleared). Called from MESSAGE_COLUMNS, so every message read carries it.
CREATE FUNCTION message_file(msg_kind TEXT, msg_media_id UUID) RETURNS JSONB
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('name', md.file_name, 'size', md.size, 'mime', md.mime)
    FROM media md
    WHERE msg_kind = 'file' AND md.id = msg_media_id AND md.file_name IS NOT NULL
$$;
