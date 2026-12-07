-- Group owner and role of new members (docs/superpowers/specs/2026-10-14-group-owner-roles-design.md).
-- Additive: a previous binary still runs on this schema (new groups then have no owner until someone leaves,
-- and new_member_role takes its default).
ALTER TABLE conversations
    ADD COLUMN owner_user_id UUID NULL REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN new_member_role TEXT NOT NULL DEFAULT 'admin' CHECK (new_member_role IN ('admin', 'member'));

-- Owner: the earliest-joined human admin (the creator, or the member promoted when they left),
-- else the earliest-joined human. Groups with only bots keep no owner.
UPDATE conversations c SET owner_user_id = (
    SELECT m.user_id FROM members m JOIN users u ON u.id = m.user_id
    WHERE m.conversation_id = c.id AND u.kind = 'human'
    ORDER BY (m.role = 'admin') DESC, m.joined_at, m.user_id
    LIMIT 1
)
WHERE c.kind = 'group';

-- Backfill: every human member of a group becomes admin. Bots stay members.
UPDATE members m SET role = 'admin'
FROM conversations c, users u
WHERE c.id = m.conversation_id AND c.kind = 'group' AND u.id = m.user_id AND u.kind = 'human' AND m.role <> 'admin';
