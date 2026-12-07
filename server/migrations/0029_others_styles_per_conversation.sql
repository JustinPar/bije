-- « Afficher les styles des autres » (#32) becomes off by default, and can be chosen per conversation.
-- Spec: docs/superpowers/specs/2026-10-20-others-styles-per-conversation-design.md.

-- The column cannot tell a choice from the old default (true): every account goes to the new default
-- once, those who want the others' styles turn them back on.
ALTER TABLE users ALTER COLUMN show_others_styles SET DEFAULT false;
UPDATE users SET show_others_styles = false;

-- My own choice for one conversation, which wins over users.show_others_styles there. Private: served
-- by GET /settings only. No row = the general choice applies. Additive: a rolled-back binary ignores it.
CREATE TABLE member_settings (
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    conversation_id UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    show_others_styles BOOLEAN NOT NULL,
    PRIMARY KEY (user_id, conversation_id)
);
