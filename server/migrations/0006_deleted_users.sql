-- Account deletion (#86). Additive: a rolled-back binary sees a deleted account as an ordinary
-- user named « Compte supprimé » without a password, which nobody can sign in to.
ALTER TABLE users ADD COLUMN deleted_at TIMESTAMPTZ;

-- Several deleted accounts share the name « Compte supprimé »: uniqueness binds live accounts only.
DROP INDEX users_display_name_lower_idx;
CREATE UNIQUE INDEX users_display_name_lower_idx ON users (lower(display_name)) WHERE deleted_at IS NULL;
