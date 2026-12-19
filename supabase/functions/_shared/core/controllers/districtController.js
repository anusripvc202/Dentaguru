// Auto-ported from backend/src/controllers/districtController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../models/Schemas.js';
import __dep_1 from '../config/secrets.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../models/Schemas": return __dep_0;
    case "../config/secrets": return __dep_1;
    case "../middleware/auth": return getLazyModule("middleware/auth");
    case "../utils/accountStatusHelper": return getLazyModule("utils/accountStatusHelper");
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/districtController`);
  }
}

// =============================================================================
// GS HEALTH – DISTRICT MANAGEMENT CONTROLLER
// Module: Multiple District Management & Sub-Admin District Mappings
// =============================================================================

const { District, SubAdminDistrict, User } = require('../models/Schemas');
const { isCloudEnv } = require('../config/secrets');

// 1. GET ALL ACTIVE DISTRICTS (Public & Authenticated)
exports.getDistricts = async (req, res) => {
    try {
        const { state, search } = req.query;
        const districts = await District.find({ is_active: true, state, search });
        res.json({
            success: true,
            count: districts.length,
            districts
        });
    } catch (err) {
        console.error('Get Districts Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to retrieve districts.' });
    }
};

// 2. GET ALL DISTRICTS WITH STATS (Main Admin)
exports.getAdminDistricts = async (req, res) => {
    try {
        const districts = await District.find({});
        const result = [];

        const [allUsers, allDentists] = await Promise.all([
            User.find({}).catch(() => []),
            require('../models/Schemas').Dentist.find({}).catch(() => []),
        ]);

        for (const dist of districts) {
            const subAdminIds = await SubAdminDistrict.getSubAdminsForDistrict(dist.id);
            // Count active sub-admins
            let activeSubAdminCount = 0;
            for (const sId of subAdminIds) {
                const u = await User.findById(sId);
                if (u && (u.status === 'ACTIVE' || !u.status)) activeSubAdminCount++;
            }

            const assignedPatientsCount = (allUsers || []).filter((u) => {
                if (String(u?.role || '').trim().toLowerCase() !== 'patient') return false;
                if (String(u?.status || '').trim().toUpperCase() === 'DELETED' || u?.is_deleted) return false;
                return SubAdminDistrict.canSubAdminAccessPatientSync([dist], u).allowed;
            }).length;

            const userById = new Map((allUsers || []).map((u) => [String(u.id || '').trim(), u]));
            const distNameLower = String(dist.name || '').trim().toLowerCase();
            const assignedDoctorsCount = (allDentists || []).filter((d) => {
                if (!d || d.is_deleted || String(d.status || '').trim().toUpperCase() === 'DELETED') return false;
                const dUser = d.user_id ? userById.get(String(d.user_id).trim()) : null;
                const dDistId = String(d.district_id || dUser?.district_id || '').trim();
                if (dDistId) return dDistId === String(dist.id).trim();
                const dDistName = String(d.district || dUser?.district || '').trim().toLowerCase();
                return dDistName ? dDistName === distNameLower : false;
            }).length;

            result.push({
                ...dist,
                sub_admins_count: subAdminIds.length,
                active_sub_admins_count: activeSubAdminCount,
                assigned_sub_admins_count: subAdminIds.length,
                assigned_doctors_count: assignedDoctorsCount,
                assigned_patients_count: assignedPatientsCount,
                doctors_count: assignedDoctorsCount,
                patients_count: assignedPatientsCount,
            });
        }

        res.json({
            success: true,
            count: result.length,
            districts: result
        });
    } catch (err) {
        console.error('Get Admin Districts Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to retrieve admin districts.' });
    }
};

// 3. CREATE NEW DISTRICT (Main Admin)
exports.createDistrict = async (req, res) => {
    try {
        const { name, state, country, is_active } = req.body;
        const normalizedName = (name || '').trim();
        if (!normalizedName) {
            return res.status(400).json({ success: false, message: 'District name is required.' });
        }

        const existing = await District.findOne({ name: normalizedName });
        if (existing) {
            return res.status(409).json({ success: false, message: `District '${normalizedName}' already exists.` });
        }

        const district = await District.create({
            name: normalizedName,
            state: (state || 'Telangana').trim(),
            country: (country || 'India').trim(),
            is_active: is_active !== undefined ? is_active : true
        });

        res.status(201).json({
            success: true,
            message: `District '${district.name}' created successfully.`,
            district
        });
    } catch (err) {
        console.error('Create District Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to create district.' });
    }
};

// 4. UPDATE DISTRICT (Main Admin)
exports.updateDistrict = async (req, res) => {
    try {
        const { id } = req.params;
        const { name, state, country, is_active } = req.body;

        const target = await District.findById(id);
        if (!target) {
            return res.status(404).json({ success: false, message: 'District not found.' });
        }

        const updates = {};
        if (name !== undefined) {
            const cleanDistrictName = String(name || '').trim();
            if (!cleanDistrictName) {
                return res.status(400).json({ success: false, message: 'District name cannot be empty.' });
            }
            updates.name = cleanDistrictName;
        }
        if (state !== undefined) updates.state = (state || '').trim();
        if (country !== undefined) updates.country = (country || '').trim();
        if (is_active !== undefined) updates.is_active = is_active;

        const updated = await District.findByIdAndUpdate(id, updates);
        res.json({
            success: true,
            message: 'District updated successfully.',
            district: updated
        });
    } catch (err) {
        console.error('Update District Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to update district.' });
    }
};

// 5. TOGGLE DISTRICT STATUS (Main Admin)
exports.toggleDistrictStatus = async (req, res) => {
    try {
        const { id } = req.params;
        const { is_active } = req.body;

        const target = await District.findById(id);
        if (!target) {
            return res.status(404).json({ success: false, message: 'District not found.' });
        }

        const newStatus = is_active !== undefined ? is_active : !target.is_active;
        const updated = await District.findByIdAndUpdate(id, { is_active: newStatus });

        res.json({
            success: true,
            message: `District '${updated.name}' is now ${newStatus ? 'Active' : 'Inactive'}.`,
            district: updated
        });
    } catch (err) {
        console.error('Toggle District Status Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to toggle district status.' });
    }
};

// 6. GET SUB-ADMIN'S ASSIGNED DISTRICTS
exports.getSubAdminDistricts = async (req, res) => {
    try {
        const { id } = req.params; // Sub-admin user ID
        if (req.user) {
            const roleLower = (req.user.role || '').toString().trim().toLowerCase();
            const isMainAdmin = roleLower === 'admin' || roleLower === 'primaryadmin' || roleLower === 'primary_admin' || roleLower === 'superadmin' || roleLower === 'super_admin';
            const isOwnerSubAdmin = String(req.user.id || '').trim() === String(id || '').trim();
            if (!isMainAdmin && !isOwnerSubAdmin) {
                return res.status(403).json({ success: false, message: 'Access Denied: You can only view your own assigned districts.' });
            }
        } else if (isCloudEnv() || process.env.NODE_ENV !== 'test' || !req.headers?.['x-user-id']) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }
        const districts = await SubAdminDistrict.getDistrictsForSubAdmin(id);
        res.json({
            success: true,
            count: districts.length,
            districts
        });
    } catch (err) {
        console.error('Get Sub-Admin Districts Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to retrieve coordinator districts.' });
    }
};

// 7. ASSIGN MULTIPLE DISTRICTS TO SUB-ADMIN (Main Admin)
exports.assignSubAdminDistricts = async (req, res) => {
    try {
        const { id } = req.params; // Sub-admin user ID
        const { districtIds } = req.body;

        if (!Array.isArray(districtIds)) {
            return res.status(400).json({ success: false, message: 'districtIds must be an array of district IDs.' });
        }

        const targetUser = await User.findById(id);
        if (!targetUser) {
            return res.status(404).json({ success: false, message: 'Coordinator user not found.' });
        }

        const assignedBy = req.user ? req.user.id : null;
        const assignedDistricts = await SubAdminDistrict.assignDistrictsToSubAdmin(id, districtIds, assignedBy);

        res.json({
            success: true,
            message: `Assigned ${assignedDistricts.length} district(s) to ${targetUser.name}.`,
            districts: assignedDistricts
        });
    } catch (err) {
        console.error('Assign Sub-Admin Districts Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to assign districts to coordinator.' });
    }
};

// 8. REMOVE DISTRICT FROM SUB-ADMIN (Main Admin)
exports.removeSubAdminDistrict = async (req, res) => {
    try {
        const { id, districtId } = req.params;
        const removed = await SubAdminDistrict.removeDistrictFromSubAdmin(id, districtId);
        if (!removed) {
            return res.status(404).json({ success: false, message: 'District mapping not found for this coordinator.' });
        }

        res.json({
            success: true,
            message: 'District removed successfully from Coordinator.'
        });
    } catch (err) {
        console.error('Remove Sub-Admin District Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to remove district from coordinator.' });
    }
};

// 9. COORDINATOR DISTRICT-SCOPED DASHBOARD SUMMARY (Read-Only, Backend-Enforced)
exports.getCoordinatorDashboard = async (req, res) => {
    try {
        const { resolveCallerAccessContext } = require('../middleware/auth');
        const {
            Clinic,
            Dentist,
            Appointment,
            Referral,
            PatientProblemRequest,
            PatientAssignmentHistory
        } = require('../models/Schemas');
        const { isRecordDeleted } = require('../utils/accountStatusHelper');

        const callerCtx = await resolveCallerAccessContext(req);
        if (!callerCtx.user || !callerCtx.userId) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }
        if (!callerCtx.isMainAdmin && !callerCtx.isSubAdmin) {
            return res.status(403).json({
                success: false,
                code: 'ROLE_FORBIDDEN',
                message: 'Access Denied: Coordinator or Admin role required.'
            });
        }

        if (typeof District.ensureHydrated === 'function') {
            await District.ensureHydrated().catch(() => { });
        }

        // Strict District ID authorization check for Coordinators
        const reqDistrictId = String(req.query.districtId || req.query.district_id || '').trim();
        const reqDistrictName = String(req.query.district || '').trim();
        let effectiveFilterDistricts = callerCtx.isSubAdmin ? callerCtx.assignedDistricts : [];

        if (reqDistrictId || reqDistrictName) {
            if (reqDistrictId.toLowerCase() !== 'all' && reqDistrictName.toLowerCase() !== 'all') {
                let targetIdLower = reqDistrictId.toLowerCase();
                if (!targetIdLower && reqDistrictName) {
                    const resolved = District.resolveDistrictFromLocation({ district: reqDistrictName });
                    targetIdLower = resolved?.districtId ? String(resolved.districtId).toLowerCase() : '__unmatched__';
                }
                if (callerCtx.isSubAdmin && !callerCtx.assignedDistrictIds.has(targetIdLower)) {
                    return res.status(403).json({
                        success: false,
                        code: 'DISTRICT_ACCESS_DENIED',
                        message: 'Access Denied: You cannot view dashboard metrics outside your assigned district.'
                    });
                }
                if (callerCtx.isMainAdmin && targetIdLower && targetIdLower !== '__unmatched__') {
                    effectiveFilterDistricts = [{ id: targetIdLower }];
                }
            }
        }

        const shouldFilterByDistrict = callerCtx.isSubAdmin || effectiveFilterDistricts.length > 0;

        const [rawPatients, rawDoctors, rawClinics, rawAppointments, rawReferrals, rawRequests, rawHistory] =
            await Promise.all([
                User.find({ role: 'Patient' }).catch(() => []),
                Dentist.find({}).catch(() => []),
                Clinic.find({}).catch(() => []),
                Appointment.find({}).catch(() => []),
                Referral.find({}).catch(() => []),
                PatientProblemRequest.find({}).catch(() => []),
                PatientAssignmentHistory.getHistory({}).catch(() => [])
            ]);

        const activePatients = (rawPatients || []).filter(p => p && !isRecordDeleted(p));
        const activeClinics = (rawClinics || []).filter(c => c && !isRecordDeleted(c));
        const activeDoctors = (rawDoctors || []).filter(d => d && !isRecordDeleted(d));

        const clinicsById = new Map();
        for (const c of activeClinics) {
            if (c?.id) clinicsById.set(String(c.id).trim(), c);
        }
        const patientsById = new Map();
        for (const p of activePatients) {
            if (p?.id) patientsById.set(String(p.id).trim(), p);
        }
        const doctorsById = new Map();
        for (const d of activeDoctors) {
            if (d?.id) doctorsById.set(String(d.id).trim(), d);
            if (d?.user_id) doctorsById.set(String(d.user_id).trim(), d);
        }

        let unmappedPatients = 0;
        let unmappedDoctors = 0;
        let unmappedClinics = 0;

        const scopedPatients = activePatients.filter(p => {
            const r = District.resolvePatientDistrictStrict(p);
            if (!r.isVerified) unmappedPatients++;
            if (!shouldFilterByDistrict) return true;
            return SubAdminDistrict.canSubAdminAccessPatientSync(effectiveFilterDistricts, p).allowed;
        });

        const scopedClinics = activeClinics.filter(c => {
            const r = District.resolveClinicDistrictStrict(c);
            if (!r.isVerified) unmappedClinics++;
            if (!shouldFilterByDistrict) return true;
            return SubAdminDistrict.canSubAdminAccessClinicSync(effectiveFilterDistricts, c).allowed;
        });

        const scopedDoctors = activeDoctors.filter(d => {
            const r = District.resolveDoctorDistrictStrict(d, clinicsById);
            if (!r.isVerified) unmappedDoctors++;
            if (!shouldFilterByDistrict) return true;
            return SubAdminDistrict.canSubAdminAccessDoctorSync(effectiveFilterDistricts, d, clinicsById).allowed;
        });

        const scopedPatientIds = new Set(scopedPatients.map(p => String(p.id).trim()));
        const scopedDoctorIds = new Set();
        for (const d of scopedDoctors) {
            if (d.id) scopedDoctorIds.add(String(d.id).trim());
            if (d.user_id) scopedDoctorIds.add(String(d.user_id).trim());
        }
        const scopedClinicIds = new Set(scopedClinics.map(c => String(c.id).trim()));

        const scopedAppointments = (rawAppointments || []).filter(a => {
            if (!a) return false;
            if (!shouldFilterByDistrict) return true;
            const pid = String(a.patient_id || a.patientId || '').trim();
            if (pid && scopedPatientIds.has(pid)) return true;
            const pat = pid ? patientsById.get(pid) : null;
            if (pat && SubAdminDistrict.canSubAdminAccessPatientSync(effectiveFilterDistricts, pat).allowed) return true;
            const did = String(a.dentist_id || a.dentistId || '').trim();
            if (did && scopedDoctorIds.has(did)) return true;
            const cid = String(a.clinic_id || a.clinicId || '').trim();
            if (cid && scopedClinicIds.has(cid)) return true;
            return false;
        });

        const scopedReferrals = (rawReferrals || []).filter(r => {
            if (!r) return false;
            if (!shouldFilterByDistrict) return true;
            if (SubAdminDistrict.canSubAdminAccessPatientSync(effectiveFilterDistricts, {
                districtId: r.patient_district_id || r.district_id,
                district: r.referred_patient_district || r.district,
                city: r.referred_patient_city || r.city,
                state: r.referred_patient_state || r.state,
                pincode: r.referred_patient_pincode || r.pincode
            }).allowed) return true;
            const pid = String(r.referred_patient_id || r.patient_id || '').trim();
            if (pid && scopedPatientIds.has(pid)) return true;
            return false;
        });

        const scopedRequests = (rawRequests || []).filter(r => {
            if (!r) return false;
            if (!shouldFilterByDistrict) return true;
            if (SubAdminDistrict.canSubAdminAccessPatientSync(effectiveFilterDistricts, r).allowed) return true;
            const pid = String(r.patient_id || r.patientId || '').trim();
            if (pid && scopedPatientIds.has(pid)) return true;
            return false;
        });

        const scopedAssignments = (rawHistory || []).filter(h => {
            if (!h) return false;
            if (!shouldFilterByDistrict) return true;
            const hDistId = String(h.district_id || h.districtId || '').trim();
            if (hDistId && SubAdminDistrict._buildAllowedDistrictIdSet(effectiveFilterDistricts).has(hDistId.toLowerCase())) {
                return true;
            }
            const pid = String(h.patient_id || h.patientId || '').trim();
            if (pid && scopedPatientIds.has(pid)) return true;
            return false;
        });

        const normStatus = (s) => String(s || '').trim().toLowerCase().replace(/_/g, ' ');
        const hasDoctor = (r) => Boolean(
            (r.assigned_doctor_id && String(r.assigned_doctor_id).trim()) ||
            (r.assigned_doctor_name && String(r.assigned_doctor_name).trim() && String(r.assigned_doctor_name).trim().toLowerCase() !== 'null')
        );
        const isResolvedStatus = (s) => ['completed', 'resolved', 'closed'].includes(normStatus(s));
        const isCancelledStatus = (s) => ['cancelled', 'canceled', 'rejected'].includes(normStatus(s));

        const pendingRequests = scopedRequests.filter(r => !hasDoctor(r) && !isResolvedStatus(r.status) && !isCancelledStatus(r.status)).length;
        const assignedRequests = scopedRequests.filter(r => hasDoctor(r) && !isResolvedStatus(r.status) && !isCancelledStatus(r.status)).length;
        const completedConsultations =
            scopedRequests.filter(r => isResolvedStatus(r.status)).length +
            scopedAppointments.filter(a => normStatus(a.status) === 'completed').length;
        const unresolvedRequests = scopedRequests.filter(r => !isResolvedStatus(r.status) && !isCancelledStatus(r.status)).length;

        res.json({
            success: true,
            scope: callerCtx.isSubAdmin ? 'coordinator_district' : 'admin_global',
            assignedDistricts: callerCtx.assignedDistricts || [],
            metrics: {
                totalPatients: scopedPatients.length,
                totalDoctors: scopedDoctors.length,
                totalClinics: scopedClinics.length,
                totalAppointments: scopedAppointments.length,
                totalReferrals: scopedReferrals.length,
                pendingRequests,
                assignedRequests,
                completedConsultations,
                unresolvedRequests,
                recentAssignmentsCount: scopedAssignments.length
            },
            unresolvedDistrictMappings: {
                patients: unmappedPatients,
                doctors: unmappedDoctors,
                clinics: unmappedClinics
            },
            recentAssignments: scopedAssignments.slice(0, 10).map((h) => {
                const pid = String(h?.patient_id || h?.patientId || '').trim();
                const did = String(h?.doctor_id || h?.doctorId || '').trim();
                const pObj = pid ? patientsById.get(pid) : null;
                const dObj = did ? doctorsById.get(did) : null;
                const cid = String(h?.clinic_id || dObj?.clinic_id || '').trim();
                const cObj = cid ? clinicsById.get(cid) : null;

                const rawP = String(h?.patient_name || h?.patientName || h?.patient?.name || '').trim();
                const resolvedP = (rawP && rawP.toLowerCase() !== 'patient')
                    ? rawP
                    : (pObj?.name && String(pObj.name).trim().toLowerCase() !== 'patient'
                        ? String(pObj.name).trim()
                        : (rawP || 'Patient'));
                const rawD = String(h?.doctor_name || h?.doctorName || h?.dentist_name || '').trim();
                const docCandidate = String(dObj?.users?.name || dObj?.name || rawD || '').trim();
                const resolvedD = docCandidate
                    ? (/^dr\.?\s/i.test(docCandidate) ? docCandidate : `Dr. ${docCandidate}`)
                    : 'Doctor';
                const resolvedC = String(h?.clinic_name || h?.clinicName || dObj?.clinics?.clinic_name || cObj?.clinic_name || cObj?.name || '').trim();

                return {
                    ...h,
                    patient_name: resolvedP,
                    patientName: resolvedP,
                    doctor_name: resolvedD,
                    doctorName: resolvedD,
                    dentist_name: resolvedD,
                    clinic_name: resolvedC,
                    clinicName: resolvedC,
                };
            })
        });
    } catch (err) {
        console.error('Coordinator Dashboard Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to load coordinator dashboard summary.' });
    }
};


registerLazyModule("controllers/districtController", module.exports);
export default module.exports;
