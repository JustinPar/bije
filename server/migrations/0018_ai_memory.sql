-- Per-group AI memory (docs/superpowers/specs/2026-10-15-ai-memory-design.md). The new columns and tables are additive; widening the
-- ai_requests kind CHECK (drop + re-add) is accepted like migrations 0010 and 0015.
ALTER TABLE conversations
    ADD COLUMN ai_memory_enabled BOOLEAN NOT NULL DEFAULT false,
    -- Last message seq the memory has read.
    ADD COLUMN ai_memory_seq BIGINT NOT NULL DEFAULT 0,
    -- Last successful update (also set when the memory is switched on).
    ADD COLUMN ai_memory_updated_at TIMESTAMPTZ NULL,
    -- Upper bound of the running history backfill, NULL when none.
    ADD COLUMN ai_memory_backfill_until BIGINT NULL;

CREATE TABLE ai_memories (
    id UUID PRIMARY KEY,
    conversation_id UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    category TEXT NOT NULL CHECK (category IN ('people', 'topics', 'dynamics')),
    subject_user_id UUID NULL REFERENCES users(id) ON DELETE CASCADE,
    text TEXT NOT NULL CHECK (char_length(text) BETWEEN 1 AND 300),
    source_seqs BIGINT[] NOT NULL,
    needs_review BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    CHECK ((category = 'people') = (subject_user_id IS NOT NULL))
);
CREATE INDEX ai_memories_conversation_idx ON ai_memories (conversation_id, category);

-- Messages the memory must not learn from again after a forget.
CREATE TABLE ai_memory_excluded (
    conversation_id UUID NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
    seq BIGINT NOT NULL,
    PRIMARY KEY (conversation_id, seq)
);

ALTER TABLE ai_requests DROP CONSTRAINT ai_requests_kind_check;
ALTER TABLE ai_requests ADD CONSTRAINT ai_requests_kind_check
    CHECK (kind IN ('mention', 'summary', 'memory', 'memory_purge', 'memory_forget'));
