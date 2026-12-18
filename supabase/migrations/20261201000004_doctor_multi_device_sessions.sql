-- =============================================================================
-- Migration 10: Doctor Multi-Device Session Management (GS Health / DentaGuru)
-- =============================================================================
-- Target Environment: Staging Supabase ONLY (`ojinzcdldwugpnxrnjcq`) until
-- explicitly approved for Production.
--
-- Purpose:
--   1. Create `public.user_device_sessions` to track independent per-device
--      authenticated sessions (initially enforced for Doctors, extensible to
--      all roles without schema changes).
--   2. Store ONLY SHA-256 hashes of refresh tokens (`refresh_token_hash`),
--      never raw refresh tokens or access tokens.
--   3. Support atomic refresh-token rotation (PostgreSQL row-level CAS update
--      on `(id, user_id, refresh_token_hash, is_active)`), remote single-device
--      revocation, and logout-from-all-devices.
--   4. Enforce strict Migration 09-aligned security: RLS enabled with ZERO
--      `anon` or `authenticated` privileges; backend `service_role` exclusively
--      manages device sessions via verified JWTs.
--
-- Non-Destructive Guarantee:
--   - Does NOT modify or drop existing `public.users` rows or columns.
--   - Existing legacy sessions without a `sid` claim continue working cleanly.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.user_device_sessions (
    id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id            UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    user_role          TEXT NOT NULL,
    device_id          TEXT NOT NULL,
    device_name        TEXT NOT NULL DEFAULT 'Unknown Device',
    device_type        TEXT NOT NULL DEFAULT 'mobile',       -- mobile | tablet | desktop | web
    platform           TEXT NOT NULL DEFAULT 'unknown',      -- android | ios | web | windows | macos | linux
    app_version        TEXT,
    user_agent         TEXT,
    ip_address         TEXT,
    refresh_token_hash TEXT NOT NULL,                        -- SHA-256 hex digest (64 chars); raw token NEVER stored
    fcm_token          TEXT,                                 -- optional per-device push notification token
    is_active          BOOLEAN NOT NULL DEFAULT true,
    created_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    last_active_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at         TIMESTAMPTZ NOT NULL,
    revoked_at         TIMESTAMPTZ,
    revoked_reason     TEXT,                                 -- LOGOUT | REMOTE_REVOKE | LOGOUT_ALL | ACCOUNT_DEACTIVATED | TOKEN_REUSE

    CONSTRAINT chk_user_device_sessions_device_type
        CHECK (device_type IN ('mobile', 'tablet', 'desktop', 'web', 'unknown')),
    CONSTRAINT chk_user_device_sessions_refresh_hash_sha256
        CHECK (char_length(refresh_token_hash) = 64 AND refresh_token_hash ~ '^[0-9a-f]{64}$'),
    CONSTRAINT chk_user_device_sessions_revocation_consistency
        CHECK (
            (is_active = true AND revoked_at IS NULL)
            OR (is_active = false AND revoked_at IS NOT NULL)
        )
);

-- Fast listing of a user's active devices ordered by most recently active
CREATE INDEX IF NOT EXISTS idx_user_device_sessions_user_active
    ON public.user_device_sessions (user_id, is_active, last_active_at DESC);

-- Fast lookup by refresh token hash during atomic refresh rotation
CREATE INDEX IF NOT EXISTS idx_user_device_sessions_refresh_hash
    ON public.user_device_sessions (refresh_token_hash);

-- Fast lookup by (user_id, device_id) when re-authenticating on the same device
CREATE INDEX IF NOT EXISTS idx_user_device_sessions_user_device
    ON public.user_device_sessions (user_id, device_id, is_active);

-- Cleanup index for expired sessions
CREATE INDEX IF NOT EXISTS idx_user_device_sessions_expires_at
    ON public.user_device_sessions (expires_at);

-- Strict Row-Level Security & Table Privileges (service_role ONLY)
ALTER TABLE public.user_device_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_device_sessions FORCE ROW LEVEL SECURITY;

-- Remove all client-role access (PostgREST anon & authenticated must NEVER read refresh_token_hash or session rows)
REVOKE ALL ON TABLE public.user_device_sessions FROM PUBLIC;
REVOKE ALL ON TABLE public.user_device_sessions FROM anon;
REVOKE ALL ON TABLE public.user_device_sessions FROM authenticated;

-- Express backend operates exclusively via service_role
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.user_device_sessions TO service_role;

COMMENT ON TABLE public.user_device_sessions IS
    'Per-device authenticated sessions for multi-device login, atomic refresh-token rotation, and remote device revocation. Strictly service_role only.';

COMMIT;
