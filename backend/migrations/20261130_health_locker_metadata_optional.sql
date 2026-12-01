-- LOCAL-ONLY OPTIONAL MIGRATION (DO NOT EXECUTE AUTOMATICALLY)
-- Staging Supabase Project: ojinzcdldwugpnxrnjcq
-- Purpose: Optional dedicated columns for Health Locker camera/document capture metadata on public.medical_records.
-- Note: The application already persists record_date, hospital_or_lab_name, capture_source, and page_count
-- cleanly inside public.medical_records.notes JSON without needing to execute this SQL.

ALTER TABLE public.medical_records
    ADD COLUMN IF NOT EXISTS record_date DATE,
    ADD COLUMN IF NOT EXISTS hospital_or_lab_name TEXT,
    ADD COLUMN IF NOT EXISTS capture_source TEXT DEFAULT 'file_upload',
    ADD COLUMN IF NOT EXISTS page_count INTEGER DEFAULT 1;
