-- Public and private groups (docs/superpowers/specs/2026-10-14-public-groups-design.md). Additive only:
-- existing groups stay private, and an older server, which never writes the column, keeps creating private ones.
ALTER TABLE conversations
    ADD COLUMN visibility TEXT NOT NULL DEFAULT 'private'
        CHECK (visibility IN ('private', 'public')),
    ADD CONSTRAINT conversations_direct_is_private CHECK (kind = 'group' OR visibility = 'private');

-- GET /conversations/public lists them all.
CREATE INDEX conversations_public_idx ON conversations (id) WHERE visibility = 'public';
