

-- =============================================================================
-- MIGRATION 09 (FINAL HARDENED): SECURITY RLS, COLUMN-LEVEL PRIVILEGES &
--                                PATIENT TRACKING SCHEMA
-- Target Environment: STAGING SUPABASE ONLY (ojinzcdldwugpnxrnjcq)
-- NEVER run on production (fommrwxpqzkcktweosgp) without separate sign-off.
--
-- Security & Schema Hardening Summary:
--   1. Replaced raw `(auth.jwt() ->> 'app_role') = 'ADMIN'` with hardened
--      SECURITY DEFINER function `public.is_active_main_admin()` that checks
--      live `public.users` (role + ACTIVE status) AND validates `app_role`
--      when present, supporting both Realtime JWTs and GoTrue Auth JWTs safely
--      without RLS recursion and excluding Sub-Admins.
--   2. Column-level least-privilege hardening on `public.users`:
--        - Revokes ALL table privileges from `PUBLIC`, `anon`, `authenticated`.
--        - Grants `SELECT` to `authenticated` ONLY on an explicit allowlist of
--          safe profile columns (dynamically checked against
--          `information_schema.columns`).
--        - Strictly blocks `password`, `password_hash` (if present),
--          `refresh_tokens`, `device_token`, `biometric_token`, and
--          `permissions` for BOTH regular authenticated users AND Main Admin
--          via PostgREST (including `select=*`, which PostgreSQL rejects
--          fail-closed with 42501).
--        - Preserves full `service_role` access for Express `supabaseAdmin`.
--   3. Defense-in-depth privilege tightening across all other 15 targeted
--      tables:
--        - Revokes ALL privileges from `PUBLIC`, `anon`, `authenticated` on all
--          15 tables; grants read-only `SELECT` to `authenticated` ONLY on the
--          9 RLS-scoped read tables, and ZERO client privileges on the 6
--          strictly `service_role`-only audit/RBAC tables.
--        - Explicitly preserves `GRANT ALL` for `service_role` on all 16 tables.
--   4. Removed unsafe `users_self_update` policy on `public.users` to prevent
--      self-privilege escalation via PostgREST.
--   5. Fixed `public.referrals` policy (removed non-existent `clinic_id`;
--      resolved clinic visibility via `dentists.clinic_id` and conditionally
--      `clinic_doctors` when present).
--   6. Added safe `to_regclass(...) IS NOT NULL` guards for optional tables
--      (`clinic_doctors`, `doctor_favourite_doctors`, `verification_audit_logs`)
--      so Staging executes cleanly even before optional migrations are applied.
--   7. Extended `public.appointments` clinic visibility to honor active
--      `public.clinic_doctors` associations when that table exists.
--   8. Added `attachments JSONB DEFAULT '[]'` alongside `symptoms`, `treatment`,
--      and `follow_up_date` on `public.medical_records` (`IF NOT EXISTS`), and
--      created `public.appointment_status_history`.
--
-- Execution Requirement:
--   Run in Supabase SQL Editor as `postgres` (default owner with BYPASSRLS) so
--   `public.is_active_main_admin()` reads `public.users` without RLS recursion.
--
-- Idempotent & Non-Destructive: Safe to run multiple times; modifies zero
-- existing patient rows. Express backend (`service_role`) bypasses RLS.
-- =============================================================================

BEGIN;

-- =============================================================================
-- 0. HARDENED SECURITY DEFINER HELPER FOR ACTIVE MAIN ADMIN VERIFICATION
--    - Checks canonical public.users row for auth.uid() (authoritative DB role)
--    - Enforces explicit ACTIVE status (rejects deactivated/suspended accounts)
--    - Strictly excludes Sub-Admin / Coordinator roles
--    - If Realtime JWT `app_role` claim is present, requires it to equal 'ADMIN'
--    - Revokes PUBLIC and anon execute privileges (least privilege)
-- =============================================================================
CREATE OR REPLACE FUNCTION public.is_active_main_admin()
RETURNS BOOLEAN
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_uid UUID := auth.uid();
    v_jwt_app_role TEXT := NULLIF(BTRIM(COALESCE(auth.jwt() ->> 'app_role', '')), '');
    v_db_role TEXT;
    v_db_status TEXT;
BEGIN
    IF v_uid IS NULL THEN
        RETURN FALSE;
    END IF;

    -- If a backend-minted Realtime JWT carries an app_role claim, enforce fail-closed consistency
    IF v_jwt_app_role IS NOT NULL AND UPPER(v_jwt_app_role) <> 'ADMIN' THEN
        RETURN FALSE;
    END IF;

    SELECT
        LOWER(BTRIM(COALESCE(u.role, ''))),
        UPPER(BTRIM(COALESCE(u.status, 'ACTIVE')))
    INTO v_db_role, v_db_status
    FROM public.users u
    WHERE u.id = v_uid
    LIMIT 1;

    IF v_db_role IS NULL THEN
        RETURN FALSE;
    END IF;

    IF v_db_status <> 'ACTIVE' THEN
        RETURN FALSE;
    END IF;

    RETURN v_db_role IN ('admin', 'primaryadmin', 'primary_admin', 'superadmin', 'super_admin');
END;
$$;

REVOKE ALL ON FUNCTION public.is_active_main_admin() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.is_active_main_admin() FROM anon;
GRANT EXECUTE ON FUNCTION public.is_active_main_admin() TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_active_main_admin() TO service_role;

-- =============================================================================
-- PART A: REMOVE PERMISSIVE `FOR ALL USING (true)` POLICIES & HARDEN RLS
--         (All INSERT / UPDATE / DELETE mutations route through Express API
--          with `service_role`, which bypasses RLS after JWT & RBAC checks.)
-- =============================================================================

-- 1. public.users (contains PII + `password` bcrypt hash + `refresh_tokens` + `device_token` + `biometric_token`)
--    Row-level: SELECT only for own row or active Main Admin.
--    Column-level (Part D below): `password`, `password_hash`, `refresh_tokens`,
--    `device_token`, `biometric_token`, and `permissions` are strictly revoked
--    from `anon` and `authenticated` (including Main Admin via PostgREST).
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Users" ON public.users;
DROP POLICY IF EXISTS "users_self_select" ON public.users;
DROP POLICY IF EXISTS "users_self_update" ON public.users;
CREATE POLICY "users_self_select" ON public.users
    FOR SELECT TO authenticated
    USING (
        auth.uid() = id
        OR public.is_active_main_admin()
    );

-- 2. public.appointments
--    SELECT for owning patient, assigned dentist, owning clinic (via clinic_id,
--    dentists.clinic_id, or active clinic_doctors link when present), or active Main Admin.
ALTER TABLE public.appointments ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Appointments" ON public.appointments;
DROP POLICY IF EXISTS "appointments_participant_select" ON public.appointments;
DO $$
BEGIN
    IF to_regclass('public.clinic_doctors') IS NOT NULL THEN
        EXECUTE $policy$
            CREATE POLICY "appointments_participant_select" ON public.appointments
                FOR SELECT TO authenticated
                USING (
                    patient_id = auth.uid()
                    OR dentist_id IN (SELECT d.id FROM public.dentists d WHERE d.user_id = auth.uid())
                    OR clinic_id IN (SELECT c.id FROM public.clinics c WHERE c.user_id = auth.uid())
                    OR dentist_id IN (
                        SELECT d.id
                        FROM public.dentists d
                        INNER JOIN public.clinics c ON c.id = d.clinic_id
                        WHERE c.user_id = auth.uid()
                    )
                    OR dentist_id IN (
                        SELECT cd.doctor_id
                        FROM public.clinic_doctors cd
                        INNER JOIN public.clinics c ON c.id = cd.clinic_id
                        WHERE c.user_id = auth.uid()
                          AND UPPER(COALESCE(cd.status, 'ACTIVE')) = 'ACTIVE'
                    )
                    OR public.is_active_main_admin()
                )
        $policy$;
    ELSE
        EXECUTE $policy$
            CREATE POLICY "appointments_participant_select" ON public.appointments
                FOR SELECT TO authenticated
                USING (
                    patient_id = auth.uid()
                    OR dentist_id IN (SELECT d.id FROM public.dentists d WHERE d.user_id = auth.uid())
                    OR clinic_id IN (SELECT c.id FROM public.clinics c WHERE c.user_id = auth.uid())
                    OR dentist_id IN (
                        SELECT d.id
                        FROM public.dentists d
                        INNER JOIN public.clinics c ON c.id = d.clinic_id
                        WHERE c.user_id = auth.uid()
                    )
                    OR public.is_active_main_admin()
                )
        $policy$;
    END IF;
END $$;

-- 3. public.medical_records
--    SELECT for owning patient, authoring dentist, or active Main Admin.
--    (Patient-to-doctor shared records stored in `notes` JSON are served through
--     authenticated Express `/api/v1/records*` endpoints with `service_role`.)
ALTER TABLE public.medical_records ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Medical Records" ON public.medical_records;
DROP POLICY IF EXISTS "medical_records_owner_or_author_select" ON public.medical_records;
CREATE POLICY "medical_records_owner_or_author_select" ON public.medical_records
    FOR SELECT TO authenticated
    USING (
        patient_id = auth.uid()
        OR dentist_id IN (SELECT d.id FROM public.dentists d WHERE d.user_id = auth.uid())
        OR public.is_active_main_admin()
    );

-- 4. public.patient_problem_requests & public.dentist_suggestions
ALTER TABLE public.patient_problem_requests ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Problem Requests" ON public.patient_problem_requests;
DROP POLICY IF EXISTS "problem_requests_owner_or_assigned_select" ON public.patient_problem_requests;
CREATE POLICY "problem_requests_owner_or_assigned_select" ON public.patient_problem_requests
    FOR SELECT TO authenticated
    USING (
        patient_id = auth.uid()
        OR suggested_dentist_id IN (SELECT d.id FROM public.dentists d WHERE d.user_id = auth.uid())
        OR public.is_active_main_admin()
    );

ALTER TABLE public.dentist_suggestions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Dentist Suggestions" ON public.dentist_suggestions;
DROP POLICY IF EXISTS "dentist_suggestions_participant_select" ON public.dentist_suggestions;
CREATE POLICY "dentist_suggestions_participant_select" ON public.dentist_suggestions
    FOR SELECT TO authenticated
    USING (
        patient_id = auth.uid()
        OR dentist_id IN (SELECT d.id FROM public.dentists d WHERE d.user_id = auth.uid())
        OR public.is_active_main_admin()
    );

-- 5. public.referrals
--    Schema columns: referrer_patient_id, referred_patient_id, referrer_id,
--    referred_user_id, doctor_id, assigned_doctor_id (NO clinic_id column).
--    Clinic visibility resolves via clinic's affiliated doctors (`dentists` + `clinic_doctors` when present).
ALTER TABLE public.referrals ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Referrals" ON public.referrals;
DROP POLICY IF EXISTS "referrals_participant_select" ON public.referrals;
DO $$
BEGIN
    IF to_regclass('public.clinic_doctors') IS NOT NULL THEN
        EXECUTE $policy$
            CREATE POLICY "referrals_participant_select" ON public.referrals
                FOR SELECT TO authenticated
                USING (
                    referrer_patient_id = auth.uid()
                    OR referrer_id = auth.uid()
                    OR referred_patient_id = auth.uid()
                    OR referred_user_id = auth.uid()
                    OR doctor_id IN (SELECT d.id FROM public.dentists d WHERE d.user_id = auth.uid())
                    OR assigned_doctor_id IN (SELECT d.id FROM public.dentists d WHERE d.user_id = auth.uid())
                    OR doctor_id IN (
                        SELECT d.id
                        FROM public.dentists d
                        INNER JOIN public.clinics c ON c.id = d.clinic_id
                        WHERE c.user_id = auth.uid()
                    )
                    OR assigned_doctor_id IN (
                        SELECT d.id
                        FROM public.dentists d
                        INNER JOIN public.clinics c ON c.id = d.clinic_id
                        WHERE c.user_id = auth.uid()
                    )
                    OR doctor_id IN (
                        SELECT cd.doctor_id
                        FROM public.clinic_doctors cd
                        INNER JOIN public.clinics c ON c.id = cd.clinic_id
                        WHERE c.user_id = auth.uid()
                          AND UPPER(COALESCE(cd.status, 'ACTIVE')) = 'ACTIVE'
                    )
                    OR assigned_doctor_id IN (
                        SELECT cd.doctor_id
                        FROM public.clinic_doctors cd
                        INNER JOIN public.clinics c ON c.id = cd.clinic_id
                        WHERE c.user_id = auth.uid()
                          AND UPPER(COALESCE(cd.status, 'ACTIVE')) = 'ACTIVE'
                    )
                    OR public.is_active_main_admin()
                )
        $policy$;
    ELSE
        EXECUTE $policy$
            CREATE POLICY "referrals_participant_select" ON public.referrals
                FOR SELECT TO authenticated
                USING (
                    referrer_patient_id = auth.uid()
                    OR referrer_id = auth.uid()
                    OR referred_patient_id = auth.uid()
                    OR referred_user_id = auth.uid()
                    OR doctor_id IN (SELECT d.id FROM public.dentists d WHERE d.user_id = auth.uid())
                    OR assigned_doctor_id IN (SELECT d.id FROM public.dentists d WHERE d.user_id = auth.uid())
                    OR doctor_id IN (
                        SELECT d.id
                        FROM public.dentists d
                        INNER JOIN public.clinics c ON c.id = d.clinic_id
                        WHERE c.user_id = auth.uid()
                    )
                    OR assigned_doctor_id IN (
                        SELECT d.id
                        FROM public.dentists d
                        INNER JOIN public.clinics c ON c.id = d.clinic_id
                        WHERE c.user_id = auth.uid()
                    )
                    OR public.is_active_main_admin()
                )
        $policy$;
    END IF;
END $$;

-- 6. public.notifications
--    `recipient_id` is VARCHAR(255) storing user UUID, dentist UUID, clinic UUID,
--    or 'ALL_ADMINS' (for active Main Admin only via is_active_main_admin()).
--    Never exposes wildcard 'ALL' or 'ALL_ADMINS' rows to patients/doctors/clinics/sub-admins.
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Notifications" ON public.notifications;
DROP POLICY IF EXISTS "notifications_recipient_select" ON public.notifications;
CREATE POLICY "notifications_recipient_select" ON public.notifications
    FOR SELECT TO authenticated
    USING (
        recipient_id = auth.uid()::text
        OR recipient_id IN (SELECT d.id::text FROM public.dentists d WHERE d.user_id = auth.uid())
        OR recipient_id IN (SELECT c.id::text FROM public.clinics c WHERE c.user_id = auth.uid())
        OR public.is_active_main_admin()
    );

-- 7. Audit & Admin-only tables (strictly service_role / Express backend API only)
--    Zero anon or authenticated policies + zero table grants (Part D) = defense-in-depth denial.
ALTER TABLE public.patient_assignment_history ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Patient Assignment History" ON public.patient_assignment_history;

ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Audit Logs" ON public.audit_logs;

ALTER TABLE public.permission_change_history ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Permission Change History" ON public.permission_change_history;

ALTER TABLE public.sub_admin_districts ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Sub Admin Districts" ON public.sub_admin_districts;

ALTER TABLE public.sub_admin_permissions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "Allow All Sub Admin Permissions" ON public.sub_admin_permissions;

-- =============================================================================
-- PART B: ENABLE RLS ON TABLES PREVIOUSLY WITHOUT RLS
-- =============================================================================

-- 8. public.clinic_doctors (clinic-doctor association table from Migration 06, guarded if not yet created)
--    Active associations are readable by authenticated users for directory/booking
--    lookup; inactive associations visible only to owning clinic, doctor, or Main Admin.
--    ALL writes (INSERT/UPDATE/DELETE) strictly via Express `service_role`.
DO $$
BEGIN
    IF to_regclass('public.clinic_doctors') IS NOT NULL THEN
        ALTER TABLE public.clinic_doctors ENABLE ROW LEVEL SECURITY;
        DROP POLICY IF EXISTS "clinic_doctors_authenticated_read" ON public.clinic_doctors;
        EXECUTE $policy$
            CREATE POLICY "clinic_doctors_authenticated_read" ON public.clinic_doctors
                FOR SELECT TO authenticated
                USING (
                    UPPER(COALESCE(status, 'ACTIVE')) = 'ACTIVE'
                    OR clinic_id IN (SELECT c.id FROM public.clinics c WHERE c.user_id = auth.uid())
                    OR doctor_id IN (SELECT d.id FROM public.dentists d WHERE d.user_id = auth.uid())
                    OR public.is_active_main_admin()
                )
        $policy$;
    END IF;
END $$;

-- 9. public.doctor_favourite_doctors (from 20261201_doctor_favourite_doctors.sql, guarded if not yet created)
--    Actual owner column: `owner_doctor_user_id UUID NOT NULL REFERENCES public.users(id)`.
--    Read-only for owning doctor (who must exist in `public.dentists`) or Main Admin;
--    all mutations go through authenticated Express `/api/v1/doctor/favourite-doctors` (`service_role`).
DO $$
BEGIN
    IF to_regclass('public.doctor_favourite_doctors') IS NOT NULL THEN
        ALTER TABLE public.doctor_favourite_doctors ENABLE ROW LEVEL SECURITY;
        DROP POLICY IF EXISTS "doctor_favourite_doctors_owner" ON public.doctor_favourite_doctors;
        DROP POLICY IF EXISTS "doctor_favourite_doctors_owner_select" ON public.doctor_favourite_doctors;
        EXECUTE $policy$
            CREATE POLICY "doctor_favourite_doctors_owner_select" ON public.doctor_favourite_doctors
                FOR SELECT TO authenticated
                USING (
                    (
                        owner_doctor_user_id = auth.uid()
                        AND EXISTS (SELECT 1 FROM public.dentists d WHERE d.user_id = auth.uid())
                    )
                    OR public.is_active_main_admin()
                )
        $policy$;
    END IF;
END $$;

-- 10. public.verification_audit_logs (immutable certificate verification audit trail, guarded if not yet created)
--     Strictly backend `service_role` only; zero direct anon/authenticated policies or grants.
DO $$
BEGIN
    IF to_regclass('public.verification_audit_logs') IS NOT NULL THEN
        ALTER TABLE public.verification_audit_logs ENABLE ROW LEVEL SECURITY;
    END IF;
END $$;

-- =============================================================================
-- PART C: GRANULAR PATIENT TRACKING SCHEMA ENHANCEMENTS
-- =============================================================================

-- 11. Normalized clinical columns on public.medical_records (idempotent)
ALTER TABLE public.medical_records
    ADD COLUMN IF NOT EXISTS symptoms TEXT,
    ADD COLUMN IF NOT EXISTS treatment TEXT,
    ADD COLUMN IF NOT EXISTS attachments JSONB DEFAULT '[]',
    ADD COLUMN IF NOT EXISTS follow_up_date TIMESTAMP WITH TIME ZONE;

-- 12. Granular appointment status transition audit table
--     FKs verified against:
--       - public.appointments(id) UUID PK (ON DELETE CASCADE)
--       - public.users(id) UUID PK (ON DELETE SET NULL)
--     Immutable via RLS + table grants: INSERT/UPDATE/DELETE strictly via Express `service_role`;
--     SELECT allowed for active Main Admin only (Sub-Admin access scoped in Express).
CREATE TABLE IF NOT EXISTS public.appointment_status_history (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    appointment_id UUID NOT NULL REFERENCES public.appointments(id) ON DELETE CASCADE,
    previous_status VARCHAR(50),
    new_status VARCHAR(50) NOT NULL,
    changed_by_user_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
    changed_by_role VARCHAR(50),
    reason TEXT,
    created_at TIMESTAMP WITH TIME ZONE DEFAULT CURRENT_TIMESTAMP
);

CREATE INDEX IF NOT EXISTS idx_appt_status_history_appt_id
    ON public.appointment_status_history(appointment_id);
CREATE INDEX IF NOT EXISTS idx_appt_status_history_created_at
    ON public.appointment_status_history(created_at DESC);

ALTER TABLE public.appointment_status_history ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS "appt_status_history_admin_select" ON public.appointment_status_history;
CREATE POLICY "appt_status_history_admin_select" ON public.appointment_status_history
    FOR SELECT TO authenticated
    USING (public.is_active_main_admin());

-- =============================================================================
-- PART D: COLUMN-LEVEL & TABLE-LEVEL PRIVILEGE HARDENING (LEAST PRIVILEGE)
-- =============================================================================

-- 13. public.users — STRICT COLUMN-LEVEL ALLOWLIST FOR `authenticated`
--     PostgreSQL RLS filters ROWS, NOT COLUMNS. Under Supabase defaults,
--     `authenticated` holds table-level `ALL` (including `SELECT`), allowing
--     `select=*` or explicit column selection to read `password` (bcrypt hash),
--     `refresh_tokens`, `device_token`, and `permissions` — for both self AND
--     Main Admin (who queries PostgREST under role `authenticated`).
--
--     Fix:
--       1) Revoke ALL table privileges on `public.users` from PUBLIC, anon, authenticated.
--       2) Grant column-level `SELECT` ONLY on safe profile columns that exist
--          in `public.users` (explicit allowlist — automatically excludes
--          `password`, `password_hash`, `refresh_tokens`, `device_token`,
--          `biometric_token`, `permissions`, and any future secret columns).
--       3) Preserve full `ALL` privileges for `service_role` (Express backend).
--
--     PostgREST behavior after this change:
--       - `GET /rest/v1/users?select=id,name,email,phone,...` -> 200 OK (RLS-filtered)
--       - `GET /rest/v1/users?select=password`                -> 42501 permission denied
--       - `GET /rest/v1/users?select=refresh_tokens`          -> 42501 permission denied
--       - `GET /rest/v1/users?select=*`                       -> 42501 permission denied (fail-closed)
REVOKE ALL ON TABLE public.users FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.users TO service_role;

DO $$
DECLARE
    v_safe_columns TEXT[] := ARRAY[
        'id',
        'name',
        'email',
        'phone',
        'role',
        'status',
        'state',
        'city',
        'district',
        'district_id',
        'district_identification_status',
        'pincode',
        'latitude',
        'longitude',
        'age',
        'gender',
        'blood_group',
        'emergency_contact',
        'address',
        'languages',
        'preferred_language',
        'referral_code',
        'wallet_balance',
        'loyalty_points',
        'created_at',
        'updated_at'
    ];
    v_grant_cols TEXT;
BEGIN
    SELECT STRING_AGG(FORMAT('%I', c.column_name), ', ' ORDER BY c.ordinal_position)
    INTO v_grant_cols
    FROM information_schema.columns c
    WHERE c.table_schema = 'public'
      AND c.table_name = 'users'
      AND c.column_name = ANY(v_safe_columns)
      AND c.column_name NOT IN ('password', 'password_hash', 'refresh_tokens', 'device_token', 'biometric_token', 'permissions');

    IF v_grant_cols IS NOT NULL AND LENGTH(v_grant_cols) > 0 THEN
        EXECUTE FORMAT('GRANT SELECT (%s) ON TABLE public.users TO authenticated', v_grant_cols);
    END IF;
END $$;

-- 14. Defense-in-depth read-only grants on the RLS-scoped read tables
--     - `anon`: ZERO privileges (revokes default SELECT/INSERT/UPDATE/DELETE)
--     - `authenticated`: SELECT only (subject to RLS policies above; NO write grants)
--     - `service_role`: ALL privileges preserved for Express backend
REVOKE ALL ON TABLE
    public.appointments,
    public.medical_records,
    public.patient_problem_requests,
    public.dentist_suggestions,
    public.referrals,
    public.notifications,
    public.appointment_status_history
FROM PUBLIC, anon, authenticated;

GRANT SELECT ON TABLE
    public.appointments,
    public.medical_records,
    public.patient_problem_requests,
    public.dentist_suggestions,
    public.referrals,
    public.notifications,
    public.appointment_status_history
TO authenticated;

GRANT ALL ON TABLE
    public.appointments,
    public.medical_records,
    public.patient_problem_requests,
    public.dentist_suggestions,
    public.referrals,
    public.notifications,
    public.appointment_status_history
TO service_role;

-- Optional RLS-scoped read tables (guarded for environments without Migrations 06 / doctor_favourite_doctors)
DO $$
BEGIN
    IF to_regclass('public.clinic_doctors') IS NOT NULL THEN
        REVOKE ALL ON TABLE public.clinic_doctors FROM PUBLIC, anon, authenticated;
        GRANT SELECT ON TABLE public.clinic_doctors TO authenticated;
        GRANT ALL ON TABLE public.clinic_doctors TO service_role;
    END IF;
    IF to_regclass('public.doctor_favourite_doctors') IS NOT NULL THEN
        REVOKE ALL ON TABLE public.doctor_favourite_doctors FROM PUBLIC, anon, authenticated;
        GRANT SELECT ON TABLE public.doctor_favourite_doctors TO authenticated;
        GRANT ALL ON TABLE public.doctor_favourite_doctors TO service_role;
    END IF;
END $$;

-- 15. Defense-in-depth ZERO client privileges on strictly service_role-only tables
--     - `PUBLIC`, `anon`, `authenticated`: ZERO privileges (cannot even query schema rows)
--     - `service_role`: ALL privileges preserved for Express backend
REVOKE ALL ON TABLE
    public.patient_assignment_history,
    public.audit_logs,
    public.permission_change_history,
    public.sub_admin_districts,
    public.sub_admin_permissions
FROM PUBLIC, anon, authenticated;

GRANT ALL ON TABLE
    public.patient_assignment_history,
    public.audit_logs,
    public.permission_change_history,
    public.sub_admin_districts,
    public.sub_admin_permissions
TO service_role;

-- Optional strictly service_role-only audit table (guarded if not yet created)
DO $$
BEGIN
    IF to_regclass('public.verification_audit_logs') IS NOT NULL THEN
        REVOKE ALL ON TABLE public.verification_audit_logs FROM PUBLIC, anon, authenticated;
        GRANT ALL ON TABLE public.verification_audit_logs TO service_role;
    END IF;
END $$;

COMMIT;

-- =============================================================================
-- POST-MIGRATION VERIFICATION QUERIES (Read-Only Checks)
-- =============================================================================
-- 1. Confirm RLS is enabled on all 16 targeted tables:
SELECT c.relname AS table_name, c.relrowsecurity AS rls_enabled
FROM pg_class c
INNER JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public'
  AND c.relname IN (
      'users', 'appointments', 'medical_records', 'patient_problem_requests',
      'dentist_suggestions', 'referrals', 'notifications',
      'patient_assignment_history', 'audit_logs', 'permission_change_history',
      'sub_admin_districts', 'sub_admin_permissions',
      'clinic_doctors', 'doctor_favourite_doctors', 'verification_audit_logs',
      'appointment_status_history'
  )
ORDER BY c.relname;

-- 2. Confirm ZERO permissive `Allow All ...` policies remain on targeted tables:
SELECT schemaname, tablename, policyname, roles, cmd, qual, with_check
FROM pg_policies
WHERE schemaname = 'public'
  AND tablename IN (
      'users', 'appointments', 'medical_records', 'patient_problem_requests',
      'dentist_suggestions', 'referrals', 'notifications',
      'patient_assignment_history', 'audit_logs', 'permission_change_history',
      'sub_admin_districts', 'sub_admin_permissions',
      'clinic_doctors', 'doctor_favourite_doctors', 'verification_audit_logs',
      'appointment_status_history'
  )
ORDER BY tablename, policyname;

-- 3. Confirm sensitive `public.users` columns have ZERO grants for `anon` or `authenticated`:
SELECT grantee, table_name, column_name, privilege_type
FROM information_schema.column_privileges
WHERE table_schema = 'public'
  AND table_name = 'users'
  AND grantee IN ('anon', 'authenticated', 'PUBLIC')
ORDER BY grantee, column_name;

-- 4. Confirm table-level grants across all 16 targeted tables (expect: 0 for anon,
--    SELECT-only for authenticated on the 9 read tables, 0 for authenticated on
--    users table-level & the 6 audit/RBAC tables, full grants for service_role):
SELECT grantee, table_name, STRING_AGG(privilege_type, ', ' ORDER BY privilege_type) AS privileges
FROM information_schema.role_table_grants
WHERE table_schema = 'public'
  AND grantee IN ('anon', 'authenticated', 'service_role')
  AND table_name IN (
      'users', 'appointments', 'medical_records', 'patient_problem_requests',
      'dentist_suggestions', 'referrals', 'notifications',
      'patient_assignment_history', 'audit_logs', 'permission_change_history',
      'sub_admin_districts', 'sub_admin_permissions',
      'clinic_doctors', 'doctor_favourite_doctors', 'verification_audit_logs',
      'appointment_status_history'
  )
GROUP BY grantee, table_name
ORDER BY table_name, grantee;



