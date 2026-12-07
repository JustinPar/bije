-- The system account « bije_app » (#213): posts the disk alert and the release notes, never joins a
-- conversation. Created at startup (`system_user::ensure_account`), like the AI personas.
ALTER TABLE users DROP CONSTRAINT users_kind_check;
ALTER TABLE users ADD CONSTRAINT users_kind_check CHECK (kind IN ('human', 'bot', 'system'));
