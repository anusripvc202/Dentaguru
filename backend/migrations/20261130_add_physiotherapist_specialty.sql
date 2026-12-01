-- Idempotent masterdata migration: add 'Physiotherapist' to medical_specialties.
-- NOTE: Local migration script only — DO NOT execute on staging/production without explicit approval.

INSERT INTO public.medical_specialties (
    code,
    name,
    department,
    description,
    icon,
    default_qualifications,
    consultation_types,
    sub_specialties,
    is_active,
    display_order
)
VALUES (
    'PHYSIO',
    'Physiotherapist',
    'Department of Physiotherapy & Rehabilitation',
    'Physical therapy, musculoskeletal rehabilitation, sports injury recovery, posture correction, and mobility restoration.',
    'DirectionsRun',
    'BPT, MPT (Physiotherapy)',
    ARRAY[
        'General Consultation',
        'Musculoskeletal & Joint Rehab',
        'Back, Neck & Spine Physiotherapy',
        'Post-Surgical Rehabilitation',
        'Sports Injury & Mobility Recovery'
    ],
    ARRAY[
        'Physiotherapy',
        'Physical Therapy',
        'Sports Physiotherapy',
        'Neuro Rehabilitation'
    ],
    TRUE,
    17
)
ON CONFLICT (code) DO NOTHING;
