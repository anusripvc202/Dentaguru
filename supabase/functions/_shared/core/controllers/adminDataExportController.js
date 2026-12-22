// Auto-ported from backend/src/controllers/adminDataExportController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../config/supabase.js';
import __dep_1 from '../models/Schemas.js';
import __dep_2 from '../utils/accountStatusHelper.js';
import __dep_3 from '../utils/doctorContactPrivacyHelper.js';
import __dep_4 from '../config/bookingRulesConfig.js';
import __dep_5 from '../utils/exportFormatters.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../config/supabase": return __dep_0;
    case "../models/Schemas": return __dep_1;
    case "../utils/accountStatusHelper": return __dep_2;
    case "../utils/doctorContactPrivacyHelper": return __dep_3;
    case "../config/bookingRulesConfig": return __dep_4;
    case "../utils/exportFormatters": return __dep_5;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/adminDataExportController`);
  }
}

const { supabaseAdmin } = require('../config/supabase');
const {
    User,
    Dentist,
    Clinic,
    Appointment,
    Referral,
    PatientProblemRequest,
    PatientAssignmentHistory,
    MedicalRecord,
    District,
    SubAdminPermission,
    SubAdminDistrict,
} = require('../models/Schemas');
const { isRecordDeleted } = require('../utils/accountStatusHelper');
const { resolvePublicClinicPhone } = require('../utils/doctorContactPrivacyHelper');
const defaultMedicalRecordFind = MedicalRecord && MedicalRecord.find;
const {
    normalizeDateToTimezoneYmd,
    normalizeConsultationType,
} = require('../config/bookingRulesConfig');
const {
    buildCsvBuffer,
    buildXlsxBuffer,
    buildPdfBuffer,
} = require('../utils/exportFormatters');

const TIMEZONE = 'Asia/Kolkata';

const MAIN_ADMIN_ROLES = new Set([
    'admin',
    'primaryadmin',
    'primary_admin',
    'mainadmin',
    'main_admin',
    'superadmin',
    'super_admin',
]);

// Explicit sensitive keys that must NEVER appear in any exported row or metadata
const FORBIDDEN_SENSITIVE_FIELDS = new Set([
    'password',
    'password_hash',
    'refresh_tokens',
    'refresh_token',
    'device_token',
    'biometric_token',
    'otp',
    'otp_code',
    'secret',
    'jwt',
    'token',
    'access_token',
]);

const EXPORT_CATEGORIES = [
    { key: 'patients', label: 'Patients', description: 'Registered patient profiles and demographics (non-sensitive fields)' },
    { key: 'doctors', label: 'Doctors', description: 'Registered doctors, specialties, clinic links, and verification status' },
    { key: 'clinics', label: 'Clinics', description: 'Registered clinics, addresses, contact details, and verification status' },
    { key: 'referrals', label: 'Referrals', description: 'All patient referrals, referrers, assigned doctors, and referral statuses' },
    { key: 'appointments', label: 'Appointments', description: 'All scheduled, pending, completed, and cancelled appointments' },
    { key: 'consultations_visits', label: 'Consultations / Visits', description: 'Recorded completed and in-progress patient visits/consultations only' },
    { key: 'sub_admins', label: 'Sub-Admins', description: 'Coordinator accounts, assigned districts, and granted permission modules' },
    { key: 'problem_requests', label: 'Symptom / Problem Requests', description: 'Patient symptom submissions, triage severity, and admin review status' },
    { key: 'assignment_audit', label: 'Assignments & Audit', description: 'Current patient-doctor assignments and historical reassignment audit records' },
];

const CATEGORY_MAP = new Map(EXPORT_CATEGORIES.map((c) => [c.key, c]));

// Note: `public.users` has NO `dob` or `languages` columns; `device_token` is fetched internally
// ONLY to unpack non-sensitive `languages`/`dob` metadata and is immediately stripped by `stripForbiddenKeys`.
const SAFE_USER_EXPORT_COLUMNS = 'id, name, email, phone, role, status, gender, age, city, district, state, pincode, device_token, created_at';

function normalizeText(val) {
    return String(val || '').trim();
}

function toYmd(rawValue) {
    if (!rawValue) return '';
    const s = String(rawValue).trim();
    if (/^\d{4}-\d{2}-\d{2}$/.test(s)) return s;
    const ymd = normalizeDateToTimezoneYmd(s, TIMEZONE);
    return /^\d{4}-\d{2}-\d{2}$/.test(ymd || '') ? ymd : '';
}

function formatDateTimeIst(rawValue) {
    if (!rawValue) return '';
    const d = new Date(rawValue);
    if (Number.isNaN(d.getTime())) return normalizeText(rawValue);
    const ymd = normalizeDateToTimezoneYmd(d, TIMEZONE);
    try {
        const timeStr = new Intl.DateTimeFormat('en-GB', {
            timeZone: TIMEZONE,
            hour: '2-digit',
            minute: '2-digit',
            hour12: false,
        }).format(d);
        return `${ymd} ${timeStr} IST`;
    } catch (_) {
        return `${ymd} ${d.toISOString().slice(11, 16)} UTC`;
    }
}

function formatDoctorName(raw) {
    const clean = normalizeText(raw);
    if (!clean || clean.toLowerCase() === 'null') return 'Unassigned';
    const lower = clean.toLowerCase();
    if (lower.startsWith('dr.') || lower.startsWith('dr ') || lower.startsWith('unassigned')) {
        return clean;
    }
    return `Dr. ${clean}`;
}

function stripForbiddenKeys(row) {
    const clean = {};
    for (const [k, v] of Object.entries(row || {})) {
        if (FORBIDDEN_SENSITIVE_FIELDS.has(String(k).toLowerCase())) continue;
        clean[k] = v;
    }
    return clean;
}

async function authorizeDataExport(req) {
    if (!req.user || !req.user.id) {
        return {
            ok: false,
            status: 401,
            message: 'Authentication required to export application data.',
        };
    }

    const callerId = normalizeText(req.user.id);
    const dbUser = await User.findById(callerId).catch(() => null);
    const roleLower = normalizeText(dbUser?.role || req.user.role).toLowerCase();
    const statusUpper = normalizeText(dbUser?.status || req.user.status || 'ACTIVE').toUpperCase();

    if (['INACTIVE', 'DEACTIVATED', 'SUSPENDED', 'BLOCKED'].includes(statusUpper)) {
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: Your administrator account has been deactivated.',
        };
    }

    if (!MAIN_ADMIN_ROLES.has(roleLower)) {
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: Only the Primary Main Admin is authorized to export complete application data.',
        };
    }

    return {
        ok: true,
        callerId,
        callerName: normalizeText(dbUser?.name || req.user.name || 'Main Admin'),
    };
}

/**
 * Server-side paginated fetch from Supabase (500 rows/chunk up to maxRows)
 * so large datasets never silently truncate at Supabase's 1,000-row default limit.
 * Falls back cleanly to the Schemas model adapter when running in isolated tests.
 */
async function fetchAllRowsBatched(tableName, selectCols, fallbackFn, { pageSize = 500, maxRows = 50000 } = {}) {
    if (process.env.NODE_ENV === 'test' && !(supabaseAdmin && supabaseAdmin.__allowBatchedInTest)) {
        return await fallbackFn();
    }
    try {
        if (supabaseAdmin && typeof supabaseAdmin.from === 'function') {
            const probe = supabaseAdmin.from(tableName);
            if (probe && typeof probe.select === 'function') {
                const probeSel = probe.select(selectCols);
                if (probeSel && typeof probeSel.range === 'function') {
                    const out = [];
                    let from = 0;
                    while (from < maxRows) {
                        const to = Math.min(from + pageSize - 1, maxRows - 1);
                        let q = supabaseAdmin.from(tableName).select(selectCols);
                        if (typeof q.order === 'function') {
                            q = q.order('created_at', { ascending: false }).order('id', { ascending: true });
                        }
                        const { data, error } = await q.range(from, to);
                        if (error) {
                            // If optional column is missing on older schema, fall back to Schemas adapter
                            return await fallbackFn();
                        }
                        if (!Array.isArray(data) || data.length === 0) break;
                        out.push(...data);
                        if (data.length < pageSize) break;
                        from += pageSize;
                    }
                    return out;
                }
            }
        }
    } catch (_) {
        // Fall through to Schemas adapter
    }
    return await fallbackFn();
}

function deduplicateById(rows = []) {
    const seen = new Set();
    const out = [];
    for (const r of (rows || [])) {
        if (!r) continue;
        const id = normalizeText(r.id);
        if (id) {
            if (seen.has(id)) continue;
            seen.add(id);
        }
        out.push(r);
    }
    return out;
}

function isWithinDateRange(ymd, fromDate, toDate) {
    if (!fromDate && !toDate) return true;
    if (!ymd) return false;
    if (fromDate && ymd < fromDate) return false;
    if (toDate && ymd > toDate) return false;
    return true;
}

const STATUS_FILTER_ALIASES = {
    active: new Set(['active', 'registered', 'in_treatment', 'appointment_pending', 'pending_review', 'assigned', 'completed', 'available', 'busy']),
    inactive: new Set(['inactive', 'deactivated', 'suspended', 'blocked', 'disabled', 'unavailable']),
    completed: new Set(['completed', 'completed_visit', 'consultation_completed', 'consultation_record', 'resolved']),
    in_progress: new Set(['in_progress', 'in_progress_visit', 'started']),
    cancelled: new Set(['cancelled', 'canceled', 'rejected', 'declined']),
    pending: new Set(['pending', 'scheduled_(pending)', 'pending_admin_review', 'pending_review']),
    confirmed: new Set(['confirmed', 'confirmed_appointment', 'accepted', 'dentist_accepted']),
    no_show: new Set(['no_show', 'noshow', 'no-show']),
    assigned: new Set(['assigned', 'dentist_assigned', 'dentist_suggested', 'suggested']),
    reassigned: new Set(['reassigned', 'superseded']),
    approved: new Set(['approved', 'verified']),
    pending_verification: new Set(['pending_verification', 'unverified']),
};

function matchesStatusFilter(rowStatus, statusFilter) {
    if (!statusFilter || statusFilter.toLowerCase() === 'all') return true;
    const target = statusFilter.trim().toLowerCase().replace(/[\s-]+/g, '_');
    const actual = normalizeText(rowStatus).toLowerCase().replace(/[\s-]+/g, '_');
    if (!actual) return false;
    if (actual === target) return true;
    const aliases = STATUS_FILTER_ALIASES[target];
    return Boolean(aliases && aliases.has(actual));
}

function computePatientExportTrackingStatus({ userRow, appointments = [], problemRequests = [], assignments = [] }) {
    const rawUserStatus = normalizeText(userRow?.status).toUpperCase();
    if (['INACTIVE', 'DEACTIVATED', 'SUSPENDED', 'BLOCKED', 'DISABLED'].includes(rawUserStatus)) {
        return rawUserStatus.charAt(0) + rawUserStatus.slice(1).toLowerCase();
    }
    const activeAppt = appointments.find((a) => {
        const s = normalizeText(a?.status).toUpperCase();
        return ['CONFIRMED', 'ACCEPTED', 'IN_PROGRESS', 'DELAYED', 'RESCHEDULED'].includes(s);
    });
    if (activeAppt) return 'In Treatment';

    const pendingAppt = appointments.find((a) => normalizeText(a?.status).toUpperCase() === 'PENDING');
    if (pendingAppt) return 'Appointment Pending';

    const pendingReviewReq = problemRequests.find((r) => {
        const s = normalizeText(r?.status).toUpperCase();
        return ['PENDING_ADMIN_REVIEW', 'SUBMITTED'].includes(s);
    });
    if (pendingReviewReq) return 'Pending Review';

    const TERMINAL_REQ_STATUSES = new Set(['COMPLETED', 'CLOSED', 'CANCELLED', 'CANCELED', 'REJECTED', 'RESOLVED']);
    const ACTIVE_ASSIGNED_REQ_STATUSES = new Set([
        'DENTIST_ASSIGNED',
        'DENTIST_SUGGESTED',
        'SUGGESTED',
        'ASSIGNED',
        'DENTIST_ACCEPTED',
        'ACCEPTED',
        'CONTACTING_PATIENT',
        'ADMIN_REVIEWED',
    ]);
    const completedApptTs = appointments
        .filter((a) => normalizeText(a?.status).toUpperCase() === 'COMPLETED')
        .map((a) => new Date(a?.actual_end_at || a?.updated_at || a?.date || a?.created_at || 0).getTime() || 0);
    const completedReqTs = problemRequests
        .filter((r) => normalizeText(r?.status).toUpperCase() === 'COMPLETED')
        .map((r) => new Date(r?.updated_at || r?.created_at || 0).getTime() || 0);
    const latestCompletedTs = Math.max(0, ...completedApptTs, ...completedReqTs);
    const hasCompleted = completedApptTs.length > 0 || completedReqTs.length > 0;

    const hasNewerActiveAssigned = problemRequests.some((r) => {
        const s = normalizeText(r?.status).toUpperCase();
        if (TERMINAL_REQ_STATUSES.has(s)) return false;
        const isAssigned = ACTIVE_ASSIGNED_REQ_STATUSES.has(s) || Boolean(r?.suggested_dentist_id || r?.assigned_dentist_id || r?.assigned_doctor_id);
        if (!isAssigned) return false;
        if (!hasCompleted) return true;
        const reqTs = new Date(r?.updated_at || r?.created_at || 0).getTime() || 0;
        return reqTs > latestCompletedTs;
    });
    if (hasNewerActiveAssigned) return 'Assigned';
    if (hasCompleted) return 'Completed';

    const hasAssignment = assignments.length > 0 || problemRequests.some((r) => Boolean(r?.suggested_dentist_id || r?.assigned_dentist_id || r?.assigned_doctor_id));
    if (hasAssignment) return 'Assigned';
    return 'Registered';
}

function deriveAppointmentVisitStatus(appt) {
    const raw = normalizeText(appt?.status || 'PENDING').toUpperCase();
    if (raw === 'COMPLETED' || Boolean(appt?.actual_end_at)) return 'Completed Visit';
    if (raw === 'IN_PROGRESS' || raw === 'IN PROGRESS' || raw === 'STARTED' || Boolean(appt?.actual_start_at)) {
        return 'In-Progress Visit';
    }
    if (raw === 'CANCELLED' || raw === 'CANCELED' || raw === 'REJECTED' || raw === 'DECLINED') return 'Cancelled';
    if (raw === 'NO_SHOW' || raw === 'NOSHOW' || raw === 'NO-SHOW') return 'No Show';
    if (raw === 'CONFIRMED') return 'Confirmed Appointment';
    return 'Scheduled (Pending)';
}

function parseFilters(query = {}) {
    const rawCategory = normalizeText(query.category || 'patients').toLowerCase();
    const rawFrom = normalizeText(query.fromDate);
    const rawTo = normalizeText(query.toDate);
    const fromDate = /^\d{4}-\d{2}-\d{2}$/.test(rawFrom) ? rawFrom : '';
    const toDate = /^\d{4}-\d{2}-\d{2}$/.test(rawTo) ? rawTo : '';
    const status = normalizeText(query.status);
    const doctorId = normalizeText(query.doctorId);
    const clinicId = normalizeText(query.clinicId);
    const format = normalizeText(query.format || 'csv').toLowerCase();

    return {
        category: rawCategory,
        fromDate,
        toDate,
        status: status && status.toLowerCase() !== 'all' ? status : '',
        doctorId: doctorId && doctorId.toLowerCase() !== 'all' ? doctorId : '',
        clinicId: clinicId && clinicId.toLowerCase() !== 'all' ? clinicId : '',
        format,
    };
}

async function buildExportDataset(filters) {
    const categoryDef = CATEGORY_MAP.get(filters.category);
    if (!categoryDef) {
        return {
            ok: false,
            status: 400,
            message: `Unsupported export category "${filters.category}". Allowed: ${EXPORT_CATEGORIES.map((c) => c.key).join(', ')}.`,
        };
    }

    if (filters.fromDate && filters.toDate && filters.fromDate > filters.toDate) {
        return {
            ok: false,
            status: 400,
            message: 'From Date cannot be later than To Date.',
        };
    }

    const [rawUsers, rawDentists, rawClinics] = await Promise.all([
        fetchAllRowsBatched('users', SAFE_USER_EXPORT_COLUMNS, () => User.find({}).catch(() => [])),
        fetchAllRowsBatched('dentists', '*', () => Dentist.find({}).catch(() => [])),
        fetchAllRowsBatched('clinics', '*', () => Clinic.find({}).catch(() => [])),
    ]);

    const unpackExportUser = (u) => {
        if (!u || typeof u !== 'object') return u;
        const enriched = { ...u };
        if (typeof u.device_token === 'string' && u.device_token.trim().startsWith('{')) {
            try {
                const meta = JSON.parse(u.device_token);
                if (!enriched.languages && Array.isArray(meta.languages)) {
                    enriched.languages = meta.languages;
                } else if (!enriched.languages && typeof meta.preferredLanguage === 'string' && meta.preferredLanguage.trim()) {
                    enriched.languages = meta.preferredLanguage.split(',').map(s => s.trim()).filter(Boolean);
                }
                if (!enriched.dob && meta.dob) enriched.dob = meta.dob;
                if (!enriched.age && meta.age) enriched.age = meta.age;
                if (!enriched.gender && meta.gender) enriched.gender = meta.gender;
                if (!enriched.district && meta.district) enriched.district = meta.district;
            } catch (_) { }
        }
        return stripForbiddenKeys(enriched);
    };

    const users = deduplicateById(rawUsers).filter((u) => !isRecordDeleted(u)).map(unpackExportUser);
    const dentists = deduplicateById(rawDentists).filter((d) => !isRecordDeleted(d)).map(stripForbiddenKeys);
    const clinics = deduplicateById(rawClinics).filter((c) => !isRecordDeleted(c)).map(stripForbiddenKeys);

    const userById = new Map(users.map((u) => [normalizeText(u.id), u]));
    const dentistById = new Map();
    const dentistByUserId = new Map();
    for (const d of dentists) {
        const linkedU = userById.get(normalizeText(d.user_id));
        if (linkedU && isRecordDeleted(linkedU)) continue;
        if (d.id) dentistById.set(normalizeText(d.id), d);
        if (d.user_id) dentistByUserId.set(normalizeText(d.user_id), d);
    }
    const activeDentistsList = dentists.filter((d) => {
        const linkedU = userById.get(normalizeText(d.user_id));
        return !(linkedU && isRecordDeleted(linkedU));
    });
    const unlinkedDoctorUsers = users.filter((u) => {
        const r = normalizeText(u.role).toLowerCase();
        if (r !== 'doctor' && r !== 'dentist') return false;
        const uid = normalizeText(u.id);
        return uid && !dentistByUserId.has(uid);
    });
    const normalizedDoctorRoster = [
        ...activeDentistsList,
        ...unlinkedDoctorUsers.map((u) => ({
            id: normalizeText(u.id),
            user_id: normalizeText(u.id),
            name: normalizeText(u.name),
            speciality: 'General Practice',
            qualifications: '',
            experience_years: 0,
            clinic_id: '',
            clinic_name: '',
            clinic_phone: '',
            city: normalizeText(u.city || u.district),
            district: normalizeText(u.district || u.city),
            verification_status: 'PENDING_VERIFICATION',
            availability_status: normalizeText(u.status || 'ACTIVE'),
            status: normalizeText(u.status || 'ACTIVE'),
            created_at: u.created_at || u.createdAt,
        })),
    ];
    for (const d of unlinkedDoctorUsers) {
        if (d.id) {
            dentistByUserId.set(normalizeText(d.id), normalizedDoctorRoster.find((x) => x.id === normalizeText(d.id)));
        }
    }
    const clinicById = new Map();
    for (const c of clinics) {
        if (c.id) clinicById.set(normalizeText(c.id), c);
    }

    const matchesDoctorFilter = (docId, docUserId = '') => {
        if (!filters.doctorId) return true;
        const target = filters.doctorId;
        const cleanDocId = normalizeText(docId);
        const cleanDocUid = normalizeText(docUserId);
        if (cleanDocId === target || cleanDocUid === target) return true;
        const d = dentistById.get(target) || dentistByUserId.get(target);
        if (!d) return false;
        return cleanDocId === normalizeText(d.id) || (d.user_id && (cleanDocId === normalizeText(d.user_id) || cleanDocUid === normalizeText(d.user_id)));
    };

    const matchesClinicFilter = (cId, cName = '') => {
        if (!filters.clinicId) return true;
        const target = filters.clinicId;
        if (normalizeText(cId) === target) return true;
        const c = clinicById.get(target);
        if (!c) return false;
        if (normalizeText(cId) === normalizeText(c.id) || normalizeText(cId) === normalizeText(c.user_id)) return true;
        return Boolean(cName && c.clinic_name && normalizeText(cName).toLowerCase() === normalizeText(c.clinic_name).toLowerCase());
    };

    let columns = [];
    let rows = [];

    if (filters.category === 'patients') {
        const [rawAppts, rawRefs, rawPrs, rawAssignments] = await Promise.all([
            fetchAllRowsBatched('appointments', '*', () => Appointment.find({}).catch(() => [])),
            fetchAllRowsBatched('referrals', '*', () => Referral.find({}).catch(() => [])),
            fetchAllRowsBatched('patient_problem_requests', '*', () => PatientProblemRequest.find({}).catch(() => [])),
            fetchAllRowsBatched('patient_assignment_history', '*', () => (
                typeof PatientAssignmentHistory.find === 'function'
                    ? PatientAssignmentHistory.find({})
                    : PatientAssignmentHistory.getHistory({})
            ).catch(() => [])),
        ]);
        const appts = deduplicateById(rawAppts);
        const refs = deduplicateById(rawRefs);
        const prs = deduplicateById(rawPrs);
        const assignments = deduplicateById(rawAssignments);

        const apptsByPatient = new Map();
        for (const a of appts) {
            const pid = normalizeText(a.patient_id);
            if (!pid) continue;
            if (!apptsByPatient.has(pid)) apptsByPatient.set(pid, []);
            apptsByPatient.get(pid).push(a);
        }
        const prsByPatient = new Map();
        for (const pr of prs) {
            const pid = normalizeText(pr.patient_id);
            if (!pid) continue;
            if (!prsByPatient.has(pid)) prsByPatient.set(pid, []);
            prsByPatient.get(pid).push(pr);
        }
        const assignmentsByPatient = new Map();
        for (const asgn of assignments) {
            const pid = normalizeText(asgn.patient_id);
            if (!pid) continue;
            if (!assignmentsByPatient.has(pid)) assignmentsByPatient.set(pid, []);
            assignmentsByPatient.get(pid).push(asgn);
        }

        const allowedPatientIdsByRel = (filters.doctorId || filters.clinicId) ? new Set() : null;
        if (allowedPatientIdsByRel) {
            for (const a of appts) {
                if (matchesDoctorFilter(a.dentist_id || a.doctor_id) && matchesClinicFilter(a.clinic_id, a.clinic_name)) {
                    if (a.patient_id) allowedPatientIdsByRel.add(normalizeText(a.patient_id));
                }
            }
            for (const r of refs) {
                if (matchesDoctorFilter(r.doctor_id || r.assigned_doctor_id || r.dentist_id) && matchesClinicFilter(r.clinic_id, r.clinic_name)) {
                    const refPatId = r.referred_patient_id || r.referred_user_id || r.patient_id;
                    if (refPatId) allowedPatientIdsByRel.add(normalizeText(refPatId));
                }
            }
            for (const pr of prs) {
                const docId = pr.suggested_dentist_id || pr.assigned_dentist_id || pr.assigned_doctor_id || pr.preferred_doctor_id;
                if (matchesDoctorFilter(docId) && matchesClinicFilter(pr.clinic_id, pr.preferred_doctor_clinic)) {
                    if (pr.patient_id) allowedPatientIdsByRel.add(normalizeText(pr.patient_id));
                }
            }
            for (const asgn of assignments) {
                const docId = asgn.doctor_id || asgn.dentist_id;
                const docObj = dentistById.get(normalizeText(docId)) || dentistByUserId.get(normalizeText(docId));
                if (matchesDoctorFilter(docId) && matchesClinicFilter(asgn.clinic_id || docObj?.clinic_id, asgn.clinic_name || docObj?.clinic_name)) {
                    if (asgn.patient_id) allowedPatientIdsByRel.add(normalizeText(asgn.patient_id));
                }
            }
        }

        columns = [
            { key: 'id', label: 'Patient ID', pdfWeight: 1.1 },
            { key: 'name', label: 'Patient Name', pdfWeight: 1.4 },
            { key: 'phone', label: 'Phone', pdfWeight: 1.1 },
            { key: 'email', label: 'Email', pdfWeight: 1.3 },
            { key: 'gender', label: 'Gender', pdfWeight: 0.7 },
            { key: 'district', label: 'District / City', pdfWeight: 1.1 },
            { key: 'state', label: 'State', pdfWeight: 0.9 },
            { key: 'pincode', label: 'Pincode', pdfWeight: 0.8 },
            { key: 'trackingStatus', label: 'Patient Status', pdfWeight: 1.0 },
            { key: 'assignedDoctor', label: 'Assigned Doctor', pdfWeight: 1.2 },
            { key: 'status', label: 'Account Status', pdfWeight: 0.9 },
            { key: 'registeredAt', label: 'Registered At', pdfWeight: 1.3 },
        ];

        rows = users
            .filter((u) => {
                const r = normalizeText(u.role).toLowerCase();
                return r === 'patient' || r === 'user' || r === '';
            })
            .filter((u) => isWithinDateRange(toYmd(u.created_at || u.createdAt), filters.fromDate, filters.toDate))
            .filter((u) => !allowedPatientIdsByRel || allowedPatientIdsByRel.has(normalizeText(u.id)))
            .map((u) => {
                const pid = normalizeText(u.id);
                const pAppts = apptsByPatient.get(pid) || [];
                const pPrs = prsByPatient.get(pid) || [];
                const pAsgns = assignmentsByPatient.get(pid) || [];
                const trackingStatus = computePatientExportTrackingStatus({
                    userRow: u,
                    appointments: pAppts,
                    problemRequests: pPrs,
                    assignments: pAsgns,
                });
                const activeDocId = normalizeText(
                    pAsgns.find((a) => !['REASSIGNED', 'DECLINED', 'SUPERSEDED', 'CANCELLED'].includes(normalizeText(a.status).toUpperCase()))?.doctor_id ||
                    pAsgns[0]?.doctor_id ||
                    pAppts[0]?.dentist_id ||
                    pAppts[0]?.doctor_id ||
                    pPrs[0]?.suggested_dentist_id ||
                    pPrs[0]?.assigned_dentist_id ||
                    ''
                );
                const docObj = dentistById.get(activeDocId) || dentistByUserId.get(activeDocId);
                const resolvedDist = District && typeof District.resolvePatientDistrictStrict === 'function'
                    ? District.resolvePatientDistrictStrict(u)
                    : { districtName: '', state: '' };
                return {
                    id: pid,
                    name: normalizeText(u.name || 'Patient'),
                    phone: normalizeText(u.phone),
                    email: normalizeText(u.email),
                    gender: normalizeText(u.gender),
                    district: normalizeText(resolvedDist?.districtName || u.district || u.city),
                    state: normalizeText(resolvedDist?.state || u.state),
                    pincode: normalizeText(u.pincode),
                    trackingStatus,
                    assignedDoctor: activeDocId
                        ? formatDoctorName(docObj?.name || pAsgns[0]?.doctor_name || pAppts[0]?.doctor_name || pPrs[0]?.suggested_doctor_name)
                        : 'Unassigned',
                    status: normalizeText(u.status || 'ACTIVE'),
                    registeredAt: formatDateTimeIst(u.created_at || u.createdAt),
                };
            })
            .filter((row) => matchesStatusFilter(row.status, filters.status) || matchesStatusFilter(row.trackingStatus, filters.status));
    } else if (filters.category === 'doctors') {
        columns = [
            { key: 'id', label: 'Doctor ID', pdfWeight: 1.0 },
            { key: 'name', label: 'Doctor Name', pdfWeight: 1.4 },
            { key: 'specialty', label: 'Specialty', pdfWeight: 1.2 },
            { key: 'qualification', label: 'Qualifications', pdfWeight: 1.1 },
            { key: 'experienceYears', label: 'Exp (Yrs)', pdfWeight: 0.6 },
            { key: 'clinicName', label: 'Clinic Name', pdfWeight: 1.3 },
            { key: 'clinicPhone', label: 'Clinic Contact', pdfWeight: 1.1 },
            { key: 'city', label: 'City / District', pdfWeight: 1.0 },
            { key: 'verificationStatus', label: 'Verification', pdfWeight: 1.0 },
            { key: 'availabilityStatus', label: 'Availability', pdfWeight: 0.9 },
            { key: 'registeredAt', label: 'Registered At', pdfWeight: 1.2 },
        ];

        rows = normalizedDoctorRoster
            .filter((d) => isWithinDateRange(toYmd(d.created_at || d.createdAt), filters.fromDate, filters.toDate))
            .filter((d) => matchesDoctorFilter(d.id, d.user_id))
            .filter((d) => matchesClinicFilter(d.clinic_id, d.clinic_name))
            .filter((d) => {
                const linkedU = userById.get(normalizeText(d.user_id));
                const acctStatus = d.status || linkedU?.status || 'ACTIVE';
                return matchesStatusFilter(d.verification_status || acctStatus, filters.status) ||
                    matchesStatusFilter(d.availability_status, filters.status) ||
                    matchesStatusFilter(acctStatus, filters.status);
            })
            .map((d) => {
                const c = clinicById.get(normalizeText(d.clinic_id));
                const clinicOwner = c ? userById.get(normalizeText(c.user_id)) : null;
                const linkedU = userById.get(normalizeText(d.user_id));
                const resolvedContact = resolvePublicClinicPhone({
                    clinic: c ? { ...c, phone: c.phone || clinicOwner?.phone || '' } : null,
                    dentist: d,
                    explicitClinicPhone: d.clinic_phone || c?.phone || clinicOwner?.phone || '',
                });
                return {
                    id: normalizeText(d.id),
                    name: formatDoctorName(d.name || linkedU?.name),
                    specialty: normalizeText(d.speciality || d.specialty),
                    qualification: normalizeText(d.qualifications || d.qualification),
                    experienceYears: Number(d.experience_years || d.experienceYears || 0),
                    clinicName: normalizeText(d.clinic_name || c?.clinic_name || 'Independent'),
                    clinicPhone: normalizeText(resolvedContact?.clinicPhoneFormatted || resolvedContact?.clinicPhone || d.clinic_phone || c?.phone || clinicOwner?.phone),
                    city: normalizeText(d.city || d.district || c?.city || c?.district || linkedU?.city || linkedU?.district),
                    verificationStatus: normalizeText(d.verification_status || 'PENDING_VERIFICATION'),
                    availabilityStatus: normalizeText(d.availability_status || d.status || linkedU?.status || 'Available'),
                    registeredAt: formatDateTimeIst(d.created_at || d.createdAt),
                };
            });
    } else if (filters.category === 'clinics') {
        columns = [
            { key: 'id', label: 'Clinic ID', pdfWeight: 1.0 },
            { key: 'clinicName', label: 'Clinic Name', pdfWeight: 1.5 },
            { key: 'city', label: 'City', pdfWeight: 1.0 },
            { key: 'district', label: 'District', pdfWeight: 1.0 },
            { key: 'state', label: 'State', pdfWeight: 0.9 },
            { key: 'pincode', label: 'Pincode', pdfWeight: 0.8 },
            { key: 'phone', label: 'Phone', pdfWeight: 1.1 },
            { key: 'email', label: 'Email', pdfWeight: 1.3 },
            { key: 'verificationStatus', label: 'Verification Status', pdfWeight: 1.1 },
            { key: 'registeredAt', label: 'Registered At', pdfWeight: 1.2 },
        ];

        rows = clinics
            .filter((c) => {
                const ownerU = userById.get(normalizeText(c.user_id));
                return !(ownerU && isRecordDeleted(ownerU));
            })
            .filter((c) => isWithinDateRange(toYmd(c.created_at || c.createdAt), filters.fromDate, filters.toDate))
            .filter((c) => matchesClinicFilter(c.id, c.clinic_name))
            .filter((c) => matchesStatusFilter(c.verification_status || c.status || 'ACTIVE', filters.status) || matchesStatusFilter(c.status || 'ACTIVE', filters.status))
            .map((c) => {
                const ownerU = userById.get(normalizeText(c.user_id));
                const distRes = District && typeof District.resolvePatientDistrictStrict === 'function'
                    ? District.resolvePatientDistrictStrict({
                        city: c.city || ownerU?.city,
                        district: c.district || ownerU?.district,
                        state: c.state || ownerU?.state,
                        pincode: c.pincode || ownerU?.pincode,
                        address: c.location || c.address,
                    })
                    : { districtName: '', state: '' };
                return {
                    id: normalizeText(c.id),
                    clinicName: normalizeText(c.clinic_name || c.name || ownerU?.name),
                    city: normalizeText(c.city || ownerU?.city || distRes?.districtName),
                    district: normalizeText(c.district || distRes?.districtName || ownerU?.district || c.city),
                    state: normalizeText(c.state || distRes?.state || ownerU?.state),
                    pincode: normalizeText(c.pincode || ownerU?.pincode),
                    phone: normalizeText(c.phone || ownerU?.phone),
                    email: normalizeText(c.email || ownerU?.email),
                    verificationStatus: normalizeText(c.verification_status || 'PENDING_VERIFICATION'),
                    registeredAt: formatDateTimeIst(c.created_at || c.createdAt),
                };
            });
    } else if (filters.category === 'referrals') {
        const rawRefs = await fetchAllRowsBatched('referrals', '*', () => Referral.find({}).catch(() => []));
        const refs = deduplicateById(rawRefs);

        columns = [
            { key: 'id', label: 'Referral ID', pdfWeight: 1.0 },
            { key: 'patientName', label: 'Patient Name', pdfWeight: 1.3 },
            { key: 'patientPhone', label: 'Patient Phone', pdfWeight: 1.0 },
            { key: 'referredByName', label: 'Referred By', pdfWeight: 1.2 },
            { key: 'referredByRole', label: 'Referrer Role', pdfWeight: 0.9 },
            { key: 'assignedDoctorName', label: 'Assigned Doctor', pdfWeight: 1.3 },
            { key: 'clinicName', label: 'Clinic', pdfWeight: 1.2 },
            { key: 'status', label: 'Referral Status', pdfWeight: 0.9 },
            { key: 'createdAt', label: 'Created At', pdfWeight: 1.3 },
        ];

        rows = refs
            .filter((r) => isWithinDateRange(toYmd(r.created_at || r.createdAt), filters.fromDate, filters.toDate))
            .filter((r) => matchesDoctorFilter(r.doctor_id || r.dentist_id || r.assigned_doctor_id))
            .filter((r) => matchesClinicFilter(r.clinic_id, r.clinic_name))
            .filter((r) => matchesStatusFilter(r.status || 'Pending', filters.status))
            .map((r) => {
                const pat = userById.get(normalizeText(r.referred_patient_id || r.referred_user_id || r.patient_id));
                const doc = dentistById.get(normalizeText(r.doctor_id || r.assigned_doctor_id || r.dentist_id)) ||
                    dentistByUserId.get(normalizeText(r.doctor_id || r.assigned_doctor_id || r.dentist_id));
                const clinic = clinicById.get(normalizeText(r.clinic_id || doc?.clinic_id));
                const referrer = userById.get(normalizeText(r.referrer_patient_id || r.referrer_id || r.referred_by_id));
                return {
                    id: normalizeText(r.id),
                    patientName: normalizeText(pat?.name || r.referred_patient_name || r.patient_name || r.friend_name || 'Patient'),
                    patientPhone: normalizeText(pat?.phone || r.referred_patient_mobile || r.patient_phone || r.friend_phone),
                    referredByName: normalizeText(r.referrer_name || r.referred_by_name || referrer?.name || 'System / User'),
                    referredByRole: normalizeText(r.referrer_role || r.referred_by_role || referrer?.role),
                    assignedDoctorName: formatDoctorName(doc?.name || r.doctor_name || r.dentist_name),
                    clinicName: normalizeText(r.clinic_name || clinic?.clinic_name || doc?.clinic_name),
                    status: normalizeText(r.status || 'Pending'),
                    createdAt: formatDateTimeIst(r.created_at || r.createdAt),
                };
            });
    } else if (filters.category === 'appointments' || filters.category === 'consultations_visits') {
        const visitsOnly = filters.category === 'consultations_visits';
        const allowMedicalRecords = !visitsOnly
            ? false
            : (process.env.NODE_ENV !== 'test' ||
                (MedicalRecord && MedicalRecord.find !== defaultMedicalRecordFind) ||
                Boolean(supabaseAdmin && supabaseAdmin.__allowBatchedInTest));

        const [rawAppts, rawMedRecords] = await Promise.all([
            fetchAllRowsBatched('appointments', '*', () => Appointment.find({}).catch(() => [])),
            allowMedicalRecords
                ? fetchAllRowsBatched('medical_records', '*', () => MedicalRecord.find({}).catch(() => []))
                : Promise.resolve([]),
        ]);
        const appts = deduplicateById(rawAppts).filter((a) => !isRecordDeleted(a));
        const medRecords = deduplicateById(rawMedRecords).filter((mr) => !isRecordDeleted(mr));

        columns = visitsOnly
            ? [
                { key: 'id', label: 'Visit / Record ID', pdfWeight: 1.0 },
                { key: 'date', label: 'Visit Date', pdfWeight: 0.9 },
                { key: 'timeSlot', label: 'Time / Type', pdfWeight: 0.8 },
                { key: 'patientName', label: 'Patient Name', pdfWeight: 1.3 },
                { key: 'doctorName', label: 'Doctor Name', pdfWeight: 1.3 },
                { key: 'clinicName', label: 'Clinic Name', pdfWeight: 1.2 },
                { key: 'consultationType', label: 'Mode', pdfWeight: 0.9 },
                { key: 'visitStatus', label: 'Visit Status', pdfWeight: 1.1 },
                { key: 'actualStartAt', label: 'Started / Issued At', pdfWeight: 1.2 },
                { key: 'actualEndAt', label: 'Completed At', pdfWeight: 1.2 },
            ]
            : [
                { key: 'id', label: 'Appointment ID', pdfWeight: 1.0 },
                { key: 'date', label: 'Appt Date', pdfWeight: 0.9 },
                { key: 'timeSlot', label: 'Time Slot', pdfWeight: 0.8 },
                { key: 'patientName', label: 'Patient Name', pdfWeight: 1.3 },
                { key: 'patientPhone', label: 'Patient Phone', pdfWeight: 1.0 },
                { key: 'doctorName', label: 'Doctor Name', pdfWeight: 1.3 },
                { key: 'clinicName', label: 'Clinic Name', pdfWeight: 1.2 },
                { key: 'consultationType', label: 'Mode', pdfWeight: 0.8 },
                { key: 'status', label: 'Status', pdfWeight: 0.9 },
                { key: 'visitStatus', label: 'Visit Status', pdfWeight: 1.1 },
                { key: 'createdAt', label: 'Booked At', pdfWeight: 1.2 },
            ];

        const includedApptIds = new Set();
        rows = appts
            .filter((a) => {
                const ymd = toYmd(a.date || a.appointment_date || a.created_at || a.createdAt);
                return isWithinDateRange(ymd, filters.fromDate, filters.toDate);
            })
            .filter((a) => matchesDoctorFilter(a.dentist_id || a.doctor_id))
            .filter((a) => matchesClinicFilter(a.clinic_id, a.clinic_name))
            .filter((a) => {
                const vStatus = deriveAppointmentVisitStatus(a);
                if (visitsOnly) {
                    const isVisit = vStatus === 'Completed Visit' || vStatus === 'In-Progress Visit';
                    if (!isVisit) return false;
                }
                return matchesStatusFilter(a.status || 'PENDING', filters.status) || matchesStatusFilter(vStatus, filters.status);
            })
            .map((a) => {
                const aid = normalizeText(a.id);
                if (aid) includedApptIds.add(aid);
                const pat = userById.get(normalizeText(a.patient_id));
                const doc = dentistById.get(normalizeText(a.dentist_id || a.doctor_id)) ||
                    dentistByUserId.get(normalizeText(a.dentist_id || a.doctor_id));
                const clinic = clinicById.get(normalizeText(a.clinic_id || doc?.clinic_id));
                const vStatus = deriveAppointmentVisitStatus(a);
                const base = {
                    id: aid,
                    date: toYmd(a.date || a.appointment_date || a.created_at || a.createdAt),
                    timeSlot: normalizeText(a.time_slot || a.timeSlot || a.time),
                    patientName: normalizeText(pat?.name || a.patient_name || a.patientName || 'Patient'),
                    patientPhone: normalizeText(pat?.phone || a.patient_phone || a.patientPhone),
                    doctorName: formatDoctorName(doc?.name || a.doctor_name || a.dentist_name),
                    clinicName: normalizeText(a.clinic_name || clinic?.clinic_name || doc?.clinic_name),
                    consultationType: normalizeConsultationType(a.consultation_type || a.consultationMode || a.treatment || 'In-Person'),
                    status: normalizeText(a.status || 'PENDING').toUpperCase(),
                    visitStatus: vStatus,
                    actualStartAt: formatDateTimeIst(a.actual_start_at),
                    actualEndAt: formatDateTimeIst(a.actual_end_at),
                    createdAt: formatDateTimeIst(a.created_at || a.createdAt),
                };
                return base;
            });

        if (visitsOnly && medRecords.length > 0) {
            const medRows = medRecords
                .filter((mr) => {
                    const linkedApptId = normalizeText(mr.appointment_id);
                    return !(linkedApptId && includedApptIds.has(linkedApptId));
                })
                .filter((mr) => {
                    const ymd = toYmd(mr.created_at || mr.createdAt || mr.follow_up_date);
                    return isWithinDateRange(ymd, filters.fromDate, filters.toDate);
                })
                .filter((mr) => matchesDoctorFilter(mr.dentist_id || mr.doctor_id))
                .filter((mr) => {
                    const doc = dentistById.get(normalizeText(mr.dentist_id || mr.doctor_id)) ||
                        dentistByUserId.get(normalizeText(mr.dentist_id || mr.doctor_id));
                    return matchesClinicFilter(mr.clinic_id || doc?.clinic_id, mr.clinic_name || doc?.clinic_name);
                })
                .filter(() => matchesStatusFilter('Completed Visit', filters.status) || matchesStatusFilter('Consultation Record', filters.status))
                .map((mr) => {
                    const pat = (mr.patient && typeof mr.patient === 'object')
                        ? mr.patient
                        : userById.get(normalizeText(mr.patient_id));
                    const doc = dentistById.get(normalizeText(mr.dentist_id || mr.doctor_id)) ||
                        dentistByUserId.get(normalizeText(mr.dentist_id || mr.doctor_id));
                    const clinic = clinicById.get(normalizeText(mr.clinic_id || doc?.clinic_id));
                    return {
                        id: normalizeText(mr.id),
                        date: toYmd(mr.created_at || mr.createdAt),
                        timeSlot: normalizeText(mr.diagnosis || 'Clinical Record'),
                        patientName: normalizeText(pat?.name || mr.patient_name || 'Patient'),
                        doctorName: formatDoctorName(doc?.name || mr.doctor_name || mr.dentist_name),
                        clinicName: normalizeText(mr.clinic_name || clinic?.clinic_name || doc?.clinic_name),
                        consultationType: 'E-Prescription / Record',
                        visitStatus: 'Consultation Record',
                        actualStartAt: formatDateTimeIst(mr.created_at || mr.createdAt),
                        actualEndAt: formatDateTimeIst(mr.updated_at || mr.created_at || mr.createdAt),
                    };
                });
            rows = [...rows, ...medRows];
        }
    } else if (filters.category === 'sub_admins') {
        const subAdmins = users.filter((u) => {
            const r = normalizeText(u.role).toLowerCase();
            return r === 'sub-admin' || r === 'subadmin' || r === 'sub_admin' || r === 'coordinator' || r === 'district_coordinator';
        });

        const enriched = await Promise.all(
            subAdmins.map(async (sa) => {
                const [perms, dists] = await Promise.all([
                    SubAdminPermission.getPermissionsForUser(sa.id).catch(() => []),
                    SubAdminDistrict.getDistrictsForSubAdmin(sa.id).catch(() => []),
                ]);
                return {
                    id: normalizeText(sa.id),
                    name: normalizeText(sa.name),
                    email: normalizeText(sa.email),
                    phone: normalizeText(sa.phone),
                    role: normalizeText(sa.role || 'Sub-Admin'),
                    status: normalizeText(sa.status || 'ACTIVE'),
                    assignedDistricts: (dists || []).map((d) => normalizeText(d.district_name || d.name || d.districts?.name)).filter(Boolean).join(', '),
                    permissions: (perms || []).map((p) => normalizeText(p)).filter(Boolean).join(', '),
                    createdAt: formatDateTimeIst(sa.created_at || sa.createdAt),
                    _ymd: toYmd(sa.created_at || sa.createdAt),
                };
            })
        );

        columns = [
            { key: 'id', label: 'Sub-Admin ID', pdfWeight: 1.0 },
            { key: 'name', label: 'Coordinator Name', pdfWeight: 1.3 },
            { key: 'email', label: 'Email', pdfWeight: 1.4 },
            { key: 'phone', label: 'Phone', pdfWeight: 1.0 },
            { key: 'status', label: 'Status', pdfWeight: 0.8 },
            { key: 'assignedDistricts', label: 'Assigned Districts', pdfWeight: 1.4 },
            { key: 'permissions', label: 'Granted Permissions', pdfWeight: 1.6 },
            { key: 'createdAt', label: 'Created At', pdfWeight: 1.2 },
        ];

        rows = enriched
            .filter((sa) => isWithinDateRange(sa._ymd, filters.fromDate, filters.toDate))
            .filter((sa) => matchesStatusFilter(sa.status, filters.status))
            .map(({ _ymd, ...rest }) => rest);
    } else if (filters.category === 'problem_requests') {
        const rawPrs = await fetchAllRowsBatched('patient_problem_requests', '*', () => PatientProblemRequest.find({}).catch(() => []));
        const prs = deduplicateById(rawPrs);

        columns = [
            { key: 'id', label: 'Request ID', pdfWeight: 1.0 },
            { key: 'patientName', label: 'Patient Name', pdfWeight: 1.3 },
            { key: 'patientPhone', label: 'Patient Phone', pdfWeight: 1.0 },
            { key: 'category', label: 'Problem Category', pdfWeight: 1.3 },
            { key: 'severity', label: 'Severity', pdfWeight: 0.8 },
            { key: 'specialty', label: 'Specialty', pdfWeight: 1.1 },
            { key: 'assignedDoctorName', label: 'Assigned Doctor', pdfWeight: 1.3 },
            { key: 'status', label: 'Status', pdfWeight: 1.1 },
            { key: 'createdAt', label: 'Submitted At', pdfWeight: 1.2 },
        ];

        rows = prs
            .filter((pr) => isWithinDateRange(toYmd(pr.created_at || pr.createdAt), filters.fromDate, filters.toDate))
            .filter((pr) => matchesDoctorFilter(pr.suggested_dentist_id || pr.assigned_dentist_id || pr.assigned_doctor_id || pr.preferred_doctor_id))
            .filter((pr) => matchesClinicFilter(pr.clinic_id, pr.preferred_doctor_clinic))
            .filter((pr) => matchesStatusFilter(pr.status || 'PENDING_ADMIN_REVIEW', filters.status))
            .map((pr) => {
                const pat = userById.get(normalizeText(pr.patient_id));
                const targetDocId = normalizeText(pr.suggested_dentist_id || pr.assigned_dentist_id || pr.assigned_doctor_id || pr.preferred_doctor_id);
                const doc = dentistById.get(targetDocId) || dentistByUserId.get(targetDocId);
                return {
                    id: normalizeText(pr.id),
                    patientName: normalizeText(pat?.name || pr.patient_name || 'Patient'),
                    patientPhone: normalizeText(pat?.phone || pr.patient_phone),
                    category: normalizeText(pr.problem_category || pr.category),
                    severity: normalizeText(pr.severity || 'Moderate'),
                    specialty: normalizeText(pr.specialty || doc?.speciality),
                    assignedDoctorName: formatDoctorName(doc?.name || pr.suggested_doctor_name || pr.assigned_doctor_name || pr.preferred_doctor_name),
                    status: normalizeText(pr.status || 'PENDING_ADMIN_REVIEW'),
                    createdAt: formatDateTimeIst(pr.created_at || pr.createdAt),
                };
            });
    } else if (filters.category === 'assignment_audit') {
        const rawHistory = await fetchAllRowsBatched('patient_assignment_history', '*', () => (
            typeof PatientAssignmentHistory.find === 'function'
                ? PatientAssignmentHistory.find({})
                : PatientAssignmentHistory.getHistory({})
        ).catch(() => []));
        const history = deduplicateById(rawHistory).filter((h) => !isRecordDeleted(h));
        const historyById = new Map(history.map((h) => [normalizeText(h.id), h]));

        columns = [
            { key: 'id', label: 'Audit ID', pdfWeight: 1.0 },
            { key: 'patientName', label: 'Patient Name', pdfWeight: 1.2 },
            { key: 'patientPhone', label: 'Patient Phone', pdfWeight: 1.0 },
            { key: 'district', label: 'District', pdfWeight: 0.9 },
            { key: 'previousDoctorName', label: 'Previous Doctor', pdfWeight: 1.2 },
            { key: 'doctorName', label: 'Assigned Doctor', pdfWeight: 1.2 },
            { key: 'clinicName', label: 'Clinic', pdfWeight: 1.1 },
            { key: 'source', label: 'Source', pdfWeight: 1.0 },
            { key: 'assignedBy', label: 'Assigned By', pdfWeight: 1.0 },
            { key: 'reason', label: 'Reason', pdfWeight: 1.3 },
            { key: 'status', label: 'Status', pdfWeight: 0.9 },
            { key: 'createdAt', label: 'Assigned At', pdfWeight: 1.2 },
        ];

        rows = history
            .filter((h) => isWithinDateRange(toYmd(h.created_at || h.createdAt), filters.fromDate, filters.toDate))
            .filter((h) => matchesDoctorFilter(h.doctor_id || h.dentist_id))
            .filter((h) => {
                const doc = dentistById.get(normalizeText(h.doctor_id || h.dentist_id)) ||
                    dentistByUserId.get(normalizeText(h.doctor_id || h.dentist_id));
                return matchesClinicFilter(h.clinic_id || doc?.clinic_id, h.clinic_name || doc?.clinic_name);
            })
            .filter((h) => matchesStatusFilter(h.status || 'ASSIGNED', filters.status))
            .map((h) => {
                const pat = userById.get(normalizeText(h.patient_id));
                const doc = dentistById.get(normalizeText(h.doctor_id || h.dentist_id)) ||
                    dentistByUserId.get(normalizeText(h.doctor_id || h.dentist_id));
                const prevEntry = h.previous_assignment_id ? historyById.get(normalizeText(h.previous_assignment_id)) : null;
                const prevDoc = prevEntry
                    ? (dentistById.get(normalizeText(prevEntry.doctor_id || prevEntry.dentist_id)) ||
                        dentistByUserId.get(normalizeText(prevEntry.doctor_id || prevEntry.dentist_id)))
                    : null;
                const clinic = clinicById.get(normalizeText(h.clinic_id || doc?.clinic_id));
                return {
                    id: normalizeText(h.id),
                    patientName: normalizeText(pat?.name || h.patient_name || 'Patient'),
                    patientPhone: normalizeText(pat?.phone || h.patient_phone),
                    district: normalizeText(h.district_name || h.district || pat?.district || pat?.city || 'Unassigned / Review'),
                    previousDoctorName: (prevDoc || prevEntry?.doctor_name || h.previous_doctor_name)
                        ? formatDoctorName(prevDoc?.name || prevEntry?.doctor_name || h.previous_doctor_name)
                        : '—',
                    doctorName: formatDoctorName(doc?.name || h.doctor_name || h.dentist_name),
                    clinicName: normalizeText(h.clinic_name || clinic?.clinic_name || doc?.clinic_name),
                    source: normalizeText(h.assignment_source || 'ADMIN_ASSIGNED'),
                    assignedBy: normalizeText(h.assigned_by_name || h.assigned_by_role || 'Admin'),
                    reason: normalizeText(h.assignment_reason || h.reason),
                    status: normalizeText(h.status || 'ASSIGNED'),
                    createdAt: formatDateTimeIst(h.created_at || h.createdAt),
                };
            });
    }

    const resolvedDoctorLabel = filters.doctorId
        ? formatDoctorName(dentistById.get(filters.doctorId)?.name || dentistByUserId.get(filters.doctorId)?.name || filters.doctorId)
        : 'All';
    const resolvedClinicLabel = filters.clinicId
        ? normalizeText(clinicById.get(filters.clinicId)?.clinic_name || filters.clinicId)
        : 'All';

    return {
        ok: true,
        categoryDef,
        columns,
        rows,
        filterLabels: {
            dateRange: (filters.fromDate || filters.toDate)
                ? `${filters.fromDate || 'Beginning'} to ${filters.toDate || 'Present'}`
                : 'All Available Dates',
            statusFilter: filters.status || 'All',
            doctorFilter: resolvedDoctorLabel,
            clinicFilter: resolvedClinicLabel,
        },
        filterOptions: {
            categories: EXPORT_CATEGORIES,
            doctors: normalizedDoctorRoster.map((d) => ({
                id: normalizeText(d.id),
                name: formatDoctorName(d.name || userById.get(normalizeText(d.user_id))?.name),
                specialty: normalizeText(d.speciality || d.specialty),
            })),
            clinics: clinics.map((c) => ({
                id: normalizeText(c.id),
                name: normalizeText(c.clinic_name || c.name),
                city: normalizeText(c.city),
            })),
        },
    };
}

// ============================================================================
// GET /api/v1/admin/data-export/preview
// Returns matching record count, columns, and filter options (Main Admin only)
// ============================================================================
exports.getExportPreview = async (req, res) => {
    try {
        const authCheck = await authorizeDataExport(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({
                success: false,
                message: authCheck.message,
            });
        }

        const filters = parseFilters(req.query);
        const dataset = await buildExportDataset(filters);
        if (!dataset.ok) {
            return res.status(dataset.status).json({
                success: false,
                message: dataset.message,
            });
        }

        return res.status(200).json({
            success: true,
            category: dataset.categoryDef.key,
            categoryLabel: dataset.categoryDef.label,
            description: dataset.categoryDef.description,
            totalRecords: dataset.rows.length,
            columns: dataset.columns.map((c) => ({ key: c.key, label: c.label })),
            appliedFilters: dataset.filterLabels,
            filterOptions: dataset.filterOptions,
            generatedAt: formatDateTimeIst(new Date()),
        });
    } catch (error) {
        console.error('Admin Data Export Preview error:', error);
        return res.status(500).json({
            success: false,
            message: 'Failed to calculate export preview.',
        });
    }
};

// ============================================================================
// GET /api/v1/admin/data-export/download
// Downloads filtered dataset in .xlsx, .csv, or .pdf (Main Admin only)
// ============================================================================
exports.downloadExportFile = async (req, res) => {
    try {
        const authCheck = await authorizeDataExport(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({
                success: false,
                message: authCheck.message,
            });
        }

        const filters = parseFilters(req.query);
        if (!['xlsx', 'csv', 'pdf'].includes(filters.format)) {
            return res.status(400).json({
                success: false,
                message: `Unsupported export format "${filters.format}". Allowed formats: xlsx, csv, pdf.`,
            });
        }

        const dataset = await buildExportDataset(filters);
        if (!dataset.ok) {
            return res.status(dataset.status).json({
                success: false,
                message: dataset.message,
            });
        }

        const generatedAt = formatDateTimeIst(new Date());
        const stamp = normalizeDateToTimezoneYmd(new Date(), TIMEZONE).replace(/-/g, '') || 'export';
        const baseName = `gs_health_${dataset.categoryDef.key}_${stamp}`;
        const metadata = {
            title: `${dataset.categoryDef.label} Export Report`,
            category: dataset.categoryDef.key,
            categoryLabel: dataset.categoryDef.label,
            dateRange: dataset.filterLabels.dateRange,
            statusFilter: dataset.filterLabels.statusFilter,
            doctorFilter: dataset.filterLabels.doctorFilter,
            clinicFilter: dataset.filterLabels.clinicFilter,
            exportedBy: authCheck.callerName,
            generatedAt,
        };

        let buffer;
        let mimeType;
        let fileName;

        if (filters.format === 'xlsx') {
            buffer = buildXlsxBuffer({
                sheetName: dataset.categoryDef.label,
                columns: dataset.columns,
                rows: dataset.rows,
                metadata,
            });
            mimeType = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
            fileName = `${baseName}.xlsx`;
        } else if (filters.format === 'pdf') {
            buffer = buildPdfBuffer({
                title: `${dataset.categoryDef.label} Report`,
                columns: dataset.columns,
                rows: dataset.rows,
                metadata,
            });
            mimeType = 'application/pdf';
            fileName = `${baseName}.pdf`;
        } else {
            buffer = buildCsvBuffer({
                columns: dataset.columns,
                rows: dataset.rows,
            });
            mimeType = 'text/csv; charset=utf-8';
            fileName = `${baseName}.csv`;
        }

        res.setHeader('Content-Type', mimeType);
        res.setHeader('Content-Disposition', `attachment; filename="${fileName}"`);
        res.setHeader('X-Export-Record-Count', String(dataset.rows.length));
        res.setHeader('X-Export-Category', dataset.categoryDef.key);
        res.setHeader('X-Export-Filename', fileName);
        res.setHeader('Cache-Control', 'no-store');
        res.setHeader(
            'Access-Control-Expose-Headers',
            'Content-Disposition, X-Export-Record-Count, X-Export-Category, X-Export-Filename'
        );

        return res.status(200).send(buffer);
    } catch (error) {
        console.error('Admin Data Export Download error:', error);
        return res.status(500).json({
            success: false,
            message: 'Failed to generate export file.',
        });
    }
};

exports.EXPORT_CATEGORIES = EXPORT_CATEGORIES;


registerLazyModule("controllers/adminDataExportController", module.exports);
export default module.exports;
