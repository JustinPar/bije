-- Customisable quick reactions: the emoji row of the long-press menu. Additive only: NULL or no row
-- means « use the next level ». Resolution, most specific first (done by the app):
--   1. member_quick_reactions : my list for this conversation (private)
--   2. conversations.quick_reactions : the list a group admin set for everyone in the group
--   3. users.quick_reactions : my general list (private)
--   4. the built-in emojis of the app

-- Private: never part of USER_COLUMNS, which is sent to every user.
ALTER TABLE users ADD COLUMN quick_reactions TEXT[];

-- Public to the members, like the title: part of the conversation payloads.
ALTER TABLE conversations ADD COLUMN quick_reactions TEXT[];

-- Private to the member. No row = no list of my own for this conversation.
CREATE TABLE member_quick_reactions (
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    conversation_id UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    emojis TEXT[] NOT NULL,
    PRIMARY KEY (user_id, conversation_id)
);
