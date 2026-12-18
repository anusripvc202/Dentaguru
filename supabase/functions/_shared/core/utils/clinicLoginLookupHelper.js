// Auto-ported from backend/src/utils/clinicLoginLookupHelper.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../models/Schemas.js';
import __dep_1 from './accountStatusHelper.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../models/Schemas": return __dep_0;
    case "./accountStatusHelper": return __dep_1;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/clinicLoginLookupHelper`);
  }
}

const { canonicalPhone10 } = require('../models/Schemas');
const { isRecordDeleted } = require('./accountStatusHelper');

/**
 * Normalize any mobile number input (+91, 0091, 91, leading 0, spaces, hyphens)
 * into a canonical 10-digit Indian mobile key (or digits-only fallback for non-IN numbers).
 */
function normalizeLoginPhone(rawPhone) {
    const clean = String(rawPhone || '').trim();
    if (!clean) return { raw: '', digits: '', canonical10: '' };
    const digits = clean.replace(/[^0-9]/g, '');
    const canonical10 = canonicalPhone10(clean);
    return { raw: clean, digits, canonical10 };
}

/**
 * Classify a raw database or requested role string into canonical portal buckets.
 */
function classifyAccountRole(rawRole) {
    const r = String(rawRole || '').trim().toLowerCase();
    if (!r) return '';
    if (
        r === 'sub-admin' ||
        r === 'subadmin' ||
        r === 'sub_admin' ||
        r === 'coordinator' ||
        r === 'district_coordinator' ||
        r.includes('sub-admin') ||
        r.includes('subadmin') ||
        r.includes('sub_admin') ||
        r.includes('coordinator')
    ) {
        return 'sub-admin';
    }
    if (
        r === 'admin' ||
        r === 'superadmin' ||
        r === 'super_admin' ||
        r === 'primaryadmin' ||
        r === 'primary_admin' ||
        r.includes('admin')
    ) {
        return 'admin';
    }
    if (r.includes('clinic')) return 'clinic';
    if (r.includes('dentist') || r.includes('doctor')) return 'doctor';
    if (r.includes('patient')) return 'patient';
    return r;
}

function getFriendlyRoleLabel(roleBucket) {
    switch (roleBucket) {
        case 'clinic':
            return 'Clinic';
        case 'doctor':
            return 'Doctor';
        case 'patient':
            return 'Patient';
        case 'admin':
            return 'Admin';
        case 'sub-admin':
            return 'Coordinator';
        default:
            return roleBucket || 'User';
    }
}

function parseDeviceMetaSafe(userRecord) {
    if (!userRecord || typeof userRecord.device_token !== 'string') return {};
    const raw = userRecord.device_token.trim();
    if (!raw.startsWith('{')) return {};
    try {
        const parsed = JSON.parse(raw);
        return parsed && typeof parsed === 'object' ? parsed : {};
    } catch (_) {
        return {};
    }
}

function isUserActiveCandidate(u) {
    if (!u || isRecordDeleted(u)) return false;
    const st = String(u.status || 'ACTIVE').trim().toUpperCase();
    return !['INACTIVE', 'DEACTIVATED', 'SUSPENDED', 'BLOCKED', 'DELETED'].includes(st);
}

function phonesMatchCanonical(phoneA, phoneB) {
    const a = normalizeLoginPhone(phoneA);
    const b = normalizeLoginPhone(phoneB);
    if (!a.digits || !b.digits) return false;
    if (a.canonical10 && b.canonical10 && a.canonical10.length >= 10 && b.canonical10.length >= 10) {
        return a.canonical10 === b.canonical10;
    }
    return a.digits === b.digits;
}

/**
 * Evaluate whether an existing Clinic account has all required profile details completed.
 * Never triggers New Registration — used only to prompt completing missing fields on the existing record.
 */
function evaluateClinicProfileCompleteness(clinicRec, user = {}, tokenMeta = {}) {
    const missingFields = [];
    const clinicName = String(
        clinicRec?.clinic_name || clinicRec?.clinicName || tokenMeta?.clinicName || user?.name || ''
    ).trim();
    const clinicAddress = String(
        clinicRec?.clinic_address || clinicRec?.location || tokenMeta?.clinicAddress || tokenMeta?.location || ''
    ).trim();
    const city = String(clinicRec?.city || user?.city || tokenMeta?.city || '').trim();
    const pincode = String(clinicRec?.pincode || user?.pincode || tokenMeta?.pincode || '').trim();
    const departments = Array.isArray(clinicRec?.departments) && clinicRec.departments.length > 0
        ? clinicRec.departments
        : (Array.isArray(clinicRec?.services) && clinicRec.services.length > 0
            ? clinicRec.services
            : (Array.isArray(tokenMeta?.departments) ? tokenMeta.departments : []));

    if (!clinicName || clinicName.toLowerCase() === 'clinic') missingFields.push('Clinic Name');
    if (!clinicAddress) missingFields.push('Clinic Address');
    if (!city) missingFields.push('City');
    if (!pincode) missingFields.push('Pincode');
    if (!departments || departments.length === 0) missingFields.push('Departments / Services');

    return {
        hasClinicProfile: Boolean(clinicRec && clinicRec.id),
        isClinicProfileComplete: Boolean(clinicRec && clinicRec.id) && missingFields.length === 0,
        missingClinicProfileFields: missingFields,
    };
}

function isAutoCreatedEmptyPatientStubCandidate(userRecord) {
    if (!userRecord || typeof userRecord !== 'object') return false;
    if (classifyAccountRole(userRecord.role) !== 'patient') return false;
    const nameLower = String(userRecord.name || '').trim().toLowerCase();
    if (nameLower !== 'patient' && nameLower !== '') return false;
    const emailLower = String(userRecord.email || '').trim().toLowerCase();
    if (!emailLower.endsWith('@dentaguru.internal')) return false;
    const meta = parseDeviceMetaSafe(userRecord);
    if (meta.profileCompleted === true) return false;
    const hasPersonalDetails = Boolean(
        String(userRecord.age || meta.age || '').trim() ||
        String(userRecord.gender || meta.gender || '').trim() ||
        String(userRecord.city || meta.city || '').trim() ||
        String(userRecord.pincode || meta.pincode || '').trim()
    );
    return !hasPersonalDetails;
}

/**
 * Secure, unambiguous mobile account lookup across:
 *   1. `public.users.phone` (supporting +91 / 0091 / 91 / leading 0 / spaces / hyphens)
 *   2. `public.clinics.phone` -> linked `users.id` (ONLY when linked user has Clinic role,
 *      so an individual Doctor's clinic entry is never conflated with a standalone Clinic account)
 *   3. Doctor registered `personal_phone` and `clinic_phone` (from `users.device_token.doctorContacts`
 *      and/or dedicated `public.dentists.personal_phone` / `public.dentists.clinic_phone` columns) ->
 *      resolves directly to the Doctor's linked `users` account AFTER OTP/auth verification!
 *
 * Deduplicates by `users.id` so doctors using the same number for both Personal and Clinic never trigger ambiguity.
 * Ignores accidental empty auto-created `Patient` stubs when a real Doctor/Clinic account owns that number.
 *
 * Returns one of:
 *   - { status: 'MATCHED', user, clinicRecord, matchedVia }
 *   - { status: 'ROLE_MISMATCH', code: 'ROLE_MISMATCH', requestedRoleBucket, matchedRoleBucket, matchedRoleLabel, message }
 *   - { status: 'AMBIGUOUS', code: 'AMBIGUOUS_ACCOUNT', message }
 *   - { status: 'NOT_FOUND' }
 */
async function resolveAuthenticatedAccountByPhone({
    rawPhone,
    requestedRole = '',
    User,
    Clinic,
    supabaseAdmin,
}) {
    const norm = normalizeLoginPhone(rawPhone);
    if (!norm.digits) {
        return { status: 'NOT_FOUND' };
    }

    const reqBucket = classifyAccountRole(requestedRole);
    const matchedById = new Map();
    const matchedViaById = new Map();
    const clinicByUserId = new Map();

    const addUserCandidate = (u, via = 'users.phone') => {
        if (!u || !u.id || isRecordDeleted(u)) return;
        const key = String(u.id).trim();
        if (!matchedById.has(key)) {
            matchedById.set(key, u);
            matchedViaById.set(key, via);
        }
    };

    // 1. Collect all matching rows from `public.users.phone` via Supabase
    if (supabaseAdmin && typeof supabaseAdmin.from === 'function' && norm.canonical10 && norm.canonical10.length >= 10) {
        try {
            const last4 = norm.canonical10.slice(-4);
            const { data: rows } = await supabaseAdmin
                .from('users')
                .select('*')
                .ilike('phone', `%${last4}%`)
                .limit(50);
            if (Array.isArray(rows)) {
                for (const row of rows) {
                    if (phonesMatchCanonical(row.phone, norm.raw)) {
                        addUserCandidate(row, 'users.phone');
                    }
                }
            }
        } catch (_) { }
    }

    // Fallback to User.findByMobile / User.findOne (also covers mocked unit tests)
    if (matchedById.size === 0 && User) {
        try {
            const primary = (typeof User.findByMobile === 'function' ? await User.findByMobile(norm.raw) : null)
                || (typeof User.findOne === 'function' ? await User.findOne({ phone: norm.raw }) : null)
                || (norm.canonical10 && typeof User.findOne === 'function' ? await User.findOne({ phone: norm.canonical10 }) : null);
            if (primary) addUserCandidate(primary, 'users.phone');
        } catch (_) { }
    }

    // 2. Inspect `public.clinics.phone` to resolve registered Clinic accounts whose phone
    //    is saved on the clinic profile (linked via clinics.user_id to a Clinic-role user).
    if (supabaseAdmin && typeof supabaseAdmin.from === 'function' && norm.canonical10 && norm.canonical10.length >= 10) {
        try {
            const last4 = norm.canonical10.slice(-4);
            const { data: clinicRows } = await supabaseAdmin
                .from('clinics')
                .select('*')
                .ilike('phone', `%${last4}%`)
                .limit(25);
            if (Array.isArray(clinicRows)) {
                for (const c of clinicRows) {
                    if (!c || isRecordDeleted(c)) continue;
                    if (!phonesMatchCanonical(c.phone, norm.raw)) continue;
                    const ownerUserId = String(c.user_id || '').trim();
                    if (!ownerUserId) continue;

                    let ownerUser = matchedById.get(ownerUserId) || null;
                    if (!ownerUser && User && typeof User.findById === 'function') {
                        ownerUser = await User.findById(ownerUserId).catch(() => null);
                    }
                    // Strictly require owner to be a Clinic account — never mix individual Doctor accounts with Clinic login
                    if (ownerUser && classifyAccountRole(ownerUser.role) === 'clinic' && !isRecordDeleted(ownerUser)) {
                        addUserCandidate(ownerUser, 'clinics.phone');
                        clinicByUserId.set(ownerUserId, c);
                    }
                }
            }
        } catch (_) { }
    }

    // 3. Resolve Individual Doctor accounts by their registered Personal Contact Number OR Clinic Contact Number
    //    (from `users.device_token.doctorContacts` AND forward-compatible dedicated `dentists.clinic_phone`/`personal_phone` columns).
    //    Deduplicated by `users.id` so doctors using the same number for both fields produce a single unambiguous match.
    if (supabaseAdmin && typeof supabaseAdmin.from === 'function' && norm.canonical10 && norm.canonical10.length >= 10) {
        try {
            const { data: metaMatches } = await supabaseAdmin
                .from('users')
                .select('*')
                .ilike('device_token', `%${norm.canonical10}%`)
                .limit(25);
            if (Array.isArray(metaMatches)) {
                for (const row of metaMatches) {
                    if (!row || isRecordDeleted(row)) continue;
                    if (classifyAccountRole(row.role) !== 'doctor') continue;
                    const meta = parseDeviceMetaSafe(row);
                    const dc = meta.doctorContacts || {};
                    const docClinicPhone = dc.clinic_phone || dc.clinicPhone || '';
                    const docPersonalPhone = dc.personal_phone || dc.personalPhone || '';
                    if (docClinicPhone && phonesMatchCanonical(docClinicPhone, norm.raw)) {
                        addUserCandidate(row, 'doctor.clinic_phone');
                    } else if (docPersonalPhone && phonesMatchCanonical(docPersonalPhone, norm.raw)) {
                        addUserCandidate(row, 'doctor.personal_phone');
                    }
                }
            }
        } catch (_) { }

        // Forward-compatible dedicated `dentists.clinic_phone` / `dentists.personal_phone` column lookup (if migrated)
        try {
            const last4 = norm.canonical10.slice(-4);
            const { data: dentistPhoneRows, error: dentistColErr } = await supabaseAdmin
                .from('dentists')
                .select('id, user_id, clinic_phone, personal_phone')
                .or(`clinic_phone.ilike.%${last4}%,personal_phone.ilike.%${last4}%`)
                .limit(25);
            if (!dentistColErr && Array.isArray(dentistPhoneRows)) {
                for (const dRow of dentistPhoneRows) {
                    if (!dRow || isRecordDeleted(dRow)) continue;
                    const matchedClinic = dRow.clinic_phone && phonesMatchCanonical(dRow.clinic_phone, norm.raw);
                    const matchedPersonal = dRow.personal_phone && phonesMatchCanonical(dRow.personal_phone, norm.raw);
                    if (!matchedClinic && !matchedPersonal) continue;
                    const docUserId = String(dRow.user_id || '').trim();
                    if (!docUserId) continue;
                    let docUser = matchedById.get(docUserId) || null;
                    if (!docUser && User && typeof User.findById === 'function') {
                        docUser = await User.findById(docUserId).catch(() => null);
                    }
                    if (docUser && classifyAccountRole(docUser.role) === 'doctor' && !isRecordDeleted(docUser)) {
                        addUserCandidate(docUser, matchedClinic ? 'dentists.clinic_phone' : 'dentists.personal_phone');
                    }
                }
            }
        } catch (_) { }
    }

    const allCandidates = Array.from(matchedById.values());
    const activeCandidates = allCandidates.filter(isUserActiveCandidate);
    let pool = activeCandidates.length > 0 ? activeCandidates : allCandidates;

    // If a real non-stub account (e.g., registered Doctor via clinic_phone or Clinic) shares the number
    // with an accidental empty auto-created Patient stub (`name: 'Patient'`, `profileCompleted: false`),
    // prefer the real registered account so the Doctor is never misdirected into Patient registration/dashboard.
    const nonStubCandidates = pool.filter((u) => !isAutoCreatedEmptyPatientStubCandidate(u));
    if (nonStubCandidates.length > 0) {
        pool = nonStubCandidates;
    }

    if (pool.length === 0) {
        return { status: 'NOT_FOUND' };
    }

    const hydrateMatchedUser = async (rawUser) => {
        if (!rawUser) return null;
        if (User && typeof User.findById === 'function' && rawUser.id) {
            const hydrated = await User.findById(rawUser.id).catch(() => null);
            if (hydrated) return hydrated;
        }
        return rawUser;
    };

    // 4. Role-aware unambiguous selection
    if (reqBucket) {
        const sameRoleMatches = pool.filter((u) => {
            const b = classifyAccountRole(u.role);
            if (reqBucket === 'admin') return b === 'admin' || b === 'sub-admin';
            if (reqBucket === 'sub-admin') return b === 'sub-admin' || b === 'admin';
            return b === reqBucket;
        });

        if (sameRoleMatches.length === 1) {
            const chosen = await hydrateMatchedUser(sameRoleMatches[0]);
            return {
                status: 'MATCHED',
                user: chosen,
                clinicRecord: clinicByUserId.get(String(chosen.id).trim()) || null,
                matchedVia: matchedViaById.get(String(chosen.id).trim()) || 'users.phone',
            };
        }

        if (sameRoleMatches.length > 1) {
            return {
                status: 'AMBIGUOUS',
                code: 'AMBIGUOUS_ACCOUNT',
                message: `Multiple ${getFriendlyRoleLabel(reqBucket)} accounts are linked to this mobile number. Please sign in with your registered email address or contact GS Health support.`,
            };
        }

        // Zero matches for requested role, but account(s) exist under another role!
        // Never redirect an existing account to New Registration or open the wrong dashboard.
        const adminCandidate = pool.find((u) => {
            const b = classifyAccountRole(u.role);
            return b === 'admin' || b === 'sub-admin';
        });
        if (adminCandidate && reqBucket !== 'admin' && reqBucket !== 'sub-admin') {
            const chosen = await hydrateMatchedUser(adminCandidate);
            return {
                status: 'MATCHED',
                user: chosen,
                clinicRecord: null,
                matchedVia: matchedViaById.get(String(chosen.id).trim()) || 'users.phone',
            };
        }

        // If user selected Clinic tab, NEVER silently log them into a Patient or Individual Doctor account as a Clinic!
        if (reqBucket === 'clinic') {
            const otherBucket = classifyAccountRole(pool[0].role);
            const otherLabel = getFriendlyRoleLabel(otherBucket);
            return {
                status: 'ROLE_MISMATCH',
                code: 'ROLE_MISMATCH',
                requestedRoleBucket: reqBucket,
                matchedRoleBucket: otherBucket,
                matchedRoleLabel: otherLabel,
                message: `This mobile number is registered as a ${otherLabel} account, not a Clinic account. Please select the ${otherLabel} tab to sign in.`,
            };
        }

        if (pool.length === 1) {
            const onlyUser = await hydrateMatchedUser(pool[0]);
            return {
                status: 'MATCHED',
                user: onlyUser,
                clinicRecord: clinicByUserId.get(String(onlyUser.id).trim()) || null,
                matchedVia: matchedViaById.get(String(onlyUser.id).trim()) || 'users.phone',
            };
        }

        return {
            status: 'AMBIGUOUS',
            code: 'AMBIGUOUS_ACCOUNT',
            message: 'This mobile number is linked to multiple accounts. Please select the correct account role tab before signing in.',
        };
    }

    // 5. No requestedRole specified:
    if (pool.length === 1) {
        const onlyUser = await hydrateMatchedUser(pool[0]);
        return {
            status: 'MATCHED',
            user: onlyUser,
            clinicRecord: clinicByUserId.get(String(onlyUser.id).trim()) || null,
            matchedVia: matchedViaById.get(String(onlyUser.id).trim()) || 'users.phone',
        };
    }

    const distinctBuckets = Array.from(new Set(pool.map((u) => classifyAccountRole(u.role))));
    if (distinctBuckets.length === 1) {
        return {
            status: 'AMBIGUOUS',
            code: 'AMBIGUOUS_ACCOUNT',
            message: `Multiple ${getFriendlyRoleLabel(distinctBuckets[0])} accounts match this mobile number. Please sign in with email or contact GS Health support.`,
        };
    }
    return {
        status: 'AMBIGUOUS',
        code: 'AMBIGUOUS_ACCOUNT',
        message: 'This mobile number matches multiple account types. Please select your account role (Patient, Doctor, or Clinic) before signing in.',
    };
}

module.exports = {
    normalizeLoginPhone,
    classifyAccountRole,
    getFriendlyRoleLabel,
    phonesMatchCanonical,
    evaluateClinicProfileCompleteness,
    resolveAuthenticatedAccountByPhone,
};


registerLazyModule("utils/clinicLoginLookupHelper", module.exports);
export default module.exports;
