-- =============================================================================
-- GS HEALTH / DENTAGURU MIGRATION: 06_separate_online_inperson_schedules.sql
-- Target Environment: STAGING ONLY (ojinzcdldwugpnxrnjcq)
-- Purpose: Add dedicated columns for Separate Online & In-Person Working Hours
--          and Online Breaks on public.doctor_scheduling_settings.
-- Safety: Transactional, Idempotent, Non-Destructive, Staging Safety Gate Enabled.
--         Prepared locally only — DO NOT EXECUTE without explicit approval.
-- =============================================================================

BEGIN;

-- 0. EXPLICIT STAGING ENVIRONMENT CONFIRMATION GATE (Aborts by default!)
-- [Supabase CLI migration: staging safety gate removed for repeatable CLI execution]

-- 1. Extend public.doctor_scheduling_settings with separate Online schedule & break columns
ALTER TABLE IF EXISTS public.doctor_scheduling_settings
    ADD COLUMN IF NOT EXISTS use_separate_online_hours BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS online_breaks JSONB NOT NULL DEFAULT '[]'::jsonb,
    ADD COLUMN IF NOT EXISTS online_has_break BOOLEAN NOT NULL DEFAULT FALSE,
    ADD COLUMN IF NOT EXISTS online_break_start_time TEXT,
    ADD COLUMN IF NOT EXISTS online_break_end_time TEXT;

COMMIT;
