-- AI agents a user connects over MCP (docs/superpowers/specs/2026-10-14-mcp-agents-design.md). Additive only:
-- a rolled-back binary inserts devices with the default kind 'app', refuses agent access tokens (`bije_at_` +
-- 64 hex, 72 characters) at its 64-character check, lists and revokes agent rows like any device, and ignores
-- the new tables.

-- An agent is a device: it shows in « Appareils connectés » on every client and is revoked there.
-- session_token_hash holds the hash of its CURRENT access token.
ALTER TABLE devices
    ADD COLUMN kind TEXT NOT NULL DEFAULT 'app' CHECK (kind IN ('app', 'agent')),
    ADD COLUMN oauth_client_id TEXT,
    -- 'bije.read' or 'bije.read bije.write'.
    ADD COLUMN scopes TEXT,
    ADD COLUMN access_expires_at TIMESTAMPTZ,
    ADD COLUMN refresh_token_hash TEXT UNIQUE,
    -- The refresh token rotated out at the last refresh: a late replay of it revokes the agent.
    ADD COLUMN previous_refresh_token_hash TEXT,
    ADD COLUMN refreshed_at TIMESTAMPTZ,
    ADD COLUMN refresh_expires_at TIMESTAMPTZ,
    ADD CONSTRAINT devices_agent_columns CHECK (
        kind = 'app' OR (oauth_client_id IS NOT NULL AND scopes IS NOT NULL AND access_expires_at IS NOT NULL
                         AND refresh_token_hash IS NOT NULL AND refresh_expires_at IS NOT NULL));
CREATE INDEX devices_previous_refresh_token_hash_idx ON devices (previous_refresh_token_hash)
    WHERE previous_refresh_token_hash IS NOT NULL;

-- Clients registered by POST /oauth/register (RFC 7591). The clients that use a metadata document (their
-- client_id is an https URL) have no row: the document is fetched.
CREATE TABLE oauth_clients (
    id TEXT PRIMARY KEY,
    client_name TEXT NOT NULL,
    redirect_uris TEXT[] NOT NULL CHECK (cardinality(redirect_uris) BETWEEN 1 AND 10),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Authorization codes: hashed, 5 minutes, single use. A replayed code revokes the agent it created.
CREATE TABLE oauth_codes (
    code_hash TEXT PRIMARY KEY,
    -- A metadata document URL or an oauth_clients id (no foreign key: the former has no row).
    client_id TEXT NOT NULL,
    -- Names the agent's device row.
    client_name TEXT NOT NULL,
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    redirect_uri TEXT NOT NULL,
    code_challenge TEXT NOT NULL,
    scopes TEXT NOT NULL,
    expires_at TIMESTAMPTZ NOT NULL,
    used_at TIMESTAMPTZ,
    device_id UUID REFERENCES devices(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX oauth_codes_user_id_idx ON oauth_codes (user_id);
CREATE INDEX oauth_codes_expires_at_idx ON oauth_codes (expires_at);
