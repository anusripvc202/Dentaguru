-- ============================================================================
-- PROPOSED MIGRATION (DO NOT EXECUTE WITHOUT EXPLICIT APPROVAL)
-- Doctor & Clinic Certificate Verification System with Admin Approval
-- ============================================================================
-- Notes:
-- 1. Does NOT automatically approve existing doctor or clinic accounts.
-- 2. Does NOT delete or deactivate existing accounts, appointments, referrals,
--    or historical records.
-- 3. Verification certificates are stored in a PRIVATE bucket
--    ('verification-certificates', public = false) — never publicly accessible.
-- ============================================================================

-- 1. Add verification & certificate columns to dentists table
ALTER TABLE public.dentists
    ADD COLUMN IF NOT EXISTS verification_status TEXT NOT NULL DEFAULT 'PENDING_VERIFICATION',
    ADD COLUMN IF NOT EXISTS certificate_storage_path TEXT,
    ADD COLUMN IF NOT EXISTS certificate_storage_bucket TEXT DEFAULT 'verification-certificates',
    ADD COLUMN IF NOT EXISTS certificate_file_name TEXT,
    ADD COLUMN IF NOT EXISTS certificate_mime_type TEXT,
    ADD COLUMN IF NOT EXISTS certificate_type TEXT,
    ADD COLUMN IF NOT EXISTS certificate_submitted_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS certificate_reviewed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS certificate_reviewed_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS certificate_rejection_reason TEXT;

-- 2. Add verification & certificate columns to clinics table
ALTER TABLE public.clinics
    ADD COLUMN IF NOT EXISTS verification_status TEXT NOT NULL DEFAULT 'PENDING_VERIFICATION',
    ADD COLUMN IF NOT EXISTS certificate_storage_path TEXT,
    ADD COLUMN IF NOT EXISTS certificate_storage_bucket TEXT DEFAULT 'verification-certificates',
    ADD COLUMN IF NOT EXISTS certificate_file_name TEXT,
    ADD COLUMN IF NOT EXISTS certificate_mime_type TEXT,
    ADD COLUMN IF NOT EXISTS certificate_type TEXT,
    ADD COLUMN IF NOT EXISTS certificate_submitted_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS certificate_reviewed_at TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS certificate_reviewed_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS certificate_rejection_reason TEXT;

-- Ensure clinics.verified defaults to FALSE for brand-new registrations
ALTER TABLE public.clinics
    ALTER COLUMN verified SET DEFAULT FALSE;

-- 3. Flag existing accounts without a verified certificate as PENDING_VERIFICATION
--    (Does NOT auto-approve, delete, or deactivate any existing accounts)
UPDATE public.dentists
SET verification_status = 'PENDING_VERIFICATION'
WHERE (certificate_storage_path IS NULL OR certificate_reviewed_by IS NULL)
  AND UPPER(COALESCE(verification_status, '')) NOT IN ('APPROVED', 'REJECTED', 'RESUBMITTED');

UPDATE public.clinics
SET verification_status = 'PENDING_VERIFICATION',
    verified = FALSE
WHERE (certificate_storage_path IS NULL OR certificate_reviewed_by IS NULL)
  AND UPPER(COALESCE(verification_status, '')) NOT IN ('APPROVED', 'REJECTED', 'RESUBMITTED');

-- 4. Immutable Verification Audit History Table
CREATE TABLE IF NOT EXISTS public.verification_audit_logs (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    entity_type TEXT NOT NULL CHECK (entity_type IN ('doctor', 'clinic')),
    entity_id UUID NOT NULL,
    action TEXT NOT NULL CHECK (action IN ('SUBMITTED', 'RESUBMITTED', 'APPROVED', 'REJECTED', 'PENDING_REVIEW')),
    previous_status TEXT,
    new_status TEXT NOT NULL,
    reviewer_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
    reviewer_name TEXT,
    rejection_reason TEXT,
    certificate_storage_path TEXT,
    certificate_file_name TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_verification_audit_entity
    ON public.verification_audit_logs (entity_type, entity_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_dentists_verification_status
    ON public.dentists (verification_status);

CREATE INDEX IF NOT EXISTS idx_clinics_verification_status
    ON public.clinics (verification_status);

-- 5. Create PRIVATE Supabase Storage bucket for certificates (public = false)
INSERT INTO storage.buckets (id, name, public)
VALUES ('verification-certificates', 'verification-certificates', FALSE)
ON CONFLICT (id) DO UPDATE SET public = FALSE;
