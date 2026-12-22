// Auto-ported from backend/src/utils/clinicPatientAccessHelper.js for Supabase Edge Functions (Deno ESM)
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
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/clinicPatientAccessHelper`);
  }
}

/**
 * Strict Clinic-Patient Ownership & Authorization Helper
 *
 * Determines which patients are legitimately associated with an authenticated Clinic/Hospital
 * using real database relationships (clinic appointments, clinic/attached-doctor problem requests,
 * referrals, saved patient_clinics / patient_doctors, dentist_suggestions, and clinic medical records).
 *
 * Security & Privacy Guarantees:
 * - Resolves ONLY the authenticated clinic's own clinic_id, clinic user_id, and attached doctors.
 * - Never includes patients belonging exclusively to other clinics.
 * - Excludes soft-deleted and permanently-deleted patient accounts.
 * - Returns ONLY referral-safe patient fields (no unnecessary medical notes or sensitive tokens).
 * - Never deletes or modifies existing patient, doctor, or clinic records.
 */

const { supabaseAdmin } = require('../config/supabase');
const {
    User,
    Clinic,
    ClinicDoctor,
    Dentist,
    Appointment,
    PatientProblemRequest,
    Referral,
    MedicalRecord,
    canonicalPhone10
} = require('../models/Schemas');
const {
    isPatientAccountDeleted,
    getAccountDeletionState
} = require('./accountStatusHelper');
const { extractPatientLanguageInfo } = require('./patientLanguageHelper');

const normalizePhone10 = (raw) => {
    const c = canonicalPhone10 ? canonicalPhone10(raw) : '';
    if (c && c.length >= 10) return c.slice(-10);
    const digits = String(raw || '').replace(/\D/g, '');
    return digits.length >= 10 ? digits.slice(-10) : digits;
};

const isClinicRole = (role) => {
    const r = String(role || '').trim().toLowerCase();
    return r === 'clinic' || r === 'clinic_admin';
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

async function safeSupabaseQuery(queryPromise) {
    try {
        const { data, error } = await queryPromise;
        if (!error && Array.isArray(data)) return data;
    } catch (_) { }
    return [];
}

/**
 * Resolves the authenticated clinic's canonical clinicId, clinicUserId, clinicName, clinicPhone,
 * attached doctor IDs, and allClinicIds set.
 */
async function resolveStrictClinicScope(clinicOrUserId) {
    const rawId = String(clinicOrUserId || '').trim();
    const allClinicIds = new Set();
    const doctorIds = new Set();

    if (!rawId) {
        return {
            clinic: null,
            clinicId: null,
            clinicUserId: null,
            clinicName: '',
            clinicPhone: '',
            clinicAddress: '',
            allClinicIds,
            doctorIds
        };
    }

    let clinic = await Clinic.findById(rawId).catch(() => null);
    if (!clinic) {
        clinic = await Clinic.findOne({ user_id: rawId }).catch(() => null);
    }

    let linkedUser = null;
    if (clinic?.user_id) {
        linkedUser = await User.findById(clinic.user_id).catch(() => null);
    } else if (!clinic) {
        linkedUser = await User.findById(rawId).catch(() => null);
        if (linkedUser && isClinicRole(linkedUser.role)) {
            clinic = await Clinic.findOne({ user_id: linkedUser.id }).catch(() => null);
            if (!clinic && linkedUser.name) {
                const allClinics = await Clinic.find({}).catch(() => []);
                clinic = (allClinics || []).find(
                    (c) => String(c.clinic_name || '').trim().toLowerCase() === String(linkedUser.name).trim().toLowerCase()
                ) || null;
            }
        }
    }

    if (clinic?.id) allClinicIds.add(String(clinic.id).trim());
    if (clinic?.user_id) allClinicIds.add(String(clinic.user_id).trim());
    if (linkedUser?.id) allClinicIds.add(String(linkedUser.id).trim());
    if (allClinicIds.size === 0 && rawId) allClinicIds.add(rawId);

    const clinicId = clinic?.id ? String(clinic.id).trim() : null;
    const clinicUserId = String(clinic?.user_id || linkedUser?.id || '').trim() || null;
    const clinicName = String(clinic?.clinic_name || clinic?.name || linkedUser?.name || '').trim();
    const clinicPhone = String(clinic?.phone || linkedUser?.phone || '').trim();
    const clinicAddress = String(clinic?.clinic_address || clinic?.location || '').trim();

    // Resolve all doctors legitimately attached to THIS clinic
    if (clinicId) {
        try {
            const allDentists = await Dentist.find({}).catch(() => []);
            const clinicNameLower = clinicName.toLowerCase();
            for (const d of (allDentists || [])) {
                const dClinicId = String(d?.clinic_id || '').trim();
                const dClinicName = String(d?.clinic_name || d?.clinics?.clinic_name || '').trim().toLowerCase();
                if ((dClinicId && dClinicId === clinicId) || (clinicNameLower && dClinicName && dClinicName === clinicNameLower)) {
                    if (d.id) doctorIds.add(String(d.id).trim());
                    if (d.user_id) doctorIds.add(String(d.user_id).trim());
                }
            }
        } catch (_) { }

        try {
            const clinicDoctorIds = ClinicDoctor && typeof ClinicDoctor.getDoctorIdsForClinic === 'function'
                ? await ClinicDoctor.getDoctorIdsForClinic(clinicId).catch(() => [])
                : (ClinicDoctor && typeof ClinicDoctor.findByClinicId === 'function'
                    ? await ClinicDoctor.findByClinicId(clinicId).catch(() => [])
                    : []);
            for (const entry of (clinicDoctorIds || [])) {
                if (typeof entry === 'string' && entry.trim()) {
                    doctorIds.add(entry.trim());
                } else if (entry && typeof entry === 'object') {
                    if (entry.doctor_id) doctorIds.add(String(entry.doctor_id).trim());
                    if (entry.dentist_id) doctorIds.add(String(entry.dentist_id).trim());
                }
            }
        } catch (_) { }
    }

    return {
        clinic,
        clinicId,
        clinicUserId,
        clinicName,
        clinicPhone,
        clinicAddress,
        allClinicIds,
        doctorIds
    };
}

/**
 * Collects all patient IDs, normalized 10-digit phones, and unlinked legacy descriptors
 * legitimately associated with this clinic.
 */
async function getAssociatedPatientDescriptorsForClinic(clinicOrUserId) {
    const scope = await resolveStrictClinicScope(clinicOrUserId);
    const { clinicId, clinicName, allClinicIds, doctorIds } = scope;
    const patientIds = new Set();
    const patientPhones10 = new Set();
    const sourcesByKey = new Map();
    const legacyFallbackMap = new Map();

    if (!clinicId && allClinicIds.size === 0) {
        return {
            scope,
            patientIds,
            patientPhones10,
            sourcesByKey,
            legacyFallbackPatients: []
        };
    }

    const clinicNameLower = clinicName.toLowerCase();
    const docIdList = Array.from(doctorIds);

    const addSource = (key, source) => {
        if (!key) return;
        if (!sourcesByKey.has(key)) sourcesByKey.set(key, new Set());
        sourcesByKey.get(key).add(source);
    };

    const recordLink = ({ patientId, phone, source, fallbackInfo = null }) => {
        const cleanPid = String(patientId || '').trim();
        const phone10 = normalizePhone10(phone);
        if (cleanPid && !allClinicIds.has(cleanPid) && !doctorIds.has(cleanPid)) {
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

    // 1. Clinic Appointments (by clinic_id OR clinic's attached doctors)
    try {
        const appts = await Appointment.find({});
        for (const a of (appts || [])) {
            const aClinicId = String(a?.clinic_id || '').trim();
            const aDocId = String(a?.dentist_id || a?.doctor_id || '').trim();
            const belongs = (clinicId && aClinicId && aClinicId === clinicId) ||
                (aDocId && doctorIds.has(aDocId));
            if (belongs) {
                recordLink({
                    patientId: a.patient_id,
                    phone: a.patient_phone || a.patient?.phone || a.users?.phone,
                    source: 'clinic_appointment',
                    fallbackInfo: {
                        name: a.patient?.name || a.users?.name || a.patient_name || '',
                        city: a.patient?.city || a.users?.city || ''
                    }
                });
            }
        }
    } catch (_) { }

    // 2. Patient Problem Requests assigned to this clinic or its doctors
    try {
        const reqs = await PatientProblemRequest.find({});
        for (const r of (reqs || [])) {
            const rClinicId = String(r?.clinic_id || '').trim();
            const assignedDocIds = [
                r?.suggested_dentist_id,
                r?.assigned_doctor_id,
                r?.dentist_id,
                r?.doctor_id
            ].filter(Boolean).map((v) => String(v).trim());
            const belongs = (clinicId && rClinicId && rClinicId === clinicId) ||
                assignedDocIds.some((id) => doctorIds.has(id));
            if (belongs) {
                recordLink({
                    patientId: r.patient_id,
                    phone: r.patient_phone,
                    source: 'clinic_request',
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

    // 3. Dentist Suggestions linked to this clinic's doctors
    if (docIdList.length > 0) {
        const suggestions = await safeSupabaseQuery(
            supabaseAdmin
                .from('dentist_suggestions')
                .select('patient_id, dentist_id')
                .in('dentist_id', docIdList)
        );
        for (const s of suggestions) {
            if (s?.dentist_id && doctorIds.has(String(s.dentist_id).trim())) {
                recordLink({ patientId: s.patient_id, source: 'clinic_suggestion' });
            }
        }
    }

    // 4. Referrals received by OR sent by this clinic (or its doctors)
    try {
        const refs = await Referral.find({});
        for (const ref of (refs || [])) {
            const refClinicId = String(ref?.clinic_id || '').trim();
            const refDocId = String(ref?.doctor_id || ref?.assigned_doctor_id || '').trim();
            const refSenderId = String(ref?.referrer_patient_id || ref?.referrer_id || '').trim();
            const refClinicNameLower = String(ref?.doctor_clinic_name || '').trim().toLowerCase();

            const belongs =
                (clinicId && refClinicId && refClinicId === clinicId) ||
                (refDocId && doctorIds.has(refDocId)) ||
                (refSenderId && allClinicIds.has(refSenderId)) ||
                (clinicNameLower && refClinicNameLower && refClinicNameLower === clinicNameLower);

            if (belongs) {
                recordLink({
                    patientId: ref.referred_patient_id || ref.referred_user_id,
                    phone: ref.referred_patient_mobile,
                    source: (refSenderId && allClinicIds.has(refSenderId)) ? 'clinic_referral_sent' : 'clinic_referral_received',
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

    // 5. Saved patient_clinics & patient_doctors for this clinic
    if (clinicId) {
        const savedClinics = await safeSupabaseQuery(
            supabaseAdmin
                .from('patient_clinics')
                .select('patient_id, clinic_id')
                .eq('clinic_id', clinicId)
        );
        for (const row of savedClinics) {
            if (row?.patient_id) {
                recordLink({ patientId: row.patient_id, source: 'saved_clinic' });
            }
        }
    }
    if (docIdList.length > 0) {
        const savedDocs = await safeSupabaseQuery(
            supabaseAdmin
                .from('patient_doctors')
                .select('patient_id, doctor_id')
                .in('doctor_id', docIdList)
        );
        for (const row of savedDocs) {
            if (row?.patient_id && doctorIds.has(String(row.doctor_id || '').trim())) {
                recordLink({ patientId: row.patient_id, source: 'saved_clinic_doctor' });
            }
        }
    }

    // 6. Medical Records authored at this clinic or by its doctors
    try {
        if (MedicalRecord && typeof MedicalRecord.find === 'function') {
            const recs = await MedicalRecord.find({});
            for (const rec of (recs || [])) {
                const recClinicId = String(rec?.clinic_id || '').trim();
                const recDocId = String(rec?.dentist_id || rec?.doctor_id || '').trim();
                if ((clinicId && recClinicId === clinicId) || (recDocId && doctorIds.has(recDocId))) {
                    recordLink({ patientId: rec.patient_id, source: 'clinic_medical_record' });
                }
            }
        }
    } catch (_) { }

    return {
        scope,
        patientIds,
        patientPhones10,
        sourcesByKey,
        legacyFallbackPatients: Array.from(legacyFallbackMap.values())
    };
}

function sanitizePatientRecordForClinic(userRow, sources = []) {
    const meta = parseTokenMeta(userRow.device_token || userRow.biometric_token);
    const phone10 = normalizePhone10(userRow.phone);
    const langInfo = extractPatientLanguageInfo(userRow, { overrideMeta: meta });
    return {
        id: String(userRow.id || '').trim(),
        patientId: String(userRow.id || '').trim(),
        name: String(userRow.name || '').trim(),
        phone: phone10 || String(userRow.phone || '').trim(),
        age: String(userRow.age ?? meta.age ?? '').trim(),
        gender: String(userRow.gender || meta.gender || '').trim(),
        city: String(userRow.city || meta.city || '').trim(),
        state: String(userRow.state || meta.state || '').trim(),
        pincode: String(userRow.pincode || meta.pincode || '').trim(),
        address: String(userRow.address || meta.address || meta.location || '').trim(),
        languages: langInfo.languages,
        preferredLanguage: langInfo.preferredLanguage,
        preferred_language: langInfo.preferredLanguage,
        accountStatus: getAccountDeletionState(userRow),
        relationshipSources: Array.from(new Set(sources))
    };
}

/**
 * Returns ONLY sanitized, non-deleted patient records legitimately associated with the authenticated clinic.
 */
async function getAuthorizedPatientsForClinic(clinicOrUserId, { search = '' } = {}) {
    const descriptors = await getAssociatedPatientDescriptorsForClinic(clinicOrUserId);
    const { scope, patientIds, patientPhones10, sourcesByKey, legacyFallbackPatients } = descriptors;

    if (patientIds.size === 0 && patientPhones10.size === 0) {
        return [];
    }

    const dbPatients = await User.find({ role: 'Patient' }).catch(() => []);
    const matchedMap = new Map();
    const matchedIds = new Set();
    const matchedPhones = new Set();
    const deletedPatientIds = new Set();
    const deletedPatientPhones = new Set();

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
        if (scope.allClinicIds.has(uid) || scope.doctorIds.has(uid)) continue;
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
            matchedMap.set(dedupeKey, sanitizePatientRecordForClinic(u, sources));
            matchedIds.add(uid);
            if (phone10.length >= 10) matchedPhones.add(phone10);
        }
    }

    // Include ONLY true unlinked legacy patients (never resurrect permanently or soft-deleted registered patients)
    for (const fb of legacyFallbackPatients) {
        const fbId = String(fb.id || '').trim();
        const fbPhone10 = normalizePhone10(fb.phone);
        const hasRegisteredUserId = Boolean(fbId && !fbId.startsWith('assoc_'));
        if (hasRegisteredUserId && !matchedIds.has(fbId)) continue;
        if (fbId && (matchedIds.has(fbId) || deletedPatientIds.has(fbId))) continue;
        if (fbPhone10.length >= 10 && (matchedPhones.has(fbPhone10) || deletedPatientPhones.has(fbPhone10))) continue;
        if (!fb.name && fbPhone10.length < 10) continue;

        const dedupeKey = fbPhone10.length >= 10 ? `phone:${fbPhone10}` : `id:${fbId}`;
        if (!matchedMap.has(dedupeKey)) {
            matchedMap.set(dedupeKey, {
                id: fbId,
                patientId: fbId,
                name: fb.name,
                phone: fbPhone10 || fb.phone,
                age: fb.age || '',
                gender: fb.gender || '',
                city: fb.city || '',
                state: fb.state || '',
                pincode: fb.pincode || '',
                address: fb.address || '',
                accountStatus: 'ACTIVE',
                relationshipSources: [fb.source]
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
 * Verifies that a specific patient belongs to the authenticated clinic and is NOT deleted.
 */
async function isPatientAuthorizedForClinic(clinicOrUserId, { patientId = '', mobile = '' } = {}) {
    const cleanPid = String(patientId || '').trim();
    const cleanPhone10 = normalizePhone10(mobile);
    if (!cleanPid && cleanPhone10.length < 10) {
        return { authorized: false, deleted: false, patient: null };
    }

    const descriptors = await getAssociatedPatientDescriptorsForClinic(clinicOrUserId);
    const { patientIds, patientPhones10 } = descriptors;

    let targetUser = null;
    if (cleanPid && !cleanPid.startsWith('assoc_')) {
        targetUser = await User.findById(cleanPid).catch(() => null);
    }
    if (!targetUser && cleanPhone10.length >= 10) {
        targetUser = await User.findOne({ phone: cleanPhone10 }).catch(() => null);
    }

    if (targetUser && isPatientAccountDeleted(targetUser)) {
        return {
            authorized: false,
            deleted: true,
            code: 'PATIENT_ACCOUNT_DELETED',
            patient: null,
            userRow: targetUser
        };
    }

    if (cleanPid && !cleanPid.startsWith('assoc_') && !targetUser) {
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

    // Prevent mix-and-match ID + phone spoofing
    if (cleanPid && cleanPhone10.length >= 10 && targetUser?.phone) {
        const resolvedPhone10 = normalizePhone10(targetUser.phone);
        if (resolvedPhone10.length >= 10 && resolvedPhone10 !== cleanPhone10) {
            return { authorized: false, deleted: false, patient: null };
        }
    }

    const idAuthorized = Boolean(targetId && patientIds.has(targetId));
    const phoneAuthorized = Boolean(targetPhone10.length >= 10 && patientPhones10.has(targetPhone10));

    if (!idAuthorized && !phoneAuthorized) {
        return { authorized: false, deleted: false, patient: null };
    }

    if (targetUser && isPatientRole(targetUser.role)) {
        const sources = [
            ...(descriptors.sourcesByKey.get(`id:${targetUser.id}`) || []),
            ...(targetPhone10.length >= 10 ? (descriptors.sourcesByKey.get(`phone:${targetPhone10}`) || []) : [])
        ];
        return {
            authorized: true,
            deleted: false,
            patient: sanitizePatientRecordForClinic(targetUser, sources),
            userRow: targetUser
        };
    }

    const legacyMatch = descriptors.legacyFallbackPatients.find(
        (fb) =>
            (targetId && String(fb.id) === targetId) ||
            (targetPhone10.length >= 10 && normalizePhone10(fb.phone) === targetPhone10)
    );
    if (legacyMatch && legacyMatch.id && !String(legacyMatch.id).startsWith('assoc_') && !targetUser) {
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
        patient: legacyMatch || { id: targetId || `assoc_${targetPhone10}`, phone: targetPhone10 },
        userRow: targetUser
    };
}

module.exports = {
    isClinicRole,
    resolveStrictClinicScope,
    getAssociatedPatientDescriptorsForClinic,
    getAuthorizedPatientsForClinic,
    isPatientAuthorizedForClinic
};


registerLazyModule("utils/clinicPatientAccessHelper", module.exports);
export default module.exports;
