-- Blocking external AI agents (MCP) in a conversation (#224). A group's flag, set by an admin; in a direct
-- conversation each member's own refusal (one refusal blocks both). Blocked, the conversation is invisible
-- to every agent token. Additive: a rolled-back binary ignores both and agents see everything again.
ALTER TABLE conversations ADD COLUMN agents_blocked BOOLEAN NOT NULL DEFAULT false;
ALTER TABLE members ADD COLUMN agents_blocked BOOLEAN NOT NULL DEFAULT false;
