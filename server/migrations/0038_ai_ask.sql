-- « Demander à l'IA » in the search (spec docs/superpowers/specs/2026-11-06-ask-ai-search-design.md): its calls are
-- logged like a summary's, kind 'ask'. A question asked in the whole history belongs to no conversation, so the log's
-- conversation becomes optional. Additive for a rolled-back binary: it never reads the log's conversation, and the
-- kinds it writes are all still allowed. The CHECK is dropped and added again, as in 0018, 0027 and 0036 (whose
-- 'translate' must stay).
ALTER TABLE ai_requests DROP CONSTRAINT ai_requests_kind_check;
ALTER TABLE ai_requests ADD CONSTRAINT ai_requests_kind_check
    CHECK (kind IN ('mention', 'summary', 'memory', 'memory_purge', 'memory_forget', 'bijou_detect', 'translate', 'ask'));
ALTER TABLE ai_requests ALTER COLUMN conversation_id DROP NOT NULL;
