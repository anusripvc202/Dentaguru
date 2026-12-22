-- ============================================================================
-- GS HEALTH — Migration 20: Dedicated Private PHI Storage Bucket (`medical-records-phi`)
-- Fixes CRIT-3: Isolates patient X-rays & medical documents from public `dentaguru-storage`.
-- NOTE: Keeps `dentaguru-storage` public ONLY for visual assets (`avatars/`, `clinic-covers/`, `assets/`).
-- Existing legacy PHI objects in `dentaguru-storage` remain readable via Edge dual-bucket fallback
-- until the approved copy-verify-delete backfill completes.
-- ============================================================================

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES (
    'medical-records-phi',
    'medical-records-phi',
    false,
    20971520,
    ARRAY['image/jpeg', 'image/png', 'image/webp', 'application/pdf', 'application/dicom']
)
ON CONFLICT (id) DO UPDATE
SET
    public = false,
    file_size_limit = EXCLUDED.file_size_limit,
    allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Ensure zero direct anon/authenticated client bypass on `medical-records-phi`;
-- all reads/writes MUST be authorized through Edge Functions (`upload` & `records`) using `service_role`.
DROP POLICY IF EXISTS "medical_records_phi_service_role_all" ON storage.objects;
CREATE POLICY "medical_records_phi_service_role_all"
    ON storage.objects
    FOR ALL
    TO service_role
    USING (bucket_id = 'medical-records-phi')
    WITH CHECK (bucket_id = 'medical-records-phi');

-- ROLLBACK (if needed before any objects are written):
--   DROP POLICY IF EXISTS "medical_records_phi_service_role_all" ON storage.objects;
--   DELETE FROM storage.buckets WHERE id = 'medical-records-phi';
