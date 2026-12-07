-- GIF (#13, docs/superpowers/specs/2026-10-15-gif-design.md). Additive only: a previous binary ignores the new
-- column (it serves an animated file under its stored type, image/gif or image/webp, as it serves any media).
ALTER TABLE media ADD COLUMN animated BOOLEAN NOT NULL DEFAULT false; -- an animated GIF or WebP kept as uploaded

-- The `image` object of MessageDto, NULL for any other message (and for a deleted image message, whose media_id is
-- cleared). Called from MESSAGE_COLUMNS, so every message read carries it. An older app ignores it and shows the
-- thumbnail, a still first frame.
CREATE FUNCTION message_image(msg_kind TEXT, msg_media_id UUID) RETURNS JSONB
LANGUAGE sql STABLE AS $$
    SELECT jsonb_build_object('mime', md.mime, 'width', md.width, 'height', md.height, 'animated', md.animated)
    FROM media md
    WHERE msg_kind = 'image' AND md.id = msg_media_id
$$;
