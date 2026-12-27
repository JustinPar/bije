-- Invitations made from the app (docs/superpowers/specs/2026-12-27-one-click-server-design.md): who invited whom.
-- The author of the invitation used at sign-up; NULL for `server invite`, the first invitation of the logs, the setup
-- code (`SETUP_CODE`) and the accounts made before this column. Shown by `server reports` next to a reported author.
-- Additive only: a rolled-back binary ignores it.
ALTER TABLE users ADD COLUMN invited_by UUID REFERENCES users (id) ON DELETE SET NULL;

-- `GET /invites` and the limit of 20 active invitations per person read by author.
CREATE INDEX invites_created_by ON invites (created_by) WHERE created_by IS NOT NULL;
