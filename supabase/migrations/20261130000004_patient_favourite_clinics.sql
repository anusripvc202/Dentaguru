-- ============================================================================
-- GS HEALTH — Patient Favourite Clinics Junction Table (LOCAL-ONLY PROPOSAL)
-- DO NOT EXECUTE AUTOMATICALLY — Review and run manually on staging Supabase
-- (ojinzcdldwugpnxrnjcq) when ready.
-- ============================================================================

CREATE TABLE IF NOT EXISTS public.patient_clinics (
    id UUID DEFAULT gen_random_uuid() PRIMARY KEY,
    patient_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    clinic_id TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_patient_clinics_patient_clinic UNIQUE (patient_id, clinic_id)
);

CREATE INDEX IF NOT EXISTS idx_patient_clinics_patient_id
    ON public.patient_clinics (patient_id);

CREATE INDEX IF NOT EXISTS idx_patient_clinics_clinic_id
    ON public.patient_clinics (clinic_id);

ALTER TABLE public.patient_clinics ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Patients can view own favourite clinics" ON public.patient_clinics;
CREATE POLICY "Patients can view own favourite clinics"
    ON public.patient_clinics
    FOR SELECT
    USING (auth.uid() = patient_id);

DROP POLICY IF EXISTS "Patients can add own favourite clinics" ON public.patient_clinics;
CREATE POLICY "Patients can add own favourite clinics"
    ON public.patient_clinics
    FOR INSERT
    WITH CHECK (auth.uid() = patient_id);

DROP POLICY IF EXISTS "Patients can remove own favourite clinics" ON public.patient_clinics;
CREATE POLICY "Patients can remove own favourite clinics"
    ON public.patient_clinics
    FOR DELETE
    USING (auth.uid() = patient_id);
