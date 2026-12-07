-- Personal settings, the same on every device of the account (iPhone, Mac, web, Android).
-- Private: never part of USER_COLUMNS, which is sent to every user. Served by GET /settings.

-- « Afficher les styles des autres » (#32): other people's bubbles keep their own style.
ALTER TABLE users ADD COLUMN show_others_styles BOOLEAN NOT NULL DEFAULT true;

-- The conversation list shows the folders (true) or the recent conversations (false) (#10).
ALTER TABLE users ADD COLUMN conversations_by_folder BOOLEAN NOT NULL DEFAULT false;
