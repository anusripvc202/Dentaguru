-- ============================================================================
-- ROLLBACK FOR: 20261201_doctor_clinic_certificate_verification.sql
-- (DO NOT EXECUTE WITHOUT EXPLICIT APPROVAL)
-- ============================================================================

DROP INDEX IF EXISTS public.idx_clinics_verification_status;
DROP INDEX IF EXISTS public.idx_dentists_verification_status;
DROP INDEX IF EXISTS public.idx_verification_audit_entity;
DROP TABLE IF EXISTS public.verification_audit_logs;

ALTER TABLE public.clinics
    DROP COLUMN IF EXISTS certificate_rejection_reason,
    DROP COLUMN IF EXISTS certificate_reviewed_by,
    DROP COLUMN IF EXISTS certificate_reviewed_at,
    DROP COLUMN IF EXISTS certificate_submitted_at,
    DROP COLUMN IF EXISTS certificate_type,
    DROP COLUMN IF EXISTS certificate_mime_type,
    DROP COLUMN IF EXISTS certificate_file_name,
    DROP COLUMN IF EXISTS certificate_storage_bucket,
    DROP COLUMN IF EXISTS certificate_storage_path;

ALTER TABLE public.dentists
    DROP COLUMN IF EXISTS certificate_rejection_reason,
    DROP COLUMN IF EXISTS certificate_reviewed_by,
    DROP COLUMN IF EXISTS certificate_reviewed_at,
    DROP COLUMN IF EXISTS certificate_submitted_at,
    DROP COLUMN IF EXISTS certificate_type,
    DROP COLUMN IF EXISTS certificate_mime_type,
    DROP COLUMN IF EXISTS certificate_file_name,
    DROP COLUMN IF EXISTS certificate_storage_bucket,
    DROP COLUMN IF EXISTS certificate_storage_path;
