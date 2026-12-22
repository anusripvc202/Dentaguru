// Auto-ported from backend/src/controllers/adminActivityCalendarController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../models/Schemas.js';
import __dep_1 from '../config/bookingRulesConfig.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../models/Schemas": return __dep_0;
    case "../config/bookingRulesConfig": return __dep_1;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/adminActivityCalendarController`);
  }
}

const {
    User,
    Dentist,
    Clinic,
    Appointment,
    AppointmentStatusHistory,
    Referral,
    PatientProblemRequest,
    PatientAssignmentHistory,
    AuditLog,
    SubAdminPermission,
    SubAdminDistrict,
} = require('../models/Schemas');
const {
    getNowPartsInTimezone,
    normalizeDateToTimezoneYmd,
    normalizeConsultationType,
} = require('../config/bookingRulesConfig');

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

const SUB_ADMIN_ROLES = new Set([
    'sub-admin',
    'subadmin',
    'sub_admin',
    'coordinator',
    'district_coordinator',
]);

function normalizeText(val) {
    return String(val || '').trim();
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

function formatTimeIst(rawValue) {
    if (!rawValue) return '';
    const d = new Date(rawValue);
    if (Number.isNaN(d.getTime())) return '';
    try {
        return new Intl.DateTimeFormat('en-US', {
            timeZone: TIMEZONE,
            hour: '2-digit',
            minute: '2-digit',
            hour12: true,
        }).format(d);
    } catch (_) {
        return d.toISOString().slice(11, 16);
    }
}

function formatDateTimeIst(rawValue) {
    if (!rawValue) return '';
    const ymd = normalizeDateToTimezoneYmd(rawValue, TIMEZONE);
    const t = formatTimeIst(rawValue);
    if (ymd && t) return `${ymd} ${t}`;
    return ymd || '';
}

function toYmd(rawValue) {
    if (!rawValue) return '';
    const s = String(rawValue).trim();
    if (/^\d{4}-\d{2}-\d{2}$/.test(s)) return s;
    const ymd = normalizeDateToTimezoneYmd(s, TIMEZONE);
    return /^\d{4}-\d{2}-\d{2}$/.test(ymd || '') ? ymd : '';
}

function classifyAppointmentStatus(appt) {
    const raw = normalizeText(appt?.status || 'PENDING').toUpperCase();
    const isCompleted = raw === 'COMPLETED' || Boolean(appt?.actual_end_at);
    const isCancelled = raw === 'CANCELLED' || raw === 'CANCELED' || raw === 'REJECTED' || raw === 'DECLINED';
    const isNoShow = raw === 'NO_SHOW' || raw === 'NOSHOW' || raw === 'NO-SHOW';
    const isInProgress = !isCompleted && !isCancelled && !isNoShow && (
        raw === 'IN_PROGRESS' || raw === 'IN PROGRESS' || raw === 'STARTED' || Boolean(appt?.actual_start_at)
    );
    const isPending = !isCompleted && !isCancelled && !isNoShow && !isInProgress;

    let statusCategory = 'Pending';
    let visitStatus = 'Scheduled (Not Yet Visited)';
    if (isCompleted) {
        statusCategory = 'Completed';
        visitStatus = 'Completed Visit';
    } else if (isInProgress) {
        statusCategory = 'Pending';
        visitStatus = 'In-Progress Visit';
    } else if (isCancelled) {
        statusCategory = 'Cancelled';
        visitStatus = 'Cancelled';
    } else if (isNoShow) {
        statusCategory = 'Cancelled';
        visitStatus = 'No Show';
    } else if (raw === 'CONFIRMED') {
        statusCategory = 'Pending';
        visitStatus = 'Confirmed Appointment';
    }

    return {
        rawStatus: raw || 'PENDING',
        statusCategory,
        visitStatus,
        isCompleted,
        isPending,
        isCancelled: isCancelled || isNoShow,
        isInProgress,
        isActualVisit: isCompleted || isInProgress,
    };
}

function classifyReferralStatus(rawStatus) {
    const lower = normalizeText(rawStatus || 'Pending').toLowerCase();
    if (lower === 'completed' || lower === 'done') return 'Completed';
    if (lower === 'accepted' || lower === 'approved' || lower === 'confirmed') return 'Accepted';
    if (lower === 'rejected' || lower === 'declined' || lower === 'cancelled' || lower === 'canceled') return 'Rejected';
    if (lower === 'contacted') return 'Contacted';
    return 'Pending';
}

function deduplicateRows(rows = []) {
    const seen = new Set();
    const out = [];
    for (const row of (rows || [])) {
        if (!row) continue;
        const id = normalizeText(row.id);
        if (id) {
            if (seen.has(id)) continue;
            seen.add(id);
        }
        out.push(row);
    }
    return out;
}

async function authorizeActivityCalendar(req) {
    if (!req.user || !req.user.id) {
        return {
            ok: false,
            status: 401,
            message: 'Authentication required to access Admin Activity Calendar.',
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

    if (MAIN_ADMIN_ROLES.has(roleLower)) {
        return {
            ok: true,
            isMainAdmin: true,
            isSubAdmin: false,
            callerId,
            allowedDistrictKeys: null,
        };
    }

    if (SUB_ADMIN_ROLES.has(roleLower)) {
        const perms = await SubAdminPermission.getPermissionsForUser(callerId).catch(() => []);
        const upperPerms = new Set((perms || []).map((p) => normalizeText(p).toUpperCase()));
        const allowed =
            upperPerms.size === 0 ||
            upperPerms.has('ALL') ||
            upperPerms.has('REPORT_VIEW') ||
            upperPerms.has('PATIENT_VIEW') ||
            upperPerms.has('APPOINTMENT_VIEW') ||
            upperPerms.has('REFERRAL_VIEW') ||
            upperPerms.has('ASSIGNMENT_VIEW');

        if (!allowed) {
            return {
                ok: false,
                status: 403,
                message: 'Access Denied: Missing permission to view Admin Activity Calendar.',
            };
        }

        const districts = await SubAdminDistrict.getDistrictsForSubAdmin(callerId).catch(() => []);
        const districtKeys = new Set();
        for (const d of (districts || [])) {
            const id = normalizeText(d?.district_id || d?.id).toLowerCase();
            const name = normalizeText(d?.district_name || d?.name || d?.districts?.name).toLowerCase();
            if (id) districtKeys.add(id);
            if (name) districtKeys.add(name);
        }

        return {
            ok: true,
            isMainAdmin: false,
            isSubAdmin: true,
            callerId,
            allowedDistrictKeys: districtKeys,
        };
    }

    return {
        ok: false,
        status: 403,
        message: 'Access Denied: Only authorized Admin accounts can access Activity Calendar.',
    };
}

function matchesSubAdminDistrict(record, allowedDistrictKeys) {
    if (!allowedDistrictKeys) return true; // Main Admin
    if (allowedDistrictKeys.size === 0) return false;
    const candidates = [
        record?.district_id,
        record?.districtId,
        record?.district,
        record?.city,
        record?.patient_district,
        record?.preferred_location,
        record?.location,
    ]
        .map((v) => normalizeText(v).toLowerCase())
        .filter(Boolean);
    return candidates.some((c) => allowedDistrictKeys.has(c));
}

function getSafeUserRole(u) {
    return normalizeText(u?.role).toLowerCase();
}

function isPatientUser(u) {
    const r = getSafeUserRole(u);
    return r === 'patient' || r === 'user' || r === '';
}

function isDoctorUser(u) {
    const r = getSafeUserRole(u);
    return r === 'doctor' || r === 'dentist';
}

function isClinicUser(u) {
    const r = getSafeUserRole(u);
    return r === 'clinic' || r === 'clinic_admin' || r === 'clinic_manager';
}

async function loadPlatformDatasets(allowedDistrictKeys) {
    const fetchAssignments = () => {
        if (typeof PatientAssignmentHistory.find === 'function') {
            return PatientAssignmentHistory.find({}).catch(() => []);
        }
        if (typeof PatientAssignmentHistory.getHistory === 'function') {
            return PatientAssignmentHistory.getHistory({}).catch(() => []);
        }
        return Promise.resolve([]);
    };

    const [
        rawUsers,
        rawDentists,
        rawClinics,
        rawAppointments,
        rawReferrals,
        rawProblemRequests,
        rawAssignments,
        rawAuditLogs,
    ] = await Promise.all([
        User.find({}).catch(() => []),
        Dentist.find({}).catch(() => []),
        Clinic.find({}).catch(() => []),
        Appointment.find({}).catch(() => []),
        Referral.find({}).catch(() => []),
        PatientProblemRequest.find({}).catch(() => []),
        fetchAssignments(),
        AuditLog.find({}).catch(() => []),
    ]);

    const users = deduplicateRows(rawUsers);
    const dentists = deduplicateRows(rawDentists);
    const clinics = deduplicateRows(rawClinics);
    const appointments = deduplicateRows(rawAppointments);
    const referrals = deduplicateRows(rawReferrals);
    const problemRequests = deduplicateRows(rawProblemRequests);
    const assignments = deduplicateRows(rawAssignments);

    let rawStatusHistory = [];
    if (typeof AppointmentStatusHistory.find === 'function') {
        rawStatusHistory = await AppointmentStatusHistory.find({}).catch(() => []);
    } else if (typeof AppointmentStatusHistory.getByAppointmentIds === 'function') {
        const apptIds = appointments.map((a) => normalizeText(a.id)).filter(Boolean);
        if (apptIds.length > 0) {
            const histRes = await AppointmentStatusHistory.getByAppointmentIds(apptIds).catch(() => ({ rows: [] }));
            rawStatusHistory = Array.isArray(histRes)
                ? histRes
                : (Array.isArray(histRes?.rows) ? histRes.rows : []);
        }
    }
    const statusHistory = deduplicateRows(rawStatusHistory);
    const auditLogs = deduplicateRows(rawAuditLogs);

    const userById = new Map();
    for (const u of users) {
        if (u?.id) userById.set(normalizeText(u.id), u);
    }

    const dentistById = new Map();
    const dentistByUserId = new Map();
    for (const d of dentists) {
        if (d?.id) dentistById.set(normalizeText(d.id), d);
        if (d?.user_id) dentistByUserId.set(normalizeText(d.user_id), d);
    }

    const clinicById = new Map();
    const clinicByUserId = new Map();
    for (const c of clinics) {
        if (c?.id) clinicById.set(normalizeText(c.id), c);
        if (c?.user_id) clinicByUserId.set(normalizeText(c.user_id), c);
    }

    // Apply Sub-Admin district scoping if restricted
    const scopedUsers = allowedDistrictKeys
        ? users.filter((u) => matchesSubAdminDistrict(u, allowedDistrictKeys))
        : users;
    const scopedDentists = allowedDistrictKeys
        ? dentists.filter((d) => matchesSubAdminDistrict(d, allowedDistrictKeys) || matchesSubAdminDistrict(userById.get(normalizeText(d.user_id)), allowedDistrictKeys))
        : dentists;
    const scopedClinics = allowedDistrictKeys
        ? clinics.filter((c) => matchesSubAdminDistrict(c, allowedDistrictKeys) || matchesSubAdminDistrict(userById.get(normalizeText(c.user_id)), allowedDistrictKeys))
        : clinics;
    const scopedAppointments = allowedDistrictKeys
        ? appointments.filter((a) => {
            const p = userById.get(normalizeText(a.patient_id));
            const c = clinicById.get(normalizeText(a.clinic_id));
            return matchesSubAdminDistrict(a, allowedDistrictKeys) || matchesSubAdminDistrict(p, allowedDistrictKeys) || matchesSubAdminDistrict(c, allowedDistrictKeys);
        })
        : appointments;
    const scopedReferrals = allowedDistrictKeys
        ? referrals.filter((r) => {
            const referredId = r.referred_patient_id || r.referred_user_id || r.patient_id;
            const referrerId = r.referrer_patient_id || r.referrer_id;
            const referredUser = referredId ? userById.get(normalizeText(referredId)) : null;
            const referrerUser = referrerId ? userById.get(normalizeText(referrerId)) : null;
            const referralLocPayload = {
                district_id: referredUser?.district_id || r.patient_district_id || r.referred_patient_district_id || r.district_id || null,
                district: referredUser?.district || r.referred_patient_district || r.district || null,
                city: referredUser?.city || r.referred_patient_city || r.city || null,
                state: referredUser?.state || r.referred_patient_state || r.state || null,
            };
            const isPatientReferrer = referrerUser && String(referrerUser.role || '').trim().toLowerCase() === 'patient';
            return matchesSubAdminDistrict(referralLocPayload, allowedDistrictKeys) ||
                matchesSubAdminDistrict(referredUser, allowedDistrictKeys) ||
                (isPatientReferrer && matchesSubAdminDistrict(referrerUser, allowedDistrictKeys));
        })
        : referrals;
    const scopedProblemRequests = allowedDistrictKeys
        ? problemRequests.filter((pr) => {
            const p = userById.get(normalizeText(pr.patient_id));
            return matchesSubAdminDistrict(pr, allowedDistrictKeys) || matchesSubAdminDistrict(p, allowedDistrictKeys);
        })
        : problemRequests;
    const scopedAssignments = allowedDistrictKeys
        ? assignments.filter((asgn) => matchesSubAdminDistrict(asgn, allowedDistrictKeys))
        : assignments;
    const scopedAppointmentIds = new Set(scopedAppointments.map((a) => normalizeText(a.id)).filter(Boolean));
    const scopedStatusHistory = allowedDistrictKeys
        ? statusHistory.filter((h) => scopedAppointmentIds.has(normalizeText(h.appointment_id)))
        : statusHistory;
    const scopedAuditLogs = allowedDistrictKeys ? [] : auditLogs;

    return {
        users: scopedUsers,
        dentists: scopedDentists,
        clinics: scopedClinics,
        appointments: scopedAppointments,
        referrals: scopedReferrals,
        problemRequests: scopedProblemRequests,
        assignments: scopedAssignments,
        statusHistory: scopedStatusHistory,
        auditLogs: scopedAuditLogs,
        lookups: { userById, dentistById, dentistByUserId, clinicById, clinicByUserId },
    };
}

function buildMonthlySummaryMap(datasets, selectedMonth) {
    const days = {};
    const ensureDay = (ymd) => {
        if (!ymd || !ymd.startsWith(`${selectedMonth}-`)) return null;
        if (!days[ymd]) {
            days[ymd] = {
                date: ymd,
                totalActivities: 0,
                referralsCount: 0,
                appointmentsCount: 0,
                completedVisitsCount: 0,
                patientRegistrationsCount: 0,
                doctorRegistrationsCount: 0,
                clinicRegistrationsCount: 0,
                problemRequestsCount: 0,
                otherEventsCount: 0,
                hasActivity: false,
            };
        }
        return days[ymd];
    };

    for (const r of datasets.referrals) {
        const bucket = ensureDay(toYmd(r.created_at || r.createdAt));
        if (bucket) {
            bucket.referralsCount++;
            bucket.totalActivities++;
            bucket.hasActivity = true;
        }
    }

    for (const a of datasets.appointments) {
        const ymd = toYmd(a.date || a.appointment_date || a.created_at || a.createdAt);
        const bucket = ensureDay(ymd);
        if (bucket) {
            const cls = classifyAppointmentStatus(a);
            bucket.appointmentsCount++;
            if (cls.isCompleted) bucket.completedVisitsCount++;
            bucket.totalActivities++;
            bucket.hasActivity = true;
        }
    }

    for (const u of datasets.users) {
        const ymd = toYmd(u.created_at || u.createdAt);
        const bucket = ensureDay(ymd);
        if (!bucket) continue;
        if (isPatientUser(u)) {
            bucket.patientRegistrationsCount++;
            bucket.totalActivities++;
            bucket.hasActivity = true;
        }
    }

    for (const d of datasets.dentists) {
        const ymd = toYmd(d.created_at || d.createdAt);
        const bucket = ensureDay(ymd);
        if (bucket) {
            bucket.doctorRegistrationsCount++;
            bucket.totalActivities++;
            bucket.hasActivity = true;
        }
    }

    for (const c of datasets.clinics) {
        const ymd = toYmd(c.created_at || c.createdAt);
        const bucket = ensureDay(ymd);
        if (bucket) {
            bucket.clinicRegistrationsCount++;
            bucket.totalActivities++;
            bucket.hasActivity = true;
        }
    }

    for (const pr of datasets.problemRequests) {
        const ymd = toYmd(pr.created_at || pr.createdAt);
        const bucket = ensureDay(ymd);
        if (bucket) {
            bucket.problemRequestsCount++;
            bucket.totalActivities++;
            bucket.hasActivity = true;
        }
    }

    for (const asgn of datasets.assignments) {
        const ymd = toYmd(asgn.created_at || asgn.assigned_at);
        const bucket = ensureDay(ymd);
        if (bucket) {
            bucket.otherEventsCount++;
            bucket.totalActivities++;
            bucket.hasActivity = true;
        }
    }

    for (const sh of datasets.statusHistory) {
        const ymd = toYmd(sh.created_at || sh.changed_at);
        const bucket = ensureDay(ymd);
        if (bucket) {
            bucket.otherEventsCount++;
            bucket.totalActivities++;
            bucket.hasActivity = true;
        }
    }

    for (const log of datasets.auditLogs) {
        const ymd = toYmd(log.created_at || log.timestamp);
        const bucket = ensureDay(ymd);
        if (bucket) {
            bucket.otherEventsCount++;
            bucket.totalActivities++;
            bucket.hasActivity = true;
        }
    }

    const totals = Object.values(days).reduce(
        (acc, d) => {
            acc.activeDays += d.hasActivity ? 1 : 0;
            acc.totalActivities += d.totalActivities;
            acc.referrals += d.referralsCount;
            acc.appointments += d.appointmentsCount;
            acc.completedVisits += d.completedVisitsCount;
            acc.registrations += d.patientRegistrationsCount + d.doctorRegistrationsCount + d.clinicRegistrationsCount;
            acc.otherEvents += d.problemRequestsCount + d.otherEventsCount;
            return acc;
        },
        { activeDays: 0, totalActivities: 0, referrals: 0, appointments: 0, completedVisits: 0, registrations: 0, otherEvents: 0 }
    );

    return { days, totals };
}

function buildDayDetail(datasets, selectedDate, { search = '', statusFilter = '' } = {}) {
    const { userById, dentistById, dentistByUserId, clinicById } = datasets.lookups;
    const q = normalizeText(search).toLowerCase();
    const st = normalizeText(statusFilter).toLowerCase();
    const hasStatusFilter = Boolean(st && st !== 'all');

    const matchesSearch = (...fields) => {
        if (!q) return true;
        return fields.some((f) => normalizeText(f).toLowerCase().includes(q));
    };

    const resolveDoctor = (docId, fallbackName = '') => {
        const cleanId = normalizeText(docId);
        const doc = dentistById.get(cleanId) || dentistByUserId.get(cleanId) || null;
        const linkedUser = doc?.user_id ? userById.get(normalizeText(doc.user_id)) : null;
        const linkedClinic = doc?.clinic_id ? clinicById.get(normalizeText(doc.clinic_id)) : null;
        return {
            id: normalizeText(doc?.id || cleanId),
            userId: normalizeText(doc?.user_id || ''),
            name: formatDoctorName(doc?.name || linkedUser?.name || fallbackName),
            specialty: normalizeText(doc?.speciality || doc?.specialty || ''),
            qualification: normalizeText(doc?.qualifications || doc?.qualification || ''),
            clinicId: normalizeText(doc?.clinic_id || linkedClinic?.id || ''),
            clinicName: normalizeText(doc?.clinic_name || linkedClinic?.clinic_name || linkedClinic?.name || ''),
            clinicPhone: normalizeText(doc?.clinic_phone || linkedClinic?.phone || ''),
        };
    };

    const resolvePatient = (patientId, fallbackName = '', fallbackPhone = '') => {
        const cleanId = normalizeText(patientId);
        const u = userById.get(cleanId) || null;
        return {
            id: cleanId || normalizeText(u?.id),
            name: normalizeText(u?.name || fallbackName || 'Patient'),
            phone: normalizeText(u?.phone || fallbackPhone || ''),
            email: normalizeText(u?.email || ''),
            city: normalizeText(u?.city || u?.district || ''),
            state: normalizeText(u?.state || ''),
            status: normalizeText(u?.status || 'ACTIVE'),
        };
    };

    // ------------------------------------------------------------------------
    // A. REFERRALS ON SELECTED DATE (strictly referral creation timestamps)
    // ------------------------------------------------------------------------
    const allDayReferrals = datasets.referrals
        .filter((r) => toYmd(r.created_at || r.createdAt) === selectedDate)
        .map((r) => {
            const pat = resolvePatient(
                r.referred_patient_id || r.referred_user_id || r.patient_id,
                r.referred_patient_name || r.patient_name || r.friend_name,
                r.referred_patient_mobile || r.patient_phone || r.friend_phone
            );
            const doc = resolveDoctor(r.doctor_id || r.dentist_id || r.assigned_doctor_id, r.doctor_name || r.dentist_name);
            const resolvedReferrerId = normalizeText(r.referrer_patient_id || r.referrer_id || r.referred_by_id || r.created_by);
            const referrerUser = userById.get(resolvedReferrerId);
            const referredByName = normalizeText(r.referred_by_name || r.referrer_name || referrerUser?.name || 'System / User');
            const referredByRole = normalizeText(r.referred_by_role || r.referrer_role || referrerUser?.role || '');
            const resolvedClinicId = normalizeText(r.clinic_id || doc.clinicId);
            const clinic = clinicById.get(resolvedClinicId);
            const normStatus = classifyReferralStatus(r.status);
            return {
                id: normalizeText(r.id),
                referralCode: normalizeText(r.referral_code || r.code || (r.id ? `REF-${String(r.id).slice(0, 8).toUpperCase()}` : '')),
                patientId: pat.id,
                patientName: pat.name,
                patientPhone: pat.phone,
                referredById: resolvedReferrerId,
                referredByName,
                referredByRole,
                assignedDoctorId: doc.id,
                assignedDoctorName: doc.name,
                clinicId: resolvedClinicId,
                clinicName: normalizeText(r.clinic_name || clinic?.clinic_name || doc.clinicName),
                specialty: normalizeText(r.specialty || r.speciality || doc.specialty),
                status: normStatus,
                rawStatus: normalizeText(r.status || 'Pending'),
                notes: normalizeText(r.clinical_complaint || r.notes || r.reason || r.problem_description || ''),
                createdAt: r.created_at || r.createdAt || null,
                createdTime: formatTimeIst(r.created_at || r.createdAt),
                createdDateTime: formatDateTimeIst(r.created_at || r.createdAt),
            };
        });

    const filteredReferrals = allDayReferrals.filter((r) => {
        if (hasStatusFilter && r.status.toLowerCase() !== st && r.rawStatus.toLowerCase() !== st) return false;
        return matchesSearch(r.id, r.referralCode, r.patientName, r.patientPhone, r.referredByName, r.assignedDoctorName, r.clinicName, r.status);
    });

    // ------------------------------------------------------------------------
    // D. APPOINTMENTS & VISITS ON SELECTED DATE (explicitly distinguishing visits)
    // ------------------------------------------------------------------------
    const allDayAppointments = datasets.appointments
        .filter((a) => toYmd(a.date || a.appointment_date || a.created_at || a.createdAt) === selectedDate)
        .map((a) => {
            const pat = resolvePatient(a.patient_id, a.patient_name || a.patientName, a.patient_phone || a.patientPhone);
            const doc = resolveDoctor(a.dentist_id || a.doctor_id, a.doctor_name || a.dentist_name);
            const clinic = clinicById.get(normalizeText(a.clinic_id || doc.clinicId));
            const cls = classifyAppointmentStatus(a);
            return {
                id: normalizeText(a.id),
                patientId: pat.id,
                patientName: pat.name,
                patientPhone: pat.phone,
                doctorId: doc.id,
                doctorName: doc.name,
                doctorSpecialty: doc.specialty,
                clinicId: normalizeText(a.clinic_id || doc.clinicId),
                clinicName: normalizeText(a.clinic_name || clinic?.clinic_name || doc.clinicName),
                date: toYmd(a.date || a.appointment_date || selectedDate) || selectedDate,
                timeSlot: normalizeText(a.time_slot || a.timeSlot || a.time || ''),
                consultationType: normalizeConsultationType(a.consultation_type || a.consultationMode || a.treatment || 'In-Person'),
                treatment: normalizeText(a.treatment || a.reason || a.problem_category || ''),
                status: cls.rawStatus,
                statusCategory: cls.statusCategory,
                visitStatus: cls.visitStatus,
                isCompletedVisit: cls.isCompleted,
                isActualVisit: cls.isActualVisit,
                actualStartAt: a.actual_start_at || null,
                actualEndAt: a.actual_end_at || null,
                createdAt: a.created_at || a.createdAt || null,
                createdTime: formatTimeIst(a.created_at || a.createdAt),
            };
        });

    const filteredAppointments = allDayAppointments.filter((a) => {
        if (hasStatusFilter) {
            const matchSt =
                a.status.toLowerCase() === st ||
                a.statusCategory.toLowerCase() === st ||
                (st === 'completed_visit' && a.isCompletedVisit);
            if (!matchSt) return false;
        }
        return matchesSearch(a.id, a.patientName, a.patientPhone, a.doctorName, a.clinicName, a.treatment, a.status, a.visitStatus);
    });

    const appointmentTotals = {
        scheduled: allDayAppointments.length,
        completed: allDayAppointments.filter((a) => a.statusCategory === 'Completed').length,
        pending: allDayAppointments.filter((a) => a.statusCategory === 'Pending').length,
        cancelled: allDayAppointments.filter((a) => a.statusCategory === 'Cancelled').length,
        completedVisits: allDayAppointments.filter((a) => a.isCompletedVisit).length,
    };

    // ------------------------------------------------------------------------
    // B. PATIENT OVERVIEW ON SELECTED DATE
    // ------------------------------------------------------------------------
    const registeredPatients = datasets.users
        .filter((u) => isPatientUser(u) && toYmd(u.created_at || u.createdAt) === selectedDate)
        .map((u) => ({
            id: normalizeText(u.id),
            name: normalizeText(u.name || 'Patient'),
            phone: normalizeText(u.phone || ''),
            email: normalizeText(u.email || ''),
            city: normalizeText(u.city || u.district || ''),
            state: normalizeText(u.state || ''),
            status: normalizeText(u.status || 'ACTIVE'),
            registeredAt: u.created_at || u.createdAt || null,
            registeredTime: formatTimeIst(u.created_at || u.createdAt),
        }))
        .filter((p) => {
            if (hasStatusFilter && p.status.toLowerCase() !== st) return false;
            return matchesSearch(p.id, p.name, p.phone, p.email, p.city, p.status);
        });

    // Build unified patient activity cards (registrations, referrals, visits/appointments)
    const patientActivityMap = new Map();
    const ensurePatientEntry = (patId, name, phone, city = '') => {
        const key = normalizeText(patId) || `name:${normalizeText(name).toLowerCase()}|${normalizeText(phone)}`;
        if (!patientActivityMap.has(key)) {
            patientActivityMap.set(key, {
                patientId: normalizeText(patId),
                name: normalizeText(name || 'Patient'),
                phone: normalizeText(phone),
                city: normalizeText(city),
                registeredOnDate: false,
                registeredTime: '',
                referralsCount: 0,
                appointmentsCount: 0,
                completedVisitsCount: 0,
                visitDoctors: [],
                latestVisitStatus: 'No Visit Recorded',
            });
        }
        return patientActivityMap.get(key);
    };

    for (const p of registeredPatients) {
        const entry = ensurePatientEntry(p.id, p.name, p.phone, p.city);
        entry.registeredOnDate = true;
        entry.registeredTime = p.registeredTime;
    }

    for (const r of filteredReferrals) {
        const entry = ensurePatientEntry(r.patientId, r.patientName, r.patientPhone);
        entry.referralsCount++;
    }

    for (const a of filteredAppointments) {
        const entry = ensurePatientEntry(a.patientId, a.patientName, a.patientPhone);
        entry.appointmentsCount++;
        if (a.isCompletedVisit) {
            entry.completedVisitsCount++;
            entry.latestVisitStatus = 'Completed Visit';
        } else if (entry.latestVisitStatus === 'No Visit Recorded') {
            entry.latestVisitStatus = a.visitStatus;
        }
        if (a.doctorName && a.doctorName !== 'Unassigned' && !entry.visitDoctors.includes(a.doctorName)) {
            entry.visitDoctors.push(a.doctorName);
        }
    }

    const patientActivities = Array.from(patientActivityMap.values());

    // ------------------------------------------------------------------------
    // C. DOCTOR OVERVIEW ON SELECTED DATE
    // ------------------------------------------------------------------------
    const doctorActivityMap = new Map();
    const ensureDoctorEntry = (docId, fallbackName = '') => {
        const resolved = resolveDoctor(docId, fallbackName);
        const key = resolved.id || `doc:${resolved.name.toLowerCase()}`;
        if (!doctorActivityMap.has(key)) {
            doctorActivityMap.set(key, {
                doctorId: resolved.id,
                userId: resolved.userId,
                name: resolved.name,
                specialty: resolved.specialty,
                qualification: resolved.qualification,
                clinicName: resolved.clinicName,
                clinicPhone: resolved.clinicPhone,
                referralsReceivedCount: 0,
                appointmentsCount: 0,
                completedVisitsCount: 0,
                pendingAppointmentsCount: 0,
                cancelledAppointmentsCount: 0,
                assignedPatients: [],
                appointments: [],
            });
        }
        return doctorActivityMap.get(key);
    };

    for (const r of filteredReferrals) {
        if (!r.assignedDoctorId && r.assignedDoctorName === 'Unassigned') continue;
        const dEntry = ensureDoctorEntry(r.assignedDoctorId, r.assignedDoctorName);
        dEntry.referralsReceivedCount++;
        if (r.patientName && !dEntry.assignedPatients.some((p) => p.patientId === r.patientId && p.name === r.patientName)) {
            dEntry.assignedPatients.push({
                patientId: r.patientId,
                name: r.patientName,
                source: 'Referral',
                status: r.status,
            });
        }
    }

    for (const a of filteredAppointments) {
        if (!a.doctorId && a.doctorName === 'Unassigned') continue;
        const dEntry = ensureDoctorEntry(a.doctorId, a.doctorName);
        dEntry.appointmentsCount++;
        if (a.isCompletedVisit) dEntry.completedVisitsCount++;
        else if (a.statusCategory === 'Cancelled') dEntry.cancelledAppointmentsCount++;
        else dEntry.pendingAppointmentsCount++;
        if (a.patientName && !dEntry.assignedPatients.some((p) => p.patientId === a.patientId && p.name === a.patientName)) {
            dEntry.assignedPatients.push({
                patientId: a.patientId,
                name: a.patientName,
                source: 'Appointment',
                status: a.visitStatus,
            });
        }
        dEntry.appointments.push({
            id: a.id,
            patientId: a.patientId,
            patientName: a.patientName,
            timeSlot: a.timeSlot,
            consultationType: a.consultationType,
            status: a.status,
            visitStatus: a.visitStatus,
        });
    }

    const doctorActivities = Array.from(doctorActivityMap.values())
        .sort((a, b) => (b.appointmentsCount + b.referralsReceivedCount) - (a.appointmentsCount + a.referralsReceivedCount));

    // ------------------------------------------------------------------------
    // E. OTHER APPLICATION ACTIVITIES (Registrations, Problems, Assignments, Audits)
    // ------------------------------------------------------------------------
    const otherActivities = [];

    for (const p of registeredPatients) {
        otherActivities.push({
            id: `pat-reg-${p.id}`,
            eventType: 'PATIENT_REGISTERED',
            category: 'Registration',
            title: `Patient Registered: ${p.name}`,
            description: [p.phone, p.city, p.state].filter(Boolean).join(' • ') || 'New patient registration',
            entityId: p.id,
            entityType: 'patient',
            status: p.status,
            timestamp: p.registeredAt,
            timeDisplay: p.registeredTime,
        });
    }

    const registeredDoctors = datasets.dentists.filter((d) => toYmd(d.created_at || d.createdAt) === selectedDate);
    for (const d of registeredDoctors) {
        const docName = formatDoctorName(d.name);
        const docStatus = normalizeText(d.verification_status || d.status || 'PENDING_VERIFICATION');
        if (hasStatusFilter && docStatus.toLowerCase() !== st) continue;
        if (!matchesSearch(d.id, docName, d.speciality, d.clinic_name, docStatus)) continue;
        otherActivities.push({
            id: `doc-reg-${d.id}`,
            eventType: 'DOCTOR_REGISTERED',
            category: 'Registration',
            title: `Doctor Registered: ${docName}`,
            description: [d.speciality || d.specialty, d.clinic_name, d.city].filter(Boolean).join(' • ') || 'New doctor registration',
            entityId: normalizeText(d.id),
            entityType: 'doctor',
            status: docStatus,
            timestamp: d.created_at || d.createdAt || null,
            timeDisplay: formatTimeIst(d.created_at || d.createdAt),
        });
    }

    const registeredClinics = datasets.clinics.filter((c) => toYmd(c.created_at || c.createdAt) === selectedDate);
    for (const c of registeredClinics) {
        const cName = normalizeText(c.clinic_name || c.name || 'Clinic');
        const cStatus = normalizeText(c.verification_status || c.status || 'PENDING_VERIFICATION');
        if (hasStatusFilter && cStatus.toLowerCase() !== st) continue;
        if (!matchesSearch(c.id, cName, c.city, c.district, cStatus)) continue;
        otherActivities.push({
            id: `cln-reg-${c.id}`,
            eventType: 'CLINIC_REGISTERED',
            category: 'Registration',
            title: `Clinic Registered: ${cName}`,
            description: [c.city, c.district, c.state].filter(Boolean).join(', ') || 'New clinic registration',
            entityId: normalizeText(c.id),
            entityType: 'clinic',
            status: cStatus,
            timestamp: c.created_at || c.createdAt || null,
            timeDisplay: formatTimeIst(c.created_at || c.createdAt),
        });
    }

    const dayProblems = datasets.problemRequests.filter((pr) => toYmd(pr.created_at || pr.createdAt) === selectedDate);
    for (const pr of dayProblems) {
        const pat = resolvePatient(pr.patient_id, pr.patient_name, pr.patient_phone);
        const prStatus = normalizeText(pr.status || 'PENDING_ADMIN_REVIEW');
        if (hasStatusFilter && prStatus.toLowerCase() !== st) continue;
        if (!matchesSearch(pr.id, pat.name, pr.problem_category, pr.specialty, prStatus)) continue;
        otherActivities.push({
            id: `prob-${pr.id}`,
            eventType: 'PROBLEM_REQUEST_SUBMITTED',
            category: 'Symptom Request',
            title: `Symptom Request: ${pat.name}`,
            description: [pr.problem_category || pr.specialty, pr.severity ? `Severity: ${pr.severity}` : ''].filter(Boolean).join(' • '),
            entityId: pat.id || normalizeText(pr.id),
            entityType: pat.id ? 'patient' : 'problem_request',
            status: prStatus,
            timestamp: pr.created_at || pr.createdAt || null,
            timeDisplay: formatTimeIst(pr.created_at || pr.createdAt),
        });
    }

    const dayAssignments = datasets.assignments.filter((asgn) => toYmd(asgn.created_at || asgn.assigned_at) === selectedDate);
    for (const asgn of dayAssignments) {
        const pat = resolvePatient(asgn.patient_id, asgn.patient_name);
        const doc = resolveDoctor(asgn.dentist_id || asgn.doctor_id, asgn.doctor_name);
        const asgnStatus = normalizeText(asgn.status || 'ASSIGNED');
        if (hasStatusFilter && asgnStatus.toLowerCase() !== st) continue;
        if (!matchesSearch(asgn.id, pat.name, doc.name, asgn.assignment_source, asgnStatus)) continue;
        otherActivities.push({
            id: `asgn-${asgn.id}`,
            eventType: 'DOCTOR_ASSIGNED',
            category: 'Assignment',
            title: `Doctor Assignment: ${pat.name} -> ${doc.name}`,
            description: normalizeText(asgn.notes || asgn.assignment_source || 'Specialist assigned'),
            entityId: pat.id,
            entityType: 'patient',
            status: asgnStatus,
            timestamp: asgn.created_at || asgn.assigned_at || null,
            timeDisplay: formatTimeIst(asgn.created_at || asgn.assigned_at),
        });
    }

    const dayStatusChanges = datasets.statusHistory.filter((sh) => toYmd(sh.created_at || sh.changed_at) === selectedDate);
    for (const sh of dayStatusChanges) {
        const toStatus = normalizeText(sh.new_status || sh.to_status || sh.status || 'UPDATED');
        const fromStatus = normalizeText(sh.previous_status || sh.from_status || '');
        if (hasStatusFilter && toStatus.toLowerCase() !== st) continue;
        if (!matchesSearch(sh.appointment_id, fromStatus, toStatus, sh.reason, sh.notes)) continue;
        otherActivities.push({
            id: `sh-${sh.id || sh.appointment_id}-${toStatus}`,
            eventType: 'APPOINTMENT_STATUS_UPDATED',
            category: 'Status Update',
            title: `Appointment Status: ${fromStatus ? `${fromStatus} -> ` : ''}${toStatus}`,
            description: normalizeText(sh.reason || sh.notes || `Appointment ${normalizeText(sh.appointment_id).slice(0, 8)}`),
            entityId: normalizeText(sh.appointment_id),
            entityType: 'appointment',
            status: toStatus,
            timestamp: sh.created_at || sh.changed_at || null,
            timeDisplay: formatTimeIst(sh.created_at || sh.changed_at),
        });
    }

    const dayAudits = datasets.auditLogs.filter((log) => toYmd(log.created_at || log.timestamp) === selectedDate);
    for (const log of dayAudits) {
        const action = normalizeText(log.action || log.event_type || 'AUDIT_EVENT');
        const resolvedEntityType = normalizeText(log.target_resource || log.entity_type || 'audit');
        let resolvedDetailsText = '';
        let resolvedEntityId = normalizeText(log.entity_id || '');
        if (typeof log.details === 'string') {
            resolvedDetailsText = log.details.trim();
        } else if (log.details && typeof log.details === 'object') {
            resolvedEntityId = resolvedEntityId || normalizeText(log.details.entityId || log.details.targetId || log.details.id || '');
            resolvedDetailsText = normalizeText(log.details.summary || log.details.message || log.details.reason || '');
            if (!resolvedDetailsText) {
                try { resolvedDetailsText = JSON.stringify(log.details).slice(0, 200); } catch (_) { }
            }
        }
        if (hasStatusFilter && action.toLowerCase() !== st) continue;
        if (!matchesSearch(log.id, action, resolvedDetailsText, resolvedEntityType)) continue;
        otherActivities.push({
            id: `audit-${log.id}`,
            eventType: 'AUDIT_EVENT',
            category: 'Audit Log',
            title: action.replace(/_/g, ' '),
            description: resolvedDetailsText || resolvedEntityType || 'System audit record',
            entityId: resolvedEntityId || normalizeText(log.id),
            entityType: resolvedEntityType,
            status: 'RECORDED',
            timestamp: log.created_at || log.timestamp || null,
            timeDisplay: formatTimeIst(log.created_at || log.timestamp),
        });
    }

    otherActivities.sort((a, b) => {
        const ta = a.timestamp ? new Date(a.timestamp).getTime() : 0;
        const tb = b.timestamp ? new Date(b.timestamp).getTime() : 0;
        return tb - ta;
    });

    const summary = {
        date: selectedDate,
        totalActivities:
            filteredReferrals.length +
            filteredAppointments.length +
            otherActivities.length,
        referralsTotal: filteredReferrals.length,
        patientsRegistered: registeredPatients.length,
        patientsWithActivity: patientActivities.length,
        patientsVisited: patientActivities.filter((p) => p.completedVisitsCount > 0).length,
        doctorsActiveCount: doctorActivities.length,
        doctorsReceivingReferrals: doctorActivities.filter((d) => d.referralsReceivedCount > 0).length,
        appointmentsTotal: appointmentTotals.scheduled,
        appointmentsCompleted: appointmentTotals.completed,
        appointmentsPending: appointmentTotals.pending,
        appointmentsCancelled: appointmentTotals.cancelled,
        completedVisitsCount: appointmentTotals.completedVisits,
        doctorRegistrations: registeredDoctors.length,
        clinicRegistrations: registeredClinics.length,
        otherActivitiesCount: otherActivities.length,
    };

    return {
        date: selectedDate,
        summary,
        referrals: filteredReferrals,
        patients: {
            registeredCount: registeredPatients.length,
            visitedCount: patientActivities.filter((p) => p.completedVisitsCount > 0).length,
            registeredOnDate: registeredPatients,
            items: patientActivities,
        },
        doctors: doctorActivities,
        appointmentsAndVisits: {
            totals: appointmentTotals,
            items: filteredAppointments,
        },
        otherActivities,
    };
}

// ============================================================================
// GET /api/v1/admin/activity-calendar
// Query: month=YYYY-MM, date=YYYY-MM-DD, search, status, includeDay=true|false
// ============================================================================
exports.getMonthlyActivityCalendar = async (req, res) => {
    try {
        const authCheck = await authorizeActivityCalendar(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({
                success: false,
                message: authCheck.message,
            });
        }

        const nowParts = getNowPartsInTimezone(new Date(), TIMEZONE);
        const todayYmd = nowParts.ymd || nowParts.dateYmd || new Date().toISOString().slice(0, 10);

        const rawDate = normalizeText(req.query?.date);
        const rawMonth = normalizeText(req.query?.month);
        const selectedDate = /^\d{4}-\d{2}-\d{2}$/.test(rawDate) ? rawDate : todayYmd;
        const selectedMonth = /^\d{4}-\d{2}$/.test(rawMonth) ? rawMonth : selectedDate.slice(0, 7);
        const includeDay = String(req.query?.includeDay ?? 'true').toLowerCase() !== 'false';

        const datasets = await loadPlatformDatasets(authCheck.allowedDistrictKeys);
        const { days, totals } = buildMonthlySummaryMap(datasets, selectedMonth);

        const dayDetail = includeDay
            ? buildDayDetail(datasets, selectedDate, {
                search: req.query?.search,
                statusFilter: req.query?.status,
            })
            : null;

        return res.status(200).json({
            success: true,
            timezone: TIMEZONE,
            today: todayYmd,
            month: selectedMonth,
            selectedDate,
            monthlyTotals: totals,
            days,
            dayDetail,
        });
    } catch (error) {
        console.error('Admin Activity Calendar error:', error);
        return res.status(500).json({
            success: false,
            message: 'Failed to load Admin Activity Calendar.',
        });
    }
};

// ============================================================================
// GET /api/v1/admin/activity-calendar/day
// Query: date=YYYY-MM-DD, search, status
// ============================================================================
exports.getDailyActivitySummary = async (req, res) => {
    try {
        const authCheck = await authorizeActivityCalendar(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({
                success: false,
                message: authCheck.message,
            });
        }

        const nowParts = getNowPartsInTimezone(new Date(), TIMEZONE);
        const todayYmd = nowParts.ymd || nowParts.dateYmd || new Date().toISOString().slice(0, 10);
        const rawDate = normalizeText(req.query?.date);
        const selectedDate = /^\d{4}-\d{2}-\d{2}$/.test(rawDate) ? rawDate : todayYmd;

        const datasets = await loadPlatformDatasets(authCheck.allowedDistrictKeys);
        const dayDetail = buildDayDetail(datasets, selectedDate, {
            search: req.query?.search,
            statusFilter: req.query?.status,
        });

        return res.status(200).json({
            success: true,
            timezone: TIMEZONE,
            selectedDate,
            ...dayDetail,
        });
    } catch (error) {
        console.error('Admin Daily Activity Summary error:', error);
        return res.status(500).json({
            success: false,
            message: 'Failed to load daily activity summary.',
        });
    }
};


registerLazyModule("controllers/adminActivityCalendarController", module.exports);
export default module.exports;
