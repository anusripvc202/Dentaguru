-- =============================================================================
-- GS HEALTH / DENTAGURU — MIGRATION 19: EDGE FUNCTIONS STORAGE, MISSING TABLES,
-- REALTIME PUBLICATIONS & REMAINING LEGACY RLS HARDENING
-- Target Project Ref: wskeaqayzyyuvuupeiis (Safe, Idempotent, Non-Destructive)
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. DECLARATIVE STORAGE BUCKETS (replaces runtime bucket creation in supabase.js)
-- -----------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit)
VALUES ('dentaguru-storage', 'dentaguru-storage', true, 20971520)
ON CONFLICT (id) DO UPDATE
SET public = EXCLUDED.public,
    file_size_limit = COALESCE(storage.buckets.file_size_limit, EXCLUDED.file_size_limit);

INSERT INTO storage.buckets (id, name, public, file_size_limit)
VALUES ('verification-certificates', 'verification-certificates', false, 10485760)
ON CONFLICT (id) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. FORMALIZE TABLES USED BY Schemas.js & STATELESS EDGE FUNCTIONS
--    (Eliminates reliance on ephemeral in-memory Maps across Deno isolates)
-- -----------------------------------------------------------------------------

-- 2a. Doctor Favourite Clinics
CREATE TABLE IF NOT EXISTS public.doctor_favourite_clinics (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_doctor_user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    favourite_clinic_id TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_doctor_fav_clinics_owner_target UNIQUE (owner_doctor_user_id, favourite_clinic_id)
);
CREATE INDEX IF NOT EXISTS idx_doctor_fav_clinics_owner ON public.doctor_favourite_clinics(owner_doctor_user_id);

-- 2b. Clinic Favourite Doctors
CREATE TABLE IF NOT EXISTS public.clinic_favourite_doctors (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_clinic_user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    favourite_doctor_id TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_clinic_fav_doctors_owner_target UNIQUE (owner_clinic_user_id, favourite_doctor_id)
);
CREATE INDEX IF NOT EXISTS idx_clinic_fav_doctors_owner ON public.clinic_favourite_doctors(owner_clinic_user_id);

-- 2c. Clinic Favourite Clinics
CREATE TABLE IF NOT EXISTS public.clinic_favourite_clinics (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_clinic_user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    favourite_clinic_id TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_clinic_fav_clinics_owner_target UNIQUE (owner_clinic_user_id, favourite_clinic_id)
);
CREATE INDEX IF NOT EXISTS idx_clinic_fav_clinics_owner ON public.clinic_favourite_clinics(owner_clinic_user_id);

-- 2d. Per-user read receipts for broadcast notifications (ALL / ALL_ADMINS / ALL_CLINICS / ALL_COORDINATORS)
CREATE TABLE IF NOT EXISTS public.notification_reads (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    notification_id UUID NOT NULL REFERENCES public.notifications(id) ON DELETE CASCADE,
    user_id TEXT NOT NULL,
    read_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT uq_notification_reads_notif_user UNIQUE (notification_id, user_id)
);
CREATE INDEX IF NOT EXISTS idx_notification_reads_user ON public.notification_reads(user_id);

-- 2e. Stateless WhatsApp delivery audit & webhook messageId lookup table
CREATE TABLE IF NOT EXISTS public.whatsapp_delivery_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    referral_id TEXT,
    message_id TEXT,
    recipient_type TEXT NOT NULL DEFAULT 'patient',
    recipient_phone TEXT,
    provider TEXT,
    status TEXT NOT NULL DEFAULT 'Pending',
    attempt_count INTEGER NOT NULL DEFAULT 1,
    payload JSONB NOT NULL DEFAULT '{}'::jsonb,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX IF NOT EXISTS idx_wa_delivery_logs_message_id ON public.whatsapp_delivery_logs(message_id);
CREATE INDEX IF NOT EXISTS idx_wa_delivery_logs_referral_id ON public.whatsapp_delivery_logs(referral_id);

-- 2f. Persistent Global Booking / Scheduling Rules (replaces mutable in-memory singleton)
CREATE TABLE IF NOT EXISTS public.app_scheduling_rules (
    id TEXT PRIMARY KEY DEFAULT 'global',
    rules JSONB NOT NULL DEFAULT '{}'::jsonb,
    updated_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

-- Ensure additional columns used by Edge APIs exist idempotently
ALTER TABLE IF EXISTS public.clinics
    ADD COLUMN IF NOT EXISTS cover_image_url TEXT,
    ADD COLUMN IF NOT EXISTS is_featured BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS featured_plan TEXT,
    ADD COLUMN IF NOT EXISTS department_ids TEXT[] DEFAULT ARRAY[]::TEXT[],
    ADD COLUMN IF NOT EXISTS district VARCHAR(150) DEFAULT '',
    ADD COLUMN IF NOT EXISTS district_id UUID REFERENCES public.districts(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS country VARCHAR(100) DEFAULT 'India',
    ADD COLUMN IF NOT EXISTS place_id TEXT;

ALTER TABLE IF EXISTS public.dentists
    ADD COLUMN IF NOT EXISTS clinic_phone VARCHAR(30),
    ADD COLUMN IF NOT EXISTS personal_phone VARCHAR(30),
    ADD COLUMN IF NOT EXISTS status VARCHAR(50) DEFAULT 'ACTIVE',
    ADD COLUMN IF NOT EXISTS profile_image_url TEXT;

ALTER TABLE IF EXISTS public.notifications
    ADD COLUMN IF NOT EXISTS is_read BOOLEAN DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS appointment_id UUID,
    ADD COLUMN IF NOT EXISTS request_id UUID,
    ADD COLUMN IF NOT EXISTS district_id UUID,
    ADD COLUMN IF NOT EXISTS district VARCHAR(150);

-- -----------------------------------------------------------------------------
-- 3. RLS & LEAST-PRIVILEGE GRANTS FOR NEW TABLES
-- -----------------------------------------------------------------------------
ALTER TABLE public.doctor_favourite_clinics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clinic_favourite_doctors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.clinic_favourite_clinics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_reads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whatsapp_delivery_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_scheduling_rules ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE
    public.doctor_favourite_clinics,
    public.clinic_favourite_doctors,
    public.clinic_favourite_clinics,
    public.notification_reads,
    public.whatsapp_delivery_logs,
    public.app_scheduling_rules
FROM PUBLIC, anon, authenticated;

GRANT SELECT ON TABLE
    public.doctor_favourite_clinics,
    public.clinic_favourite_doctors,
    public.clinic_favourite_clinics,
    public.notification_reads,
    public.app_scheduling_rules
TO authenticated;

GRANT ALL ON TABLE
    public.doctor_favourite_clinics,
    public.clinic_favourite_doctors,
    public.clinic_favourite_clinics,
    public.notification_reads,
    public.whatsapp_delivery_logs,
    public.app_scheduling_rules
TO service_role;

DROP POLICY IF EXISTS doctor_fav_clinics_owner_select ON public.doctor_favourite_clinics;
CREATE POLICY doctor_fav_clinics_owner_select ON public.doctor_favourite_clinics
    FOR SELECT TO authenticated
    USING (auth.uid() = owner_doctor_user_id OR public.is_active_main_admin());

DROP POLICY IF EXISTS clinic_fav_doctors_owner_select ON public.clinic_favourite_doctors;
CREATE POLICY clinic_fav_doctors_owner_select ON public.clinic_favourite_doctors
    FOR SELECT TO authenticated
    USING (auth.uid() = owner_clinic_user_id OR public.is_active_main_admin());

DROP POLICY IF EXISTS clinic_fav_clinics_owner_select ON public.clinic_favourite_clinics;
CREATE POLICY clinic_fav_clinics_owner_select ON public.clinic_favourite_clinics
    FOR SELECT TO authenticated
    USING (auth.uid() = owner_clinic_user_id OR public.is_active_main_admin());

DROP POLICY IF EXISTS notification_reads_owner_select ON public.notification_reads;
CREATE POLICY notification_reads_owner_select ON public.notification_reads
    FOR SELECT TO authenticated
    USING (auth.uid()::text = user_id OR public.is_active_main_admin());

DROP POLICY IF EXISTS app_scheduling_rules_auth_select ON public.app_scheduling_rules;
CREATE POLICY app_scheduling_rules_auth_select ON public.app_scheduling_rules
    FOR SELECT TO authenticated
    USING (true);

-- -----------------------------------------------------------------------------
-- 4. HARDEN REMAINING 9 LEGACY "Allow All ..." TABLES
--    Replace permissive FOR ALL USING (true) with read-only public/authenticated
--    discovery policies; all writes go through authenticated Edge Functions (service_role).
-- -----------------------------------------------------------------------------
DO $$
DECLARE
    rec RECORD;
BEGIN
    FOR rec IN
        SELECT tablename, policyname
        FROM pg_policies
        WHERE schemaname = 'public'
          AND tablename IN (
              'clinics', 'dentists', 'patient_doctors', 'doctor_availability',
              'medical_specialties', 'doctor_specialties', 'doctor_qualifications',
              'clinic_departments', 'districts'
          )
          AND policyname LIKE 'Allow All%'
    LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', rec.policyname, rec.tablename);
    END LOOP;
END $$;

REVOKE ALL ON TABLE
    public.clinics,
    public.dentists,
    public.patient_doctors,
    public.doctor_availability,
    public.medical_specialties,
    public.doctor_specialties,
    public.doctor_qualifications,
    public.clinic_departments,
    public.districts
FROM PUBLIC, anon, authenticated;

GRANT SELECT ON TABLE
    public.clinics,
    public.dentists,
    public.doctor_availability,
    public.medical_specialties,
    public.doctor_specialties,
    public.doctor_qualifications,
    public.clinic_departments,
    public.districts
TO anon, authenticated;

GRANT SELECT ON TABLE public.patient_doctors TO authenticated;

GRANT ALL ON TABLE
    public.clinics,
    public.dentists,
    public.patient_doctors,
    public.doctor_availability,
    public.medical_specialties,
    public.doctor_specialties,
    public.doctor_qualifications,
    public.clinic_departments,
    public.districts
TO service_role;

DROP POLICY IF EXISTS clinics_public_read ON public.clinics;
CREATE POLICY clinics_public_read ON public.clinics
    FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS dentists_public_read ON public.dentists;
CREATE POLICY dentists_public_read ON public.dentists
    FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS doctor_availability_public_read ON public.doctor_availability;
CREATE POLICY doctor_availability_public_read ON public.doctor_availability
    FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS medical_specialties_public_read ON public.medical_specialties;
CREATE POLICY medical_specialties_public_read ON public.medical_specialties
    FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS doctor_specialties_public_read ON public.doctor_specialties;
CREATE POLICY doctor_specialties_public_read ON public.doctor_specialties
    FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS doctor_qualifications_public_read ON public.doctor_qualifications;
CREATE POLICY doctor_qualifications_public_read ON public.doctor_qualifications
    FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS clinic_departments_public_read ON public.clinic_departments;
CREATE POLICY clinic_departments_public_read ON public.clinic_departments
    FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS districts_public_read ON public.districts;
CREATE POLICY districts_public_read ON public.districts
    FOR SELECT TO anon, authenticated USING (true);

DROP POLICY IF EXISTS patient_doctors_owner_select ON public.patient_doctors;
CREATE POLICY patient_doctors_owner_select ON public.patient_doctors
    FOR SELECT TO authenticated
    USING (auth.uid() = patient_id OR public.is_active_main_admin());

-- -----------------------------------------------------------------------------
-- 5. SUPABASE REALTIME PUBLICATION REGISTRATION (Idempotent)
-- -----------------------------------------------------------------------------
DO $$
DECLARE
    t TEXT;
    realtime_tables TEXT[] := ARRAY[
        'appointments',
        'medical_records',
        'referrals',
        'patient_problem_requests',
        'notifications',
        'chat_messages',
        'dentists',
        'clinics',
        'users',
        'doctor_availability',
        'doctor_scheduling_settings',
        'released_slots',
        'appointment_slot_locks'
    ];
BEGIN
    IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
        FOREACH t IN ARRAY realtime_tables LOOP
            IF to_regclass('public.' || t) IS NOT NULL
               AND NOT EXISTS (
                   SELECT 1 FROM pg_publication_tables
                   WHERE pubname = 'supabase_realtime'
                     AND schemaname = 'public'
                     AND tablename = t
               ) THEN
                EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', t);
            END IF;
        END LOOP;
    END IF;
END $$;

COMMIT;
