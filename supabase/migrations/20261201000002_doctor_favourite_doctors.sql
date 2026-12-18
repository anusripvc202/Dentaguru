-- Idempotent migration: create per-doctor Favourite Doctors association table.
-- NOTE: Local migration script only — DO NOT execute on staging/production without explicit approval.

CREATE TABLE IF NOT EXISTS public.doctor_favourite_doctors (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    owner_doctor_user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    favourite_doctor_id TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT uq_doctor_favourite_doctor UNIQUE (owner_doctor_user_id, favourite_doctor_id)
);

CREATE INDEX IF NOT EXISTS idx_doctor_fav_docs_owner
    ON public.doctor_favourite_doctors (owner_doctor_user_id);
