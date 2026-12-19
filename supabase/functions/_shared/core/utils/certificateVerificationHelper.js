// Auto-ported from backend/src/utils/certificateVerificationHelper.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from 'node:path';
import __dep_1 from '../config/supabase.js';
import __dep_2 from '../services/supabaseStorageService.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "path": return __dep_0;
    case "../config/supabase": return __dep_1;
    case "../services/supabaseStorageService": return __dep_2;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/certificateVerificationHelper`);
  }
}

const path = require('path');
const { supabaseAdmin } = require('../config/supabase');
const supabaseStorageService = require('../services/supabaseStorageService');

const PRIVATE_CERT_BUCKET = 'verification-certificates';
const MAX_CERTIFICATE_BYTES = 10 * 1024 * 1024; // 10 MB

const VERIFICATION_STATUS = {
    PENDING: 'PENDING_VERIFICATION',
    APPROVED: 'APPROVED',
    REJECTED: 'REJECTED',
    RESUBMITTED: 'RESUBMITTED',
};

const CERTIFICATE_TYPES = {
    MEDICAL_COUNCIL: 'MEDICAL_COUNCIL_CERTIFICATE',
    DENTAL_COUNCIL: 'DENTAL_COUNCIL_CERTIFICATE',
    DMHO_REGISTRATION: 'DMHO_REGISTRATION_CERTIFICATE',
};

// Ephemeral in-memory fallback store used ONLY when Supabase storage is unconfigured / in automated tests
const _localPrivateCertStore = new Map();

function isAdminVerifier(req) {
    const role = String(req?.user?.role || '').trim().toLowerCase();
    return (
        role === 'admin' ||
        role === 'superadmin' ||
        role === 'super_admin' ||
        role === 'primaryadmin' ||
        role === 'primary_admin' ||
        role === 'sub-admin' ||
        role === 'subadmin' ||
        role === 'sub_admin' ||
        role === 'coordinator' ||
        role === 'district_coordinator'
    );
}

function getVerificationStatusLabel(rawStatus) {
    const norm = normalizeVerificationStatus(rawStatus);
    switch (norm) {
        case VERIFICATION_STATUS.APPROVED:
            return 'Approved';
        case VERIFICATION_STATUS.REJECTED:
            return 'Rejected';
        case VERIFICATION_STATUS.RESUBMITTED:
            return 'Resubmitted';
        case VERIFICATION_STATUS.PENDING:
        default:
            return 'Pending Verification';
    }
}

/**
 * Normalize raw verification status into one of:
 * PENDING_VERIFICATION | APPROVED | REJECTED | RESUBMITTED.
 * Legacy/unset records without explicit APPROVED status are NOT auto-approved.
 */
function normalizeVerificationStatus(rawStatus, record = null) {
    const meta = extractVerificationMetaFromRecord(record);
    const candidate = String(
        rawStatus ??
        record?.verification_status ??
        record?.verificationStatus ??
        meta.verificationStatus ??
        ''
    ).trim().toUpperCase();

    if (candidate === 'APPROVED') return VERIFICATION_STATUS.APPROVED;
    if (candidate === 'REJECTED') return VERIFICATION_STATUS.REJECTED;
    if (candidate === 'RESUBMITTED') return VERIFICATION_STATUS.RESUBMITTED;
    if (candidate === 'PENDING_VERIFICATION' || candidate === 'PENDING' || candidate === 'UNVERIFIED') {
        return VERIFICATION_STATUS.PENDING;
    }

    // Legacy 'VERIFIED' is only treated as APPROVED if it was explicitly reviewed by an Admin
    // (or in legacy clinic records where verified === true AND certificate_reviewed_by is set).
    if (candidate === 'VERIFIED') {
        const reviewedBy = record?.certificate_reviewed_by || record?.certificateReviewedBy || meta.reviewedBy || '';
        if (String(reviewedBy).trim().length > 0) {
            return VERIFICATION_STATUS.APPROVED;
        }
        return VERIFICATION_STATUS.PENDING;
    }

    return VERIFICATION_STATUS.PENDING;
}

function extractUserMetaObject(record) {
    if (!record || typeof record !== 'object') return {};
    const uObj = Array.isArray(record.users) ? (record.users[0] || {}) : (record.users || record.user || {});
    const rawToken = uObj?.device_token || record.device_token;
    if (typeof rawToken === 'string' && rawToken.trim().startsWith('{')) {
        try {
            return JSON.parse(rawToken);
        } catch (_) {
            return {};
        }
    }
    return {};
}

function extractVerificationMetaFromRecord(record, entityTypeHint = null) {
    if (!record || typeof record !== 'object') return {};
    const uMeta = extractUserMetaObject(record);
    const nestedKey = entityTypeHint === 'clinic'
        ? 'clinicCertificateVerification'
        : (entityTypeHint === 'doctor' ? 'doctorCertificateVerification' : null);

    let meta = {};
    if (nestedKey && uMeta[nestedKey] && typeof uMeta[nestedKey] === 'object') {
        meta = uMeta[nestedKey];
    } else if (uMeta.doctorCertificateVerification && (record.speciality !== undefined || record.specialty !== undefined || record.license_number !== undefined)) {
        meta = uMeta.doctorCertificateVerification;
    } else if (uMeta.clinicCertificateVerification && (record.clinic_name !== undefined || record.clinicName !== undefined)) {
        meta = uMeta.clinicCertificateVerification;
    } else if (uMeta.certificateVerification && typeof uMeta.certificateVerification === 'object') {
        meta = uMeta.certificateVerification;
    }
    return meta;
}

function resolveCertificateInfo(record, entityType = 'doctor') {
    const meta = extractVerificationMetaFromRecord(record, entityType);
    const storagePath = String(
        record?.certificate_storage_path ||
        record?.certificateStoragePath ||
        meta.storagePath ||
        ''
    ).trim();
    const storageBucket = String(
        record?.certificate_storage_bucket ||
        record?.certificateStorageBucket ||
        meta.storageBucket ||
        PRIVATE_CERT_BUCKET
    ).trim() || PRIVATE_CERT_BUCKET;
    const fileName = String(
        record?.certificate_file_name ||
        record?.certificateFileName ||
        meta.fileName ||
        ''
    ).trim();
    const mimeType = String(
        record?.certificate_mime_type ||
        record?.certificateMimeType ||
        meta.mimeType ||
        ''
    ).trim();
    const certificateType = String(
        record?.certificate_type ||
        record?.certificateType ||
        meta.certificateType ||
        (entityType === 'clinic' ? CERTIFICATE_TYPES.DMHO_REGISTRATION : CERTIFICATE_TYPES.MEDICAL_COUNCIL)
    ).trim();
    const submittedAt =
        record?.certificate_submitted_at ||
        record?.certificateSubmittedAt ||
        meta.submittedAt ||
        null;
    const reviewedAt =
        record?.certificate_reviewed_at ||
        record?.certificateReviewedAt ||
        meta.reviewedAt ||
        null;
    const reviewedBy =
        record?.certificate_reviewed_by ||
        record?.certificateReviewedBy ||
        meta.reviewedBy ||
        null;
    const rejectionReason = String(
        record?.certificate_rejection_reason ||
        record?.certificateRejectionReason ||
        meta.rejectionReason ||
        ''
    ).trim();
    const auditHistory = Array.isArray(record?.verification_audit_history)
        ? record.verification_audit_history
        : (Array.isArray(meta.auditHistory) ? meta.auditHistory : []);

    const status = normalizeVerificationStatus(
        record?.verification_status ?? record?.verificationStatus ?? meta.verificationStatus,
        record
    );
    const hasCertificate = Boolean(storagePath);
    const isApproved = status === VERIFICATION_STATUS.APPROVED;
    const isLegacyUnverified = !hasCertificate && !isApproved;

    return {
        verificationStatus: status,
        verification_status: status,
        statusLabel: getVerificationStatusLabel(status),
        isApproved,
        hasCertificate,
        needsCertificateReview: !isApproved,
        isLegacyUnverified,
        certificateType,
        certificateFileName: fileName,
        certificateMimeType: mimeType,
        certificateSubmittedAt: submittedAt,
        certificateReviewedAt: reviewedAt,
        certificateReviewedBy: reviewedBy,
        rejectionReason,
        storagePath,
        storageBucket,
        auditHistory,
    };
}

/**
 * Strict approval check for Doctor public visibility.
 * Pending, Rejected, Resubmitted, and unreviewed legacy accounts return false.
 */
function isDoctorPubliclyApproved(record) {
    if (!record || typeof record !== 'object') return false;
    const info = resolveCertificateInfo(record, 'doctor');
    return info.verificationStatus === VERIFICATION_STATUS.APPROVED;
}

/**
 * Strict approval check for Clinic public visibility.
 * Pending, Rejected, Resubmitted, verified===false, and unreviewed legacy accounts return false.
 */
function isClinicPubliclyApproved(record) {
    if (!record || typeof record !== 'object') return false;
    if (record.verified === false) return false;
    const info = resolveCertificateInfo(record, 'clinic');
    return info.verificationStatus === VERIFICATION_STATUS.APPROVED;
}

function resolveDoctorCertificateType(specialty = '') {
    const specLower = String(specialty || '').toLowerCase();
    const isDental =
        specLower.includes('dent') ||
        specLower.includes('orthodont') ||
        specLower.includes('endodont') ||
        specLower.includes('periodont') ||
        specLower.includes('prosthodont') ||
        specLower.includes('oral') ||
        specLower.includes('maxillofacial');
    return isDental ? CERTIFICATE_TYPES.DENTAL_COUNCIL : CERTIFICATE_TYPES.MEDICAL_COUNCIL;
}

/**
 * Inspect magic bytes to strictly allow ONLY PDF, JPG/JPEG, and PNG files.
 */
function detectCertificateFileType(buffer, originalName = '', declaredMime = '') {
    if (!Buffer.isBuffer(buffer) || buffer.length === 0) {
        return { valid: false, message: 'Uploaded certificate file is empty.' };
    }
    if (buffer.length > MAX_CERTIFICATE_BYTES) {
        return { valid: false, message: 'Certificate file exceeds the maximum allowed size of 10 MB.' };
    }

    // Magic bytes detection
    const isPdf = buffer.length >= 4 && buffer.slice(0, 4).toString('ascii') === '%PDF';
    const isPng = buffer.length >= 8 &&
        buffer[0] === 0x89 && buffer[1] === 0x50 && buffer[2] === 0x4E && buffer[3] === 0x47 &&
        buffer[4] === 0x0D && buffer[5] === 0x0A && buffer[6] === 0x1A && buffer[7] === 0x0A;
    const isJpeg = buffer.length >= 3 &&
        buffer[0] === 0xFF && buffer[1] === 0xD8 && buffer[2] === 0xFF;

    let detectedMime = '';
    let detectedExt = '';
    if (isPdf) {
        detectedMime = 'application/pdf';
        detectedExt = 'pdf';
    } else if (isPng) {
        detectedMime = 'image/png';
        detectedExt = 'png';
    } else if (isJpeg) {
        detectedMime = 'image/jpeg';
        detectedExt = 'jpg';
    } else {
        return {
            valid: false,
            message: 'Unsupported or corrupted certificate file. Allowed formats: PDF, JPG, JPEG, PNG.'
        };
    }

    const rawExt = path.extname(String(originalName || '')).replace(/^\./, '').toLowerCase();
    if (rawExt && !['pdf', 'jpg', 'jpeg', 'png'].includes(rawExt)) {
        return {
            valid: false,
            message: `Unsupported file extension .${rawExt}. Allowed formats: PDF, JPG, JPEG, PNG.`
        };
    }

    const cleanDeclaredMime = String(declaredMime || '').trim().toLowerCase();
    const allowedMimes = ['application/pdf', 'image/jpeg', 'image/jpg', 'image/png'];
    if (cleanDeclaredMime && !allowedMimes.includes(cleanDeclaredMime)) {
        return {
            valid: false,
            message: `Unsupported MIME type ${cleanDeclaredMime}. Allowed formats: PDF, JPG, JPEG, PNG.`
        };
    }

    return {
        valid: true,
        mimeType: detectedMime,
        extension: detectedExt,
        sizeBytes: buffer.length,
    };
}

/**
 * Parse certificate upload from either multipart req.file OR JSON base64 payload.
 */
function parseCertificateInput(req) {
    if (req.file && Buffer.isBuffer(req.file.buffer)) {
        return {
            present: true,
            buffer: req.file.buffer,
            fileName: String(req.file.originalname || req.body?.certificateFileName || 'certificate').trim(),
            mimeType: String(req.file.mimetype || req.body?.certificateMimeType || '').trim(),
            certificateType: String(req.body?.certificateType || req.body?.certificate_type || '').trim(),
        };
    }

    const body = req.body || {};
    const rawBase64 =
        body.certificateFileBase64 ||
        body.certificateBase64 ||
        body.certificateDataUri ||
        body.certificate_file_base64 ||
        body.dmhoCertificateBase64 ||
        body.councilCertificateBase64 ||
        '';

    if (!rawBase64 || typeof rawBase64 !== 'string' || !rawBase64.trim()) {
        return { present: false };
    }

    let trimmed = rawBase64.trim();
    let inferredMime = String(body.certificateMimeType || body.certificate_mime_type || '').trim();
    const dataUriMatch = trimmed.match(/^data:([^;]+);base64,(.+)$/i);
    if (dataUriMatch) {
        if (!inferredMime) inferredMime = dataUriMatch[1].trim();
        trimmed = dataUriMatch[2].trim();
    }

    try {
        const buffer = Buffer.from(trimmed, 'base64');
        const fileName = String(
            body.certificateFileName ||
            body.certificate_file_name ||
            body.dmhoCertificateFileName ||
            body.councilCertificateFileName ||
            'certificate'
        ).trim();
        return {
            present: true,
            buffer,
            fileName,
            mimeType: inferredMime,
            certificateType: String(body.certificateType || body.certificate_type || '').trim(),
        };
    } catch (_) {
        return {
            present: true,
            buffer: Buffer.alloc(0),
            fileName: 'invalid',
            mimeType: inferredMime,
            certificateType: '',
        };
    }
}

/**
 * Store certificate privately (NO public URL). Uses Supabase private storage with
 * test/offline fallback so verification works reliably across local/staging/CI.
 */
async function storePrivateCertificate({ entityType, entityId, buffer, fileName, mimeType, extension }) {
    const safeEntityType = entityType === 'clinic' ? 'clinics' : 'doctors';
    const safeId = String(entityId || 'unknown').replace(/[^a-zA-Z0-9_-]/g, '');
    const safeBaseName = path.basename(String(fileName || `certificate.${extension}`))
        .replace(/[^a-zA-Z0-9._-]/g, '_')
        .slice(0, 80);
    const finalFileName = safeBaseName.includes('.') ? safeBaseName : `${safeBaseName}.${extension}`;
    const storagePath = `${safeEntityType}/${safeId}/${Date.now()}_${finalFileName}`;

    // In unit tests or when Supabase storage credentials are placeholders, store securely in private memory map
    const hasSupabaseCreds =
        process.env.NODE_ENV !== 'test' &&
        process.env.SUPABASE_URL &&
        !process.env.SUPABASE_URL.includes('placeholder') &&
        process.env.SUPABASE_SERVICE_ROLE_KEY &&
        !process.env.SUPABASE_SERVICE_ROLE_KEY.includes('placeholder');

    if (hasSupabaseCreds) {
        try {
            const uploaded = await supabaseStorageService.uploadPrivateFile(
                buffer,
                storagePath,
                mimeType,
                PRIVATE_CERT_BUCKET
            );
            return {
                storagePath: uploaded.path || storagePath,
                storageBucket: uploaded.bucket || PRIVATE_CERT_BUCKET,
                fileName: finalFileName,
                mimeType,
            };
        } catch (err) {
            console.warn('⚠️ Private cloud upload failed, falling back to local private certificate store:', err.message);
        }
    }

    _localPrivateCertStore.set(storagePath, {
        buffer: Buffer.from(buffer),
        mimeType,
        fileName: finalFileName,
        bucket: 'local-private-certificates',
    });

    return {
        storagePath,
        storageBucket: 'local-private-certificates',
        fileName: finalFileName,
        mimeType,
    };
}

/**
 * Retrieve private certificate binary buffer (Admin-only caller enforcement happens in controller).
 */
async function fetchPrivateCertificateBuffer({ storagePath, storageBucket }) {
    if (!storagePath) return null;

    if (_localPrivateCertStore.has(storagePath)) {
        const entry = _localPrivateCertStore.get(storagePath);
        return {
            buffer: entry.buffer,
            mimeType: entry.mimeType,
            fileName: entry.fileName,
        };
    }

    if (storageBucket && storageBucket !== 'local-private-certificates') {
        const buf = await supabaseStorageService.downloadPrivateFile(storagePath, storageBucket);
        return {
            buffer: buf,
            mimeType: null,
            fileName: path.basename(storagePath),
        };
    }

    return null;
}

/**
 * Persist verification state & audit entry to both dedicated columns (if migrated)
 * and user device_token metadata fallback (so it works before SQL migration runs).
 */
async function persistVerificationState({
    entityType,
    entityId,
    userId,
    status,
    storagePath,
    storageBucket,
    fileName,
    mimeType,
    certificateType,
    submittedAt,
    reviewedAt,
    reviewedBy,
    reviewerName,
    rejectionReason,
    auditAction,
    previousStatus,
}) {
    const nowIso = new Date().toISOString();
    const auditEntry = {
        id: `va-${Date.now()}-${Math.floor(1000 + Math.random() * 9000)}`,
        entityType,
        entityId: String(entityId),
        action: auditAction || status,
        previousStatus: previousStatus || null,
        newStatus: status,
        reviewerId: reviewedBy || null,
        reviewerName: reviewerName || (reviewedBy ? 'Admin' : 'System'),
        rejectionReason: rejectionReason || '',
        certificateStoragePath: storagePath || '',
        certificateFileName: fileName || '',
        createdAt: nowIso,
    };

    // 1. Update dedicated table columns if present (gracefully falls back to legacy columns if unmigrated).
    // IMPORTANT: @supabase/postgrest-js PostgrestFilterBuilder is a PromiseLike (.then) without .catch(),
    // so NEVER chain .catch() onto supabaseAdmin.from(...).update(...).eq(...). Always await inside try/catch
    // and verify the returned { error } explicitly so failed DB writes never return fake 200 OK responses.
    const tableName = entityType === 'clinic' ? 'clinics' : 'dentists';
    const fullUpdate = {
        verification_status: status,
        ...(entityType === 'clinic' ? { verified: status === VERIFICATION_STATUS.APPROVED } : {}),
        ...(storagePath !== undefined ? { certificate_storage_path: storagePath } : {}),
        ...(storageBucket !== undefined ? { certificate_storage_bucket: storageBucket } : {}),
        ...(fileName !== undefined ? { certificate_file_name: fileName } : {}),
        ...(mimeType !== undefined ? { certificate_mime_type: mimeType } : {}),
        ...(certificateType !== undefined ? { certificate_type: certificateType } : {}),
        ...(submittedAt !== undefined ? { certificate_submitted_at: submittedAt } : {}),
        ...(reviewedAt !== undefined ? { certificate_reviewed_at: reviewedAt } : {}),
        ...(reviewedBy !== undefined ? { certificate_reviewed_by: reviewedBy } : {}),
        ...(rejectionReason !== undefined ? { certificate_rejection_reason: rejectionReason } : {}),
        updated_at: nowIso,
    };

    let primaryPersistError = null;
    try {
        const res = await supabaseAdmin.from(tableName).update(fullUpdate).eq('id', entityId);
        if (res?.error) {
            // Retry with canonical base columns guaranteed to exist on pre-migration tables
            const minimalUpdate = {
                verification_status: status,
                ...(entityType === 'clinic' ? { verified: status === VERIFICATION_STATUS.APPROVED } : {}),
                updated_at: nowIso,
            };
            const fallbackRes = await supabaseAdmin
                .from(tableName)
                .update(minimalUpdate)
                .eq('id', entityId);
            if (fallbackRes?.error) {
                primaryPersistError = fallbackRes.error;
            }
        }
    } catch (err) {
        primaryPersistError = err;
    }

    if (primaryPersistError) {
        const errMsg = primaryPersistError?.message || String(primaryPersistError);
        console.error(`[Verification] Failed to update ${tableName}.verification_status for ${entityId}:`, errMsg);
        throw new Error(`Failed to persist ${entityType} verification status to database: ${errMsg}`);
    }

    // 2. Append to verification_audit_logs table if migrated (best-effort; primary audit trail also stored in user metadata)
    try {
        await supabaseAdmin.from('verification_audit_logs').insert([{
            entity_type: entityType,
            entity_id: entityId,
            action: auditEntry.action,
            previous_status: auditEntry.previousStatus,
            new_status: auditEntry.newStatus,
            reviewer_id: auditEntry.reviewerId,
            reviewer_name: auditEntry.reviewerName,
            rejection_reason: auditEntry.rejectionReason || null,
            certificate_storage_path: auditEntry.certificateStoragePath || null,
            certificate_file_name: auditEntry.certificateFileName || null,
            created_at: nowIso,
        }]);
    } catch (_) { }

    // 3. Mirror verification state + review metadata + audit trail into users.device_token
    if (userId) {
        try {
            const { data: userRow } = await supabaseAdmin
                .from('users')
                .select('id, device_token')
                .eq('id', userId)
                .maybeSingle();

            let meta = {};
            if (userRow?.device_token && typeof userRow.device_token === 'string' && userRow.device_token.trim().startsWith('{')) {
                try { meta = JSON.parse(userRow.device_token); } catch (_) { meta = {}; }
            }
            const metaKey = entityType === 'clinic' ? 'clinicCertificateVerification' : 'doctorCertificateVerification';
            const existing = (meta[metaKey] && typeof meta[metaKey] === 'object') ? meta[metaKey] : {};
            const existingHistory = Array.isArray(existing.auditHistory) ? existing.auditHistory : [];

            meta[metaKey] = {
                ...existing,
                entityId: String(entityId),
                verificationStatus: status,
                ...(storagePath !== undefined ? { storagePath } : {}),
                ...(storageBucket !== undefined ? { storageBucket } : {}),
                ...(fileName !== undefined ? { fileName } : {}),
                ...(mimeType !== undefined ? { mimeType } : {}),
                ...(certificateType !== undefined ? { certificateType } : {}),
                ...(submittedAt !== undefined ? { submittedAt } : {}),
                ...(reviewedAt !== undefined ? { reviewedAt } : {}),
                ...(reviewedBy !== undefined ? { reviewedBy } : {}),
                ...(rejectionReason !== undefined ? { rejectionReason } : {}),
                auditHistory: [auditEntry, ...existingHistory].slice(0, 50),
                updatedAt: nowIso,
            };

            const metaRes = await supabaseAdmin
                .from('users')
                .update({ device_token: JSON.stringify(meta) })
                .eq('id', userId);
            if (metaRes?.error) {
                console.warn(`[Verification] Warning updating users.device_token metadata for ${userId}:`, metaRes.error.message);
            }
        } catch (metaErr) {
            console.warn(`[Verification] Warning mirroring metadata for ${userId}:`, metaErr?.message || metaErr);
        }
    }

    return auditEntry;
}

/**
 * Check if a non-admin request body attempts to tamper with verification status fields.
 */
function hasVerificationStatusTamperingAttempt(body = {}) {
    if (!body || typeof body !== 'object') return false;
    const forbiddenKeys = [
        'verification_status',
        'verificationStatus',
        'verified',
        'isApproved',
        'is_approved',
        'certificate_reviewed_by',
        'certificateReviewedBy',
        'certificate_reviewed_at',
        'certificateReviewedAt',
    ];
    return forbiddenKeys.some((k) => body[k] !== undefined);
}

module.exports = {
    PRIVATE_CERT_BUCKET,
    MAX_CERTIFICATE_BYTES,
    VERIFICATION_STATUS,
    CERTIFICATE_TYPES,
    isAdminVerifier,
    getVerificationStatusLabel,
    normalizeVerificationStatus,
    resolveCertificateInfo,
    isDoctorPubliclyApproved,
    isClinicPubliclyApproved,
    resolveDoctorCertificateType,
    detectCertificateFileType,
    parseCertificateInput,
    storePrivateCertificate,
    fetchPrivateCertificateBuffer,
    persistVerificationState,
    hasVerificationStatusTamperingAttempt,
    _localPrivateCertStore,
};


registerLazyModule("utils/certificateVerificationHelper", module.exports);
export default module.exports;
