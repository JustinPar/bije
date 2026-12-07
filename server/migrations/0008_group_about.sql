-- Group description and instructions for @ia (docs/superpowers/specs/2026-10-12-group-description-ai-instructions-design.md).
-- Additive only. Public to the members, like the title: part of the conversation payloads.
ALTER TABLE conversations
    ADD COLUMN description TEXT NULL,
    ADD COLUMN ai_instructions TEXT NULL;
