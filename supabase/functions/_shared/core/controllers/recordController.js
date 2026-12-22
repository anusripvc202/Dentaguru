// Auto-ported from backend/src/controllers/recordController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../models/Schemas.js';
import __dep_1 from '../services/supabaseStorageService.js';
import __dep_2 from '../middleware/auth.js';
import __dep_3 from '../utils/doctorPatientAccessHelper.js';
import __dep_4 from '../utils/paginationHelper.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../models/Schemas": return __dep_0;
    case "../services/supabaseStorageService": return __dep_1;
    case "../middleware/auth": return __dep_2;
    case "../utils/doctorPatientAccessHelper": return __dep_3;
    case "../utils/paginationHelper": return __dep_4;
    case "../utils/clinicPatientAccessHelper": return getLazyModule("utils/clinicPatientAccessHelper");
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/recordController`);
  }
}

const {
    User,
    Dentist,
    Clinic,
    MedicalRecord,
    Notification,
    SubAdminDistrict,
    resolveUserUuid,
    resolveDentistIds
} = require('../models/Schemas');
const supabaseStorageService = require('../services/supabaseStorageService');
const { resolveCallerAccessContext } = require('../middleware/auth');
const { isPatientAuthorizedForDoctor } = require('../utils/doctorPatientAccessHelper');
const { parsePaginationParams, paginateArray } = require('../utils/paginationHelper');

function normalizeCallerRole(role) {
    return String(role || '').trim().toLowerCase();
}

function isMainAdminRole(roleLower) {
    return ['admin', 'main_admin', 'mainadmin', 'primaryadmin', 'primary_admin', 'superadmin', 'super_admin'].includes(roleLower);
}

function isSubAdminRole(roleLower) {
    return ['sub-admin', 'subadmin', 'sub_admin', 'coordinator', 'district_coordinator'].includes(roleLower);
}

function isDoctorRole(roleLower) {
    return roleLower === 'dentist' || roleLower === 'doctor';
}

function isClinicRole(roleLower) {
    return roleLower === 'clinic' || roleLower === 'clinic_admin' || roleLower === 'clinic_manager';
}

const ALLOWED_CATEGORIES = [
    'Health Record',
    'Prescription',
    'Medical Report',
    'Lab Report',
    'X-Ray / Scan',
    'Clinical Document',
    'Dental X-ray',
    'Dental Report',
    'Treatment Documents',
    'Other'
];

const ALLOWED_EXTENSIONS = ['jpg', 'jpeg', 'png', 'pdf'];
const ALLOWED_MIME_TYPES = [
    'image/jpeg',
    'image/jpg',
    'image/png',
    'application/pdf'
];
const MAX_FILE_SIZE_BYTES = 20 * 1024 * 1024; // 20 MB

function parseRecordNotes(r) {
    if (!r || !r.notes) return {};
    if (typeof r.notes === 'object') return r.notes;
    try {
        return JSON.parse(r.notes);
    } catch (_) {
        return {};
    }
}

function formatRecord(r, { listView = false } = {}) {
    const parsedNotes = parseRecordNotes(r);
    const patientObj = r.patient && typeof r.patient === 'object' ? r.patient : {};
    const storageKey = parsedNotes.storageKey ||
        (Array.isArray(r.xray_urls) && r.xray_urls.length > 0 ? r.xray_urls[0] : '') ||
        (Array.isArray(r.lab_report_urls) && r.lab_report_urls.length > 0 ? r.lab_report_urls[0] : '');

    const category = parsedNotes.category ||
        (parsedNotes.type === 'xray'
            ? 'Dental X-ray'
            : parsedNotes.type === 'prescription'
                ? 'Prescription'
                : 'Other');

    const title = parsedNotes.title || r.diagnosis || 'Medical Health Record';
    const description = parsedNotes.description !== undefined
        ? parsedNotes.description
        : (parsedNotes.subtitle || '');

    const isInlineDataUri = (val) => typeof val === 'string' && val.trim().toLowerCase().startsWith('data:');
    const rawAttachments = Array.isArray(parsedNotes.attachments)
        ? parsedNotes.attachments
        : [
            ...(Array.isArray(r.xray_urls) ? r.xray_urls : []),
            ...(Array.isArray(r.lab_report_urls) ? r.lab_report_urls : [])
        ].filter(Boolean);
    const hasInlineDocument = isInlineDataUri(storageKey) || rawAttachments.some(isInlineDataUri);
    const safeStorageKey = (listView && isInlineDataUri(storageKey)) ? '' : storageKey;
    const safeAttachments = listView
        ? rawAttachments.filter((a) => !isInlineDataUri(a))
        : rawAttachments;

    const rawNotesName = String(parsedNotes.patientName || parsedNotes.patient_name || '').trim();
    const liveJoinName = String(patientObj.name || patientObj.full_name || '').trim();
    const isPlaceholderName = (val) => {
        const lower = String(val || '').trim().toLowerCase();
        return !lower || lower === 'patient' || lower === 'null' || lower === 'undefined';
    };
    const resolvedRecordPatientName = !isPlaceholderName(liveJoinName)
        ? liveJoinName
        : (!isPlaceholderName(rawNotesName) ? rawNotesName : (liveJoinName || rawNotesName || ''));

    return {
        id: r.id,
        patientId: r.patient_id,
        patientName: resolvedRecordPatientName,
        patient_name: resolvedRecordPatientName,
        dentistId: r.dentist_id || parsedNotes.dentistId || null,
        appointmentId: r.appointment_id || parsedNotes.appointmentId || null,
        referralId: parsedNotes.referralId || '',
        recordSource: parsedNotes.recordSource || (parsedNotes.fileName ? 'patient_upload' : 'doctor_issued'),
        type: parsedNotes.type || (category === 'Dental X-ray' ? 'xray' : category === 'Prescription' ? 'prescription' : 'document'),
        title,
        category,
        specialty: parsedNotes.specialty || '',
        department: parsedNotes.department || '',
        diagnosis: parsedNotes.diagnosis || r.diagnosis || title,
        symptoms: parsedNotes.symptoms || '',
        treatment: parsedNotes.treatment || parsedNotes.treatmentPlan || parsedNotes.treatmentNotes || '',
        treatmentPlan: parsedNotes.treatmentPlan || parsedNotes.treatment || '',
        treatmentNotes: parsedNotes.treatmentNotes || parsedNotes.description || '',
        attachments: safeAttachments,
        clinicalSections: parsedNotes.clinicalSections && typeof parsedNotes.clinicalSections === 'object' ? parsedNotes.clinicalSections : {},
        followUpDate: parsedNotes.followUpDate || '',
        instructions: parsedNotes.instructions || '',
        approvedByDoctor: parsedNotes.approvedByDoctor === true,
        doctorQualification: parsedNotes.doctorQualification || '',
        description,
        subtitle: parsedNotes.subtitle || description || category,
        doctorName: parsedNotes.doctorName || parsedNotes.doctor_name || '',
        clinicName: parsedNotes.clinicName || parsedNotes.clinic_name || parsedNotes.hospitalOrLabName || '',
        hospitalOrLabName: parsedNotes.hospitalOrLabName || parsedNotes.clinicName || parsedNotes.clinic_name || '',
        recordDate: parsedNotes.recordDate || '',
        captureSource: parsedNotes.captureSource || (parsedNotes.fileName ? 'file_upload' : 'doctor_issued'),
        pageCount: Number(parsedNotes.pageCount || 1),
        fileName: parsedNotes.fileName || '',
        fileType: (parsedNotes.fileType || '').toString().toUpperCase(),
        mimeType: parsedNotes.mimeType || '',
        fileSize: Number(parsedNotes.fileSize || 0),
        storageKey: safeStorageKey,
        storageProvider: parsedNotes.storageProvider || 'supabase',
        ...(listView && hasInlineDocument ? { hasInlineDocument: true, requiresDetailFetch: true } : {}),
        sharedWith: Array.isArray(parsedNotes.sharedWith) ? parsedNotes.sharedWith : [],
        sharedWithClinics: Array.isArray(parsedNotes.sharedWithClinics) ? parsedNotes.sharedWithClinics : [],
        shareAuditLog: listView ? [] : (Array.isArray(parsedNotes.shareAuditLog) ? parsedNotes.shareAuditLog : []),
        date: parsedNotes.uploadedAt || r.created_at,
        uploadedAt: parsedNotes.uploadedAt || r.created_at,
        updatedAt: parsedNotes.updatedAt || r.updated_at || r.created_at,
        items: Array.isArray(r.prescriptions) ? r.prescriptions : []
    };
}

function isDoctorAuthorizedForRecord(formattedRecord, doctorIdentifiersSet) {
    if (!formattedRecord || !doctorIdentifiersSet || doctorIdentifiersSet.size === 0) return false;
    const sharedWith = Array.isArray(formattedRecord.sharedWith) ? formattedRecord.sharedWith : [];
    for (const share of sharedWith) {
        if (!share) continue;
        const dId = String(share.doctorId || '').trim().toLowerCase();
        const dUserId = String(share.doctorUserId || '').trim().toLowerCase();
        const dEmail = String(share.doctorEmail || '').trim().toLowerCase();
        if ((dId && doctorIdentifiersSet.has(dId)) ||
            (dUserId && doctorIdentifiersSet.has(dUserId)) ||
            (dEmail && doctorIdentifiersSet.has(dEmail))) {
            return true;
        }
    }
    return false;
}

function isClinicAuthorizedForRecord(formattedRecord, clinicIdentifiersSet) {
    if (!formattedRecord || !clinicIdentifiersSet || clinicIdentifiersSet.size === 0) return false;
    const sharedWithClinics = Array.isArray(formattedRecord.sharedWithClinics) ? formattedRecord.sharedWithClinics : [];
    for (const share of sharedWithClinics) {
        if (!share) continue;
        const cId = String(share.clinicId || '').trim().toLowerCase();
        const cUserId = String(share.clinicUserId || '').trim().toLowerCase();
        const cEmail = String(share.clinicEmail || '').trim().toLowerCase();
        if ((cId && clinicIdentifiersSet.has(cId)) ||
            (cUserId && clinicIdentifiersSet.has(cUserId)) ||
            (cEmail && clinicIdentifiersSet.has(cEmail))) {
            return true;
        }
    }
    return false;
}

function findMatchingClinicShare(formattedRecord, clinicIdentifiersSet) {
    const sharedWithClinics = Array.isArray(formattedRecord?.sharedWithClinics) ? formattedRecord.sharedWithClinics : [];
    for (const share of sharedWithClinics) {
        if (!share) continue;
        const cId = String(share.clinicId || '').trim().toLowerCase();
        const cUserId = String(share.clinicUserId || '').trim().toLowerCase();
        const cEmail = String(share.clinicEmail || '').trim().toLowerCase();
        if ((cId && clinicIdentifiersSet.has(cId)) ||
            (cUserId && clinicIdentifiersSet.has(cUserId)) ||
            (cEmail && clinicIdentifiersSet.has(cEmail))) {
            return share;
        }
    }
    return null;
}

function sanitizeRecordForClinicViewer(formattedRecord, clinicIdentifiersSet) {
    const matchShare = findMatchingClinicShare(formattedRecord, clinicIdentifiersSet);
    const { shareAuditLog, ...rest } = formattedRecord;
    return {
        ...rest,
        sharedWith: [],
        sharedWithClinics: matchShare ? [matchShare] : [],
        sharedAt: matchShare?.sharedAt || formattedRecord.updatedAt || formattedRecord.date,
        sharedByPatientId: matchShare?.sharedByPatientId || formattedRecord.patientId,
        sharedByPatientName: matchShare?.sharedByPatientName || formattedRecord.patientName || 'Patient',
        clinicShareMeta: matchShare || null,
    };
}

async function buildClinicIdentifierSet(rawClinicId, reqUser) {
    const ids = new Set();
    const candidates = [
        rawClinicId,
        reqUser?.id,
        reqUser?.email
    ].filter(Boolean);

    for (const c of candidates) {
        const clean = String(c).trim();
        if (!clean) continue;
        ids.add(clean.toLowerCase());
        try {
            let clinicRow = await Clinic.findOne({ user_id: clean }).catch(() => null);
            if (!clinicRow) {
                clinicRow = await Clinic.findById(clean).catch(() => null);
            }
            if (clinicRow) {
                if (clinicRow.id) ids.add(String(clinicRow.id).trim().toLowerCase());
                if (clinicRow.user_id) ids.add(String(clinicRow.user_id).trim().toLowerCase());
                if (clinicRow.email) ids.add(String(clinicRow.email).trim().toLowerCase());
                if (clinicRow.users?.email) ids.add(String(clinicRow.users.email).trim().toLowerCase());
            }
        } catch (_) {}
    }
    return ids;
}

async function buildDoctorIdentifierSet(rawDoctorId, reqUser) {
    const ids = new Set();
    const candidates = [
        rawDoctorId,
        reqUser?.id,
        reqUser?.email
    ].filter(Boolean);

    for (const c of candidates) {
        const clean = String(c).trim();
        if (!clean) continue;
        ids.add(clean.toLowerCase());
        try {
            const resolved = await resolveDentistIds(clean);
            if (resolved.dentistTableId) ids.add(String(resolved.dentistTableId).toLowerCase());
            if (resolved.userTableId) ids.add(String(resolved.userTableId).toLowerCase());
            for (const item of (resolved.allIds || [])) {
                if (item) ids.add(String(item).toLowerCase());
            }
        } catch (_) {}
        try {
            const d = await Dentist.findById(clean);
            if (d) {
                if (d.id) ids.add(String(d.id).toLowerCase());
                if (d.user_id) ids.add(String(d.user_id).toLowerCase());
                if (d.users?.email) ids.add(String(d.users.email).toLowerCase());
            }
        } catch (_) {}
    }
    return ids;
}

async function enrichRecordsPatientNames(formattedRecords) {
    const list = Array.isArray(formattedRecords) ? formattedRecords : [];
    const unresolvedIds = [...new Set(
        list
            .filter((r) => r && r.patientId && (!r.patientName || String(r.patientName).trim().toLowerCase() === 'patient'))
            .map((r) => String(r.patientId).trim())
            .filter(Boolean)
    )];
    if (unresolvedIds.length === 0) return list;
    const pMap = new Map();
    await Promise.all(unresolvedIds.map(async (pid) => {
        try {
            const u = await User.findById(pid);
            const nm = String(u?.name || '').trim();
            if (nm && nm.toLowerCase() !== 'patient') {
                pMap.set(pid, nm);
            }
        } catch (_) {}
    }));
    for (const rec of list) {
        const resolved = pMap.get(String(rec.patientId || '').trim());
        if (resolved) {
            rec.patientName = resolved;
            rec.patient_name = resolved;
        }
    }
    return list;
}

// 1. GET ALL RECORDS FOR A PATIENT (OR SHARED WITH DOCTOR)
exports.getPatientRecords = async (req, res) => {
    const { patientId, doctorId, clinicId } = req.query;
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to fetch health records.'
            });
        }

        const callerRole = normalizeCallerRole(req.user.role);
        const callerId = String(req.user.id).trim();
        const callerIsMainAdmin = isMainAdminRole(callerRole);
        const callerIsSubAdmin = isSubAdminRole(callerRole);
        const callerIsDoctor = isDoctorRole(callerRole);
        const callerIsClinic = isClinicRole(callerRole);
        const callerIsPatient = callerRole === 'patient';

        // Strict Clinic isolation: Clinics can ONLY view records explicitly shared with them
        if (callerIsClinic) {
            const clinicIdSet = await buildClinicIdentifierSet(callerId, req.user);
            if (clinicId && !clinicIdSet.has(String(clinicId).trim().toLowerCase())) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only view medical records authorized for your own clinic account.'
                });
            }
            const query = {};
            if (patientId) {
                const resolvedPatientId = await resolveUserUuid(patientId).catch(() => null);
                query.patient_id = resolvedPatientId || patientId;
            }
            const records = await MedicalRecord.find(query);
            const formatted = records
                .map(formatRecord)
                .filter(rec => isClinicAuthorizedForRecord(rec, clinicIdSet))
                .map(rec => sanitizeRecordForClinicViewer(rec, clinicIdSet));
            await enrichRecordsPatientNames(formatted);

            return res.json({
                success: true,
                count: formatted.length,
                records: formatted
            });
        }

        // Strict Doctor isolation: Doctors can ONLY view records they authored or that were explicitly shared with them
        if (callerIsDoctor) {
            const docIdSet = await buildDoctorIdentifierSet(callerId, req.user);
            if (doctorId && !docIdSet.has(String(doctorId).trim().toLowerCase())) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only view medical records authorized for your own doctor account.'
                });
            }
            const query = {};
            if (patientId) {
                const resolvedPatientId = await resolveUserUuid(patientId).catch(() => null);
                query.patient_id = resolvedPatientId || patientId;
            }
            const records = await MedicalRecord.find(query);
            const formatted = records.map(formatRecord).filter(rec => {
                if (rec.recordSource === 'doctor_issued' && rec.dentistId && docIdSet.has(String(rec.dentistId).toLowerCase())) {
                    return true;
                }
                return isDoctorAuthorizedForRecord(rec, docIdSet);
            });
            await enrichRecordsPatientNames(formatted);

            return res.json({
                success: true,
                count: formatted.length,
                records: formatted
            });
        }

        // Strict Patient isolation: Patients can ONLY view their own records
        if (callerIsPatient) {
            const resolvedCallerUuid = await resolveUserUuid(callerId);
            const effectiveCallerId = resolvedCallerUuid || callerId;
            if (patientId) {
                const resolvedRequestedUuid = await resolveUserUuid(patientId);
                const effectiveRequestedId = resolvedRequestedUuid || String(patientId).trim();
                if (String(effectiveCallerId) !== String(effectiveRequestedId)) {
                    return res.status(403).json({
                        success: false,
                        message: 'Access Denied: You can only view your own health records.'
                    });
                }
            }
            const records = await MedicalRecord.find({ patient_id: effectiveCallerId });
            const formatted = records.map(formatRecord);
            await enrichRecordsPatientNames(formatted);
            return res.json({
                success: true,
                count: formatted.length,
                records: formatted
            });
        }

        // Admin / Sub-Admin access (Main Admin full, Sub-Admin district-scoped)
        if (!callerIsMainAdmin && !callerIsSubAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Your role is not authorized to view patient medical records.'
            });
        }

        // Main Admin querying records shared with / authored by a specific doctor
        if (callerIsMainAdmin && doctorId && !patientId) {
            const docIdSet = await buildDoctorIdentifierSet(doctorId, null);
            const records = await MedicalRecord.find({});
            const formatted = records.map(formatRecord).filter(rec => {
                if (rec.recordSource === 'doctor_issued' && rec.dentistId && docIdSet.has(String(rec.dentistId).toLowerCase())) {
                    return true;
                }
                return isDoctorAuthorizedForRecord(rec, docIdSet);
            });
            await enrichRecordsPatientNames(formatted);
            return res.json({
                success: true,
                count: formatted.length,
                records: formatted
            });
        }

        if (!patientId) {
            return res.status(400).json({
                success: false,
                message: 'patientId is required to fetch health records.'
            });
        }

        const resolvedTargetUuid = await resolveUserUuid(patientId);
        const callerCtx = await resolveCallerAccessContext(req);
        if (callerCtx.isSubAdmin) {
            const targetPatient = await User.findById(resolvedTargetUuid || patientId).catch(() => null);
            if (!targetPatient) {
                return res.status(404).json({
                    success: false,
                    message: 'Patient record not found.'
                });
            }
            const check = SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, targetPatient);
            if (!check.allowed) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    message: 'Access Denied: You cannot access medical records for patients outside your assigned district.'
                });
            }
        }

        const records = await MedicalRecord.find({ patient_id: resolvedTargetUuid || patientId });
        const formatted = records.map((rec) => formatRecord(rec, { listView: true }));
        const pageParams = parsePaginationParams(req.query, { defaultLimit: 50 });
        const { items: pagedRecords, pagination } = paginateArray(formatted, pageParams);
        await enrichRecordsPatientNames(pagedRecords);

        return res.json({
            success: true,
            count: pagedRecords.length,
            totalCount: pagination.total,
            pagination,
            records: pagedRecords
        });
    } catch (err) {
        console.error('Get Medical Records Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch medical records.' });
    }
};

// 2. GET RECORDS EXPLICITLY SHARED WITH A DOCTOR
exports.getSharedRecordsForDoctor = async (req, res) => {
    if (!req.user || !req.user.id) {
        return res.status(401).json({
            success: false,
            message: 'Authentication required to fetch shared patient records.'
        });
    }

    const callerRole = normalizeCallerRole(req.user.role);
    const callerIsDoctor = isDoctorRole(callerRole);
    const callerIsMainAdmin = isMainAdminRole(callerRole);
    if (!callerIsDoctor && !callerIsMainAdmin) {
        return res.status(403).json({
            success: false,
            message: 'Access Denied: Only authorized doctors or Main Admin can fetch shared doctor records.'
        });
    }

    const requestedDoctorId = req.query.doctorId ? String(req.query.doctorId).trim() : '';
    const { patientId } = req.query;

    try {
        const effectiveDoctorId = callerIsMainAdmin && requestedDoctorId ? requestedDoctorId : req.user.id;
        const docIdSet = await buildDoctorIdentifierSet(effectiveDoctorId, callerIsDoctor ? req.user : null);
        if (docIdSet.size === 0) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Unable to verify doctor identity.'
            });
        }
        if (callerIsDoctor && requestedDoctorId && !docIdSet.has(requestedDoctorId.toLowerCase())) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: You cannot view records shared with another doctor.'
            });
        }

        const query = {};
        if (patientId) {
            const resolvedPatientUuid = await resolveUserUuid(patientId).catch(() => null);
            query.patient_id = resolvedPatientUuid || patientId;
        }

        const allRecords = await MedicalRecord.find(query);
        const sharedRecords = allRecords
            .map((rec) => formatRecord(rec, { listView: true }))
            .filter(rec => isDoctorAuthorizedForRecord(rec, docIdSet));
        const pageParams = parsePaginationParams(req.query, { defaultLimit: 50 });
        const { items: pagedShared, pagination } = paginateArray(sharedRecords, pageParams);

        const missingIds = Array.from(new Set(
            pagedShared
                .filter(rec => (!rec.patientName || String(rec.patientName).trim().toLowerCase() === 'patient') && rec.patientId)
                .map(rec => String(rec.patientId).trim())
                .filter(Boolean)
        ));
        if (missingIds.length > 0) {
            const pMap = new Map();
            await Promise.all(missingIds.map(async (pid) => {
                const u = await User.findById(pid).catch(() => null);
                if (u && (u.name || u.full_name)) pMap.set(pid, String(u.name || u.full_name).trim());
            }));
            for (const rec of pagedShared) {
                const resolved = pMap.get(String(rec.patientId || '').trim());
                if (resolved) {
                    rec.patientName = resolved;
                    rec.patient_name = resolved;
                }
            }
        }

        return res.json({
            success: true,
            count: pagedShared.length,
            totalCount: pagination.total,
            pagination,
            records: pagedShared
        });
    } catch (err) {
        console.error('Get Shared Records For Doctor Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch shared records for doctor.' });
    }
};

// 3. CREATE NEW MULTI-SPECIALTY MEDICAL HEALTH RECORD OR E-PRESCRIPTION
exports.createRecord = async (req, res) => {
    const {
        patientId,
        patientName,
        dentistId,
        doctorId,
        appointmentId,
        specialty,
        speciality,
        department,
        diagnosis,
        symptoms,
        clinicalSections,
        followUpDate,
        instructions,
        doctorQualification,
        approvedByDoctor,
        type,
        recordSource,
        title,
        category,
        description,
        subtitle,
        doctorName,
        clinicId,
        clinicName,
        hospitalOrLabName,
        recordDate,
        captureSource,
        pageCount,
        fileName,
        fileType,
        mimeType,
        fileSize,
        storageKey,
        storageProvider,
        storageBucket,
        referralId,
        items
    } = req.body;

    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to create a health record.'
            });
        }

        const incomingStorageKey = String(storageKey || '').trim();
        if (incomingStorageKey && (
            incomingStorageKey.includes('..') ||
            incomingStorageKey.includes('\\') ||
            incomingStorageKey.startsWith('/') ||
            incomingStorageKey.toLowerCase().startsWith('private-verification/')
        )) {
            return res.status(400).json({
                success: false,
                code: 'INVALID_STORAGE_KEY',
                message: 'Invalid storage key.'
            });
        }

        const callerRole = normalizeCallerRole(req.user.role);
        const callerIsPatient = callerRole === 'patient';
        const callerIsDoctor = isDoctorRole(callerRole);
        const callerIsClinic = isClinicRole(callerRole);
        const callerIsMainAdmin = isMainAdminRole(callerRole);
        const callerIsSubAdmin = isSubAdminRole(callerRole);

        if (!callerIsPatient && !callerIsDoctor && !callerIsClinic && !callerIsMainAdmin && !callerIsSubAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Your role is not authorized to create medical records.'
            });
        }
        if (callerIsClinic && !String(referralId || '').trim()) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Clinic accounts can only upload medical attachments associated with a patient referral.'
            });
        }

        const cleanReferralIdEarly = String(referralId || '').trim();
        let preloadedRefRow = null;
        if (cleanReferralIdEarly) {
            try {
                const { Referral } = require('../models/Schemas');
                preloadedRefRow = await Referral.findById(cleanReferralIdEarly).catch(() => null);
            } catch (_) {}
        }

        const effectivePatientId = callerIsPatient
            ? (patientId || req.user.id)
            : ((callerIsClinic || callerIsDoctor) && cleanReferralIdEarly && !String(patientId || '').trim()
                ? (preloadedRefRow?.referred_patient_id || req.user.id)
                : patientId);
        if (!effectivePatientId) {
            return res.status(400).json({
                success: false,
                message: 'patientId is required to create a health record.'
            });
        }

        let resolvedPatientUuid = await resolveUserUuid(effectivePatientId);
        if (!resolvedPatientUuid && (callerIsDoctor || callerIsClinic) && cleanReferralIdEarly) {
            const fallbackPatientRef = preloadedRefRow?.referred_patient_id || req.user.id;
            resolvedPatientUuid = await resolveUserUuid(fallbackPatientRef);
        }
        if (!resolvedPatientUuid) {
            return res.status(404).json({
                success: false,
                message: 'Patient account not found in database.'
            });
        }

        // Enforce patient ownership strictly from verified token identity
        if (callerIsPatient) {
            const resolvedCallerUuid = await resolveUserUuid(req.user.id);
            if (!resolvedCallerUuid || String(resolvedCallerUuid) !== String(resolvedPatientUuid)) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only upload records to your own profile.'
                });
            }
        }

        // Enforce doctor-patient authorization before issuing clinical records/prescriptions
        // Also allows doctors to attach medical files to referrals they sent or received (including unregistered referred patients).
        let doctorAuthorizedViaReferral = false;
        if (callerIsDoctor) {
            let doctorAllowed = false;
            if (cleanReferralIdEarly && preloadedRefRow) {
                try {
                    const docIdSet = await buildDoctorIdentifierSet(req.user.id, req.user);
                    const refDocOwners = [
                        preloadedRefRow.referrer_patient_id,
                        preloadedRefRow.referrer_id,
                        preloadedRefRow.doctor_id,
                        preloadedRefRow.assigned_doctor_id,
                        preloadedRefRow.accepted_by_doctor_id
                    ]
                        .filter(Boolean)
                        .map((v) => String(v).trim().toLowerCase());
                    if (
                        refDocOwners.some((o) => docIdSet.has(o)) ||
                        String(preloadedRefRow.referrer_patient_id || '').trim() === String(req.user.id).trim() ||
                        String(preloadedRefRow.referrer_id || '').trim() === String(req.user.id).trim()
                    ) {
                        doctorAllowed = true;
                        doctorAuthorizedViaReferral = true;
                    }
                } catch (_) {}
            }
            if (!doctorAllowed) {
                const docAuth = await isPatientAuthorizedForDoctor(req.user.id, { patientId: resolvedPatientUuid })
                    .catch(() => ({ authorized: false }));
                if (docAuth.authorized) doctorAllowed = true;
            }
            if (!doctorAllowed) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only create medical records for patients assigned or associated with your practice.'
                });
            }
        }

        // Enforce clinic authorization before attaching medical files to a clinic referral:
        // Allowed if patient is associated with the clinic OR if the referral itself was created by this clinic
        // (supports new / unregistered patient referrals without creating fake patient accounts).
        if (callerIsClinic) {
            let clinicAllowed = false;
            const { isPatientAuthorizedForClinic } = require('../utils/clinicPatientAccessHelper');
            if (String(patientId || '').trim()) {
                const clinicAuth = await isPatientAuthorizedForClinic(req.user.id, { patientId: resolvedPatientUuid })
                    .catch(() => ({ authorized: false }));
                if (clinicAuth.authorized) clinicAllowed = true;
            }
            if (!clinicAllowed && String(referralId || '').trim()) {
                try {
                    const { Referral } = require('../models/Schemas');
                    const refRow = await Referral.findById(String(referralId).trim()).catch(() => null);
                    if (refRow) {
                        const clinicIdSet = await buildClinicIdentifierSet(req.user.id, req.user);
                        const refOwners = [refRow.referring_clinic_id, refRow.referrer_patient_id, refRow.clinic_id]
                            .filter(Boolean)
                            .map((v) => String(v).trim().toLowerCase());
                        if (refOwners.some((o) => clinicIdSet.has(o)) || String(refRow.referrer_patient_id || '').trim() === String(req.user.id).trim()) {
                            clinicAllowed = true;
                        }
                    }
                } catch (_) {}
            }
            if (!clinicAllowed) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only attach medical records for patients or referrals created by your clinic.'
                });
            }
        }

        // Enforce Sub-Admin district authorization
        if (callerIsSubAdmin) {
            const callerCtx = await resolveCallerAccessContext(req);
            const targetPatient = await User.findById(resolvedPatientUuid).catch(() => null);
            const check = targetPatient ? SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, targetPatient) : { allowed: false };
            if (!check.allowed) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    message: 'Access Denied: You cannot create medical records for patients outside your assigned district.'
                });
            }
        }

        const isDoctorIssuedPrescription = recordSource === 'doctor_issued' || (type === 'prescription' && !fileName && !storageKey);
        const isPatientUpload = !isDoctorIssuedPrescription && (recordSource === 'patient_upload' || Boolean(fileName || storageKey || category));
        const cleanTitle = String(title || diagnosis || '').trim();
        if (!cleanTitle) {
            return res.status(400).json({
                success: false,
                message: 'Record Name or Diagnosis is required.'
            });
        }

        let effectiveCategory = category || (type === 'prescription' ? 'Prescription' : 'Other');
        if (isPatientUpload && !ALLOWED_CATEGORIES.includes(effectiveCategory)) {
            return res.status(400).json({
                success: false,
                message: `Invalid record category. Allowed categories: ${ALLOWED_CATEGORIES.join(', ')}`
            });
        }

        // Validate file metadata on backend for patient uploads
        let normalizedExt = String(fileType || '').trim().toLowerCase().replace(/^\./, '');
        if (!normalizedExt && fileName && String(fileName).includes('.')) {
            normalizedExt = String(fileName).split('.').pop().trim().toLowerCase();
        }

        if (isPatientUpload) {
            if (!normalizedExt || !ALLOWED_EXTENSIONS.includes(normalizedExt)) {
                return res.status(400).json({
                    success: false,
                    message: `Unsupported file format '${normalizedExt || 'unknown'}'. Allowed formats: JPG, JPEG, PNG, PDF.`
                });
            }
            if (mimeType && !ALLOWED_MIME_TYPES.includes(String(mimeType).trim().toLowerCase())) {
                return res.status(400).json({
                    success: false,
                    message: `Unsupported MIME type '${mimeType}'. Allowed: image/jpeg, image/png, application/pdf.`
                });
            }
            const numericSize = Number(fileSize || 0);
            if (numericSize <= 0 || numericSize > MAX_FILE_SIZE_BYTES) {
                return res.status(400).json({
                    success: false,
                    message: numericSize <= 0
                        ? 'Uploaded file cannot be empty.'
                        : 'File size exceeds maximum limit of 20 MB.'
                });
            }
            if (!storageKey || String(storageKey).trim().length === 0) {
                return res.status(400).json({
                    success: false,
                    message: 'A secure storage reference key is required.'
                });
            }
            const cleanCandidateKey = String(storageKey).trim();
            if (cleanCandidateKey.includes('..') ||
                cleanCandidateKey.startsWith('/') ||
                cleanCandidateKey.includes('\\') ||
                cleanCandidateKey.toLowerCase().startsWith('private-verification/')) {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_STORAGE_KEY',
                    message: 'Invalid or restricted storage key.'
                });
            }
        }

        let resolvedPatientName = patientName || '';
        if (!resolvedPatientName) {
            const pUser = await User.findById(resolvedPatientUuid);
            if (pUser && pUser.name) resolvedPatientName = pUser.name;
        }

        // Dynamically resolve doctor's dentist_id & specialization.
        // For referral attachments uploaded by a referring doctor (who is verified as owning the referral),
        // preserve the destination specialist ID rather than overwriting it with req.user.id.
        const cleanReferralId = doctorAuthorizedViaReferral || !callerIsDoctor ? cleanReferralIdEarly : '';
        const destDocCandidate = dentistId || doctorId || (cleanReferralId ? (preloadedRefRow?.doctor_id || preloadedRefRow?.assigned_doctor_id || null) : null);
        const rawDocId = (callerIsDoctor && !doctorAuthorizedViaReferral)
            ? req.user.id
            : (destDocCandidate || (callerIsDoctor ? req.user.id : null));
        let resolvedDentistUuid = null;
        let resolvedSpecialty = String(specialty || speciality || '').trim();
        let resolvedDepartment = String(department || '').trim();
        let resolvedDoctorName = doctorName || '';
        let resolvedDoctorQualification = doctorQualification || '';

        let referralDoctorUserId = '';
        let referralDoctorEmail = '';
        if (cleanReferralId) {
            try {
                const refRow = preloadedRefRow;
                if (refRow && callerIsPatient) {
                    const refOwnerIds = new Set(
                        [refRow.referrer_patient_id, refRow.referred_patient_id]
                            .filter(Boolean)
                            .map((v) => String(v).trim())
                    );
                    if (refOwnerIds.size > 0 && !refOwnerIds.has(String(resolvedPatientUuid)) && !refOwnerIds.has(String(req.user.id).trim())) {
                        return res.status(403).json({
                            success: false,
                            code: 'REFERRAL_ATTACHMENT_FORBIDDEN',
                            message: 'Access Denied: You cannot attach files to another patient\'s referral.'
                        });
                    }
                }
            } catch (_) {}
        }

        if (rawDocId) {
            try {
                const resolvedDocIds = await resolveDentistIds(rawDocId);
                resolvedDentistUuid = resolvedDocIds.dentistTableId || null;
                if (resolvedDocIds.userId) referralDoctorUserId = String(resolvedDocIds.userId).trim();
                const docRow = await Dentist.findById(resolvedDentistUuid || rawDocId);
                if (docRow) {
                    if (!resolvedDentistUuid && docRow.id) resolvedDentistUuid = docRow.id;
                    if (!referralDoctorUserId && docRow.user_id) referralDoctorUserId = String(docRow.user_id).trim();
                    if (docRow.users?.email || docRow.email) referralDoctorEmail = String(docRow.users?.email || docRow.email || '').trim();
                    if (!resolvedSpecialty) resolvedSpecialty = String(docRow.speciality || docRow.specialty || '').trim();
                    if (!resolvedDepartment) resolvedDepartment = String(docRow.department || '').trim();
                    if (!resolvedDoctorName) resolvedDoctorName = docRow.users?.name || docRow.name || '';
                    if (!resolvedDoctorQualification) resolvedDoctorQualification = docRow.qualifications || docRow.qualification || '';
                }
            } catch (_) {}
        }

        const initialSharedWithClinics = [];
        const addedSharedClinicIds = new Set();
        const pushSharedClinic = (cId, cName) => {
            const cleanId = String(cId || '').trim();
            if (!cleanId || addedSharedClinicIds.has(cleanId.toLowerCase())) return;
            addedSharedClinicIds.add(cleanId.toLowerCase());
            initialSharedWithClinics.push({
                clinicId: cleanId,
                clinicName: String(cName || 'Receiving Clinic').trim(),
                sharedAt: new Date().toISOString(),
                status: 'Active',
                source: 'referral_attachment',
                referralId: cleanReferralId
            });
        };
        const cleanDestClinicId = String(clinicId || (cleanReferralId ? (preloadedRefRow?.clinic_id || '') : '')).trim();
        if (cleanReferralId && cleanDestClinicId) {
            pushSharedClinic(cleanDestClinicId, clinicName || hospitalOrLabName || preloadedRefRow?.clinic_name || 'Receiving Clinic');
        }
        if (cleanReferralId && callerIsClinic) {
            const refOriginClinicId = String(preloadedRefRow?.referring_clinic_id || '').trim();
            if (refOriginClinicId) {
                pushSharedClinic(refOriginClinicId, 'Referring Clinic');
            } else {
                pushSharedClinic(req.user.id, 'Referring Clinic');
            }
        }

        const initialSharedWith = [];
        const addedSharedDoctorKeys = new Set();
        const pushSharedDoctor = ({ dId, dUserId, dEmail, dName }) => {
            const key = String(dId || dUserId || dEmail || '').trim().toLowerCase();
            if (!key || addedSharedDoctorKeys.has(key)) return;
            addedSharedDoctorKeys.add(key);
            initialSharedWith.push({
                doctorId: String(dId || dUserId || '').trim(),
                doctorUserId: String(dUserId || '').trim(),
                doctorEmail: String(dEmail || '').trim(),
                doctorName: String(dName || 'Doctor').trim(),
                sharedAt: new Date().toISOString(),
                status: 'Active',
                source: 'referral_attachment',
                referralId: cleanReferralId
            });
        };
        if (cleanReferralId && (resolvedDentistUuid || rawDocId || referralDoctorUserId)) {
            pushSharedDoctor({
                dId: resolvedDentistUuid || rawDocId,
                dUserId: referralDoctorUserId,
                dEmail: referralDoctorEmail,
                dName: resolvedDoctorName || 'Receiving Doctor'
            });
        }
        if (cleanReferralId && callerIsDoctor) {
            try {
                const senderResolved = await resolveDentistIds(req.user.id).catch(() => ({}));
                pushSharedDoctor({
                    dId: senderResolved?.dentistTableId || req.user.id,
                    dUserId: senderResolved?.userId || senderResolved?.userTableId || req.user.id,
                    dEmail: req.user.email || '',
                    dName: req.user.name || 'Referring Doctor'
                });
            } catch (_) {
                pushSharedDoctor({
                    dId: req.user.id,
                    dUserId: req.user.id,
                    dEmail: req.user.email || '',
                    dName: req.user.name || 'Referring Doctor'
                });
            }
        }

        const cleanSections = (clinicalSections && typeof clinicalSections === 'object' && !Array.isArray(clinicalSections))
            ? clinicalSections
            : {};

        const nowIso = new Date().toISOString();
        const notesMeta = {
            recordSource: isPatientUpload ? 'patient_upload' : 'doctor_issued',
            type: type || (effectiveCategory === 'Dental X-ray' ? 'xray' : effectiveCategory === 'Prescription' ? 'prescription' : 'document'),
            title: cleanTitle,
            category: effectiveCategory,
            dentistId: resolvedDentistUuid || rawDocId || '',
            appointmentId: appointmentId ? String(appointmentId).trim() : '',
            referralId: cleanReferralId,
            specialty: resolvedSpecialty,
            department: resolvedDepartment,
            diagnosis: String(diagnosis || cleanTitle).trim(),
            symptoms: String(symptoms || '').trim(),
            clinicalSections: cleanSections,
            followUpDate: String(followUpDate || '').trim(),
            instructions: String(instructions || '').trim(),
            doctorQualification: String(resolvedDoctorQualification || '').trim(),
            approvedByDoctor: approvedByDoctor !== undefined ? Boolean(approvedByDoctor) : isDoctorIssuedPrescription,
            description: String(description || '').trim(),
            subtitle: String(subtitle || description || effectiveCategory).trim(),
            patientId: resolvedPatientUuid,
            patientName: resolvedPatientName,
            doctorName: resolvedDoctorName,
            clinicName: clinicName || hospitalOrLabName || '',
            hospitalOrLabName: hospitalOrLabName || clinicName || '',
            recordDate: String(recordDate || '').trim(),
            captureSource: String(captureSource || (isPatientUpload ? 'file_upload' : 'doctor_issued')).trim(),
            pageCount: Math.max(1, Number(pageCount || 1) || 1),
            fileName: fileName || '',
            fileType: normalizedExt.toUpperCase(),
            mimeType: mimeType || (normalizedExt === 'pdf' ? 'application/pdf' : `image/${normalizedExt === 'jpg' ? 'jpeg' : normalizedExt}`),
            fileSize: Number(fileSize || 0),
            storageKey: storageKey ? String(storageKey).trim() : '',
            storageProvider: storageProvider || 'supabase',
            storageBucket: storageBucket
                ? String(storageBucket).trim()
                : ((storageKey && /^(xrays|documents)\//i.test(String(storageKey).trim()))
                    ? (supabaseStorageService.phiBucket || 'medical-records-phi')
                    : supabaseStorageService.defaultBucket),
            uploadedAt: nowIso,
            updatedAt: nowIso,
            sharedWith: initialSharedWith,
            sharedWithClinics: initialSharedWithClinics,
            shareAuditLog: []
        };

        const isXray = effectiveCategory === 'Dental X-ray' || type === 'xray';
        const cleanKey = storageKey ? String(storageKey).trim() : '';

        const created = await MedicalRecord.create({
            patient_id: resolvedPatientUuid,
            dentist_id: resolvedDentistUuid || undefined,
            appointment_id: appointmentId ? String(appointmentId).trim() : undefined,
            diagnosis: String(diagnosis || cleanTitle).trim(),
            notes: JSON.stringify(notesMeta),
            prescriptions: Array.isArray(items) ? items : [],
            xray_urls: (isXray && cleanKey) ? [cleanKey] : [],
            lab_report_urls: (!isXray && cleanKey) ? [cleanKey] : []
        });

        res.status(201).json({
            success: true,
            message: 'Health record saved successfully.',
            record: formatRecord(created)
        });
    } catch (err) {
        console.error('Create Medical Record Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to create medical record.' });
    }
};

// 4. UPDATE DENTAL HEALTH RECORD DETAILS (PATIENT OWNER ONLY)
exports.updateRecord = async (req, res) => {
    const { id } = req.params;
    const { title, category, description } = req.body;

    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({ success: false, message: 'Authentication required to update a health record.' });
        }

        const existing = await MedicalRecord.findById(id);
        if (!existing) {
            return res.status(404).json({ success: false, message: 'Health record not found.' });
        }

        const resolvedCallerUuid = await resolveUserUuid(req.user.id);
        if (!resolvedCallerUuid || String(existing.patient_id) !== String(resolvedCallerUuid)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only the patient who owns this record can edit it.'
            });
        }

        if (category && !ALLOWED_CATEGORIES.includes(category)) {
            return res.status(400).json({
                success: false,
                message: `Invalid category. Allowed: ${ALLOWED_CATEGORIES.join(', ')}`
            });
        }

        const parsedNotes = parseRecordNotes(existing);
        const newTitle = title !== undefined && String(title).trim().length > 0
            ? String(title).trim()
            : (parsedNotes.title || existing.diagnosis);
        const newCategory = category || parsedNotes.category || 'Other';
        const newDescription = description !== undefined ? String(description).trim() : (parsedNotes.description || '');

        parsedNotes.title = newTitle;
        parsedNotes.category = newCategory;
        parsedNotes.description = newDescription;
        parsedNotes.subtitle = newDescription || newCategory;
        parsedNotes.type = newCategory === 'Dental X-ray' ? 'xray' : (newCategory === 'Prescription' ? 'prescription' : 'document');
        parsedNotes.updatedAt = new Date().toISOString();

        const updated = await MedicalRecord.findByIdAndUpdate(id, {
            diagnosis: newTitle,
            notes: JSON.stringify(parsedNotes)
        });

        res.json({
            success: true,
            message: 'Record details updated successfully.',
            record: formatRecord(updated)
        });
    } catch (err) {
        console.error('Update Medical Record Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to update record details.' });
    }
};

// 5. DELETE DENTAL HEALTH RECORD (PATIENT OWNER ONLY)
exports.deleteRecord = async (req, res) => {
    const { id } = req.params;

    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({ success: false, message: 'Authentication required to delete a health record.' });
        }

        const existing = await MedicalRecord.findById(id);
        if (!existing) {
            return res.status(404).json({ success: false, message: 'Health record not found.' });
        }

        const resolvedCallerUuid = await resolveUserUuid(req.user.id);
        if (!resolvedCallerUuid || String(existing.patient_id) !== String(resolvedCallerUuid)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only the patient who owns this record can delete it.'
            });
        }

        const parsedNotes = parseRecordNotes(existing);
        const storageKey = parsedNotes.storageKey ||
            (Array.isArray(existing.xray_urls) && existing.xray_urls[0]) ||
            (Array.isArray(existing.lab_report_urls) && existing.lab_report_urls[0]);

        if (storageKey &&
            !String(storageKey).includes('..') &&
            !String(storageKey).toLowerCase().startsWith('private-verification/')) {
            try {
                const targetBucket = parsedNotes.storageBucket ||
                    (/^(xrays|documents)\//i.test(String(storageKey).trim())
                        ? (supabaseStorageService.phiBucket || 'medical-records-phi')
                        : supabaseStorageService.defaultBucket);
                if (typeof supabaseStorageService.deleteFileWithFallback === 'function') {
                    await supabaseStorageService.deleteFileWithFallback(storageKey, targetBucket, supabaseStorageService.defaultBucket);
                } else {
                    await supabaseStorageService.deleteFile(storageKey, targetBucket);
                }
            } catch (_) {}
        }

        await MedicalRecord.findByIdAndDelete(id);

        res.json({
            success: true,
            message: 'Health record deleted permanently.'
        });
    } catch (err) {
        console.error('Delete Medical Record Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to delete health record.' });
    }
};

// 6. SHARE ONE OR MULTIPLE RECORDS WITH A FAVOURITE DOCTOR
exports.shareRecordsWithDoctor = async (req, res) => {
    const {
        patientId,
        patientName,
        recordIds,
        doctorId,
        doctorUserId,
        doctorEmail,
        doctorName,
        doctorSpecialty,
        doctorClinic
    } = req.body;

    if (!doctorId && !doctorUserId) {
        return res.status(400).json({
            success: false,
            message: 'A target doctor must be selected to share records.'
        });
    }

    const idsList = Array.isArray(recordIds) ? recordIds.filter(Boolean) : [];
    if (idsList.length === 0) {
        return res.status(400).json({
            success: false,
            message: 'Please select at least one record to share.'
        });
    }

    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to share health records.'
            });
        }

        const resolvedCallerUuid = await resolveUserUuid(req.user.id);
        if (!resolvedCallerUuid) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to share health records.'
            });
        }

        const resolvedDoc = await resolveDentistIds(doctorId || doctorUserId);
        const effectiveDentistId = resolvedDoc.dentistTableId || doctorId || '';
        const effectiveDentistUserId = resolvedDoc.userTableId || doctorUserId || '';
        const sharedAt = new Date().toISOString();

        let resolvedPatientName = patientName || '';
        if (!resolvedPatientName) {
            const pUser = await User.findById(resolvedCallerUuid);
            if (pUser && pUser.name) resolvedPatientName = pUser.name;
        }

        const updatedRecords = [];
        for (const recId of idsList) {
            const existing = await MedicalRecord.findById(recId);
            if (!existing) continue;

            if (String(existing.patient_id) !== String(resolvedCallerUuid)) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only share your own health records.'
                });
            }

            const parsedNotes = parseRecordNotes(existing);
            const currentShares = Array.isArray(parsedNotes.sharedWith) ? parsedNotes.sharedWith : [];

            const filteredShares = currentShares.filter(s => {
                const sDocId = String(s.doctorId || '').toLowerCase();
                const sUserId = String(s.doctorUserId || '').toLowerCase();
                return !(
                    (effectiveDentistId && (sDocId === String(effectiveDentistId).toLowerCase() || sUserId === String(effectiveDentistId).toLowerCase())) ||
                    (effectiveDentistUserId && (sDocId === String(effectiveDentistUserId).toLowerCase() || sUserId === String(effectiveDentistUserId).toLowerCase()))
                );
            });

            filteredShares.push({
                doctorId: String(effectiveDentistId || doctorId || ''),
                doctorUserId: String(effectiveDentistUserId || doctorUserId || ''),
                doctorEmail: String(doctorEmail || '').toLowerCase(),
                doctorName: doctorName || 'Doctor',
                doctorSpecialty: doctorSpecialty || 'General Dentistry',
                doctorClinic: doctorClinic || '',
                sharedByPatientId: String(resolvedCallerUuid),
                sharedByPatientName: resolvedPatientName || 'Patient',
                sharedAt
            });

            parsedNotes.sharedWith = filteredShares;
            const auditLog = Array.isArray(parsedNotes.shareAuditLog) ? [...parsedNotes.shareAuditLog] : [];
            auditLog.push({
                action: 'SHARE_DOCTOR',
                recipientType: 'doctor',
                recipientId: String(effectiveDentistId || doctorId || ''),
                recipientUserId: String(effectiveDentistUserId || doctorUserId || ''),
                recipientName: doctorName || 'Doctor',
                patientId: String(resolvedCallerUuid),
                patientName: resolvedPatientName || 'Patient',
                consentConfirmed: true,
                timestamp: sharedAt
            });
            parsedNotes.shareAuditLog = auditLog;
            parsedNotes.updatedAt = sharedAt;

            const updated = await MedicalRecord.findByIdAndUpdate(recId, {
                notes: JSON.stringify(parsedNotes)
            });
            if (updated) {
                updatedRecords.push(formatRecord(updated));
            }
        }

        // Notify the doctor
        const targetNotifId = effectiveDentistId || effectiveDentistUserId || doctorId;
        if (targetNotifId && updatedRecords.length > 0) {
            try {
                await Notification.create({
                    recipient_role: 'Dentist',
                    recipient_id: String(targetNotifId),
                    title: 'New Health Records Shared',
                    message: `${resolvedPatientName || 'A patient'} shared ${updatedRecords.length} health record(s) with you.`,
                    type: 'RECORD_SHARED'
                });
            } catch (_) {}
        }

        res.json({
            success: true,
            message: `Successfully shared ${updatedRecords.length} record(s) with ${doctorName || 'Doctor'}.`,
            records: updatedRecords
        });
    } catch (err) {
        console.error('Share Medical Records Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to share dental health records.' });
    }
};

// 7. REVOKE DOCTOR SHARING PERMISSION (PATIENT OWNER ONLY)
exports.revokeRecordShare = async (req, res) => {
    const { id } = req.params;
    const doctorId = req.params.doctorId || req.body?.doctorId || req.query?.doctorId;

    if (!req.user || !req.user.id) {
        return res.status(401).json({ success: false, message: 'Authentication required to revoke sharing permission.' });
    }

    if (!doctorId) {
        return res.status(400).json({ success: false, message: 'doctorId is required to revoke sharing permission.' });
    }

    try {
        const existing = await MedicalRecord.findById(id);
        if (!existing) {
            return res.status(404).json({ success: false, message: 'Health record not found.' });
        }

        const resolvedCallerUuid = await resolveUserUuid(req.user.id);
        if (!resolvedCallerUuid || String(existing.patient_id) !== String(resolvedCallerUuid)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only the patient owner can revoke sharing permissions.'
            });
        }

        const resolvedDoc = await resolveDentistIds(doctorId);
        const targetIds = new Set(
            [doctorId, resolvedDoc.dentistTableId, resolvedDoc.userTableId]
                .filter(Boolean)
                .map(x => String(x).trim().toLowerCase())
        );

        const parsedNotes = parseRecordNotes(existing);
        const currentShares = Array.isArray(parsedNotes.sharedWith) ? parsedNotes.sharedWith : [];
        const removedDoctorEntry = currentShares.find(s => {
            const sDocId = String(s.doctorId || '').trim().toLowerCase();
            const sUserId = String(s.doctorUserId || '').trim().toLowerCase();
            const sEmail = String(s.doctorEmail || '').trim().toLowerCase();
            return targetIds.has(sDocId) || targetIds.has(sUserId) || targetIds.has(sEmail);
        });
        parsedNotes.sharedWith = currentShares.filter(s => {
            const sDocId = String(s.doctorId || '').trim().toLowerCase();
            const sUserId = String(s.doctorUserId || '').trim().toLowerCase();
            const sEmail = String(s.doctorEmail || '').trim().toLowerCase();
            return !(targetIds.has(sDocId) || targetIds.has(sUserId) || targetIds.has(sEmail));
        });
        const revokedAt = new Date().toISOString();
        const auditLog = Array.isArray(parsedNotes.shareAuditLog) ? [...parsedNotes.shareAuditLog] : [];
        auditLog.push({
            action: 'REVOKE_DOCTOR',
            recipientType: 'doctor',
            recipientId: String(removedDoctorEntry?.doctorId || doctorId || ''),
            recipientName: String(removedDoctorEntry?.doctorName || 'Doctor'),
            patientId: String(resolvedCallerUuid),
            timestamp: revokedAt
        });
        parsedNotes.shareAuditLog = auditLog;
        parsedNotes.updatedAt = revokedAt;

        const updated = await MedicalRecord.findByIdAndUpdate(id, {
            notes: JSON.stringify(parsedNotes)
        });

        res.json({
            success: true,
            message: 'Sharing permission revoked successfully.',
            record: formatRecord(updated)
        });
    } catch (err) {
        console.error('Revoke Share Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to revoke sharing permission.' });
    }
};

// 8. VERIFY ACCESS & GENERATE SIGNED VIEW/DOWNLOAD URL (PATIENT OWNER, AUTHORIZED SHARED DOCTOR, OR AUTHORIZED ADMIN ONLY)
exports.getRecordFileAccess = async (req, res) => {
    const { id } = req.params;

    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to view or download this record.'
            });
        }

        const requesterId = String(req.user.id).trim();
        const requesterRole = normalizeCallerRole(req.user.role);

        const existing = await MedicalRecord.findById(id);
        if (!existing) {
            return res.status(404).json({ success: false, message: 'Health record not found.' });
        }

        const formatted = formatRecord(existing);
        let isAuthorized = false;

        // Check 1: Patient owner
        if (requesterRole === 'patient') {
            const resolvedRequesterUuid = await resolveUserUuid(requesterId);
            if (resolvedRequesterUuid && String(existing.patient_id) === String(resolvedRequesterUuid)) {
                isAuthorized = true;
            }
        }

        // Check 2: Authorized Doctor (explicitly shared, doctor-authored, or referral sender/receiver)
        if (!isAuthorized && isDoctorRole(requesterRole)) {
            const docIdSet = await buildDoctorIdentifierSet(requesterId, req.user);
            if (isDoctorAuthorizedForRecord(formatted, docIdSet)) {
                isAuthorized = true;
            } else if (formatted.recordSource === 'doctor_issued' && formatted.dentistId && docIdSet.has(String(formatted.dentistId).toLowerCase())) {
                isAuthorized = true;
            } else if (formatted.referralId) {
                try {
                    const { Referral } = require('../models/Schemas');
                    const refRow = await Referral.findById(String(formatted.referralId).trim()).catch(() => null);
                    if (refRow) {
                        const refDocCandidates = [
                            refRow.doctor_id,
                            refRow.assigned_doctor_id,
                            refRow.accepted_by_doctor_id,
                            refRow.referrer_patient_id,
                            refRow.referrer_id
                        ]
                            .filter(Boolean)
                            .map((v) => String(v).trim().toLowerCase());
                        if (refDocCandidates.some((c) => docIdSet.has(c))) {
                            isAuthorized = true;
                        }
                    }
                } catch (_) {}
            }
        }

        // Check 2b: Authorized Clinic (explicitly shared with this clinic or referral sender/receiver clinic)
        let clinicViewerIdSet = null;
        if (!isAuthorized && isClinicRole(requesterRole)) {
            clinicViewerIdSet = await buildClinicIdentifierSet(requesterId, req.user);
            if (isClinicAuthorizedForRecord(formatted, clinicViewerIdSet)) {
                isAuthorized = true;
            } else if (formatted.referralId) {
                try {
                    const { Referral, ClinicDoctor } = require('../models/Schemas');
                    const refRow = await Referral.findById(String(formatted.referralId).trim()).catch(() => null);
                    if (refRow) {
                        const refClinicCandidates = [
                            refRow.clinic_id,
                            refRow.referring_clinic_id,
                            refRow.referrer_patient_id
                        ]
                            .filter(Boolean)
                            .map((v) => String(v).trim().toLowerCase());
                        if (refClinicCandidates.some((c) => clinicViewerIdSet.has(c))) {
                            isAuthorized = true;
                        } else {
                            const refDocIds = [refRow.doctor_id, refRow.assigned_doctor_id, refRow.accepted_by_doctor_id]
                                .filter(Boolean)
                                .map((v) => String(v).trim().toLowerCase());
                            if (refDocIds.length > 0 && ClinicDoctor && typeof ClinicDoctor.getDoctorIdsForClinic === 'function') {
                                for (const cid of clinicViewerIdSet) {
                                    const assocDocIds = await ClinicDoctor.getDoctorIdsForClinic(cid).catch(() => []);
                                    if ((assocDocIds || []).some((id) => refDocIds.includes(String(id || '').trim().toLowerCase()))) {
                                        isAuthorized = true;
                                        break;
                                    }
                                }
                            }
                        }
                    }
                } catch (_) {}
            }
        }

        // Check 3: Main Admin (full oversight)
        if (!isAuthorized && isMainAdminRole(requesterRole)) {
            isAuthorized = true;
        }

        // Check 4: Sub-Admin / Coordinator strictly within assigned district
        if (!isAuthorized && isSubAdminRole(requesterRole)) {
            const callerCtx = await resolveCallerAccessContext(req);
            const targetPatient = await User.findById(existing.patient_id).catch(() => null);
            if (targetPatient) {
                const check = SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, targetPatient);
                if (check.allowed) {
                    isAuthorized = true;
                }
            }
        }

        if (!isAuthorized) {
            return res.status(403).json({
                success: false,
                authorized: false,
                message: 'Access Denied: You do not have permission to view or download this health record.'
            });
        }

        let signedUrl = null;
        if (formatted.storageKey) {
            try {
                const parsedRecNotes = parseRecordNotes(existing);
                const primaryBucket = parsedRecNotes.storageBucket ||
                    (/^(xrays|documents)\//i.test(String(formatted.storageKey).trim())
                        ? (supabaseStorageService.phiBucket || 'medical-records-phi')
                        : supabaseStorageService.defaultBucket);
                const signedRes = typeof supabaseStorageService.getSignedUrlWithFallback === 'function'
                    ? await supabaseStorageService.getSignedUrlWithFallback(formatted.storageKey, 900, primaryBucket, supabaseStorageService.defaultBucket)
                    : await supabaseStorageService.getSignedUrl(formatted.storageKey, 900, primaryBucket);
                signedUrl = signedRes.signedUrl;
            } catch (_) {}
        }

        const responseRecord = clinicViewerIdSet
            ? sanitizeRecordForClinicViewer(formatted, clinicViewerIdSet)
            : formatted;

        return res.json({
            success: true,
            authorized: true,
            record: responseRecord,
            signedUrl,
            expiresIn: 900
        });
    } catch (err) {
        console.error('Get Record File Access Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to authorize record file access.' });
    }
};

// 9. SHARE ONE OR MULTIPLE RECORDS WITH ONE OR MULTIPLE FAVOURITE CLINICS (PATIENT OWNER ONLY)
exports.shareRecordsWithClinics = async (req, res) => {
    const {
        patientName,
        recordIds,
        clinics,
        clinicIds,
        clinicId,
        clinicUserId,
        clinicEmail,
        clinicName,
        clinicLocation,
        consentConfirmed
    } = req.body || {};

    if (consentConfirmed !== true) {
        return res.status(400).json({
            success: false,
            code: 'PATIENT_CONSENT_REQUIRED',
            message: 'Explicit patient consent is required before sharing health records with a clinic.'
        });
    }

    const idsList = Array.isArray(recordIds) ? recordIds.map(v => String(v || '').trim()).filter(Boolean) : [];
    if (idsList.length === 0) {
        return res.status(400).json({
            success: false,
            message: 'Please select at least one record to share.'
        });
    }

    // Normalize target clinic list (supports multi-clinic array or single clinic payload)
    const rawTargets = [];
    if (Array.isArray(clinics) && clinics.length > 0) {
        for (const item of clinics) {
            if (!item || typeof item !== 'object') continue;
            const cId = String(item.clinicId || item.id || '').trim();
            const cUid = String(item.clinicUserId || item.userId || item.user_id || '').trim();
            if (!cId && !cUid) continue;
            rawTargets.push({
                clinicId: cId,
                clinicUserId: cUid,
                clinicEmail: String(item.clinicEmail || item.email || '').trim().toLowerCase(),
                clinicName: String(item.clinicName || item.name || '').trim(),
                clinicLocation: String(item.clinicLocation || item.location || item.city || '').trim()
            });
        }
    } else if (Array.isArray(clinicIds) && clinicIds.length > 0) {
        for (const id of clinicIds) {
            const clean = String(id || '').trim();
            if (clean) rawTargets.push({ clinicId: clean, clinicUserId: '', clinicEmail: '', clinicName: '', clinicLocation: '' });
        }
    } else if (clinicId || clinicUserId) {
        rawTargets.push({
            clinicId: String(clinicId || '').trim(),
            clinicUserId: String(clinicUserId || '').trim(),
            clinicEmail: String(clinicEmail || '').trim().toLowerCase(),
            clinicName: String(clinicName || '').trim(),
            clinicLocation: String(clinicLocation || '').trim()
        });
    }

    if (rawTargets.length === 0) {
        return res.status(400).json({
            success: false,
            message: 'Please select at least one Favourite Clinic to share records.'
        });
    }

    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to share health records.'
            });
        }

        const resolvedCallerUuid = await resolveUserUuid(req.user.id);
        if (!resolvedCallerUuid) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to share health records.'
            });
        }

        let resolvedPatientName = String(patientName || '').trim();
        if (!resolvedPatientName) {
            const pUser = await User.findById(resolvedCallerUuid).catch(() => null);
            if (pUser && (pUser.name || pUser.full_name)) {
                resolvedPatientName = String(pUser.name || pUser.full_name).trim();
            }
        }

        // Resolve and deduplicate canonical Clinic rows
        const resolvedClinics = [];
        const seenClinicKeys = new Set();
        for (const target of rawTargets) {
            let clinicRow = null;
            try {
                if (target.clinicId) {
                    clinicRow = await Clinic.findById(target.clinicId).catch(() => null);
                }
                if (!clinicRow && target.clinicUserId) {
                    clinicRow = await Clinic.findOne({ user_id: target.clinicUserId }).catch(() => null);
                }
                if (!clinicRow && target.clinicId) {
                    clinicRow = await Clinic.findOne({ user_id: target.clinicId }).catch(() => null);
                }
            } catch (_) {}

            const effectiveClinicId = String(clinicRow?.id || target.clinicId || target.clinicUserId || '').trim();
            const effectiveClinicUserId = String(clinicRow?.user_id || target.clinicUserId || '').trim();
            const dedupeKey = (effectiveClinicId || effectiveClinicUserId).toLowerCase();
            if (!dedupeKey || seenClinicKeys.has(dedupeKey)) continue;
            seenClinicKeys.add(dedupeKey);

            resolvedClinics.push({
                clinicId: effectiveClinicId,
                clinicUserId: effectiveClinicUserId,
                clinicEmail: String(clinicRow?.email || clinicRow?.users?.email || target.clinicEmail || '').trim().toLowerCase(),
                clinicName: String(clinicRow?.clinic_name || clinicRow?.name || target.clinicName || 'Clinic').trim(),
                clinicLocation: String(clinicRow?.location || clinicRow?.address || clinicRow?.city || target.clinicLocation || '').trim(),
            });
        }

        if (resolvedClinics.length === 0) {
            return res.status(400).json({
                success: false,
                message: 'No valid target clinics could be resolved.'
            });
        }

        const sharedAt = new Date().toISOString();
        const updatedRecords = [];

        for (const recId of idsList) {
            const existing = await MedicalRecord.findById(recId);
            if (!existing) continue;

            if (String(existing.patient_id) !== String(resolvedCallerUuid)) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only share your own health records.'
                });
            }

            const parsedNotes = parseRecordNotes(existing);
            let currentClinicShares = Array.isArray(parsedNotes.sharedWithClinics)
                ? [...parsedNotes.sharedWithClinics]
                : [];
            const auditLog = Array.isArray(parsedNotes.shareAuditLog)
                ? [...parsedNotes.shareAuditLog]
                : [];

            for (const targetClinic of resolvedClinics) {
                const cIdLower = targetClinic.clinicId.toLowerCase();
                const cUserLower = targetClinic.clinicUserId.toLowerCase();
                const cEmailLower = targetClinic.clinicEmail.toLowerCase();

                currentClinicShares = currentClinicShares.filter(s => {
                    const sId = String(s.clinicId || '').trim().toLowerCase();
                    const sUser = String(s.clinicUserId || '').trim().toLowerCase();
                    const sEmail = String(s.clinicEmail || '').trim().toLowerCase();
                    return !(
                        (cIdLower && (sId === cIdLower || sUser === cIdLower)) ||
                        (cUserLower && (sId === cUserLower || sUser === cUserLower)) ||
                        (cEmailLower && sEmail === cEmailLower)
                    );
                });

                currentClinicShares.push({
                    clinicId: targetClinic.clinicId,
                    clinicUserId: targetClinic.clinicUserId,
                    clinicEmail: targetClinic.clinicEmail,
                    clinicName: targetClinic.clinicName,
                    clinicLocation: targetClinic.clinicLocation,
                    sharedByPatientId: String(resolvedCallerUuid),
                    sharedByPatientName: resolvedPatientName || 'Patient',
                    consentConfirmed: true,
                    sharedAt
                });

                auditLog.push({
                    action: 'SHARE_CLINIC',
                    recipientType: 'clinic',
                    recipientId: targetClinic.clinicId,
                    recipientUserId: targetClinic.clinicUserId,
                    recipientName: targetClinic.clinicName,
                    patientId: String(resolvedCallerUuid),
                    patientName: resolvedPatientName || 'Patient',
                    consentConfirmed: true,
                    timestamp: sharedAt
                });
            }

            parsedNotes.sharedWithClinics = currentClinicShares;
            parsedNotes.shareAuditLog = auditLog;
            parsedNotes.updatedAt = sharedAt;

            const updated = await MedicalRecord.findByIdAndUpdate(recId, {
                notes: JSON.stringify(parsedNotes)
            });
            if (updated) {
                updatedRecords.push(formatRecord(updated));
            }
        }

        // Notify each explicitly selected clinic
        if (updatedRecords.length > 0) {
            for (const targetClinic of resolvedClinics) {
                const targetNotifId = targetClinic.clinicId || targetClinic.clinicUserId;
                if (!targetNotifId) continue;
                try {
                    await Notification.create({
                        recipient_role: 'Clinic',
                        recipient_id: String(targetNotifId),
                        title: 'New Health Records Shared',
                        message: `${resolvedPatientName || 'A patient'} shared ${updatedRecords.length} health record(s) with ${targetClinic.clinicName}.`,
                        type: 'RECORD_SHARED'
                    });
                } catch (_) {}
            }
        }

        const recipientSummary = resolvedClinics.length === 1
            ? resolvedClinics[0].clinicName
            : `${resolvedClinics.length} clinics`;

        return res.json({
            success: true,
            message: `Successfully shared ${updatedRecords.length} record(s) with ${recipientSummary}.`,
            records: updatedRecords,
            sharedClinics: resolvedClinics
        });
    } catch (err) {
        console.error('Share Medical Records With Clinics Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to share health records with clinic.' });
    }
};

// 10. GET RECORDS EXPLICITLY SHARED WITH A CLINIC (STRICTLY CLINIC-SCOPED)
exports.getSharedRecordsForClinic = async (req, res) => {
    if (!req.user || !req.user.id) {
        return res.status(401).json({
            success: false,
            message: 'Authentication required to fetch shared patient records.'
        });
    }

    const callerRole = normalizeCallerRole(req.user.role);
    const callerIsClinic = isClinicRole(callerRole);
    const callerIsMainAdmin = isMainAdminRole(callerRole);
    if (!callerIsClinic && !callerIsMainAdmin) {
        return res.status(403).json({
            success: false,
            message: 'Access Denied: Only authorized clinic accounts or Main Admin can fetch shared clinic records.'
        });
    }

    const requestedClinicId = req.query.clinicId ? String(req.query.clinicId).trim() : '';
    const { patientId } = req.query;

    try {
        const effectiveClinicId = callerIsMainAdmin && requestedClinicId ? requestedClinicId : req.user.id;
        const clinicIdSet = await buildClinicIdentifierSet(effectiveClinicId, callerIsClinic ? req.user : null);
        if (clinicIdSet.size === 0) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Unable to verify clinic identity.'
            });
        }
        if (callerIsClinic && requestedClinicId && !clinicIdSet.has(requestedClinicId.toLowerCase())) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: You cannot view records shared with another clinic.'
            });
        }

        const query = {};
        if (patientId) {
            const resolvedPatientUuid = await resolveUserUuid(patientId).catch(() => null);
            query.patient_id = resolvedPatientUuid || patientId;
        }

        const allRecords = await MedicalRecord.find(query);
        const authorized = allRecords
            .map((rec) => formatRecord(rec, { listView: true }))
            .filter(rec => isClinicAuthorizedForRecord(rec, clinicIdSet));

        const pageParams = parsePaginationParams(req.query, { defaultLimit: 50 });
        const { items: pagedAuthorized, pagination } = paginateArray(authorized, pageParams);

        // Enrich patientName from User only for the current page
        const enriched = [];
        for (const rec of pagedAuthorized) {
            const sanitized = sanitizeRecordForClinicViewer(rec, clinicIdSet);
            if ((!sanitized.patientName || sanitized.patientName === 'Patient') && sanitized.patientId) {
                const pUser = await User.findById(sanitized.patientId).catch(() => null);
                if (pUser && (pUser.name || pUser.full_name)) {
                    sanitized.patientName = String(pUser.name || pUser.full_name).trim();
                }
            }
            enriched.push(sanitized);
        }

        return res.json({
            success: true,
            count: enriched.length,
            totalCount: pagination.total,
            pagination,
            records: enriched
        });
    } catch (err) {
        console.error('Get Shared Records For Clinic Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch shared records for clinic.' });
    }
};

// 11. REVOKE CLINIC SHARING PERMISSION (PATIENT OWNER ONLY — DOES NOT AFFECT DOCTOR ACCESS)
exports.revokeClinicRecordShare = async (req, res) => {
    const { id } = req.params;
    const clinicId = req.params.clinicId || req.body?.clinicId || req.query?.clinicId;

    if (!req.user || !req.user.id) {
        return res.status(401).json({ success: false, message: 'Authentication required to revoke clinic sharing permission.' });
    }

    if (!clinicId || !String(clinicId).trim()) {
        return res.status(400).json({ success: false, message: 'clinicId is required to revoke clinic sharing permission.' });
    }

    try {
        const existing = await MedicalRecord.findById(id);
        if (!existing) {
            return res.status(404).json({ success: false, message: 'Health record not found.' });
        }

        const resolvedCallerUuid = await resolveUserUuid(req.user.id);
        if (!resolvedCallerUuid || String(existing.patient_id) !== String(resolvedCallerUuid)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only the patient owner can revoke clinic sharing permissions.'
            });
        }

        const targetIds = await buildClinicIdentifierSet(clinicId, null);
        targetIds.add(String(clinicId).trim().toLowerCase());

        const parsedNotes = parseRecordNotes(existing);
        const currentShares = Array.isArray(parsedNotes.sharedWithClinics) ? parsedNotes.sharedWithClinics : [];
        const removedClinicEntry = currentShares.find(s => {
            const sCId = String(s.clinicId || '').trim().toLowerCase();
            const sUserId = String(s.clinicUserId || '').trim().toLowerCase();
            const sEmail = String(s.clinicEmail || '').trim().toLowerCase();
            return targetIds.has(sCId) || targetIds.has(sUserId) || targetIds.has(sEmail);
        });

        parsedNotes.sharedWithClinics = currentShares.filter(s => {
            const sCId = String(s.clinicId || '').trim().toLowerCase();
            const sUserId = String(s.clinicUserId || '').trim().toLowerCase();
            const sEmail = String(s.clinicEmail || '').trim().toLowerCase();
            return !(targetIds.has(sCId) || targetIds.has(sUserId) || targetIds.has(sEmail));
        });

        const revokedAt = new Date().toISOString();
        const auditLog = Array.isArray(parsedNotes.shareAuditLog) ? [...parsedNotes.shareAuditLog] : [];
        auditLog.push({
            action: 'REVOKE_CLINIC',
            recipientType: 'clinic',
            recipientId: String(removedClinicEntry?.clinicId || clinicId || ''),
            recipientName: String(removedClinicEntry?.clinicName || 'Clinic'),
            patientId: String(resolvedCallerUuid),
            timestamp: revokedAt
        });
        parsedNotes.shareAuditLog = auditLog;
        parsedNotes.updatedAt = revokedAt;

        const updated = await MedicalRecord.findByIdAndUpdate(id, {
            notes: JSON.stringify(parsedNotes)
        });

        return res.json({
            success: true,
            message: 'Clinic sharing permission revoked successfully.',
            record: formatRecord(updated)
        });
    } catch (err) {
        console.error('Revoke Clinic Share Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to revoke clinic sharing permission.' });
    }
};

// 11. LIST AUTHORIZED ATTACHMENTS FOR A SPECIFIC REFERRAL (Patient Owner, Receiving Doctor/Clinic, or Main Admin ONLY)
exports.getReferralAttachments = async (req, res) => {
    const referralId = String(req.params?.referralId || '').trim();
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to view referral attachments.'
            });
        }
        if (!referralId) {
            return res.status(400).json({ success: false, message: 'referralId is required.' });
        }

        const { Referral } = require('../models/Schemas');
        const refRow = await Referral.findById(referralId).catch(() => null);
        if (!refRow) {
            return res.status(404).json({ success: false, message: 'Referral not found.' });
        }

        const requesterId = String(req.user.id).trim();
        const requesterRole = normalizeCallerRole(req.user.role);
        let isAuthorized = false;

        if (isMainAdminRole(requesterRole)) {
            isAuthorized = true;
        } else if (requesterRole === 'patient') {
            const resolvedRequesterUuid = await resolveUserUuid(requesterId);
            const ownerCandidates = new Set(
                [refRow.referrer_patient_id, refRow.referred_patient_id]
                    .filter(Boolean)
                    .map((v) => String(v).trim())
            );
            if (ownerCandidates.has(requesterId) || (resolvedRequesterUuid && ownerCandidates.has(String(resolvedRequesterUuid)))) {
                isAuthorized = true;
            }
        } else if (isDoctorRole(requesterRole)) {
            const docIdSet = await buildDoctorIdentifierSet(requesterId, req.user);
            const refDocCandidates = [
                refRow.doctor_id,
                refRow.assigned_doctor_id,
                refRow.accepted_by_doctor_id,
                refRow.referrer_patient_id,
                refRow.referrer_id
            ]
                .filter(Boolean)
                .map((v) => String(v).trim().toLowerCase());
            if (refDocCandidates.some((c) => docIdSet.has(c))) {
                isAuthorized = true;
            }
        } else if (isClinicRole(requesterRole)) {
            const clinicIdSet = await buildClinicIdentifierSet(requesterId, req.user);
            const refClinicCandidates = [
                refRow.clinic_id,
                refRow.referring_clinic_id,
                refRow.referrer_patient_id
            ]
                .filter(Boolean)
                .map((v) => String(v).trim().toLowerCase());
            if (refClinicCandidates.some((c) => clinicIdSet.has(c))) {
                isAuthorized = true;
            } else {
                try {
                    const { ClinicDoctor } = require('../models/Schemas');
                    const refDocIds = [refRow.doctor_id, refRow.assigned_doctor_id, refRow.accepted_by_doctor_id]
                        .filter(Boolean)
                        .map((v) => String(v).trim().toLowerCase());
                    if (refDocIds.length > 0 && ClinicDoctor && typeof ClinicDoctor.getDoctorIdsForClinic === 'function') {
                        for (const cid of clinicIdSet) {
                            const assocDocIds = await ClinicDoctor.getDoctorIdsForClinic(cid).catch(() => []);
                            if ((assocDocIds || []).some((id) => refDocIds.includes(String(id || '').trim().toLowerCase()))) {
                                isAuthorized = true;
                                break;
                            }
                        }
                    }
                } catch (_) {}
            }
        }

        if (!isAuthorized) {
            return res.status(403).json({
                success: false,
                authorized: false,
                message: 'Access Denied: You are not authorized to view attachments for this referral.'
            });
        }

        const allRecords = await MedicalRecord.find({}).catch(() => []);
        const matched = [];
        for (const r of (allRecords || [])) {
            const f = formatRecord(r);
            if (String(f.referralId || '').trim() === referralId) {
                matched.push({
                    id: f.id,
                    referralId: f.referralId,
                    title: f.title,
                    category: f.category,
                    fileName: f.fileName,
                    fileType: f.fileType,
                    mimeType: f.mimeType,
                    fileSize: f.fileSize,
                    uploadedAt: f.uploadedAt,
                    patientName: f.patientName,
                    doctorName: f.doctorName
                });
            }
        }

        matched.sort((a, b) => new Date(a.uploadedAt || 0).getTime() - new Date(b.uploadedAt || 0).getTime());

        return res.json({
            success: true,
            referralId,
            count: matched.length,
            attachments: matched
        });
    } catch (err) {
        console.error('Get Referral Attachments Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to load referral attachments.' });
    }
};

exports.formatRecord = formatRecord;


registerLazyModule("controllers/recordController", module.exports);
export default module.exports;
