-- Report a message, block a person, terms of use (#3, docs/superpowers/specs/2026-12-26-report-block-design.md).

-- When the account accepted the terms of use; NULL for accounts made before them (or by an older app), which the
-- apps then ask once (`PUT /users/me/terms`).
ALTER TABLE users ADD COLUMN terms_accepted_at TIMESTAMPTZ;

-- One report per message and reporter: reporting again replaces the reason. `resolved_at` is set by the operator's
-- commands (`server delete-message`, `server remove-user`).
CREATE TABLE reports (
    id UUID PRIMARY KEY,
    message_id UUID NOT NULL REFERENCES messages (id) ON DELETE CASCADE,
    reporter_id UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    reason TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    resolved_at TIMESTAMPTZ,
    UNIQUE (message_id, reporter_id)
);
CREATE INDEX reports_unresolved ON reports (created_at) WHERE resolved_at IS NULL;

-- `blocker_id` blocked `blocked_id`: neither writes in their direct conversation, the blocker gets no push for the
-- other's messages, and the other cannot add the blocker to a group.
CREATE TABLE blocks (
    blocker_id UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    blocked_id UUID NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (blocker_id, blocked_id)
);
CREATE INDEX blocks_blocked ON blocks (blocked_id);
