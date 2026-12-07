-- #301: the AI log keeps no text any more (who, when, what kind, how long, how it ended). The prompts and answers
-- logged so far held people's messages, which must not outlive their deletion: emptied here, and rows older than
-- 30 days dropped at once (the daily retention keeps it that way from now on).
DELETE FROM ai_requests WHERE created_at < now() - interval '30 days';
UPDATE ai_requests SET prompt = '', response = NULL WHERE prompt <> '' OR response IS NOT NULL;
