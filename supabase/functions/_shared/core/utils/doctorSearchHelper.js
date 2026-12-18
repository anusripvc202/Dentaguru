// Auto-ported from backend/src/utils/doctorSearchHelper.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {

    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/doctorSearchHelper`);
  }
}

/**
 * GS HEALTH — Doctor Search Matching Helper (Name, Speciality, Location, & Privacy-Safe Phone)
 *
 * Security & privacy invariants:
 * - Only searches phone numbers that are ALREADY authorized on the formatted doctor record:
 *   - Public / Patient / Other-Doctor / Clinic viewers: ONLY public `clinicPhone` / `clinic_phone` /
 *     `clinicPhoneFormatted` / `phone` / `clinics.phone` (private `personalPhone` & `users.phone` are absent).
 *   - Authorized Admin / Sub-Admin / Doctor self (`canViewPersonalPhone === true`): also searches
 *     authorized `personalPhone` / `personal_phone` / `personalPhoneFormatted` / `users.phone`.
 * - Enforces a minimum subscriber digit threshold (default 3 for authenticated callers, 4 for
 *   unauthenticated callers) even when prefixed with `+91` or `0` to prevent trivial enumeration.
 */

function normalizePhoneDigitsForSearch(rawToken, minDigits = 3) {
    const trimmed = String(rawToken || '').trim();
    if (!trimmed) return null;
    // Phone tokens must not contain letters
    if (/[a-zA-Z]/.test(trimmed)) return null;

    const digits = trimmed.replace(/[^0-9]/g, '');
    if (!digits) return null;

    let subscriber = digits;
    if (trimmed.startsWith('+91')) {
        subscriber = digits.slice(2);
    } else if (trimmed.startsWith('+')) {
        if (digits.length > 10) {
            subscriber = digits.slice(-10);
        } else {
            // Require enough digits beyond a 1–3 digit country code to prevent prefix enumeration
            if (digits.length < minDigits + 2) return null;
            subscriber = digits;
        }
    } else if (digits.length === 12 && digits.startsWith('91')) {
        subscriber = digits.slice(2);
    } else if (digits.length === 11 && digits.startsWith('0')) {
        subscriber = digits.slice(1);
    } else if (digits.length >= 12 && digits.startsWith('00')) {
        const stripped = digits.replace(/^0+/, '');
        subscriber = stripped.length === 12 && stripped.startsWith('91') ? stripped.slice(2) : stripped;
    }

    if (subscriber.length < minDigits || subscriber.length > 15) {
        return null;
    }

    return {
        digits,
        subscriber,
        hasExplicitCountryCode: trimmed.startsWith('+') || (digits.length === 12 && digits.startsWith('91')),
    };
}

function addPhoneDigitVariants(targetSet, rawPhone, rawCountryCode = '+91') {
    const rawStr = String(rawPhone || '').trim();
    if (!rawStr) return;
    const digits = rawStr.replace(/[^0-9]/g, '');
    if (!digits) return;

    targetSet.add(digits);

    const ccDigits = String(rawCountryCode || '+91').replace(/[^0-9]/g, '') || '91';
    if (digits.length === 10) {
        targetSet.add(`${ccDigits}${digits}`);
    } else if (digits.length > 10) {
        targetSet.add(digits.slice(-10));
        if (digits.startsWith('0')) {
            const stripped = digits.replace(/^0+/, '');
            if (stripped) targetSet.add(stripped);
        }
    }
}

function extractSearchableDoctorPhoneDigits(doc) {
    const candidates = new Set();
    if (!doc || typeof doc !== 'object') return candidates;

    const clinicCc = doc.clinicPhoneCountryCode || doc.clinic_phone_country_code || '+91';
    addPhoneDigitVariants(candidates, doc.clinicPhone, clinicCc);
    addPhoneDigitVariants(candidates, doc.clinic_phone, clinicCc);
    addPhoneDigitVariants(candidates, doc.clinicPhoneFormatted, clinicCc);
    // `doc.phone` on formatted records is strictly public clinicPhoneFormatted (never personal phone)
    addPhoneDigitVariants(candidates, doc.phone, clinicCc);

    const clinicObj = Array.isArray(doc.clinics) ? (doc.clinics[0] || {}) : (doc.clinics || doc.clinic || {});
    if (clinicObj && clinicObj.phone) {
        addPhoneDigitVariants(candidates, clinicObj.phone, clinicCc);
    }

    // Personal/login phones are ONLY searched when already explicitly authorized for this viewer
    if (doc.canViewPersonalPhone === true) {
        const personalCc = doc.personalPhoneCountryCode || doc.personal_phone_country_code || '+91';
        addPhoneDigitVariants(candidates, doc.personalPhone, personalCc);
        addPhoneDigitVariants(candidates, doc.personal_phone, personalCc);
        addPhoneDigitVariants(candidates, doc.personalPhoneFormatted, personalCc);

        const userObj = Array.isArray(doc.users) ? (doc.users[0] || {}) : (doc.users || doc.user || {});
        if (userObj && userObj.phone) {
            addPhoneDigitVariants(candidates, userObj.phone, personalCc);
        }
    }

    return candidates;
}

function isPhoneChunk(part) {
    return Boolean(part) && !/[a-zA-Z]/.test(part) && /^[+\d().-]+$/.test(part);
}

/**
 * Splits a search query into tokens while keeping contiguous phone-formatted chunks
 * (such as "+91 91234 56780" or "91234 56780") intact as a single token.
 */
function tokenizeDoctorSearchQuery(rawQuery) {
    const parts = String(rawQuery || '').trim().split(/\s+/).filter(Boolean);
    const tokens = [];
    for (const part of parts) {
        if (tokens.length > 0 && isPhoneChunk(part) && isPhoneChunk(tokens[tokens.length - 1])) {
            tokens[tokens.length - 1] = `${tokens[tokens.length - 1]} ${part}`;
        } else {
            tokens.push(part);
        }
    }
    return tokens;
}

function doctorMatchesTextToken(doc, tokenLower) {
    if (!tokenLower) return true;
    return (
        (doc.name || '').toLowerCase().includes(tokenLower) ||
        (doc.fullName || '').toLowerCase().includes(tokenLower) ||
        (doc.specialty || '').toLowerCase().includes(tokenLower) ||
        (doc.speciality || '').toLowerCase().includes(tokenLower) ||
        (doc.qualification || '').toLowerCase().includes(tokenLower) ||
        (doc.clinicName || '').toLowerCase().includes(tokenLower) ||
        (doc.clinicAddress || '').toLowerCase().includes(tokenLower) ||
        (doc.location || '').toLowerCase().includes(tokenLower) ||
        (doc.city || '').toLowerCase().includes(tokenLower) ||
        (doc.district || '').toLowerCase().includes(tokenLower) ||
        (doc.state || '').toLowerCase().includes(tokenLower) ||
        (doc.pincode || '').toLowerCase().includes(tokenLower) ||
        (doc.languages || []).some((l) => (l || '').toLowerCase().includes(tokenLower))
    );
}

function doctorMatchesPhoneToken(phoneCandidates, rawToken, minPhoneDigits = 3) {
    if (!phoneCandidates || phoneCandidates.size === 0) return false;
    const norm = normalizePhoneDigitsForSearch(rawToken, minPhoneDigits);
    if (!norm) return false;

    for (const candidate of phoneCandidates) {
        if (candidate.includes(norm.subscriber)) {
            return true;
        }
        if (norm.digits.length >= 10 && candidate.includes(norm.digits)) {
            return true;
        }
    }
    return false;
}

function matchesDoctorSearchQuery(doc, rawQuery, options = {}) {
    const trimmed = String(rawQuery || '').trim();
    if (!trimmed) return true;

    const minPhoneDigits = Number.isInteger(options.minPhoneDigits) && options.minPhoneDigits > 0
        ? options.minPhoneDigits
        : 3;
    const extraPhoneMinDigits = Number.isInteger(options.extraPhoneMinDigits) && options.extraPhoneMinDigits > 0
        ? options.extraPhoneMinDigits
        : Math.max(minPhoneDigits, 4);

    const trimmedLower = trimmed.toLowerCase();
    if (doctorMatchesTextToken(doc, trimmedLower)) {
        return true;
    }

    const phoneCandidates = extractSearchableDoctorPhoneDigits(doc);
    const extraPhoneCandidates = new Set();
    if (Array.isArray(options.extraPhoneNumbers)) {
        for (const rawExtra of options.extraPhoneNumbers) {
            addPhoneDigitVariants(extraPhoneCandidates, rawExtra, '+91');
        }
    }

    const matchesAnyAllowedPhone = (token) =>
        doctorMatchesPhoneToken(phoneCandidates, token, minPhoneDigits) ||
        doctorMatchesPhoneToken(extraPhoneCandidates, token, extraPhoneMinDigits);

    const isPurePhoneLike = !/[a-zA-Z]/.test(trimmed) && /\d/.test(trimmed);
    if (isPurePhoneLike) {
        return matchesAnyAllowedPhone(trimmed);
    }

    const tokens = tokenizeDoctorSearchQuery(trimmed);
    if (tokens.length <= 1) {
        return false;
    }

    return tokens.every((tok) => {
        if (doctorMatchesTextToken(doc, tok.toLowerCase())) {
            return true;
        }
        if (!/[a-zA-Z]/.test(tok) && /\d/.test(tok)) {
            return matchesAnyAllowedPhone(tok);
        }
        return false;
    });
}

function extractSearchableClinicPhoneDigits(clinic) {
    const candidates = new Set();
    if (!clinic || typeof clinic !== 'object') return candidates;

    const cc = clinic.clinicPhoneCountryCode || clinic.clinic_phone_country_code || '+91';
    addPhoneDigitVariants(candidates, clinic.phone, cc);
    addPhoneDigitVariants(candidates, clinic.clinicPhone, cc);
    addPhoneDigitVariants(candidates, clinic.clinic_phone, cc);
    addPhoneDigitVariants(candidates, clinic.contact, cc);

    const userObj = Array.isArray(clinic.users) ? (clinic.users[0] || {}) : (clinic.users || clinic.user || {});
    if (userObj && userObj.phone) {
        addPhoneDigitVariants(candidates, userObj.phone, cc);
    }
    return candidates;
}

function clinicMatchesTextToken(clinic, tokenLower) {
    if (!tokenLower) return true;
    return (
        (clinic.clinicName || clinic.clinic_name || '').toLowerCase().includes(tokenLower) ||
        (clinic.clinicAddress || clinic.clinic_address || '').toLowerCase().includes(tokenLower) ||
        (clinic.location || '').toLowerCase().includes(tokenLower) ||
        (clinic.city || '').toLowerCase().includes(tokenLower) ||
        (clinic.district || '').toLowerCase().includes(tokenLower) ||
        (clinic.state || '').toLowerCase().includes(tokenLower) ||
        (clinic.pincode || '').toLowerCase().includes(tokenLower) ||
        (clinic.services || []).some((s) => String(s || '').toLowerCase().includes(tokenLower)) ||
        (clinic.associatedDoctors || []).some((d) =>
            `${d?.name || ''} ${d?.specialty || d?.speciality || ''} ${d?.pincode || ''} ${d?.city || ''}`.toLowerCase().includes(tokenLower)
        )
    );
}

function matchesClinicSearchQuery(clinic, rawQuery, options = {}) {
    const trimmed = String(rawQuery || '').trim();
    if (!trimmed) return true;

    const minPhoneDigits = Number.isInteger(options.minPhoneDigits) && options.minPhoneDigits > 0
        ? options.minPhoneDigits
        : 3;

    if (clinicMatchesTextToken(clinic, trimmed.toLowerCase())) {
        return true;
    }

    const phoneCandidates = extractSearchableClinicPhoneDigits(clinic);
    const isPurePhoneLike = !/[a-zA-Z]/.test(trimmed) && /\d/.test(trimmed);
    if (isPurePhoneLike) {
        return doctorMatchesPhoneToken(phoneCandidates, trimmed, minPhoneDigits);
    }

    const tokens = tokenizeDoctorSearchQuery(trimmed);
    if (tokens.length <= 1) {
        return false;
    }

    return tokens.every((tok) => {
        if (clinicMatchesTextToken(clinic, tok.toLowerCase())) {
            return true;
        }
        if (!/[a-zA-Z]/.test(tok) && /\d/.test(tok)) {
            return doctorMatchesPhoneToken(phoneCandidates, tok, minPhoneDigits);
        }
        return false;
    });
}

function extractSearchablePatientPhoneDigits(patient) {
    const candidates = new Set();
    if (!patient || typeof patient !== 'object') return candidates;

    const cc = patient.phoneCountryCode || patient.phone_country_code || '+91';
    addPhoneDigitVariants(candidates, patient.phone, cc);
    addPhoneDigitVariants(candidates, patient.mobile, cc);
    addPhoneDigitVariants(candidates, patient.patientPhone, cc);
    addPhoneDigitVariants(candidates, patient.patient_phone, cc);
    return candidates;
}

function patientMatchesTextToken(patient, tokenLower) {
    if (!tokenLower) return true;
    return (
        String(patient.id || '').toLowerCase().includes(tokenLower) ||
        String(patient.name || patient.patientName || patient.patient_name || '').toLowerCase().includes(tokenLower) ||
        String(patient.email || '').toLowerCase().includes(tokenLower) ||
        String(patient.city || '').toLowerCase().includes(tokenLower) ||
        String(patient.district || patient.districtName || patient.district_name || '').toLowerCase().includes(tokenLower) ||
        String(patient.state || '').toLowerCase().includes(tokenLower) ||
        String(patient.pincode || '').toLowerCase().includes(tokenLower) ||
        String(patient.address || patient.location || '').toLowerCase().includes(tokenLower)
    );
}

function matchesPatientSearchQuery(patient, rawQuery, options = {}) {
    const trimmed = String(rawQuery || '').trim();
    if (!trimmed) return true;

    const minPhoneDigits = Number.isInteger(options.minPhoneDigits) && options.minPhoneDigits > 0
        ? options.minPhoneDigits
        : 3;

    if (patientMatchesTextToken(patient, trimmed.toLowerCase())) {
        return true;
    }

    const phoneCandidates = extractSearchablePatientPhoneDigits(patient);
    const isPurePhoneLike = !/[a-zA-Z]/.test(trimmed) && /\d/.test(trimmed);
    if (isPurePhoneLike) {
        return doctorMatchesPhoneToken(phoneCandidates, trimmed, minPhoneDigits);
    }

    const tokens = tokenizeDoctorSearchQuery(trimmed);
    if (tokens.length <= 1) {
        return false;
    }

    return tokens.every((tok) => {
        if (patientMatchesTextToken(patient, tok.toLowerCase())) {
            return true;
        }
        if (!/[a-zA-Z]/.test(tok) && /\d/.test(tok)) {
            return doctorMatchesPhoneToken(phoneCandidates, tok, minPhoneDigits);
        }
        return false;
    });
}

module.exports = {
    normalizePhoneDigitsForSearch,
    extractSearchableDoctorPhoneDigits,
    extractSearchableClinicPhoneDigits,
    extractSearchablePatientPhoneDigits,
    tokenizeDoctorSearchQuery,
    matchesDoctorSearchQuery,
    matchesClinicSearchQuery,
    matchesPatientSearchQuery,
};


registerLazyModule("utils/doctorSearchHelper", module.exports);
export default module.exports;
