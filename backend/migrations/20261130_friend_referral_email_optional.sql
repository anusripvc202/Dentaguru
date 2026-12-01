-- LOCAL-ONLY OPTIONAL MIGRATION (DO NOT EXECUTE AUTOMATICALLY)
-- Staging Supabase Project: ojinzcdldwugpnxrnjcq
-- Purpose: Optional dedicated column for referred friend's email and source metadata on public.referrals.
-- Note: The application already works end-to-end on the existing public.referrals schema
-- (reusing referral_code and clinical_complaint metadata cleanly) without executing this SQL.

ALTER TABLE public.referrals
    ADD COLUMN IF NOT EXISTS referred_patient_email TEXT,
    ADD COLUMN IF NOT EXISTS referral_source TEXT DEFAULT 'standard';

CREATE INDEX IF NOT EXISTS idx_referrals_referral_code
    ON public.referrals (referral_code);
