// Auto-ported from backend/src/controllers/uploadController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from 'node:crypto';
import __dep_1 from '../../multerCompat.js';
import __dep_2 from '../services/storageService.js';
import __dep_3 from '../services/supabaseStorageService.js';
import __dep_4 from '../config/supabase.js';
import __dep_5 from '../models/Schemas.js';
import __dep_6 from '../middleware/auth.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "crypto": return __dep_0;
    case "multer": return __dep_1;
    case "../services/storageService": return __dep_2;
    case "../services/supabaseStorageService": return __dep_3;
    case "../config/supabase": return __dep_4;
    case "../models/Schemas": return __dep_5;
    case "../middleware/auth": return __dep_6;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/uploadController`);
  }
}

const crypto = require('crypto');
const multer = require('multer');
const { uploadToS3, getSignedUrl } = require('../services/storageService');
const supabaseStorageService = require('../services/supabaseStorageService');
const { supabaseAdmin } = require('../config/supabase');
const { MedicalRecord, User, Dentist, Clinic, SubAdminDistrict, resolveUserUuid, resolveDentistIds } = require('../models/Schemas');
const { resolveCallerAccessContext } = require('../middleware/auth');

const ALLOWED_FOLDERS = ['xrays', 'documents', 'avatars', 'uploads', 'ads'];
const PRIVATE_PHI_FOLDERS = new Set(['xrays', 'documents']);

function detectMagicFileType(buffer) {
    if (!Buffer.isBuffer(buffer) || buffer.length < 4) return null;
    // JPEG: FF D8 FF
    if (buffer[0] === 0xFF && buffer[1] === 0xD8 && buffer[2] === 0xFF) {
        return { ext: 'jpg', mime: 'image/jpeg' };
    }
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (buffer.length >= 8 && buffer[0] === 0x89 && buffer[1] === 0x50 && buffer[2] === 0x4E && buffer[3] === 0x47) {
        return { ext: 'png', mime: 'image/png' };
    }
    // PDF: %PDF-
    if (buffer[0] === 0x25 && buffer[1] === 0x50 && buffer[2] === 0x44 && buffer[3] === 0x46) {
        return { ext: 'pdf', mime: 'application/pdf' };
    }
    // WebP: RIFF....WEBP
    if (buffer.length >= 12 &&
        buffer[0] === 0x52 && buffer[1] === 0x49 && buffer[2] === 0x46 && buffer[3] === 0x46 &&
        buffer[8] === 0x57 && buffer[9] === 0x45 && buffer[10] === 0x42 && buffer[11] === 0x50) {
        return { ext: 'webp', mime: 'image/webp' };
    }
    // DICOM: 'DICM' at byte offset 128
    if (buffer.length >= 132 &&
        buffer[128] === 0x44 && buffer[129] === 0x49 && buffer[130] === 0x43 && buffer[131] === 0x4D) {
        return { ext: 'dcm', mime: 'application/dicom' };
    }
    return null;
}

function isSafeStorageKey(rawKey) {
    const clean = String(rawKey || '').trim();
    if (!clean || clean.length > 512) return false;
    if (clean.startsWith('/') || clean.startsWith('\\') || clean.includes('..') || clean.includes('\\') || clean.includes('\0')) {
        return false;
    }
    // Private verification certificates MUST ONLY be served via verificationController RBAC endpoint
    if (clean.toLowerCase().startsWith('private-verification/')) {
        return false;
    }
    return true;
}

function parseNotesSafe(notes) {
    if (!notes) return {};
    if (typeof notes === 'object') return notes;
    try { return JSON.parse(notes); } catch (_) { return {}; }
}

async function isCallerAuthorizedForStorageKey(req, cleanKey) {
    if (!req.user || !req.user.id) return false;
    const roleLower = String(req.user.role || '').trim().toLowerCase();
    const callerId = String(req.user.id).trim();

    // 1. Main Admin has full oversight
    if (['admin', 'primaryadmin', 'primary_admin', 'superadmin', 'super_admin'].includes(roleLower)) {
        return true;
    }

    // 2. User-scoped prefix: `<folder>/<callerId>/...`
    const segments = cleanKey.split('/');
    if (segments.length >= 3 && ALLOWED_FOLDERS.includes(segments[0]) && segments[1] === callerId) {
        return true;
    }

    // 3. Public non-PHI avatar folder
    if (segments[0] === 'avatars') {
        return true;
    }

    // 4. Verify authorization against MedicalRecord owning this storageKey (targeted SQL lookup — avoids 1,000-row scan)
    let matchingRec = null;
    try {
        if (supabaseAdmin && typeof supabaseAdmin.from === 'function') {
            const escapedLike = cleanKey.replace(/[%_\\]/g, '\\$&');
            const [xrayHit, labHit, notesHit] = await Promise.all([
                supabaseAdmin.from('medical_records').select('*').contains('xray_urls', [cleanKey]).limit(1).then(r => r?.data?.[0] || null, () => null),
                supabaseAdmin.from('medical_records').select('*').contains('lab_report_urls', [cleanKey]).limit(1).then(r => r?.data?.[0] || null, () => null),
                supabaseAdmin.from('medical_records').select('*').ilike('notes', `%${escapedLike}%`).limit(5).then(r => Array.isArray(r?.data) ? r.data : [], () => []),
            ]);
            matchingRec = xrayHit || labHit || notesHit.find((r) => String(parseNotesSafe(r.notes).storageKey || '').trim() === cleanKey) || null;
        }
    } catch (_) { }
    if (!matchingRec) {
        const allRecords = await MedicalRecord.find({}).catch(() => []);
        matchingRec = allRecords.find((r) => {
            const meta = parseNotesSafe(r.notes);
            if (String(meta.storageKey || '').trim() === cleanKey) return true;
            if (Array.isArray(r.xray_urls) && r.xray_urls.includes(cleanKey)) return true;
            if (Array.isArray(r.lab_report_urls) && r.lab_report_urls.includes(cleanKey)) return true;
            return false;
        }) || null;
    }
    if (!matchingRec) return false;

    const meta = parseNotesSafe(matchingRec.notes);

    if (roleLower === 'patient') {
        const resolvedUuid = await resolveUserUuid(callerId).catch(() => callerId);
        return String(matchingRec.patient_id) === String(resolvedUuid || callerId);
    }

    if (roleLower === 'dentist' || roleLower === 'doctor') {
        const ids = new Set([callerId.toLowerCase(), String(req.user.email || '').trim().toLowerCase()].filter(Boolean));
        const resolved = await resolveDentistIds(callerId).catch(() => ({}));
        if (resolved.dentistTableId) ids.add(String(resolved.dentistTableId).toLowerCase());
        if (resolved.userTableId) ids.add(String(resolved.userTableId).toLowerCase());
        const dRow = await Dentist.findById(callerId).catch(() => null);
        if (dRow?.id) ids.add(String(dRow.id).toLowerCase());
        if (dRow?.user_id) ids.add(String(dRow.user_id).toLowerCase());
        if (matchingRec.dentist_id && ids.has(String(matchingRec.dentist_id).toLowerCase())) return true;
        const sharedWith = Array.isArray(meta.sharedWith) ? meta.sharedWith : [];
        return sharedWith.some((s) =>
            ids.has(String(s?.doctorId || '').trim().toLowerCase()) ||
            ids.has(String(s?.doctorUserId || '').trim().toLowerCase()) ||
            ids.has(String(s?.doctorEmail || '').trim().toLowerCase())
        );
    }

    if (roleLower === 'clinic' || roleLower === 'clinic_admin' || roleLower === 'clinic_manager') {
        const ids = new Set([callerId.toLowerCase(), String(req.user.email || '').trim().toLowerCase()].filter(Boolean));
        const cRow = await Clinic.findOne({ user_id: callerId }).catch(() => null)
            || await Clinic.findById(callerId).catch(() => null);
        if (cRow?.id) ids.add(String(cRow.id).toLowerCase());
        if (cRow?.user_id) ids.add(String(cRow.user_id).toLowerCase());
        const sharedClinics = Array.isArray(meta.sharedWithClinics) ? meta.sharedWithClinics : [];
        return sharedClinics.some((s) =>
            ids.has(String(s?.clinicId || '').trim().toLowerCase()) ||
            ids.has(String(s?.clinicUserId || '').trim().toLowerCase()) ||
            ids.has(String(s?.clinicEmail || '').trim().toLowerCase())
        );
    }

    if (['sub-admin', 'subadmin', 'sub_admin', 'coordinator'].includes(roleLower)) {
        const callerCtx = await resolveCallerAccessContext(req);
        const targetPatient = await User.findById(matchingRec.patient_id).catch(() => null);
        if (targetPatient) {
            const check = SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, targetPatient);
            return Boolean(check.allowed);
        }
    }

    return false;
}

// Use memory storage — we stream the buffer directly to cloud storage
const upload = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: 20 * 1024 * 1024 }, // 20 MB max per file
    fileFilter: (req, file, cb) => {
        const allowed = [
            'image/jpeg', 'image/jpg', 'image/png', 'image/webp',
            'application/pdf',
            'application/dicom', 'image/dicom' // DICOM X-ray support
        ];
        if (allowed.includes((file.mimetype || '').toLowerCase())) {
            cb(null, true);
        } else {
            const err = new Error(`Unsupported file type: ${file.mimetype}. Allowed: JPG, JPEG, PNG, WEBP, PDF, DICOM.`);
            err.statusCode = 400;
            cb(err, false);
        }
    },
});

/**
 * POST /api/v1/upload
 * Upload a single file (X-ray, document, avatar) to Supabase Storage / S3.
 * Auth: JWT required
 */
exports.uploadFile = [
    upload.single('file'),
    async (req, res) => {
        try {
            if (!req.user || !req.user.id) {
                return res.status(401).json({ success: false, message: 'Authentication required to upload files.' });
            }
            if (!req.file || !Buffer.isBuffer(req.file.buffer) || req.file.buffer.length === 0) {
                return res.status(400).json({ success: false, message: 'No valid file provided.' });
            }

            const folder = String(req.body.folder || 'uploads').trim().toLowerCase();
            const provider = req.body.storageProvider || (process.env.SUPABASE_URL && !process.env.SUPABASE_URL.includes('placeholder') ? 'supabase' : 's3');
            if (!ALLOWED_FOLDERS.includes(folder)) {
                return res.status(400).json({ success: false, message: `Invalid folder. Allowed: ${ALLOWED_FOLDERS.join(', ')}` });
            }

            // Magic-byte verification prevents MIME spoofing (e.g., HTML/JS uploaded as image/png)
            const detected = detectMagicFileType(req.file.buffer);
            if (!detected) {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_FILE_SIGNATURE',
                    message: 'Uploaded file content does not match an allowed format (JPG, PNG, WEBP, PDF, or DICOM).'
                });
            }

            const ownerSegment = String(req.user.id).replace(/[^a-zA-Z0-9_-]/g, '');
            const safeBase = String(req.file.originalname || 'file')
                .replace(/\.[^.]+$/, '')
                .replace(/\.\./g, '')
                .replace(/[^a-zA-Z0-9_-]/g, '_')
                .slice(0, 60) || 'file';
            const filename = `${folder}/${ownerSegment}/${Date.now()}_${crypto.randomBytes(6).toString('hex')}_${safeBase}.${detected.ext}`;

            if (provider === 'supabase' && process.env.SUPABASE_URL && !process.env.SUPABASE_URL.includes('placeholder')) {
                const isPrivatePhi = PRIVATE_PHI_FOLDERS.has(folder);
                if (isPrivatePhi) {
                    const phiBucket = supabaseStorageService.phiBucket || 'medical-records-phi';
                    const result = await supabaseStorageService.uploadPrivateFile(
                        req.file.buffer,
                        filename,
                        detected.mime,
                        phiBucket
                    );
                    const signedRes = await supabaseStorageService.getSignedUrl(result.path, 900, result.bucket || phiBucket).catch(() => null);
                    return res.status(201).json({
                        success: true,
                        provider: 'supabase',
                        storageBucket: result.bucket || phiBucket,
                        message: 'File uploaded securely to private PHI storage.',
                        key: result.path,
                        signedUrl: signedRes?.signedUrl || null,
                        expiresIn: 900
                    });
                }
                const result = await supabaseStorageService.uploadFile(
                    req.file.buffer,
                    filename,
                    detected.mime,
                    supabaseStorageService.defaultBucket
                );
                return res.status(201).json({
                    success: true,
                    provider: 'supabase',
                    storageBucket: result.bucket || supabaseStorageService.defaultBucket,
                    message: 'File uploaded securely to Supabase Storage.',
                    key: result.path,
                    url: result.publicUrl
                });
            }

            // Fallback to S3 / Edge storage override
            try {
                const { key, url, bucket } = await uploadToS3(
                    req.file.buffer,
                    `${safeBase}.${detected.ext}`,
                    detected.mime,
                    `${folder}/${ownerSegment}`
                );
                const isPrivatePhi = PRIVATE_PHI_FOLDERS.has(folder);
                return res.status(201).json({
                    success: true,
                    provider: 's3',
                    ...(bucket ? { storageBucket: bucket } : {}),
                    message: 'File uploaded securely to cloud storage.',
                    key,
                    ...(isPrivatePhi ? {} : { url })
                });
            } catch (s3Err) {
                return res.status(503).json({
                    success: false,
                    message: 'Cloud storage service is currently unavailable. Configure Supabase Storage or AWS S3.'
                });
            }
        } catch (err) {
            console.error('Upload Error:', err.message);
            res.status(500).json({ success: false, message: 'Failed to upload file.' });
        }
    },
];

/**
 * GET /api/v1/upload/signed-url?key=<file-key>&provider=<supabase|s3>
 * Generate a 15-minute pre-signed URL for secure private file access.
 * Auth: JWT required + strict ownership/RBAC verification.
 */
exports.getSignedFileUrl = async (req, res) => {
    const rawKey = String(req.query.key || '').trim();
    const provider = req.query.provider;

    if (!req.user || !req.user.id) {
        return res.status(401).json({ success: false, message: 'Authentication required.' });
    }
    if (!rawKey) {
        return res.status(400).json({ success: false, message: 'File key is required.' });
    }
    if (!isSafeStorageKey(rawKey)) {
        return res.status(403).json({
            success: false,
            code: 'INVALID_OR_FORBIDDEN_STORAGE_KEY',
            message: 'Access Denied: Requested file key is invalid or restricted.'
        });
    }

    try {
        const authorized = await isCallerAuthorizedForStorageKey(req, rawKey);
        if (!authorized) {
            return res.status(403).json({
                success: false,
                code: 'STORAGE_ACCESS_DENIED',
                message: 'Access Denied: You do not have permission to access this file.'
            });
        }

        if (provider === 'supabase' || (process.env.SUPABASE_URL && !process.env.SUPABASE_URL.includes('placeholder'))) {
            const firstSeg = rawKey.split('/')[0]?.toLowerCase() || '';
            const isPhiKey = PRIVATE_PHI_FOLDERS.has(firstSeg);
            const primaryBucket = isPhiKey
                ? (supabaseStorageService.phiBucket || 'medical-records-phi')
                : supabaseStorageService.defaultBucket;
            const supabaseResult = typeof supabaseStorageService.getSignedUrlWithFallback === 'function'
                ? await supabaseStorageService.getSignedUrlWithFallback(rawKey, 900, primaryBucket, supabaseStorageService.defaultBucket)
                : await supabaseStorageService.getSignedUrl(rawKey, 900, primaryBucket);
            return res.json({
                success: true,
                provider: 'supabase',
                signedUrl: supabaseResult.signedUrl,
                expiresIn: '15 minutes',
            });
        }

        const signedUrlRes = await getSignedUrl(rawKey, 900); // 15 minutes
        const signedUrl = typeof signedUrlRes === 'string' ? signedUrlRes : (signedUrlRes?.signedUrl || null);
        res.json({
            success: true,
            provider: 's3',
            signedUrl,
            expiresIn: '15 minutes',
        });
    } catch (err) {
        console.error('Signed URL Error:', err.message);
        res.status(503).json({
            success: false,
            message: 'Unable to generate signed cloud storage URL at this time.'
        });
    }
};

exports._detectMagicFileType = detectMagicFileType;
exports._isSafeStorageKey = isSafeStorageKey;


registerLazyModule("controllers/uploadController", module.exports);
export default module.exports;
