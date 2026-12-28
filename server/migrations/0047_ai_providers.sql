-- AI providers through the AI SDK (docs/superpowers/specs/2026-12-28-ai-providers-design.md). Additive only: a
-- rolled-back binary ignores these tables and this column, and goes back to its environment variables.

-- The AI chosen in « Mon serveur » (`PUT /server/ai`); no row: the environment's (`AI_PROVIDER`…). At most one row.
CREATE TABLE ai_settings (
    id BOOLEAN PRIMARY KEY DEFAULT true CHECK (id),
    provider TEXT NOT NULL,
    model TEXT NOT NULL,
    base_url TEXT,
    -- AES-256-GCM, base64, bound to the provider and the address; its key is a file of the server, never in here.
    api_key_sealed TEXT,
    web BOOLEAN NOT NULL,
    code BOOLEAN NOT NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Calls to an outside AI service, per day (UTC): the daily limit, and what « Mon serveur » shows.
CREATE TABLE ai_usage (
    day DATE PRIMARY KEY,
    requests BIGINT NOT NULL DEFAULT 0,
    input_tokens BIGINT NOT NULL DEFAULT 0,
    output_tokens BIGINT NOT NULL DEFAULT 0
);

-- The outside AI service a group admin let read this group (`anthropic`, `openai-compatible:api.example.com`…). It
-- counts only while the server uses that very service: another one needs a new consent. NULL: none.
ALTER TABLE conversations ADD COLUMN ai_cloud_provider TEXT;
