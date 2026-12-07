-- Messages an AI agent sent for its user, and the agents' sending limits
-- (docs/superpowers/specs/2026-10-17-agent-limits-and-mark-design.md). Additive only: a rolled-back binary
-- ignores the column (its inserts take the default) and the table.

-- Sent through MCP by the author's agent: the apps show « via l'IA de Martin » under the bubble.
ALTER TABLE messages ADD COLUMN via_agent BOOLEAN NOT NULL DEFAULT false;

-- Every message and reaction an agent sends, counted per user (all their agents together) against the
-- limits of `mcp::limits`. Kept a day: the daily purge removes older rows.
CREATE TABLE agent_actions (
    id BIGSERIAL PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    conversation_id UUID NOT NULL REFERENCES conversations (id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK (kind IN ('message', 'reaction')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX agent_actions_user_created_idx ON agent_actions (user_id, created_at);
