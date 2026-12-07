-- Médias, liens et fichiers d'une conversation, enregistrement automatique des photos reçues
-- (docs/superpowers/specs/2026-10-20-media-links-files-design.md). Additive only: a rolled-back binary ignores
-- both columns and the index, and the apps fall back to « never save automatically ».

-- « Enregistrer les photos reçues » for the whole account, off by default. Private, like show_others_styles:
-- never part of USER_COLUMNS, served by GET /settings.
ALTER TABLE users ADD COLUMN auto_save_photos BOOLEAN NOT NULL DEFAULT false;

-- My choice for one conversation, over the account's: NULL follows it. Private: never part of MEMBER_COLUMNS
-- (unlike muted_until, nobody else learns that I keep their photos), served by GET /settings. Leaving the
-- conversation deletes the row, and the choice with it.
ALTER TABLE members ADD COLUMN auto_save_photos BOOLEAN;

-- GET /conversations/{id}/shared?tab=media|files, newest first.
CREATE INDEX messages_shared_idx ON messages (conversation_id, kind, seq) WHERE deleted_at IS NULL AND kind IN ('image', 'file');
