-- ============================================================================
-- GS HEALTH — Migration 21: PostgREST RLS Hardening for `dentists`, `clinics`, `patient_clinics`
-- Fixes HIGH-5:
--   1. Revokes `anon` SELECT and sensitive-column SELECT (`personal_phone`, `consultation_fee`,
--      `license_number`, `certificate_storage_path`, etc.) on `public.dentists` and `public.clinics`.
--   2. Restricts authenticated PostgREST reads on `dentists` & `clinics` to APPROVED/VERIFIED rows,
--      the record owner (`user_id = auth.uid()`), or active Main Admin.
--   3. Aligns `public.patient_clinics` with `public.patient_doctors` (SELECT-only for `authenticated`;
--      all mutations routed through Edge Functions via `service_role`).
--   4. Preserves `anon` SELECT on `public.districts` and `public.medical_specialties`
--      (required by Flutter `SupabaseService.verifyConnectivity()`).
-- ============================================================================

-- 1. Lock down `public.dentists` column & row visibility
REVOKE SELECT ON TABLE public.dentists FROM PUBLIC, anon, authenticated;

DO $$
DECLARE
    v_safe_dentist_cols TEXT;
BEGIN
    SELECT string_agg(quote_ident(column_name), ', ')
    INTO v_safe_dentist_cols
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'dentists'
      AND column_name = ANY (ARRAY[
          'id', 'user_id', 'clinic_id', 'speciality', 'specialty', 'specialty_id',
          'department', 'qualifications', 'qualification', 'experience_years',
          'bio', 'languages', 'availability_status', 'is_available_today',
          'consultation_modes', 'online_consultation_enabled', 'in_person_consultation_enabled',
          'clinic_phone', 'clinic_name', 'clinic_address',
          'city', 'district', 'district_id', 'state', 'pincode', 'latitude', 'longitude',
          'verification_status', 'verified', 'status', 'rating', 'total_reviews',
          'profile_image_url', 'created_at', 'updated_at'
      ]);

    IF v_safe_dentist_cols IS NOT NULL AND length(v_safe_dentist_cols) > 0 THEN
        EXECUTE format('GRANT SELECT (%s) ON TABLE public.dentists TO authenticated;', v_safe_dentist_cols);
    END IF;
END $$;

GRANT ALL ON TABLE public.dentists TO service_role;

DROP POLICY IF EXISTS "dentists_public_read" ON public.dentists;
DROP POLICY IF EXISTS "dentists_authenticated_approved_read" ON public.dentists;
CREATE POLICY "dentists_authenticated_approved_read"
    ON public.dentists
    FOR SELECT
    TO authenticated
    USING (
        UPPER(COALESCE(verification_status, '')) IN ('APPROVED', 'VERIFIED')
        OR user_id = auth.uid()
        OR public.is_active_main_admin()
    );

-- 2. Lock down `public.clinics` column & row visibility
REVOKE SELECT ON TABLE public.clinics FROM PUBLIC, anon, authenticated;

DO $$
DECLARE
    v_safe_clinic_cols TEXT;
BEGIN
    SELECT string_agg(quote_ident(column_name), ', ')
    INTO v_safe_clinic_cols
    FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name = 'clinics'
      AND column_name = ANY (ARRAY[
          'id', 'user_id', 'clinic_name', 'location', 'clinic_address',
          'city', 'district', 'district_id', 'state', 'pincode', 'country',
          'place_id', 'latitude', 'longitude', 'phone',
          'services', 'department_ids', 'verification_status', 'verified',
          'cover_image_url', 'is_featured', 'featured_plan', 'status',
          'created_at', 'updated_at'
      ]);

    IF v_safe_clinic_cols IS NOT NULL AND length(v_safe_clinic_cols) > 0 THEN
        EXECUTE format('GRANT SELECT (%s) ON TABLE public.clinics TO authenticated;', v_safe_clinic_cols);
    END IF;
END $$;

GRANT ALL ON TABLE public.clinics TO service_role;

DROP POLICY IF EXISTS "clinics_public_read" ON public.clinics;
DROP POLICY IF EXISTS "clinics_authenticated_approved_read" ON public.clinics;
CREATE POLICY "clinics_authenticated_approved_read"
    ON public.clinics
    FOR SELECT
    TO authenticated
    USING (
        UPPER(COALESCE(verification_status, '')) IN ('APPROVED', 'VERIFIED')
        OR user_id = auth.uid()
        OR public.is_active_main_admin()
    );

-- 3. Lock down `public.patient_clinics` to SELECT-only for `authenticated` (parity with `patient_doctors`)
REVOKE ALL ON TABLE public.patient_clinics FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.patient_clinics TO authenticated;
GRANT ALL ON TABLE public.patient_clinics TO service_role;

DROP POLICY IF EXISTS "patient_clinics_select_own" ON public.patient_clinics;
DROP POLICY IF EXISTS "patient_clinics_insert_own" ON public.patient_clinics;
DROP POLICY IF EXISTS "patient_clinics_delete_own" ON public.patient_clinics;
DROP POLICY IF EXISTS "Patients can view own favourite clinics" ON public.patient_clinics;
DROP POLICY IF EXISTS "Patients can add own favourite clinics" ON public.patient_clinics;
DROP POLICY IF EXISTS "Patients can remove own favourite clinics" ON public.patient_clinics;

CREATE POLICY "patient_clinics_select_own"
    ON public.patient_clinics
    FOR SELECT
    TO authenticated
    USING (
        auth.uid() = patient_id
        OR public.is_active_main_admin()
    );

-- ROLLBACK (restores Migration 19 & Migration 04 permissive policies if needed):
--   GRANT SELECT ON TABLE public.clinics, public.dentists TO anon, authenticated;
--   DROP POLICY IF EXISTS "dentists_authenticated_approved_read" ON public.dentists;
--   CREATE POLICY "dentists_public_read" ON public.dentists FOR SELECT TO anon, authenticated USING (true);
--   DROP POLICY IF EXISTS "clinics_authenticated_approved_read" ON public.clinics;
--   CREATE POLICY "clinics_public_read" ON public.clinics FOR SELECT TO anon, authenticated USING (true);
--   GRANT SELECT, INSERT, DELETE ON TABLE public.patient_clinics TO authenticated;
--   CREATE POLICY "patient_clinics_insert_own" ON public.patient_clinics FOR INSERT TO authenticated WITH CHECK (auth.uid() = patient_id);
--   CREATE POLICY "patient_clinics_delete_own" ON public.patient_clinics FOR DELETE TO authenticated USING (auth.uid() = patient_id);
