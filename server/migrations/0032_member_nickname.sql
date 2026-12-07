-- Surnom et titre par conversation (#261, docs/superpowers/specs/2026-10-21-nickname-title-design.md).
-- Additive only: a rolled-back binary ignores both columns. Groups only, set by the member through
-- PUT /conversations/{id}/nickname; part of MEMBER_COLUMNS (everyone in the group reads them). Leaving the
-- conversation deletes the row, so a member who comes back starts with neither.
ALTER TABLE members ADD COLUMN nickname TEXT, ADD COLUMN title TEXT;
