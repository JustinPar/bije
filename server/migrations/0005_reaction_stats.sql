-- Reaction stats and the conversation king (docs/superpowers/specs/2026-10-03-reaction-stats-design.md).
-- Additive only: an older binary ignores the new columns and the crown freezes.
ALTER TABLE conversations
    ADD COLUMN king_user_id UUID NULL REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN king_announced_at TIMESTAMPTZ NULL;

-- The 7-day window (leaderboard, crown) and « Mes stats » (reactions I gave).
CREATE INDEX reactions_created_at_idx ON reactions (created_at);
CREATE INDEX reactions_user_id_created_at_idx ON reactions (user_id, created_at);
