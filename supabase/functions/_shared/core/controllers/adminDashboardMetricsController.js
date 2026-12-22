// Auto-ported from backend/src/controllers/adminDashboardMetricsController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../config/supabase.js';
import __dep_1 from '../models/Schemas.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../config/supabase": return __dep_0;
    case "../models/Schemas": return __dep_1;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/adminDashboardMetricsController`);
  }
}

const { supabaseAdmin } = require('../config/supabase');
const { SubAdminDistrict, District } = require('../models/Schemas');

const MAIN_ADMIN_ROLES = new Set([
    'admin',
    'mainadmin',
    'main_admin',
    'primaryadmin',
    'primary_admin',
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

const DELETED_STATUS_SET = new Set([
    'DELETED',
    'PERMANENTLY_DELETED',
    'SOFT_DELETED',
    'ACCOUNT_DELETED',
    'REMOVED',
    'PURGED',
    'DEACTIVATED',
]);

function isRecordDeleted(row) {
    if (!row || typeof row !== 'object') return false;
    if (row.is_deleted === true || row.isDeleted === true) return true;
    const deletedAt = row.deleted_at ?? row.deletedAt;
    if (deletedAt && String(deletedAt).trim() !== '' && String(deletedAt).trim() !== 'null') {
        return true;
    }
    const statusUpper = normalizeText(row.status ?? row.account_status ?? row.accountStatus).toUpperCase();
    return DELETED_STATUS_SET.has(statusUpper);
}

function parseJsonMeta(raw) {
    if (!raw || typeof raw !== 'string') return {};
    const trimmed = raw.trim();
    if (!trimmed.startsWith('{')) return {};
    try {
        const parsed = JSON.parse(trimmed);
        return parsed && typeof parsed === 'object' ? parsed : {};
    } catch (_) {
        return {};
    }
}

function isSubAdminRole(role) {
    return SUB_ADMIN_ROLES.has(normalizeText(role).toLowerCase());
}

function isMainAdminRole(role) {
    return MAIN_ADMIN_ROLES.has(normalizeText(role).toLowerCase());
}

function resolveCoordinatorStatus(user) {
    const colStatus = normalizeText(user?.status).toUpperCase();
    const meta = parseJsonMeta(user?.device_token);
    const metaStatus = normalizeText(meta.status).toUpperCase();
    return colStatus || metaStatus || 'ACTIVE';
}

function isPendingVerificationStatus(rawStatus) {
    const upper = normalizeText(rawStatus).toUpperCase();
    return (
        upper === 'PENDING_VERIFICATION' ||
        upper === 'PENDING' ||
        upper === 'RESUBMITTED'
    );
}

function isApprovedVerificationStatus(rawStatus) {
    const upper = normalizeText(rawStatus).toUpperCase();
    return upper === 'APPROVED' || upper === 'VERIFIED';
}

function isClinicOnlyRole(rawRole) {
    const lower = normalizeText(rawRole).toLowerCase();
    return lower === 'clinic' || lower === 'clinic_admin' || lower === 'clinic_manager';
}

function isInactiveAccountStatus(rawStatus) {
    const upper = normalizeText(rawStatus).toUpperCase();
    return (
        upper === 'INACTIVE' ||
        upper === 'SUSPENDED' ||
        upper === 'DISABLED' ||
        upper === 'BLOCKED'
    );
}

function isUnavailableAvailabilityStatus(rawAvail) {
    const lower = normalizeText(rawAvail).toLowerCase();
    return (
        lower === 'unavailable' ||
        lower === 'off' ||
        lower === 'offline' ||
        lower === 'on leave' ||
        lower === 'leave'
    );
}

function isRequestAwaitingDoctor(reqRow) {
    if (!reqRow || isRecordDeleted(reqRow)) return false;
    const hasAssignedDoctor = Boolean(
        normalizeText(reqRow.suggested_dentist_id) ||
        normalizeText(reqRow.assigned_doctor_id)
    );
    if (hasAssignedDoctor) return false;

    const st = normalizeText(reqRow.status).toUpperCase().replace(/\s+/g, '_');
    return (
        st === 'SUBMITTED' ||
        st === 'PENDING_ADMIN_REVIEW' ||
        st === 'ADMIN_REVIEWED' ||
        st === 'ADMIN_REVIEW' ||
        st === 'PENDING' ||
        st === 'ASSIGNED' ||
        st === 'CONTACTING_PATIENT'
    );
}

const METRICS_TABLE_COLUMNS = {
    users: 'id, role, status, city, state, pincode, district, district_id, device_token, biometric_token, created_at',
    dentists: 'id, user_id, clinic_id, speciality, verification_status, availability_status, status, city, state, pincode, district, district_id, created_at',
    clinics: 'id, user_id, clinic_name, verification_status, city, state, pincode, district, district_id, created_at',
    appointments: 'id, patient_id, dentist_id, clinic_id, status, date, created_at',
    referrals: 'id, referrer_patient_id, referred_patient_id, referrer_id, doctor_id, assigned_doctor_id, status, patient_district_id, referred_patient_district, referred_patient_city, referred_patient_state, referred_patient_pincode, created_at',
    patient_problem_requests: 'id, patient_id, suggested_dentist_id, status, city, state, pincode, district, district_id, created_at',
    districts: 'id, name, state, is_active, created_at',
    patient_assignment_history: 'id, patient_id, doctor_id, request_id, status, district_name, district_id, created_at',
};

async function fetchAllTableRows(client, tableName, { optional = false } = {}) {
    const pageSize = 1000;
    const runPagedSelect = async (cols) => {
        const query = client.from(tableName).select(cols);
        // Unit-test mock clients without `.range()` resolve directly as a promise
        if (!query || typeof query.range !== 'function') {
            return await query;
        }
        const rows = [];
        for (let from = 0; ; from += pageSize) {
            let pageQuery = client.from(tableName).select(cols);
            if (typeof pageQuery.order === 'function') {
                pageQuery = pageQuery.order('id', { ascending: true });
            }
            const { data, error } = await pageQuery.range(from, from + pageSize - 1);
            if (error) return { data: null, error };
            const batch = Array.isArray(data) ? data : [];
            rows.push(...batch);
            if (batch.length < pageSize) break;
        }
        return { data: rows, error: null };
    };

    const projectedCols = METRICS_TABLE_COLUMNS[tableName];
    let { data, error } = await runPagedSelect(projectedCols || '*');
    // Safe fallback if a staging table is missing an optional projected column
    if (error && projectedCols) {
        const errMsg = String(error.message || '').toLowerCase();
        if (errMsg.includes('column') || error.code === '42703' || error.code === 'PGRST204') {
            ({ data, error } = await runPagedSelect('*'));
        }
    }
    if (error) {
        const msg = String(error.message || '').toLowerCase();
        if (optional && (msg.includes('does not exist') || msg.includes('could not find') || error.code === '42P01')) {
            return [];
        }
        throw new Error(`Failed to query ${tableName}: ${error.message || 'Unknown database error'}`);
    }
    return Array.isArray(data) ? data : [];
}

/**
 * Pure computation helper exported for unit testing and controller reuse.
 */
function computeAdminDashboardMetrics({
    users = [],
    dentists = [],
    clinics = [],
    appointments = [],
    referrals = [],
    problemRequests = [],
    districts = [],
    assignments = [],
    isSubAdmin = false,
    assignedDistricts = [],
} = {}) {
    const activeUsers = (users || []).filter((u) => u && !isRecordDeleted(u));
    const userById = new Map();
    const deletedUserIds = new Set();
    for (const u of (users || [])) {
        if (!u || !u.id) continue;
        const idStr = String(u.id).trim();
        if (isRecordDeleted(u)) {
            deletedUserIds.add(idStr);
        } else {
            userById.set(idStr, u);
        }
    }

    const canAccessLocation = (loc) => {
        if (!isSubAdmin) return true;
        if (!Array.isArray(assignedDistricts) || assignedDistricts.length === 0) return false;
        const check = SubAdminDistrict.canSubAdminAccessPatientSync(assignedDistricts, loc || {});
        return Boolean(check && check.allowed);
    };

    const resolveUserLocation = (u) => {
        if (!u) return {};
        const meta = parseJsonMeta(u.device_token || u.biometric_token);
        const rawDistrictId = u.district_id || u.districtId || meta.districtId || meta.district_id || '';
        const rawDistrict = u.district || u.district_name || meta.district || meta.district_name || '';
        const city = u.city || meta.city || '';
        const state = u.state || meta.state || '';
        const pincode = u.pincode || meta.pincode || '';
        const resolved = District.resolveDistrictFromLocation({
            districtId: rawDistrictId,
            district: rawDistrict,
            city,
            state,
            pincode,
        });
        return {
            districtId: rawDistrictId || resolved?.districtId || '',
            district: rawDistrict || resolved?.district || '',
            city,
            state,
            pincode,
        };
    };

    // 1. Patients
    const allPatients = activeUsers.filter((u) => normalizeText(u.role).toLowerCase() === 'patient');
    const visiblePatients = isSubAdmin
        ? allPatients.filter((p) => canAccessLocation(resolveUserLocation(p)))
        : allPatients;
    const visiblePatientIds = new Set(visiblePatients.map((p) => String(p.id).trim()));

    const clinicById = new Map();
    for (const c of (clinics || [])) {
        if (c && c.id) clinicById.set(normalizeText(c.id), c);
    }

    const resolveEntityLocation = (row, linkedUser = null, linkedClinic = null) => {
        const userLoc = linkedUser ? resolveUserLocation(linkedUser) : {};
        const clinicRowLoc = linkedClinic
            ? {
                districtId: linkedClinic.district_id || linkedClinic.districtId || '',
                district: linkedClinic.district || linkedClinic.district_name || '',
                city: linkedClinic.city || '',
                state: linkedClinic.state || '',
                pincode: linkedClinic.pincode || '',
            }
            : {};
        const rawDistrictId = row?.district_id || row?.districtId || userLoc.districtId || clinicRowLoc.districtId || '';
        const rawDistrict = row?.district || row?.district_name || userLoc.district || clinicRowLoc.district || '';
        const city = row?.city || userLoc.city || clinicRowLoc.city || '';
        const state = row?.state || userLoc.state || clinicRowLoc.state || '';
        const pincode = row?.pincode || userLoc.pincode || clinicRowLoc.pincode || '';
        const resolved = District.resolveDistrictFromLocation({
            districtId: rawDistrictId,
            district: rawDistrict,
            city,
            state,
            pincode,
        });
        return {
            districtId: rawDistrictId || resolved?.districtId || '',
            district: rawDistrict || resolved?.district || resolved?.districtName || '',
            city,
            state,
            pincode,
        };
    };

    // 2. Doctors & Status Breakdown (canonical unique dentists table + unlinked doctor users; excludes clinic-only accounts & soft-deleted records; district-scoped for Sub-Admins)
    const seenDentistIds = new Set();
    const seenDentistUserIds = new Set();
    const activeDentists = [];
    for (const d of (dentists || [])) {
        if (!d || isRecordDeleted(d)) continue;
        const dId = normalizeText(d.id);
        const uid = normalizeText(d.user_id);
        if (uid && deletedUserIds.has(uid)) continue;
        const linkedUser = uid ? userById.get(uid) : null;
        if (linkedUser && isClinicOnlyRole(linkedUser.role)) continue;
        if (dId && seenDentistIds.has(dId)) continue;
        if (uid && seenDentistUserIds.has(uid)) continue;
        if (isSubAdmin) {
            const linkedClinic = d.clinic_id ? clinicById.get(normalizeText(d.clinic_id)) : null;
            if (!canAccessLocation(resolveEntityLocation(d, linkedUser, linkedClinic))) continue;
        }
        if (dId) seenDentistIds.add(dId);
        if (uid) seenDentistUserIds.add(uid);
        activeDentists.push(d);
    }
    const linkedDoctorUserIds = new Set(
        (dentists || []).filter((d) => d && !isRecordDeleted(d)).map((d) => normalizeText(d.user_id)).filter(Boolean)
    );
    const unlinkedDoctorUsers = activeUsers.filter((u) => {
        const r = normalizeText(u.role).toLowerCase();
        if (r !== 'doctor' && r !== 'dentist') return false;
        if (linkedDoctorUserIds.has(normalizeText(u.id))) return false;
        if (isSubAdmin && !canAccessLocation(resolveUserLocation(u))) return false;
        return true;
    });

    const totalDoctors = activeDentists.length + unlinkedDoctorUsers.length;
    let approvedDoctors = 0;
    let doctorsPendingVerification = 0;
    let activeDoctors = 0;
    let inactiveDoctors = 0;
    let availableDoctors = 0;
    let busyDoctors = 0;
    let unavailableDoctors = 0;

    for (const d of activeDentists) {
        const uid = normalizeText(d.user_id);
        const linkedUser = uid ? userById.get(uid) : null;
        const verifStatus = d.verification_status ?? d.verificationStatus ?? '';
        if (isApprovedVerificationStatus(verifStatus)) {
            approvedDoctors++;
        } else if (isPendingVerificationStatus(verifStatus)) {
            doctorsPendingVerification++;
        }

        const acctStatus = normalizeText(d.status ?? linkedUser?.status ?? 'ACTIVE').toUpperCase();
        if (isInactiveAccountStatus(acctStatus) || isInactiveAccountStatus(linkedUser?.status)) {
            inactiveDoctors++;
        } else {
            activeDoctors++;
        }

        const avail = normalizeText(d.availability_status ?? d.availabilityStatus ?? '');
        const availLower = avail.toLowerCase();
        if (isUnavailableAvailabilityStatus(avail)) {
            unavailableDoctors++;
        } else if (availLower === 'busy') {
            busyDoctors++;
        } else {
            availableDoctors++;
        }
    }
    for (const u of unlinkedDoctorUsers) {
        const meta = parseJsonMeta(u.device_token);
        const status = u.verification_status ?? meta.verificationStatus ?? 'PENDING_VERIFICATION';
        if (isApprovedVerificationStatus(status)) {
            approvedDoctors++;
        } else if (isPendingVerificationStatus(status)) {
            doctorsPendingVerification++;
        }
        if (isInactiveAccountStatus(u.status ?? meta.status)) {
            inactiveDoctors++;
        } else {
            activeDoctors++;
        }
        availableDoctors++;
    }

    // 3. Clinics (all non-deleted clinics for Main Admin; district-scoped for Sub-Admin)
    const activeClinics = (clinics || []).filter((c) => {
        if (!c || isRecordDeleted(c)) return false;
        const uid = normalizeText(c.user_id);
        if (uid && deletedUserIds.has(uid)) return false;
        if (isSubAdmin) {
            const linkedUser = uid ? userById.get(uid) : null;
            return canAccessLocation(resolveEntityLocation(c, linkedUser, null));
        }
        return true;
    });
    const totalClinics = activeClinics.length;

    // 4. Appointments (no pagination cap)
    const activeAppointments = (appointments || []).filter((a) => {
        if (!a || isRecordDeleted(a)) return false;
        if (!isSubAdmin) return true;
        const pid = normalizeText(a.patient_id || a.patientId);
        if (pid && visiblePatientIds.has(pid)) return true;
        const u = pid ? userById.get(pid) : null;
        return u ? canAccessLocation(resolveUserLocation(u)) : false;
    });
    const totalAppointments = activeAppointments.length;
    let pendingAppointments = 0;
    let completedAppointments = 0;
    let cancelledAppointments = 0;
    for (const a of activeAppointments) {
        const st = normalizeText(a.status).toLowerCase();
        if (st === 'completed') {
            completedAppointments++;
        } else if (st === 'cancelled' || st === 'canceled' || st === 'rejected') {
            cancelledAppointments++;
        } else if (st === 'pending' || st.includes('review') || st.includes('requested')) {
            pendingAppointments++;
        }
    }

    // 5. Referrals
    const activeReferrals = (referrals || []).filter((r) => {
        if (!r || isRecordDeleted(r)) return false;
        const refPatientId = normalizeText(r.referred_patient_id || r.referrer_patient_id);
        if (refPatientId && deletedUserIds.has(refPatientId)) return false;
        if (!isSubAdmin) return true;
        if (refPatientId && visiblePatientIds.has(refPatientId)) return true;
        const loc = {
            districtId: r.patient_district_id || r.district_id || '',
            district: r.referred_patient_district || r.patient_district || r.district || '',
            city: r.referred_patient_city || r.patient_city || r.city || '',
            state: r.referred_patient_state || r.patient_state || r.state || '',
            pincode: r.referred_patient_pincode || r.patient_pincode || r.pincode || '',
        };
        return canAccessLocation(loc);
    });
    const totalReferrals = activeReferrals.length;
    const pendingReferrals = activeReferrals.filter(
        (r) => normalizeText(r.status).toLowerCase() === 'pending'
    ).length;

    // 6. Active Coordinators (Main Admin only)
    const allCoordinators = activeUsers.filter((u) => isSubAdminRole(u.role));
    const activeCoordinators = isSubAdmin
        ? null
        : allCoordinators.filter((u) => resolveCoordinatorStatus(u) === 'ACTIVE').length;

    // 7. Requests Awaiting a Doctor
    const activeRequests = (problemRequests || []).filter((r) => {
        if (!r || isRecordDeleted(r)) return false;
        if (!isSubAdmin) return true;
        const pid = normalizeText(r.patient_id || r.patientId);
        if (pid && visiblePatientIds.has(pid)) return true;
        const loc = {
            districtId: r.district_id || '',
            district: r.district || '',
            city: r.city || '',
            state: r.state || '',
            pincode: r.pincode || '',
        };
        return canAccessLocation(loc);
    });
    const requestsAwaitingDoctor = activeRequests.filter(isRequestAwaitingDoctor).length;

    // 8. Supporting governance counts
    const activeDistricts = (districts || []).filter((d) => d && !isRecordDeleted(d));
    const activeAssignments = (assignments || []).filter((h) => {
        if (!h || isRecordDeleted(h)) return false;
        if (!isSubAdmin) return true;
        const pid = normalizeText(h.patient_id || h.patientId);
        if (pid && visiblePatientIds.has(pid)) return true;
        const loc = {
            districtId: h.district_id || h.districtId || '',
            district: h.district_name || h.district || '',
        };
        return canAccessLocation(loc);
    });

    return {
        patients: visiblePatients.length,
        doctors: totalDoctors,
        approvedDoctors,
        doctorsPendingVerification,
        activeDoctors,
        inactiveDoctors,
        availableDoctors,
        busyDoctors,
        unavailableDoctors,
        clinics: totalClinics,
        totalReferrals,
        pendingReferrals,
        totalAppointments,
        pendingAppointments,
        completedAppointments,
        cancelledAppointments,
        activeCoordinators,
        requestsAwaitingDoctor,
        districts: isSubAdmin ? assignedDistricts.length : activeDistricts.length,
        assignments: activeAssignments.length,
    };
}

/**
 * GET /api/v1/admin/dashboard-metrics
 * Authoritative, non-paginated live database metrics for the Admin Web Dashboard.
 * Strictly protected by JWT + Main Admin / Sub-Admin RBAC.
 */
exports.getAdminDashboardMetrics = async (req, res) => {
    if (typeof res.set === 'function') {
        res.set('Cache-Control', 'no-store, no-cache, must-revalidate, proxy-revalidate');
        res.set('Pragma', 'no-cache');
        res.set('Expires', '0');
    }

    if (!req.user || !req.user.id) {
        return res.status(401).json({
            success: false,
            code: 'AUTH_REQUIRED',
            message: 'Authentication required to load Admin dashboard metrics.',
        });
    }

    const callerRole = normalizeText(req.user.role);
    const isMain = isMainAdminRole(callerRole);
    const isSub = !isMain && isSubAdminRole(callerRole);
    if (!isMain && !isSub) {
        return res.status(403).json({
            success: false,
            code: 'ADMIN_ROLE_REQUIRED',
            message: 'Access Denied: Only authorized Admin or Coordinator accounts can access dashboard metrics.',
        });
    }

    try {
        const dbClient = req.app?.locals?.supabaseAdminOverride || supabaseAdmin;
        const [
            users,
            dentists,
            clinics,
            appointments,
            referrals,
            problemRequests,
            districts,
            assignments,
            assignedDistricts,
        ] = await Promise.all([
            fetchAllTableRows(dbClient, 'users'),
            fetchAllTableRows(dbClient, 'dentists'),
            fetchAllTableRows(dbClient, 'clinics'),
            fetchAllTableRows(dbClient, 'appointments'),
            fetchAllTableRows(dbClient, 'referrals'),
            fetchAllTableRows(dbClient, 'patient_problem_requests'),
            fetchAllTableRows(dbClient, 'districts', { optional: true }),
            fetchAllTableRows(dbClient, 'patient_assignment_history', { optional: true }),
            isSub
                ? SubAdminDistrict.getDistrictsForSubAdmin(req.user.id).catch(() => [])
                : Promise.resolve([]),
        ]);

        const metrics = computeAdminDashboardMetrics({
            users,
            dentists,
            clinics,
            appointments,
            referrals,
            problemRequests,
            districts,
            assignments,
            isSubAdmin: isSub,
            assignedDistricts,
        });

        return res.status(200).json({
            success: true,
            scope: isSub ? 'sub_admin' : 'main_admin',
            fetchedAt: new Date().toISOString(),
            metrics,
        });
    } catch (err) {
        console.error('Admin Dashboard Metrics Error:', err?.message || err);
        return res.status(500).json({
            success: false,
            code: 'DASHBOARD_METRICS_FETCH_FAILED',
            message: 'Unable to load live dashboard metrics from the server. Please retry.',
        });
    }
};

exports.computeAdminDashboardMetrics = computeAdminDashboardMetrics;
exports.METRICS_TABLE_COLUMNS = METRICS_TABLE_COLUMNS;
exports.fetchAllTableRows = fetchAllTableRows;


registerLazyModule("controllers/adminDashboardMetricsController", module.exports);
export default module.exports;
