// Auto-ported from backend/src/utils/doctorContactPrivacyHelper.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from './doctorClinicLocationHelper.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "./doctorClinicLocationHelper": return __dep_0;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/doctorContactPrivacyHelper`);
  }
}

/**
 * GS HEALTH — Doctor Personal & Clinic Contact Number Privacy Helper
 *
 * Enforces strict backend privacy & separation of:
 *   - personal_phone / personal_phone_country_code (Admin, authorized GS Health team, and Doctor self ONLY)
 *   - clinic_phone / clinic_phone_country_code     (Public contact number visible to patients)
 *
 * Security invariants:
 *   1. Personal phone is NEVER returned in public/patient/other-doctor/clinic API responses.
 *   2. Missing clinic_phone NEVER falls back to personal_phone or login phone (`users.phone`).
 *   3. Nested `users.phone` and `users.device_token` are stripped for unauthorized viewers.
 *   4. Existing login/OTP mobile number (`users.phone`) is preserved untouched.
 */

const { parseUserDeviceMeta } = require('./doctorClinicLocationHelper');

const MAIN_ADMIN_ROLES = new Set([
    'admin',
    'superadmin',
    'super_admin',
    'primaryadmin',
    'primary_admin',
]);

const COMPANY_TEAM_ROLES = new Set([
    'sub-admin',
    'subadmin',
    'sub_admin',
    'coordinator',
    'gs_team',
    'gs_health_team',
    'company_admin',
]);

const PERSONAL_CONTACT_ALLOWED_PERMS = new Set([
    'ALL',
    'DOCTOR_PERSONAL_CONTACT_VIEW',
    'DENTIST_MANAGE',
]);

/**
 * Sanitizes a user/doctor email for display and API responses.
 * Returns empty string for internal/synthetic/default placeholder emails
 * (such as `user_<phone>@dentaguru.internal`, `doctor@dentaguru.com`, `patient@dentaguru.com`)
 * so unentered email fields are never auto-populated on Doctor Dashboard or profiles.
 */
function sanitizeDisplayEmail(rawEmail) {
    const trimmed = String(rawEmail ?? '').trim();
    if (!trimmed) return '';
    const lower = trimmed.toLowerCase();
    if (
        lower === 'null' ||
        lower === 'undefined' ||
        lower === 'none' ||
        lower === 'n/a' ||
        lower === 'na' ||
        lower.endsWith('@dentaguru.internal') ||
        lower.endsWith('@gshealth.internal') ||
        lower.endsWith('@placeholder.local') ||
        lower === 'doctor@dentaguru.com' ||
        lower === 'patient@dentaguru.com' ||
        lower === 'clinic@dentaguru.com' ||
        lower === 'no-email@dentaguru.com' ||
        lower === 'noreply@dentaguru.com'
    ) {
        return '';
    }
    return trimmed;
}

function normalizeCountryCode(raw, defaultCode = '+91') {
    const str = String(raw ?? '').trim();
    if (!str) return defaultCode;
    const digits = str.replace(/[^0-9]/g, '');
    if (!digits || digits.length > 4) return defaultCode;
    return `+${digits}`;
}

function isValidCountryCode(raw) {
    const str = String(raw ?? '').trim();
    if (!str) return false;
    return /^\+\d{1,4}$/.test(str);
}

/**
 * Normalizes and validates a contact phone number + country code independently.
 * Does NOT log phone numbers.
 */
function validateContactPhone(rawPhone, rawCountryCode = '+91', options = {}) {
    const { required = false, fieldLabel = 'Contact Number' } = options;
    const countryCode = normalizeCountryCode(rawCountryCode, '+91');
    if (rawCountryCode !== undefined && rawCountryCode !== null && String(rawCountryCode).trim() !== '' && !isValidCountryCode(countryCode)) {
        return {
            ok: false,
            countryCode: '+91',
            number: '',
            formatted: '',
            e164: '',
            message: `Invalid country code for ${fieldLabel}.`,
        };
    }

    const rawStr = String(rawPhone ?? '').trim();
    if (!rawStr) {
        if (required) {
            return {
                ok: false,
                countryCode,
                number: '',
                formatted: '',
                e164: '',
                message: `${fieldLabel} is required.`,
            };
        }
        return {
            ok: true,
            countryCode: '',
            number: '',
            formatted: '',
            e164: '',
            message: null,
        };
    }

    let digits = rawStr.replace(/[^0-9]/g, '');
    const ccDigits = countryCode.replace('+', '');
    // Strip leading country code if user pasted full number matching the selected country code
    if (ccDigits === '91' && digits.length === 12 && digits.startsWith('91')) {
        digits = digits.slice(2);
    } else if (ccDigits === '91' && digits.length === 11 && digits.startsWith('0')) {
        digits = digits.slice(1);
    } else if (ccDigits && digits.length > 10 && digits.startsWith(ccDigits)) {
        const stripped = digits.slice(ccDigits.length);
        if (stripped.length >= 7 && stripped.length <= 12) {
            digits = stripped;
        }
    }

    if (ccDigits === '91') {
        if (!/^[6-9]\d{9}$/.test(digits)) {
            return {
                ok: false,
                countryCode,
                number: '',
                formatted: '',
                e164: '',
                message: `Please enter a valid 10-digit Indian mobile number for ${fieldLabel}.`,
            };
        }
    } else if (!/^\d{7,15}$/.test(digits)) {
        return {
            ok: false,
            countryCode,
            number: '',
            formatted: '',
            e164: '',
            message: `Please enter a valid mobile number (7–15 digits) for ${fieldLabel}.`,
        };
    }

    return {
        ok: true,
        countryCode,
        number: digits,
        formatted: `${countryCode} ${digits}`,
        e164: `${countryCode}${digits}`,
        message: null,
    };
}

function formatContactNumber(number, countryCode = '+91') {
    const cleanNum = String(number || '').replace(/[^0-9]/g, '');
    if (!cleanNum) return '';
    const cc = normalizeCountryCode(countryCode, '+91');
    const ccDigits = cc.replace('+', '');
    const localNum = (ccDigits === '91' && cleanNum.length === 12 && cleanNum.startsWith('91'))
        ? cleanNum.slice(2)
        : cleanNum;
    return `${cc} ${localNum}`;
}

/**
 * Checks if the requesting user is strictly authorized to view a doctor's Personal Contact Number:
 * - Main Admin (Admin / SuperAdmin / PrimaryAdmin)
 * - Authorized GS Health Company Team / Sub-Admin holding explicit DOCTOR_PERSONAL_CONTACT_VIEW or DENTIST_MANAGE (or ALL)
 * - The Doctor themselves viewing/editing their own profile
 *
 * Explicitly DENIES: Patients, other Doctors, Clinics, unauthorized Sub-Admins, and unauthenticated callers.
 */
function canViewDoctorPersonalPhone(req, doctorRecord = null) {
    const user = req?.user;
    if (!user || !user.id) return false;

    const roleLower = String(user.role || '').trim().toLowerCase();
    if (MAIN_ADMIN_ROLES.has(roleLower)) {
        return true;
    }

    if (COMPANY_TEAM_ROLES.has(roleLower)) {
        const perms = Array.isArray(user.permissions)
            ? user.permissions.map((p) => String(p || '').trim().toUpperCase())
            : [];
        return perms.some((p) => PERSONAL_CONTACT_ALLOWED_PERMS.has(p));
    }

    if ((roleLower === 'doctor' || roleLower === 'dentist') && doctorRecord) {
        const callerId = String(user.id).trim();
        const uObj = Array.isArray(doctorRecord.users)
            ? (doctorRecord.users[0] || {})
            : (doctorRecord.users || doctorRecord.user || {});
        const docIds = [
            doctorRecord.user_id,
            doctorRecord.userId,
            uObj.id,
            doctorRecord.id,
        ]
            .filter(Boolean)
            .map((v) => String(v).trim());
        return docIds.includes(callerId);
    }

    return false;
}

/**
 * Extracts separate Personal & Clinic contact details from dedicated columns (when present)
 * or `users.device_token` JSON (`doctorContacts`).
 *
 * Backward compatibility:
 * - Legacy doctors with ONLY `users.phone` have that number treated strictly as personal/login phone.
 * - `clinic_phone` NEVER falls back to `personal_phone` or `users.phone`.
 */
function extractDoctorContactInfo(doctorRecord) {
    if (!doctorRecord || typeof doctorRecord !== 'object') {
        return {
            personalPhone: '',
            personalPhoneCountryCode: '+91',
            personalPhoneFormatted: '',
            clinicPhone: '',
            clinicPhoneCountryCode: '+91',
            clinicPhoneFormatted: '',
            clinicContactAvailable: false,
            useSameContactNumber: false,
            hasExplicitContactConfig: false,
        };
    }

    const uObj = Array.isArray(doctorRecord.users)
        ? (doctorRecord.users[0] || {})
        : (doctorRecord.users || doctorRecord.user || {});
    const uMeta = parseUserDeviceMeta(uObj.device_token || doctorRecord.device_token);
    const storedContacts = (uMeta && typeof uMeta.doctorContacts === 'object' && uMeta.doctorContacts)
        ? uMeta.doctorContacts
        : {};

    const rawPersonalNum = String(
        doctorRecord.personal_phone ??
        doctorRecord.personalPhone ??
        storedContacts.personal_phone ??
        storedContacts.personalPhone ??
        ''
    ).trim();
    const rawPersonalCc = normalizeCountryCode(
        doctorRecord.personal_phone_country_code ??
        doctorRecord.personalPhoneCountryCode ??
        storedContacts.personal_phone_country_code ??
        storedContacts.personalPhoneCountryCode ??
        '+91'
    );

    const rawClinicNum = String(
        doctorRecord.clinic_phone ??
        doctorRecord.clinicPhone ??
        storedContacts.clinic_phone ??
        storedContacts.clinicPhone ??
        ''
    ).trim();
    const rawClinicCc = normalizeCountryCode(
        doctorRecord.clinic_phone_country_code ??
        doctorRecord.clinicPhoneCountryCode ??
        storedContacts.clinic_phone_country_code ??
        storedContacts.clinicPhoneCountryCode ??
        '+91'
    );

    const hasExplicitContactConfig = Boolean(
        rawPersonalNum ||
        rawClinicNum ||
        storedContacts.hasExplicitContactConfig === true ||
        doctorRecord.personal_phone !== undefined ||
        doctorRecord.clinic_phone !== undefined
    );

    // Backward compatibility: for legacy doctors with NO explicit contact config yet,
    // treat their existing login/account phone (`users.phone`) as personal ONLY — NEVER as clinic_phone.
    // Once a doctor has explicit contact config (`hasExplicitContactConfig === true`),
    // NEVER fall back to login `users.phone` when `personal_phone` was left empty or cleared!
    const legacyLoginPhone = String(uObj.phone || '').trim();
    const effectivePersonalRaw = hasExplicitContactConfig
        ? rawPersonalNum
        : (rawPersonalNum || legacyLoginPhone);
    const personalParsed = effectivePersonalRaw
        ? validateContactPhone(effectivePersonalRaw, rawPersonalCc, { required: false })
        : { ok: true, number: '', countryCode: rawPersonalCc, formatted: '' };
    const personalPhone = personalParsed.ok && personalParsed.number
        ? personalParsed.number
        : effectivePersonalRaw.replace(/[^0-9]/g, '');
    const personalPhoneCountryCode = personalPhone ? rawPersonalCc : '+91';
    const personalPhoneFormatted = personalPhone ? formatContactNumber(personalPhone, personalPhoneCountryCode) : '';

    // Clinic phone strictly from explicit clinic_phone field — NEVER falls back to personal/login phone!
    const clinicParsed = rawClinicNum
        ? validateContactPhone(rawClinicNum, rawClinicCc, { required: false })
        : { ok: true, number: '', countryCode: rawClinicCc, formatted: '' };
    const clinicPhone = clinicParsed.ok && clinicParsed.number
        ? clinicParsed.number
        : rawClinicNum.replace(/[^0-9]/g, '');
    const clinicPhoneCountryCode = clinicPhone ? rawClinicCc : '+91';
    const clinicPhoneFormatted = clinicPhone ? formatContactNumber(clinicPhone, clinicPhoneCountryCode) : '';

    const explicitSameFlag =
        doctorRecord.use_same_contact_number ??
        doctorRecord.useSameContactNumber ??
        storedContacts.use_same_contact_number ??
        storedContacts.useSameContactNumber;
    const useSameContactNumber = typeof explicitSameFlag === 'boolean'
        ? explicitSameFlag
        : Boolean(
            personalPhone &&
            clinicPhone &&
            personalPhone === clinicPhone &&
            personalPhoneCountryCode === clinicPhoneCountryCode
        );

    return {
        personalPhone,
        personalPhoneCountryCode,
        personalPhoneFormatted,
        clinicPhone,
        clinicPhoneCountryCode,
        clinicPhoneFormatted,
        clinicContactAvailable: Boolean(clinicPhone),
        useSameContactNumber,
        hasExplicitContactConfig,
        hasExplicitPersonalPhone: Boolean(rawPersonalNum),
    };
}

/**
 * Builds the contact payload strictly scoped to viewer authorization.
 * - Unauthorized viewers NEVER receive personal_phone or personal_phone_country_code.
 * - `phone` is ALWAYS set strictly to the public clinic phone (empty string when missing — NEVER personal phone).
 */
function buildContactFieldsForViewer(doctorRecord, { canViewPersonal = false } = {}) {
    const info = extractDoctorContactInfo(doctorRecord);
    const publicFields = {
        phone: info.clinicPhoneFormatted,
        clinic_phone: info.clinicPhone,
        clinicPhone: info.clinicPhone,
        clinic_phone_country_code: info.clinicPhone ? info.clinicPhoneCountryCode : '',
        clinicPhoneCountryCode: info.clinicPhone ? info.clinicPhoneCountryCode : '',
        clinicPhoneFormatted: info.clinicPhoneFormatted,
        clinicContactAvailable: info.clinicContactAvailable,
        canViewPersonalPhone: Boolean(canViewPersonal),
    };

    if (!canViewPersonal) {
        return publicFields;
    }

    return {
        ...publicFields,
        personal_phone: info.personalPhone,
        personalPhone: info.personalPhone,
        personal_phone_country_code: info.personalPhone ? info.personalPhoneCountryCode : '',
        personalPhoneCountryCode: info.personalPhone ? info.personalPhoneCountryCode : '',
        personalPhoneFormatted: info.personalPhoneFormatted,
        use_same_contact_number: info.useSameContactNumber,
        useSameContactNumber: info.useSameContactNumber,
        hasExplicitContactConfig: info.hasExplicitContactConfig,
        hasExplicitPersonalPhone: info.hasExplicitPersonalPhone,
    };
}

/**
 * Strips private user fields (login/personal phone, raw device_token JSON containing doctorContacts, password, tokens)
 * from nested `users` objects before sending doctor/appointment records to non-authorized viewers.
 */
function sanitizeNestedDoctorUserForViewer(uObj, { canViewPersonal = false } = {}) {
    if (!uObj || typeof uObj !== 'object') return {};
    const copy = { ...uObj };
    delete copy.password;
    delete copy.refresh_tokens;
    if (Object.prototype.hasOwnProperty.call(copy, 'email')) {
        copy.email = sanitizeDisplayEmail(copy.email);
    }
    if (!canViewPersonal) {
        delete copy.phone;
        delete copy.personal_phone;
        delete copy.personalPhone;
        delete copy.personal_phone_country_code;
        delete copy.personalPhoneCountryCode;
        delete copy.emergency_contact;
        delete copy.device_token;
    }
    return copy;
}

/**
 * Resolves the public Clinic Contact Number for an appointment, clinic, or referral.
 *
 * Strictly enforces doctor personal-number privacy:
 *   1. Explicit clinic record phone (`clinic.phone`, `dentistClinic.phone`, `explicitClinicPhone`)
 *   2. Explicit public doctor clinic contact (`extractDoctorContactInfo(dentist).clinicPhone`)
 *   3. Standalone Clinic account owner's `users.phone` ONLY when the owner is a Clinic account
 *      (NEVER an individual Doctor's private `personal_phone` or login `users.phone`).
 */
function _isClinicAccountRole(role) {
    const r = String(role || '').trim().toLowerCase();
    return r === 'clinic' || r === 'clinic_admin';
}

function _isDoctorAccountRole(role) {
    const r = String(role || '').trim().toLowerCase();
    return r === 'doctor' || r === 'dentist';
}

function _extractStandaloneClinicOwnerPhone(clinicRec, dentistUserIds = new Set()) {
    if (!clinicRec || typeof clinicRec !== 'object') return '';
    const owner = Array.isArray(clinicRec.users)
        ? (clinicRec.users[0] || null)
        : (clinicRec.users && typeof clinicRec.users === 'object' ? clinicRec.users : null);
    if (!owner) return '';
    const ownerPhone = String(owner.phone || '').trim();
    if (!ownerPhone) return '';

    const ownerRole = String(owner.role || '').trim();
    const ownerId = String(owner.id || clinicRec.user_id || '').trim();
    // Never treat an individual doctor's user phone as a public clinic phone
    if (_isDoctorAccountRole(ownerRole)) return '';
    if (ownerId && dentistUserIds.has(ownerId) && !_isClinicAccountRole(ownerRole)) return '';
    if (ownerRole && !_isClinicAccountRole(ownerRole)) return '';
    return ownerPhone;
}

function resolvePublicClinicPhone({
    clinic = null,
    dentistClinic = null,
    dentist = null,
    explicitClinicPhone = '',
} = {}) {
    const docContacts = dentist && typeof dentist === 'object'
        ? extractDoctorContactInfo(dentist)
        : null;

    const dentistUserObj = dentist && typeof dentist === 'object'
        ? (Array.isArray(dentist.users) ? (dentist.users[0] || {}) : (dentist.users || dentist.user || {}))
        : {};
    const dentistUserIds = new Set(
        [dentist?.user_id, dentist?.userId, dentistUserObj?.id]
            .filter(Boolean)
            .map((v) => String(v).trim())
    );

    const candidateRaw = String(
        clinic?.phone ||
        dentistClinic?.phone ||
        explicitClinicPhone ||
        docContacts?.clinicPhoneFormatted ||
        docContacts?.clinicPhone ||
        _extractStandaloneClinicOwnerPhone(clinic, dentistUserIds) ||
        _extractStandaloneClinicOwnerPhone(dentistClinic, dentistUserIds) ||
        ''
    ).trim();

    if (!candidateRaw) {
        return {
            clinicPhone: '',
            clinicPhoneCountryCode: '',
            clinicPhoneFormatted: '',
            clinicContactAvailable: false,
        };
    }

    // If it already came formatted from docContacts, reuse its parsed values directly
    if (docContacts?.clinicPhone &&
        (candidateRaw === docContacts.clinicPhoneFormatted || candidateRaw === docContacts.clinicPhone)) {
        return {
            clinicPhone: docContacts.clinicPhone,
            clinicPhoneCountryCode: docContacts.clinicPhoneCountryCode || '+91',
            clinicPhoneFormatted: docContacts.clinicPhoneFormatted,
            clinicContactAvailable: true,
        };
    }

    // Detect explicit country code prefix if present (e.g. "+91 9876543210" or "+1 5551234567")
    const ccMatch = candidateRaw.match(/^(\+\d{1,4})\s*(.+)$/);
    const rawCc = ccMatch ? ccMatch[1] : '+91';
    const rawNum = ccMatch ? ccMatch[2] : candidateRaw;
    const parsed = validateContactPhone(rawNum, rawCc, { required: false });
    const digits = parsed.ok && parsed.number ? parsed.number : rawNum.replace(/[^0-9]/g, '');
    if (!digits) {
        return {
            clinicPhone: '',
            clinicPhoneCountryCode: '',
            clinicPhoneFormatted: '',
            clinicContactAvailable: false,
        };
    }
    const cc = parsed.ok && parsed.countryCode ? parsed.countryCode : normalizeCountryCode(rawCc, '+91');
    const formatted = formatContactNumber(digits, cc);
    return {
        clinicPhone: digits,
        clinicPhoneCountryCode: cc,
        clinicPhoneFormatted: formatted,
        clinicContactAvailable: true,
    };
}

/**
 * Sanitizes an enriched appointment record so patients/unauthorized viewers
 * NEVER see the doctor's personal phone or nested `dentist.users.phone`,
 * while preserving the public clinic contact number cleanly.
 */
function sanitizeAppointmentDoctorForViewer(apptRecord, req) {
    if (!apptRecord || typeof apptRecord !== 'object') return apptRecord;
    const dentistObj = apptRecord.dentist && typeof apptRecord.dentist === 'object'
        ? apptRecord.dentist
        : null;
    const clinicObj = apptRecord.clinic && typeof apptRecord.clinic === 'object'
        ? apptRecord.clinic
        : null;
    const dentistClinicObj = dentistObj?.clinics && typeof dentistObj.clinics === 'object'
        ? dentistObj.clinics
        : null;
    const resolvedClinic = resolvePublicClinicPhone({
        clinic: clinicObj,
        dentistClinic: dentistClinicObj,
        dentist: dentistObj,
        explicitClinicPhone: apptRecord.clinicPhoneFormatted || apptRecord.clinic_phone || apptRecord.clinicPhone || '',
    });

    const canViewPersonal = canViewDoctorPersonalPhone(req, dentistObj);
    if (canViewPersonal) {
        const authCopy = { ...apptRecord };
        if (resolvedClinic.clinicContactAvailable) {
            authCopy.clinic_phone = authCopy.clinic_phone || resolvedClinic.clinicPhoneFormatted;
            authCopy.clinicPhone = authCopy.clinicPhone || resolvedClinic.clinicPhone;
            authCopy.clinicPhoneFormatted = authCopy.clinicPhoneFormatted || resolvedClinic.clinicPhoneFormatted;
            authCopy.clinic_contact_number = authCopy.clinic_contact_number || resolvedClinic.clinicPhoneFormatted;
            if (authCopy.clinic && typeof authCopy.clinic === 'object') {
                authCopy.clinic = { ...authCopy.clinic, phone: authCopy.clinic.phone || resolvedClinic.clinicPhoneFormatted };
                delete authCopy.clinic.users;
            }
        }
        return authCopy;
    }

    const copy = { ...apptRecord };
    const docContacts = dentistObj ? extractDoctorContactInfo(dentistObj) : null;
    const publicClinicPhone = resolvedClinic.clinicPhoneFormatted || docContacts?.clinicPhoneFormatted || '';
    const publicClinicDigits = resolvedClinic.clinicPhone || docContacts?.clinicPhone || '';

    copy.clinic_phone = publicClinicPhone;
    copy.clinicPhone = publicClinicDigits;
    copy.clinicPhoneFormatted = publicClinicPhone;
    copy.clinic_contact_number = publicClinicPhone;
    copy.clinicContactAvailable = Boolean(publicClinicPhone);

    if (copy.clinic && typeof copy.clinic === 'object') {
        const cleanClinic = { ...copy.clinic };
        delete cleanClinic.users;
        cleanClinic.phone = publicClinicPhone;
        copy.clinic = cleanClinic;
    }

    if (dentistObj) {
        const cleanDentist = { ...dentistObj };
        delete cleanDentist.personal_phone;
        delete cleanDentist.personalPhone;
        delete cleanDentist.personal_phone_country_code;
        delete cleanDentist.personalPhoneCountryCode;
        cleanDentist.phone = docContacts?.clinicPhoneFormatted || publicClinicPhone;
        cleanDentist.clinic_phone = docContacts?.clinicPhone || publicClinicDigits;
        cleanDentist.clinicPhone = docContacts?.clinicPhone || publicClinicDigits;
        cleanDentist.clinicPhoneFormatted = docContacts?.clinicPhoneFormatted || publicClinicPhone;
        cleanDentist.clinicContactAvailable = Boolean(docContacts?.clinicContactAvailable || publicClinicPhone);
        if (cleanDentist.users) {
            cleanDentist.users = sanitizeNestedDoctorUserForViewer(cleanDentist.users, { canViewPersonal: false });
        }
        if (cleanDentist.clinics && typeof cleanDentist.clinics === 'object') {
            const cleanDocClinic = { ...cleanDentist.clinics };
            delete cleanDocClinic.users;
            cleanDocClinic.phone = publicClinicPhone;
            cleanDentist.clinics = cleanDocClinic;
        }
        copy.dentist = cleanDentist;
    }

    if (copy.selectedDoctor && typeof copy.selectedDoctor === 'object') {
        const cleanSel = { ...copy.selectedDoctor };
        delete cleanSel.personal_phone;
        delete cleanSel.personalPhone;
        delete cleanSel.personal_phone_country_code;
        delete cleanSel.personalPhoneCountryCode;
        cleanSel.phone = docContacts?.clinicPhoneFormatted || publicClinicPhone;
        cleanSel.clinicPhone = docContacts?.clinicPhone || publicClinicDigits;
        cleanSel.clinicPhoneFormatted = docContacts?.clinicPhoneFormatted || publicClinicPhone;
        cleanSel.clinicContactAvailable = Boolean(docContacts?.clinicContactAvailable || publicClinicPhone);
        copy.selectedDoctor = cleanSel;
    }

    if (Object.prototype.hasOwnProperty.call(copy, 'dentist_phone')) {
        copy.dentist_phone = docContacts?.clinicPhoneFormatted || publicClinicPhone;
    }
    if (Object.prototype.hasOwnProperty.call(copy, 'doctorPhone')) {
        copy.doctorPhone = docContacts?.clinicPhoneFormatted || publicClinicPhone;
    }
    delete copy.doctorPersonalPhone;
    delete copy.personal_phone;
    delete copy.personal_phone_country_code;
    return copy;
}

/**
 * Helper to build the `doctorContacts` metadata object for persistence in `users.device_token`
 * (and optional dedicated columns when approved via SQL migration).
 */
function buildStoredDoctorContactsObject({
    personalPhone,
    personalPhoneCountryCode = '+91',
    clinicPhone,
    clinicPhoneCountryCode = '+91',
    useSameContactNumber = false,
}) {
    const cleanPersonal = String(personalPhone || '').replace(/[^0-9]/g, '');
    const cleanPersonalCc = normalizeCountryCode(personalPhoneCountryCode, '+91');
    const cleanClinic = String(clinicPhone || '').replace(/[^0-9]/g, '');
    const cleanClinicCc = normalizeCountryCode(clinicPhoneCountryCode, '+91');
    return {
        personal_phone: cleanPersonal,
        personal_phone_country_code: cleanPersonal ? cleanPersonalCc : '',
        clinic_phone: cleanClinic,
        clinic_phone_country_code: cleanClinic ? cleanClinicCc : '',
        use_same_contact_number: Boolean(useSameContactNumber),
        hasExplicitContactConfig: true,
        updatedAt: new Date().toISOString(),
    };
}

module.exports = {
    sanitizeDisplayEmail,
    normalizeCountryCode,
    isValidCountryCode,
    validateContactPhone,
    formatContactNumber,
    canViewDoctorPersonalPhone,
    extractDoctorContactInfo,
    buildContactFieldsForViewer,
    sanitizeNestedDoctorUserForViewer,
    resolvePublicClinicPhone,
    sanitizeAppointmentDoctorForViewer,
    buildStoredDoctorContactsObject,
};


registerLazyModule("utils/doctorContactPrivacyHelper", module.exports);
export default module.exports;
