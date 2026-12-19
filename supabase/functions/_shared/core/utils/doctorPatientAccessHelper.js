// Auto-ported from backend/src/utils/doctorPatientAccessHelper.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../config/supabase.js';
import __dep_1 from '../models/Schemas.js';
import __dep_2 from './accountStatusHelper.js';
import __dep_3 from './patientLanguageHelper.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../config/supabase": return __dep_0;
    case "../models/Schemas": return __dep_1;
    case "./accountStatusHelper": return __dep_2;
    case "./patientLanguageHelper": return __dep_3;
    case "./doctorSearchHelper": return getLazyModule("utils/doctorSearchHelper");
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/doctorPatientAccessHelper`);
  }
}

/**
 * Strict Doctor-Patient Ownership & Authorization Helper
 *
 * Determines which patients are legitimately associated with an authenticated doctor
 * using real database relationships (appointments, assigned problem requests,
 * dentist suggestions, referrals, saved patient_doctors, and shared/created medical records).
 *
 * Rules:
 * - Resolves ONLY the authenticated doctor's own IDs (dentists.id & dentists.user_id).
 * - Never includes clinic colleagues or other doctors' patients.
 * - Never modifies or deletes patient records or changes patient ownership.
 * - Naturally allows multi-doctor patients (each legitimately associated doctor sees them).
 */

const { supabaseAdmin } = require('../config/supabase');
const {
    User,
    Dentist,
    Appointment,
    PatientProblemRequest,
    Referral,
    PatientDoctor,
    MedicalRecord,
    canonicalPhone10
} = require('../models/Schemas');
const { isPatientAccountDeleted, getAccountDeletionState } = require('./accountStatusHelper');
const { extractPatientLanguageInfo } = require('./patientLanguageHelper');

const normalizePhone10 = (raw) => {
    const c = canonicalPhone10 ? canonicalPhone10(raw) : '';
    if (c && c.length >= 10) return c.slice(-10);
    const digits = String(raw || '').replace(/\D/g, '');
    return digits.length >= 10 ? digits.slice(-10) : digits;
};

const isSyntheticPatientId = (rawId) => {
    const s = String(rawId || '').trim().toLowerCase();
    return s.startsWith('assoc_') || s.startsWith('ref_pat_');
};

const isDoctorRole = (role) => {
    const r = String(role || '').trim().toLowerCase();
    return r === 'doctor' || r === 'dentist';
};

const isPatientRole = (role) => {
    const r = String(role || 'patient').trim().toLowerCase();
    return r === 'patient' || r === '';
};

const parseTokenMeta = (rawToken) => {
    if (!rawToken || typeof rawToken !== 'string') return {};
    const trimmed = rawToken.trim();
    if (!trimmed.startsWith('{') || !trimmed.endsWith('}')) return {};
    try {
        const parsed = JSON.parse(trimmed);
        return parsed && typeof parsed === 'object' ? parsed : {};
    } catch (_) {
        return {};
    }
};

/**
 * Resolve ONLY the single doctor's own canonical IDs (dentists.id & dentists.user_id).
 */
async function resolveStrictDoctorIds(doctorOrUserId) {
    const rawId = String(doctorOrUserId || '').trim();
    const allIds = new Set();
    if (!rawId) {
        return { dentistId: null, userId: null, allIds };
    }
    allIds.add(rawId);

    let doc = await Dentist.findById(rawId).catch(() => null);
    if (!doc) {
        doc = await Dentist.findOne({ user_id: rawId }).catch(() => null);
    }
    if (doc?.id) allIds.add(String(doc.id).trim());
    if (doc?.user_id) allIds.add(String(doc.user_id).trim());

    return {
        dentistId: doc?.id ? String(doc.id).trim() : null,
        userId: doc?.user_id ? String(doc.user_id).trim() : null,
        allIds
    };
}

async function safeSupabaseQuery(queryPromise) {
    try {
        const { data, error } = await queryPromise;
        if (!error && Array.isArray(data)) return data;
    } catch (_) { }
    return [];
}

/**
 * Collects all patient IDs, normalized 10-digit phone numbers, and legacy fallback patient entries
 * that have a verified care relationship with the specified doctor.
 */
async function getAssociatedPatientDescriptorsForDoctor(doctorOrUserId) {
    const resolvedDoc = await resolveStrictDoctorIds(doctorOrUserId);
    const idList = Array.from(resolvedDoc.allIds);
    const patientIds = new Set();
    const patientPhones10 = new Set();
    const sourcesByKey = new Map();
    const legacyFallbackMap = new Map();

    if (idList.length === 0) {
        return {
            doctorIds: resolvedDoc,
            patientIds,
            patientPhones10,
            sourcesByKey,
            legacyFallbackPatients: []
        };
    }

    const addSource = (key, source) => {
        if (!key) return;
        if (!sourcesByKey.has(key)) sourcesByKey.set(key, new Set());
        sourcesByKey.get(key).add(source);
    };

    const recordLink = ({ patientId, phone, source, fallbackInfo = null }) => {
        const cleanPid = String(patientId || '').trim();
        const phone10 = normalizePhone10(phone);
        if (cleanPid && !resolvedDoc.allIds.has(cleanPid)) {
            patientIds.add(cleanPid);
            addSource(`id:${cleanPid}`, source);
        }
        if (phone10.length >= 10) {
            patientPhones10.add(phone10);
            addSource(`phone:${phone10}`, source);
        }
        if (fallbackInfo && (fallbackInfo.name || phone10.length >= 10)) {
            const fKey = cleanPid ? `id:${cleanPid}` : (phone10.length >= 10 ? `phone:${phone10}` : '');
            if (fKey && !legacyFallbackMap.has(fKey)) {
                legacyFallbackMap.set(fKey, {
                    id: cleanPid || `assoc_${phone10}`,
                    name: String(fallbackInfo.name || '').trim(),
                    phone: phone10 || String(phone || '').trim(),
                    age: String(fallbackInfo.age || '').trim(),
                    gender: String(fallbackInfo.gender || '').trim(),
                    city: String(fallbackInfo.city || '').trim(),
                    state: String(fallbackInfo.state || '').trim(),
                    pincode: String(fallbackInfo.pincode || '').trim(),
                    address: String(fallbackInfo.address || '').trim(),
                    source
                });
            }
        }
    };

    // 1. Appointments with this doctor
    try {
        const appts = await Appointment.find({});
        for (const a of (appts || [])) {
            const aDocId = String(a?.dentist_id || a?.doctor_id || '').trim();
            if (aDocId && resolvedDoc.allIds.has(aDocId)) {
                recordLink({
                    patientId: a.patient_id,
                    phone: a.patient_phone || a.patient?.phone || a.users?.phone,
                    source: 'appointment',
                    fallbackInfo: {
                        name: a.patient?.name || a.users?.name || a.patient_name || '',
                        city: a.patient?.city || a.users?.city || ''
                    }
                });
            }
        }
    } catch (_) { }

    // 2. Assigned Patient Problem Requests
    try {
        const reqs = await PatientProblemRequest.find({});
        for (const r of (reqs || [])) {
            const assignedIds = [
                r?.suggested_dentist_id,
                r?.assigned_doctor_id,
                r?.dentist_id,
                r?.doctor_id
            ].filter(Boolean).map((v) => String(v).trim());
            if (assignedIds.some((id) => resolvedDoc.allIds.has(id))) {
                recordLink({
                    patientId: r.patient_id,
                    phone: r.patient_phone,
                    source: 'assigned_request',
                    fallbackInfo: {
                        name: r.patient_name,
                        city: r.city,
                        state: r.state,
                        pincode: r.pincode,
                        address: r.preferred_location || r.location || ''
                    }
                });
            }
        }
    } catch (_) { }

    // 3. Dentist Suggestions table (explicit admin/coordinator doctor-patient assignments)
    try {
        const suggestions = await safeSupabaseQuery(
            supabaseAdmin
                .from('dentist_suggestions')
                .select('patient_id, dentist_id')
                .in('dentist_id', idList)
        );
        for (const s of suggestions) {
            if (s?.dentist_id && resolvedDoc.allIds.has(String(s.dentist_id).trim())) {
                recordLink({ patientId: s.patient_id, source: 'assignment_suggestion' });
            }
        }
    } catch (_) { }

    // 4. Referrals received by OR created by this doctor
    try {
        const refs = await Referral.find({});
        for (const ref of (refs || [])) {
            const refDocIds = [
                ref?.doctor_id,
                ref?.assigned_doctor_id,
                ref?.referrer_patient_id,
                ref?.referrer_id
            ].filter(Boolean).map((v) => String(v).trim());
            if (refDocIds.some((id) => resolvedDoc.allIds.has(id))) {
                const isRecipient = [ref?.doctor_id, ref?.assigned_doctor_id]
                    .filter(Boolean)
                    .map((v) => String(v).trim())
                    .some((id) => resolvedDoc.allIds.has(id));
                recordLink({
                    patientId: ref.referred_patient_id || ref.referred_user_id,
                    phone: ref.referred_patient_mobile,
                    source: isRecipient ? 'referral_received' : 'referral_sent',
                    fallbackInfo: {
                        name: ref.referred_patient_name,
                        age: ref.referred_patient_age,
                        gender: ref.referred_patient_gender,
                        city: ref.referred_patient_city,
                        state: ref.referred_patient_state,
                        pincode: ref.referred_patient_pincode,
                        address: ref.referred_patient_location
                    }
                });
            }
        }
    } catch (_) { }

    // 5. Saved Patient-Doctor relationships (patient_doctors)
    try {
        const savedRows = await safeSupabaseQuery(
            supabaseAdmin
                .from('patient_doctors')
                .select('patient_id, doctor_id')
                .in('doctor_id', idList)
        );
        for (const row of savedRows) {
            if (row?.doctor_id && resolvedDoc.allIds.has(String(row.doctor_id).trim())) {
                recordLink({ patientId: row.patient_id, source: 'saved_doctor' });
            }
        }
    } catch (_) { }

    // 6. Medical Records / E-Prescriptions authored by or shared with this doctor
    try {
        if (MedicalRecord && typeof MedicalRecord.find === 'function') {
            const recs = await MedicalRecord.find({});
            let doctorEmailLower = '';
            try {
                const docUserRow = resolvedDoc.userId ? await User.findById(resolvedDoc.userId).catch(() => null) : null;
                if (docUserRow?.email) doctorEmailLower = String(docUserRow.email).trim().toLowerCase();
            } catch (_) { }
            const lowerDoctorIds = new Set(Array.from(resolvedDoc.allIds).map((id) => String(id).trim().toLowerCase()));

            for (const rec of (recs || [])) {
                const recDocId = String(rec?.dentist_id || rec?.doctor_id || '').trim();
                const legacySharedList = Array.isArray(rec?.shared_with_doctors) ? rec.shared_with_doctors : [];
                let notesSharedList = [];
                if (rec?.notes) {
                    if (typeof rec.notes === 'object' && Array.isArray(rec.notes.sharedWith)) {
                        notesSharedList = rec.notes.sharedWith;
                    } else if (typeof rec.notes === 'string') {
                        try {
                            const parsedNotes = JSON.parse(rec.notes);
                            if (parsedNotes && Array.isArray(parsedNotes.sharedWith)) {
                                notesSharedList = parsedNotes.sharedWith;
                            }
                        } catch (_) { }
                    }
                }
                const combinedSharedList = [...legacySharedList, ...notesSharedList];
                const isShared = combinedSharedList.some((s) => {
                    if (typeof s === 'object' && s !== null) {
                        const candidateIds = [
                            s.doctorId,
                            s.doctorUserId,
                            s.doctor_id,
                            s.dentist_id,
                            s.dentistId,
                            s.id
                        ].filter(Boolean).map((v) => String(v).trim().toLowerCase());
                        if (candidateIds.some((cid) => lowerDoctorIds.has(cid))) {
                            return true;
                        }
                        const sEmail = String(s.doctorEmail || s.doctor_email || '').trim().toLowerCase();
                        if (doctorEmailLower && sEmail && sEmail === doctorEmailLower) {
                            return true;
                        }
                        return false;
                    }
                    const sid = String(s || '').trim().toLowerCase();
                    return Boolean(sid && lowerDoctorIds.has(sid));
                });
                if ((recDocId && resolvedDoc.allIds.has(recDocId)) || isShared) {
                    recordLink({
                        patientId: rec.patient_id,
                        source: isShared ? 'shared_record' : 'medical_record'
                    });
                }
            }
        }
    } catch (_) { }

    return {
        doctorIds: resolvedDoc,
        patientIds,
        patientPhones10,
        sourcesByKey,
        legacyFallbackPatients: Array.from(legacyFallbackMap.values())
    };
}

function sanitizePatientRecordForDoctor(userRow, sources = []) {
    const meta = parseTokenMeta(userRow.device_token || userRow.biometric_token);
    const phone10 = normalizePhone10(userRow.phone);
    const langInfo = extractPatientLanguageInfo(userRow, { overrideMeta: meta });
    return {
        id: String(userRow.id || '').trim(),
        name: String(userRow.name || '').trim(),
        phone: phone10 || String(userRow.phone || '').trim(),
        email: String(userRow.email || '').trim(),
        role: 'Patient',
        age: String(userRow.age ?? meta.age ?? '').trim(),
        gender: String(userRow.gender || meta.gender || '').trim(),
        bloodGroup: String(userRow.blood_group || userRow.bloodGroup || meta.bloodGroup || '').trim(),
        city: String(userRow.city || meta.city || '').trim(),
        state: String(userRow.state || meta.state || '').trim(),
        district: String(userRow.district || meta.district || '').trim(),
        districtId: userRow.district_id || userRow.districtId || meta.districtId || null,
        pincode: String(userRow.pincode || meta.pincode || '').trim(),
        address: String(userRow.address || meta.address || meta.location || '').trim(),
        emergencyContact: String(userRow.emergency_contact || userRow.emergencyContact || meta.emergencyContact || '').trim(),
        languages: langInfo.languages,
        preferredLanguage: langInfo.preferredLanguage,
        preferred_language: langInfo.preferredLanguage,
        relationshipSources: Array.from(new Set(sources)),
        created_at: userRow.created_at || null
    };
}

/**
 * Returns ONLY sanitized patient records legitimately associated with the authenticated doctor.
 */
async function getAuthorizedPatientsForDoctor(doctorOrUserId, { search = '' } = {}) {
    const descriptors = await getAssociatedPatientDescriptorsForDoctor(doctorOrUserId);
    const { patientIds, patientPhones10, sourcesByKey, legacyFallbackPatients, doctorIds } = descriptors;

    if (patientIds.size === 0 && patientPhones10.size === 0) {
        return [];
    }

    const dbPatients = await User.find({ role: 'Patient' }).catch(() => []);
    const matchedMap = new Map();
    const matchedIds = new Set();
    const matchedPhones = new Set();
    const deletedPatientIds = new Set();
    const deletedPatientPhones = new Set();

    // First pass: identify all soft-deleted patient accounts so neither primary nor legacy fallback exposes them
    for (const u of (dbPatients || [])) {
        if (!u || !u.id) continue;
        if (isPatientAccountDeleted(u)) {
            deletedPatientIds.add(String(u.id).trim());
            const delPhone10 = normalizePhone10(u.phone);
            if (delPhone10.length >= 10) deletedPatientPhones.add(delPhone10);
        }
    }

    for (const u of (dbPatients || [])) {
        if (!u || !u.id) continue;
        if (!isPatientRole(u.role)) continue;
        if (isPatientAccountDeleted(u)) continue;
        const uid = String(u.id).trim();
        if (doctorIds.allIds.has(uid)) continue;
        const phone10 = normalizePhone10(u.phone);

        const isById = patientIds.has(uid);
        const isByPhone = phone10.length >= 10 && patientPhones10.has(phone10);
        if (!isById && !isByPhone) continue;

        const sources = [
            ...(sourcesByKey.get(`id:${uid}`) || []),
            ...(phone10.length >= 10 ? (sourcesByKey.get(`phone:${phone10}`) || []) : [])
        ];
        const dedupeKey = phone10.length >= 10 ? `phone:${phone10}` : `id:${uid}`;
        if (!matchedMap.has(dedupeKey)) {
            const sanitized = sanitizePatientRecordForDoctor(u, sources);
            sanitized.accountStatus = getAccountDeletionState(u);
            matchedMap.set(dedupeKey, sanitized);
            matchedIds.add(uid);
            if (phone10.length >= 10) matchedPhones.add(phone10);
        }
    }

    // Include ONLY true unlinked legacy patients (records that NEVER had a registered users.id).
    // If a record references an explicit patient_id UUID that is missing from users (permanently deleted)
    // or matches a soft-deleted patient ID/phone, NEVER return it in doctor referral lists!
    for (const fb of legacyFallbackPatients) {
        const fbId = String(fb.id || '').trim();
        const fbPhone10 = normalizePhone10(fb.phone);
        const hasRegisteredUserId = Boolean(fbId && !fbId.startsWith('assoc_'));
        if (hasRegisteredUserId && !matchedIds.has(fbId)) {
            // The registered user account for this patient_id was permanently or soft-deleted
            continue;
        }
        if (fbId && (matchedIds.has(fbId) || deletedPatientIds.has(fbId))) continue;
        if (fbPhone10.length >= 10 && (matchedPhones.has(fbPhone10) || deletedPatientPhones.has(fbPhone10))) continue;
        if (!fb.name && fbPhone10.length < 10) continue;

        const dedupeKey = fbPhone10.length >= 10 ? `phone:${fbPhone10}` : `id:${fbId}`;
        if (!matchedMap.has(dedupeKey)) {
            matchedMap.set(dedupeKey, {
                id: fbId,
                name: fb.name,
                phone: fbPhone10 || fb.phone,
                email: '',
                role: 'Patient',
                accountStatus: 'ACTIVE',
                age: fb.age || '',
                gender: fb.gender || '',
                bloodGroup: '',
                city: fb.city || '',
                state: fb.state || '',
                district: '',
                districtId: null,
                pincode: fb.pincode || '',
                address: fb.address || '',
                emergencyContact: '',
                languages: [],
                preferredLanguage: '',
                preferred_language: '',
                relationshipSources: [fb.source],
                created_at: null
            });
        }
    }

    let list = Array.from(matchedMap.values());
    const rawSearch = String(search || '').trim();
    if (rawSearch) {
        const { matchesPatientSearchQuery } = require('./doctorSearchHelper');
        list = list.filter((p) => matchesPatientSearchQuery(p, rawSearch, { minPhoneDigits: 3 }));
    }

    list.sort((a, b) => String(a.name || '').toLowerCase().localeCompare(String(b.name || '').toLowerCase()));
    return list;
}

/**
 * Checks if a specific patient (by patientId and/or mobile) is legitimately associated with the doctor.
 */
async function isPatientAuthorizedForDoctor(doctorOrUserId, { patientId = '', mobile = '' } = {}) {
    const cleanPid = String(patientId || '').trim();
    const cleanPhone10 = normalizePhone10(mobile);
    if (!cleanPid && cleanPhone10.length < 10) {
        return { authorized: false, patient: null };
    }

    const descriptors = await getAssociatedPatientDescriptorsForDoctor(doctorOrUserId);
    const { patientIds, patientPhones10 } = descriptors;

    // Resolve target user from DB if present so we can verify both ID, phone, and account deletion status safely
    let targetUser = null;
    if (cleanPid && !isSyntheticPatientId(cleanPid)) {
        targetUser = await User.findById(cleanPid).catch(() => null);
    }
    if (!targetUser && cleanPhone10.length >= 10) {
        targetUser = await User.findOne({ phone: cleanPhone10 }).catch(() => null);
    }

    // Reject soft-deleted patient accounts immediately
    if (targetUser && isPatientAccountDeleted(targetUser)) {
        return {
            authorized: false,
            deleted: true,
            code: 'PATIENT_ACCOUNT_DELETED',
            patient: null,
            userRow: targetUser
        };
    }

    // If an explicit registered patientId was provided (not an assoc_* / ref_pat_* fallback) and does not exist in users,
    // treat as permanently deleted if it existed in doctor's historical relationships (or reject outright).
    if (cleanPid && !isSyntheticPatientId(cleanPid) && !targetUser) {
        return {
            authorized: false,
            deleted: true,
            code: 'PATIENT_ACCOUNT_DELETED',
            patient: null,
            userRow: null
        };
    }

    const targetId = targetUser?.id ? String(targetUser.id).trim() : cleanPid;
    const targetPhone10 = normalizePhone10(targetUser?.phone || cleanPhone10);

    // If both patientId and mobile were supplied, ensure they refer to the same authorized patient (prevent mix-and-match spoofing)
    if (cleanPid && cleanPhone10.length >= 10 && targetUser?.phone) {
        const resolvedUserPhone10 = normalizePhone10(targetUser.phone);
        if (resolvedUserPhone10.length >= 10 && resolvedUserPhone10 !== cleanPhone10) {
            return { authorized: false, patient: null };
        }
    }

    const idAuthorized = Boolean(targetId && patientIds.has(targetId));
    const phoneAuthorized = Boolean(targetPhone10.length >= 10 && patientPhones10.has(targetPhone10));

    if (!idAuthorized && !phoneAuthorized) {
        return { authorized: false, patient: null };
    }

    if (targetUser && isPatientRole(targetUser.role)) {
        const sources = [
            ...(descriptors.sourcesByKey.get(`id:${targetUser.id}`) || []),
            ...(targetPhone10.length >= 10 ? (descriptors.sourcesByKey.get(`phone:${targetPhone10}`) || []) : [])
        ];
        const sanitized = sanitizePatientRecordForDoctor(targetUser, sources);
        sanitized.accountStatus = getAccountDeletionState(targetUser);
        return {
            authorized: true,
            deleted: false,
            patient: sanitized,
            userRow: targetUser
        };
    }

    const legacyMatch = descriptors.legacyFallbackPatients.find(
        (fb) =>
            (targetId && String(fb.id) === targetId) ||
            (targetPhone10.length >= 10 && normalizePhone10(fb.phone) === targetPhone10)
    );
    // If the historical relationship record had a real patient_id UUID but no user row exists anymore,
    // that registered patient account was permanently deleted -> block referral!
    if (legacyMatch && legacyMatch.id && !isSyntheticPatientId(legacyMatch.id) && !targetUser) {
        return {
            authorized: false,
            deleted: true,
            code: 'PATIENT_ACCOUNT_DELETED',
            patient: null,
            userRow: null
        };
    }

    return {
        authorized: true,
        deleted: false,
        patient: legacyMatch || {
            id: targetId || `assoc_${targetPhone10}`,
            phone: targetPhone10
        },
        userRow: targetUser
    };
}

module.exports = {
    normalizePhone10,
    isDoctorRole,
    resolveStrictDoctorIds,
    getAssociatedPatientDescriptorsForDoctor,
    getAuthorizedPatientsForDoctor,
    isPatientAuthorizedForDoctor,
    sanitizePatientRecordForDoctor
};


registerLazyModule("utils/doctorPatientAccessHelper", module.exports);
export default module.exports;
