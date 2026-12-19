// Auto-ported from backend/src/controllers/assignmentController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../models/Schemas.js';
import __dep_1 from '../middleware/auth.js';
import __dep_2 from '../utils/paginationHelper.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../models/Schemas": return __dep_0;
    case "../middleware/auth": return __dep_1;
    case "../utils/paginationHelper": return __dep_2;
    case "./problemRequestController": return getLazyModule("controllers/problemRequestController");
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/assignmentController`);
  }
}

// =============================================================================
// GS HEALTH – PATIENT ASSIGNMENT & IMMUTABLE AUDIT TRAIL CONTROLLER
// Module: Patient-to-Doctor Assignment Workflow, Reassignment & Audit Trail
// =============================================================================

const {
    PatientAssignmentHistory,
    SubAdminDistrict,
    District,
    User,
    Dentist,
    Clinic,
    PatientProblemRequest,
    Notification,
    ASSIGNMENT_SOURCES
} = require('../models/Schemas');
const { resolveCallerAccessContext } = require('../middleware/auth');
const { parsePaginationParams, paginateArray } = require('../utils/paginationHelper');

const COORDINATOR_OR_SUBADMIN_ROLES = new Set([
    'sub-admin',
    'subadmin',
    'sub_admin',
    'coordinator',
    'district_coordinator',
]);

function isCoordinatorOrSubAdminRole(role) {
    return COORDINATOR_OR_SUBADMIN_ROLES.has(String(role || '').trim().toLowerCase());
}

// Helper: Check if Sub-Admin is authorized for a district
async function isSubAdminAuthorizedForDistrict(subAdminId, districtId, districtName) {
    if (!districtId && !districtName) return false;
    const assignedDistricts = await SubAdminDistrict.getDistrictsForSubAdmin(subAdminId);
    if (!assignedDistricts || assignedDistricts.length === 0) return false;

    return assignedDistricts.some(d => {
        if (districtId && (d.id === districtId || d.id === `dist-${districtId}`)) return true;
        if (districtName && d.name.toLowerCase() === districtName.toLowerCase()) return true;
        return false;
    });
}

// 1. ASSIGN PATIENT TO DOCTOR (Main Admin or Authorized Sub-Admin)
exports.assignPatientToDoctor = async (req, res) => {
    try {
        const { patientId, doctorId, requestId, appointmentId, reason, districtId } = req.body;

        if (!patientId || !doctorId) {
            return res.status(400).json({
                success: false,
                message: 'Both patientId and doctorId are required for assignment.'
            });
        }

        // Validate Authenticated User Identity
        const user = req.user;
        if (!user) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }

        const roleLower = (user.role || '').toLowerCase();
        const isMainAdmin = roleLower === 'admin' || roleLower === 'primaryadmin' || roleLower === 'primary_admin' || roleLower === 'superadmin' || roleLower === 'super_admin' || roleLower === 'main_admin' || roleLower === 'mainadmin';
        const isSubAdmin = isCoordinatorOrSubAdminRole(roleLower);

        if (!isMainAdmin && !isSubAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only Administrators or Coordinators can assign patients to doctors.'
            });
        }

        // Fetch target patient
        const patient = await User.findById(patientId);
        if (!patient) {
            return res.status(404).json({ success: false, message: 'Target patient record not found.' });
        }

        // Fetch target doctor
        let doctor = await Dentist.findById(doctorId).catch(() => null);
        if (!doctor) {
            doctor = await Dentist.findOne({ user_id: doctorId }).catch(() => null);
        }
        if (!doctor) {
            return res.status(404).json({ success: false, message: 'Target doctor record not found.' });
        }

        // Resolve District Strictly from Patient's Registered Location (never doctor/clinic district, never spoofed body districtId for Sub-Admins)
        const patientDistRes = District.resolvePatientDistrictStrict(patient);
        let resolvedDistrict = null;
        if (patientDistRes.districtId && patientDistRes.isVerified) {
            resolvedDistrict = await District.findById(patientDistRes.districtId);
        } else if (isMainAdmin && districtId) {
            resolvedDistrict = await District.findById(districtId);
        }

        const finalDistrictId = resolvedDistrict ? resolvedDistrict.id : null;
        const finalDistrictName = resolvedDistrict ? resolvedDistrict.name : 'Unassigned / Review';

        // Sub-Admin District-level Security Enforcement (Strict districtId match on the patient's own district)
        if (isSubAdmin) {
            const assignedDistricts = await SubAdminDistrict.getDistrictsForSubAdmin(user.id);
            const check = SubAdminDistrict.canSubAdminAccessPatientSync(assignedDistricts, patient);
            if (!check.allowed) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    message: `Access Denied: You are not authorized to assign patients in '${finalDistrictName}'. This patient belongs to a district outside your assigned jurisdiction or has unverified district information.`
                });
            }
            if (districtId && String(districtId).trim().toLowerCase() !== String(check.patientDistrict.districtId).trim().toLowerCase()) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    message: 'Access Denied: Provided districtId does not match the patient\'s verified district.'
                });
            }
        }

        // Determine Assignment Source & User Snapshot
        const assignmentSource = isMainAdmin
            ? ASSIGNMENT_SOURCES.MAIN_ADMIN_ASSIGNMENT
            : ASSIGNMENT_SOURCES.SUB_ADMIN_ASSIGNMENT;
        const assignedByRole = isMainAdmin ? 'MAIN_ADMIN' : 'SUB_ADMIN';
        const assignedByName = user.name || (isMainAdmin ? 'Main Admin' : 'Sub-Admin');

        // Record Immutable Audit History
        const auditRecord = await PatientAssignmentHistory.recordAssignment({
            patientId,
            doctorId: doctor.id,
            appointmentId: appointmentId || null,
            requestId: requestId || null,
            assignedByUserId: user.id,
            assignedByName,
            assignedByRole,
            assignmentSource,
            districtId: finalDistrictId,
            districtName: finalDistrictName,
            previousAssignmentId: null,
            assignmentReason: reason || 'Specialist patient consultation assignment.',
            status: 'ASSIGNED'
        });

        // Update Patient Problem Request status if applicable
        if (requestId) {
            await PatientProblemRequest.findByIdAndUpdate(requestId, {
                status: 'DENTIST_ASSIGNED',
                suggested_dentist_id: doctor.id,
                district_id: finalDistrictId,
                district: finalDistrictName,
                admin_notes: reason || `Assigned to ${doctor.name || 'Specialist'} by ${assignedByName}.`
            }).catch(() => null);
        }

        // Send In-App Notifications
        await Notification.create({
            recipient_role: 'Patient',
            recipient_id: patientId,
            title: '🩺 Doctor Assigned',
            message: `${assignedByName} has assigned Dr. ${doctor.name || 'Specialist'} for your consultation.`,
            type: 'dentist_assigned'
        }).catch(() => null);

        await Notification.create({
            recipient_role: 'Dentist',
            recipient_id: doctor.user_id || doctor.id,
            title: '📋 New Patient Assigned',
            message: `Patient ${patient.name || 'Patient'} from ${finalDistrictName} has been assigned to your consultation schedule by ${assignedByName}.`,
            type: 'patient_assigned'
        }).catch(() => null);

        res.json({
            success: true,
            message: `Patient successfully assigned to Dr. ${doctor.name || 'Specialist'}. Immutable audit log generated.`,
            assignment: auditRecord
        });
    } catch (err) {
        console.error('Assign Patient Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to assign patient to doctor.' });
    }
};

// 2. REASSIGN PATIENT TO NEW DOCTOR (Main Admin or Authorized Sub-Admin)
//    NEVER creates fake `request_id: null` audit-only reassignments — updates the actual
//    `patient_problem_requests`, marks previous `dentist_suggestions` as `REASSIGNED`,
//    creates the new suggestion, logs history, and notifies patient + both doctors.
exports.reassignPatient = async (req, res) => {
    try {
        const {
            previousAssignmentId,
            patientId,
            reason,
            notes,
            confirmUnavailable,
            expectedUpdatedAt,
        } = req.body || {};
        const newDoctorId = req.body?.newDoctorId || req.body?.newDentistId || '';
        const explicitRequestId = req.body?.requestId || req.body?.request_id || '';

        if (!patientId || !newDoctorId) {
            return res.status(400).json({
                success: false,
                code: 'PATIENT_AND_DOCTOR_REQUIRED',
                message: 'patientId and newDoctorId are required for reassignment.'
            });
        }

        const user = req.user;
        if (!user) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }

        const roleLower = (user.role || '').toLowerCase();
        const isMainAdmin = roleLower === 'admin' || roleLower === 'primaryadmin' || roleLower === 'primary_admin' || roleLower === 'superadmin' || roleLower === 'super_admin' || roleLower === 'main_admin' || roleLower === 'mainadmin';
        const isSubAdmin = isCoordinatorOrSubAdminRole(roleLower);

        if (!isMainAdmin && !isSubAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only Administrators or Coordinators can reassign patients.'
            });
        }

        let resolvedRequestId = String(explicitRequestId || '').trim();
        if (!resolvedRequestId && previousAssignmentId) {
            const historyRows = await PatientAssignmentHistory.getHistory({ patientId }).catch(() => []);
            const prevRow = (historyRows || []).find(
                (h) => String(h.id || '').trim() === String(previousAssignmentId).trim()
            );
            if (prevRow && prevRow.request_id) {
                resolvedRequestId = String(prevRow.request_id).trim();
            }
        }

        if (!resolvedRequestId) {
            return res.status(400).json({
                success: false,
                code: 'REQUEST_ID_REQUIRED',
                message: 'Cannot reassign without a linked active patient problem request. Audit-only reassignments without an active request are disabled.'
            });
        }

        const { performAtomicProblemRequestAssignment } = require('./problemRequestController');
        const outcome = await performAtomicProblemRequestAssignment({
            req,
            requestId: resolvedRequestId,
            dentistId: newDoctorId,
            notes: notes || null,
            reason: reason || 'Patient consultation reassignment to another specialist.',
            confirmUnavailable: confirmUnavailable === true,
            expectedUpdatedAt: expectedUpdatedAt || null,
            previousAssignmentId: previousAssignmentId || null,
            forceReassignMode: true,
        });

        return res.status(outcome.statusCode).json(outcome.body);
    } catch (err) {
        console.error('Reassign Patient Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to reassign patient.' });
    }
};

// Helper: Compute logical case key and superseded IDs for Current vs History separation
function getAssignmentLogicalCaseKey(h) {
    if (!h) return '';
    const reqId = String(h.request_id || '').trim();
    if (reqId) return `req:${reqId}`;
    const apptId = String(h.appointment_id || '').trim();
    if (apptId) return `appt:${apptId}`;
    const pId = String(h.patient_id || '').trim();
    const docId = String(h.doctor_id || '').trim();
    const src = String(h.assignment_source || '').trim();
    return `standalone:${h.id || `${pId}:${docId}:${src}`}`;
}

function enrichAssignmentRows(historyRows, {
    patientMap = new Map(),
    doctorMap = new Map(),
    clinicMap = new Map(),
    requestMap = new Map(),
    allHistoryRows = [],
} = {}) {
    const historyById = new Map();
    const supersededIds = new Set();

    for (const row of (allHistoryRows.length > 0 ? allHistoryRows : historyRows)) {
        if (row && row.id) {
            historyById.set(String(row.id), row);
        }
        if (row && row.previous_assignment_id) {
            supersededIds.add(String(row.previous_assignment_id));
        }
    }

    // Also identify superseded records within the same logical request_id/case (older timestamps)
    const latestByCase = new Map();
    for (const row of (allHistoryRows.length > 0 ? allHistoryRows : historyRows)) {
        const key = getAssignmentLogicalCaseKey(row);
        if (!key) continue;
        const ts = new Date(row.created_at || row.timestamp || 0).getTime() || 0;
        const prev = latestByCase.get(key);
        if (!prev || ts >= prev.ts) {
            latestByCase.set(key, { id: String(row.id || ''), ts });
        }
    }
    for (const row of (allHistoryRows.length > 0 ? allHistoryRows : historyRows)) {
        const key = getAssignmentLogicalCaseKey(row);
        const winner = latestByCase.get(key);
        if (winner && row.id && String(row.id) !== winner.id) {
            supersededIds.add(String(row.id));
        }
    }

    const resolveDoctorMeta = (doctorId) => {
        if (!doctorId) return null;
        return doctorMap.get(String(doctorId).trim()) || null;
    };

    const formatDoctorName = (doc, fallback = 'Dr. Specialist') => {
        if (!doc) return fallback;
        const raw = String(doc.name || doc.users?.name || '').trim();
        if (!raw) return fallback;
        return /^dr\.?\s/i.test(raw) ? raw : `Dr. ${raw}`;
    };

    const resolveClinicName = (doc) => {
        if (!doc) return 'GS HEALTH Care Center';
        const fromJoin = doc.clinics?.clinic_name || doc.clinic_name || doc.clinicName;
        if (fromJoin && String(fromJoin).trim()) return String(fromJoin).trim();
        if (doc.clinic_id) {
            const c = clinicMap.get(String(doc.clinic_id).trim());
            if (c && (c.clinic_name || c.name)) return String(c.clinic_name || c.name).trim();
        }
        return 'GS HEALTH Care Center';
    };

    return (historyRows || []).map((h) => {
        const p = h.patient_id ? patientMap.get(String(h.patient_id).trim()) : null;
        const doc = resolveDoctorMeta(h.doctor_id);
        const prevAssignment = h.previous_assignment_id ? historyById.get(String(h.previous_assignment_id).trim()) : null;
        const prevDoc = prevAssignment ? resolveDoctorMeta(prevAssignment.doctor_id) : null;
        const linkedReq = h.request_id ? requestMap.get(String(h.request_id).trim()) : null;

        const doctorName = formatDoctorName(doc, h.doctor_name || h.dentist_name || 'Dr. Specialist');
        const doctorSpecialty = (doc?.speciality || doc?.specialty || h.doctor_specialty || 'General Medicine').toString().trim();
        const clinicName = resolveClinicName(doc);
        const previousDoctorName = prevAssignment
            ? formatDoctorName(prevDoc, prevAssignment.doctor_name || prevAssignment.dentist_name || 'Previous Doctor')
            : null;

        const rawReason = String(h.assignment_reason || h.reason || '').trim();
        const isSuperseded = Boolean(h.id && supersededIds.has(String(h.id)));
        const patientName = (p && p.name && String(p.name).trim().toLowerCase() !== 'patient')
            ? String(p.name).trim()
            : (linkedReq?.patient_name && String(linkedReq.patient_name).trim().toLowerCase() !== 'patient'
                ? String(linkedReq.patient_name).trim()
                : (h.patient_name || 'Patient'));
        const patientPhone = (p?.phone || linkedReq?.patient_phone || h.patient_phone || '').toString().trim();
        const requestStatus = linkedReq?.status ? String(linkedReq.status).trim().toUpperCase() : null;
        const problemCategory = (linkedReq?.problem_category || h.problem_category || '').toString().trim();
        const problemDescription = (linkedReq?.problem_description || h.problem_description || '').toString().trim();
        const districtName = (h.district_name && String(h.district_name).trim() && String(h.district_name).trim().toLowerCase() !== 'unknown')
            ? String(h.district_name).trim()
            : (linkedReq?.district || p?.district || linkedReq?.city || p?.city || 'Unassigned');

        return {
            ...h,
            patient_name: patientName,
            patientName: patientName,
            patient_phone: patientPhone,
            patient: p ? { id: p.id, name: patientName, phone: patientPhone } : (h.patient || undefined),
            doctor_name: doctorName,
            doctorName: doctorName,
            dentist_name: doctorName,
            doctor_specialty: doctorSpecialty,
            clinic_name: clinicName,
            clinicName: clinicName,
            previous_doctor_id: prevAssignment?.doctor_id || null,
            previous_doctor_name: previousDoctorName,
            previous_dentist_name: previousDoctorName,
            assignment_reason: rawReason,
            reason: rawReason,
            problem_category: problemCategory || null,
            problem_description: problemDescription || null,
            request_status: requestStatus,
            request_updated_at: linkedReq?.updated_at || null,
            district_name: districtName,
            is_superseded: isSuperseded,
            logical_case_key: getAssignmentLogicalCaseKey(h),
        };
    });
}

// 3. GET ASSIGNMENT AUDIT HISTORY WITH FILTERS
exports.getAssignmentHistory = async (req, res) => {
    try {
        const {
            patientId,
            doctorId,
            districtId,
            assignedByUserId,
            assignedByRole,
            assignmentSource,
            status,
            search
        } = req.query;

        const callerCtx = await resolveCallerAccessContext(req);
        const isSubAdmin = callerCtx.isSubAdmin;
        if (isSubAdmin && typeof District.ensureHydrated === 'function') {
            await District.ensureHydrated().catch(() => { });
        }

        if (isSubAdmin && districtId && String(districtId).toLowerCase() !== 'all') {
            if (!callerCtx.assignedDistrictIds.has(String(districtId).trim().toLowerCase())) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    message: 'Access Denied: You cannot view assignment history outside your assigned district.'
                });
            }
        }

        if (isSubAdmin && patientId) {
            const targetPatient = await User.findById(patientId).catch(() => null);
            const check = SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, targetPatient);
            if (!targetPatient || !check.allowed) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    message: 'Access Denied: You cannot view assignment history for a patient outside your assigned district.'
                });
            }
        }

        // Load full history first so previous_assignment_id & superseded computation remain accurate even when filtered
        const [rawFilteredHistory, allHistoryRows, allUsers, allDoctors, allClinics, allRequests] = await Promise.all([
            PatientAssignmentHistory.getHistory({
                patientId,
                doctorId,
                districtId,
                assignedByUserId,
                assignedByRole,
                assignmentSource,
                status,
            }),
            PatientAssignmentHistory.getHistory({}).catch(() => []),
            User.find({ role: 'Patient' }).catch(() => []),
            Dentist.find({}).catch(() => []),
            Clinic.find({}).catch(() => []),
            PatientProblemRequest.find({}).catch(() => []),
        ]);

        const patientMap = new Map();
        for (const u of (allUsers || [])) {
            if (u && u.id) patientMap.set(String(u.id).trim(), u);
        }

        const doctorMap = new Map();
        for (const d of (allDoctors || [])) {
            if (d && d.id) doctorMap.set(String(d.id).trim(), d);
            if (d && d.user_id) doctorMap.set(String(d.user_id).trim(), d);
        }

        const clinicMap = new Map();
        for (const c of (allClinics || [])) {
            if (c && c.id) clinicMap.set(String(c.id).trim(), c);
        }

        const requestMap = new Map();
        for (const r of (allRequests || [])) {
            if (r && r.id) requestMap.set(String(r.id).trim(), r);
        }

        let history = enrichAssignmentRows(rawFilteredHistory, {
            patientMap,
            doctorMap,
            clinicMap,
            requestMap,
            allHistoryRows,
        });

        // If Sub-Admin, strictly filter to patients in their assigned districts by districtId
        if (isSubAdmin) {
            history = history.filter(h => {
                const p = h.patient_id ? patientMap.get(String(h.patient_id).trim()) : null;
                if (p) {
                    return SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, p).allowed;
                }
                if (h.district_id && callerCtx.assignedDistrictIds.has(String(h.district_id).trim().toLowerCase())) {
                    return true;
                }
                return false;
            });
        }

        if (search && String(search).trim()) {
            const q = String(search).trim().toLowerCase();
            history = history.filter(h =>
                String(h.patient_name || '').toLowerCase().includes(q) ||
                String(h.patient_phone || '').toLowerCase().includes(q) ||
                String(h.doctor_name || '').toLowerCase().includes(q) ||
                String(h.previous_doctor_name || '').toLowerCase().includes(q) ||
                String(h.clinic_name || '').toLowerCase().includes(q) ||
                String(h.district_name || '').toLowerCase().includes(q) ||
                String(h.problem_category || '').toLowerCase().includes(q) ||
                String(h.assigned_by_name || '').toLowerCase().includes(q) ||
                String(h.assignment_reason || '').toLowerCase().includes(q) ||
                String(h.patient_id || '').toLowerCase().includes(q) ||
                String(h.doctor_id || '').toLowerCase().includes(q)
            );
        }

        const pageParams = parsePaginationParams(req.query, { defaultLimit: 50 });
        const { items: pagedHistory, pagination } = paginateArray(history, pageParams);

        res.json({
            success: true,
            count: pagedHistory.length,
            totalCount: pagination.total,
            pagination,
            history: pagedHistory
        });
    } catch (err) {
        console.error('Get Assignment History Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to retrieve assignment history.' });
    }
};

// 4. GET PATIENT CHRONOLOGICAL ASSIGNMENT TIMELINE
exports.getPatientTimeline = async (req, res) => {
    try {
        const { patientId } = req.params;
        const callerCtx = await resolveCallerAccessContext(req);
        const callerRoleLower = String(req.user?.role || '').trim().toLowerCase();

        if (callerRoleLower === 'patient' && String(req.user?.id || '').trim() !== String(patientId || '').trim()) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: You can only view your own assignment timeline.'
            });
        }

        if (callerCtx.isSubAdmin) {
            const targetPatient = await User.findById(patientId).catch(() => null);
            if (!targetPatient) {
                return res.status(404).json({ success: false, message: 'Patient record not found.' });
            }
            const check = SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, targetPatient);
            if (!check.allowed) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    message: 'Access Denied: You cannot view assignment timeline for a patient outside your assigned district.'
                });
            }
        }

        const [history, targetPatient, allDoctors, allClinics, patientRequests] = await Promise.all([
            PatientAssignmentHistory.getHistoryForPatient(patientId),
            User.findById(patientId).catch(() => null),
            Dentist.find({}).catch(() => []),
            Clinic.find({}).catch(() => []),
            PatientProblemRequest.find({ patient_id: patientId }).catch(() => []),
        ]);

        const patientMap = new Map();
        if (targetPatient && targetPatient.id) {
            patientMap.set(String(targetPatient.id).trim(), targetPatient);
        }

        const doctorMap = new Map();
        for (const d of (allDoctors || [])) {
            if (d && d.id) doctorMap.set(String(d.id).trim(), d);
            if (d && d.user_id) doctorMap.set(String(d.user_id).trim(), d);
        }

        const clinicMap = new Map();
        for (const c of (allClinics || [])) {
            if (c && c.id) clinicMap.set(String(c.id).trim(), c);
        }

        const requestMap = new Map();
        for (const r of (patientRequests || [])) {
            if (r && r.id) requestMap.set(String(r.id).trim(), r);
        }

        const enrichedTimeline = enrichAssignmentRows(history, {
            patientMap,
            doctorMap,
            clinicMap,
            requestMap,
            allHistoryRows: history,
        });

        res.json({
            success: true,
            patientId,
            count: enrichedTimeline.length,
            timeline: enrichedTimeline
        });
    } catch (err) {
        console.error('Get Patient Timeline Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to retrieve patient assignment timeline.' });
    }
};

// 5. GET DYNAMIC DASHBOARD METRICS & STATISTICS (Main Admin & District-Scoped Sub-Admin)
exports.getAssignmentStatistics = async (req, res) => {
    try {
        const callerCtx = await resolveCallerAccessContext(req);
        const allUsers = await User.find({});
        const allDistricts = await District.find({});
        const problemRequests = await PatientProblemRequest.find({});
        const allHistory = await PatientAssignmentHistory.getHistory();

        const computeCaseBreakdown = (rows) => {
            const caseMap = new Map();
            let reassignedEvents = 0;
            const reassignedCaseKeys = new Set();

            for (const row of (rows || [])) {
                const key = getAssignmentLogicalCaseKey(row);
                const ts = new Date(row.created_at || row.timestamp || 0).getTime() || 0;
                const prev = caseMap.get(key);
                if (!prev || ts >= prev.ts) {
                    caseMap.set(key, { row, ts });
                }
                const st = String(row.status || '').trim().toUpperCase();
                if (st === 'REASSIGNED' || Boolean(row.previous_assignment_id)) {
                    reassignedEvents++;
                    if (key) reassignedCaseKeys.add(key);
                }
            }

            return {
                currentAssignments: caseMap.size,
                reassignedCases: reassignedCaseKeys.size || reassignedEvents,
                reassignedEvents,
            };
        };

        if (callerCtx.isSubAdmin) {
            const allPatients = allUsers.filter(u => String(u.role || 'Patient').toLowerCase() === 'patient');
            const allowedPatients = allPatients.filter(p =>
                SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, p).allowed
            );
            const allowedPatientIds = new Set(allowedPatients.map(p => String(p.id)));
            const patientMap = new Map(allPatients.map(p => [String(p.id), p]));

            const scopedHistory = allHistory.filter(h => {
                if (h.patient_id && allowedPatientIds.has(String(h.patient_id))) return true;
                const p = h.patient_id ? patientMap.get(String(h.patient_id)) : null;
                if (p) return false;
                return Boolean(h.district_id && callerCtx.assignedDistrictIds.has(String(h.district_id).trim().toLowerCase()));
            });

            const scopedProblemRequests = problemRequests.filter(r => {
                const p = r.patient_id ? patientMap.get(String(r.patient_id)) : null;
                const locPayload = {
                    districtId: p?.district_id || p?.districtId || r.district_id || null,
                    district: p?.district || r.district || null,
                    city: p?.city || r.city || '',
                    state: p?.state || r.state || '',
                    pincode: p?.pincode || r.pincode || '',
                    device_token: p?.device_token || null
                };
                return SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, locPayload).allowed;
            });

            const pendingDoctorAssignments = scopedProblemRequests.filter(r =>
                r.status === 'PENDING_ADMIN_REVIEW' || r.status === 'PENDING' || r.status === 'SUBMITTED'
            ).length;
            const assignedPatientSet = new Set(scopedHistory.map(h => String(h.patient_id || '')).filter(Boolean));
            const directCount = scopedHistory.filter(a => a.assignment_source === ASSIGNMENT_SOURCES.PATIENT_DIRECT_BOOKING).length;
            const adminCount = scopedHistory.filter(a => a.assignment_source === ASSIGNMENT_SOURCES.MAIN_ADMIN_ASSIGNMENT).length;
            const subAdminCount = scopedHistory.filter(a => a.assignment_source === ASSIGNMENT_SOURCES.SUB_ADMIN_ASSIGNMENT).length;
            const breakdown = computeCaseBreakdown(scopedHistory);

            return res.json({
                success: true,
                statistics: {
                    totalPatients: allowedPatients.length,
                    totalSubAdmins: 1,
                    activeSubAdmins: 1,
                    totalDistricts: callerCtx.assignedDistricts.length,
                    totalAssignedPatients: assignedPatientSet.size,
                    directPatientBookings: directCount,
                    directBookings: directCount,
                    adminAssignments: adminCount,
                    mainAdminAssignments: adminCount,
                    subAdminAssignments: subAdminCount,
                    currentAssignments: breakdown.currentAssignments,
                    reassignedCases: breakdown.reassignedCases,
                    pendingDoctorAssignments,
                    totalRequests: scopedProblemRequests.length,
                    totalAssignments: scopedHistory.length
                }
            });
        }

        const stats = await PatientAssignmentHistory.getStatistics();
        const allPatients = allUsers.filter(u => String(u.role || 'Patient').toLowerCase() === 'patient');
        const subAdmins = allUsers.filter(u => isCoordinatorOrSubAdminRole(u.role));
        const activeSubAdmins = subAdmins.filter(s => (s.status || 'ACTIVE').toUpperCase() === 'ACTIVE');

        // Count pending doctor problem requests
        const pendingDoctorAssignments = problemRequests.filter(r => r.status === 'PENDING_ADMIN_REVIEW' || r.status === 'PENDING' || r.status === 'SUBMITTED').length;
        const breakdown = computeCaseBreakdown(allHistory);

        res.json({
            success: true,
            statistics: {
                totalPatients: allPatients.length,
                totalSubAdmins: subAdmins.length,
                activeSubAdmins: activeSubAdmins.length,
                totalDistricts: allDistricts.length,
                totalAssignedPatients: stats.totalAssignedPatients,
                directPatientBookings: stats.directBookings,
                directBookings: stats.directBookings,
                adminAssignments: stats.adminAssignments,
                mainAdminAssignments: stats.adminAssignments,
                subAdminAssignments: stats.subAdminAssignments,
                currentAssignments: breakdown.currentAssignments,
                reassignedCases: breakdown.reassignedCases,
                pendingDoctorAssignments,
                totalRequests: problemRequests.length,
                totalAssignments: stats.totalAssignments
            }
        });
    } catch (err) {
        console.error('Get Assignment Statistics Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to retrieve assignment statistics.' });
    }
};

// 6. GET DISTRICT-WISE COMPREHENSIVE REPORTS (District-Scoped for Sub-Admin)
exports.getDistrictReports = async (req, res) => {
    try {
        const callerCtx = await resolveCallerAccessContext(req);
        let districts = await District.find({});
        if (callerCtx.isSubAdmin) {
            districts = districts.filter(d => callerCtx.assignedDistrictIds.has(String(d.id).trim().toLowerCase()));
        }

        const allUsers = await User.find({});
        const allDoctors = await Dentist.find({});
        const allClinics = await Clinic.find({}).catch(() => []);
        const allHistory = await PatientAssignmentHistory.getHistory();

        const reports = [];
        for (const dist of districts) {
            const dName = dist.name.toLowerCase();
            const dId = dist.id;
            const dIdLower = String(dId).toLowerCase();

            // Sub-admins in district
            const subAdminIds = await SubAdminDistrict.getSubAdminsForDistrict(dId);

            // Patients belonging strictly to this district by resolved districtId or canonical district name
            const districtPatients = allUsers.filter(u => {
                if (u.role && u.role.toLowerCase() !== 'patient') return false;
                const resolved = District.resolvePatientDistrictStrict(u);
                if (!resolved.isVerified) return false;
                if (resolved.districtId && String(resolved.districtId).toLowerCase() === dIdLower) return true;
                const resolvedDistName = resolved.districtName || resolved.district;
                return Boolean(resolvedDistName && String(resolvedDistName).toLowerCase() === dName);
            });

            // Doctors practicing in this district
            const districtDoctors = allDoctors.filter(d => {
                const resolved = District.resolveDistrictFromLocation({
                    districtId: d.district_id,
                    district: d.district,
                    city: d.city,
                    state: d.state,
                    pincode: d.pincode
                });
                if (!resolved.isVerified) return false;
                if (resolved.districtId && String(resolved.districtId).toLowerCase() === dIdLower) return true;
                const resolvedDistName = resolved.districtName || resolved.district;
                return Boolean(resolvedDistName && String(resolvedDistName).toLowerCase() === dName);
            });

            // Clinics operating in this district
            const districtClinics = (Array.isArray(allClinics) ? allClinics : []).filter(c => {
                if (c.district_id && String(c.district_id).toLowerCase() === dIdLower) return true;
                const resolved = District.resolveDistrictFromLocation({
                    districtId: c.district_id,
                    district: c.district,
                    city: c.city || c.location,
                    state: c.state,
                    pincode: c.pincode
                });
                if (!resolved.isVerified) return false;
                if (resolved.districtId && String(resolved.districtId).toLowerCase() === dIdLower) return true;
                const resolvedDistName = resolved.districtName || resolved.district;
                return Boolean(resolvedDistName && String(resolvedDistName).toLowerCase() === dName);
            });

            // Assignments in this district
            const districtAssignments = allHistory.filter(h => {
                if (h.district_id && String(h.district_id).toLowerCase() === dIdLower) return true;
                if (h.district_name && h.district_name.toLowerCase() === dName) return true;
                return false;
            });

            reports.push({
                district_id: dId,
                district_name: dist.name,
                state: dist.state,
                is_active: dist.is_active,
                total_patients: districtPatients.length,
                total_doctors: districtDoctors.length,
                total_clinics: districtClinics.length,
                total_sub_admins: subAdminIds.length,
                total_assignments: districtAssignments.length,
                direct_bookings: districtAssignments.filter(a => a.assignment_source === ASSIGNMENT_SOURCES.PATIENT_DIRECT_BOOKING).length,
                admin_assignments: districtAssignments.filter(a => a.assignment_source === ASSIGNMENT_SOURCES.MAIN_ADMIN_ASSIGNMENT).length,
                sub_admin_assignments: districtAssignments.filter(a => a.assignment_source === ASSIGNMENT_SOURCES.SUB_ADMIN_ASSIGNMENT).length
            });
        }

        res.json({
            success: true,
            count: reports.length,
            reports
        });
    } catch (err) {
        console.error('Get District Reports Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to retrieve district reports.' });
    }
};


registerLazyModule("controllers/assignmentController", module.exports);
export default module.exports;
