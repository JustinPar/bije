-- `/traduire` (docs/superpowers/specs/2026-11-04-translate-command-design.md): the mark and, for the author's own
-- translated message, the original, shown under the bubble. Null for every other message, and once edited or deleted.
-- Additive: a rolled-back binary ignores the column.
ALTER TABLE messages ADD COLUMN translation JSONB;

ALTER TABLE ai_requests DROP CONSTRAINT ai_requests_kind_check;
ALTER TABLE ai_requests ADD CONSTRAINT ai_requests_kind_check
    CHECK (kind IN ('mention', 'summary', 'memory', 'memory_purge', 'memory_forget', 'bijou_detect', 'translate'));
