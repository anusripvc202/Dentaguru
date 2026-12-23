-- GS HEALTH: Admin-managed Sponsored Ads Banner Table
-- Enables full Admin CRUD control over banner title, subtitle, description, photo,
-- target link (external https URL or internal app route), audience, ordering, and active state.
--
-- SAFETY: Additive migration only. Does not alter or drop any existing tables or records.

CREATE TABLE IF NOT EXISTS public.sponsored_ads (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    title TEXT NOT NULL CHECK (char_length(btrim(title)) > 0),
    subtitle TEXT NOT NULL DEFAULT '',
    description TEXT NOT NULL DEFAULT '',
    badge_label TEXT NOT NULL DEFAULT 'SPONSORED',
    cta_label TEXT NOT NULL DEFAULT 'Open',
    image_url TEXT NOT NULL DEFAULT '',
    target_url TEXT NOT NULL DEFAULT '',
    target_audience TEXT NOT NULL DEFAULT 'patient'
        CHECK (target_audience IN ('patient', 'doctor', 'clinic', 'all')),
    display_order INTEGER NOT NULL DEFAULT 0,
    is_active BOOLEAN NOT NULL DEFAULT TRUE,
    created_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_sponsored_ads_audience_active_order
    ON public.sponsored_ads (is_active, target_audience, display_order ASC, created_at DESC);

ALTER TABLE public.sponsored_ads ENABLE ROW LEVEL SECURITY;

-- Public & signed-in users can read active sponsored ads only.
-- All creates/updates/deletes are enforced strictly inside Edge Functions via service_role.
DROP POLICY IF EXISTS "Public read active sponsored ads" ON public.sponsored_ads;
CREATE POLICY "Public read active sponsored ads"
    ON public.sponsored_ads
    FOR SELECT
    USING (is_active = TRUE);

GRANT SELECT ON public.sponsored_ads TO anon, authenticated;
GRANT ALL ON public.sponsored_ads TO service_role;
