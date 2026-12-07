-- « Enregistrer aussi les vidéos (en Wi-Fi) » (docs/superpowers/specs/2026-11-12-video-messages-design.md, #358), off by
-- default. Private like auto_save_photos: served by GET /settings only. Additive only: a rolled-back binary ignores it.
ALTER TABLE users ADD COLUMN auto_save_videos BOOLEAN NOT NULL DEFAULT false;
