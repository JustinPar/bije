-- AI personas (docs/superpowers/specs/2026-10-12-ai-personas-design.md). Additive only.
-- The persona accounts themselves are created at startup (ai::personas::ensure_accounts), never here:
-- a name already held by a human must not make this migration, and so the deploy, fail.
-- The persona that answered a mention; NULL for summaries and for requests made before personas.
ALTER TABLE ai_requests ADD COLUMN bot_user_id UUID NULL REFERENCES users(id) ON DELETE SET NULL;
