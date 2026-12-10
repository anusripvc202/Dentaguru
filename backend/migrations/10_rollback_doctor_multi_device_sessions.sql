-- =============================================================================
-- Rollback 10: Revert Doctor Multi-Device Session Management
-- =============================================================================
-- Target Environment: Staging Supabase ONLY (`ojinzcdldwugpnxrnjcq`).
--
-- Impact Warning:
--   - Drops `public.user_device_sessions` and all its indexes/constraints.
--   - Any active Doctor JWT issued AFTER Migration 10 carrying a `sid` claim
--     will fail closed with HTTP 503 (`SESSION_STORE_UNAVAILABLE`) because
--     `authenticateJWT` strictly refuses to bypass session validation when a
--     `sid` claim is present. Affected Doctors must re-authenticate to receive
--     legacy stateless tokens.
--   - Does NOT modify `public.users`, `public.dentists`, or any clinical data.
-- =============================================================================

BEGIN;

DROP INDEX IF EXISTS public.idx_user_device_sessions_expires_at;
DROP INDEX IF EXISTS public.idx_user_device_sessions_user_device;
DROP INDEX IF EXISTS public.idx_user_device_sessions_refresh_hash;
DROP INDEX IF EXISTS public.idx_user_device_sessions_user_active;

DROP TABLE IF EXISTS public.user_device_sessions;

COMMIT;
