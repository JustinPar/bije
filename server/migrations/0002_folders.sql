-- Personal conversation folders (backlog batch 1). Additive only: a rolled-back binary ignores all of it.

-- Events visible to one user only (all their devices). NULL = the existing rules (conversation
-- members, or everyone when conversation_id is NULL). A rolled-back binary ignores this column and
-- would show such events to everyone, so their payloads never carry private data.
ALTER TABLE events ADD COLUMN user_id UUID;
CREATE INDEX events_user_id_id_idx ON events (user_id, id) WHERE user_id IS NOT NULL;

CREATE TABLE folders (
    id UUID PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX folders_user_name_idx ON folders (user_id, lower(name));

-- One folder per (user, conversation); no row = « Sans dossier ».
CREATE TABLE folder_items (
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    conversation_id UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    folder_id UUID NOT NULL REFERENCES folders(id) ON DELETE CASCADE,
    PRIMARY KEY (user_id, conversation_id)
);
CREATE INDEX folder_items_folder_id_idx ON folder_items (folder_id);
