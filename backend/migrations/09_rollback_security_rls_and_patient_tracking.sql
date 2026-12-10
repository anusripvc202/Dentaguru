-- =============================================================================
-- ROLLBACK 09 (FINAL): SAFE RESTORATION OF PRE-MIGRATION 09 RLS & GRANT STATE
-- Target Environment: STAGING SUPABASE ONLY (ojinzcdldwugpnxrnjcq)
-- NEVER run on production (fommrwxpqzkcktweosgp).
--
-- IMPORTANT SECURITY & BEHAVIOR NOTES:
--   1. Simply dropping Migration 09 policies while leaving RLS enabled or
--      leaving table/column grants revoked would lock out `anon`/`authenticated`.
--      Therefore, this rollback script explicitly restores the exact
--      pre-Migration 09 state from `supabase_schema.sql`, Migration 01, and
--      Supabase default `public` schema table grants:
--        - Drops Migration 09 strict RLS policies & `public.is_active_main_admin()`.
--        - Restores the original `"Allow All ..."` policies on the 12 tables
--          that previously had them.
--        - Disables RLS on the 3 tables (`clinic_doctors`,
--          `doctor_favourite_doctors`, `verification_audit_logs`) that had no
--          RLS before Migration 09.
--        - Restores default Supabase table-level `ALL` grants for `anon`,
--          `authenticated`, and `service_role` on the 15 pre-existing tables.
--   2. CRITICAL SECURITY WARNING:
--      Restoring the legacy `"Allow All ..."` policies AND default table grants
--      RE-OPENS permissive `anon` / `authenticated` PostgREST access on all 15
--      tables, INCLUDING `public.users.password`, `public.users.refresh_tokens`,
--      `public.users.device_token`, `public.users.biometric_token`, and
--      `public.users.permissions`!
--      Use this rollback ONLY in Staging during emergency troubleshooting, and
--      re-apply hardened Migration 09 immediately after resolving the issue.
--   3. NON-DESTRUCTIVE DATA PRESERVATION (What cannot/should not be rolled back
--      automatically):
--        - `public.appointment_status_history` table and any logged transition
--          rows are intentionally KEPT (not dropped) to avoid losing audit data.
--          Its RLS remains enabled and grants remain `service_role` only.
--        - `public.medical_records` columns (`symptoms`, `treatment`,
--          `attachments`, `follow_up_date`) are intentionally KEPT because
--          `supabase_schema.sql` already defined them and dropping columns would
--          permanently destroy saved clinical data.
--        - Any custom manual policies or grants that existed in Staging outside
--          `supabase_schema.sql` / `migrations/01` cannot be reconstructed
--          automatically; export `pg_policies` and `role_table_grants` before
--          running Migration 09 if custom out-of-band grants exist.
-- =============================================================================

BEGIN;

-- =============================================================================
-- 1. DROP MIGRATION 09 STRICT POLICIES
-- =============================================================================
DROP POLICY IF EXISTS "users_self_select" ON public.users;
DROP POLICY IF EXISTS "users_self_update" ON public.users;
DROP POLICY IF EXISTS "appointments_participant_select" ON public.appointments;
DROP POLICY IF EXISTS "medical_records_owner_or_author_select" ON public.medical_records;
DROP POLICY IF EXISTS "problem_requests_owner_or_assigned_select" ON public.patient_problem_requests;
DROP POLICY IF EXISTS "dentist_suggestions_participant_select" ON public.dentist_suggestions;
DROP POLICY IF EXISTS "referrals_participant_select" ON public.referrals;
DROP POLICY IF EXISTS "notifications_recipient_select" ON public.notifications;

-- Optional tables guarded with to_regclass() so rollback succeeds even if optional migrations are absent
DO $$
BEGIN
    IF to_regclass('public.clinic_doctors') IS NOT NULL THEN
        DROP POLICY IF EXISTS "clinic_doctors_authenticated_read" ON public.clinic_doctors;
    END IF;
    IF to_regclass('public.doctor_favourite_doctors') IS NOT NULL THEN
        DROP POLICY IF EXISTS "doctor_favourite_doctors_owner" ON public.doctor_favourite_doctors;
        DROP POLICY IF EXISTS "doctor_favourite_doctors_owner_select" ON public.doctor_favourite_doctors;
    END IF;
    IF to_regclass('public.appointment_status_history') IS NOT NULL THEN
        DROP POLICY IF EXISTS "appt_status_history_admin_select" ON public.appointment_status_history;
    END IF;
END $$;

-- =============================================================================
-- 2. DROP HELPER FUNCTION INTRODUCED BY MIGRATION 09
-- =============================================================================
DROP FUNCTION IF EXISTS public.is_active_main_admin();

-- =============================================================================
-- 3. RESTORE PRE-MIGRATION 09 POLICIES ON THE 12 TABLES WITH RLS ENABLED
--    (Matches exact policy names & definitions in `supabase_schema.sql:419-450`
--     and `migrations/01_district_management_and_assignment_audit.sql:122-136`)
-- =============================================================================
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'users' AND policyname = 'Allow All Users') THEN
        CREATE POLICY "Allow All Users" ON public.users FOR ALL USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'appointments' AND policyname = 'Allow All Appointments') THEN
        CREATE POLICY "Allow All Appointments" ON public.appointments FOR ALL USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'medical_records' AND policyname = 'Allow All Medical Records') THEN
        CREATE POLICY "Allow All Medical Records" ON public.medical_records FOR ALL USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'patient_problem_requests' AND policyname = 'Allow All Problem Requests') THEN
        CREATE POLICY "Allow All Problem Requests" ON public.patient_problem_requests FOR ALL USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'dentist_suggestions' AND policyname = 'Allow All Dentist Suggestions') THEN
        CREATE POLICY "Allow All Dentist Suggestions" ON public.dentist_suggestions FOR ALL USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'referrals' AND policyname = 'Allow All Referrals') THEN
        CREATE POLICY "Allow All Referrals" ON public.referrals FOR ALL USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'notifications' AND policyname = 'Allow All Notifications') THEN
        CREATE POLICY "Allow All Notifications" ON public.notifications FOR ALL USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'audit_logs' AND policyname = 'Allow All Audit Logs') THEN
        CREATE POLICY "Allow All Audit Logs" ON public.audit_logs FOR ALL USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'patient_assignment_history' AND policyname = 'Allow All Patient Assignment History') THEN
        CREATE POLICY "Allow All Patient Assignment History" ON public.patient_assignment_history FOR ALL USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'permission_change_history' AND policyname = 'Allow All Permission Change History') THEN
        CREATE POLICY "Allow All Permission Change History" ON public.permission_change_history FOR ALL USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'sub_admin_districts' AND policyname = 'Allow All Sub Admin Districts') THEN
        CREATE POLICY "Allow All Sub Admin Districts" ON public.sub_admin_districts FOR ALL USING (true);
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'public' AND tablename = 'sub_admin_permissions' AND policyname = 'Allow All Sub Admin Permissions') THEN
        CREATE POLICY "Allow All Sub Admin Permissions" ON public.sub_admin_permissions FOR ALL USING (true);
    END IF;
END $$;

-- =============================================================================
-- 4. RESTORE PRE-MIGRATION 09 RLS-DISABLED STATE ON OPTIONAL TABLES THAT HAD NO RLS
--    (Guarded with to_regclass() so rollback never fails if any table does not exist)
-- =============================================================================
DO $$
BEGIN
    IF to_regclass('public.clinic_doctors') IS NOT NULL THEN
        ALTER TABLE public.clinic_doctors DISABLE ROW LEVEL SECURITY;
    END IF;
    IF to_regclass('public.doctor_favourite_doctors') IS NOT NULL THEN
        ALTER TABLE public.doctor_favourite_doctors DISABLE ROW LEVEL SECURITY;
    END IF;
    IF to_regclass('public.verification_audit_logs') IS NOT NULL THEN
        ALTER TABLE public.verification_audit_logs DISABLE ROW LEVEL SECURITY;
    END IF;
END $$;

-- =============================================================================
-- 5. RESTORE PRE-MIGRATION 09 SUPABASE DEFAULT TABLE GRANTS ON PRE-EXISTING TABLES
--    (WARNING: Re-exposes `public.users.password` & `refresh_tokens` to anon/authenticated
--     exactly as before Migration 09 — STAGING EMERGENCY ROLLBACK ONLY!)
-- =============================================================================
GRANT ALL ON TABLE
    public.users,
    public.appointments,
    public.medical_records,
    public.patient_problem_requests,
    public.dentist_suggestions,
    public.referrals,
    public.notifications,
    public.patient_assignment_history,
    public.audit_logs,
    public.permission_change_history,
    public.sub_admin_districts,
    public.sub_admin_permissions
TO anon, authenticated, service_role;

DO $$
BEGIN
    IF to_regclass('public.clinic_doctors') IS NOT NULL THEN
        GRANT ALL ON TABLE public.clinic_doctors TO anon, authenticated, service_role;
    END IF;
    IF to_regclass('public.doctor_favourite_doctors') IS NOT NULL THEN
        GRANT ALL ON TABLE public.doctor_favourite_doctors TO anon, authenticated, service_role;
    END IF;
    IF to_regclass('public.verification_audit_logs') IS NOT NULL THEN
        GRANT ALL ON TABLE public.verification_audit_logs TO anon, authenticated, service_role;
    END IF;
END $$;

-- =============================================================================
-- 6. PART C SCHEMA OBJECTS (INTENTIONALLY PRESERVED FOR DATA SAFETY)
--    - `public.appointment_status_history`: kept intact; RLS stays enabled and
--      table grants remain `service_role` only (zero anon/authenticated access).
--    - `public.medical_records` columns (`symptoms`, `treatment`, `attachments`,
--      `follow_up_date`): kept intact to prevent clinical data loss.
--    If a destructive full teardown in an empty staging test DB is ever needed,
--    uncomment the line below manually:
--      DROP TABLE IF EXISTS public.appointment_status_history;
-- =============================================================================

COMMIT;
