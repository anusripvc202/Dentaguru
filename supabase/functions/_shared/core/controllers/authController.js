// Auto-ported from backend/src/controllers/authController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from 'node:crypto';
import __dep_1 from '../../jwtCompat.js';
import __dep_2 from '../config/supabase.js';
import __dep_3 from '../models/Schemas.js';
import __dep_4 from '../middleware/auth.js';
import __dep_5 from 'node:https';
import __dep_6 from '../services/emailService.js';
import __dep_7 from '../services/smsService.js';
import __dep_8 from '../config/secrets.js';
import __dep_9 from '../services/deviceSessionService.js';
import __dep_10 from '../services/realtimeTokenService.js';
import __dep_11 from '../services/supabaseStorageService.js';
import __dep_12 from '../utils/certificateVerificationHelper.js';
import __dep_13 from '../utils/clinicLoginLookupHelper.js';
import __dep_14 from '../utils/doctorContactPrivacyHelper.js';
import __dep_15 from '../utils/patientLanguageHelper.js';
import __dep_16 from '../utils/paginationHelper.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "crypto": return __dep_0;
    case "jsonwebtoken": return __dep_1;
    case "../config/supabase": return __dep_2;
    case "../models/Schemas": return __dep_3;
    case "../middleware/auth": return __dep_4;
    case "firebase-admin": return null;
    case "https": return __dep_5;
    case "../services/emailService": return __dep_6;
    case "../services/smsService": return __dep_7;
    case "../config/secrets": return __dep_8;
    case "../services/deviceSessionService": return __dep_9;
    case "../services/realtimeTokenService": return __dep_10;
    case "../services/supabaseStorageService": return __dep_11;
    case "../utils/certificateVerificationHelper": return __dep_12;
    case "../utils/clinicLoginLookupHelper": return __dep_13;
    case "../utils/doctorContactPrivacyHelper": return __dep_14;
    case "../utils/patientLanguageHelper": return __dep_15;
    case "../utils/paginationHelper": return __dep_16;
    case "../utils/doctorClinicLocationHelper": return getLazyModule("utils/doctorClinicLocationHelper");
    case "../utils/accountStatusHelper": return getLazyModule("utils/accountStatusHelper");
    case "../utils/doctorPatientAccessHelper": return getLazyModule("utils/doctorPatientAccessHelper");
    case "./appointmentController": return getLazyModule("controllers/appointmentController");
    case "./recordController": return getLazyModule("controllers/recordController");
    case "../utils/accountPurgeHelper": return getLazyModule("utils/accountPurgeHelper");
    case "../services/otpStoreService": return getLazyModule("services/otpStoreService");
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/authController`);
  }
}

const crypto = require('crypto');
const jwt = require('jsonwebtoken');
const { supabase, supabaseAdmin } = require('../config/supabase');
const { User, Dentist, Clinic, ClinicDoctor, Referral, Notification, PatientProblemRequest, Appointment, MedicalRecord, PatientAssignmentHistory, AppointmentStatusHistory, DentistSuggestion, District, SubAdminDistrict, comparePassword, getDefaultQualificationForSpecialty, resolveMedicalSpecialtyRecord, resolveClinicDepartmentsSelection, isDoctorRecordAvailable, extractDoctorLanguages, canonicalPhone10 } = require('../models/Schemas');
const { resolveCallerAccessContext } = require('../middleware/auth');
const admin = require('firebase-admin');
const https = require('https');
const { sendOtpEmail } = require('../services/emailService');
const { sendRealSmsOtp, normalizePhoneNumber } = require('../services/smsService');
const { isCloudEnv, getJwtSecret, getRefreshSecret, isAuthorizedStagingOtpRequest, isAuthorizedStagingAdminWebOrigin } = require('../config/secrets');
const deviceSessionService = require('../services/deviceSessionService');
const { normalizeRealtimeAppRole, mintSupabaseRealtimeTokenForUser, tryMintSupabaseRealtimeTokenForUser } = require('../services/realtimeTokenService');
const supabaseStorageService = require('../services/supabaseStorageService');
const {
    VERIFICATION_STATUS,
    CERTIFICATE_TYPES,
    resolveDoctorCertificateType,
    detectCertificateFileType,
    parseCertificateInput,
    storePrivateCertificate,
    persistVerificationState,
} = require('../utils/certificateVerificationHelper');
const {
    resolveAuthenticatedAccountByPhone,
    evaluateClinicProfileCompleteness,
} = require('../utils/clinicLoginLookupHelper');
const {
    sanitizeDisplayEmail,
    buildContactFieldsForViewer,
} = require('../utils/doctorContactPrivacyHelper');
const {
    extractPatientLanguageInfo,
    parseLanguageList,
} = require('../utils/patientLanguageHelper');
const {
    parsePaginationParams,
    paginateArray,
    stripSensitiveDirectoryFields,
} = require('../utils/paginationHelper');

// Helper: detect an uncompleted auto-created OTP Patient stub (`name: 'Patient'`, internal email, profileCompleted: false)
// so a user who accidentally tapped OTP on the default Patient tab can still complete Clinic/Doctor registration cleanly
// without creating duplicate rows or displaying "Patient" on the Clinic Dashboard.
function isAutoCreatedEmptyPatientStub(userRecord) {
    if (!userRecord || typeof userRecord !== 'object') return false;
    const roleLower = String(userRecord.role || '').trim().toLowerCase();
    if (roleLower !== 'patient') return false;
    const nameLower = String(userRecord.name || '').trim().toLowerCase();
    if (nameLower !== 'patient' && nameLower !== '') return false;
    const emailLower = String(userRecord.email || '').trim().toLowerCase();
    if (!emailLower.endsWith('@dentaguru.internal')) return false;
    const meta = parseUserTokenMeta(userRecord);
    if (meta.profileCompleted === true) return false;
    const hasPersonalDetails = Boolean(
        String(userRecord.age || meta.age || '').trim() ||
        String(userRecord.gender || meta.gender || '').trim() ||
        String(userRecord.city || meta.city || '').trim() ||
        String(userRecord.pincode || meta.pincode || '').trim()
    );
    return !hasPersonalDetails;
}

// Helper: Check whether a candidate user already owns operational/historical records so an existing
// patient account (e.g. migrated history with default stub metadata) is NEVER treated as an empty new stub.
async function hasExistingPatientHistory(userId) {
    const cleanId = String(userId || '').trim();
    if (!cleanId || !supabaseAdmin || typeof supabaseAdmin.from !== 'function') return false;
    const checks = [
        ['appointments', 'patient_id'],
        ['medical_records', 'patient_id'],
        ['patient_problem_requests', 'patient_id'],
        ['referrals', 'referred_patient_id'],
        ['referrals', 'referrer_patient_id'],
        ['referrals', 'referrer_id'],
        ['patient_doctors', 'patient_id'],
        ['patient_clinics', 'patient_id'],
        ['chat_participants', 'user_id'],
    ];
    try {
        const results = await Promise.all(
            checks.map(([table, col]) => {
                try {
                    const query = supabaseAdmin.from(table).select('id', { count: 'exact', head: true }).eq(col, cleanId);
                    return Promise.resolve(query).then(
                        (res) => Boolean(res && !res.error && Number(res.count || 0) > 0),
                        () => false
                    );
                } catch (_) {
                    return Promise.resolve(false);
                }
            })
        );
        return results.some(Boolean);
    } catch (_) {
        return false;
    }
}

async function isUpgradableEmptyPatientStub(userRecord) {
    if (!isAutoCreatedEmptyPatientStub(userRecord)) return false;
    const hasHistory = await hasExistingPatientHistory(userRecord.id);
    return !hasHistory;
}

// Helper: Generate JWT tokens (embeds unique `jti` on every token + optional `sid` for multi-device sessions)
const generateTokens = (user, { sessionId = null } = {}) => {
    const accessPayload = {
        id: user.id,
        role: user.role,
        jti: crypto.randomBytes(16).toString('hex'),
    };
    const refreshPayload = {
        id: user.id,
        jti: crypto.randomBytes(16).toString('hex'),
    };
    if (sessionId && String(sessionId).trim()) {
        const cleanSid = String(sessionId).trim();
        accessPayload.sid = cleanSid;
        refreshPayload.sid = cleanSid;
    }
    const accessToken = jwt.sign(
        accessPayload,
        getJwtSecret(),
        { expiresIn: '7d' }
    );
    const refreshToken = jwt.sign(
        refreshPayload,
        getRefreshSecret(),
        { expiresIn: '30d' }
    );
    return { accessToken, refreshToken };
};

const isDoctorMultiDeviceRole = (role) => {
    const r = String(role || '').trim().toLowerCase();
    return r.includes('doctor') || r.includes('dentist');
};

/**
 * Issues JWT access & refresh tokens for an authenticated user.
 * For Doctor accounts: creates an independent row in `public.user_device_sessions`
 * (NEVER invalidating existing sessions on other devices) and embeds `sid` in both tokens.
 *
 * Pre-Migration-10 compatibility:
 * - If `public.user_device_sessions` does not exist yet (`tableMissing: true`), issues legacy
 *   stateless tokens WITHOUT a `sid` claim and marks `multiDeviceSessionActive: false` so doctors
 *   are not locked out prior to running Migration 10.
 * - If the table exists but a DB error occurs, fails closed (returns `{ ok: false }`).
 * - Patient, Clinic, Main Admin, and Sub-Admin roles keep existing token issuance unchanged.
 */
async function issueTokensWithOptionalDeviceSession({ user, req, fcmToken = null }) {
    if (!isDoctorMultiDeviceRole(user?.role)) {
        const { accessToken, refreshToken } = generateTokens(user);
        return {
            ok: true,
            accessToken,
            refreshToken,
            sessionId: null,
            deviceSession: null,
            multiDeviceSessionActive: false,
        };
    }

    const sessionId = deviceSessionService.generateSessionId();
    const { accessToken, refreshToken } = generateTokens(user, { sessionId });
    const deviceContext = deviceSessionService.extractDeviceContext(req);
    const createRes = await deviceSessionService.createSession({
        sessionId,
        userId: user.id,
        userRole: user.role,
        refreshToken,
        deviceContext,
        fcmToken,
    });

    if (createRes.ok) {
        return {
            ok: true,
            accessToken,
            refreshToken,
            sessionId,
            deviceSession: createRes.session,
            multiDeviceSessionActive: true,
        };
    }

    if (createRes.tableMissing) {
        console.warn('[Auth] public.user_device_sessions table not yet migrated; issuing legacy stateless token until Migration 10 is applied.');
        const legacyTokens = generateTokens(user);
        return {
            ok: true,
            accessToken: legacyTokens.accessToken,
            refreshToken: legacyTokens.refreshToken,
            sessionId: null,
            deviceSession: null,
            multiDeviceSessionActive: false,
        };
    }

    return {
        ok: false,
        status: createRes.status || 503,
        code: createRes.code || 'SESSION_STORE_UNAVAILABLE',
        message: createRes.message || 'Unable to establish device session right now. Please try again.',
    };
}

// Normalize 10-digit mobile phone
const normalizeAdminPhone = (phone) => canonicalPhone10(phone);

// Flexible Patient Profile Completion Mandatory Field Configuration
// Full Name, Pincode, Gender, and Preferred Language are required by default;
// Profile Image, Age, Address, and Blood Group remain optional.
const PATIENT_PROFILE_REQUIREMENTS = {
    requireProfileImage: process.env.PATIENT_REQ_PROFILE_IMAGE === 'true',
    requirePincode: process.env.PATIENT_REQ_PINCODE !== 'false',
    requireAge: process.env.PATIENT_REQ_AGE === 'true',
    requireGender: process.env.PATIENT_REQ_GENDER !== 'false',
    requireFullName: process.env.PATIENT_REQ_FULL_NAME !== 'false',
    requireAddress: process.env.PATIENT_REQ_ADDRESS === 'true',
    requirePreferredLanguage: process.env.PATIENT_REQ_PREFERRED_LANGUAGE !== 'false',
    requireBloodGroup: process.env.PATIENT_REQ_BLOOD_GROUP === 'true',
};

const MAX_PROFILE_IMAGE_BYTES = 5 * 1024 * 1024; // 5 MB

/**
 * Validates and uploads a base64 data-URI profile image to the existing Supabase Storage bucket
 * (`dentaguru-storage`), returning the public URL. Accepts null/empty values and existing http(s) URLs.
 */
async function resolveAndUploadProfilePhoto(rawPhoto, { roleFolder = 'doctors', storageService = supabaseStorageService } = {}) {
    if (rawPhoto === undefined || rawPhoto === null) {
        return { ok: true, photoUrl: null };
    }
    const trimmed = String(rawPhoto).trim();
    if (!trimmed || trimmed.toLowerCase() === 'null') {
        return { ok: true, photoUrl: null };
    }
    if (/^https?:\/\/.+/i.test(trimmed)) {
        return { ok: true, photoUrl: trimmed };
    }

    const dataUriMatch = trimmed.match(/^data:(image\/(?:jpeg|jpg|png|webp));base64,([A-Za-z0-9+/=\s]+)$/i);
    if (!dataUriMatch) {
        if (trimmed.toLowerCase().startsWith('data:')) {
            return {
                ok: false,
                status: 400,
                code: 'INVALID_PROFILE_IMAGE_TYPE',
                message: 'Unsupported profile image format. Please select a JPG, PNG, or WEBP image.'
            };
        }
        return { ok: true, photoUrl: trimmed };
    }

    const rawMime = dataUriMatch[1].toLowerCase();
    const mimeType = rawMime === 'image/jpg' ? 'image/jpeg' : rawMime;
    const ext = mimeType === 'image/png' ? 'png' : (mimeType === 'image/webp' ? 'webp' : 'jpg');
    const cleanB64 = dataUriMatch[2].replace(/\s+/g, '');
    const buffer = Buffer.from(cleanB64, 'base64');

    if (!buffer || buffer.length === 0) {
        return {
            ok: false,
            status: 400,
            code: 'EMPTY_PROFILE_IMAGE',
            message: 'Selected profile image is empty. Please choose another image.'
        };
    }
    if (buffer.length > MAX_PROFILE_IMAGE_BYTES) {
        return {
            ok: false,
            status: 400,
            code: 'PROFILE_IMAGE_TOO_LARGE',
            message: 'Profile image exceeds the 5 MB size limit. Please choose a smaller image.'
        };
    }

    const canUploadToSupabase = Boolean(
        process.env.SUPABASE_URL &&
        !process.env.SUPABASE_URL.includes('placeholder') &&
        storageService &&
        typeof storageService.uploadFile === 'function'
    );

    if (!canUploadToSupabase) {
        return { ok: true, photoUrl: trimmed };
    }

    const safeFolder = String(roleFolder || 'doctors').replace(/[^a-zA-Z0-9_-]/g, '') || 'doctors';
    const filePath = `avatars/${safeFolder}/${Date.now()}_${crypto.randomBytes(4).toString('hex')}.${ext}`;
    try {
        const uploaded = await storageService.uploadFile(buffer, filePath, mimeType);
        if (!uploaded || !uploaded.publicUrl) {
            throw new Error('Storage did not return a public image URL.');
        }
        return { ok: true, photoUrl: uploaded.publicUrl, storagePath: uploaded.path || filePath };
    } catch (uploadErr) {
        console.error('Profile Image Storage Upload Error:', uploadErr.message);
        return {
            ok: false,
            status: 502,
            code: 'PROFILE_IMAGE_UPLOAD_FAILED',
            message: 'Failed to upload profile image to storage. Please try again or remove the image.'
        };
    }
}

const isPatientProfileComplete = (user = {}, tokenMeta = {}, reqs = PATIENT_PROFILE_REQUIREMENTS) => {
    const rawPhoto = String(user.biometric_token || tokenMeta.profilePhoto || '').trim();
    const rawPincode = String(user.pincode || tokenMeta.pincode || '').trim();
    const rawAge = String(user.age || user.patient_age || tokenMeta.age || '').trim();
    const rawGender = String(user.gender || tokenMeta.gender || '').trim();
    const rawName = String(user.name || tokenMeta.name || '').trim();
    const rawAddress = String(user.address || tokenMeta.address || '').trim();
    const rawBlood = String(user.blood_group || tokenMeta.bloodGroup || '').trim();
    const langs = Array.isArray(user.languages) && user.languages.length > 0
        ? user.languages
        : (Array.isArray(tokenMeta.languages) ? tokenMeta.languages : []);

    const parsedAge = parseInt(rawAge, 10);
    const hasValidAge = Boolean(/^\d+$/.test(rawAge) && !Number.isNaN(parsedAge) && parsedAge >= 1 && parsedAge <= 120);
    const hasValidPincode = /^\d{6}$/.test(rawPincode);
    const hasValidGender = rawGender.length > 0 && rawGender.toLowerCase() !== 'null';
    const hasProfilePhoto = rawPhoto.length > 0 && rawPhoto.toLowerCase() !== 'null';
    const hasFullName = rawName.length > 0 && rawName.toLowerCase() !== 'patient' && rawName.toLowerCase() !== 'null';
    const hasAddress = rawAddress.length > 0 && rawAddress.toLowerCase() !== 'null';
    const hasBloodGroup = rawBlood.length > 0 && rawBlood.toLowerCase() !== 'null';
    const hasLanguage = langs.some(l => String(l || '').trim().length > 0);

    if (reqs.requireProfileImage && !hasProfilePhoto) return false;
    if (reqs.requirePincode && !hasValidPincode) return false;
    if (reqs.requireAge && !hasValidAge) return false;
    if (reqs.requireGender && !hasValidGender) return false;
    if (reqs.requireFullName && !hasFullName) return false;
    if (reqs.requireAddress && !hasAddress) return false;
    if (reqs.requirePreferredLanguage && !hasLanguage) return false;
    if (reqs.requireBloodGroup && !hasBloodGroup) return false;

    return true;
};

const parseUserTokenMeta = (user) => {
    if (user?.device_token && typeof user.device_token === 'string' && user.device_token.trim().startsWith('{')) {
        try {
            return JSON.parse(user.device_token);
        } catch (_) { }
    }
    return {};
};

const buildPatientUserPayload = (user, overrideMeta = null) => {
    const tokenMeta = overrideMeta || parseUserTokenMeta(user);
    const rawAge = user.age || user.patient_age || tokenMeta.age || '';
    const rawGender = user.gender || tokenMeta.gender || '';
    const rawPincode = user.pincode || tokenMeta.pincode || '';
    const langInfo = extractPatientLanguageInfo(user, { overrideMeta: tokenMeta });
    const resolvedLanguages = langInfo.languages;
    const resolvedPreferredLanguage = langInfo.preferredLanguage;

    const distInfo = District.resolvePatientDistrictStrict({
        ...user,
        districtId: user.district_id || user.districtId || tokenMeta.districtId || tokenMeta.district_id,
        district: user.district || tokenMeta.district,
        city: user.city || tokenMeta.city,
        state: user.state || tokenMeta.state,
        pincode: rawPincode
    });

    return {
        id: user.id,
        name: user.name || 'Patient',
        email: sanitizeDisplayEmail(tokenMeta.emailCleared === true ? '' : (tokenMeta.contactEmail ?? user.email ?? '')),
        role: user.role || 'Patient',
        phone: user.phone || '',
        city: user.city || tokenMeta.city || '',
        pincode: String(rawPincode || ''),
        state: distInfo.state || user.state || tokenMeta.state || '',
        district: distInfo.districtName || user.district || tokenMeta.district || '',
        districtId: distInfo.districtId || null,
        district_id: distInfo.districtId || null,
        districtIdentificationStatus: distInfo.isVerified ? 'VERIFIED' : 'UNVERIFIED',
        address: user.address || tokenMeta.address || '',
        age: String(rawAge || ''),
        gender: String(rawGender || ''),
        bloodGroup: user.blood_group || tokenMeta.bloodGroup || '',
        emergencyContact: user.emergency_contact || tokenMeta.emergencyContact || '',
        languages: resolvedLanguages,
        preferredLanguage: resolvedPreferredLanguage,
        preferred_language: resolvedPreferredLanguage,
        profilePhoto: user.biometric_token || tokenMeta.profilePhoto || null,
        isProfileComplete: isPatientProfileComplete(user, tokenMeta),
    };
};

// Authoritative Admin / Sub-Admin role & account status helpers
const MAIN_ADMIN_ROLES = new Set([
    'admin',
    'primaryadmin',
    'primary_admin',
    'superadmin',
    'super_admin'
]);

const SUB_ADMIN_ROLES = new Set([
    'sub-admin',
    'subadmin',
    'sub_admin',
    'coordinator',
    'district_coordinator'
]);

const INACTIVE_ACCOUNT_STATUSES = new Set([
    'INACTIVE',
    'DEACTIVATED',
    'SUSPENDED',
    'BLOCKED'
]);

const isMainAdminRole = (role) => MAIN_ADMIN_ROLES.has(String(role || '').trim().toLowerCase());
const isSubAdminRole = (role) => SUB_ADMIN_ROLES.has(String(role || '').trim().toLowerCase());

const getEffectiveUserStatus = (user, tokenMeta = {}) => {
    const raw = user?.status ?? tokenMeta?.status ?? 'ACTIVE';
    const normalized = String(raw || '').trim().toUpperCase();
    return normalized || 'ACTIVE';
};

const isAccountActive = (user, tokenMeta = {}) =>
    !INACTIVE_ACCOUNT_STATUSES.has(getEffectiveUserStatus(user, tokenMeta));

// Parse valid 10-digit admin phones from env config (ignores placeholders like "+91XXXXXXXXXX")
const getConfiguredEnvAdminPhones = (env = process.env) => {
    const raw = [env.ADMIN_PHONE || '', env.ADMIN_MOBILE_NUMBER || '']
        .filter(Boolean)
        .join(',');
    const phones = new Set();
    for (const part of raw.split(',')) {
        const norm = normalizeAdminPhone(part);
        if (/^\d{10}$/.test(norm)) {
            phones.add(norm);
        }
    }
    return phones;
};

/**
 * Authoritative Main Admin verification backed by the database user record.
 * - Requires an existing user record with a valid ID and Main Admin role in public.users.
 * - Requires the account to be active (rejects INACTIVE/DEACTIVATED/SUSPENDED/BLOCKED).
 * - When authenticating via mobile number/OTP, requires exact normalized 10-digit phone match
 *   between the verified mobile number and the stored Admin record's phone.
 * - Never lets a stale/placeholder/mismatched ADMIN_PHONE env var override a verified active DB Admin record.
 */
const evaluateMainAdminAuthorization = ({ user, normalizedPhone = '', isPhoneAuth = true }) => {
    if (!user || !user.id) {
        return {
            authorized: false,
            isMainAdminRole: false,
            isActive: false,
            reason: 'USER_NOT_FOUND'
        };
    }

    const hasMainAdminRole = isMainAdminRole(user.role);
    const tokenMeta = parseUserTokenMeta(user);
    const effectiveStatus = getEffectiveUserStatus(user, tokenMeta);
    const active = isAccountActive(user, tokenMeta);

    if (!hasMainAdminRole) {
        return {
            authorized: false,
            isMainAdminRole: false,
            isActive: active,
            effectiveStatus,
            reason: 'NOT_MAIN_ADMIN_ROLE'
        };
    }

    if (!active) {
        return {
            authorized: false,
            isMainAdminRole: true,
            isActive: false,
            effectiveStatus,
            reason: 'ACCOUNT_DEACTIVATED'
        };
    }

    const storedAdminPhone = normalizeAdminPhone(user.phone);
    if (isPhoneAuth) {
        const validVerifiedPhone = /^\d{10}$/.test(normalizedPhone);
        const validStoredPhone = /^\d{10}$/.test(storedAdminPhone);
        if (!validVerifiedPhone || !validStoredPhone || storedAdminPhone !== normalizedPhone) {
            return {
                authorized: false,
                isMainAdminRole: true,
                isActive: true,
                effectiveStatus,
                reason: 'PHONE_MISMATCH'
            };
        }
    }

    return {
        authorized: true,
        isMainAdminRole: true,
        isActive: true,
        effectiveStatus,
        normalizedAdminPhone: storedAdminPhone,
        reason: 'AUTHORIZED'
    };
};

// Retrieve authorized active Main Admin phone numbers from database (and valid 10-digit env config)
const getAuthorizedAdminPhone = async () => {
    try {
        const adminUser = await User.findOne({ role: 'Admin' }) || await User.findOne({ role: 'ADMIN' });
        if (adminUser && adminUser.phone && isAccountActive(adminUser, parseUserTokenMeta(adminUser))) {
            const norm = normalizeAdminPhone(adminUser.phone);
            if (/^\d{10}$/.test(norm)) return norm;
        }
    } catch (_) { }
    const envPhones = Array.from(getConfiguredEnvAdminPhones());
    return envPhones.length > 0 ? envPhones[0] : null;
};

// 1. REGISTER
exports.register = async (req, res) => {
    const {
        name, email, password, phone, role, fcmToken, specialty, licenseNumber, clinicName, clinicAddress, location, state, district, city, pincode, country, placeId, place_id, latitude, longitude, qualification, experienceYears, profilePhoto, age, gender, bloodGroup, emergencyContact, languages, languagesKnown, preferredLanguage, preferred_language, referralCode, ref, departmentIds, department_ids, departments, services,
        personalPhone, personal_phone, personalPhoneCountryCode, personal_phone_country_code,
        clinicPhone, clinic_phone, clinicPhoneCountryCode, clinic_phone_country_code,
        useSameContactNumber, use_same_contact_number
    } = req.body;
    try {
        const {
            validateCoordinates,
            validateDoctorRegistrationClinicFields,
            validateOptionalDoctorRegistrationFields
        } = require('../utils/doctorClinicLocationHelper');
        const {
            validateContactPhone,
            buildStoredDoctorContactsObject
        } = require('../utils/doctorContactPrivacyHelper');
        const normalizedRole = (role || 'Patient').toString().trim();
        const rawPhone = (phone || '').toString().trim();
        const canonical10 = canonicalPhone10(rawPhone);
        const normalizedPhone = canonical10.length >= 10 ? canonical10 : rawPhone;
        const normalizedEmail = (email || '').toString().trim().toLowerCase();

        // 1. Mobile Phone Number is Mandatory Primary Identifier
        if (!normalizedPhone) {
            return res.status(400).json({
                success: false,
                message: 'Mobile phone number is mandatory for registration.'
            });
        }

        const roleLowerReg = normalizedRole.toLowerCase();
        const PUBLIC_ALLOWED_REGISTER_ROLES = new Set(['patient', 'dentist', 'doctor', 'clinic', 'clinic_admin']);

        // Public self-registration is strictly allowlisted (Admin, SuperAdmin, Sub-Admin, Coordinator rejected)
        if (!PUBLIC_ALLOWED_REGISTER_ROLES.has(roleLowerReg)) {
            return res.status(403).json({
                success: false,
                code: 'UNAUTHORIZED_ROLE_REGISTRATION',
                message: 'Public registration as Admin or privileged role is disabled. Unauthorized role registration rejected.'
            });
        }

        let effectiveAssignedRole = normalizedRole;

        const cleanPhoneDigits = normalizedPhone.replace(/[^0-9]/g, '') || Math.floor(100000 + Math.random() * 900000).toString();
        const effectiveEmail = (normalizedEmail && normalizedEmail.includes('@') && !normalizedEmail.endsWith('@dentaguru.internal'))
            ? normalizedEmail
            : `user_${cleanPhoneDigits}@dentaguru.internal`;

        // Email uniqueness check only if real user-provided email
        if (normalizedEmail.length > 0 && !normalizedEmail.endsWith('@dentaguru.internal')) {
            const existingEmail = await User.findOne({ email: normalizedEmail });
            if (existingEmail && canonicalPhone10(existingEmail.phone) !== canonicalPhone10(normalizedPhone)) {
                return res.status(400).json({ success: false, message: 'Email already registered.' });
            }
        }

        // Canonical mobile uniqueness check across +91 / 91 / 0 / spaced variants
        const existingPhone = await User.findByMobile(normalizedPhone);
        let upgradablePatientStub = null;
        if (existingPhone) {
            const canUpgradeStub = (normalizedRole.toLowerCase().includes('clinic') ||
                normalizedRole.toLowerCase().includes('dentist') ||
                normalizedRole.toLowerCase().includes('doctor') ||
                normalizedRole.toLowerCase() === 'patient') &&
                (await isUpgradableEmptyPatientStub(existingPhone));
            if (canUpgradeStub) {
                upgradablePatientStub = existingPhone;
            } else {
                return res.status(400).json({
                    success: false,
                    code: 'MOBILE_ALREADY_REGISTERED',
                    message: 'Phone number already registered. Please sign in with OTP.'
                });
            }
        }

        // 2. Mandatory Field Validation: City & Doctor Clinic Location Fields
        const requestedClinicId = (req.body.clinicId || req.body.clinic_id || '').toString().trim();
        let preloadedTargetClinic = null;
        if (requestedClinicId && requestedClinicId !== 'default') {
            preloadedTargetClinic = await Clinic.findById(requestedClinicId).catch(() => null);
        }

        const normalizedCity = (city || preloadedTargetClinic?.city || '').toString().trim();
        const normalizedState = (state || preloadedTargetClinic?.state || '').toString().trim();
        const normalizedPincode = (pincode !== undefined && pincode !== null && String(pincode).trim() !== '')
            ? String(pincode).trim()
            : String(preloadedTargetClinic?.pincode || '').trim();
        const normalizedAge = (age !== undefined && age !== null) ? String(age).trim() : '';
        const normalizedClinicAddress = (clinicAddress || location || preloadedTargetClinic?.clinic_address || preloadedTargetClinic?.location || '').toString().trim();
        const normalizedLocation = (normalizedClinicAddress || normalizedState || '').toString().trim();

        const isDoctorReg = normalizedRole.toLowerCase() === 'dentist' || normalizedRole.toLowerCase() === 'doctor';
        const isClinicReg = normalizedRole.toLowerCase() === 'clinic' || normalizedRole.toLowerCase() === 'clinic_admin';
        let effectiveLatitude = (latitude !== undefined && latitude !== null) ? latitude : (preloadedTargetClinic?.latitude ?? null);
        let effectiveLongitude = (longitude !== undefined && longitude !== null) ? longitude : (preloadedTargetClinic?.longitude ?? null);
        let effectiveClinicName = (clinicName || preloadedTargetClinic?.clinic_name || (isClinicReg ? name : '') || '').toString().trim();
        let effectiveClinicAddress = normalizedClinicAddress;

        const rawSpecInput = (specialty || req.body.speciality || req.body.specialtyName || req.body.medicalSpecialty || '').toString().trim();
        const rawQualificationInput = (qualification || req.body.qualifications || '').toString().trim();
        const rawLanguages = languages !== undefined
            ? languages
            : (languagesKnown !== undefined
                ? languagesKnown
                : (preferredLanguage !== undefined ? preferredLanguage : preferred_language));
        let cleanLanguages = parseLanguageList(rawLanguages);

        let validatedDoctorName = (name || '').toString().trim();
        let validatedDoctorSpecialty = rawSpecInput;
        let validatedDoctorQualification = rawQualificationInput;
        let validatedDoctorExperience = null;
        if (isDoctorReg) {
            const doctorCheck = validateOptionalDoctorRegistrationFields({
                name: validatedDoctorName,
                specialty: rawSpecInput,
                qualification: rawQualificationInput,
                languages: cleanLanguages,
                clinicName: effectiveClinicName,
                clinicAddress: effectiveClinicAddress,
                city: normalizedCity,
                state: normalizedState,
                pincode: normalizedPincode,
                latitude: effectiveLatitude,
                longitude: effectiveLongitude,
                experienceYears
            });
            if (!doctorCheck.ok) {
                return res.status(400).json({ success: false, message: doctorCheck.message });
            }
            validatedDoctorName = doctorCheck.name;
            validatedDoctorSpecialty = doctorCheck.specialty;
            validatedDoctorQualification = doctorCheck.qualification;
            cleanLanguages = doctorCheck.languages;
            effectiveClinicName = doctorCheck.clinicName;
            effectiveClinicAddress = doctorCheck.clinicAddress;
            effectiveLatitude = doctorCheck.latitude;
            effectiveLongitude = doctorCheck.longitude;
            validatedDoctorExperience = doctorCheck.experienceYears;
        } else if (isClinicReg) {
            if (!effectiveClinicName) {
                return res.status(400).json({ success: false, field: 'clinicName', message: 'Clinic name is required.' });
            }
            if (!normalizedCity) {
                return res.status(400).json({ success: false, field: 'city', message: 'City is required.' });
            }
            if (!normalizedPincode) {
                return res.status(400).json({ success: false, field: 'pincode', message: 'Pincode is required.' });
            }
            if (!/^\d{6}$/.test(normalizedPincode)) {
                return res.status(400).json({ success: false, field: 'pincode', message: 'Please enter a valid 6-digit pincode.' });
            }
            const facilityCheck = validateDoctorRegistrationClinicFields({
                clinicName: effectiveClinicName,
                clinicAddress: effectiveClinicAddress,
                city: normalizedCity,
                state: normalizedState,
                pincode: normalizedPincode,
                latitude: effectiveLatitude,
                longitude: effectiveLongitude,
                placeId: placeId || place_id || '',
                mapsUrl: req.body?.mapsUrl || req.body?.maps_url || ''
            });
            if (!facilityCheck.ok) {
                return res.status(400).json({ success: false, message: facilityCheck.message });
            }
            effectiveClinicName = facilityCheck.clinicName;
            effectiveClinicAddress = facilityCheck.clinicAddress;
            effectiveLatitude = facilityCheck.latitude;
            effectiveLongitude = facilityCheck.longitude;
        } else {
            const coordValidation = validateCoordinates(latitude, longitude, false);
            if (!coordValidation.ok) {
                return res.status(400).json({ success: false, message: coordValidation.message });
            }
            effectiveLatitude = coordValidation.hasUpdate ? coordValidation.latitude : null;
            effectiveLongitude = coordValidation.hasUpdate ? coordValidation.longitude : null;
        }

        // Validate Individual Doctor Separate Personal & Clinic Contact Numbers
        // Strictly preserve separation from login/OTP mobile (`normalizedPhone`):
        // NEVER auto-populate `personal_phone` or `clinic_phone` from login phone when left empty.
        let validatedDoctorContacts = null;
        if (isDoctorReg) {
            const rawPersonalInput = personalPhone !== undefined
                ? personalPhone
                : (personal_phone !== undefined ? personal_phone : '');
            const rawPersonalCc = personalPhoneCountryCode ?? personal_phone_country_code ?? '+91';
            const personalCheck = validateContactPhone(rawPersonalInput, rawPersonalCc, {
                required: false,
                fieldLabel: 'Personal Contact Number',
            });
            if (!personalCheck.ok) {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_PERSONAL_PHONE',
                    message: personalCheck.message,
                });
            }

            const sameFlag = useSameContactNumber === true || use_same_contact_number === true ||
                String(useSameContactNumber ?? use_same_contact_number ?? '').trim().toLowerCase() === 'true';
            const rawClinicInput = sameFlag
                ? personalCheck.number
                : (clinicPhone ?? clinic_phone ?? '');
            const rawClinicCc = sameFlag
                ? (personalCheck.countryCode || '+91')
                : (clinicPhoneCountryCode ?? clinic_phone_country_code ?? '+91');
            const clinicCheck = validateContactPhone(rawClinicInput, rawClinicCc, {
                required: false,
                fieldLabel: 'Clinic Contact Number',
            });
            if (!clinicCheck.ok) {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_CLINIC_PHONE',
                    message: clinicCheck.message,
                });
            }

            validatedDoctorContacts = buildStoredDoctorContactsObject({
                personalPhone: personalCheck.number,
                personalPhoneCountryCode: personalCheck.number ? (personalCheck.countryCode || '+91') : '',
                clinicPhone: clinicCheck.number,
                clinicPhoneCountryCode: clinicCheck.number ? (clinicCheck.countryCode || personalCheck.countryCode || '+91') : '',
                useSameContactNumber: Boolean(sameFlag && personalCheck.number),
            });
        }

        // Mandatory Certificate Validation for Individual Doctor and Clinic Registrations
        let validatedRegistrationCert = null;
        if (isDoctorReg || isClinicReg) {
            const parsedCert = parseCertificateInput(req);
            if (!parsedCert.present) {
                return res.status(400).json({
                    success: false,
                    code: 'CERTIFICATE_REQUIRED',
                    message: isClinicReg
                        ? 'DM&HO Registration Certificate is required for clinic registration (PDF, JPG, JPEG, or PNG).'
                        : 'Medical / Dental Council Registration Certificate is required for doctor registration (PDF, JPG, JPEG, or PNG).'
                });
            }
            const certValidation = detectCertificateFileType(parsedCert.buffer, parsedCert.fileName, parsedCert.mimeType);
            if (!certValidation.valid) {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_CERTIFICATE_FILE',
                    message: certValidation.message
                });
            }
            validatedRegistrationCert = {
                buffer: parsedCert.buffer,
                fileName: parsedCert.fileName,
                mimeType: certValidation.mimeType,
                extension: certValidation.extension,
                certificateType: isClinicReg
                    ? CERTIFICATE_TYPES.DMHO_REGISTRATION
                    : (parsedCert.certificateType || resolveDoctorCertificateType(validatedDoctorSpecialty)),
            };
        }

        if (!isDoctorReg && normalizedPincode.length > 0 && !/^\d{6}$/.test(normalizedPincode)) {
            return res.status(400).json({ success: false, message: 'Please enter a valid 6-digit pincode.' });
        }
        if (normalizedAge.length > 0) {
            const parsedAge = parseInt(normalizedAge, 10);
            if (!/^\d+$/.test(normalizedAge) || Number.isNaN(parsedAge) || parsedAge < 1 || parsedAge > 120) {
                return res.status(400).json({ success: false, message: 'Please enter a valid age between 1 and 120.' });
            }
        }

        const hasClinicContext = Boolean(requestedClinicId || effectiveClinicName.length > 0);
        if (!normalizedCity && !(isDoctorReg && hasClinicContext)) {
            return res.status(400).json({ success: false, message: 'City is mandatory for registration.' });
        }

        // Generate unique referral code for this user
        const cleanNamePrefix = ((isDoctorReg ? validatedDoctorName : name) || 'PAT').replace(/[^a-zA-Z]/g, '').substring(0, 3).toUpperCase() || 'DEN';
        const userReferralCode = `DG-${cleanNamePrefix}${normalizedPhone ? normalizedPhone.slice(-4) : Math.floor(1000 + Math.random() * 9000)}`;

        // Passwordless support: if password omitted, generate secure internal hash
        const effectivePassword = (password && password.trim().length >= 4)
            ? password.trim()
            : (`OTP_SECURE_${require('crypto').randomBytes(12).toString('hex')}`);

        const isPatientReg = !isDoctorReg && !isClinicReg && String(effectiveAssignedRole || '').trim().toLowerCase() === 'patient';
        const finalLanguages = (isDoctorReg || isPatientReg)
            ? cleanLanguages
            : (cleanLanguages.length > 0 ? cleanLanguages : ['English']);
        const finalPreferredLanguage = finalLanguages.length > 0 ? finalLanguages.join(', ') : '';

        if (isDoctorReg) {
            effectiveAssignedRole = 'DOCTOR';
        }
        const specResolution = isDoctorReg
            ? await resolveMedicalSpecialtyRecord(validatedDoctorSpecialty, req.body.specialtyId || req.body.specialty_id || null)
            : { specialty: rawSpecInput || '', specialty_id: null, department: '' };
        const resolvedDocSpecialty = isDoctorReg
            ? String(specResolution.specialty || '').trim()
            : specResolution.specialty;
        if (isDoctorReg && !resolvedDocSpecialty) {
            return res.status(400).json({ success: false, message: 'Please select your specialization.' });
        }
        const resolvedDocQualification = isDoctorReg
            ? validatedDoctorQualification
            : (rawQualificationInput || getDefaultQualificationForSpecialty(resolvedDocSpecialty));
        const resolvedDocExp = isDoctorReg
            ? (validatedDoctorExperience !== null ? validatedDoctorExperience : 0)
            : (experienceYears ? parseInt(experienceYears, 10) : 0);

        const photoResolution = await resolveAndUploadProfilePhoto(profilePhoto, {
            roleFolder: isDoctorReg ? 'doctors' : 'patients'
        });
        if (!photoResolution.ok) {
            return res.status(photoResolution.status || 400).json({
                success: false,
                code: photoResolution.code || 'PROFILE_IMAGE_ERROR',
                message: photoResolution.message || 'Failed to process profile image.'
            });
        }
        const resolvedProfilePhotoUrl = photoResolution.photoUrl || null;

        let user;
        const incomingDistrictId = (req.body.districtId || req.body.district_id || '').toString().trim();
        const incomingDistrictName = (req.body.district || req.body.districtName || '').toString().trim();
        const patientDistResolution = (!isDoctorReg && !isClinicReg)
            ? District.resolveDistrictFromLocation({
                districtId: incomingDistrictId,
                district: incomingDistrictName,
                city: normalizedCity,
                state: normalizedState,
                pincode: normalizedPincode
            })
            : { districtId: null, districtName: null, state: normalizedState, isVerified: false };

        const effectiveState = patientDistResolution.state || normalizedState;
        const effectiveDistrictId = patientDistResolution.districtId || null;
        const effectiveDistrictName = patientDistResolution.districtName || incomingDistrictName || '';
        const effectivePincode = normalizedPincode;
        const profileMetaObj = {
            age: normalizedAge,
            gender: gender || '',
            bloodGroup: bloodGroup || '',
            emergencyContact: emergencyContact || '',
            city: normalizedCity,
            state: effectiveState,
            district: effectiveDistrictName,
            districtId: effectiveDistrictId,
            district_id: effectiveDistrictId,
            districtIdentificationStatus: patientDistResolution.isVerified ? 'VERIFIED' : 'UNVERIFIED',
            pincode: effectivePincode,
            country: String(country || 'India').trim() || 'India',
            placeId: String(placeId || place_id || '').trim(),
            place_id: String(placeId || place_id || '').trim(),
            location: normalizedLocation,
            address: normalizedClinicAddress || normalizedLocation,
            languages: finalLanguages,
            preferredLanguage: finalPreferredLanguage,
            referral_code: userReferralCode,
            ...(resolvedProfilePhotoUrl ? { profilePhoto: resolvedProfilePhotoUrl } : {}),
            ...(isClinicReg ? {
                clinicName: String(clinicName || name || '').trim(),
                clinicAddress: normalizedClinicAddress || normalizedLocation,
                city: normalizedCity,
                state: effectiveState,
                pincode: effectivePincode,
                latitude: effectiveLatitude,
                longitude: effectiveLongitude,
            } : {}),
            ...(isDoctorReg ? {
                specialty: resolvedDocSpecialty,
                specialtyId: specResolution.specialty_id || null,
                department: specResolution.department || '',
                qualification: resolvedDocQualification,
                experienceYears: resolvedDocExp,
                clinicId: requestedClinicId || null,
                clinicName: effectiveClinicName,
                clinicAddress: effectiveClinicAddress,
                latitude: effectiveLatitude,
                longitude: effectiveLongitude,
                licenseNumber: licenseNumber || '',
                contactEmail: sanitizeDisplayEmail(normalizedEmail),
                emailCleared: !sanitizeDisplayEmail(normalizedEmail),
                ...(validatedDoctorContacts ? { doctorContacts: validatedDoctorContacts } : {})
            } : {})
        };
        const metaDeviceToken = fcmToken
            ? JSON.stringify({ ...profileMetaObj, fcmToken })
            : JSON.stringify(profileMetaObj);

        const resolvedAccountName = isDoctorReg
            ? validatedDoctorName
            : (isClinicReg
                ? (String(clinicName || '').trim() || String(name || '').trim() || 'Clinic')
                : (String(name || '').trim() || (effectiveAssignedRole === 'Sub-Admin' ? 'Sub-Admin' : 'Patient')));

        if (upgradablePatientStub) {
            const upgradedPatch = {
                name: resolvedAccountName,
                email: effectiveEmail,
                password: effectivePassword,
                phone: normalizedPhone,
                role: effectiveAssignedRole,
                state: effectiveState,
                city: normalizedCity,
                pincode: effectivePincode,
                latitude: effectiveLatitude,
                longitude: effectiveLongitude,
                languages: finalLanguages,
                preferredLanguage: finalPreferredLanguage,
                device_token: metaDeviceToken,
                ...(resolvedProfilePhotoUrl ? { biometric_token: resolvedProfilePhotoUrl } : {}),
            };
            user = await User.findByIdAndUpdate(upgradablePatientStub.id, upgradedPatch)
                || { ...upgradablePatientStub, ...upgradedPatch };
        } else {
            try {
                user = await User.create({
                    name: resolvedAccountName,
                    email: effectiveEmail,
                    password: effectivePassword,
                    phone: normalizedPhone,
                    role: effectiveAssignedRole,
                    state: effectiveState,
                    district: effectiveDistrictName || undefined,
                    district_id: effectiveDistrictId || undefined,
                    city: normalizedCity,
                    pincode: effectivePincode,
                    age: normalizedAge,
                    gender: gender || '',
                    blood_group: bloodGroup || '',
                    emergency_contact: emergencyContact || '',
                    languages: finalLanguages,
                    referral_code: userReferralCode,
                    latitude: effectiveLatitude,
                    longitude: effectiveLongitude,
                    device_token: metaDeviceToken,
                    biometric_token: resolvedProfilePhotoUrl
                });
            } catch (createErr) {
                // Schema fallback: if DB table lacks age/gender/blood_group/languages/district_id columns
                user = await User.create({
                    name: resolvedAccountName,
                    email: effectiveEmail,
                    password: effectivePassword,
                    phone: normalizedPhone,
                    role: effectiveAssignedRole,
                    state: effectiveState,
                    city: normalizedCity,
                    pincode: effectivePincode,
                    latitude: effectiveLatitude,
                    longitude: effectiveLongitude,
                    device_token: metaDeviceToken,
                    biometric_token: resolvedProfilePhotoUrl
                });
            }
        }

        // Assign default RBAC permissions for Sub-Admin
        if (effectiveAssignedRole === 'Sub-Admin') {
            try {
                const { SubAdminPermission } = require('../models/Schemas');
                await SubAdminPermission.setPermissionsForUser(user.id, [
                    'ALL',
                    'MANAGE_PATIENTS',
                    'MANAGE_REQUESTS',
                    'VIEW_DENTISTS',
                    'MANAGE_CLINICS',
                    'MANAGE_REFERRALS',
                    'VIEW_RECORDS',
                    'APPOINTMENTS'
                ]);
            } catch (subErr) {
                console.warn('⚠️ Sub-Admin permission assignment warning:', subErr.message);
            }
        }

        // 3. Referral Tracking & Attribution
        const incomingReferralCode = (referralCode || ref || req.body.referral_code || '').toString().trim().toUpperCase();
        if (incomingReferralCode) {
            try {
                const allUsers = await User.find();
                const referrer = allUsers.find(u => {
                    const uRef = (u.referral_code || (u.device_token && u.device_token.startsWith('{') ? JSON.parse(u.device_token).referral_code : '')) || `DG-${(u.name || 'USER').substring(0, 3).toUpperCase()}${u.phone ? u.phone.slice(-4) : ''}`;
                    return (uRef && uRef.toUpperCase() === incomingReferralCode) || (u.phone && u.phone.trim() === incomingReferralCode) || u.id === incomingReferralCode;
                });

                if (referrer) {
                    const isSelfReferral = referrer.id === user.id ||
                        (referrer.phone && user.phone && referrer.phone.trim() === user.phone.trim()) ||
                        (referrer.email && user.email && referrer.email.trim().toLowerCase() === user.email.trim().toLowerCase());

                    if (!isSelfReferral) {
                        await Referral.create({
                            referrer_id: referrer.id,
                            referred_user_id: user.id,
                            referral_code: incomingReferralCode,
                            status: 'REGISTERED'
                        });
                        console.log(`🎉 Referral attributed: User ${user.name} referred by ${referrer.name} (Code: ${incomingReferralCode})`);
                    } else {
                        console.warn('⚠️ Self-referral prevented during registration.');
                    }
                }
            } catch (refErr) {
                console.warn('⚠️ Referral attribution warning:', refErr.message);
            }
        }

        // If registering as a Dentist / Doctor, automatically insert row into 'dentists' and 'clinics' tables
        let createdDentistRecord = null;
        let linkedClinicName = effectiveClinicName;
        if (isDoctorReg) {
            let licNum = (licenseNumber && licenseNumber.trim()) ? licenseNumber.trim() : '';
            const licLower = licNum.toLowerCase();
            if (!licNum || licLower === 'med-lic-reg' || licLower === 'med-lic-registered') {
                licNum = `MED-LIC-${Date.now()}-${Math.floor(1000 + Math.random() * 9000)}`;
            } else {
                const existingLic = await Dentist.findOne({ license_number: licNum }).catch(() => null);
                if (existingLic) {
                    licNum = `${licNum}-${Date.now().toString().slice(-5)}-${Math.floor(100 + Math.random() * 900)}`;
                }
            }

            let clinicId = null;
            const cName = linkedClinicName;
            if (requestedClinicId || cName.length > 0) {
                try {
                    let clinic = requestedClinicId ? await Clinic.findById(requestedClinicId).catch(() => null) : null;
                    if (!clinic && cName.length > 0) {
                        clinic = await Clinic.findOne({ clinic_name: cName });
                    }
                    const cAddr = effectiveClinicAddress;
                    const cPin = effectivePincode;
                    const fullLoc = cAddr
                        ? (cPin && !cAddr.includes(cPin) ? `${cAddr} - ${cPin}` : cAddr)
                        : (normalizedCity ? `${normalizedCity}${cPin ? ' - ' + cPin : ''}` : '');
                    if (!clinic && cName.length > 0) {
                        const defaultPricing = Array.isArray(req.body.pricing) ? req.body.pricing : [];
                        clinic = await Clinic.create({
                            user_id: user.id,
                            clinic_name: cName,
                            location: fullLoc,
                            latitude: effectiveLatitude,
                            longitude: effectiveLongitude,
                            verified: false,
                            verification_status: VERIFICATION_STATUS.PENDING,
                            rating: 0,
                            reviews_count: 0,
                            services: [resolvedDocSpecialty, 'General Consultation'],
                            pricing: defaultPricing
                        });
                        console.log(`✅ New Clinic record created in 'clinics' table for: ${cName}`);
                        await Notification.create({
                            recipient_role: 'Admin',
                            recipient_id: 'ALL_ADMINS',
                            title: '🏥 New Clinic Registered',
                            message: `Clinic "${cName}" registered in ${normalizedCity || fullLoc || 'GS Health'}.`,
                            type: 'clinic_registered'
                        }).catch(() => null);
                    } else if (clinic) {
                        const currentServices = Array.isArray(clinic.services) ? [...clinic.services] : [];
                        const clinicUpdates = {};
                        if (resolvedDocSpecialty && !currentServices.includes(resolvedDocSpecialty)) {
                            currentServices.push(resolvedDocSpecialty);
                            clinicUpdates.services = currentServices;
                        }
                        if (clinic.latitude == null && effectiveLatitude != null) clinicUpdates.latitude = effectiveLatitude;
                        if (clinic.longitude == null && effectiveLongitude != null) clinicUpdates.longitude = effectiveLongitude;
                        if (Object.keys(clinicUpdates).length > 0) {
                            await Clinic.findByIdAndUpdate(clinic.id, clinicUpdates);
                        }
                        if (!linkedClinicName && clinic.clinic_name) linkedClinicName = clinic.clinic_name;
                        console.log(`ℹ️ Existing Clinic record linked: ${clinic.clinic_name || cName}`);
                    }
                    clinicId = clinic ? clinic.id : null;
                } catch (cErr) {
                    console.error('⚠️ Clinic Table Creation Warning:', cErr.message);
                }
            } else {
                console.log(`ℹ️ No clinic name provided for doctor ${user.name}. Leaving clinic_id as NULL.`);
            }

            try {
                createdDentistRecord = await Dentist.create({
                    user_id: user.id,
                    clinic_id: clinicId,
                    clinic_name: linkedClinicName,
                    clinic_address: effectiveClinicAddress,
                    speciality: resolvedDocSpecialty,
                    specialty_id: specResolution.specialty_id || null,
                    department: specResolution.department || '',
                    license_number: licNum,
                    experience_years: resolvedDocExp,
                    qualifications: resolvedDocQualification,
                    availability_status: 'Available',
                    verification_status: VERIFICATION_STATUS.PENDING,
                    consultation_fee: (req.body.consultationFee || req.body.consultation_fee || '').toString(),
                    bio: (req.body.bio || '').toString(),
                    state: effectiveState,
                    city: normalizedCity,
                    pincode: effectivePincode,
                    languages: finalLanguages,
                    latitude: effectiveLatitude,
                    longitude: effectiveLongitude,
                    rating: 5.0,
                    reviews_count: 0
                });
                if (clinicId && createdDentistRecord?.id) {
                    await ClinicDoctor.associate(clinicId, createdDentistRecord.id).catch(() => null);
                }
                if (validatedRegistrationCert && (createdDentistRecord?.id || user?.id)) {
                    const targetDocId = createdDentistRecord?.id || user.id;
                    const storedDocCert = await storePrivateCertificate({
                        entityType: 'doctor',
                        entityId: targetDocId,
                        buffer: validatedRegistrationCert.buffer,
                        fileName: validatedRegistrationCert.fileName,
                        mimeType: validatedRegistrationCert.mimeType,
                        extension: validatedRegistrationCert.extension,
                    });
                    const submittedAtIso = new Date().toISOString();
                    await persistVerificationState({
                        entityType: 'doctor',
                        entityId: targetDocId,
                        userId: user.id,
                        status: VERIFICATION_STATUS.PENDING,
                        storagePath: storedDocCert.storagePath,
                        storageBucket: storedDocCert.storageBucket,
                        fileName: storedDocCert.fileName,
                        mimeType: storedDocCert.mimeType,
                        certificateType: validatedRegistrationCert.certificateType,
                        submittedAt: submittedAtIso,
                        reviewedAt: null,
                        reviewedBy: null,
                        reviewerName: user.name || 'Doctor',
                        rejectionReason: '',
                        auditAction: 'SUBMITTED',
                        previousStatus: null,
                    });
                    if (createdDentistRecord) {
                        createdDentistRecord.verification_status = VERIFICATION_STATUS.PENDING;
                        createdDentistRecord.certificate_file_name = storedDocCert.fileName;
                        createdDentistRecord.certificate_type = validatedRegistrationCert.certificateType;
                        createdDentistRecord.certificate_submitted_at = submittedAtIso;
                    }
                    await Notification.create({
                        recipient_role: 'Dentist',
                        recipient_id: user.id,
                        title: 'Certificate Uploaded Successfully',
                        message: 'Your Medical / Dental Council registration certificate was uploaded successfully and is pending Admin verification.',
                        type: 'verification_submitted',
                    }).catch(() => null);
                }
                console.log(`✅ Doctor record created in 'dentists' table for user: ${user.name}`);
            } catch (dErr) {
                console.error('⚠️ Doctor Table Creation Warning:', dErr.message);
            }
        }

        // If registering as a Clinic, ensure a canonical row exists in 'clinics' table linked to user.id
        let createdClinicRecord = null;
        let resolvedClinicDeptBundle = null;
        const regRoleLower = (effectiveAssignedRole || '').toLowerCase();
        if (regRoleLower === 'clinic' || regRoleLower === 'clinic_admin') {
            const cName = effectiveClinicName || (user.name || 'GS HEALTH Clinic').trim();
            const cAddr = effectiveClinicAddress || normalizedLocation || '';
            const hasExplicitDepts =
                Array.isArray(departmentIds) ||
                Array.isArray(department_ids) ||
                Array.isArray(departments) ||
                Array.isArray(services);
            if (hasExplicitDepts) {
                resolvedClinicDeptBundle = await resolveClinicDepartmentsSelection({
                    departmentIds: Array.isArray(departmentIds) ? departmentIds : department_ids,
                    departments,
                    services
                });
            }
            const clinicServices = resolvedClinicDeptBundle ? resolvedClinicDeptBundle.departments : ['General Consultation'];
            const clinicDeptIds = resolvedClinicDeptBundle ? resolvedClinicDeptBundle.departmentIds : [];
            try {
                const effectiveCountry = String(country || 'India').trim() || 'India';
                const effectivePlaceId = String(placeId || place_id || '').trim();
                const effectiveClinicDistrict = String(district || effectiveDistrictName || '').trim();
                let existingClinic = await Clinic.findOne({ clinic_name: cName });
                if (!existingClinic) {
                    existingClinic = await Clinic.create({
                        user_id: user.id,
                        clinic_name: cName,
                        phone: canonicalPhone10(phone) || String(phone || '').trim(),
                        clinic_address: cAddr,
                        location: cAddr,
                        city: normalizedCity,
                        district: effectiveClinicDistrict,
                        state: effectiveState,
                        pincode: effectivePincode,
                        country: effectiveCountry,
                        place_id: effectivePlaceId,
                        latitude: effectiveLatitude,
                        longitude: effectiveLongitude,
                        verified: false,
                        verification_status: VERIFICATION_STATUS.PENDING,
                        rating: 0,
                        reviews_count: 0,
                        services: clinicServices,
                        department_ids: clinicDeptIds
                    });
                } else {
                    // Link existing clinic record to this standalone Clinic account (avoiding duplicates)
                    // while preserving any Doctor-to-Clinic association via dentists.clinic_id.
                    let shouldTransferOwnership = !existingClinic.user_id;
                    if (!shouldTransferOwnership && existingClinic.user_id && String(existingClinic.user_id) !== String(user.id)) {
                        const existingOwner = await User.findById(existingClinic.user_id).catch(() => null);
                        const existingOwnerRole = String(existingOwner?.role || '').trim().toLowerCase();
                        if (!existingOwner || !existingOwnerRole.includes('clinic')) {
                            shouldTransferOwnership = true;
                        }
                    }
                    const clinicPatch = {
                        ...(shouldTransferOwnership ? { user_id: user.id } : {}),
                        ...(phone ? { phone: canonicalPhone10(phone) || String(phone).trim() } : {}),
                        ...(cAddr ? { clinic_address: cAddr, location: cAddr } : {}),
                        ...(normalizedCity ? { city: normalizedCity } : {}),
                        ...(effectiveClinicDistrict ? { district: effectiveClinicDistrict } : {}),
                        ...(effectiveState ? { state: effectiveState } : {}),
                        ...(effectivePincode ? { pincode: effectivePincode } : {}),
                        ...(effectiveCountry ? { country: effectiveCountry } : {}),
                        ...(effectivePlaceId ? { place_id: effectivePlaceId } : {}),
                        ...(effectiveLatitude !== null && effectiveLongitude !== null ? { latitude: effectiveLatitude, longitude: effectiveLongitude } : {}),
                        ...(resolvedClinicDeptBundle ? { services: clinicServices, department_ids: clinicDeptIds } : {})
                    };
                    existingClinic = await Clinic.findByIdAndUpdate(existingClinic.id, clinicPatch);
                }
                createdClinicRecord = existingClinic ? {
                    ...existingClinic,
                    verified: false,
                    verification_status: VERIFICATION_STATUS.PENDING,
                    ...(resolvedClinicDeptBundle ? {
                        services: clinicServices,
                        departments: clinicServices,
                        departmentIds: clinicDeptIds,
                        department_ids: clinicDeptIds
                    } : {})
                } : null;

                if (validatedRegistrationCert && (createdClinicRecord?.id || user?.id)) {
                    const targetClinicId = createdClinicRecord?.id || user.id;
                    const storedClinicCert = await storePrivateCertificate({
                        entityType: 'clinic',
                        entityId: targetClinicId,
                        buffer: validatedRegistrationCert.buffer,
                        fileName: validatedRegistrationCert.fileName,
                        mimeType: validatedRegistrationCert.mimeType,
                        extension: validatedRegistrationCert.extension,
                    });
                    const submittedAtIso = new Date().toISOString();
                    await persistVerificationState({
                        entityType: 'clinic',
                        entityId: targetClinicId,
                        userId: user.id,
                        status: VERIFICATION_STATUS.PENDING,
                        storagePath: storedClinicCert.storagePath,
                        storageBucket: storedClinicCert.storageBucket,
                        fileName: storedClinicCert.fileName,
                        mimeType: storedClinicCert.mimeType,
                        certificateType: CERTIFICATE_TYPES.DMHO_REGISTRATION,
                        submittedAt: submittedAtIso,
                        reviewedAt: null,
                        reviewedBy: null,
                        reviewerName: cName || user.name || 'Clinic',
                        rejectionReason: '',
                        auditAction: 'SUBMITTED',
                        previousStatus: null,
                    });
                    if (createdClinicRecord) {
                        createdClinicRecord.certificate_file_name = storedClinicCert.fileName;
                        createdClinicRecord.certificate_type = CERTIFICATE_TYPES.DMHO_REGISTRATION;
                        createdClinicRecord.certificate_submitted_at = submittedAtIso;
                    }
                    await Notification.create({
                        recipient_role: 'Clinic',
                        recipient_id: user.id,
                        title: 'DM&HO Certificate Uploaded Successfully',
                        message: 'Your DM&HO registration certificate was uploaded successfully and is pending Admin verification.',
                        type: 'verification_submitted',
                    }).catch(() => null);
                }

                if (resolvedClinicDeptBundle && user?.id) {
                    try {
                        let existingTokenMeta = {};
                        if (user.device_token && typeof user.device_token === 'string' && user.device_token.trim().startsWith('{')) {
                            existingTokenMeta = JSON.parse(user.device_token);
                        }
                        await User.findByIdAndUpdate(user.id, {
                            device_token: JSON.stringify({
                                ...existingTokenMeta,
                                clinicName: cName,
                                departments: clinicServices,
                                departmentIds: clinicDeptIds
                            })
                        }).catch(() => null);
                    } catch (_) { }
                }
            } catch (cErr) {
                console.error('⚠️ Clinic user registration table link notice:', cErr.message);
            }
        }

        // 🔔 Emit persistent Admin Notification for new user registration (Patient / Doctor / Clinic)
        try {
            const roleLower = (effectiveAssignedRole || 'Patient').toLowerCase();
            if (isDoctorReg) {
                const docDisplay = (user.name || '').toLowerCase().startsWith('dr') ? user.name : `Dr. ${user.name}`;
                await Notification.create({
                    recipient_role: 'Admin',
                    recipient_id: 'ALL_ADMINS',
                    title: '🩺 New Doctor Registered',
                    message: `${docDisplay} (${resolvedDocSpecialty}) registered in ${normalizedCity || 'GS Health'}.`,
                    type: 'doctor_registered'
                });
            } else if (roleLower === 'clinic' || roleLower === 'clinic_admin') {
                await Notification.create({
                    recipient_role: 'Admin',
                    recipient_id: 'ALL_ADMINS',
                    title: '🏥 New Clinic Registered',
                    message: `Clinic "${clinicName || user.name}" (${user.phone}) registered in ${normalizedCity || 'GS Health'}.`,
                    type: 'clinic_registered'
                });
            } else if (roleLower === 'patient') {
                await Notification.create({
                    recipient_role: 'Admin',
                    recipient_id: 'ALL_ADMINS',
                    title: '👤 New Patient Registered',
                    message: `${user.name} (${user.phone}) registered as a Patient in ${normalizedCity || 'GS Health'}.`,
                    type: 'patient_registered'
                });
            }
        } catch (notifErr) {
            console.warn('⚠️ Registration admin notification notice:', notifErr.message);
        }

        const tokenBundle = await issueTokensWithOptionalDeviceSession({
            user,
            req,
            fcmToken: req.body?.fcmToken || null,
        });
        if (!tokenBundle.ok) {
            return res.status(tokenBundle.status).json({
                success: false,
                code: tokenBundle.code,
                message: tokenBundle.message,
            });
        }
        const { accessToken, refreshToken, sessionId: regSessionId, deviceSession: regDeviceSession } = tokenBundle;
        if (!regSessionId) {
            const existingTokens = Array.isArray(user.refresh_tokens) ? user.refresh_tokens : [];
            if (!existingTokens.includes(refreshToken)) existingTokens.push(refreshToken);
            await User.findByIdAndUpdate(user.id, {
                refresh_tokens: existingTokens.slice(-20)
            });
        }

        // Also sync user_metadata to Supabase Auth for permanent cloud persistence
        try {
            await supabaseAdmin.auth.admin.updateUserById(user.id, {
                user_metadata: {
                    name,
                    role: effectiveAssignedRole,
                    phone,
                    age: age || '',
                    gender: gender || '',
                    bloodGroup: bloodGroup || '',
                    emergencyContact: emergencyContact || '',
                    city: city || '',
                    pincode: pincode || '',
                    state: state || '',
                    languages: finalLanguages,
                    preferredLanguage: finalPreferredLanguage,
                    referral_code: userReferralCode,
                    ...(isClinicReg ? {
                        clinicName: String(clinicName || name || '').trim(),
                        clinicAddress: normalizedClinicAddress || normalizedLocation,
                        city: normalizedCity,
                        state: effectiveState,
                        pincode: effectivePincode,
                        latitude: effectiveLatitude,
                        longitude: effectiveLongitude,
                    } : {}),
                    ...(isDoctorReg ? {
                        specialty: resolvedDocSpecialty,
                        qualification: resolvedDocQualification,
                        experienceYears: resolvedDocExp,
                        clinicName: clinicName || ''
                    } : {})
                }
            });
        } catch (_) { }

        const rtBundle = await tryMintSupabaseRealtimeTokenForUser(user, {
            dentistId: createdDentistRecord?.id || null,
            clinicId: createdClinicRecord?.id || createdDentistRecord?.clinic_id || null,
        }).catch(() => null);

        res.status(201).json({
            success: true,
            message: 'User registered successfully in Supabase PostgreSQL.',
            user: {
                id: user.id,
                name: user.name,
                email: sanitizeDisplayEmail(user.email),
                phone: user.phone,
                role: user.role,
                age: age || user.age || '',
                gender: gender || user.gender || '',
                bloodGroup: bloodGroup || user.blood_group || '',
                emergencyContact: emergencyContact || user.emergency_contact || '',
                city: user.city || '',
                state: effectiveState || user.state || '',
                district: effectiveDistrictName || '',
                districtId: effectiveDistrictId || null,
                district_id: effectiveDistrictId || null,
                districtIdentificationStatus: patientDistResolution.isVerified ? 'VERIFIED' : 'UNVERIFIED',
                pincode: user.pincode || '',
                languages: finalLanguages,
                preferredLanguage: finalPreferredLanguage,
                preferred_language: finalPreferredLanguage,
                referralCode: userReferralCode,
                profilePhoto: user.biometric_token,
                ...(isClinicReg ? {
                    clinicName: String(clinicName || name || '').trim(),
                    clinicAddress: normalizedClinicAddress || normalizedLocation,
                    city: normalizedCity,
                    state: effectiveState,
                    pincode: effectivePincode,
                    latitude: effectiveLatitude,
                    longitude: effectiveLongitude,
                } : {}),
                ...(isDoctorReg ? {
                    dentistId: createdDentistRecord?.id || user.id,
                    userId: user.id,
                    clinicId: createdDentistRecord?.clinic_id || requestedClinicId || null,
                    specialty: createdDentistRecord?.speciality || resolvedDocSpecialty,
                    specialtyId: createdDentistRecord?.specialty_id || specResolution.specialty_id || null,
                    department: createdDentistRecord?.department || specResolution.department || '',
                    qualification: createdDentistRecord?.qualifications || resolvedDocQualification,
                    experienceYears: createdDentistRecord?.experience_years || resolvedDocExp,
                    clinicName: linkedClinicName || effectiveClinicName,
                    clinicAddress: effectiveClinicAddress,
                    state: effectiveState,
                    pincode: effectivePincode,
                    latitude: effectiveLatitude,
                    longitude: effectiveLongitude,
                    licenseNumber: createdDentistRecord?.license_number || licenseNumber || '',
                    personalPhone: validatedDoctorContacts?.personal_phone || '',
                    personalPhoneCountryCode: validatedDoctorContacts?.personal_phone_country_code || '+91',
                    clinicPhone: validatedDoctorContacts?.clinic_phone || '',
                    clinicPhoneCountryCode: validatedDoctorContacts?.clinic_phone_country_code || '+91',
                    useSameContactNumber: validatedDoctorContacts?.use_same_contact_number === true,
                    hasExplicitContactConfig: true,
                    canViewPersonalPhone: true,
                    availability_status: 'Available',
                    isAvailable: true,
                    verificationStatus: VERIFICATION_STATUS.PENDING,
                    verification_status: VERIFICATION_STATUS.PENDING,
                    statusLabel: 'Pending Verification',
                    hasCertificate: Boolean(validatedRegistrationCert),
                    certificateFileName: createdDentistRecord?.certificate_file_name || validatedRegistrationCert?.fileName || ''
                } : {}),
                ...(createdClinicRecord ? {
                    clinicId: createdClinicRecord.id,
                    clinicName: createdClinicRecord.clinic_name || effectiveClinicName || user.name,
                    clinicAddress: createdClinicRecord.clinic_address || effectiveClinicAddress || normalizedLocation,
                    clinicLocation: createdClinicRecord.location || effectiveClinicAddress || normalizedLocation,
                    city: createdClinicRecord.city || normalizedCity,
                    district: createdClinicRecord.district || String(district || effectiveDistrictName || '').trim(),
                    state: createdClinicRecord.state || effectiveState,
                    pincode: createdClinicRecord.pincode || effectivePincode,
                    country: createdClinicRecord.country || String(country || 'India').trim() || 'India',
                    placeId: createdClinicRecord.placeId || createdClinicRecord.place_id || String(placeId || place_id || '').trim(),
                    place_id: createdClinicRecord.place_id || createdClinicRecord.placeId || String(placeId || place_id || '').trim(),
                    latitude: createdClinicRecord.latitude ?? effectiveLatitude,
                    longitude: createdClinicRecord.longitude ?? effectiveLongitude,
                    coverImageUrl: createdClinicRecord.coverImageUrl || createdClinicRecord.cover_image_url || '',
                    departments: Array.isArray(createdClinicRecord.departments) ? createdClinicRecord.departments : (Array.isArray(createdClinicRecord.services) ? createdClinicRecord.services : []),
                    services: Array.isArray(createdClinicRecord.services) ? createdClinicRecord.services : [],
                    departmentIds: Array.isArray(createdClinicRecord.departmentIds) ? createdClinicRecord.departmentIds : (Array.isArray(createdClinicRecord.department_ids) ? createdClinicRecord.department_ids : []),
                    verified: false,
                    verificationStatus: VERIFICATION_STATUS.PENDING,
                    verification_status: VERIFICATION_STATUS.PENDING,
                    statusLabel: 'Pending Verification',
                    hasCertificate: Boolean(validatedRegistrationCert),
                    certificateFileName: createdClinicRecord?.certificate_file_name || validatedRegistrationCert?.fileName || ''
                } : {})
            },
            accessToken,
            refreshToken,
            ...(regSessionId ? { sessionId: regSessionId, deviceSession: regDeviceSession } : {}),
            ...(rtBundle ? {
                realtimeToken: rtBundle.realtimeToken,
                realtimeTokenExpiresAt: rtBundle.realtimeTokenExpiresAt,
            } : {})
        });
    } catch (err) {
        console.error('Registration Error:', err.message);
        res.status(500).json({ success: false, message: err.message || 'Server registration error.' });
    }
};

// 2. LOGIN
exports.login = async (req, res) => {
    const { email, phone, password, otp, code, role, fcmToken } = req.body;
    try {
        const rawIdentifier = (phone || email || '').toString().trim();
        let identifier = rawIdentifier;
        if (rawIdentifier && !rawIdentifier.includes('@') && /^[+\d\s\-()]+$/.test(rawIdentifier)) {
            const digits = rawIdentifier.replace(/[^0-9]/g, '');
            if (digits.length === 12 && digits.startsWith('91')) {
                identifier = digits.substring(2);
            } else if (digits.length === 11 && digits.startsWith('0')) {
                identifier = digits.substring(1);
            } else if (digits.length > 0) {
                identifier = digits;
            }
        }
        const otpCode = (otp || code || '').toString().trim();

        if (!identifier) {
            return res.status(400).json({ success: false, message: 'Please provide your registered mobile number or email address.' });
        }

        let user = null;
        let resolvedClinicRecordFromLookup = null;
        if (identifier.includes('@')) {
            user = await User.findOne({ email: identifier.toLowerCase() });
            if (!user && identifier !== identifier.toLowerCase()) {
                user = await User.findOne({ email: identifier });
            }
        } else {
            const lookupResult = await resolveAuthenticatedAccountByPhone({
                rawPhone: rawIdentifier,
                requestedRole: role || '',
                User,
                Clinic,
                supabaseAdmin,
            });
            if (lookupResult.status === 'AMBIGUOUS') {
                return res.status(409).json({
                    success: false,
                    code: lookupResult.code,
                    message: lookupResult.message,
                });
            }
            if (lookupResult.status === 'ROLE_MISMATCH') {
                return res.status(403).json({
                    success: false,
                    code: lookupResult.code,
                    matchedRole: lookupResult.matchedRoleLabel,
                    message: lookupResult.message,
                });
            }
            if (lookupResult.status === 'PUBLIC_CONTACT_ONLY') {
                return res.status(400).json({
                    success: false,
                    code: lookupResult.code,
                    message: lookupResult.message,
                });
            }
            if (lookupResult.status === 'MATCHED') {
                user = lookupResult.user;
                resolvedClinicRecordFromLookup = lookupResult.clinicRecord || null;
            }
            if (!user) {
                user = await User.findOne({ email: identifier.toLowerCase() });
            }
        }
        if (!user) {
            return res.status(400).json({ success: false, code: 'ACCOUNT_NOT_FOUND', accountExists: false, message: 'Invalid credentials. User not registered.' });
        }

        // 1. Passwordless Mobile OTP Login Verification (if provided)
        if (otpCode.length > 0) {
            const otpTargetKey = normalizeKey(identifier) || normalizeKey(rawIdentifier) || normalizeKey(user.phone) || normalizeKey(user.email);
            let otpVerification = await verifyStoredOtp(otpTargetKey, otpCode);
            if (!otpVerification.valid && user.phone) {
                const fallbackKey = normalizeKey(user.phone);
                if (fallbackKey && fallbackKey !== otpTargetKey) {
                    otpVerification = await verifyStoredOtp(fallbackKey, otpCode);
                }
            }
            if (!otpVerification.valid) {
                return res.status(400).json({
                    success: false,
                    message: otpVerification.message || 'Invalid or expired OTP. Please request a new OTP.'
                });
            }
        } else if (password) {
            // 2. Password Login Verification (if password provided)
            const isMatch = await comparePassword(password, user.password);
            if (!isMatch) {
                return res.status(400).json({ success: false, message: 'Invalid credentials.' });
            }
        } else if (isCloudEnv()) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required: provide a verified OTP code or password.'
            });
        }
        // Direct registered mobile / email sign in permitted only in non-cloud local test/dev environments

        const userRoleStr = (user.role || '').toString().trim().toLowerCase();
        const isSubAdminUser = isSubAdminRole(userRoleStr);
        const isStrictMainAdminRole = isMainAdminRole(userRoleStr);
        const tokenMeta = parseUserTokenMeta(user);
        const effectiveStatus = getEffectiveUserStatus(user, tokenMeta);

        // Enforce active account status for both Main Admin and Sub-Admin accounts
        if ((isStrictMainAdminRole || isSubAdminUser) && !isAccountActive(user, tokenMeta)) {
            return res.status(403).json({
                success: false,
                code: 'ACCOUNT_DEACTIVATED',
                message: isSubAdminUser
                    ? 'Access Denied: Your Coordinator account has been deactivated by the Main Admin. Please contact the administrator.'
                    : 'Access Denied: Your Admin account is currently inactive or deactivated.'
            });
        }

        // Enforce Portal Role Matching and Authoritative DB-Backed Main Admin Verification
        const requestedRole = (role || '').trim().toLowerCase();
        const userRole = userRoleStr;
        const isReqSubAdmin = isSubAdminRole(requestedRole);
        const isReqAdmin = requestedRole.includes('admin') && !isReqSubAdmin;
        const isUserAdmin = isStrictMainAdminRole;

        const isPhoneIdentifier = !identifier.includes('@');
        const normalizedIdentifier = isPhoneIdentifier ? normalizeAdminPhone(identifier) : '';
        const mainAdminAuth = evaluateMainAdminAuthorization({
            user,
            normalizedPhone: normalizedIdentifier,
            isPhoneAuth: isPhoneIdentifier
        });
        const isAuthorizedAdmin = mainAdminAuth.authorized;

        if (isReqAdmin && !isSubAdminUser && !isAuthorizedAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Unauthorized Admin access: This mobile number is not authorized as Main Admin.'
            });
        }
        if (isUserAdmin && !isAuthorizedAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Unauthorized Admin access: Mobile number does not match authorized administrator.'
            });
        }

        if (role && role.trim().length > 0) {
            const isReqDentist = requestedRole.includes('dentist') || requestedRole.includes('doctor');
            const isReqPatient = requestedRole.includes('patient');
            const isReqClinic = requestedRole.includes('clinic');

            const isUserDentist = userRole.includes('dentist') || userRole.includes('doctor');
            const isUserPatient = userRole.includes('patient');
            const isUserClinic = userRole.includes('clinic');

            if ((isReqAdmin || isReqSubAdmin) && !isUserAdmin && !isSubAdminUser) {
                return res.status(403).json({ success: false, code: 'ROLE_MISMATCH', message: `Role Mismatch: Your account is registered as '${user.role}'. Cannot log into Admin Portal.` });
            }
            if (!isUserAdmin && !isSubAdminUser) {
                if (isReqClinic && !isUserClinic) {
                    return res.status(403).json({ success: false, code: 'ROLE_MISMATCH', message: `Role Mismatch: Your account is registered as '${user.role}'. Cannot log into Clinic Portal.` });
                }
                if (isReqDentist && !isUserDentist) {
                    return res.status(403).json({ success: false, code: 'ROLE_MISMATCH', message: `Role Mismatch: Your account is registered as '${user.role}'. Cannot log into Doctor Portal.` });
                }
                if (isReqPatient && !isUserPatient) {
                    return res.status(403).json({ success: false, code: 'ROLE_MISMATCH', message: `Role Mismatch: Your account is registered as '${user.role}'. Cannot log into Patient Portal.` });
                }
            }
        }

        if (fcmToken) {
            User.updateFcmToken(user.id, fcmToken).catch(() => { });
        }

        const userAge = user.age || user.patient_age || tokenMeta.age || '';
        const userGender = user.gender || tokenMeta.gender || '';
        const userBloodGroup = user.blood_group || user.bloodGroup || tokenMeta.bloodGroup || '';
        const userEmergency = user.emergency_contact || user.emergencyContact || tokenMeta.emergencyContact || '';

        let userPermissions = (Array.isArray(user.permissions) && user.permissions.length > 0)
            ? user.permissions
            : (Array.isArray(tokenMeta.permissions) ? tokenMeta.permissions : []);
        if (isSubAdminUser && (!userPermissions || userPermissions.length === 0)) {
            const { SubAdminPermission } = require('../models/Schemas');
            userPermissions = await SubAdminPermission.getPermissionsForUser(user.id);
        }

        const loginTokenBundle = await issueTokensWithOptionalDeviceSession({
            user,
            req,
            fcmToken: fcmToken || null,
        });
        if (!loginTokenBundle.ok) {
            return res.status(loginTokenBundle.status).json({
                success: false,
                code: loginTokenBundle.code,
                message: loginTokenBundle.message,
            });
        }
        const { accessToken, refreshToken, sessionId: loginSessionId, deviceSession: loginDeviceSession } = loginTokenBundle;
        if (!loginSessionId) {
            const existingTokens = Array.isArray(user.refresh_tokens) ? user.refresh_tokens : [];
            if (!existingTokens.includes(refreshToken)) existingTokens.push(refreshToken);
            User.findByIdAndUpdate(user.id, {
                refresh_tokens: existingTokens.slice(-20)
            }).catch(() => { });
        }

        const isPatientLogin = userRoleStr === 'patient';
        const patientLoginLangInfo = isPatientLogin
            ? extractPatientLanguageInfo(user, { overrideMeta: tokenMeta })
            : null;
        let userLanguages = isPatientLogin
            ? patientLoginLangInfo.languages
            : ((Array.isArray(user.languages) && user.languages.length > 0)
                ? user.languages
                : (Array.isArray(tokenMeta.languages) && tokenMeta.languages.length > 0 ? tokenMeta.languages : ['English']));
        const resolvedLoginPreferredLanguage = isPatientLogin
            ? patientLoginLangInfo.preferredLanguage
            : (Array.isArray(userLanguages) && userLanguages.length > 0 ? userLanguages.join(', ') : '');

        let doctorExtra = {};
        if (userRoleStr.includes('dentist') || userRoleStr.includes('doctor')) {
            try {
                const docRec = await Dentist.findById(user.id) || await Dentist.findOne({ user_id: user.id });
                const resolvedSpec = docRec?.speciality || docRec?.specialty || tokenMeta.specialty || '';
                const docLanguages = docRec ? extractDoctorLanguages({ ...docRec, users: user }) : userLanguages;
                userLanguages = docLanguages;
                const rawDocLat = docRec?.latitude ?? docRec?.clinics?.latitude ?? user.latitude ?? tokenMeta.latitude ?? null;
                const rawDocLng = docRec?.longitude ?? docRec?.clinics?.longitude ?? user.longitude ?? tokenMeta.longitude ?? null;
                const parsedDocLat = rawDocLat !== null && rawDocLat !== '' && Number.isFinite(Number(rawDocLat)) ? Number(rawDocLat) : null;
                const parsedDocLng = rawDocLng !== null && rawDocLng !== '' && Number.isFinite(Number(rawDocLng)) ? Number(rawDocLng) : null;
                const docContactFields = buildContactFieldsForViewer(
                    { ...(docRec || {}), users: user },
                    { canViewPersonal: true }
                );
                doctorExtra = {
                    dentistId: docRec?.id || user.id,
                    userId: user.id,
                    clinicId: docRec?.clinic_id || null,
                    specialty: resolvedSpec,
                    qualification: docRec?.qualifications || docRec?.qualification || tokenMeta.qualification || getDefaultQualificationForSpecialty(resolvedSpec),
                    experienceYears: docRec?.experience_years || docRec?.experienceYears || tokenMeta.experienceYears || 5,
                    clinicName: docRec?.clinic_name || docRec?.clinics?.clinic_name || docRec?.clinicName || tokenMeta.clinicName || '',
                    clinicAddress: docRec?.clinic_address || docRec?.clinics?.location || docRec?.clinicAddress || tokenMeta.clinicAddress || '',
                    city: docRec?.city || user.city || tokenMeta.city || '',
                    state: docRec?.state || user.state || tokenMeta.state || '',
                    pincode: docRec?.pincode || user.pincode || tokenMeta.pincode || '',
                    latitude: parsedDocLat,
                    longitude: parsedDocLng,
                    licenseNumber: docRec?.license_number || docRec?.licenseNumber || tokenMeta.licenseNumber || 'MED-LIC-REG',
                    languages: docLanguages,
                    verificationStatus: docRec?.verification_status || 'PENDING_VERIFICATION',
                    availability_status: docRec?.availability_status || 'Available',
                    isAvailable: docRec ? isDoctorRecordAvailable(docRec) : true,
                    personalPhone: docContactFields.personalPhone || '',
                    personalPhoneCountryCode: docContactFields.personalPhoneCountryCode || '+91',
                    personalPhoneFormatted: docContactFields.personalPhoneFormatted || '',
                    clinicPhone: docContactFields.clinicPhone || '',
                    clinicPhoneCountryCode: docContactFields.clinicPhoneCountryCode || '+91',
                    clinicPhoneFormatted: docContactFields.clinicPhoneFormatted || '',
                    useSameContactNumber: docContactFields.useSameContactNumber === true,
                    canViewPersonalPhone: true,
                };
            } catch (_) { }
        }

        let clinicExtra = {};
        if (userRoleStr.includes('clinic')) {
            try {
                const cName = (tokenMeta.clinicName || user.name || '').toString().trim();
                const clinicRec = resolvedClinicRecordFromLookup
                    || await Clinic.findOne({ user_id: user.id })
                    || (cName ? await Clinic.findOne({ clinic_name: cName }) : null);
                const resolvedClinicAddr = clinicRec?.clinic_address || clinicRec?.location || tokenMeta.clinicAddress || tokenMeta.location || '';
                const resolvedClinicLat = clinicRec?.latitude ?? user.latitude ?? tokenMeta.latitude ?? null;
                const resolvedClinicLng = clinicRec?.longitude ?? user.longitude ?? tokenMeta.longitude ?? null;
                const completeness = evaluateClinicProfileCompleteness(clinicRec, user, tokenMeta);
                clinicExtra = {
                    clinicId: clinicRec?.id || null,
                    clinicName: clinicRec?.clinic_name || cName,
                    clinicPhone: clinicRec?.phone || user.phone || '',
                    clinicAddress: resolvedClinicAddr,
                    clinicLocation: resolvedClinicAddr,
                    city: clinicRec?.city || user.city || tokenMeta.city || '',
                    state: clinicRec?.state || user.state || tokenMeta.state || '',
                    pincode: clinicRec?.pincode || user.pincode || tokenMeta.pincode || '',
                    latitude: resolvedClinicLat !== null && Number.isFinite(Number(resolvedClinicLat)) ? Number(resolvedClinicLat) : null,
                    longitude: resolvedClinicLng !== null && Number.isFinite(Number(resolvedClinicLng)) ? Number(resolvedClinicLng) : null,
                    coverImageUrl: clinicRec?.coverImageUrl || clinicRec?.cover_image_url || tokenMeta.coverImageUrl || '',
                    departments: Array.isArray(clinicRec?.departments) ? clinicRec.departments : (Array.isArray(clinicRec?.services) ? clinicRec.services : (Array.isArray(tokenMeta.departments) ? tokenMeta.departments : [])),
                    services: Array.isArray(clinicRec?.services) ? clinicRec.services : (Array.isArray(tokenMeta.departments) ? tokenMeta.departments : []),
                    departmentIds: Array.isArray(clinicRec?.departmentIds) ? clinicRec.departmentIds : (Array.isArray(clinicRec?.department_ids) ? clinicRec.department_ids : (Array.isArray(tokenMeta.departmentIds) ? tokenMeta.departmentIds : [])),
                    hasClinicProfile: completeness.hasClinicProfile,
                    isClinicProfileComplete: completeness.isClinicProfileComplete,
                    missingClinicProfileFields: completeness.missingClinicProfileFields,
                };
            } catch (_) { }
        }

        let subAdminExtra = {};
        if (isSubAdminUser) {
            try {
                const { SubAdminDistrict } = require('../models/Schemas');
                const assignedDistricts = await SubAdminDistrict.getDistrictsForSubAdmin(user.id);
                subAdminExtra = {
                    assignedDistricts,
                    districts: assignedDistricts,
                    districtIds: (assignedDistricts || []).map(d => d.district_id || d.id).filter(Boolean)
                };
            } catch (_) { }
        }

        const rtBundle = isSubAdminUser
            ? null
            : await tryMintSupabaseRealtimeTokenForUser(
                { ...user, permissions: userPermissions, status: effectiveStatus },
                {
                    dentistId: doctorExtra.dentistId || null,
                    clinicId: clinicExtra.clinicId || doctorExtra.clinicId || null,
                }
            ).catch(() => null);

        res.json({
            success: true,
            message: 'Login successful.',
            accessToken,
            refreshToken,
            ...(loginSessionId ? { sessionId: loginSessionId, deviceSession: loginDeviceSession } : {}),
            ...(rtBundle ? {
                realtimeToken: rtBundle.realtimeToken,
                realtimeTokenExpiresAt: rtBundle.realtimeTokenExpiresAt,
            } : {}),
            user: {
                id: user.id,
                name: user.name,
                email: sanitizeDisplayEmail(user.email),
                phone: user.phone,
                role: user.role,
                status: effectiveStatus,
                permissions: userPermissions,
                age: userAge,
                gender: userGender,
                bloodGroup: userBloodGroup,
                emergencyContact: userEmergency,
                city: user.city || tokenMeta.city || '',
                location: tokenMeta.location || user.city || tokenMeta.city || '',
                ...(tokenMeta.managerName ? { managerName: tokenMeta.managerName } : {}),
                pincode: user.pincode || tokenMeta.pincode || '',
                languages: userLanguages,
                preferredLanguage: resolvedLoginPreferredLanguage,
                preferred_language: resolvedLoginPreferredLanguage,
                profilePhoto: user.biometric_token,
                ...doctorExtra,
                ...clinicExtra,
                ...subAdminExtra
            }
        });
    } catch (err) {
        console.error('Login Error:', err.message);
        res.status(500).json({ success: false, message: 'Server login error.' });
    }
};

// 5-6. FORGOT / RESET PASSWORD live below using otpStoreService & strict OTP verification

// 7. REFRESH TOKEN
exports.refreshToken = async (req, res) => {
    const token = req.body.refreshToken || req.body.token;
    if (!token) {
        return res.status(401).json({ success: false, message: 'Refresh Token Required.' });
    }

    try {
        const decoded = /** @type {any} */ (jwt.verify(token, getRefreshSecret()));
        const user = await User.findById(decoded.id);
        if (!user) {
            return res.status(403).json({ success: false, message: 'User account not found.' });
        }

        const roleLower = (user.role || '').toString().trim().toLowerCase();
        const isSubAdmin = roleLower === 'sub-admin' || roleLower === 'subadmin' || roleLower === 'sub_admin';
        const effectiveStatus = (user.status || 'ACTIVE').toString().trim().toUpperCase();
        if (['INACTIVE', 'DEACTIVATED', 'SUSPENDED', 'BLOCKED'].includes(effectiveStatus)) {
            if (decoded && decoded.sid) {
                await deviceSessionService.revokeSession({
                    sessionId: decoded.sid,
                    userId: user.id,
                    reason: 'ACCOUNT_DEACTIVATED',
                }).catch(() => { });
            }
            return res.status(403).json({
                success: false,
                code: 'ACCOUNT_DEACTIVATED',
                message: isSubAdmin
                    ? 'Access Denied: Your Coordinator account has been deactivated by the Main Admin.'
                    : 'Access Denied: Your account has been deactivated by the Main Admin.'
            });
        }
        if (isSubAdmin && user.device_token && typeof user.device_token === 'string' && user.device_token.trim().startsWith('{')) {
            try {
                const meta = JSON.parse(user.device_token);
                if (meta.revokedBefore && decoded.iat && (decoded.iat * 1000) < Number(meta.revokedBefore)) {
                    return res.status(403).json({
                        success: false,
                        code: 'ACCOUNT_DEACTIVATED',
                        message: 'Session invalidated by administrator. Please sign in again.'
                    });
                }
            } catch (_) { }
        }

        // Multi-device session refresh with atomic compare-and-swap hash rotation
        if (decoded && decoded.sid) {
            const { accessToken, refreshToken: newRefreshToken } = generateTokens(user, { sessionId: decoded.sid });
            const rotation = await deviceSessionService.rotateSessionRefreshToken({
                sessionId: decoded.sid,
                userId: user.id,
                oldRefreshToken: token,
                newRefreshToken,
            });
            if (!rotation.ok) {
                return res.status(rotation.status).json({
                    success: false,
                    code: rotation.code,
                    message: rotation.message,
                });
            }
            const rtBundle = isSubAdmin
                ? null
                : await tryMintSupabaseRealtimeTokenForUser(user).catch(() => null);
            return res.json({
                success: true,
                accessToken,
                refreshToken: newRefreshToken,
                sessionId: decoded.sid,
                deviceSession: rotation.session,
                ...(rtBundle ? {
                    realtimeToken: rtBundle.realtimeToken,
                    realtimeTokenExpiresAt: rtBundle.realtimeTokenExpiresAt,
                } : {})
            });
        }

        // Validate and rotate legacy non-session refresh tokens against persisted user.refresh_tokens
        if (Array.isArray(user.refresh_tokens) && !user.refresh_tokens.includes(token)) {
            return res.status(403).json({
                success: false,
                code: 'REFRESH_TOKEN_REVOKED',
                message: 'Refresh token has been revoked. Please sign in again.'
            });
        }

        const { accessToken, refreshToken: newRefreshToken } = generateTokens(user);
        try {
            const existingList = Array.isArray(user.refresh_tokens) ? user.refresh_tokens : [];
            const rotatedList = existingList.filter(t => t && t !== token);
            rotatedList.push(newRefreshToken);
            // Keep most recent 20 refresh tokens per user (aligned with login/verifyOTP storage window)
            await User.findByIdAndUpdate(user.id, {
                refresh_tokens: rotatedList.slice(-20)
            });
        } catch (_) { }
        const rtBundle = isSubAdmin
            ? null
            : await tryMintSupabaseRealtimeTokenForUser(user).catch(() => null);
        res.json({
            success: true,
            accessToken,
            refreshToken: newRefreshToken,
            ...(rtBundle ? {
                realtimeToken: rtBundle.realtimeToken,
                realtimeTokenExpiresAt: rtBundle.realtimeTokenExpiresAt,
            } : {})
        });
    } catch (err) {
        res.status(403).json({ success: false, message: 'Invalid or expired refresh token.' });
    }
};

// 7b. MINT / REFRESH SHORT-LIVED SUPABASE REALTIME JWT (Authenticated via Express JWT)
exports.getRealtimeToken = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }

        const dbUser = await User.findById(req.user.id);
        if (!dbUser) {
            return res.status(404).json({ success: false, message: 'User account not found.' });
        }

        if (normalizeRealtimeAppRole(dbUser.role) === 'SUB_ADMIN') {
            return res.status(403).json({
                success: false,
                code: 'CHAT_FORBIDDEN_FOR_ROLE',
                message: 'Access Denied: Coordinators are strictly prohibited from chat and Realtime chat subscriptions.'
            });
        }

        const rtBundle = await mintSupabaseRealtimeTokenForUser(dbUser);
        return res.json({
            success: true,
            realtimeToken: rtBundle.realtimeToken,
            realtimeTokenExpiresAt: rtBundle.realtimeTokenExpiresAt,
            expiresIn: rtBundle.expiresIn,
            claims: {
                sub: rtBundle.claims.sub,
                aud: rtBundle.claims.aud,
                role: rtBundle.claims.role,
                appRole: rtBundle.claims.app_role,
                dentistId: rtBundle.claims.dentist_id,
                clinicId: rtBundle.claims.clinic_id,
            }
        });
    } catch (err) {
        const status = err.statusCode || 500;
        return res.status(status).json({
            success: false,
            ...(err.code ? { code: err.code } : {}),
            message: err.message || 'Unable to generate Supabase Realtime token.'
        });
    }
};

// 8. RESET DATABASE (Strictly blocked in cloud environments and disabled unless explicitly enabled locally)
exports.resetDatabase = async (req, res) => {
    try {
        if (isCloudEnv() || process.env.ALLOW_DANGEROUS_DB_RESET !== 'true') {
            return res.status(403).json({
                success: false,
                message: 'Database reset endpoint is disabled for security.'
            });
        }
        const { supabaseAdmin } = require('../config/supabase');
        const tables = ['chat_messages', 'medical_records', 'dentist_suggestions', 'appointments', 'patient_problem_requests', 'dentists', 'clinics', 'notifications', 'users'];
        for (const tbl of tables) {
            await supabaseAdmin.from(tbl).delete().neq('id', '00000000-0000-0000-0000-000000000000');
        }
        res.json({ success: true, message: 'All database tables reset successfully.' });
    } catch (err) {
        res.status(500).json({ success: false, message: 'Failed to reset database.' });
    }
};

// Helper: Compute truthful patient status from actual database state (NEVER hardcoded 'Active')
const computeTruthfulPatientStatus = ({ userRow, appointments = [], problemRequests = [], assignments = [] }) => {
    const rawUserStatus = String(userRow?.status || '').trim().toUpperCase();
    if (['INACTIVE', 'DEACTIVATED', 'SUSPENDED', 'BLOCKED'].includes(rawUserStatus)) {
        return rawUserStatus.charAt(0) + rawUserStatus.slice(1).toLowerCase();
    }
    const activeAppt = appointments.find((a) => {
        const s = String(a?.status || '').trim().toUpperCase();
        return ['CONFIRMED', 'ACCEPTED', 'IN_PROGRESS', 'DELAYED', 'RESCHEDULED'].includes(s);
    });
    if (activeAppt) return 'In Treatment';

    const pendingAppt = appointments.find((a) => String(a?.status || '').trim().toUpperCase() === 'PENDING');
    if (pendingAppt) return 'Appointment Pending';

    const pendingReviewReq = problemRequests.find((r) => {
        const s = String(r?.status || '').trim().toUpperCase();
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
    const completedApptTimestamps = appointments
        .filter((a) => String(a?.status || '').trim().toUpperCase() === 'COMPLETED')
        .map((a) => new Date(a?.actualEndAt || a?.actual_end_at || a?.updatedAt || a?.updated_at || a?.date || a?.createdAt || a?.created_at || 0).getTime() || 0);
    const completedReqTimestamps = problemRequests
        .filter((r) => String(r?.status || '').trim().toUpperCase() === 'COMPLETED')
        .map((r) => new Date(r?.updatedAt || r?.updated_at || r?.createdAt || r?.created_at || 0).getTime() || 0);
    const latestCompletedTs = Math.max(0, ...completedApptTimestamps, ...completedReqTimestamps);
    const hasCompleted = completedApptTimestamps.length > 0 || completedReqTimestamps.length > 0;

    const hasNewerActiveAssignedReq = problemRequests.some((r) => {
        const s = String(r?.status || '').trim().toUpperCase();
        if (TERMINAL_REQ_STATUSES.has(s)) return false;
        const isAssigned = ACTIVE_ASSIGNED_REQ_STATUSES.has(s) || Boolean(r?.suggested_dentist_id || r?.assignedDoctorId);
        if (!isAssigned) return false;
        if (!hasCompleted) return true;
        const reqTs = new Date(r?.updatedAt || r?.updated_at || r?.createdAt || r?.created_at || 0).getTime() || 0;
        return reqTs > latestCompletedTs;
    });
    if (hasNewerActiveAssignedReq) return 'Assigned';

    if (hasCompleted) return 'Completed';

    const hasAssignment = assignments.length > 0 || problemRequests.some((r) => Boolean(r?.suggested_dentist_id || r?.assignedDoctorId));
    if (hasAssignment) return 'Assigned';

    return 'Registered';
};

const parseAdminCoordinatorNotes = (rawNotes) => {
    const raw = String(rawNotes || '');
    const marker = 'COORD_META:';
    const idx = raw.indexOf(marker);
    if (idx === -1) return { cleanNote: raw.trim(), meta: {} };
    const cleanNote = raw.slice(0, idx).trim();
    try {
        const parsed = JSON.parse(raw.slice(idx + marker.length).trim());
        return { cleanNote, meta: parsed && typeof parsed === 'object' ? parsed : {} };
    } catch (_) {
        return { cleanNote, meta: {} };
    }
};

const formatDoctorDisplayName = (docObj) => {
    if (!docObj) return '';
    const raw = String(docObj.users?.name || docObj.name || '').trim();
    if (!raw) return '';
    const lower = raw.toLowerCase();
    return (lower.startsWith('dr.') || lower.startsWith('dr ')) ? raw : `Dr. ${raw}`;
};

// Helper: Build canonical enriched patient object with strict patient-only district resolution
const buildEnrichedPatientRecord = (p) => {
    const tokenMeta = parseUserTokenMeta(p);
    const pName = p.name && String(p.name).trim().length > 0
        ? String(p.name).trim()
        : (p.email ? String(p.email).split('@')[0] : 'Patient');

    const langInfo = extractPatientLanguageInfo(p, { overrideMeta: tokenMeta });
    const userLanguages = langInfo.languages;

    const distInfo = District.resolvePatientDistrictStrict(p);
    const resolvedState = distInfo.state || p.state || tokenMeta.state || '';
    const resolvedDistrictName = distInfo.districtName || '';
    const resolvedDistrictId = distInfo.districtId || null;
    const resolvedCity = p.city || tokenMeta.city || '';
    const resolvedPincode = p.pincode || tokenMeta.pincode || '';

    return {
        id: p.id,
        name: pName,
        email: p.email || '',
        phone: p.phone || '',
        role: 'Patient',
        accountStatus: p.status || null,
        status: p.status && ['INACTIVE', 'DEACTIVATED', 'SUSPENDED', 'BLOCKED'].includes(String(p.status).trim().toUpperCase())
            ? String(p.status).trim()
            : 'Registered',
        age: String(p.age || p.patient_age || tokenMeta.age || ''),
        gender: String(p.gender || tokenMeta.gender || ''),
        bloodGroup: String(p.blood_group || tokenMeta.bloodGroup || ''),
        emergencyContact: String(p.emergency_contact || tokenMeta.emergencyContact || ''),
        state: resolvedState,
        district: resolvedDistrictName,
        districtId: resolvedDistrictId,
        district_id: resolvedDistrictId,
        district_identification_status: distInfo.isVerified ? 'VERIFIED' : 'UNVERIFIED',
        districtIdentificationStatus: distInfo.isVerified ? 'VERIFIED' : 'UNVERIFIED',
        city: resolvedCity,
        pincode: resolvedPincode,
        address: p.address || p.location || tokenMeta.address || tokenMeta.location || '',
        languages: userLanguages,
        preferredLanguage: langInfo.preferredLanguage,
        preferred_language: langInfo.preferredLanguage,
        profilePhoto: p.biometric_token || tokenMeta.profilePhoto || null,
        created_at: p.created_at || null,
        updated_at: p.updated_at || null,
        registrationDate: p.created_at || null
    };
};

// 9. GET ALL PATIENTS / USERS FROM SUPABASE DB (Enforces Strict Sub-Admin District Access Control + Real Tracking Summary)
exports.getPatients = async (req, res) => {
    try {
        const callerCtx = await resolveCallerAccessContext(req);
        if (!callerCtx.user) {
            return res.status(401).json({ success: false, message: 'Authentication required to fetch patient records.' });
        }

        if (typeof District.ensureHydrated === 'function') {
            await District.ensureHydrated().catch(() => { });
        }

        // If caller is a Sub-Admin and explicitly queries another district, reject with 403
        const reqDistrictId = String(req.query.districtId || req.query.district_id || '').trim();
        const reqDistrictName = String(req.query.district || '').trim();
        if (callerCtx.isSubAdmin && (reqDistrictId || reqDistrictName) && reqDistrictName.toLowerCase() !== 'all' && reqDistrictId.toLowerCase() !== 'all') {
            let requestedIdLower = reqDistrictId.toLowerCase();
            if (!requestedIdLower && reqDistrictName) {
                const resolvedFilter = District.resolveDistrictFromLocation({ district: reqDistrictName });
                requestedIdLower = resolvedFilter?.districtId ? String(resolvedFilter.districtId).toLowerCase() : '__unmatched__';
            }
            if (!callerCtx.assignedDistrictIds.has(requestedIdLower)) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    message: 'Access Denied: You cannot view or search patients outside your assigned district.'
                });
            }
        }

        // Fetch admin & non-patient emails to strictly exclude non-patient accounts from patient list
        const adminUsers = await User.find({ role: { $in: ['Admin', 'ADMIN', 'Sub-Admin', 'SUB_ADMIN'] } });
        const adminEmails = new Set(adminUsers.map(u => (u.email || '').trim().toLowerCase()).filter(Boolean));

        const dbPatients = await User.find({ role: 'Patient' });
        const patientMap = new Map();

        const seenEmails = new Set();
        const seenPhones = new Set();
        const nonPatientUsers = await User.find({ role: { $in: ['Admin', 'ADMIN', 'Sub-Admin', 'SUB_ADMIN', 'Dentist', 'Doctor', 'DOCTOR', 'Clinic'] } }).catch(() => []);
        const nonPatientEmails = new Set(nonPatientUsers.map(u => (u.email || '').trim().toLowerCase()).filter(Boolean));
        const normalizePhone10 = (raw) => {
            const digits = (raw || '').toString().replace(/\D/g, '');
            return digits.length >= 10 ? digits.slice(-10) : digits;
        };

        const { isRecordDeleted } = require('../utils/accountStatusHelper');
        for (const p of dbPatients) {
            if (!p || isRecordDeleted(p)) continue;
            const pEmail = (p.email || '').trim().toLowerCase();
            const pPhone10 = normalizePhone10(p.phone);
            if (adminEmails.has(pEmail) || nonPatientEmails.has(pEmail) || (p.role && p.role.toLowerCase().includes('admin'))) {
                continue;
            }
            if (patientMap.has(p.id)) continue;
            if (pEmail && seenEmails.has(pEmail)) continue;
            if (pPhone10.length >= 10 && seenPhones.has(pPhone10)) continue;

            const enriched = buildEnrichedPatientRecord(p);

            // STRICT SUB-ADMIN DISTRICT ACCESS ENFORCEMENT:
            // - Uses ONLY the patient's verified districtId (never doctor/clinic district)
            // - Rejects patients with missing/invalid/unverified district
            if (callerCtx.isSubAdmin) {
                const check = SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, p);
                if (!check.allowed) {
                    continue;
                }
            }

            if (pEmail) seenEmails.add(pEmail);
            if (pPhone10.length >= 10) seenPhones.add(pPhone10);
            patientMap.set(p.id, enriched);
        }

        let resultList = Array.from(patientMap.values());

        // Batch-hydrate real patient tracking metadata (assigned doctor, latest appointment status, truthful patient status)
        try {
            const [allAppts, allReqs, allAssignments, allDocs] = await Promise.all([
                Appointment.find({}).catch(() => []),
                PatientProblemRequest.find({}).catch(() => []),
                PatientAssignmentHistory.getHistory({}).catch(() => []),
                Dentist.find({}).catch(() => [])
            ]);

            const docById = new Map();
            for (const d of (allDocs || [])) {
                if (d?.id) docById.set(String(d.id).trim(), d);
                if (d?.user_id) docById.set(String(d.user_id).trim(), d);
            }

            const apptsByPatient = new Map();
            for (const a of (allAppts || [])) {
                const pid = String(a?.patient_id || '').trim();
                if (!pid) continue;
                if (!apptsByPatient.has(pid)) apptsByPatient.set(pid, []);
                apptsByPatient.get(pid).push(a);
            }

            const reqsByPatient = new Map();
            for (const r of (allReqs || [])) {
                const pid = String(r?.patient_id || '').trim();
                if (!pid) continue;
                if (!reqsByPatient.has(pid)) reqsByPatient.set(pid, []);
                reqsByPatient.get(pid).push(r);
            }

            const assignByPatient = new Map();
            for (const h of (allAssignments || [])) {
                const pid = String(h?.patient_id || '').trim();
                if (!pid) continue;
                if (!assignByPatient.has(pid)) assignByPatient.set(pid, []);
                assignByPatient.get(pid).push(h);
            }

            resultList = resultList.map((pat) => {
                const pid = String(pat.id || '').trim();
                const pAppts = (apptsByPatient.get(pid) || []).sort((a, b) =>
                    (new Date(b.date || b.created_at || 0).getTime() || 0) - (new Date(a.date || a.created_at || 0).getTime() || 0)
                );
                const pReqs = (reqsByPatient.get(pid) || []).sort((a, b) =>
                    (new Date(b.created_at || 0).getTime() || 0) - (new Date(a.created_at || 0).getTime() || 0)
                );
                const pAssign = (assignByPatient.get(pid) || []).sort((a, b) =>
                    (new Date(b.created_at || 0).getTime() || 0) - (new Date(a.created_at || 0).getTime() || 0)
                );

                const latestAssign = pAssign[0] || null;
                const latestAssignedReq = pReqs.find((r) => r?.suggested_dentist_id) || null;
                const latestAppt = pAppts[0] || null;

                const assignedDoctorId = String(
                    latestAssign?.doctor_id ||
                    latestAssignedReq?.suggested_dentist_id ||
                    latestAppt?.dentist_id ||
                    ''
                ).trim() || null;

                const assignedDocObj = assignedDoctorId ? (docById.get(assignedDoctorId) || null) : null;
                const assignedDoctorName = assignedDocObj
                    ? formatDoctorDisplayName(assignedDocObj)
                    : (latestAppt?.dentist ? formatDoctorDisplayName(latestAppt.dentist) : '');
                const assignedDoctorSpecialty = assignedDocObj
                    ? String(assignedDocObj.speciality || assignedDocObj.specialty || '').trim()
                    : '';

                const computedStatus = computeTruthfulPatientStatus({
                    userRow: { status: pat.accountStatus },
                    appointments: pAppts,
                    problemRequests: pReqs,
                    assignments: pAssign
                });

                const activityTimestamps = [
                    pat.created_at ? { ts: new Date(pat.created_at).getTime() || 0, label: 'Registered' } : null,
                    latestAppt ? { ts: new Date(latestAppt.updated_at || latestAppt.created_at || latestAppt.date || 0).getTime() || 0, label: `Appointment (${latestAppt.status || 'PENDING'})` } : null,
                    pReqs[0] ? { ts: new Date(pReqs[0].updated_at || pReqs[0].created_at || 0).getTime() || 0, label: `Consultation Request (${pReqs[0].status || 'PENDING'})` } : null,
                    latestAssign ? { ts: new Date(latestAssign.created_at || 0).getTime() || 0, label: `Doctor Assigned${assignedDoctorName ? `: ${assignedDoctorName}` : ''}` } : null
                ].filter(Boolean).sort((a, b) => b.ts - a.ts);

                return {
                    ...pat,
                    status: computedStatus,
                    assignedDoctorId,
                    assignedDoctorName,
                    assignedDoctorSpecialty,
                    isAssigned: Boolean(assignedDoctorId),
                    latestAppointmentStatus: latestAppt ? String(latestAppt.status || 'PENDING').trim() : null,
                    latestAppointmentDate: latestAppt ? (latestAppt.date || latestAppt.created_at || null) : null,
                    totalAppointments: pAppts.length,
                    totalRequests: pReqs.length,
                    latestActivityAt: activityTimestamps[0]?.ts ? new Date(activityTimestamps[0].ts).toISOString() : (pat.created_at || null),
                    latestActivitySummary: activityTimestamps[0]?.label || 'Registered'
                };
            });
        } catch (enrichErr) {
            console.warn('⚠️ Patient tracking summary hydration notice:', enrichErr.message);
        }

        // Apply State filter (Main Admin & Sub-Admin)
        const stateFilter = String(req.query.state || '').trim().toLowerCase();
        if (stateFilter && stateFilter !== 'all') {
            resultList = resultList.filter(p => String(p.state || '').trim().toLowerCase() === stateFilter);
        }

        // Apply City / Location filter
        const locationFilter = String(req.query.location || req.query.city || '').trim().toLowerCase();
        if (locationFilter && locationFilter !== 'all') {
            resultList = resultList.filter(p =>
                String(p.city || '').toLowerCase().includes(locationFilter) ||
                String(p.address || '').toLowerCase().includes(locationFilter) ||
                String(p.district || '').toLowerCase().includes(locationFilter) ||
                String(p.pincode || '').toLowerCase().includes(locationFilter)
            );
        }

        // Apply District filter (Main Admin & Sub-Admin)
        if ((reqDistrictId && reqDistrictId.toLowerCase() !== 'all') || (reqDistrictName && reqDistrictName.toLowerCase() !== 'all')) {
            const targetIdLower = reqDistrictId.toLowerCase();
            const targetNameLower = reqDistrictName.toLowerCase();
            if (targetNameLower === 'unverified' || targetIdLower === 'unverified') {
                resultList = resultList.filter(p => !p.districtId);
            } else {
                const resolvedFilter = District.resolveDistrictFromLocation({
                    districtId: reqDistrictId,
                    district: reqDistrictName
                });
                const canonicalIdLower = resolvedFilter?.districtId ? String(resolvedFilter.districtId).toLowerCase() : '';
                const canonicalNameLower = (resolvedFilter?.districtName || resolvedFilter?.district || targetNameLower || '').toLowerCase();
                resultList = resultList.filter(p => {
                    const pId = String(p.districtId || '').toLowerCase();
                    if (targetIdLower && pId && pId === targetIdLower) return true;
                    if (canonicalIdLower && pId && pId === canonicalIdLower) return true;
                    if (canonicalNameLower && String(p.district || '').toLowerCase() === canonicalNameLower) return true;
                    return false;
                });
            }
        }

        // Apply Registration Date Range filters (?registeredFrom=YYYY-MM-DD&registeredTo=YYYY-MM-DD)
        const registeredFrom = String(req.query.registeredFrom || req.query.fromDate || '').trim();
        const registeredTo = String(req.query.registeredTo || req.query.toDate || '').trim();
        if (registeredFrom) {
            const fromMs = new Date(`${registeredFrom.slice(0, 10)}T00:00:00.000Z`).getTime();
            if (!Number.isNaN(fromMs)) {
                resultList = resultList.filter(p => {
                    const t = new Date(p.created_at || 0).getTime();
                    return Number.isFinite(t) && t >= fromMs;
                });
            }
        }
        if (registeredTo) {
            const toMs = new Date(`${registeredTo.slice(0, 10)}T23:59:59.999Z`).getTime();
            if (!Number.isNaN(toMs)) {
                resultList = resultList.filter(p => {
                    const t = new Date(p.created_at || 0).getTime();
                    return Number.isFinite(t) && t <= toMs;
                });
            }
        }

        // Apply Patient Status filter
        const statusFilter = String(req.query.status || '').trim().toLowerCase();
        if (statusFilter && statusFilter !== 'all') {
            resultList = resultList.filter(p => String(p.status || '').trim().toLowerCase() === statusFilter);
        }

        // Apply Assigned Doctor filter
        const doctorFilter = String(req.query.assignedDoctorId || req.query.doctorId || '').trim().toLowerCase();
        if (doctorFilter && doctorFilter !== 'all') {
            resultList = resultList.filter(p =>
                String(p.assignedDoctorId || '').trim().toLowerCase() === doctorFilter ||
                String(p.assignedDoctorName || '').trim().toLowerCase().includes(doctorFilter)
            );
        }

        // Apply Assignment Status filter (assigned / unassigned)
        const assignmentStatusFilter = String(req.query.assignmentStatus || '').trim().toLowerCase();
        if (assignmentStatusFilter === 'assigned') {
            resultList = resultList.filter(p => Boolean(p.isAssigned));
        } else if (assignmentStatusFilter === 'unassigned') {
            resultList = resultList.filter(p => !p.isAssigned);
        }

        // Apply Search filter (?search= or ?q=) AFTER district restriction (includes Patient ID)
        const searchQuery = String(req.query.search || req.query.q || '').trim().toLowerCase();
        if (searchQuery) {
            resultList = resultList.filter(p =>
                String(p.id || '').toLowerCase().includes(searchQuery) ||
                String(p.name || '').toLowerCase().includes(searchQuery) ||
                String(p.phone || '').toLowerCase().includes(searchQuery) ||
                String(p.email || '').toLowerCase().includes(searchQuery) ||
                String(p.city || '').toLowerCase().includes(searchQuery) ||
                String(p.district || '').toLowerCase().includes(searchQuery) ||
                String(p.state || '').toLowerCase().includes(searchQuery) ||
                String(p.pincode || '').toLowerCase().includes(searchQuery) ||
                String(p.assignedDoctorName || '').toLowerCase().includes(searchQuery)
            );
        }

        // Sort newest first by created_at
        resultList.sort((a, b) => {
            const tA = new Date(a.created_at || 0).getTime() || 0;
            const tB = new Date(b.created_at || 0).getTime() || 0;
            return tB - tA;
        });

        const pageParams = parsePaginationParams(req.query, { defaultLimit: 50 });
        const { items: rawPagedPatients, pagination } = paginateArray(resultList, pageParams);
        const pagedPatients = rawPagedPatients.map(stripSensitiveDirectoryFields);

        res.json({
            success: true,
            count: pagedPatients.length,
            totalCount: pagination.total,
            pagination,
            patients: pagedPatients
        });
    } catch (err) {
        console.error('Get Patients Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch patients.' });
    }
};

// 9b. GET SINGLE PATIENT DETAILS BY ID (Enforces Strict Sub-Admin District Access Control)
exports.getPatientById = async (req, res) => {
    const { id } = req.params;
    try {
        const callerCtx = await resolveCallerAccessContext(req);
        if (!callerCtx.user && isCloudEnv()) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }

        const target = await User.findById(id);
        if (!target) {
            return res.status(404).json({ success: false, message: 'Patient record not found.' });
        }

        const targetRoleLower = String(target.role || 'Patient').trim().toLowerCase();
        if (targetRoleLower !== 'patient') {
            return res.status(404).json({ success: false, message: 'Patient record not found.' });
        }

        if (callerCtx.roleLower === 'patient' && callerCtx.userId && String(callerCtx.userId) !== String(target.id)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: You can only view your own patient profile.'
            });
        }

        if (callerCtx.roleLower === 'doctor' || callerCtx.roleLower === 'dentist') {
            const { isPatientAuthorizedForDoctor } = require('../utils/doctorPatientAccessHelper');
            const authCheck = await isPatientAuthorizedForDoctor(callerCtx.userId, { patientId: target.id });
            if (!authCheck.authorized) {
                return res.status(403).json({
                    success: false,
                    code: 'DOCTOR_PATIENT_ACCESS_DENIED',
                    message: 'Access Denied: You can only view patient records associated with your practice.'
                });
            }
        }

        if (callerCtx.isSubAdmin) {
            const check = SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, target);
            if (!check.allowed) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    reason: check.reason,
                    message: check.reason === 'PATIENT_DISTRICT_UNVERIFIED'
                        ? 'Access Denied: This patient record has missing or unverified district information and cannot be accessed by a Coordinator until verified by Main Admin.'
                        : 'Access Denied: You do not have permission to access patient records outside your assigned district.'
                });
            }
        }

        const enriched = buildEnrichedPatientRecord(target);
        return res.json({
            success: true,
            patient: enriched
        });
    } catch (err) {
        console.error('Get Patient By ID Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to retrieve patient details.' });
    }
};

// 9b-1. ADMIN / AUTHORIZED SUB-ADMIN: COMPLETE PER-PATIENT TRACKING BUNDLE (7 SECTIONS, 100% REAL DB DATA)
exports.getAdminPatientTracking = async (req, res) => {
    const { id } = req.params;
    try {
        const callerCtx = await resolveCallerAccessContext(req);
        if (!callerCtx.user) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }
        if (!callerCtx.isMainAdmin && !callerCtx.isSubAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only authorized Administrators or Coordinators can access Admin Patient Tracking.'
            });
        }

        const target = await User.findById(id);
        if (!target) {
            return res.status(404).json({ success: false, message: 'Patient record not found.' });
        }
        const targetRoleLower = String(target.role || 'Patient').trim().toLowerCase();
        if (targetRoleLower !== 'patient') {
            return res.status(404).json({ success: false, message: 'Patient record not found.' });
        }

        if (callerCtx.isSubAdmin) {
            const check = SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, target);
            if (!check.allowed) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    reason: check.reason,
                    message: check.reason === 'PATIENT_DISTRICT_UNVERIFIED'
                        ? 'Access Denied: This patient record has unverified district information and cannot be accessed by a Coordinator.'
                        : 'Access Denied: You do not have permission to track patients outside your assigned district.'
                });
            }
        }

        const { enrichAppointmentRecord } = require('./appointmentController');
        const { formatRecord } = require('./recordController');

        const patientKeys = new Set([String(target.id).trim()]);
        if (target.email) patientKeys.add(String(target.email).trim().toLowerCase());
        const targetPhone10 = canonicalPhone10 ? canonicalPhone10(target.phone || '') : String(target.phone || '').replace(/\D/g, '').slice(-10);

        const [rawAppts, rawReqs, rawRefs, rawRecords, rawAssignments, allDoctors, allClinics] = await Promise.all([
            Appointment.find({ patient_id: { $in: [target.id, target.email, target.name].filter(Boolean) } }).catch(() => []),
            PatientProblemRequest.find({ patient_id: { $in: [target.id, target.email, target.name].filter(Boolean) } }).catch(() => []),
            Referral.find({}).catch(() => []),
            MedicalRecord.find({ patient_id: target.id }).catch(() => []),
            PatientAssignmentHistory.getHistory({ patientId: target.id }).catch(() => []),
            Dentist.find({}).catch(() => []),
            Clinic.find({}).catch(() => [])
        ]);

        const docMap = new Map();
        for (const d of (allDoctors || [])) {
            if (d?.id) docMap.set(String(d.id).trim(), d);
            if (d?.user_id) docMap.set(String(d.user_id).trim(), d);
        }
        const clinicMap = new Map();
        for (const c of (allClinics || [])) {
            if (c?.id) clinicMap.set(String(c.id).trim(), c);
            if (c?.user_id) clinicMap.set(String(c.user_id).trim(), c);
        }

        // B. Appointments (deduplicated & sorted newest first)
        const seenApptIds = new Set();
        const appointments = [];
        for (const a of (rawAppts || [])) {
            const aid = String(a?.id || '').trim();
            if (aid && seenApptIds.has(aid)) continue;
            if (aid) seenApptIds.add(aid);
            const enriched = enrichAppointmentRecord(a, { includeFees: callerCtx.isMainAdmin });
            const docObj = a?.dentist_id ? docMap.get(String(a.dentist_id).trim()) : null;
            const clinicObj = enriched.clinic_id ? clinicMap.get(String(enriched.clinic_id).trim()) : (docObj?.clinic_id ? clinicMap.get(String(docObj.clinic_id).trim()) : null);
            appointments.push({
                id: enriched.id || a.id,
                date: enriched.date || a.date || a.created_at,
                timeSlot: enriched.time_slot || a.time_slot || '',
                doctorId: enriched.dentist_id || a.dentist_id || null,
                doctorName: enriched.dentist_name || formatDoctorDisplayName(docObj) || 'Assigned Doctor',
                doctorSpecialty: enriched.doctor_specialty || docObj?.speciality || docObj?.specialty || '',
                clinicId: enriched.clinic_id || clinicObj?.id || null,
                clinicName: enriched.clinic_name || clinicObj?.clinic_name || clinicObj?.name || '',
                consultationType: enriched.consultation_type || enriched.consultationType || 'In-Person',
                treatment: enriched.treatment || a.treatment || 'Consultation',
                status: String(enriched.status || a.status || 'PENDING').trim().toUpperCase(),
                isCompleted: String(enriched.status || a.status || '').trim().toUpperCase() === 'COMPLETED',
                isRescheduled: String(enriched.status || a.status || '').trim().toUpperCase() === 'RESCHEDULED' || Boolean(enriched.rescheduled_at),
                isCancelled: ['CANCELLED', 'CANCELED', 'REJECTED'].includes(String(enriched.status || a.status || '').trim().toUpperCase()),
                actualStartAt: enriched.actual_start_at || a.actual_start_at || null,
                actualEndAt: enriched.actual_end_at || a.actual_end_at || null,
                cancelledAt: enriched.cancelled_at || null,
                createdAt: a.created_at || null,
                updatedAt: a.updated_at || null
            });
        }
        appointments.sort((a, b) => (new Date(b.date || b.createdAt || 0).getTime() || 0) - (new Date(a.date || a.createdAt || 0).getTime() || 0));

        // C. Referrals (Sent & Received)
        const apptById = new Map(appointments.map(a => [String(a.id), a]));
        const sentReferrals = [];
        const receivedReferrals = [];
        for (const r of (rawRefs || [])) {
            const refReferrerId = String(r?.referrer_patient_id || r?.referrer_id || '').trim();
            const refReferredId = String(r?.referred_patient_id || r?.referred_user_id || '').trim();
            const refReferredPhone10 = canonicalPhone10 ? canonicalPhone10(r?.referred_patient_mobile || '') : String(r?.referred_patient_mobile || '').replace(/\D/g, '').slice(-10);
            const isSent = refReferrerId && (refReferrerId === String(target.id).trim());
            const isReceived = (refReferredId && refReferredId === String(target.id).trim()) ||
                (targetPhone10.length >= 10 && refReferredPhone10 === targetPhone10 && !isSent);
            if (!isSent && !isReceived) continue;

            const destDoc = r?.doctor_id ? docMap.get(String(r.doctor_id).trim()) : (r?.assigned_doctor_id ? docMap.get(String(r.assigned_doctor_id).trim()) : null);
            const destClinic = r?.clinic_id ? clinicMap.get(String(r.clinic_id).trim()) : null;
            const relatedAppt = r?.appointment_id ? (apptById.get(String(r.appointment_id)) || null) : null;
            const item = {
                id: r.id,
                direction: isSent ? 'SENT' : 'RECEIVED',
                referrerName: r.referrer_patient_name || r.referrer_name || 'Unknown',
                referrerRole: r.referrer_role || 'Patient',
                referredPatientName: r.referred_patient_name || '',
                referredPatientMobile: r.referred_patient_mobile || '',
                destinationDoctorId: r.doctor_id || r.assigned_doctor_id || null,
                destinationDoctorName: r.doctor_name || formatDoctorDisplayName(destDoc) || '',
                destinationClinicId: r.clinic_id || null,
                destinationClinicName: r.clinic_name || destClinic?.clinic_name || destClinic?.name || '',
                status: String(r.status || 'PENDING').trim().toUpperCase(),
                notes: r.chief_complaint || r.notes || '',
                appointmentId: r.appointment_id || null,
                relatedAppointmentStatus: relatedAppt?.status || null,
                createdAt: r.created_at || null,
                updatedAt: r.updated_at || null
            };
            if (isSent) sentReferrals.push(item);
            if (isReceived) receivedReferrals.push(item);
        }
        sentReferrals.sort((a, b) => (new Date(b.createdAt || 0).getTime() || 0) - (new Date(a.createdAt || 0).getTime() || 0));
        receivedReferrals.sort((a, b) => (new Date(b.createdAt || 0).getTime() || 0) - (new Date(a.createdAt || 0).getTime() || 0));

        // D. Prescriptions & Medical Records
        const records = (rawRecords || []).map((rec) => {
            const f = formatRecord(rec);
            const docObj = f.dentistId ? docMap.get(String(f.dentistId).trim()) : null;
            return {
                ...f,
                doctorName: f.doctorName || formatDoctorDisplayName(docObj) || '',
                doctorSpecialty: f.specialty || docObj?.speciality || docObj?.specialty || '',
                accessUrl: `/api/v1/records/${f.id}/access`
            };
        }).sort((a, b) => (new Date(b.uploadedAt || b.date || 0).getTime() || 0) - (new Date(a.uploadedAt || a.date || 0).getTime() || 0));

        // E. Consultation History (Symptom Submissions + Completed Doctor Consultation Records)
        const problemRequests = (rawReqs || []).map((reqRow) => {
            const { cleanNote, meta } = parseAdminCoordinatorNotes(reqRow.admin_notes);
            const assignedDoc = reqRow.suggested_dentist_id ? docMap.get(String(reqRow.suggested_dentist_id).trim()) : null;
            return {
                id: reqRow.id,
                problemCategory: reqRow.problem_category || 'General Consultation',
                problemDescription: reqRow.problem_description || '',
                symptoms: reqRow.symptoms || '',
                specialty: reqRow.specialty || meta.specialty || '',
                status: String(reqRow.status || 'PENDING_ADMIN_REVIEW').trim(),
                adminReviewStatus: String(reqRow.status || 'PENDING_ADMIN_REVIEW').trim(),
                adminNotes: cleanNote,
                coordinatorStatus: meta.coordinatorStatus || null,
                assignedCoordinatorName: meta.assignedCoordinatorName || null,
                assignedDoctorId: reqRow.suggested_dentist_id || null,
                assignedDoctorName: formatDoctorDisplayName(assignedDoc) || '',
                attachments: Array.isArray(reqRow.attachments) ? reqRow.attachments : [],
                createdAt: reqRow.created_at || null,
                updatedAt: reqRow.updated_at || null
            };
        }).sort((a, b) => (new Date(b.createdAt || 0).getTime() || 0) - (new Date(a.createdAt || 0).getTime() || 0));

        const consultationRecords = records.filter(r =>
            r.recordSource === 'doctor_issued' || r.type === 'consultation' || r.type === 'prescription'
        ).map(r => ({
            id: r.id,
            appointmentId: r.appointmentId,
            doctorId: r.dentistId,
            doctorName: r.doctorName,
            specialty: r.doctorSpecialty || r.specialty,
            clinicName: r.clinicName,
            diagnosis: r.diagnosis,
            symptoms: r.symptoms,
            treatment: r.treatment || r.treatmentPlan || r.description,
            followUpDate: r.followUpDate || null,
            prescriptionsCount: Array.isArray(r.items) ? r.items.length : 0,
            prescriptions: Array.isArray(r.items) ? r.items : [],
            attachments: Array.isArray(r.attachments) ? r.attachments : [],
            date: r.date || r.uploadedAt
        }));

        // F. Assignment History (persisted in patient_assignment_history)
        const sortedAssignmentsAsc = [...(rawAssignments || [])].sort((a, b) =>
            (new Date(a.created_at || 0).getTime() || 0) - (new Date(b.created_at || 0).getTime() || 0)
        );
        const assignmentById = new Map(sortedAssignmentsAsc.map(h => [String(h.id), h]));
        const assignmentHistory = sortedAssignmentsAsc.map((h, idx) => {
            const docObj = h.doctor_id ? docMap.get(String(h.doctor_id).trim()) : null;
            const prevRec = h.previous_assignment_id
                ? assignmentById.get(String(h.previous_assignment_id))
                : (idx > 0 ? sortedAssignmentsAsc[idx - 1] : null);
            const prevDocObj = prevRec?.doctor_id ? docMap.get(String(prevRec.doctor_id).trim()) : null;
            return {
                id: h.id,
                patientId: h.patient_id,
                doctorId: h.doctor_id,
                doctorName: formatDoctorDisplayName(docObj) || 'Assigned Doctor',
                doctorSpecialty: docObj?.speciality || docObj?.specialty || '',
                previousDoctorId: prevRec?.doctor_id || null,
                previousDoctorName: prevDocObj ? formatDoctorDisplayName(prevDocObj) : null,
                assignedByUserId: h.assigned_by_user_id || null,
                assignedByName: h.assigned_by_name || 'System',
                assignedByRole: h.assigned_by_role || 'MAIN_ADMIN',
                assignmentSource: h.assignment_source || 'MAIN_ADMIN_ASSIGNMENT',
                districtName: h.district_name || '',
                reason: h.assignment_reason || '',
                status: h.status || 'ASSIGNED',
                createdAt: h.created_at || null
            };
        }).reverse();

        // A. Overview
        const basePatient = buildEnrichedPatientRecord(target);
        const latestAssign = assignmentHistory[0] || null;
        const latestAssignedReq = problemRequests.find(r => r.assignedDoctorId) || null;
        const latestAppt = appointments[0] || null;
        const activeDoctorId = latestAssign?.doctorId || latestAssignedReq?.assignedDoctorId || latestAppt?.doctorId || null;
        const activeDocObj = activeDoctorId ? docMap.get(String(activeDoctorId).trim()) : null;
        const assignedDoctor = activeDoctorId ? {
            id: activeDoctorId,
            name: formatDoctorDisplayName(activeDocObj) || latestAssign?.doctorName || latestAppt?.doctorName || 'Assigned Doctor',
            specialty: activeDocObj?.speciality || activeDocObj?.specialty || latestAssign?.doctorSpecialty || '',
            qualification: activeDocObj?.qualifications || activeDocObj?.qualification || '',
            experienceYears: activeDocObj?.experience_years || 0,
            clinicName: activeDocObj?.clinics?.clinic_name || activeDocObj?.clinics?.name || latestAppt?.clinicName || ''
        } : null;

        const computedStatus = computeTruthfulPatientStatus({
            userRow: target,
            appointments,
            problemRequests,
            assignments: assignmentHistory
        });

        // G. Chronological Patient Activity Timeline (strictly real persisted records only — NEVER fabricated)
        const timeline = [];
        if (target.created_at) {
            timeline.push({
                type: 'REGISTRATION',
                title: 'Patient Registered',
                description: `${basePatient.name} registered on GS Health${basePatient.city ? ` (${basePatient.city})` : ''}.`,
                actor: basePatient.name,
                timestamp: target.created_at
            });
        }
        if (target.updated_at && target.created_at && new Date(target.updated_at).getTime() > new Date(target.created_at).getTime() + 60000) {
            timeline.push({
                type: 'PROFILE_UPDATE',
                title: 'Profile Updated',
                description: 'Patient profile details were updated.',
                actor: basePatient.name,
                timestamp: target.updated_at
            });
        }
        for (const reqItem of problemRequests) {
            if (reqItem.createdAt) {
                timeline.push({
                    type: 'SYMPTOM_SUBMISSION',
                    title: `Symptom / Inquiry Submitted: ${reqItem.problemCategory}`,
                    description: reqItem.problemDescription || reqItem.symptoms || 'Patient submitted a health concern.',
                    actor: basePatient.name,
                    status: reqItem.status,
                    timestamp: reqItem.createdAt
                });
            }
            const upperReqStatus = String(reqItem.status || '').toUpperCase();
            if (reqItem.updatedAt && reqItem.createdAt && new Date(reqItem.updatedAt).getTime() > new Date(reqItem.createdAt).getTime() + 1000) {
                if (['ADMIN_REVIEWED', 'DENTIST_SUGGESTED', 'DENTIST_ASSIGNED', 'DENTIST_ACCEPTED', 'COMPLETED'].includes(upperReqStatus) || reqItem.coordinatorStatus) {
                    timeline.push({
                        type: 'ADMIN_REVIEW',
                        title: reqItem.coordinatorStatus ? `Coordinator / Admin Update (${reqItem.coordinatorStatus})` : `Admin Review (${reqItem.status})`,
                        description: reqItem.adminNotes || `Request status updated to ${reqItem.status}.`,
                        actor: reqItem.assignedCoordinatorName || 'Admin / Coordinator',
                        status: reqItem.status,
                        timestamp: reqItem.updatedAt
                    });
                }
            }
        }
        for (const asgn of assignmentHistory) {
            if (asgn.createdAt) {
                timeline.push({
                    type: asgn.previousDoctorName ? 'DOCTOR_REASSIGNMENT' : 'DOCTOR_ASSIGNMENT',
                    title: asgn.previousDoctorName
                        ? `Doctor Reassigned: ${asgn.previousDoctorName} → ${asgn.doctorName}`
                        : `Doctor Assigned: ${asgn.doctorName}`,
                    description: asgn.reason || `Assigned via ${asgn.assignmentSource}.`,
                    actor: `${asgn.assignedByName} (${asgn.assignedByRole})`,
                    status: asgn.status,
                    timestamp: asgn.createdAt
                });
            }
        }
        for (const appt of appointments) {
            if (appt.createdAt || appt.date) {
                timeline.push({
                    type: 'APPOINTMENT_BOOKED',
                    title: `Appointment Booked with ${appt.doctorName}`,
                    description: `${appt.consultationType} • ${appt.treatment} (${appt.timeSlot || 'Scheduled'})`,
                    actor: basePatient.name,
                    status: appt.status,
                    timestamp: appt.createdAt || appt.date
                });
            }
            if (appt.isCompleted && (appt.actualEndAt || appt.updatedAt)) {
                timeline.push({
                    type: 'CONSULTATION_COMPLETED',
                    title: `Consultation Completed with ${appt.doctorName}`,
                    description: `${appt.treatment}${appt.clinicName ? ` at ${appt.clinicName}` : ''}`,
                    actor: appt.doctorName,
                    status: 'COMPLETED',
                    timestamp: appt.actualEndAt || appt.updatedAt
                });
            } else if (appt.isCancelled && (appt.cancelledAt || appt.updatedAt)) {
                timeline.push({
                    type: 'APPOINTMENT_CANCELLED',
                    title: `Appointment ${appt.status} (${appt.doctorName})`,
                    description: `${appt.treatment} on ${(appt.date || '').toString().slice(0, 10)}`,
                    actor: 'System',
                    status: appt.status,
                    timestamp: appt.cancelledAt || appt.updatedAt
                });
            }
        }
        for (const ref of [...sentReferrals, ...receivedReferrals]) {
            if (ref.createdAt) {
                timeline.push({
                    type: 'REFERRAL_CREATED',
                    title: ref.direction === 'SENT'
                        ? `Referral Sent to ${ref.destinationDoctorName || ref.destinationClinicName || 'Specialist'}`
                        : `Referral Received from ${ref.referrerName}`,
                    description: ref.notes || `Status: ${ref.status}`,
                    actor: ref.referrerName,
                    status: ref.status,
                    timestamp: ref.createdAt
                });
            }
            if (ref.updatedAt && ref.createdAt && new Date(ref.updatedAt).getTime() > new Date(ref.createdAt).getTime() + 1000) {
                timeline.push({
                    type: 'REFERRAL_UPDATED',
                    title: `Referral Status Updated: ${ref.status}`,
                    description: `${ref.destinationDoctorName || ref.destinationClinicName || 'Referral'} marked ${ref.status}.`,
                    actor: ref.destinationDoctorName || 'Clinic / Doctor',
                    status: ref.status,
                    timestamp: ref.updatedAt
                });
            }
        }
        for (const rec of records) {
            if (rec.uploadedAt || rec.date) {
                const isRx = rec.type === 'prescription' || rec.category === 'Prescription';
                timeline.push({
                    type: isRx ? 'PRESCRIPTION_CREATED' : 'MEDICAL_RECORD_CREATED',
                    title: isRx ? `E-Prescription Issued: ${rec.title}` : `Medical Record Added: ${rec.title}`,
                    description: rec.doctorName ? `By ${rec.doctorName} • ${rec.category}` : rec.category,
                    actor: rec.doctorName || basePatient.name,
                    timestamp: rec.uploadedAt || rec.date
                });
            }
        }

        // Granular Appointment Status Transition History (from Migration 09 `appointment_status_history` when active)
        const apptIdsForHistory = appointments.map(a => a.id).filter(Boolean);
        const statusHistoryRes = AppointmentStatusHistory && typeof AppointmentStatusHistory.getByAppointmentIds === 'function'
            ? await AppointmentStatusHistory.getByAppointmentIds(apptIdsForHistory).catch(() => ({ rows: [], tableAvailable: false }))
            : { rows: [], tableAvailable: false };
        for (const sh of (statusHistoryRes.rows || [])) {
            const linkedAppt = apptById.get(String(sh.appointment_id || ''));
            if (sh.created_at) {
                timeline.push({
                    type: 'APPOINTMENT_STATUS_CHANGED',
                    title: `Appointment Status: ${sh.previous_status ? `${sh.previous_status} → ` : ''}${sh.new_status}`,
                    description: sh.reason || (linkedAppt ? `${linkedAppt.treatment} with ${linkedAppt.doctorName}` : 'Appointment status updated.'),
                    actor: sh.changed_by_role || 'System',
                    status: sh.new_status,
                    timestamp: sh.created_at
                });
            }
        }

        timeline.sort((a, b) => (new Date(b.timestamp || 0).getTime() || 0) - (new Date(a.timestamp || 0).getTime() || 0));

        const unavailableHistoricalInfo = [
            ...(!statusHistoryRes.tableAvailable
                ? ['Granular appointment status transition history (e.g., Pending → Confirmed → Rescheduled timestamps) requires applying Migration 09 (appointment_status_history table) in Supabase.']
                : []),
            'Historical field-by-field profile edit logs are not stored in the current schema; only the latest profile updated_at timestamp is available.',
            'Multi-visit structured treatment plan / progress milestones and dental tooth charts are not yet backed by dedicated database tables.'
        ];

        return res.json({
            success: true,
            overview: {
                ...basePatient,
                status: computedStatus,
                assignedDoctor,
                latestActivity: timeline[0] || null,
                counts: {
                    appointments: appointments.length,
                    sentReferrals: sentReferrals.length,
                    receivedReferrals: receivedReferrals.length,
                    records: records.length,
                    prescriptions: records.filter(r => r.type === 'prescription' || r.category === 'Prescription').length,
                    consultations: problemRequests.length + consultationRecords.length,
                    assignments: assignmentHistory.length
                }
            },
            appointments,
            referrals: {
                sent: sentReferrals,
                received: receivedReferrals
            },
            records,
            consultations: {
                problemRequests,
                consultationRecords
            },
            assignmentHistory,
            timeline,
            unavailableHistoricalInfo
        });
    } catch (err) {
        console.error('Get Admin Patient Tracking Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to retrieve complete patient tracking details.' });
    }
};

// 9b-2. DOCTOR: GET ONLY PATIENTS ASSOCIATED WITH THE AUTHENTICATED DOCTOR
exports.getDoctorPatients = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to fetch your patients.'
            });
        }

        const {
            isDoctorRole,
            resolveStrictDoctorIds,
            getAuthorizedPatientsForDoctor
        } = require('../utils/doctorPatientAccessHelper');

        const roleLower = String(req.user.role || '').trim().toLowerCase();
        const isMainAdmin = roleLower === 'admin' || roleLower === 'primaryadmin' || roleLower === 'superadmin' || roleLower === 'super_admin';
        const isDoctor = isDoctorRole(roleLower);

        if (!isDoctor && !isMainAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only authenticated doctors can access their associated patient list.'
            });
        }

        const requestedDoctorId = String(req.query.doctorId || req.query.dentistId || '').trim();
        let targetDoctorId = String(req.user.id).trim();

        if (isDoctor) {
            const { allIds } = await resolveStrictDoctorIds(req.user.id);
            if (requestedDoctorId && !allIds.has(requestedDoctorId)) {
                return res.status(403).json({
                    success: false,
                    code: 'DOCTOR_PATIENT_ACCESS_DENIED',
                    message: 'Access Denied: You cannot view another doctor\'s patients.'
                });
            }
        } else if (isMainAdmin) {
            if (!requestedDoctorId) {
                return res.status(400).json({
                    success: false,
                    message: 'doctorId query parameter is required for admin lookup.'
                });
            }
            targetDoctorId = requestedDoctorId;
        }

        const search = String(req.query.search || req.query.q || '').trim();
        const patients = await getAuthorizedPatientsForDoctor(targetDoctorId, { search });

        return res.json({
            success: true,
            count: patients.length,
            patients
        });
    } catch (err) {
        console.error('Get Doctor Patients Error:', err.message);
        return res.status(500).json({
            success: false,
            message: 'Failed to fetch doctor associated patients.'
        });
    }
};

// 9b-3. DOCTOR: GET SINGLE ASSOCIATED PATIENT DETAILS BY ID (STRICT OWNERSHIP CHECK)
exports.getDoctorPatientById = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to fetch patient details.'
            });
        }

        const {
            isDoctorRole,
            isPatientAuthorizedForDoctor
        } = require('../utils/doctorPatientAccessHelper');

        const roleLower = String(req.user.role || '').trim().toLowerCase();
        const isMainAdmin = roleLower === 'admin' || roleLower === 'primaryadmin' || roleLower === 'superadmin' || roleLower === 'super_admin';
        const isDoctor = isDoctorRole(roleLower);

        if (!isDoctor && !isMainAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only authenticated doctors can access doctor-scoped patient details.'
            });
        }

        const patientId = String(req.params.id || '').trim();
        if (!patientId) {
            return res.status(400).json({ success: false, message: 'Patient ID is required.' });
        }

        if (isDoctor) {
            const authCheck = await isPatientAuthorizedForDoctor(req.user.id, { patientId });
            if (authCheck.deleted) {
                return res.status(404).json({
                    success: false,
                    code: 'PATIENT_ACCOUNT_DELETED',
                    message: 'This patient account has been deleted and is no longer eligible for referrals.'
                });
            }
            if (!authCheck.authorized || !authCheck.patient) {
                return res.status(403).json({
                    success: false,
                    code: 'DOCTOR_PATIENT_ACCESS_DENIED',
                    message: 'Access Denied: You are not authorized to view this patient record.'
                });
            }
            return res.json({
                success: true,
                patient: authCheck.patient
            });
        }

        const target = await User.findById(patientId);
        if (!target || String(target.role || 'Patient').trim().toLowerCase() !== 'patient') {
            return res.status(404).json({ success: false, message: 'Patient record not found.' });
        }
        return res.json({
            success: true,
            patient: buildEnrichedPatientRecord(target)
        });
    } catch (err) {
        console.error('Get Doctor Patient By ID Error:', err.message);
        return res.status(500).json({
            success: false,
            message: 'Failed to retrieve patient details.'
        });
    }
};

// 9c. MAIN ADMIN: VERIFY / UPDATE PATIENT DISTRICT ASSIGNMENT
exports.updatePatientDistrictByAdmin = async (req, res) => {
    const { id } = req.params;
    const { state, districtId, district, city, pincode } = req.body || {};
    try {
        const target = await User.findById(id);
        if (!target || String(target.role || 'Patient').trim().toLowerCase() !== 'patient') {
            return res.status(404).json({ success: false, message: 'Patient record not found.' });
        }

        const existingMeta = parseUserTokenMeta(target);
        const nextCity = city !== undefined ? String(city || '').trim() : (target.city || existingMeta.city || '');
        const nextState = state !== undefined ? String(state || '').trim() : (target.state || existingMeta.state || '');
        const nextPincode = pincode !== undefined ? String(pincode || '').trim() : (target.pincode || existingMeta.pincode || '');

        const resolved = District.resolveDistrictFromLocation({
            districtId: districtId || req.body?.district_id,
            district,
            city: nextCity,
            state: nextState,
            pincode: nextPincode
        });
        if (!resolved.isVerified || !resolved.districtId) {
            return res.status(400).json({
                success: false,
                message: 'Please select a valid active district to verify this patient record.'
            });
        }

        const nextMeta = {
            ...existingMeta,
            city: nextCity || resolved.districtName,
            state: resolved.state || nextState,
            district: resolved.districtName,
            districtId: resolved.districtId,
            district_id: resolved.districtId,
            pincode: nextPincode,
            districtIdentificationStatus: 'VERIFIED'
        };

        let updated = null;
        try {
            updated = await User.findByIdAndUpdate(id, {
                city: nextCity || resolved.districtName,
                state: resolved.state || nextState,
                district: resolved.districtName,
                district_id: resolved.districtId,
                pincode: nextPincode,
                device_token: JSON.stringify(nextMeta)
            });
        } catch (_) {
            updated = await User.findByIdAndUpdate(id, {
                city: nextCity || resolved.districtName,
                state: resolved.state || nextState,
                pincode: nextPincode,
                device_token: JSON.stringify(nextMeta)
            });
        }

        return res.json({
            success: true,
            message: `Patient district verified as ${resolved.districtName} (${resolved.state}).`,
            patient: buildEnrichedPatientRecord(updated || { ...target, city: nextCity, state: resolved.state, pincode: nextPincode, device_token: JSON.stringify(nextMeta) })
        });
    } catch (err) {
        console.error('Update Patient District Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to update patient district.' });
    }
};

const normalizeSubAdminPermissionsList = (rawPermissions) => {
    const FORBIDDEN_SUBADMIN_PERMS = new Set([
        '*',
        'ALL',
        'ADMIN_SUBADMIN_MANAGE',
        'ADMIN_DISTRICT_MANAGE',
        'ADMIN_SYSTEM_CONFIG'
    ]);
    const MODULE_SHORTHAND_EXPANSION = {
        DOCTORS: ['DENTIST_VIEW', 'DENTIST_VERIFY', 'DENTIST_MANAGE'],
        PATIENTS: ['PATIENT_VIEW', 'PATIENT_CREATE', 'PATIENT_EDIT'],
        CLINICS: ['CLINIC_VIEW', 'CLINIC_MANAGE'],
        APPOINTMENTS: ['APPOINTMENT_VIEW', 'APPOINTMENT_MANAGE'],
        REQUESTS: ['PROBLEM_VIEW', 'PROBLEM_UPDATE', 'ASSIGNMENT_VIEW', 'ASSIGNMENT_CREATE'],
        REFERRALS: ['REFERRAL_VIEW', 'REFERRAL_MANAGE'],
        REPORTS: ['REPORT_VIEW']
    };
    if (!Array.isArray(rawPermissions) || rawPermissions.length === 0) {
        return ['PATIENT_VIEW'];
    }
    const result = new Set();
    for (const item of rawPermissions) {
        const key = (item || '').toString().trim().toUpperCase();
        if (!key || FORBIDDEN_SUBADMIN_PERMS.has(key)) continue;
        result.add(key);
        if (MODULE_SHORTHAND_EXPANSION[key]) {
            for (const expanded of MODULE_SHORTHAND_EXPANSION[key]) {
                result.add(expanded);
            }
        }
    }
    return result.size > 0 ? Array.from(result) : ['PATIENT_VIEW'];
};

// 10. CREATE SUB-ADMIN (Primary Admin only)
exports.createSubAdmin = async (req, res) => {
    const { name, email, password, phone, permissions, status, city, pincode, languages, districtIds, districts, profilePhoto } = req.body;
    try {
        const { SubAdminDistrict, PermissionChangeHistory } = require('../models/Schemas');
        const cleanName = (name || '').toString().trim();
        const rawPhone = (phone || '').toString().trim();
        const canonical10 = canonicalPhone10(rawPhone);
        const normalizedEmail = (email || '').toString().trim().toLowerCase();

        if (!cleanName) {
            return res.status(400).json({
                success: false,
                code: 'MISSING_NAME',
                message: 'Full name is required for Coordinator creation.'
            });
        }

        if (!rawPhone || !/^\d{10}$/.test(canonical10)) {
            return res.status(400).json({
                success: false,
                code: 'INVALID_PHONE',
                message: 'Please enter a valid 10-digit mobile phone number for Coordinator registration.'
            });
        }

        const isInternalEmail = normalizedEmail.endsWith('@dentaguru.internal');
        if (normalizedEmail.length > 0 && !isInternalEmail) {
            if (!/^\S+@\S+\.\S+$/.test(normalizedEmail)) {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_EMAIL',
                    message: 'Please enter a valid email address.'
                });
            }
            const existingUser = await User.findOne({ email: normalizedEmail });
            if (existingUser) {
                return res.status(400).json({
                    success: false,
                    code: 'EMAIL_ALREADY_REGISTERED',
                    message: 'An account with this email already exists.'
                });
            }
        }

        const existingPhone = await User.findByMobile(canonical10)
            || await User.findOne({ phone: canonical10 })
            || (rawPhone !== canonical10 ? await User.findOne({ phone: rawPhone }) : null);
        if (existingPhone) {
            return res.status(400).json({
                success: false,
                code: 'MOBILE_ALREADY_REGISTERED',
                message: 'Phone number already registered.'
            });
        }

        const rawPass = (password || '').toString().trim();
        const isAutoPlaceholderPass = rawPass.startsWith('Passwordless_') || rawPass.startsWith('OTP_SUBADMIN_');
        if (rawPass.length > 0 && !isAutoPlaceholderPass && rawPass.length < 6) {
            return res.status(400).json({
                success: false,
                code: 'INVALID_PASSWORD',
                message: 'Password must be at least 6 characters long.'
            });
        }

        // Sub-admin permissions default to RESTRICTED per system requirements (never automatic full Admin)
        const cleanPerms = normalizeSubAdminPermissionsList(permissions);

        const subAdminStatus = (status || 'ACTIVE').toString().trim().toUpperCase() === 'INACTIVE'
            ? 'INACTIVE'
            : 'ACTIVE';

        const rawLanguages = languages || ['English'];
        const cleanLanguages = Array.isArray(rawLanguages)
            ? rawLanguages.map(l => (l || '').toString().trim()).filter(Boolean)
            : (typeof rawLanguages === 'string' ? rawLanguages.split(',').map(s => s.trim()).filter(Boolean) : ['English']);
        const finalLanguages = cleanLanguages.length > 0 ? cleanLanguages : ['English'];

        const effectivePassword = (rawPass.length >= 6 && !isAutoPlaceholderPass)
            ? rawPass
            : (`OTP_SUBADMIN_${require('crypto').randomBytes(12).toString('hex')}`);

        let uploadedPhotoUrl = null;
        if (profilePhoto && String(profilePhoto).trim().length > 0) {
            try {
                const photoRes = await resolveAndUploadProfilePhoto(profilePhoto, { roleFolder: 'subadmins' });
                uploadedPhotoUrl = typeof photoRes === 'string' ? photoRes : (photoRes?.photoUrl || null);
            } catch (_) {
                uploadedPhotoUrl = null;
            }
        }

        const effectiveEmail = (normalizedEmail.length > 0 && !isInternalEmail)
            ? normalizedEmail
            : `user_${canonical10}@dentaguru.internal`;

        const metaObj = {
            city: (city || '').toString().trim(),
            pincode: (pincode || '').toString().trim(),
            languages: finalLanguages,
            status: subAdminStatus,
            permissions: cleanPerms,
            ...(uploadedPhotoUrl ? { profilePhoto: uploadedPhotoUrl } : {})
        };

        const subAdmin = await User.create({
            name: cleanName,
            email: effectiveEmail,
            password: effectivePassword,
            phone: canonical10,
            role: 'Sub-Admin',
            status: subAdminStatus,
            city: (city || '').toString().trim(),
            pincode: (pincode || '').toString().trim(),
            languages: finalLanguages,
            permissions: cleanPerms,
            ...(uploadedPhotoUrl ? { biometric_token: uploadedPhotoUrl } : {}),
            device_token: JSON.stringify(metaObj)
        });

        // Assign multiple districts if specified
        const finalDistrictIds = Array.isArray(districtIds) ? districtIds : (Array.isArray(districts) ? districts : []);
        let assignedDistricts = [];
        if (finalDistrictIds.length > 0) {
            assignedDistricts = await SubAdminDistrict.assignDistrictsToSubAdmin(
                subAdmin.id,
                finalDistrictIds,
                req.user ? req.user.id : null
            );
        }

        // Log permission initialization to PermissionChangeHistory
        try {
            for (const p of cleanPerms) {
                await PermissionChangeHistory.logChange({
                    subAdminUserId: subAdmin.id,
                    changedByUserId: req.user ? req.user.id : null,
                    changedByRole: 'Main Admin',
                    action: 'INITIAL_RESTRICTED',
                    permissionKey: p,
                    previousState: false,
                    newState: true,
                    reason: 'Initial permission granted on Sub-Admin creation.'
                });
            }
        } catch (_) { }

        // Also ensure Supabase Auth User exists for Sub-Admin if real email provided
        if (normalizedEmail && !isInternalEmail) {
            try {
                await supabaseAdmin.auth.admin.createUser({
                    email: normalizedEmail,
                    password: effectivePassword,
                    email_confirm: true,
                    user_metadata: {
                        name: subAdmin.name,
                        role: 'Sub-Admin',
                        status: subAdminStatus,
                        permissions: cleanPerms,
                        phone: canonical10
                    }
                });
            } catch (sbErr) {
                console.log('Notice: Sub-Admin Supabase auth auto-create notice:', sbErr.message);
            }
        }

        res.status(201).json({
            success: true,
            message: 'Coordinator created successfully in central database.',
            subAdmin: {
                id: subAdmin.id,
                name: subAdmin.name,
                email: subAdmin.email,
                phone: subAdmin.phone,
                role: 'Sub-Admin',
                status: subAdmin.status || subAdminStatus,
                city: subAdmin.city || (city || '').toString().trim(),
                pincode: subAdmin.pincode || (pincode || '').toString().trim(),
                languages: finalLanguages,
                permissions: cleanPerms,
                profilePhoto: subAdmin.biometric_token || uploadedPhotoUrl || null,
                assignedDistricts,
                created_at: subAdmin.created_at
            }
        });
    } catch (err) {
        console.error('Create Sub-Admin Error:', err.message);
        res.status(500).json({ success: false, message: err.message || 'Failed to create Coordinator.' });
    }
};

// 11. GET ALL SUB-ADMINS (Primary Admin only)
exports.getSubAdmins = async (req, res) => {
    try {
        const { SubAdminPermission, SubAdminDistrict, PatientAssignmentHistory } = require('../models/Schemas');
        const allUsers = await User.find();
        const subAdmins = allUsers.filter(u => {
            const r = (u.role || '').toLowerCase();
            return r === 'sub-admin' || r === 'subadmin' || r === 'sub_admin' || r === 'coordinator' || r === 'district_coordinator';
        });

        // Pre-fetch all assignment history for patient assignment counts
        const allAssignments = await PatientAssignmentHistory.getHistory();

        const cleanList = [];
        for (const s of subAdmins) {
            let perms = s.permissions || [];
            if (!perms || perms.length === 0) {
                perms = await SubAdminPermission.getPermissionsForUser(s.id);
            }

            let userLangs = s.languages || ['English'];
            let sCity = s.city || '';
            let sPin = s.pincode || '';
            let sPhoto = s.biometric_token || null;

            if (s.device_token && typeof s.device_token === 'string' && s.device_token.startsWith('{')) {
                try {
                    const meta = JSON.parse(s.device_token);
                    if (meta.languages && Array.isArray(meta.languages)) userLangs = meta.languages;
                    if (meta.city && !sCity) sCity = meta.city;
                    if (meta.pincode && !sPin) sPin = meta.pincode;
                    if (meta.profilePhoto && !sPhoto) sPhoto = meta.profilePhoto;
                } catch (_) { }
            }

            // Fetch assigned districts
            const assignedDistricts = await SubAdminDistrict.getDistrictsForSubAdmin(s.id);

            // Compute patient assignments done by this sub-admin
            const myAssignments = allAssignments.filter(a => a.assigned_by_user_id === s.id);
            const assignedPatientsCount = myAssignments.length;
            const lastActivity = myAssignments.length > 0 ? myAssignments[0].created_at : s.updated_at || s.created_at;

            cleanList.push({
                id: s.id,
                name: s.name,
                email: s.email || '',
                phone: s.phone || '',
                role: s.role || 'Sub-Admin',
                status: (s.status || 'ACTIVE').toString().trim().toUpperCase(),
                city: sCity,
                pincode: sPin,
                languages: userLangs,
                permissions: perms,
                profilePhoto: sPhoto,
                assignedDistricts,
                assignedPatientsCount,
                created_at: s.created_at,
                updated_at: s.status_updated_at || s.updated_at || s.created_at,
                updated_by: s.status_updated_by || null,
                last_activity: lastActivity
            });
        }

        res.json({ success: true, count: cleanList.length, subAdmins: cleanList });
    } catch (err) {
        console.error('Get Sub-Admins Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch coordinators.' });
    }
};

// 11b. UPDATE SUB-ADMIN DETAILS & PERMISSIONS (Primary Admin only)
exports.updateSubAdmin = async (req, res) => {
    const { id } = req.params;
    const { name, phone, email, city, pincode, languages, profilePhoto, password, permissions, status, districtIds, districts } = req.body;
    try {
        const { SubAdminDistrict, SubAdminPermission, PermissionChangeHistory } = require('../models/Schemas');
        const target = await User.findById(id);
        if (!target) {
            return res.status(404).json({ success: false, message: 'Coordinator not found.' });
        }
        if (isMainAdminRole(target.role)) {
            return res.status(403).json({ success: false, message: 'Cannot modify Main Admin through Coordinator endpoints.' });
        }

        const updatePayload = {};
        if (name !== undefined) {
            const cleanName = String(name || '').trim();
            if (!cleanName) {
                return res.status(400).json({ success: false, code: 'MISSING_NAME', message: 'Full name cannot be empty.' });
            }
            updatePayload.name = cleanName;
        }
        if (phone !== undefined) {
            const rawPhone = String(phone || '').trim();
            const canonical10 = canonicalPhone10(rawPhone);
            if (!/^\d{10}$/.test(canonical10)) {
                return res.status(400).json({ success: false, code: 'INVALID_PHONE', message: 'Please enter a valid 10-digit mobile number.' });
            }
            const existingPhone = await User.findByMobile(canonical10) || await User.findOne({ phone: canonical10 });
            if (existingPhone && String(existingPhone.id) !== String(id)) {
                return res.status(400).json({
                    success: false,
                    code: 'MOBILE_ALREADY_REGISTERED',
                    message: 'Phone number already registered to another user.'
                });
            }
            updatePayload.phone = canonical10;
        }
        if (email !== undefined) {
            const normalizedEmail = String(email || '').trim().toLowerCase();
            if (normalizedEmail.length > 0 && !normalizedEmail.endsWith('@dentaguru.internal')) {
                if (!/^\S+@\S+\.\S+$/.test(normalizedEmail)) {
                    return res.status(400).json({ success: false, code: 'INVALID_EMAIL', message: 'Please enter a valid email address.' });
                }
                const existingEmail = await User.findOne({ email: normalizedEmail });
                if (existingEmail && String(existingEmail.id) !== String(id)) {
                    return res.status(400).json({
                        success: false,
                        code: 'EMAIL_ALREADY_REGISTERED',
                        message: 'An account with this email already exists.'
                    });
                }
                updatePayload.email = normalizedEmail;
            }
        }
        if (city !== undefined) updatePayload.city = String(city || '').trim();
        if (pincode !== undefined) updatePayload.pincode = String(pincode || '').trim();
        if (languages !== undefined) {
            const cleanLangs = Array.isArray(languages)
                ? languages.map(l => String(l || '').trim()).filter(Boolean)
                : (typeof languages === 'string' ? languages.split(',').map(s => s.trim()).filter(Boolean) : ['English']);
            updatePayload.languages = cleanLangs.length > 0 ? cleanLangs : ['English'];
        }
        if (profilePhoto !== undefined && profilePhoto !== null && String(profilePhoto).trim().length > 0) {
            try {
                const photoRes = await resolveAndUploadProfilePhoto(profilePhoto, { roleFolder: 'subadmins' });
                const resolvedPhotoUrl = typeof photoRes === 'string' ? photoRes : (photoRes?.photoUrl || null);
                if (resolvedPhotoUrl) {
                    updatePayload.biometric_token = resolvedPhotoUrl;
                }
            } catch (_) { }
        }
        if (status !== undefined) updatePayload.status = status.toString().trim().toUpperCase();
        if (password && password.trim().length > 0) {
            if (password.trim().length < 6) {
                return res.status(400).json({ success: false, code: 'INVALID_PASSWORD', message: 'Password must be at least 6 characters long.' });
            }
            updatePayload.password = password.trim();
        }

        if (permissions && Array.isArray(permissions)) {
            const cleanPerms = normalizeSubAdminPermissionsList(permissions);
            updatePayload.permissions = cleanPerms;

            // Log changes to PermissionChangeHistory
            const oldPerms = target.permissions || (await SubAdminPermission.getPermissionsForUser(id));
            const oldSet = new Set(oldPerms);
            const newSet = new Set(cleanPerms);

            for (const p of cleanPerms) {
                if (!oldSet.has(p)) {
                    await PermissionChangeHistory.logChange({
                        subAdminUserId: id,
                        changedByUserId: req.user ? req.user.id : null,
                        changedByRole: 'Main Admin',
                        action: 'GRANTED',
                        permissionKey: p,
                        previousState: false,
                        newState: true,
                        reason: 'Permission granted by Main Admin.'
                    });
                }
            }
            for (const p of oldPerms) {
                if (!newSet.has(p)) {
                    await PermissionChangeHistory.logChange({
                        subAdminUserId: id,
                        changedByUserId: req.user ? req.user.id : null,
                        changedByRole: 'Main Admin',
                        action: 'REVOKED',
                        permissionKey: p,
                        previousState: true,
                        newState: false,
                        reason: 'Permission revoked by Main Admin.'
                    });
                }
            }

            await SubAdminPermission.setPermissionsForUser(id, cleanPerms);
        }

        const updated = await User.findByIdAndUpdate(id, updatePayload);

        // Update districts if provided
        const finalDistrictIds = Array.isArray(districtIds) ? districtIds : (Array.isArray(districts) ? districts : null);
        let assignedDistricts = [];
        if (finalDistrictIds !== null) {
            assignedDistricts = await SubAdminDistrict.assignDistrictsToSubAdmin(
                id,
                finalDistrictIds,
                req.user ? req.user.id : null
            );
        } else {
            assignedDistricts = await SubAdminDistrict.getDistrictsForSubAdmin(id);
        }

        res.json({
            success: true,
            message: 'Coordinator updated successfully.',
            subAdmin: {
                id: updated.id,
                name: updated.name,
                email: updated.email,
                phone: updated.phone,
                role: updated.role || 'Sub-Admin',
                status: updated.status || 'ACTIVE',
                city: updated.city || updatePayload.city || target.city || '',
                pincode: updated.pincode || updatePayload.pincode || target.pincode || '',
                languages: updated.languages || updatePayload.languages || target.languages || ['English'],
                profilePhoto: updated.biometric_token || updatePayload.biometric_token || target.biometric_token || null,
                permissions: updated.permissions || updatePayload.permissions || target.permissions || [],
                assignedDistricts,
                updated_at: updated.updated_at
            }
        });
    } catch (err) {
        console.error('Update Sub-Admin Error:', err.message);
        res.status(500).json({ success: false, message: err.message || 'Failed to update coordinator.' });
    }
};

// 11c. TOGGLE SUB-ADMIN STATUS (Activate / Deactivate)
exports.toggleSubAdminStatus = async (req, res) => {
    const { id } = req.params;
    const { status, is_active } = req.body;
    try {
        const target = await User.findById(id);
        if (!target) {
            return res.status(404).json({ success: false, message: 'Coordinator not found.' });
        }
        const targetRoleLower = (target.role || '').toString().trim().toLowerCase();
        if (targetRoleLower === 'admin' || targetRoleLower === 'primaryadmin' || targetRoleLower === 'superadmin') {
            return res.status(403).json({ success: false, message: 'Cannot deactivate Primary Admin.' });
        }

        let newStatus = 'ACTIVE';
        if (status) {
            const parsed = status.toString().trim().toUpperCase();
            if (parsed === 'DEACTIVATED' || parsed === 'INACTIVE' || parsed === 'DISABLED') {
                newStatus = 'INACTIVE';
            } else if (parsed === 'ACTIVE' || parsed === 'ENABLED') {
                newStatus = 'ACTIVE';
            } else {
                return res.status(400).json({ success: false, message: `Invalid status '${status}'. Use ACTIVE or INACTIVE.` });
            }
        } else if (is_active !== undefined) {
            newStatus = (is_active === true || is_active === 'true' || is_active === 1) ? 'ACTIVE' : 'INACTIVE';
        } else {
            newStatus = (target.status || 'ACTIVE').toString().toUpperCase() === 'INACTIVE' ? 'ACTIVE' : 'INACTIVE';
        }

        const updatedAtIso = new Date().toISOString();
        const updatedById = req.user?.id || null;

        const updatePayload = {
            status: newStatus,
            status_updated_at: updatedAtIso,
            status_updated_by: updatedById,
            ...(newStatus === 'INACTIVE' ? { refresh_tokens: [] } : {})
        };

        const updated = await User.findByIdAndUpdate(id, updatePayload);

        // Best-effort sync to Supabase Auth ban/metadata + audit log
        try {
            const { supabaseAdmin } = require('../config/supabase');
            if (supabaseAdmin?.auth?.admin?.updateUserById) {
                await supabaseAdmin.auth.admin.updateUserById(id, {
                    user_metadata: { status: newStatus, statusUpdatedAt: updatedAtIso, statusUpdatedBy: updatedById },
                    ban_duration: newStatus === 'INACTIVE' ? '876000h' : 'none'
                });
            }
        } catch (_) { }

        try {
            const { AuditLog } = require('../models/Schemas');
            await AuditLog.create({
                user_id: updatedById,
                user_email: req.user?.email || 'admin',
                user_role: req.user?.role || 'Admin',
                action: newStatus === 'INACTIVE' ? 'SUB_ADMIN_DEACTIVATED' : 'SUB_ADMIN_ACTIVATED',
                target_resource: id,
                details: { subAdminName: target.name, previousStatus: target.status || 'ACTIVE', newStatus, updatedAt: updatedAtIso },
                ip_address: req.ip || '127.0.0.1'
            });
        } catch (_) { }

        res.json({
            success: true,
            message: newStatus === 'INACTIVE'
                ? `Coordinator '${target.name}' has been deactivated and active sessions invalidated.`
                : `Coordinator '${target.name}' has been reactivated.`,
            subAdmin: {
                id: updated?.id || id,
                name: updated?.name || target.name,
                email: updated?.email || target.email || '',
                phone: updated?.phone || target.phone || '',
                status: newStatus,
                is_active: newStatus === 'ACTIVE',
                updated_at: updatedAtIso,
                updated_by: updatedById
            }
        });
    } catch (err) {
        console.error('Toggle Sub-Admin Status Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to update Coordinator status.' });
    }
};

// 12. DELETE SUB-ADMIN (Primary Admin only)
exports.deleteSubAdmin = async (req, res) => {
    const { id } = req.params;
    try {
        const target = await User.findById(id);
        if (!target) {
            return res.status(404).json({ success: false, message: 'Coordinator not found.' });
        }
        if (target && isMainAdminRole(target.role)) {
            return res.status(403).json({ success: false, message: 'Cannot delete the Primary Admin.' });
        }

        const { SubAdminPermission } = require('../models/Schemas');
        await SubAdminPermission.setPermissionsForUser(id, []);

        const { supabaseAdmin } = require('../config/supabase');
        await supabaseAdmin.from('users').delete().eq('id', id);

        // Delete from Supabase Auth if present
        try {
            await supabaseAdmin.auth.admin.deleteUser(id);
        } catch (_) { }

        res.json({ success: true, message: 'Coordinator deleted successfully.' });
    } catch (err) {
        console.error('Delete Sub-Admin Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to delete coordinator.' });
    }
};

// 12a-2. SELF-SERVICE PERMANENT ACCOUNT DELETION (Patient, Doctor, or Clinic deletes own account permanently)
exports.deleteMyAccount = async (req, res) => {
    try {
        const callerId = String(req.user?.id || '').trim();
        if (!callerId) {
            return res.status(401).json({ success: false, message: 'Authentication required to delete account.' });
        }
        if (isMainAdminRole(req.user?.role)) {
            return res.status(403).json({ success: false, message: 'Primary Admin account cannot be self-deleted.' });
        }

        const { supabaseAdmin } = require('../config/supabase');
        const { purgeAccountCompletely } = require('../utils/accountPurgeHelper');

        const result = await purgeAccountCompletely(supabaseAdmin, {
            userId: callerId,
            email: req.user?.email || null,
            roleHint: req.user?.role || null
        });

        return res.status(200).json({
            success: true,
            deleted: true,
            message: 'Your account and all associated records have been permanently deleted.',
            ...result
        });
    } catch (err) {
        console.error('Delete My Account Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to delete account: ' + err.message });
    }
};

// 12a-3. ADMIN SAFE PATIENT DEACTIVATION / DELETION (Clinical Record Safe)
// Preserves all medical_records, appointments, problem requests, referrals, and audit history
// whenever clinical dependencies exist; uses safe soft-deactivation (`DEACTIVATED` + `is_deleted`)
// by default, and supports permanent purge ONLY when zero clinical data exists & `permanent=true`.
exports.deletePatientAccount = async (req, res) => {
    try {
        const { id } = req.params;
        const cleanId = String(id || '').trim();
        if (!cleanId) {
            return res.status(400).json({ success: false, message: 'Patient ID is required.' });
        }
        const target = await User.findById(cleanId).catch(() => null);
        if (!target) {
            return res.status(404).json({ success: false, code: 'PATIENT_NOT_FOUND', message: 'Patient account not found.' });
        }
        if (isMainAdminRole(target.role)) {
            return res.status(403).json({ success: false, message: 'Cannot delete the Primary Admin account.' });
        }
        const roleLower = String(target.role || '').trim().toLowerCase();
        if (roleLower && roleLower !== 'patient' && roleLower !== 'user') {
            return res.status(400).json({
                success: false,
                code: 'NOT_A_PATIENT_ACCOUNT',
                message: 'This endpoint only manages Patient accounts.'
            });
        }

        const { Appointment, MedicalRecord, Referral, PatientAssignmentHistory, AuditLog } = require('../models/Schemas');
        const [appts, prs, recs, refsReferred, refsReferredUser, refsReferrerPatient, refsReferrer, hist] = await Promise.all([
            Appointment.find({ patientId: cleanId }).catch(() => []),
            PatientProblemRequest.find({ patient_id: cleanId }).catch(() => []),
            MedicalRecord.find({ patient_id: cleanId }).catch(() => []),
            Referral.find({ referred_patient_id: cleanId }).catch(() => []),
            Referral.find({ referred_user_id: cleanId }).catch(() => []),
            Referral.find({ referrer_patient_id: cleanId }).catch(() => []),
            Referral.find({ referrer_id: cleanId }).catch(() => []),
            PatientAssignmentHistory.getHistory({ patientId: cleanId }).catch(() => []),
        ]);
        const uniqueRefIds = new Set(
            [...(refsReferred || []), ...(refsReferredUser || []), ...(refsReferrerPatient || []), ...(refsReferrer || [])]
                .map(r => String(r?.id || '').trim())
                .filter(Boolean)
        );

        const dependencyCounts = {
            appointments: Array.isArray(appts) ? appts.length : 0,
            problemRequests: Array.isArray(prs) ? prs.length : 0,
            medicalRecords: Array.isArray(recs) ? recs.length : 0,
            referrals: uniqueRefIds.size,
            assignmentHistory: Array.isArray(hist) ? hist.length : 0,
        };
        const totalDependencies = Object.values(dependencyCounts).reduce((a, b) => a + b, 0);
        const permanentRequested = String(req.query?.permanent || req.body?.permanent || '').trim().toLowerCase() === 'true';

        if (totalDependencies > 0 && permanentRequested) {
            return res.status(409).json({
                success: false,
                code: 'PATIENT_HAS_CLINICAL_RECORDS',
                dependencyCounts,
                message: 'Cannot permanently purge patient with existing appointments, requests, medical records, referrals, or audit history. Deactivate safely instead.'
            });
        }

        if (permanentRequested && totalDependencies === 0) {
            const { supabaseAdmin } = require('../config/supabase');
            const { purgeAccountCompletely } = require('../utils/accountPurgeHelper');
            const result = await purgeAccountCompletely(supabaseAdmin, {
                userId: cleanId,
                email: target.email || null,
                phone: target.phone || null,
                roleHint: 'Patient'
            });
            return res.status(200).json({
                success: true,
                deleted: true,
                softDeleted: false,
                dependencyCounts,
                message: 'Patient account with no clinical history has been permanently deleted.',
                ...result
            });
        }

        // Safe soft-deactivation: keeps medical_records, appointments, referrals & audit logs intact
        const nowIso = new Date().toISOString();
        await User.findByIdAndUpdate(cleanId, {
            status: 'DEACTIVATED',
            is_deleted: true,
            deleted_at: nowIso,
            refresh_tokens: [],
        });
        await deviceSessionService.revokeAllSessionsForUser({
            userId: cleanId,
            reason: 'ACCOUNT_DEACTIVATED_BY_ADMIN',
        }).catch(() => { });
        try {
            if (supabaseAdmin?.auth?.admin?.updateUserById) {
                await supabaseAdmin.auth.admin.updateUserById(cleanId, { ban_duration: '876000h' });
            }
        } catch (_) { }

        try {
            if (AuditLog && typeof AuditLog.create === 'function') {
                await AuditLog.create({
                    user_id: req.user?.id || null,
                    user_email: req.user?.email || null,
                    user_role: req.user?.role || 'ADMIN',
                    action: 'PATIENT_DEACTIVATED_BY_ADMIN',
                    target_resource: cleanId,
                    details: {
                        targetType: 'patient',
                        patientName: target.name || 'Patient',
                        dependencyCounts,
                    },
                });
            }
        } catch (_) { }

        return res.status(200).json({
            success: true,
            deleted: false,
            softDeleted: true,
            deactivated: true,
            preservedClinicalRecords: totalDependencies,
            dependencyCounts,
            message: totalDependencies > 0
                ? `Patient deactivated safely. ${totalDependencies} clinical/audit record(s) preserved.`
                : 'Patient account deactivated safely and removed from active directory.',
        });
    } catch (err) {
        console.error('Delete Patient Account Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to deactivate patient account.' });
    }
};

// 12b. GET SUB-ADMIN PERMISSIONS & AUDIT HISTORY
exports.getSubAdminPermissions = async (req, res) => {
    const { id } = req.params;
    try {
        const { SubAdminPermission, PermissionChangeHistory } = require('../models/Schemas');
        const target = await User.findById(id);
        if (!target) {
            return res.status(404).json({ success: false, message: 'Coordinator not found.' });
        }

        const permissions = target.permissions || (await SubAdminPermission.getPermissionsForUser(id));
        const history = await PermissionChangeHistory.getHistoryForUser(id);

        res.json({
            success: true,
            subAdminId: id,
            subAdminName: target.name,
            permissions,
            history
        });
    } catch (err) {
        console.error('Get Sub-Admin Permissions Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to retrieve permissions.' });
    }
};

// 12c. UPDATE SUB-ADMIN PERMISSIONS INDIVIDUALLY (Main Admin Only)
exports.updateSubAdminPermissions = async (req, res) => {
    const { id } = req.params;
    const { permissions, reason } = req.body;
    try {
        const { SubAdminPermission, PermissionChangeHistory } = require('../models/Schemas');

        if (!Array.isArray(permissions)) {
            return res.status(400).json({ success: false, message: 'permissions must be an array.' });
        }

        const target = await User.findById(id);
        if (!target) {
            return res.status(404).json({ success: false, message: 'Coordinator not found.' });
        }
        if (target && isMainAdminRole(target.role)) {
            return res.status(403).json({ success: false, message: 'Cannot modify permissions for Primary Admin.' });
        }

        // Sub-admins cannot modify their own permissions
        if (req.user && req.user.id === id) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Coordinators cannot modify their own permissions.'
            });
        }

        const oldPerms = target.permissions || (await SubAdminPermission.getPermissionsForUser(id));
        const cleanNewPerms = normalizeSubAdminPermissionsList(permissions);

        const oldSet = new Set(oldPerms);
        const newSet = new Set(cleanNewPerms);

        // Audit Log newly granted permissions
        for (const p of cleanNewPerms) {
            if (!oldSet.has(p)) {
                await PermissionChangeHistory.logChange({
                    subAdminUserId: id,
                    changedByUserId: req.user ? req.user.id : null,
                    changedByRole: 'Main Admin',
                    action: 'GRANTED',
                    permissionKey: p,
                    previousState: false,
                    newState: true,
                    reason: reason || 'Permission explicitly granted by Main Admin.'
                });
            }
        }

        // Audit Log revoked permissions
        for (const p of oldPerms) {
            if (!newSet.has(p)) {
                await PermissionChangeHistory.logChange({
                    subAdminUserId: id,
                    changedByUserId: req.user ? req.user.id : null,
                    changedByRole: 'Main Admin',
                    action: 'REVOKED',
                    permissionKey: p,
                    previousState: true,
                    newState: false,
                    reason: reason || 'Permission revoked by Main Admin.'
                });
            }
        }

        await SubAdminPermission.setPermissionsForUser(id, cleanNewPerms);
        const updated = await User.findByIdAndUpdate(id, { permissions: cleanNewPerms });

        res.json({
            success: true,
            message: `Permissions updated successfully for ${target.name}.`,
            permissions: updated.permissions,
            updated_at: updated.updated_at
        });
    } catch (err) {
        console.error('Update Permissions Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to update permissions.' });
    }
};

// 12d. GET SUB-ADMIN'S PATIENT ASSIGNMENT HISTORY
exports.getSubAdminAssignmentHistory = async (req, res) => {
    const { id } = req.params;
    try {
        const { PatientAssignmentHistory } = require('../models/Schemas');
        const rawAssignments = await PatientAssignmentHistory.getHistory({ assignedByUserId: id });
        const [allUsers, allDentists, allClinics] = await Promise.all([
            User.find({}).catch(() => []),
            Dentist.find({}).catch(() => []),
            Clinic.find({}).catch(() => []),
        ]);
        const userMap = new Map((allUsers || []).map((u) => [String(u.id || '').trim(), u]));
        const docMap = new Map();
        for (const d of (allDentists || [])) {
            if (d?.id) docMap.set(String(d.id).trim(), d);
            if (d?.user_id) docMap.set(String(d.user_id).trim(), d);
        }
        const clinicMap = new Map((allClinics || []).map((c) => [String(c.id || '').trim(), c]));

        const assignments = (rawAssignments || []).map((item) => {
            const pObj = userMap.get(String(item.patient_id || '').trim());
            const dObj = docMap.get(String(item.doctor_id || item.dentist_id || '').trim());
            const dUserObj = dObj?.user_id ? userMap.get(String(dObj.user_id).trim()) : userMap.get(String(item.doctor_id || '').trim());
            const cObj = dObj?.clinic_id ? clinicMap.get(String(dObj.clinic_id).trim()) : clinicMap.get(String(item.clinic_id || '').trim());
            return {
                ...item,
                patient_name: item.patient_name || pObj?.name || 'Patient',
                dentist_name: item.dentist_name || item.doctor_name || dObj?.name || dUserObj?.name || 'Doctor',
                clinic_name: item.clinic_name || cObj?.clinic_name || dObj?.clinic_name || '',
            };
        });
        res.json({
            success: true,
            subAdminId: id,
            count: assignments.length,
            assignments
        });
    } catch (err) {
        console.error('Get Sub-Admin Assignment History Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to retrieve assignment history.' });
    }
};

// Production-safe shared OTP storage service (Supabase PostgreSQL RPC with In-memory dev/test fallback)
const { otpStoreService, generateRandomOtp, hashOtp, normalizeKey, isOnScreenOtpTestMode, isPhoneAllowedForOnScreenOtp } = require('../services/otpStoreService');

async function checkOtpRateLimit(identifier) {
    return otpStoreService.checkRateLimit(identifier);
}

async function storeOtp(identifier, code) {
    return otpStoreService.storeOtp(identifier, code);
}

async function verifyStoredOtp(identifier, code) {
    return otpStoreService.verifyOtp(identifier, code);
}

let msg91VerifyAccessTokenOverride = null;

/**
 * Verify a JWT access token returned by the MSG91 OTP Widget on the server.
 * Reads MSG91_AUTHKEY (or legacy MSG91_AUTH_KEY) from server env only.
 */
async function verifyMsg91WidgetAccessToken(accessToken, { expectedPhone = '', expectedEmail = '' } = {}) {
    const cleanToken = String(accessToken || '').trim();
    if (!cleanToken) {
        return { valid: false, status: 400, message: 'Missing MSG91 verification access token.' };
    }

    const authkey = (process.env.MSG91_AUTHKEY || process.env.MSG91_AUTH_KEY || '').trim();
    if (!authkey) {
        return { valid: false, status: 500, message: 'MSG91_AUTHKEY is not configured on the server.' };
    }

    let httpRes;
    if (typeof msg91VerifyAccessTokenOverride === 'function') {
        httpRes = await msg91VerifyAccessTokenOverride({ authkey, accessToken: cleanToken });
    } else {
        const postBody = JSON.stringify({
            authkey,
            'access-token': cleanToken,
        });
        try {
            const resp = await fetch('https://control.msg91.com/api/v5/widget/verifyAccessToken', {
                method: 'POST',
                headers: {
                    'Content-Type': 'application/json',
                    'Accept': 'application/json',
                },
                body: postBody,
                signal: AbortSignal.timeout(15000),
            });
            const raw = await resp.text();
            let parsed = null;
            try { parsed = JSON.parse(raw); } catch (_) {}
            httpRes = {
                ok: resp.status >= 200 && resp.status < 300,
                statusCode: resp.status,
                data: parsed || {},
            };
        } catch (err) {
            httpRes = { ok: false, statusCode: 502, data: { type: 'error', message: err?.message || 'MSG91 request failed' } };
        }
    }

    const data = httpRes?.data || {};
    const typeLower = String(data.type || '').trim().toLowerCase();
    if (!httpRes?.ok || typeLower !== 'success') {
        return {
            valid: false,
            status: 401,
            message: String(data.message || 'MSG91 verification token is invalid or expired.'),
        };
    }

    const rawVerifiedMsg = String(
        data.message || data.identifier || data.data?.mobile || data.data?.email || ''
    ).trim();

    if (expectedPhone) {
        const expected10 = canonicalPhone10(expectedPhone);
        const verified10 = canonicalPhone10(rawVerifiedMsg);
        if (expected10 && verified10 && expected10 !== verified10) {
            return {
                valid: false,
                status: 401,
                message: 'Verified mobile number does not match the requested login number.',
            };
        }
    }
    if (expectedEmail && rawVerifiedMsg.includes('@')) {
        if (rawVerifiedMsg.toLowerCase() !== String(expectedEmail).trim().toLowerCase()) {
            return {
                valid: false,
                status: 401,
                message: 'Verified email does not match the requested email.',
            };
        }
    }

    return {
        valid: true,
        verifiedIdentifier: rawVerifiedMsg,
        data,
    };
}

/**
 * Resolve a collision-free email for auto-created Patient stubs before consuming an OTP challenge.
 * If another user (for example an Admin whose mobile was changed) still holds `user_<phone>@dentaguru.internal`,
 * allocates a unique internal email suffix so PostgreSQL's `users_email_key` constraint never fails.
 */
async function resolveSafePatientSyntheticEmail({ canonical10, requestedEmail = '', UserModel = User }) {
    const rawEmail = String(requestedEmail || '').trim().toLowerCase();
    if (rawEmail && rawEmail.includes('@') && !rawEmail.endsWith('@dentaguru.internal')) {
        return rawEmail;
    }

    const baseEmail = `user_${canonical10}@dentaguru.internal`;
    try {
        const existingOwner = await UserModel.findOne({ email: baseEmail });
        if (!existingOwner) {
            return baseEmail;
        }
        const ownerPhone10 = canonicalPhone10(existingOwner.phone);
        if (ownerPhone10 && ownerPhone10 === canonical10) {
            return baseEmail;
        }
    } catch (_) {
        // Proceed cleanly to fallback suffix generation on lookup uncertainty
    }

    for (let attempt = 0; attempt < 3; attempt++) {
        const candidate = `user_${canonical10}_${crypto.randomBytes(3).toString('hex')}@dentaguru.internal`;
        try {
            const clash = await UserModel.findOne({ email: candidate });
            if (!clash) return candidate;
        } catch (_) {
            return candidate;
        }
    }
    return `user_${canonical10}_${Date.now()}@dentaguru.internal`;
}

function ensureAuthorizedStagingOtp(req, res, phoneToCheck = null) {
    if (!isOnScreenOtpTestMode()) return true;
    const stagingAuth = isAuthorizedStagingOtpRequest(req);
    if (!stagingAuth.authorized) {
        res.status(403).json({
            success: false,
            code: 'STAGING_OTP_KEY_REQUIRED',
            message: 'Valid staging OTP access key is required for on-screen OTP testing.'
        });
        return false;
    }
    if (phoneToCheck && !isPhoneAllowedForOnScreenOtp(phoneToCheck)) {
        res.status(403).json({
            success: false,
            message: 'On-screen testing OTP is restricted to approved testing numbers.'
        });
        return false;
    }
    return true;
}

// 3. OTP VERIFICATION SERVICE (Mobile SMS - Email OTP handled directly by Supabase Auth with Resend SMTP)
exports.requestOTP = async (req, res) => {
    const { phone, email } = req.body;
    try {
        const pNum = phone ? phone.trim() : '';

        if (!pNum) {
            return res.json({
                success: true,
                message: 'Email OTP is managed directly via Supabase Auth with Resend Custom SMTP.'
            });
        }

        const phoneValidation = normalizePhoneNumber(pNum);
        if (!phoneValidation.isValid) {
            return res.status(400).json({
                success: false,
                message: 'Invalid mobile phone number format. Minimum 10 digits required.'
            });
        }

        const normalizedPhone = normalizeAdminPhone(pNum);
        let isAdmin = false;
        let isSubAdmin = false;
        if (/^\d{10}$/.test(normalizedPhone)) {
            try {
                const matchedUser = await User.findByMobile(pNum)
                    || await User.findOne({ phone: normalizedPhone });
                const adminCheck = evaluateMainAdminAuthorization({
                    user: matchedUser,
                    normalizedPhone,
                    isPhoneAuth: true
                });
                isAdmin = adminCheck.authorized;
                if (matchedUser && isSubAdminRole(matchedUser.role) && isAccountActive(matchedUser, parseUserTokenMeta(matchedUser))) {
                    isSubAdmin = true;
                }
            } catch (_) {
                isAdmin = false;
                isSubAdmin = false;
            }
        }

        const clientPortal = (req.body?.portal || req.headers['x-client-portal'] || '').toString().trim().toLowerCase();
        const isAdminWebPortal = clientPortal === 'admin_web';

        // Server-side Staging Admin Web authorization:
        // In Staging/non-production on_screen mode, trusted Admin Web origins (configured CORS_ORIGIN
        // or localhost/127.0.0.1 loopback) requesting OTP for an active Admin or Sub-Admin are
        // authorized server-side while keeping STAGING_OTP_ACCESS_KEY strictly backend-only.
        const isTrustedAdminWebOrigin = isAdminWebPortal && isOnScreenOtpTestMode() && isAuthorizedStagingAdminWebOrigin(req);
        if (isTrustedAdminWebOrigin) {
            if (!isAdmin && !isSubAdmin) {
                return res.status(403).json({
                    success: false,
                    code: 'ADMIN_WEB_ROLE_REQUIRED',
                    message: 'Access Denied: Only authorized active GS Health Admin or Sub-Admin accounts can request an OTP on the Admin Web Portal.'
                });
            }
            if (pNum && !isPhoneAllowedForOnScreenOtp(pNum)) {
                return res.status(403).json({
                    success: false,
                    message: 'On-screen testing OTP is restricted to approved testing numbers.'
                });
            }
        } else {
            if (!ensureAuthorizedStagingOtp(req, res, pNum)) {
                return;
            }
            if (isAdminWebPortal && !isAdmin && !isSubAdmin) {
                return res.status(403).json({
                    success: false,
                    code: 'ADMIN_WEB_ROLE_REQUIRED',
                    message: 'Access Denied: Only authorized active GS Health Admin or Sub-Admin accounts can request an OTP on the Admin Web Portal.'
                });
            }
        }

        const otpDeliveryMode = (process.env.OTP_DELIVERY_MODE || '').trim().toLowerCase();
        const hasMsg91ServerKey = Boolean((process.env.MSG91_AUTHKEY || process.env.MSG91_AUTH_KEY || '').trim());
        const useMsg91WidgetPreflight = !isOnScreenOtpTestMode() &&
            hasMsg91ServerKey &&
            (otpDeliveryMode === 'msg91_widget' ||
                req.body?.provider === 'msg91_widget' ||
                req.body?.widgetMode === true);
        if (useMsg91WidgetPreflight) {
            return res.json({
                success: true,
                deliveryMode: 'msg91_widget',
                message: 'Ready to send OTP via MSG91 widget.',
                isAdmin: isAdmin,
                ...(isSubAdmin ? { isSubAdmin: true } : {})
            });
        }

        const realOtp = generateRandomOtp();

        // Atomically enforce cooldown + rate limits and store HMAC-hashed OTP before SMS dispatch
        const storeResult = await otpStoreService.requestAndStoreOtp(pNum, realOtp);
        if (!storeResult.allowed) {
            return res.status(storeResult.status || 429).json({
                success: false,
                ...(storeResult.reason ? { reason: storeResult.reason, code: `OTP_${storeResult.reason}` } : {}),
                ...(Number.isFinite(Number(storeResult.remainingSeconds)) && Number(storeResult.remainingSeconds) > 0
                    ? {
                        remainingSeconds: Number(storeResult.remainingSeconds),
                        retryAfterSeconds: Number(storeResult.remainingSeconds),
                    }
                    : {}),
                message: storeResult.message
            });
        }

        // Send Mobile SMS (or short-circuit when local testing-only OTP_DELIVERY_MODE=on_screen is active)
        const smsResult = await sendRealSmsOtp(pNum, realOtp);
        if (!smsResult.success && !smsResult.simulated) {
            // Safely invalidate stored OTP challenge & roll back cooldown on carrier dispatch failure
            await otpStoreService.invalidateOtp(pNum, true).catch(() => { });
            return res.status(502).json({
                success: false,
                message: smsResult.error || 'SMS carrier gateway failed to dispatch verification code.'
            });
        }

        // Local Testing-Only On-Screen OTP Response (NODE_ENV !== 'production' && OTP_DELIVERY_MODE === 'on_screen')
        // Production (NODE_ENV === 'production') NEVER enters this branch and NEVER exposes OTP in API responses.
        if (isOnScreenOtpTestMode()) {
            return res.json({
                success: true,
                message: 'Verification code ready on screen (testing mode).',
                otp: realOtp,
                deliveryMode: 'on_screen',
                isAdmin: isAdmin,
                ...(isSubAdmin ? { isSubAdmin: true } : {})
            });
        }

        // Production / Standard Response: NEVER expose OTP value in API response
        res.json({
            success: true,
            message: 'OTP sent successfully to your mobile number.',
            isAdmin: isAdmin,
            ...(isSubAdmin ? { isSubAdmin: true } : {})
        });
    } catch (err) {
        const errMsg = String(err?.message || '').toLowerCase();
        const isTransientDbOrTimeout =
            errMsg.includes('timed out') ||
            errMsg.includes('timeout') ||
            errMsg.includes('fetch failed') ||
            errMsg.includes('econnreset') ||
            errMsg.includes('econnrefused') ||
            errMsg.includes('socket') ||
            errMsg.includes('503') ||
            errMsg.includes('504') ||
            errMsg.includes('connection');
        if (isTransientDbOrTimeout) {
            return res.status(503).json({
                success: false,
                code: 'OTP_STORE_UNAVAILABLE',
                retryable: true,
                message: 'Authentication database is temporarily unavailable. Please retry in a moment.'
            });
        }
        res.status(500).json({ success: false, retryable: true, message: 'Failed to request OTP. Please try again.' });
    }
};

exports.verifyOTP = async (req, res) => {
    const { phone, email, code } = req.body;
    const rawMsg91Token = (
        req.body?.msg91AccessToken ||
        req.body?.['access-token'] ||
        req.body?.accessToken ||
        ''
    ).toString().trim();
    let otpTargetKey = '';
    let otpWasConsumedValid = false;
    try {
        let pNum = phone ? phone.trim() : '';
        let eMail = email ? email.trim() : '';
        let verification = { valid: false, message: 'Phone number or email is required.' };

        if (rawMsg91Token) {
            verification = await verifyMsg91WidgetAccessToken(rawMsg91Token, {
                expectedPhone: pNum,
                expectedEmail: eMail,
            });
            if (!verification.valid) {
                return res.status(verification.status || 401).json({
                    success: false,
                    code: 'MSG91_VERIFICATION_FAILED',
                    message: verification.message || 'MSG91 OTP verification failed or expired.'
                });
            }
            const verifiedId = String(verification.verifiedIdentifier || '').trim();
            if (!pNum && !eMail && verifiedId) {
                if (verifiedId.includes('@')) eMail = verifiedId;
                else pNum = verifiedId;
            }
        }

        const normalizedPhone = normalizeAdminPhone(pNum);
        otpTargetKey = normalizeKey(pNum || eMail);
        const requestedRoleLower = (req.body.role || '').toString().trim().toLowerCase();
        const shouldAutoCreatePatient = req.body.autoCreatePatient === true
            && Boolean(pNum)
            && (requestedRoleLower === '' || requestedRoleLower === 'patient');

        // Pre-resolve collision-free synthetic email BEFORE consuming the single-use OTP challenge
        let preResolvedSafePatientEmail = '';
        if (shouldAutoCreatePatient) {
            const canonical10Pre = canonicalPhone10(pNum);
            if (/^\d{10}$/.test(canonical10Pre)) {
                preResolvedSafePatientEmail = await resolveSafePatientSyntheticEmail({
                    canonical10: canonical10Pre,
                    requestedEmail: eMail,
                    UserModel: User
                }).catch(() => `user_${canonical10Pre}@dentaguru.internal`);
            }
        }

        if (!rawMsg91Token) {
            if (otpTargetKey) {
                verification = await verifyStoredOtp(otpTargetKey, code);
            }

            if (!verification.valid) {
                return res.status(400).json({
                    success: false,
                    message: verification.message || 'Invalid or expired OTP.'
                });
            }
            otpWasConsumedValid = true;
        }

        const isForRegistration = req.body.forRegistration === true;
        const isReqSubAdmin = isSubAdminRole(requestedRoleLower);
        const isReqMainAdmin = requestedRoleLower.includes('admin') && !isReqSubAdmin;

        let user = null;
        let resolvedClinicRecordFromOtp = null;
        if (pNum) {
            const lookupResult = await resolveAuthenticatedAccountByPhone({
                rawPhone: pNum,
                requestedRole: requestedRoleLower,
                User,
                Clinic,
                supabaseAdmin,
            });
            if (lookupResult.status === 'AMBIGUOUS') {
                return res.status(409).json({
                    success: false,
                    code: lookupResult.code,
                    message: lookupResult.message,
                });
            }
            if (lookupResult.status === 'ROLE_MISMATCH') {
                // During Clinic/Doctor registration, allow upgrading an auto-created empty Patient stub cleanly
                if (isForRegistration && (requestedRoleLower.includes('clinic') || requestedRoleLower.includes('dentist') || requestedRoleLower.includes('doctor'))) {
                    const rawMatch = await User.findByMobile(pNum).catch(() => null);
                    if (rawMatch && (await isUpgradableEmptyPatientStub(rawMatch))) {
                        return res.json({
                            success: true,
                            verified: true,
                            accountExists: false,
                            isNewUser: true,
                            canUpgradePatientStub: true,
                            message: 'OTP verified successfully. You can complete registration.',
                            isAdmin: false,
                        });
                    }
                }
                return res.status(403).json({
                    success: false,
                    code: lookupResult.code,
                    matchedRole: lookupResult.matchedRoleLabel,
                    message: lookupResult.message,
                });
            }
            if (lookupResult.status === 'PUBLIC_CONTACT_ONLY') {
                if (isForRegistration && requestedRoleLower.includes('clinic')) {
                    return res.json({
                        success: true,
                        verified: true,
                        accountExists: false,
                        isNewUser: true,
                        message: 'OTP verified successfully. You can complete clinic registration.',
                        isAdmin: false,
                    });
                }
                return res.status(400).json({
                    success: false,
                    code: lookupResult.code,
                    message: lookupResult.message,
                });
            }
            if (lookupResult.status === 'MATCHED') {
                if (isForRegistration &&
                    (requestedRoleLower.includes('clinic') ||
                        requestedRoleLower.includes('dentist') ||
                        requestedRoleLower.includes('doctor') ||
                        requestedRoleLower === 'patient' ||
                        requestedRoleLower === '') &&
                    (await isUpgradableEmptyPatientStub(lookupResult.user))) {
                    return res.json({
                        success: true,
                        verified: true,
                        accountExists: false,
                        isNewUser: true,
                        canUpgradePatientStub: true,
                        message: 'OTP verified successfully. You can complete registration.',
                        isAdmin: false,
                    });
                }
                user = lookupResult.user;
                resolvedClinicRecordFromOtp = lookupResult.clinicRecord || null;
            }
        }
        if (!user && eMail) {
            user = (await User.findOne({ email: eMail.toLowerCase() }))
                || (await User.findOne({ email: eMail }));
        }

        if (user) {
            const roleLower = (user.role || '').toString().trim().toLowerCase();
            const isSubAdminUser = isSubAdminRole(roleLower);
            const isStrictMainAdminRole = isMainAdminRole(roleLower);
            const tokenMeta = parseUserTokenMeta(user);
            const effectiveStatus = getEffectiveUserStatus(user, tokenMeta);

            const mainAdminAuth = evaluateMainAdminAuthorization({
                user,
                normalizedPhone,
                isPhoneAuth: Boolean(pNum)
            });

            if (isStrictMainAdminRole && mainAdminAuth.reason === 'ACCOUNT_DEACTIVATED') {
                return res.status(403).json({
                    success: false,
                    code: 'ACCOUNT_DEACTIVATED',
                    message: 'Access Denied: Your Admin account is currently inactive or deactivated.'
                });
            }

            if (isStrictMainAdminRole && !mainAdminAuth.authorized) {
                return res.status(403).json({
                    success: false,
                    message: 'Unauthorized Admin access. OTP verification alone cannot grant Admin access.'
                });
            }

            if (isSubAdminUser && !isAccountActive(user, tokenMeta)) {
                return res.status(403).json({
                    success: false,
                    code: 'ACCOUNT_DEACTIVATED',
                    message: 'Access Denied: Your Coordinator account has been deactivated by the Main Admin. Please contact the administrator.'
                });
            }

            if ((isReqMainAdmin || isReqSubAdmin) && !mainAdminAuth.authorized && !isSubAdminUser) {
                return res.status(403).json({
                    success: false,
                    message: 'Unauthorized Admin access. OTP verification alone cannot grant Admin access.'
                });
            }

            const isAdmin = mainAdminAuth.authorized;

            let resolvedPermissions = Array.isArray(user.permissions) && user.permissions.length > 0
                ? user.permissions
                : (Array.isArray(tokenMeta.permissions) ? tokenMeta.permissions : []);
            let resolvedDistricts = Array.isArray(user.districts) ? user.districts : [];
            let resolvedDistrictIds = Array.isArray(user.districtIds) ? user.districtIds : [];

            if (isSubAdminUser) {
                try {
                    const { SubAdminPermission, SubAdminDistrict } = require('../models/Schemas');
                    if (resolvedPermissions.length === 0) {
                        resolvedPermissions = await SubAdminPermission.getPermissionsForUser(user.id);
                    }
                    const dList = await SubAdminDistrict.getDistrictsForSubAdmin(user.id);
                    if (Array.isArray(dList) && dList.length > 0) {
                        resolvedDistricts = dList;
                        resolvedDistrictIds = dList.map(d => d.district_id || d.id).filter(Boolean);
                    }
                } catch (_) { }
            }

            if (req.body?.fcmToken) {
                User.updateFcmToken(user.id, req.body.fcmToken).catch(() => { });
            }
            const otpTokenBundle = await issueTokensWithOptionalDeviceSession({
                user: { ...user, permissions: resolvedPermissions },
                req,
                fcmToken: req.body?.fcmToken || null,
            });
            if (!otpTokenBundle.ok) {
                if (otpWasConsumedValid && otpTargetKey && code) {
                    await otpStoreService.restoreConsumedOtp(otpTargetKey, code).catch(() => { });
                    otpWasConsumedValid = false;
                }
                return res.status(otpTokenBundle.status).json({
                    success: false,
                    code: otpTokenBundle.code,
                    retryable: otpTokenBundle.status >= 500,
                    message: otpTokenBundle.message,
                });
            }
            const { accessToken, refreshToken, sessionId: otpSessionId, deviceSession: otpDeviceSession } = otpTokenBundle;
            if (!otpSessionId) {
                const existingTokens = Array.isArray(user.refresh_tokens) ? user.refresh_tokens : [];
                if (!existingTokens.includes(refreshToken)) existingTokens.push(refreshToken);
                await User.findByIdAndUpdate(user.id, { refresh_tokens: existingTokens.slice(-20) });
            }

            const userRoleStr = roleLower;
            const isPatientOtpUser = userRoleStr === 'patient';
            const patientOtpLangInfo = isPatientOtpUser
                ? extractPatientLanguageInfo(user, { overrideMeta: tokenMeta })
                : null;
            let resolvedUserLanguages = isPatientOtpUser
                ? patientOtpLangInfo.languages
                : (Array.isArray(user.languages) && user.languages.length > 0 ? user.languages : (tokenMeta.languages || ['English']));
            let doctorExtra = {};
            if (userRoleStr.includes('dentist') || userRoleStr.includes('doctor')) {
                try {
                    const docRec = await Dentist.findById(user.id) || await Dentist.findOne({ user_id: user.id });
                    const resolvedSpec = docRec?.speciality || docRec?.specialty || tokenMeta.specialty || '';
                    const docLanguages = docRec ? extractDoctorLanguages({ ...docRec, users: user }) : resolvedUserLanguages;
                    resolvedUserLanguages = docLanguages;
                    const docContactFields = buildContactFieldsForViewer(
                        { ...(docRec || {}), users: user },
                        { canViewPersonal: true }
                    );
                    doctorExtra = {
                        dentistId: docRec?.id || user.id,
                        userId: user.id,
                        clinicId: docRec?.clinic_id || null,
                        specialty: resolvedSpec,
                        qualification: docRec?.qualifications || docRec?.qualification || tokenMeta.qualification || getDefaultQualificationForSpecialty(resolvedSpec),
                        experienceYears: docRec?.experience_years || docRec?.experienceYears || tokenMeta.experienceYears || 5,
                        clinicName: docRec?.clinics?.clinic_name || docRec?.clinicName || tokenMeta.clinicName || '',
                        licenseNumber: docRec?.license_number || docRec?.licenseNumber || tokenMeta.licenseNumber || 'MED-LIC-REG',
                        languages: docLanguages,
                        verificationStatus: docRec?.verification_status || 'PENDING_VERIFICATION',
                        availability_status: docRec?.availability_status || 'Available',
                        isAvailable: docRec ? isDoctorRecordAvailable(docRec) : true,
                        personalPhone: docContactFields.personalPhone || '',
                        personalPhoneCountryCode: docContactFields.personalPhoneCountryCode || '+91',
                        personalPhoneFormatted: docContactFields.personalPhoneFormatted || '',
                        clinicPhone: docContactFields.clinicPhone || '',
                        clinicPhoneCountryCode: docContactFields.clinicPhoneCountryCode || '+91',
                        clinicPhoneFormatted: docContactFields.clinicPhoneFormatted || '',
                        useSameContactNumber: docContactFields.useSameContactNumber === true,
                        canViewPersonalPhone: true,
                    };
                } catch (_) { }
            }

            let clinicExtra = {};
            if (userRoleStr.includes('clinic')) {
                try {
                    const cName = (tokenMeta.clinicName || user.name || '').toString().trim();
                    const clinicRec = resolvedClinicRecordFromOtp
                        || await Clinic.findOne({ user_id: user.id })
                        || (cName ? await Clinic.findOne({ clinic_name: cName }) : null);
                    const resolvedClinicAddr = clinicRec?.clinic_address || clinicRec?.location || tokenMeta.clinicAddress || tokenMeta.location || '';
                    const resolvedClinicLat = clinicRec?.latitude ?? user.latitude ?? tokenMeta.latitude ?? null;
                    const resolvedClinicLng = clinicRec?.longitude ?? user.longitude ?? tokenMeta.longitude ?? null;
                    const completeness = evaluateClinicProfileCompleteness(clinicRec, user, tokenMeta);
                    clinicExtra = {
                        clinicId: clinicRec?.id || null,
                        clinicName: clinicRec?.clinic_name || cName,
                        clinicPhone: clinicRec?.phone || user.phone || '',
                        clinicAddress: resolvedClinicAddr,
                        clinicLocation: resolvedClinicAddr,
                        city: clinicRec?.city || user.city || tokenMeta.city || '',
                        state: clinicRec?.state || user.state || tokenMeta.state || '',
                        pincode: clinicRec?.pincode || user.pincode || tokenMeta.pincode || '',
                        latitude: resolvedClinicLat !== null && Number.isFinite(Number(resolvedClinicLat)) ? Number(resolvedClinicLat) : null,
                        longitude: resolvedClinicLng !== null && Number.isFinite(Number(resolvedClinicLng)) ? Number(resolvedClinicLng) : null,
                        coverImageUrl: clinicRec?.coverImageUrl || clinicRec?.cover_image_url || tokenMeta.coverImageUrl || '',
                        departments: Array.isArray(clinicRec?.departments) ? clinicRec.departments : (Array.isArray(clinicRec?.services) ? clinicRec.services : (Array.isArray(tokenMeta.departments) ? tokenMeta.departments : [])),
                        services: Array.isArray(clinicRec?.services) ? clinicRec.services : (Array.isArray(tokenMeta.departments) ? tokenMeta.departments : []),
                        departmentIds: Array.isArray(clinicRec?.departmentIds) ? clinicRec.departmentIds : (Array.isArray(clinicRec?.department_ids) ? clinicRec.department_ids : (Array.isArray(tokenMeta.departmentIds) ? tokenMeta.departmentIds : [])),
                        hasClinicProfile: completeness.hasClinicProfile,
                        isClinicProfileComplete: completeness.isClinicProfileComplete,
                        missingClinicProfileFields: completeness.missingClinicProfileFields,
                    };
                } catch (_) { }
            }

            const rtBundle = isSubAdminUser
                ? null
                : await tryMintSupabaseRealtimeTokenForUser(
                    { ...user, permissions: resolvedPermissions, status: effectiveStatus },
                    {
                        dentistId: doctorExtra.dentistId || null,
                        clinicId: clinicExtra.clinicId || doctorExtra.clinicId || null,
                    }
                ).catch(() => null);

            return res.json({
                success: true,
                message: 'OTP verified successfully.',
                user: {
                    id: user.id,
                    name: user.name,
                    email: sanitizeDisplayEmail(tokenMeta.emailCleared === true ? '' : (tokenMeta.contactEmail ?? user.email ?? '')),
                    role: user.role,
                    phone: user.phone,
                    city: user.city || tokenMeta.city || '',
                    pincode: user.pincode || tokenMeta.pincode || '',
                    age: user.age || tokenMeta.age || '',
                    gender: user.gender || tokenMeta.gender || '',
                    bloodGroup: user.blood_group || tokenMeta.bloodGroup || '',
                    emergencyContact: user.emergency_contact || tokenMeta.emergencyContact || '',
                    languages: resolvedUserLanguages,
                    preferredLanguage: isPatientOtpUser
                        ? patientOtpLangInfo.preferredLanguage
                        : String(
                            user.preferred_language ||
                            tokenMeta.preferredLanguage ||
                            resolvedUserLanguages[0] ||
                            ''
                        ).trim(),
                    preferred_language: isPatientOtpUser
                        ? patientOtpLangInfo.preferredLanguage
                        : String(
                            user.preferred_language ||
                            tokenMeta.preferredLanguage ||
                            resolvedUserLanguages[0] ||
                            ''
                        ).trim(),
                    profilePhoto: user.biometric_token || null,
                    isProfileComplete: isPatientProfileComplete(user, tokenMeta),
                    permissions: resolvedPermissions,
                    status: effectiveStatus,
                    districtIds: resolvedDistrictIds,
                    districts: resolvedDistricts,
                    assignedDistricts: resolvedDistricts,
                    ...doctorExtra,
                    ...clinicExtra
                },
                accessToken,
                refreshToken,
                ...(otpSessionId ? { sessionId: otpSessionId, deviceSession: otpDeviceSession } : {}),
                ...(rtBundle ? {
                    realtimeToken: rtBundle.realtimeToken,
                    realtimeTokenExpiresAt: rtBundle.realtimeTokenExpiresAt,
                } : {}),
                isAdmin: isAdmin,
                isSubAdmin: isSubAdminUser
            });
        }

        if (isReqMainAdmin || isReqSubAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Unauthorized Admin access. OTP verification alone cannot grant Admin access.'
            });
        }

        if (shouldAutoCreatePatient) {
            const canonical10 = canonicalPhone10(pNum);
            if (/^\d{10}$/.test(canonical10)) {
                // Re-check canonical mobile across variants to guarantee zero duplicate rows
                let patientUser = await User.findByMobile(canonical10);
                let isNewPatient = false;

                if (!patientUser) {
                    const cleanEmail = preResolvedSafePatientEmail || await resolveSafePatientSyntheticEmail({
                        canonical10,
                        requestedEmail: eMail,
                        UserModel: User
                    });
                    const generatedRefCode = `DG-PAT${canonical10.slice(-4)}`;
                    const metaObj = {
                        age: '',
                        gender: '',
                        bloodGroup: '',
                        emergencyContact: '',
                        city: '',
                        pincode: '',
                        languages: [],
                        preferredLanguage: '',
                        referral_code: generatedRefCode,
                        profileCompleted: false
                    };
                    const internalPass = `OTP_SECURE_${crypto.randomBytes(12).toString('hex')}`;

                    const buildPatientCreatePayload = (targetEmail) => ({
                        name: 'Patient',
                        email: targetEmail,
                        password: internalPass,
                        phone: canonical10,
                        role: 'Patient',
                        city: '',
                        pincode: '',
                        age: '',
                        gender: '',
                        languages: [],
                        referral_code: generatedRefCode,
                        device_token: JSON.stringify(metaObj),
                        biometric_token: null
                    });

                    try {
                        patientUser = await User.create(buildPatientCreatePayload(cleanEmail));
                    } catch (createErr) {
                        const errMsg = String(createErr?.message || '').toLowerCase();
                        const isUniqueEmailClash = errMsg.includes('users_email_key') ||
                            (errMsg.includes('duplicate key') && errMsg.includes('email'));
                        const canRetrySyntheticEmail = cleanEmail.endsWith('@dentaguru.internal');
                        if (isUniqueEmailClash && canRetrySyntheticEmail) {
                            const retryEmail = `user_${canonical10}_${crypto.randomBytes(4).toString('hex')}@dentaguru.internal`;
                            patientUser = await User.create(buildPatientCreatePayload(retryEmail));
                        } else {
                            throw createErr;
                        }
                    }
                    isNewPatient = true;
                }

                const { accessToken, refreshToken } = generateTokens(patientUser);
                const existingTokens = Array.isArray(patientUser.refresh_tokens) ? [...patientUser.refresh_tokens] : [];
                if (!existingTokens.includes(refreshToken)) existingTokens.push(refreshToken);
                await User.findByIdAndUpdate(patientUser.id, {
                    refresh_tokens: existingTokens.slice(-20)
                }).catch(() => null);

                const rtBundle = await tryMintSupabaseRealtimeTokenForUser(patientUser).catch(() => null);

                return res.json({
                    success: true,
                    message: 'OTP verified successfully.',
                    isNewPatient,
                    user: buildPatientUserPayload(patientUser),
                    accessToken,
                    refreshToken,
                    ...(rtBundle ? {
                        realtimeToken: rtBundle.realtimeToken,
                        realtimeTokenExpiresAt: rtBundle.realtimeTokenExpiresAt,
                    } : {}),
                    isAdmin: false,
                    isSubAdmin: false
                });
            }
        }

        res.json({
            success: true,
            verified: true,
            accountExists: false,
            isNewUser: true,
            message: 'OTP verified successfully.',
            isAdmin: false
        });
    } catch (err) {
        if (otpWasConsumedValid && otpTargetKey && code) {
            await otpStoreService.restoreConsumedOtp(otpTargetKey, code).catch(() => { });
        }
        res.status(500).json({ success: false, message: 'Verification failed.' });
    }
};

// 3b. AUTHENTICATED PATIENT PROFILE READ & DEFERRED COMPLETION UPDATE
exports.getPatientProfile = async (req, res) => {
    try {
        const userId = req.user?.id;
        if (!userId) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }
        const user = await User.findById(userId);
        if (!user) {
            return res.status(404).json({ success: false, message: 'Patient account not found.' });
        }
        return res.json({
            success: true,
            user: buildPatientUserPayload(user),
            profileRequirements: PATIENT_PROFILE_REQUIREMENTS,
        });
    } catch (err) {
        console.error('Get Patient Profile Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to load patient profile.' });
    }
};

exports.updatePatientProfile = async (req, res) => {
    try {
        const userId = req.user?.id;
        if (!userId) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }

        const existingUser = await User.findById(userId);
        if (!existingUser) {
            return res.status(404).json({ success: false, message: 'Patient account not found.' });
        }

        const roleLower = (existingUser.role || 'Patient').toString().trim().toLowerCase();
        if (roleLower && roleLower !== 'patient') {
            return res.status(403).json({
                success: false,
                message: 'Patient profile endpoint can only update Patient accounts.'
            });
        }

        const existingMeta = parseUserTokenMeta(existingUser);
        const {
            name,
            email,
            city,
            address,
            bloodGroup,
            emergencyContact,
            languages,
            preferredLanguage,
            preferred_language,
            pincode,
            age,
            gender,
            profilePhoto,
            removeProfilePhoto,
            completeProfile
        } = req.body || {};

        const incomingPreferredLang = preferredLanguage !== undefined ? preferredLanguage : preferred_language;
        const requireComplete = completeProfile !== false;
        const wantsRemovePhoto = removeProfilePhoto === true || String(removeProfilePhoto || '').trim().toLowerCase() === 'true';

        const nextPincode = pincode !== undefined
            ? String(pincode || '').trim()
            : String(existingUser.pincode || existingMeta.pincode || '').trim();
        const nextAge = age !== undefined
            ? String(age || '').trim()
            : String(existingUser.age || existingMeta.age || '').trim();
        const nextGender = gender !== undefined
            ? String(gender || '').trim()
            : String(existingUser.gender || existingMeta.gender || '').trim();
        const incomingPhoto = wantsRemovePhoto
            ? ''
            : (profilePhoto !== undefined && profilePhoto !== null
                ? String(profilePhoto).trim()
                : '');
        const safePatientFolderId = String(existingUser.id || userId || 'patient').replace(/[^a-zA-Z0-9_-]/g, '');
        let resolvedUploadedPhotoUrl = '';
        if (!wantsRemovePhoto && incomingPhoto.length > 0 && incomingPhoto.toLowerCase() !== 'null') {
            const photoResolution = await resolveAndUploadProfilePhoto(incomingPhoto, {
                roleFolder: `patients/${safePatientFolderId}`,
                storageService: supabaseStorageService
            });
            if (!photoResolution.ok) {
                return res.status(photoResolution.status || 400).json({
                    success: false,
                    code: photoResolution.code || 'PROFILE_IMAGE_ERROR',
                    message: photoResolution.message || 'Failed to process profile image.'
                });
            }
            resolvedUploadedPhotoUrl = String(photoResolution.photoUrl || incomingPhoto).trim();
        }
        const existingPhotoUrl = String(existingUser.biometric_token || existingMeta.profilePhoto || '').trim();
        const nextPhoto = wantsRemovePhoto
            ? ''
            : (resolvedUploadedPhotoUrl.length > 0 ? resolvedUploadedPhotoUrl : existingPhotoUrl);
        const nextName = name !== undefined
            ? String(name || '').trim()
            : String(existingUser.name || existingMeta.name || '').trim();
        const nextAddress = address !== undefined
            ? String(address || '').trim()
            : String(existingUser.address || existingMeta.address || '').trim();
        const nextBloodGroup = bloodGroup !== undefined
            ? String(bloodGroup || '').trim()
            : String(existingUser.blood_group || existingMeta.bloodGroup || '').trim();
        const hasIncomingLanguageUpdate = languages !== undefined || incomingPreferredLang !== undefined;
        let nextLanguages;
        if (languages !== undefined) {
            nextLanguages = parseLanguageList(languages);
            if (nextLanguages.length === 0 && incomingPreferredLang !== undefined) {
                nextLanguages = parseLanguageList(incomingPreferredLang);
            }
        } else if (incomingPreferredLang !== undefined) {
            nextLanguages = parseLanguageList(incomingPreferredLang);
        } else {
            nextLanguages = extractPatientLanguageInfo(existingUser, { overrideMeta: existingMeta }).languages;
        }
        const nextPreferredLanguage = hasIncomingLanguageUpdate
            ? (nextLanguages.length > 0 ? nextLanguages.join(', ') : '')
            : extractPatientLanguageInfo(existingUser, { overrideMeta: existingMeta }).preferredLanguage;

        if (requireComplete) {
            if (PATIENT_PROFILE_REQUIREMENTS.requireProfileImage && (!nextPhoto || nextPhoto.toLowerCase() === 'null')) {
                return res.status(400).json({ success: false, message: 'Profile image is required.' });
            }
            if (PATIENT_PROFILE_REQUIREMENTS.requireFullName && (!nextName || nextName.toLowerCase() === 'patient' || nextName.toLowerCase() === 'null')) {
                return res.status(400).json({ success: false, message: 'Full name is required.' });
            }
            if (PATIENT_PROFILE_REQUIREMENTS.requireAddress && (!nextAddress || nextAddress.toLowerCase() === 'null')) {
                return res.status(400).json({ success: false, message: 'Address is required.' });
            }
            if ((PATIENT_PROFILE_REQUIREMENTS.requirePincode || nextPincode.length > 0) && !/^\d{6}$/.test(nextPincode)) {
                return res.status(400).json({ success: false, message: 'Please enter a valid 6-digit pincode.' });
            }
            const ageInt = parseInt(nextAge, 10);
            if ((PATIENT_PROFILE_REQUIREMENTS.requireAge || nextAge.length > 0) && (!/^\d+$/.test(nextAge) || Number.isNaN(ageInt) || ageInt < 1 || ageInt > 120)) {
                return res.status(400).json({ success: false, message: 'Please enter a valid age between 1 and 120.' });
            }
            if (PATIENT_PROFILE_REQUIREMENTS.requireGender && (!nextGender || nextGender.toLowerCase() === 'null')) {
                return res.status(400).json({ success: false, message: 'Gender selection is required.' });
            }
            if (PATIENT_PROFILE_REQUIREMENTS.requirePreferredLanguage && nextLanguages.length === 0) {
                return res.status(400).json({ success: false, message: 'Please select at least one preferred language.' });
            }
            if (PATIENT_PROFILE_REQUIREMENTS.requireBloodGroup && (!nextBloodGroup || nextBloodGroup.toLowerCase() === 'null')) {
                return res.status(400).json({ success: false, message: 'Blood group selection is required.' });
            }
        } else {
            if (nextPincode.length > 0 && !/^\d{6}$/.test(nextPincode)) {
                return res.status(400).json({ success: false, message: 'Please enter a valid 6-digit pincode.' });
            }
            if (nextAge.length > 0) {
                const ageInt = parseInt(nextAge, 10);
                if (!/^\d+$/.test(nextAge) || Number.isNaN(ageInt) || ageInt < 1 || ageInt > 120) {
                    return res.status(400).json({ success: false, message: 'Please enter a valid age between 1 and 120.' });
                }
            }
        }

        const nextCity = city !== undefined && city !== null && String(city).trim().length > 0
            ? String(city).trim()
            : String(existingUser.city || existingMeta.city || '').trim();
        const nextState = req.body?.state !== undefined && req.body?.state !== null && String(req.body.state).trim().length > 0
            ? String(req.body.state).trim()
            : String(existingUser.state || existingMeta.state || '').trim();
        const incomingDistrictId = (req.body?.districtId || req.body?.district_id || '').toString().trim();
        const incomingDistrict = (req.body?.district || '').toString().trim();

        const resolvedDist = District.resolveDistrictFromLocation({
            districtId: incomingDistrictId || (city === undefined && pincode === undefined && !incomingDistrict ? (existingUser.district_id || existingMeta.districtId) : ''),
            district: incomingDistrict || (city === undefined && pincode === undefined && !incomingDistrictId ? (existingUser.district || existingMeta.district) : ''),
            city: nextCity,
            state: nextState,
            pincode: nextPincode
        });

        const nextMeta = {
            ...existingMeta,
            name: nextName || existingUser.name,
            age: nextAge,
            gender: nextGender,
            pincode: nextPincode,
            city: nextCity,
            state: resolvedDist.state || nextState,
            district: resolvedDist.districtName || incomingDistrict || '',
            districtId: resolvedDist.districtId || null,
            district_id: resolvedDist.districtId || null,
            districtIdentificationStatus: resolvedDist.isVerified ? 'VERIFIED' : 'UNVERIFIED',
            address: nextAddress,
            bloodGroup: nextBloodGroup,
            languages: nextLanguages,
            preferredLanguage: nextPreferredLanguage,
            ...(nextPhoto ? { profilePhoto: nextPhoto } : {})
        };
        if (wantsRemovePhoto) {
            delete nextMeta.profilePhoto;
        }
        const computedProfileComplete = isPatientProfileComplete(
            {
                ...existingUser,
                name: nextName || existingUser.name,
                age: nextAge,
                gender: nextGender,
                pincode: nextPincode,
                address: nextAddress,
                blood_group: nextBloodGroup,
                languages: nextLanguages,
                biometric_token: wantsRemovePhoto ? null : (nextPhoto || existingUser.biometric_token || null)
            },
            nextMeta
        );
        nextMeta.profileCompleted = computedProfileComplete;

        const updatePayload = {
            pincode: nextPincode,
            age: nextAge,
            gender: nextGender,
            device_token: JSON.stringify(nextMeta)
        };
        if (wantsRemovePhoto) {
            updatePayload.biometric_token = null;
        } else if (nextPhoto.length > 0) {
            updatePayload.biometric_token = nextPhoto;
        }
        if (email !== undefined && email !== null) {
            const cleanEmail = String(email).trim().toLowerCase();
            if (cleanEmail.length > 0) {
                const emailRegex = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
                if (!emailRegex.test(cleanEmail)) {
                    return res.status(400).json({ success: false, message: 'Please enter a valid email address.' });
                }
                const currentEmailLower = String(existingUser.email || '').trim().toLowerCase();
                if (cleanEmail !== currentEmailLower) {
                    const conflictingUser = await User.findOne({ email: cleanEmail }).catch(() => null);
                    if (conflictingUser && String(conflictingUser.id) !== String(existingUser.id)) {
                        return res.status(409).json({ success: false, message: 'This email address is already registered to another account.' });
                    }
                    updatePayload.email = cleanEmail;
                }
            }
        }
        if (name !== undefined && String(name).trim().length > 0) {
            updatePayload.name = String(name).trim();
        }
        if (nextCity.length > 0) {
            updatePayload.city = nextCity;
        }
        if ((resolvedDist.state || nextState).length > 0) {
            updatePayload.state = resolvedDist.state || nextState;
        }
        if (address !== undefined && address !== null && String(address).trim().length > 0) {
            updatePayload.address = String(address).trim();
        }
        if (bloodGroup !== undefined && bloodGroup !== null) {
            const cleanBg = String(bloodGroup).trim();
            if (cleanBg.length > 0) {
                updatePayload.blood_group = cleanBg;
            }
        }
        if (emergencyContact !== undefined && emergencyContact !== null && String(emergencyContact).trim().length > 0) {
            updatePayload.emergency_contact = String(emergencyContact).trim();
        }
        if (hasIncomingLanguageUpdate) {
            updatePayload.languages = nextLanguages;
        }

        let updatedUser = null;
        try {
            updatedUser = await User.findByIdAndUpdate(existingUser.id, {
                ...updatePayload,
                ...(resolvedDist.districtId ? { district_id: resolvedDist.districtId, district: resolvedDist.districtName } : {})
            });
        } catch (primaryUpdateErr) {
            const msg = String(primaryUpdateErr?.message || '').toLowerCase();
            if (msg.includes('column') || msg.includes('schema cache') || msg.includes('district')) {
                updatedUser = await User.findByIdAndUpdate(existingUser.id, updatePayload);
            } else {
                throw primaryUpdateErr;
            }
        }
        if (!updatedUser) {
            return res.status(500).json({
                success: false,
                message: 'Failed to persist patient profile changes.'
            });
        }
        if (wantsRemovePhoto && existingPhotoUrl && /^https?:\/\//i.test(existingPhotoUrl)) {
            try {
                const bucketMarker = '/storage/v1/object/public/dentaguru-storage/';
                const markerIdx = existingPhotoUrl.indexOf(bucketMarker);
                if (markerIdx !== -1) {
                    const storageObjPath = decodeURIComponent(existingPhotoUrl.slice(markerIdx + bucketMarker.length).split('?')[0]);
                    const allowedPrefixes = [
                        `avatars/${safePatientFolderId}/`,
                        `patients/${safePatientFolderId}/`,
                        `profile-photos/patients/${safePatientFolderId}/`
                    ];
                    if (allowedPrefixes.some((p) => storageObjPath.startsWith(p))) {
                        await supabaseStorageService.deleteFile(storageObjPath, supabaseStorageService.defaultBucket).catch(() => {});
                    }
                }
            } catch (_) {}
        }
        return res.json({
            success: true,
            message: 'Patient profile saved successfully.',
            user: buildPatientUserPayload(updatedUser)
        });
    } catch (err) {
        console.error('Update Patient Profile Error:', err.message);
        res.status(500).json({ success: false, message: err.message || 'Failed to update patient profile.' });
    }
};

// Shared strict allowlisted self-profile updater for Main Admin and Clinic Manager accounts
const FORBIDDEN_SELF_PROFILE_FIELDS = [
    'role',
    'permissions',
    'status',
    'is_active',
    'isActive',
    'refresh_tokens',
    'refreshTokens',
    'password',
    'id',
    '_id',
    'userId',
    'user_id'
];

async function updateRestrictedSelfProfile(req, res, { allowedRoles, roleLabel, includeManagerMeta = false }) {
    try {
        const userId = req.user?.id;
        if (!userId) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }

        const body = (req.body && typeof req.body === 'object') ? req.body : {};

        // Explicitly reject privilege-escalation or immutable account field attempts
        for (const forbiddenKey of FORBIDDEN_SELF_PROFILE_FIELDS) {
            if (Object.prototype.hasOwnProperty.call(body, forbiddenKey) && body[forbiddenKey] !== undefined) {
                return res.status(403).json({
                    success: false,
                    message: `Forbidden: Field '${forbiddenKey}' cannot be modified via profile update.`
                });
            }
        }

        const existingUser = await User.findById(userId);
        if (!existingUser) {
            return res.status(404).json({ success: false, message: `${roleLabel} account not found.` });
        }

        const existingStatus = String(existingUser.status || 'ACTIVE').trim().toUpperCase();
        if (existingStatus === 'INACTIVE' || existingStatus === 'DEACTIVATED' || existingStatus === 'SUSPENDED') {
            return res.status(403).json({ success: false, message: 'Account is inactive and cannot be updated.' });
        }

        const roleLower = String(existingUser.role || '').trim().toLowerCase();
        if (!allowedRoles.includes(roleLower)) {
            return res.status(403).json({
                success: false,
                message: `Access Denied: Only ${roleLabel} accounts can use this profile endpoint.`
            });
        }

        const existingMeta = parseUserTokenMeta(existingUser);
        const nextName = body.name !== undefined
            ? String(body.name || '').trim()
            : String(existingUser.name || existingMeta.name || '').trim();
        const nextPhone = body.phone !== undefined
            ? String(body.phone || '').trim()
            : String(existingUser.phone || existingMeta.phone || '').trim();
        const rawLocation = body.location !== undefined ? body.location : body.city;
        const nextLocation = rawLocation !== undefined
            ? String(rawLocation || '').trim()
            : String(existingUser.city || existingMeta.location || existingMeta.city || '').trim();
        const shouldRemovePhoto = body.removeProfilePhoto === true ||
            String(body.removeProfilePhoto || '').trim().toLowerCase() === 'true';
        const existingPhotoUrl = String(existingUser.biometric_token || existingMeta.profilePhoto || '').trim();
        const incomingPhoto = body.profilePhoto !== undefined && body.profilePhoto !== null
            ? String(body.profilePhoto).trim()
            : '';
        const safeUserIdForAvatar = String(existingUser.id || '').replace(/[^a-zA-Z0-9_-]/g, '') || 'user';
        let resolvedIncomingPhoto = '';
        if (!shouldRemovePhoto && incomingPhoto.length > 0 && incomingPhoto.toLowerCase() !== 'null') {
            const photoResolution = await resolveAndUploadProfilePhoto(incomingPhoto, {
                roleFolder: safeUserIdForAvatar,
                storageService: supabaseStorageService
            });
            if (!photoResolution.ok) {
                return res.status(photoResolution.status || 400).json({
                    success: false,
                    code: photoResolution.code || 'PROFILE_IMAGE_ERROR',
                    message: photoResolution.message || 'Failed to process profile image.'
                });
            }
            resolvedIncomingPhoto = String(photoResolution.photoUrl || incomingPhoto).trim();
        }
        const nextPhoto = shouldRemovePhoto
            ? ''
            : (resolvedIncomingPhoto.length > 0 ? resolvedIncomingPhoto : existingPhotoUrl);

        if (!nextName || nextName.length < 2 || nextName.length > 120) {
            return res.status(400).json({
                success: false,
                message: 'Valid name between 2 and 120 characters is required.'
            });
        }

        const phoneDigits = nextPhone.replace(/[^0-9]/g, '');
        if (!nextPhone || phoneDigits.length < 7 || phoneDigits.length > 15 || !/^[0-9+\-\s()]+$/.test(nextPhone)) {
            return res.status(400).json({
                success: false,
                message: 'Please enter a valid phone number (7 to 15 digits).'
            });
        }

        if (nextLocation.length > 160) {
            return res.status(400).json({
                success: false,
                message: 'Location must be 160 characters or fewer.'
            });
        }

        const nextMeta = {
            ...existingMeta,
            name: nextName,
            phone: nextPhone,
            location: nextLocation,
            city: nextLocation,
            ...(includeManagerMeta ? { managerName: nextName } : {}),
            ...(nextPhoto ? { profilePhoto: nextPhoto } : {})
        };
        if (shouldRemovePhoto) {
            delete nextMeta.profilePhoto;
        }

        // Strictly allowlisted database columns only — NEVER writes role, permissions, or status
        const updatePayload = {
            name: nextName,
            phone: nextPhone,
            city: nextLocation,
            device_token: JSON.stringify(nextMeta)
        };
        if (shouldRemovePhoto) {
            updatePayload.biometric_token = null;
        } else if (nextPhoto.length > 0) {
            updatePayload.biometric_token = nextPhoto;
        }

        const updatedUser = await User.findByIdAndUpdate(existingUser.id, updatePayload);
        if (!updatedUser) {
            return res.status(500).json({
                success: false,
                message: `Failed to persist ${roleLabel.toLowerCase()} profile changes.`
            });
        }

        // Best-effort cleanup of replaced/deleted avatar stored in dentaguru-storage for this user
        const storageRemovedUrl = (shouldRemovePhoto || (resolvedIncomingPhoto && resolvedIncomingPhoto !== existingPhotoUrl))
            ? existingPhotoUrl
            : '';
        if (storageRemovedUrl && storageRemovedUrl.includes('/dentaguru-storage/')) {
            try {
                const marker = '/dentaguru-storage/';
                const rawPath = storageRemovedUrl.split(marker)[1]?.split('?')[0] || '';
                const decodedPath = decodeURIComponent(rawPath).replace(/^\/+/, '');
                if (decodedPath && safeUserIdForAvatar && (decodedPath.startsWith(`avatars/${safeUserIdForAvatar}/`) || decodedPath.startsWith(`patients/${safeUserIdForAvatar}/`))) {
                    await supabaseStorageService.deleteFile(decodedPath, 'dentaguru-storage').catch(() => { });
                }
            } catch (_) { }
        }

        // Best-effort sync of safe display metadata to Supabase Auth
        try {
            await supabaseAdmin.auth.admin.updateUserById(existingUser.id, {
                user_metadata: {
                    name: nextName,
                    phone: nextPhone,
                    location: nextLocation,
                    city: nextLocation,
                    ...(includeManagerMeta ? { managerName: nextName } : {})
                }
            });
        } catch (_) { }

        return res.json({
            success: true,
            message: `${roleLabel} profile updated successfully.`,
            user: {
                id: updatedUser.id || existingUser.id,
                name: updatedUser.name || nextName,
                email: sanitizeDisplayEmail(updatedUser.email || existingUser.email || ''),
                phone: updatedUser.phone || nextPhone,
                role: updatedUser.role || existingUser.role,
                status: updatedUser.status || existingUser.status || 'ACTIVE',
                city: updatedUser.city || nextLocation,
                location: nextLocation,
                profilePhoto: shouldRemovePhoto ? null : (updatedUser.biometric_token || nextPhoto || null),
                ...(includeManagerMeta ? { managerName: updatedUser.name || nextName } : {})
            }
        });
    } catch (err) {
        console.error(`Update ${roleLabel} Profile Error:`, err.message);
        return res.status(500).json({
            success: false,
            message: err.message || `Failed to update ${roleLabel.toLowerCase()} profile.`
        });
    }
}

exports.updateAdminProfile = async (req, res) => updateRestrictedSelfProfile(req, res, {
    allowedRoles: ['admin', 'primaryadmin', 'primary_admin', 'superadmin', 'super_admin'],
    roleLabel: 'Admin',
    includeManagerMeta: false
});

exports.updateClinicManagerProfile = async (req, res) => updateRestrictedSelfProfile(req, res, {
    allowedRoles: ['clinic', 'clinic_admin', 'clinic_manager'],
    roleLabel: 'Clinic Manager',
    includeManagerMeta: true
});

// 4. FORGOT PASSWORD (Request Reset OTP)
exports.forgotPassword = async (req, res) => {
    const { email, phone } = req.body;
    try {
        const identifier = (email || phone || '').trim();
        if (!identifier) {
            return res.status(400).json({ success: false, message: 'Email address or phone number is required.' });
        }

        if (!ensureAuthorizedStagingOtp(req, res)) {
            return;
        }

        let user = identifier.includes('@')
            ? await User.findOne({ email: identifier.toLowerCase() }).catch(() => null)
            : null;
        if (!user) {
            user = await User.findByMobile(identifier).catch(() => null);
        }
        if (!user) {
            user = await User.findOne({ phone: identifier }).catch(() => null);
        }

        if (!user) {
            return res.status(404).json({ success: false, message: 'No registered account found with that email or phone number.' });
        }

        if (!ensureAuthorizedStagingOtp(req, res, user.phone || null)) {
            return;
        }

        const otpDeliveryMode = (process.env.OTP_DELIVERY_MODE || '').trim().toLowerCase();
        const hasMsg91ServerKey = Boolean((process.env.MSG91_AUTHKEY || process.env.MSG91_AUTH_KEY || '').trim());
        const useMsg91WidgetPreflight = !isOnScreenOtpTestMode() &&
            hasMsg91ServerKey &&
            (otpDeliveryMode === 'msg91_widget' ||
                req.body?.provider === 'msg91_widget' ||
                req.body?.widgetMode === true);
        if (useMsg91WidgetPreflight) {
            const adminCheck = evaluateMainAdminAuthorization({
                user,
                normalizedPhone: user.phone ? normalizeAdminPhone(user.phone) : '',
                isPhoneAuth: Boolean(user.phone)
            });
            const isAdmin = adminCheck.authorized;
            const isSubAdmin = Boolean(isSubAdminRole(user.role) && isAccountActive(user, parseUserTokenMeta(user)));
            return res.json({
                success: true,
                deliveryMode: 'msg91_widget',
                message: 'Ready to send OTP via MSG91 widget.',
                isAdmin: isAdmin,
                ...(isSubAdmin ? { isSubAdmin: true } : {})
            });
        }

        const realOtp = generateRandomOtp();
        if (user.phone && user.phone.length >= 10) {
            const pStore = await otpStoreService.requestAndStoreOtp(user.phone, realOtp);
            if (!pStore.allowed) {
                return res.status(pStore.status || 429).json({
                    success: false,
                    ...(pStore.reason ? { reason: pStore.reason, code: `OTP_${pStore.reason}` } : {}),
                    ...(Number.isFinite(Number(pStore.remainingSeconds)) && Number(pStore.remainingSeconds) > 0
                        ? {
                            remainingSeconds: Number(pStore.remainingSeconds),
                            retryAfterSeconds: Number(pStore.remainingSeconds),
                        }
                        : {}),
                    message: pStore.message
                });
            }
        }
        if (user.email && !user.email.endsWith('@dentaguru.internal')) {
            const eStore = await otpStoreService.requestAndStoreOtp(user.email, realOtp);
            if (!eStore.allowed && (!user.phone || user.phone.length < 10)) {
                return res.status(eStore.status || 429).json({
                    success: false,
                    ...(eStore.reason ? { reason: eStore.reason, code: `OTP_${eStore.reason}` } : {}),
                    ...(Number.isFinite(Number(eStore.remainingSeconds)) && Number(eStore.remainingSeconds) > 0
                        ? {
                            remainingSeconds: Number(eStore.remainingSeconds),
                            retryAfterSeconds: Number(eStore.remainingSeconds),
                        }
                        : {}),
                    message: eStore.message
                });
            }
        }

        let smsSent = false;
        let smsError = null;
        if (user.phone && user.phone.length >= 10) {
            const smsResult = await sendRealSmsOtp(user.phone, realOtp);
            smsSent = Boolean(smsResult.success || smsResult.simulated);
            if (!smsSent) smsError = smsResult.error;
        }

        let emailSent = false;
        if (user.email && user.email.includes('@') && !user.email.endsWith('@dentaguru.internal')) {
            try {
                await sendOtpEmail(user.email, realOtp, true);
                emailSent = true;
            } catch (e) {
                console.error('Password reset email warning:', e.message);
            }
        }

        if (!smsSent && !emailSent) {
            if (user.phone) await otpStoreService.invalidateOtp(user.phone, true).catch(() => { });
            if (user.email) await otpStoreService.invalidateOtp(user.email, true).catch(() => { });
            return res.status(502).json({
                success: false,
                message: smsError || 'Failed to dispatch password reset verification code.'
            });
        }

        // Local Testing-Only On-Screen OTP Response for Forgot Password (never active in production)
        if (isOnScreenOtpTestMode() && (!user.phone || isPhoneAllowedForOnScreenOtp(user.phone))) {
            return res.json({
                success: true,
                message: 'Password reset verification code ready on screen (testing mode).',
                otp: realOtp,
                deliveryMode: 'on_screen'
            });
        }

        res.json({
            success: true,
            message: 'Password reset verification code sent. Please check your SMS/email.'
        });
    } catch (err) {
        console.error('Forgot Password Error:', err.message);
        res.status(500).json({ success: false, message: 'Server error requesting password reset.' });
    }
};

// 5. RESET PASSWORD (Confirm OTP & Update Password in Supabase DB)
exports.resetPassword = async (req, res) => {
    const { email, phone, code, newPassword, msg91AccessToken, accessToken } = req.body;
    try {
        const cleanEmail = String(email || '').trim().toLowerCase();
        const cleanPhone = String(phone || '').trim();
        const rawMsg91Token = String(msg91AccessToken || accessToken || '').trim();
        // Use ONE canonical target identifier for both OTP verification and user lookup
        // to prevent identifier-precedence mismatch account takeover (supplying victim email + attacker phone).
        const primaryIdentifier = cleanPhone || cleanEmail;
        if (!primaryIdentifier) {
            return res.status(400).json({ success: false, message: 'Email address or phone number is required.' });
        }
        if (!newPassword || newPassword.trim().length < 6) {
            return res.status(400).json({ success: false, message: 'New password must be at least 6 characters.' });
        }

        const otpTargetKey = normalizeKey(primaryIdentifier);
        let otpVerification;
        if (rawMsg91Token) {
            otpVerification = await verifyMsg91WidgetAccessToken(rawMsg91Token, {
                expectedPhone: cleanPhone,
                expectedEmail: cleanEmail
            });
        } else {
            otpVerification = await verifyStoredOtp(otpTargetKey, code);
        }
        if (!otpVerification || !otpVerification.valid) {
            return res.status(400).json({
                success: false,
                message: otpVerification?.message || 'Invalid or expired reset OTP code.'
            });
        }

        let user = null;
        if (cleanPhone) {
            user = await User.findByMobile(cleanPhone).catch(() => null)
                || await User.findOne({ phone: cleanPhone }).catch(() => null);
            // If email was also supplied, require it to belong to the SAME verified phone user
            if (user && cleanEmail && String(user.email || '').trim().toLowerCase() !== cleanEmail) {
                return res.status(400).json({
                    success: false,
                    message: 'Provided email does not match the verified phone account.'
                });
            }
        } else {
            user = await User.findOne({ email: cleanEmail }).catch(() => null);
        }

        if (!user) {
            return res.status(404).json({ success: false, message: 'User account not found.' });
        }

        const userStatus = String(user.status || 'ACTIVE').trim().toUpperCase();
        if (user.is_deleted || user.deleted_at || ['INACTIVE', 'DEACTIVATED', 'SUSPENDED', 'BLOCKED', 'DELETED'].includes(userStatus)) {
            return res.status(403).json({
                success: false,
                code: 'ACCOUNT_DEACTIVATED',
                message: 'Access Denied: This account has been deactivated or deleted.'
            });
        }

        // Assert that the resolved user's phone or email matches the OTP-verified key
        const userPhoneKey = user.phone ? normalizeKey(user.phone) : '';
        const userEmailKey = user.email ? normalizeKey(user.email) : '';
        if (otpTargetKey !== userPhoneKey && otpTargetKey !== userEmailKey) {
            return res.status(403).json({
                success: false,
                message: 'OTP verification target does not match the requested account.'
            });
        }

        // Update password in Supabase PostgreSQL, sync Supabase Auth, and revoke all prior refresh tokens & device sessions
        await User.findByIdAndUpdate(user.id, {
            password: newPassword.trim(),
            refresh_tokens: []
        });
        try {
            if (supabaseAdmin?.auth?.admin?.updateUserById) {
                await supabaseAdmin.auth.admin.updateUserById(user.id, { password: newPassword.trim() });
            }
        } catch (_) { }
        await deviceSessionService.revokeAllSessionsForUser({
            userId: user.id,
            reason: 'PASSWORD_RESET',
        }).catch(() => { });

        console.log(`✅ Password reset successfully in Supabase DB for user: ${user.email}`);

        res.json({
            success: true,
            message: '🎉 Your password has been reset successfully! You can now log in with your new password.'
        });
    } catch (err) {
        console.error('Reset Password Error:', err.message);
        res.status(500).json({ success: false, message: 'Server error resetting password.' });
    }
};

// (Active exports.refreshToken with Sub-Admin revocation enforcement is defined in section 7 above.)

// 5. UPDATE BIOMETRIC TOKEN (Stored in device_token JSON so it NEVER overwrites profilePhoto in biometric_token column)
exports.saveBiometric = async (req, res) => {
    const { biometricToken } = req.body;
    try {
        await User.findByIdAndUpdate(req.user.id, { biometricToken: biometricToken || null });
        res.json({ success: true, message: 'Biometric token configured successfully.' });
    } catch (err) {
        res.status(500).json({ success: false, message: 'Failed to configure biometrics.' });
    }
};

// 6. UPDATE FCM DEVICE TOKEN (Firebase Push Notifications — non-destructive merge + per-device session storage)
exports.updateFcmToken = async (req, res) => {
    const { fcmToken } = req.body;
    if (!fcmToken || typeof fcmToken !== 'string' || !fcmToken.trim()) {
        return res.status(400).json({ success: false, message: 'fcmToken is required.' });
    }
    try {
        const cleanFcm = fcmToken.trim();
        await User.updateFcmToken(req.user.id, cleanFcm);
        if (req.user?.sessionId) {
            await deviceSessionService.updateSessionFcmToken({
                sessionId: req.user.sessionId,
                userId: req.user.id,
                fcmToken: cleanFcm,
            });
        }
        res.json({ success: true, message: 'FCM device token updated successfully.' });
    } catch (err) {
        res.status(500).json({ success: false, message: 'Failed to update FCM token.' });
    }
};

// 6b. MULTI-DEVICE SESSION MANAGEMENT (Strictly authenticated & owner-scoped to req.user.id)

// GET /api/v1/auth/sessions — List all active devices for the authenticated account
exports.getActiveSessions = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }
        const result = await deviceSessionService.listActiveSessionsForUser(
            req.user.id,
            req.user.sessionId || null
        );
        if (!result.ok) {
            return res.status(result.status).json({
                success: false,
                code: result.code,
                message: result.message,
            });
        }
        return res.json({
            success: true,
            currentSessionId: req.user.sessionId || null,
            count: result.sessions.length,
            sessions: result.sessions,
        });
    } catch (_) {
        return res.status(500).json({ success: false, message: 'Failed to load active device sessions.' });
    }
};

// POST /api/v1/auth/logout — Revoke ONLY the current device session derived from the verified JWT (preserves all other devices)
exports.logoutCurrentDevice = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }
        const bodyFcm = typeof req.body?.fcmToken === 'string'
            ? req.body.fcmToken.trim()
            : (typeof req.headers?.['x-fcm-token'] === 'string' ? req.headers['x-fcm-token'].trim() : '');
        const targetSid = String(req.user.sessionId || '').trim();
        let revokedFcmToken = null;
        let revoked = false;

        if (targetSid) {
            const result = await deviceSessionService.revokeSession({
                sessionId: targetSid,
                userId: req.user.id,
                reason: 'LOGOUT',
            });
            if (!result.ok && !result.tableMissing && result.status !== 404) {
                return res.status(result.status).json({
                    success: false,
                    code: result.code,
                    message: result.message,
                });
            }
            revoked = Boolean(result.ok);
            revokedFcmToken = result?.revokedFcmToken || null;
        }

        const fcmToDetach = bodyFcm || revokedFcmToken;
        if (fcmToDetach) {
            await User.removeFcmToken(req.user.id, fcmToDetach).catch(() => { });
        }

        return res.json({
            success: true,
            revoked,
            fcmDetached: Boolean(fcmToDetach),
            ...(targetSid ? { sessionId: targetSid } : {}),
            message: targetSid
                ? 'Logged out from current device successfully.'
                : 'Logged out from current device.',
        });
    } catch (_) {
        return res.status(500).json({ success: false, message: 'Failed to log out current device.' });
    }
};

// DELETE /api/v1/auth/sessions/:sessionId — Remotely log out a selected device belonging to req.user.id
exports.revokeDeviceSession = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }
        const targetSid = String(req.params?.sessionId || '').trim();
        if (!targetSid) {
            return res.status(400).json({ success: false, message: 'sessionId is required.' });
        }
        const isSelf = Boolean(req.user.sessionId && targetSid === String(req.user.sessionId).trim());
        const result = await deviceSessionService.revokeSession({
            sessionId: targetSid,
            userId: req.user.id,
            reason: isSelf ? 'LOGOUT' : 'REMOTE_REVOKE',
        });
        if (!result.ok) {
            return res.status(result.status).json({
                success: false,
                code: result.code,
                message: result.message,
            });
        }
        if (result.revokedFcmToken) {
            await User.removeFcmToken(req.user.id, result.revokedFcmToken).catch(() => { });
        }
        return res.json({
            success: true,
            sessionId: targetSid,
            revokedCurrentDevice: isSelf,
            message: isSelf ? 'Current device logged out.' : 'Device logged out remotely.',
        });
    } catch (_) {
        return res.status(500).json({ success: false, message: 'Failed to log out selected device.' });
    }
};

// POST /api/v1/auth/sessions/logout-all — Revoke all active device sessions for req.user.id
exports.logoutAllDevices = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({ success: false, message: 'Authentication required.' });
        }
        const keepCurrent = req.body?.keepCurrent === true;
        const result = await deviceSessionService.revokeAllSessionsForUser({
            userId: req.user.id,
            exceptSessionId: keepCurrent ? (req.user.sessionId || null) : null,
            reason: 'LOGOUT_ALL',
        });
        if (!result.ok) {
            return res.status(result.status).json({
                success: false,
                code: result.code,
                message: result.message,
            });
        }
        if (!keepCurrent) {
            await User.clearAllFcmTokens(req.user.id).catch(() => { });
        }
        return res.json({
            success: true,
            revokedCount: result.revokedCount,
            keepCurrent,
            message: keepCurrent
                ? 'Logged out from all other devices.'
                : 'Logged out from all devices.',
        });
    } catch (_) {
        return res.status(500).json({ success: false, message: 'Failed to log out all devices.' });
    }
};

// 7. SUPABASE AUTH USER SYNC
exports.supabaseAuthSync = async (req, res) => {
    const { supabaseToken, name, phone, role } = req.body;
    if (!supabaseToken) {
        return res.status(400).json({ success: false, message: 'supabaseToken is required.' });
    }

    try {
        const { data: { user: sbUser }, error } = await supabase.auth.getUser(supabaseToken);
        if (error || !sbUser) {
            return res.status(401).json({ success: false, message: 'Invalid Supabase Auth token.' });
        }

        let dbUser = await User.findOne({ email: sbUser.email });
        if (!dbUser) {
            const rawSyncRole = String(role || sbUser.user_metadata?.role || 'Patient').trim();
            const lowerSyncRole = rawSyncRole.toLowerCase();
            const ALLOWED_SYNC_ROLES = new Set(['patient', 'dentist', 'doctor', 'clinic', 'clinic_admin']);
            if (!ALLOWED_SYNC_ROLES.has(lowerSyncRole)) {
                return res.status(403).json({
                    success: false,
                    code: 'UNAUTHORIZED_ROLE_SYNC',
                    message: 'Privileged roles cannot be created via public Supabase identity sync.'
                });
            }
            const canonicalSyncRole = (lowerSyncRole === 'dentist' || lowerSyncRole === 'doctor')
                ? 'DOCTOR'
                : (lowerSyncRole.startsWith('clinic') ? 'Clinic' : 'Patient');
            dbUser = await User.create({
                name: name || sbUser.user_metadata?.full_name || sbUser.email.split('@')[0],
                email: sbUser.email,
                password: `sb_${crypto.randomBytes(16).toString('hex')}`,
                phone: phone || sbUser.phone || `+1000${crypto.randomInt(1000000, 9999999)}`,
                role: canonicalSyncRole
            });
        }

        const syncStatus = String(dbUser.status || 'ACTIVE').trim().toUpperCase();
        if (['INACTIVE', 'DEACTIVATED', 'SUSPENDED', 'BLOCKED'].includes(syncStatus)) {
            return res.status(403).json({
                success: false,
                code: 'ACCOUNT_DEACTIVATED',
                message: 'Access Denied: Your account has been deactivated.'
            });
        }

        const { accessToken, refreshToken } = generateTokens(dbUser);
        const existingTokens = Array.isArray(dbUser.refresh_tokens) ? [...dbUser.refresh_tokens] : [];
        existingTokens.push(refreshToken);
        await User.findByIdAndUpdate(dbUser.id, { refresh_tokens: existingTokens.slice(-10) });

        res.json({
            success: true,
            message: 'Supabase identity synced successfully.',
            user: {
                id: dbUser.id,
                name: dbUser.name,
                email: dbUser.email,
                role: dbUser.role,
                phone: dbUser.phone
            },
            accessToken,
            refreshToken
        });
    } catch (err) {
        console.error('Supabase Auth Sync Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to sync Supabase Auth identity.' });
    }
};

exports._resolveAndUploadProfilePhoto = resolveAndUploadProfilePhoto;
exports._PATIENT_PROFILE_REQUIREMENTS = PATIENT_PROFILE_REQUIREMENTS;
exports._evaluateMainAdminAuthorization = evaluateMainAdminAuthorization;
exports._getConfiguredEnvAdminPhones = getConfiguredEnvAdminPhones;
exports._isMainAdminRole = isMainAdminRole;
exports._isAccountActive = isAccountActive;
exports._verifyMsg91WidgetAccessToken = verifyMsg91WidgetAccessToken;
exports._setMsg91VerifyAccessTokenOverride = (fn) => {
    msg91VerifyAccessTokenOverride = fn;
};



registerLazyModule("controllers/authController", module.exports);
export default module.exports;
