// Auto-ported from backend/src/controllers/verificationController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../../multerCompat.js';
import __dep_1 from '../models/Schemas.js';
import __dep_2 from '../config/supabase.js';
import __dep_3 from '../utils/accountStatusHelper.js';
import __dep_4 from '../utils/certificateVerificationHelper.js';
import __dep_5 from '../utils/doctorContactPrivacyHelper.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "multer": return __dep_0;
    case "../models/Schemas": return __dep_1;
    case "../config/supabase": return __dep_2;
    case "../utils/accountStatusHelper": return __dep_3;
    case "../utils/certificateVerificationHelper": return __dep_4;
    case "../utils/doctorContactPrivacyHelper": return __dep_5;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/verificationController`);
  }
}

const multer = require('multer');
const { Dentist, Clinic, User, Notification } = require('../models/Schemas');
const { supabaseAdmin } = require('../config/supabase');
const { isRecordDeleted } = require('../utils/accountStatusHelper');
const {
    VERIFICATION_STATUS,
    CERTIFICATE_TYPES,
    MAX_CERTIFICATE_BYTES,
    isAdminVerifier,
    getVerificationStatusLabel,
    resolveCertificateInfo,
    resolveDoctorCertificateType,
    detectCertificateFileType,
    parseCertificateInput,
    storePrivateCertificate,
    fetchPrivateCertificateBuffer,
    persistVerificationState,
} = require('../utils/certificateVerificationHelper');

const certUpload = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: MAX_CERTIFICATE_BYTES + 1024 * 1024 },
});

function requireAuthorizedAdmin(req, res) {
    if (!req.user) {
        res.status(401).json({ success: false, message: 'Authentication required.' });
        return false;
    }
    if (!isAdminVerifier(req)) {
        res.status(403).json({
            success: false,
            code: 'ADMIN_VERIFICATION_ONLY',
            message: 'Access denied. Only authorized Admin users can access verification documents or approve/reject certificates.'
        });
        return false;
    }
    return true;
}

const {
    canViewDoctorPersonalPhone,
    buildContactFieldsForViewer,
} = require('../utils/doctorContactPrivacyHelper');

function buildDoctorVerificationItem(d, req = null) {
    const uObj = Array.isArray(d.users) ? (d.users[0] || {}) : (d.users || d.user || {});
    const cObj = Array.isArray(d.clinics) ? (d.clinics[0] || {}) : (d.clinics || d.clinic || {});
    const info = resolveCertificateInfo(d, 'doctor');
    const canViewPersonal = req ? canViewDoctorPersonalPhone(req, d) : false;
    const contactFields = buildContactFieldsForViewer(d, { canViewPersonal });
    const rawName = String(d.name || uObj.name || 'Doctor').trim();
    const displayName = rawName.toLowerCase().startsWith('dr.') || rawName.toLowerCase().startsWith('dr ')
        ? rawName
        : `Dr. ${rawName}`;
    const specialty = String(d.speciality || d.specialty || 'General Medicine').trim();

    return {
        id: String(d.id || ''),
        entityType: 'doctor',
        userId: String(d.user_id || uObj.id || ''),
        name: displayName,
        specialty,
        speciality: specialty,
        qualification: String(d.qualifications || d.qualification || '').trim(),
        licenseNumber: String(d.license_number || d.licenseNumber || '').trim(),
        ...contactFields,
        email: String(d.email || uObj.email || '').trim(),
        clinicName: String(d.clinic_name || cObj.clinic_name || '').trim(),
        city: String(d.city || uObj.city || '').trim(),
        state: String(d.state || uObj.state || '').trim(),
        verificationStatus: info.verificationStatus,
        verification_status: info.verificationStatus,
        statusLabel: info.statusLabel,
        isApproved: info.isApproved,
        hasCertificate: info.hasCertificate,
        needsCertificateReview: info.needsCertificateReview,
        isLegacyUnverified: info.isLegacyUnverified,
        certificateType: info.certificateType || resolveDoctorCertificateType(specialty),
        certificateFileName: info.certificateFileName,
        certificateMimeType: info.certificateMimeType,
        submittedAt: info.certificateSubmittedAt || d.created_at || null,
        reviewedAt: info.certificateReviewedAt,
        reviewedBy: info.certificateReviewedBy,
        rejectionReason: info.rejectionReason,
        auditHistory: info.auditHistory,
    };
}

function buildClinicVerificationItem(c) {
    const uObj = Array.isArray(c.users) ? (c.users[0] || {}) : (c.users || c.user || {});
    const info = resolveCertificateInfo(c, 'clinic');
    const clinicAddress = String(c.clinic_address || c.clinicAddress || c.location || '').trim();

    return {
        id: String(c.id || ''),
        entityType: 'clinic',
        userId: String(c.user_id || uObj.id || ''),
        clinicName: String(c.clinic_name || c.clinicName || uObj.name || 'Clinic').trim(),
        clinicAddress,
        location: String(c.location || clinicAddress).trim(),
        city: String(c.city || uObj.city || '').trim(),
        state: String(c.state || uObj.state || '').trim(),
        pincode: String(c.pincode || uObj.pincode || '').trim(),
        phone: String(c.phone || uObj.phone || '').trim(),
        email: String(c.email || uObj.email || '').trim(),
        verified: info.isApproved,
        verificationStatus: info.verificationStatus,
        verification_status: info.verificationStatus,
        statusLabel: info.statusLabel,
        isApproved: info.isApproved,
        hasCertificate: info.hasCertificate,
        needsCertificateReview: info.needsCertificateReview,
        isLegacyUnverified: info.isLegacyUnverified,
        certificateType: CERTIFICATE_TYPES.DMHO_REGISTRATION,
        certificateFileName: info.certificateFileName,
        certificateMimeType: info.certificateMimeType,
        submittedAt: info.certificateSubmittedAt || c.created_at || null,
        reviewedAt: info.certificateReviewedAt,
        reviewedBy: info.certificateReviewedBy,
        rejectionReason: info.rejectionReason,
        auditHistory: info.auditHistory,
    };
}

function computeSummaryCounts(items) {
    const summary = {
        total: items.length,
        pending: 0,
        resubmitted: 0,
        approved: 0,
        rejected: 0,
        missingCertificate: 0,
    };
    for (const item of items) {
        if (item.verificationStatus === VERIFICATION_STATUS.APPROVED) summary.approved++;
        else if (item.verificationStatus === VERIFICATION_STATUS.REJECTED) summary.rejected++;
        else if (item.verificationStatus === VERIFICATION_STATUS.RESUBMITTED) summary.resubmitted++;
        else summary.pending++;
        if (!item.hasCertificate) summary.missingCertificate++;
    }
    return summary;
}

function filterVerificationItems(items, rawStatus) {
    const filter = String(rawStatus || '').trim().toUpperCase();
    if (!filter || filter === 'ALL') return items;
    if (filter === 'MISSING_CERTIFICATE') {
        return items.filter((item) => !item.hasCertificate);
    }
    if (filter === 'PENDING') {
        return items.filter((item) => item.verificationStatus === VERIFICATION_STATUS.PENDING);
    }
    return items.filter((item) => item.verificationStatus === filter);
}

// 1. ADMIN: GET DOCTORS FOR CERTIFICATE VERIFICATION
exports.getDentistsForVerification = async (req, res) => {
    if (!requireAuthorizedAdmin(req, res)) return;
    try {
        if (typeof res.setHeader === 'function') {
            res.setHeader('Cache-Control', 'private, no-store, max-age=0');
        }
        const rawDentists = await Dentist.find({}).catch(() => []);
        const activeDentists = (rawDentists || []).filter((d) => d && !isRecordDeleted(d) && !(d.users && isRecordDeleted(d.users)));
        const items = activeDentists.map((d) => buildDoctorVerificationItem(d, req));
        const summary = computeSummaryCounts(items);
        const filtered = filterVerificationItems(items, req.query?.status);

        res.json({
            success: true,
            count: filtered.length,
            summary,
            dentists: filtered,
            doctors: filtered,
        });
    } catch (err) {
        console.error('Get Doctors Verification Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch doctors for verification.' });
    }
};

// 2. ADMIN: APPROVE / REJECT DOCTOR CERTIFICATE
exports.verifyDentist = async (req, res) => {
    if (!requireAuthorizedAdmin(req, res)) return;
    const { id } = req.params;
    const rawStatus = String(req.body?.status || '').trim().toUpperCase();
    const reason = String(req.body?.rejectionReason ?? req.body?.reason ?? req.body?.notes ?? '').trim();

    try {
        const normalizedTarget = rawStatus === 'VERIFIED' ? VERIFICATION_STATUS.APPROVED : rawStatus;
        const validStatuses = [
            VERIFICATION_STATUS.APPROVED,
            VERIFICATION_STATUS.REJECTED,
            VERIFICATION_STATUS.PENDING,
        ];
        if (!validStatuses.includes(normalizedTarget)) {
            return res.status(400).json({
                success: false,
                message: 'Invalid verification status. Allowed: APPROVED, REJECTED, PENDING_VERIFICATION.'
            });
        }

        if (normalizedTarget === VERIFICATION_STATUS.REJECTED && !reason) {
            return res.status(400).json({
                success: false,
                code: 'REJECTION_REASON_REQUIRED',
                message: 'A rejection reason is required when rejecting a doctor certificate.'
            });
        }

        const doctor = await Dentist.findById(id) || await Dentist.findOne({ user_id: id }).catch(() => null);
        if (!doctor) {
            return res.status(404).json({ success: false, message: 'Doctor record not found.' });
        }

        const prevInfo = resolveCertificateInfo(doctor, 'doctor');

        // Strict Approval Guard: NEVER allow approval without an uploaded & accessible registration certificate
        if (normalizedTarget === VERIFICATION_STATUS.APPROVED) {
            if (!prevInfo.hasCertificate || !prevInfo.storagePath) {
                return res.status(400).json({
                    success: false,
                    code: 'CERTIFICATE_REQUIRED_FOR_APPROVAL',
                    message: 'Cannot approve without an uploaded Medical / Dental Council Registration Certificate. Please request the doctor to upload their certificate first.'
                });
            }
            const storedFile = await fetchPrivateCertificateBuffer({
                storagePath: prevInfo.storagePath,
                storageBucket: prevInfo.storageBucket,
            }).catch(() => null);
            if (!storedFile || !storedFile.buffer || storedFile.buffer.length === 0) {
                return res.status(400).json({
                    success: false,
                    code: 'CERTIFICATE_FILE_INACCESSIBLE',
                    message: 'Cannot approve because the uploaded registration certificate file is missing or cannot be opened. Please request a fresh upload.'
                });
            }
        }

        const reviewerId = String(req.user?.id || '').trim() || null;
        const reviewerName = String(req.user?.name || req.user?.email || 'Admin').trim();
        const nowIso = new Date().toISOString();

        const auditEntry = await persistVerificationState({
            entityType: 'doctor',
            entityId: doctor.id,
            userId: doctor.user_id || doctor.users?.id || null,
            status: normalizedTarget,
            storagePath: prevInfo.storagePath || undefined,
            storageBucket: prevInfo.storageBucket || undefined,
            fileName: prevInfo.certificateFileName || undefined,
            mimeType: prevInfo.certificateMimeType || undefined,
            certificateType: prevInfo.certificateType || resolveDoctorCertificateType(doctor.speciality || doctor.specialty),
            reviewedAt: nowIso,
            reviewedBy: reviewerId,
            reviewerName,
            rejectionReason: normalizedTarget === VERIFICATION_STATUS.REJECTED ? reason : '',
            auditAction: normalizedTarget === VERIFICATION_STATUS.APPROVED
                ? 'APPROVED'
                : (normalizedTarget === VERIFICATION_STATUS.REJECTED ? 'REJECTED' : 'PENDING_REVIEW'),
            previousStatus: prevInfo.verificationStatus,
        });

        const recipientId = doctor.user_id || doctor.users?.id || doctor.id;
        if (recipientId) {
            if (normalizedTarget === VERIFICATION_STATUS.APPROVED) {
                await Notification.create({
                    recipient_role: 'Dentist',
                    recipient_id: recipientId,
                    title: 'Certificate Verification Approved',
                    message: 'Your registration certificate has been approved by Admin. Your doctor profile is now visible to patients.',
                    type: 'verification_approved',
                }).catch(() => null);
            } else if (normalizedTarget === VERIFICATION_STATUS.REJECTED) {
                await Notification.create({
                    recipient_role: 'Dentist',
                    recipient_id: recipientId,
                    title: 'Certificate Verification Rejected — Action Required',
                    message: `Your registration certificate was rejected. Reason: ${reason}. Please upload a corrected certificate for Admin review.`,
                    type: 'verification_rejected',
                }).catch(() => null);
            }
        }

        // Re-read authoritative updated doctor record from database to confirm persistence before returning success
        const refreshedDoctor = await Dentist.findById(doctor.id).catch(() => null);
        if (refreshedDoctor) {
            const persistedInfo = resolveCertificateInfo(refreshedDoctor, 'doctor');
            if (persistedInfo.verificationStatus !== normalizedTarget) {
                console.error(
                    `[Verification] Persistence mismatch for doctor ${doctor.id}: expected ${normalizedTarget}, got ${persistedInfo.verificationStatus}`
                );
                return res.status(500).json({
                    success: false,
                    code: 'VERIFICATION_PERSISTENCE_MISMATCH',
                    message: 'Database did not persist the updated doctor verification status. Please retry.'
                });
            }
        }

        const authoritativeDoctor = refreshedDoctor || {
            ...doctor,
            verification_status: normalizedTarget,
            certificate_reviewed_at: nowIso,
            certificate_reviewed_by: reviewerId,
            certificate_rejection_reason: normalizedTarget === VERIFICATION_STATUS.REJECTED ? reason : '',
            verification_audit_history: [auditEntry, ...(prevInfo.auditHistory || [])],
        };
        const updatedItem = buildDoctorVerificationItem(authoritativeDoctor, req);

        if (typeof res.setHeader === 'function') {
            res.setHeader('Cache-Control', 'private, no-store, max-age=0');
        }
        res.json({
            success: true,
            message: `Doctor verification status updated to ${getVerificationStatusLabel(normalizedTarget)}.`,
            verificationStatus: updatedItem.verificationStatus,
            statusLabel: updatedItem.statusLabel,
            reviewedAt: updatedItem.reviewedAt || nowIso,
            reviewedBy: updatedItem.reviewedBy || reviewerId,
            dentist: updatedItem,
            doctor: updatedItem,
            auditEntry,
        });
    } catch (err) {
        console.error('Verify Doctor Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to update doctor verification status.' });
    }
};

// 3. ADMIN: GET CLINICS FOR CERTIFICATE VERIFICATION
exports.getClinicsForVerification = async (req, res) => {
    if (!requireAuthorizedAdmin(req, res)) return;
    try {
        if (typeof res.setHeader === 'function') {
            res.setHeader('Cache-Control', 'private, no-store, max-age=0');
        }
        const rawClinics = await Clinic.find({}).catch(() => []);
        const activeClinics = (rawClinics || []).filter((c) => c && !isRecordDeleted(c) && !(c.users && isRecordDeleted(c.users)));
        const items = activeClinics.map(buildClinicVerificationItem);
        const summary = computeSummaryCounts(items);
        const filtered = filterVerificationItems(items, req.query?.status);

        res.json({
            success: true,
            count: filtered.length,
            summary,
            clinics: filtered,
        });
    } catch (err) {
        console.error('Get Clinics Verification Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch clinics for verification.' });
    }
};

// 4. ADMIN: APPROVE / REJECT CLINIC DM&HO CERTIFICATE
exports.verifyClinic = async (req, res) => {
    if (!requireAuthorizedAdmin(req, res)) return;
    const { id } = req.params;
    const rawStatus = String(req.body?.status || '').trim().toUpperCase();
    const reason = String(req.body?.rejectionReason ?? req.body?.reason ?? req.body?.notes ?? '').trim();

    try {
        const normalizedTarget = rawStatus === 'VERIFIED' ? VERIFICATION_STATUS.APPROVED : rawStatus;
        const validStatuses = [
            VERIFICATION_STATUS.APPROVED,
            VERIFICATION_STATUS.REJECTED,
            VERIFICATION_STATUS.PENDING,
        ];
        if (!validStatuses.includes(normalizedTarget)) {
            return res.status(400).json({
                success: false,
                message: 'Invalid verification status. Allowed: APPROVED, REJECTED, PENDING_VERIFICATION.'
            });
        }

        if (normalizedTarget === VERIFICATION_STATUS.REJECTED && !reason) {
            return res.status(400).json({
                success: false,
                code: 'REJECTION_REASON_REQUIRED',
                message: 'A rejection reason is required when rejecting a clinic DM&HO certificate.'
            });
        }

        const clinic = await Clinic.findById(id) || await Clinic.findOne({ user_id: id }).catch(() => null);
        if (!clinic) {
            return res.status(404).json({ success: false, message: 'Clinic record not found.' });
        }

        const prevInfo = resolveCertificateInfo(clinic, 'clinic');

        // Strict Approval Guard: NEVER allow clinic approval without an uploaded & accessible DM&HO certificate
        if (normalizedTarget === VERIFICATION_STATUS.APPROVED) {
            if (!prevInfo.hasCertificate || !prevInfo.storagePath) {
                return res.status(400).json({
                    success: false,
                    code: 'CERTIFICATE_REQUIRED_FOR_APPROVAL',
                    message: 'Cannot approve without an uploaded DM&HO Registration Certificate. Please request the clinic to upload its certificate first.'
                });
            }
            const storedFile = await fetchPrivateCertificateBuffer({
                storagePath: prevInfo.storagePath,
                storageBucket: prevInfo.storageBucket,
            }).catch(() => null);
            if (!storedFile || !storedFile.buffer || storedFile.buffer.length === 0) {
                return res.status(400).json({
                    success: false,
                    code: 'CERTIFICATE_FILE_INACCESSIBLE',
                    message: 'Cannot approve because the uploaded DM&HO certificate file is missing or cannot be opened. Please request a fresh upload.'
                });
            }
        }

        const reviewerId = String(req.user?.id || '').trim() || null;
        const reviewerName = String(req.user?.name || req.user?.email || 'Admin').trim();
        const nowIso = new Date().toISOString();

        const auditEntry = await persistVerificationState({
            entityType: 'clinic',
            entityId: clinic.id,
            userId: clinic.user_id || clinic.users?.id || null,
            status: normalizedTarget,
            storagePath: prevInfo.storagePath || undefined,
            storageBucket: prevInfo.storageBucket || undefined,
            fileName: prevInfo.certificateFileName || undefined,
            mimeType: prevInfo.certificateMimeType || undefined,
            certificateType: CERTIFICATE_TYPES.DMHO_REGISTRATION,
            reviewedAt: nowIso,
            reviewedBy: reviewerId,
            reviewerName,
            rejectionReason: normalizedTarget === VERIFICATION_STATUS.REJECTED ? reason : '',
            auditAction: normalizedTarget === VERIFICATION_STATUS.APPROVED
                ? 'APPROVED'
                : (normalizedTarget === VERIFICATION_STATUS.REJECTED ? 'REJECTED' : 'PENDING_REVIEW'),
            previousStatus: prevInfo.verificationStatus,
        });

        const recipientId = clinic.user_id || clinic.users?.id || clinic.id;
        if (recipientId) {
            if (normalizedTarget === VERIFICATION_STATUS.APPROVED) {
                await Notification.create({
                    recipient_role: 'Clinic',
                    recipient_id: recipientId,
                    title: 'DM&HO Certificate Verification Approved',
                    message: 'Your clinic DM&HO registration certificate has been approved by Admin. Your clinic is now publicly visible.',
                    type: 'verification_approved',
                }).catch(() => null);
            } else if (normalizedTarget === VERIFICATION_STATUS.REJECTED) {
                await Notification.create({
                    recipient_role: 'Clinic',
                    recipient_id: recipientId,
                    title: 'DM&HO Certificate Verification Rejected — Action Required',
                    message: `Your clinic DM&HO registration certificate was rejected. Reason: ${reason}. Please upload a corrected certificate for Admin review.`,
                    type: 'verification_rejected',
                }).catch(() => null);
            }
        }

        // Re-read authoritative updated clinic record from database to confirm persistence before returning success
        const refreshedClinic = await Clinic.findById(clinic.id).catch(() => null);
        if (refreshedClinic) {
            const persistedInfo = resolveCertificateInfo(refreshedClinic, 'clinic');
            if (persistedInfo.verificationStatus !== normalizedTarget) {
                console.error(
                    `[Verification] Persistence mismatch for clinic ${clinic.id}: expected ${normalizedTarget}, got ${persistedInfo.verificationStatus}`
                );
                return res.status(500).json({
                    success: false,
                    code: 'VERIFICATION_PERSISTENCE_MISMATCH',
                    message: 'Database did not persist the updated clinic verification status. Please retry.'
                });
            }
        }

        const authoritativeClinic = refreshedClinic || {
            ...clinic,
            verified: normalizedTarget === VERIFICATION_STATUS.APPROVED,
            verification_status: normalizedTarget,
            certificate_reviewed_at: nowIso,
            certificate_reviewed_by: reviewerId,
            certificate_rejection_reason: normalizedTarget === VERIFICATION_STATUS.REJECTED ? reason : '',
            verification_audit_history: [auditEntry, ...(prevInfo.auditHistory || [])],
        };
        const updatedItem = buildClinicVerificationItem(authoritativeClinic);

        if (typeof res.setHeader === 'function') {
            res.setHeader('Cache-Control', 'private, no-store, max-age=0');
        }
        res.json({
            success: true,
            message: `Clinic verification status updated to ${getVerificationStatusLabel(normalizedTarget)}.`,
            verificationStatus: updatedItem.verificationStatus,
            statusLabel: updatedItem.statusLabel,
            reviewedAt: updatedItem.reviewedAt || nowIso,
            reviewedBy: updatedItem.reviewedBy || reviewerId,
            clinic: updatedItem,
            auditEntry,
        });
    } catch (err) {
        console.error('Verify Clinic Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to update clinic verification status.' });
    }
};

// 5. ADMIN-ONLY: SECURE CERTIFICATE VIEW / DOWNLOAD (NO PUBLIC URLS)
exports.viewOrDownloadCertificate = async (req, res) => {
    if (!requireAuthorizedAdmin(req, res)) return;
    const rawType = String(req.params?.entityType || '').trim().toLowerCase();
    const entityId = String(req.params?.id || '').trim();

    if (!['doctor', 'dentist', 'clinic'].includes(rawType) || !entityId) {
        return res.status(400).json({ success: false, message: 'Valid entityType (doctor|clinic) and id are required.' });
    }
    const entityType = rawType === 'clinic' ? 'clinic' : 'doctor';

    try {
        const record = entityType === 'clinic'
            ? (await Clinic.findById(entityId) || await Clinic.findOne({ user_id: entityId }).catch(() => null))
            : (await Dentist.findById(entityId) || await Dentist.findOne({ user_id: entityId }).catch(() => null));

        if (!record) {
            return res.status(404).json({ success: false, message: `${entityType === 'clinic' ? 'Clinic' : 'Doctor'} record not found.` });
        }

        const info = resolveCertificateInfo(record, entityType);
        if (!info.storagePath) {
            return res.status(404).json({
                success: false,
                code: 'CERTIFICATE_NOT_UPLOADED',
                message: 'No verification certificate has been uploaded for this account yet.'
            });
        }

        const fileObj = await fetchPrivateCertificateBuffer({
            storagePath: info.storagePath,
            storageBucket: info.storageBucket,
        });
        if (!fileObj || !fileObj.buffer || fileObj.buffer.length === 0) {
            return res.status(404).json({
                success: false,
                code: 'CERTIFICATE_FILE_MISSING',
                message: 'Certificate file could not be retrieved from private storage.'
            });
        }

        const mimeType = info.certificateMimeType || fileObj.mimeType || 'application/octet-stream';
        const fileName = (info.certificateFileName || fileObj.fileName || 'certificate').replace(/["\r\n]/g, '_');

        res.setHeader('Cache-Control', 'private, no-store, max-age=0');
        if (String(req.query?.format || '').toLowerCase() === 'json') {
            return res.json({
                success: true,
                entityType,
                entityId: String(record.id),
                fileName,
                mimeType,
                sizeBytes: fileObj.buffer.length,
                base64: fileObj.buffer.toString('base64'),
            });
        }

        const disposition = String(req.query?.download || '') === '1' || String(req.query?.download || '').toLowerCase() === 'true'
            ? 'attachment'
            : 'inline';
        res.setHeader('Content-Type', mimeType);
        res.setHeader('Content-Disposition', `${disposition}; filename="${fileName}"`);
        return res.status(200).send(fileObj.buffer);
    } catch (err) {
        console.error('View/Download Certificate Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to retrieve verification certificate.' });
    }
};

// 6. ADMIN-ONLY: AUDIT HISTORY FOR DOCTOR OR CLINIC
exports.getVerificationAuditHistory = async (req, res) => {
    if (!requireAuthorizedAdmin(req, res)) return;
    const rawType = String(req.params?.entityType || '').trim().toLowerCase();
    const entityId = String(req.params?.id || '').trim();
    if (rawType !== 'clinic' && rawType !== 'doctor' && rawType !== 'dentist') {
        return res.status(400).json({ success: false, message: 'Invalid entityType. Must be doctor or clinic.' });
    }
    const entityType = rawType === 'clinic' ? 'clinic' : 'doctor';

    try {
        let dbLogs = [];
        try {
            const { data } = await supabaseAdmin
                .from('verification_audit_logs')
                .select('*')
                .eq('entity_type', entityType)
                .eq('entity_id', entityId)
                .order('created_at', { ascending: false });
            if (Array.isArray(data)) dbLogs = data;
        } catch (_) { }

        const record = entityType === 'clinic'
            ? (await Clinic.findById(entityId).catch(() => null))
            : (await Dentist.findById(entityId).catch(() => null));
        const info = record ? resolveCertificateInfo(record, entityType) : { auditHistory: [] };
        const history = dbLogs.length > 0 ? dbLogs : (info.auditHistory || []);

        return res.json({
            success: true,
            entityType,
            entityId,
            count: history.length,
            auditHistory: history,
        });
    } catch (err) {
        console.error('Get Verification Audit History Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to fetch verification audit history.' });
    }
};

// 6b. ADMIN-ONLY: REQUEST CERTIFICATE UPLOAD FOR EXISTING ACCOUNTS WITHOUT CERTIFICATE
exports.requestCertificateUpload = async (req, res) => {
    if (!requireAuthorizedAdmin(req, res)) return;
    const rawType = String(req.params?.entityType || '').trim().toLowerCase();
    const entityId = String(req.params?.id || '').trim();
    if (!['doctor', 'dentist', 'clinic'].includes(rawType) || !entityId) {
        return res.status(400).json({ success: false, message: 'Valid entityType (doctor|clinic) and id are required.' });
    }
    const entityType = rawType === 'clinic' ? 'clinic' : 'doctor';
    const customNote = String(req.body?.note || req.body?.message || '').trim();

    try {
        const record = entityType === 'clinic'
            ? (await Clinic.findById(entityId) || await Clinic.findOne({ user_id: entityId }).catch(() => null))
            : (await Dentist.findById(entityId) || await Dentist.findOne({ user_id: entityId }).catch(() => null));

        if (!record) {
            return res.status(404).json({ success: false, message: `${entityType === 'clinic' ? 'Clinic' : 'Doctor'} record not found.` });
        }

        const prevInfo = resolveCertificateInfo(record, entityType);
        const reviewerId = String(req.user?.id || '').trim() || null;
        const reviewerName = String(req.user?.name || req.user?.email || 'Admin').trim();
        const nowIso = new Date().toISOString();
        const certLabel = entityType === 'clinic'
            ? 'DM&HO Registration Certificate'
            : 'Medical / Dental Council Registration Certificate';

        // Keep account PENDING_VERIFICATION until document is uploaded and verified
        const auditEntry = await persistVerificationState({
            entityType,
            entityId: record.id,
            userId: record.user_id || record.users?.id || null,
            status: VERIFICATION_STATUS.PENDING,
            storagePath: prevInfo.storagePath || undefined,
            storageBucket: prevInfo.storageBucket || undefined,
            fileName: prevInfo.certificateFileName || undefined,
            mimeType: prevInfo.certificateMimeType || undefined,
            certificateType: prevInfo.certificateType || (entityType === 'clinic'
                ? CERTIFICATE_TYPES.DMHO_REGISTRATION
                : resolveDoctorCertificateType(record.speciality || record.specialty)),
            reviewedAt: nowIso,
            reviewedBy: reviewerId,
            reviewerName,
            rejectionReason: customNote || '',
            auditAction: 'CERTIFICATE_UPLOAD_REQUESTED',
            previousStatus: prevInfo.verificationStatus,
        });

        const recipientId = record.user_id || record.users?.id || record.id;
        if (recipientId) {
            await Notification.create({
                recipient_role: entityType === 'clinic' ? 'Clinic' : 'Dentist',
                recipient_id: recipientId,
                title: 'Certificate Upload Required for Verification',
                message: customNote
                    ? `Admin requested your ${certLabel}: ${customNote}`
                    : `Admin has requested you to upload your ${certLabel} so your account can be reviewed and approved.`,
                type: 'verification_upload_requested',
            }).catch(() => null);
        }

        return res.status(200).json({
            success: true,
            entityType,
            entityId: String(record.id),
            verificationStatus: VERIFICATION_STATUS.PENDING,
            message: `Certificate upload request sent to the ${entityType}. Account remains Pending Verification until uploaded and approved.`,
            auditEntry,
        });
    } catch (err) {
        console.error('Request Certificate Upload Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to send certificate upload request.' });
    }
};

// 7. AUTHENTICATED DOCTOR OR CLINIC: GET OWN VERIFICATION STATUS
exports.getMyVerificationStatus = async (req, res) => {
    if (!req.user) {
        return res.status(401).json({ success: false, message: 'Authentication required.' });
    }
    try {
        const callerId = String(req.user.id || '').trim();
        const roleLower = String(req.user.role || '').trim().toLowerCase();

        if (roleLower === 'clinic' || roleLower === 'clinic_admin' || roleLower === 'clinic_manager') {
            const clinic = await Clinic.findOne({ user_id: callerId }).catch(() => null)
                || await Clinic.findById(callerId).catch(() => null);
            if (!clinic) {
                return res.status(404).json({ success: false, message: 'Clinic profile not found.' });
            }
            const item = buildClinicVerificationItem(clinic);
            return res.json({ success: true, entityType: 'clinic', verification: item });
        }

        if (roleLower === 'dentist' || roleLower === 'doctor') {
            const doctor = await Dentist.findOne({ user_id: callerId }).catch(() => null)
                || await Dentist.findById(callerId).catch(() => null);
            if (!doctor) {
                return res.status(404).json({ success: false, message: 'Doctor profile not found.' });
            }
            const item = buildDoctorVerificationItem(doctor, req);
            if (typeof res.setHeader === 'function') {
                res.setHeader('Cache-Control', 'private, no-store, max-age=0');
            }
            return res.json({ success: true, entityType: 'doctor', verification: item });
        }

        return res.status(403).json({ success: false, message: 'Verification status applies to Doctor and Clinic accounts only.' });
    } catch (err) {
        console.error('Get My Verification Status Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to fetch verification status.' });
    }
};

// 8. DOCTOR: UPLOAD OR RE-UPLOAD REGISTRATION CERTIFICATE (NEVER AUTO-APPROVES)
exports.uploadDoctorCertificate = [
    (req, res, next) => {
        if (req.is('multipart/form-data')) {
            return certUpload.single('certificate')(req, res, (err) => {
                if (err) return res.status(400).json({ success: false, message: err.message });
                next();
            });
        }
        next();
    },
    async (req, res) => {
        if (!req.user) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }
        const { id } = req.params;
        try {
            const doctor = await Dentist.findById(id) || await Dentist.findOne({ user_id: id }).catch(() => null);
            if (!doctor) {
                return res.status(404).json({ success: false, message: 'Doctor record not found.' });
            }

            const callerId = String(req.user.id || '').trim();
            const isOwner = callerId && (callerId === String(doctor.user_id || '').trim() || callerId === String(doctor.id || '').trim());
            if (!isOwner && !isAdminVerifier(req)) {
                return res.status(403).json({
                    success: false,
                    message: 'Access denied. You can only upload certificates for your own doctor account.'
                });
            }

            const parsed = parseCertificateInput(req);
            if (!parsed.present) {
                return res.status(400).json({
                    success: false,
                    code: 'CERTIFICATE_REQUIRED',
                    message: 'Please attach your Medical / Dental Council Registration Certificate (PDF, JPG, JPEG, or PNG).'
                });
            }

            const validation = detectCertificateFileType(parsed.buffer, parsed.fileName, parsed.mimeType);
            if (!validation.valid) {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_CERTIFICATE_FILE',
                    message: validation.message
                });
            }

            const prevInfo = resolveCertificateInfo(doctor, 'doctor');
            const stored = await storePrivateCertificate({
                entityType: 'doctor',
                entityId: doctor.id,
                buffer: parsed.buffer,
                fileName: parsed.fileName,
                mimeType: validation.mimeType,
                extension: validation.extension,
            });

            // Re-upload NEVER auto-approves; transitions to RESUBMITTED if previously rejected/uploaded, else PENDING_VERIFICATION
            const nextStatus = (prevInfo.verificationStatus === VERIFICATION_STATUS.REJECTED || prevInfo.hasCertificate)
                ? VERIFICATION_STATUS.RESUBMITTED
                : VERIFICATION_STATUS.PENDING;
            const nowIso = new Date().toISOString();
            const certType = parsed.certificateType || resolveDoctorCertificateType(doctor.speciality || doctor.specialty);

            const auditEntry = await persistVerificationState({
                entityType: 'doctor',
                entityId: doctor.id,
                userId: doctor.user_id || doctor.users?.id || null,
                status: nextStatus,
                storagePath: stored.storagePath,
                storageBucket: stored.storageBucket,
                fileName: stored.fileName,
                mimeType: stored.mimeType,
                certificateType: certType,
                submittedAt: nowIso,
                reviewedAt: null,
                reviewedBy: null,
                reviewerName: String(req.user?.name || 'Doctor').trim(),
                rejectionReason: '',
                auditAction: nextStatus === VERIFICATION_STATUS.RESUBMITTED ? 'RESUBMITTED' : 'SUBMITTED',
                previousStatus: prevInfo.verificationStatus,
            });

            const recipientId = doctor.user_id || doctor.users?.id || doctor.id;
            if (recipientId) {
                await Notification.create({
                    recipient_role: 'Dentist',
                    recipient_id: recipientId,
                    title: 'Certificate Uploaded Successfully',
                    message: nextStatus === VERIFICATION_STATUS.RESUBMITTED
                        ? 'Your corrected registration certificate has been resubmitted and is awaiting fresh Admin approval.'
                        : 'Your registration certificate has been uploaded and is pending Admin verification.',
                    type: 'verification_submitted',
                }).catch(() => null);
            }
            await Notification.create({
                recipient_role: 'Admin',
                recipient_id: 'ALL_ADMINS',
                title: nextStatus === VERIFICATION_STATUS.RESUBMITTED
                    ? 'Doctor Certificate Resubmitted for Review'
                    : 'Doctor Certificate Uploaded for Verification',
                message: `Dr. ${String(doctor.name || doctor.users?.name || 'Doctor').replace(/^Dr\.?\s*/i, '')} uploaded a registration certificate for Admin review.`,
                type: 'verification_pending',
            }).catch(() => null);

            const updatedItem = buildDoctorVerificationItem({
                ...doctor,
                verification_status: nextStatus,
                certificate_storage_path: stored.storagePath,
                certificate_storage_bucket: stored.storageBucket,
                certificate_file_name: stored.fileName,
                certificate_mime_type: stored.mimeType,
                certificate_type: certType,
                certificate_submitted_at: nowIso,
                certificate_rejection_reason: '',
                verification_audit_history: [auditEntry, ...(prevInfo.auditHistory || [])],
            });

            return res.status(200).json({
                success: true,
                message: nextStatus === VERIFICATION_STATUS.RESUBMITTED
                    ? 'Corrected certificate resubmitted. Your profile will remain hidden until Admin approves the new document.'
                    : 'Certificate uploaded successfully. Your profile is pending Admin verification.',
                verification: updatedItem,
                doctor: updatedItem,
            });
        } catch (err) {
            console.error('Upload Doctor Certificate Error:', err.message);
            return res.status(500).json({ success: false, message: 'Failed to upload doctor registration certificate.' });
        }
    }
];

// 9. CLINIC: UPLOAD OR RE-UPLOAD DM&HO REGISTRATION CERTIFICATE (NEVER AUTO-APPROVES)
exports.uploadClinicCertificate = [
    (req, res, next) => {
        if (req.is('multipart/form-data')) {
            return certUpload.single('certificate')(req, res, (err) => {
                if (err) return res.status(400).json({ success: false, message: err.message });
                next();
            });
        }
        next();
    },
    async (req, res) => {
        if (!req.user) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }
        const { id } = req.params;
        try {
            const clinic = await Clinic.findById(id) || await Clinic.findOne({ user_id: id }).catch(() => null);
            if (!clinic) {
                return res.status(404).json({ success: false, message: 'Clinic record not found.' });
            }

            const callerId = String(req.user.id || '').trim();
            const isOwner = callerId && (callerId === String(clinic.user_id || '').trim() || callerId === String(clinic.id || '').trim());
            if (!isOwner && !isAdminVerifier(req)) {
                return res.status(403).json({
                    success: false,
                    message: 'Access denied. You can only upload certificates for your own clinic account.'
                });
            }

            const parsed = parseCertificateInput(req);
            if (!parsed.present) {
                return res.status(400).json({
                    success: false,
                    code: 'CERTIFICATE_REQUIRED',
                    message: 'Please attach your DM&HO Registration Certificate (PDF, JPG, JPEG, or PNG).'
                });
            }

            const validation = detectCertificateFileType(parsed.buffer, parsed.fileName, parsed.mimeType);
            if (!validation.valid) {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_CERTIFICATE_FILE',
                    message: validation.message
                });
            }

            const prevInfo = resolveCertificateInfo(clinic, 'clinic');
            const stored = await storePrivateCertificate({
                entityType: 'clinic',
                entityId: clinic.id,
                buffer: parsed.buffer,
                fileName: parsed.fileName,
                mimeType: validation.mimeType,
                extension: validation.extension,
            });

            // Re-upload NEVER auto-approves
            const nextStatus = (prevInfo.verificationStatus === VERIFICATION_STATUS.REJECTED || prevInfo.hasCertificate)
                ? VERIFICATION_STATUS.RESUBMITTED
                : VERIFICATION_STATUS.PENDING;
            const nowIso = new Date().toISOString();

            const auditEntry = await persistVerificationState({
                entityType: 'clinic',
                entityId: clinic.id,
                userId: clinic.user_id || clinic.users?.id || null,
                status: nextStatus,
                storagePath: stored.storagePath,
                storageBucket: stored.storageBucket,
                fileName: stored.fileName,
                mimeType: stored.mimeType,
                certificateType: CERTIFICATE_TYPES.DMHO_REGISTRATION,
                submittedAt: nowIso,
                reviewedAt: null,
                reviewedBy: null,
                reviewerName: String(req.user?.name || clinic.clinic_name || 'Clinic').trim(),
                rejectionReason: '',
                auditAction: nextStatus === VERIFICATION_STATUS.RESUBMITTED ? 'RESUBMITTED' : 'SUBMITTED',
                previousStatus: prevInfo.verificationStatus,
            });

            const recipientId = clinic.user_id || clinic.users?.id || clinic.id;
            if (recipientId) {
                await Notification.create({
                    recipient_role: 'Clinic',
                    recipient_id: recipientId,
                    title: 'DM&HO Certificate Uploaded Successfully',
                    message: nextStatus === VERIFICATION_STATUS.RESUBMITTED
                        ? 'Your corrected DM&HO registration certificate has been resubmitted and is awaiting fresh Admin approval.'
                        : 'Your DM&HO registration certificate has been uploaded and is pending Admin verification.',
                    type: 'verification_submitted',
                }).catch(() => null);
            }
            await Notification.create({
                recipient_role: 'Admin',
                recipient_id: 'ALL_ADMINS',
                title: nextStatus === VERIFICATION_STATUS.RESUBMITTED
                    ? 'Clinic DM&HO Certificate Resubmitted for Review'
                    : 'Clinic DM&HO Certificate Uploaded for Verification',
                message: `Clinic "${clinic.clinic_name || 'Clinic'}" uploaded a DM&HO registration certificate for Admin review.`,
                type: 'verification_pending',
            }).catch(() => null);

            const updatedItem = buildClinicVerificationItem({
                ...clinic,
                verified: false,
                verification_status: nextStatus,
                certificate_storage_path: stored.storagePath,
                certificate_storage_bucket: stored.storageBucket,
                certificate_file_name: stored.fileName,
                certificate_mime_type: stored.mimeType,
                certificate_type: CERTIFICATE_TYPES.DMHO_REGISTRATION,
                certificate_submitted_at: nowIso,
                certificate_rejection_reason: '',
                verification_audit_history: [auditEntry, ...(prevInfo.auditHistory || [])],
            });

            return res.status(200).json({
                success: true,
                message: nextStatus === VERIFICATION_STATUS.RESUBMITTED
                    ? 'Corrected DM&HO certificate resubmitted. Your clinic will remain hidden until Admin approves the new document.'
                    : 'DM&HO certificate uploaded successfully. Your clinic is pending Admin verification.',
                verification: updatedItem,
                clinic: updatedItem,
            });
        } catch (err) {
            console.error('Upload Clinic Certificate Error:', err.message);
            return res.status(500).json({ success: false, message: 'Failed to upload clinic DM&HO certificate.' });
        }
    }
];


registerLazyModule("controllers/verificationController", module.exports);
export default module.exports;
