-- Three reminders (#285, docs/superpowers/specs/2026-10-21-slash-commands-design.md, « Suite »): `/rappel` and
-- `/rappelperso` leave no message in the conversation, so a reminder may have no message; `/rappelatous` keeps the
-- quoted message (the reminders of 0033). Additive: a rolled-back binary joins on `message_id` and skips the new rows.
ALTER TABLE reminders ALTER COLUMN message_id DROP NOT NULL;
ALTER TABLE reminders ADD COLUMN kind TEXT NOT NULL DEFAULT 'quoted' CHECK (kind IN ('quoted', 'shared', 'personal'));
-- The text to remind (`shared`, `personal`); a quoted reminder reads its message.
ALTER TABLE reminders ADD COLUMN body TEXT;
-- The message the request answered: bije_app's reminder quotes it (`shared`).
ALTER TABLE reminders ADD COLUMN reply_to_id UUID REFERENCES messages(id) ON DELETE SET NULL;
-- The app's `client_id` of a request with no message: a retry finds the reminder instead of adding one.
ALTER TABLE reminders ADD COLUMN client_id TEXT;
ALTER TABLE reminders ADD CONSTRAINT reminders_kind_message CHECK ((kind = 'quoted') = (message_id IS NOT NULL));
CREATE UNIQUE INDEX reminders_author_client_idx ON reminders (author_id, client_id) WHERE client_id IS NOT NULL;
