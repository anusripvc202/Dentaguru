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

function stripDoctorTitlePrefix(str) {
    return String(str || '').trim().replace(/^(?:(?:dr\.?|doctor)\s+)+/i, '').trim();
}

function isDoctorTitleToken(token) {
    return /^(?:dr\.?|doctor)$/i.test(String(token || '').trim());
}

function isActiveClinicAssociation(assoc) {
    if (!assoc || typeof assoc !== 'object') return false;
    const status = String(assoc.status || '').trim().toUpperCase();
    return status !== 'REMOVED' && status !== 'INACTIVE';
}

function doctorMatchesTextToken(doc, tokenLower) {
    if (!tokenLower) return true;
    const rawName = String(doc.name || '').toLowerCase();
    const rawFullName = String(doc.fullName || '').toLowerCase();
    const strippedName = stripDoctorTitlePrefix(rawName);
    const strippedFullName = stripDoctorTitlePrefix(rawFullName);
    const strippedToken = stripDoctorTitlePrefix(tokenLower);
    const nameMatches = (q) =>
        rawName.includes(q) ||
        rawFullName.includes(q) ||
        (strippedName && strippedName.includes(q)) ||
        (strippedFullName && strippedFullName.includes(q));

    if (nameMatches(tokenLower)) return true;
    if (strippedToken && strippedToken !== tokenLower && nameMatches(strippedToken)) return true;

    return (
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

    const nonTitleTokens = tokens.filter((tok) => !isDoctorTitleToken(tok));
    const effectiveTokens = nonTitleTokens.length > 0 ? nonTitleTokens : tokens;

    return effectiveTokens.every((tok) => {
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

function clinicOwnMatchesTextToken(clinic, tokenLower) {
    if (!tokenLower) return true;
    return (
        (clinic.clinicName || clinic.clinic_name || '').toLowerCase().includes(tokenLower) ||
        (clinic.clinicAddress || clinic.clinic_address || '').toLowerCase().includes(tokenLower) ||
        (clinic.location || '').toLowerCase().includes(tokenLower) ||
        (clinic.city || '').toLowerCase().includes(tokenLower) ||
        (clinic.district || '').toLowerCase().includes(tokenLower) ||
        (clinic.state || '').toLowerCase().includes(tokenLower) ||
        (clinic.pincode || '').toLowerCase().includes(tokenLower) ||
        (clinic.services || []).some((s) => String(s || '').toLowerCase().includes(tokenLower))
    );
}

function associatedDoctorMatchesTextToken(d, tokenLower) {
    if (!d || typeof d !== 'object') return false;
    if (!isActiveClinicAssociation(d)) return false;
    const rawName = String(d.name || d.fullName || '').toLowerCase();
    const strippedName = stripDoctorTitlePrefix(rawName);
    const strippedToken = stripDoctorTitlePrefix(tokenLower);
    const nameMatch = (q) => rawName.includes(q) || (strippedName && strippedName.includes(q));
    if (nameMatch(tokenLower)) return true;
    if (strippedToken && strippedToken !== tokenLower && nameMatch(strippedToken)) return true;
    return `${d.specialty || d.speciality || ''} ${d.pincode || ''} ${d.city || ''}`
        .toLowerCase()
        .includes(tokenLower);
}

function clinicMatchesTextToken(clinic, tokenLower) {
    if (!tokenLower) return true;
    if (clinicOwnMatchesTextToken(clinic, tokenLower)) return true;
    return (clinic.associatedDoctors || []).some((d) =>
        associatedDoctorMatchesTextToken(d, tokenLower)
    );
}

function matchesClinicSearchQuery(clinic, rawQuery, options = {}) {
    const trimmed = String(rawQuery || '').trim();
    if (!trimmed) return true;

    const minPhoneDigits = Number.isInteger(options.minPhoneDigits) && options.minPhoneDigits > 0
        ? options.minPhoneDigits
        : 3;

    const trimmedLower = trimmed.toLowerCase();
    if (clinicMatchesTextToken(clinic, trimmedLower)) {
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

    // Tokens not matched by the clinic's own fields/phone must ALL match the SAME single
    // active associated doctor so unrelated doctors in a clinic cannot jointly satisfy a query
    // (e.g., Doctor A matching "Dr." + Doctor B matching "Loke").
    const unmatchedTokens = tokens.filter((tok) => {
        if (clinicOwnMatchesTextToken(clinic, tok.toLowerCase())) return false;
        if (!/[a-zA-Z]/.test(tok) && /\d/.test(tok) && doctorMatchesPhoneToken(phoneCandidates, tok, minPhoneDigits)) {
            return false;
        }
        return true;
    });

    if (unmatchedTokens.length === 0) {
        return true;
    }

    const nonTitleDocTokens = unmatchedTokens.filter((tok) => !isDoctorTitleToken(tok));
    const effectiveDocTokens = nonTitleDocTokens.length > 0 ? nonTitleDocTokens : unmatchedTokens;

    return (clinic.associatedDoctors || []).some((d) =>
        effectiveDocTokens.every((tok) => associatedDoctorMatchesTextToken(d, tok.toLowerCase()))
    );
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

const CLINIC_FACILITY_KEYWORD_RE =
    /\b(?:clinic|clinics|hospital|hospitals|center|centre|studio|dental|polyclinic|diagnostics|diagnostic|lab|labs|pharmacy|medicals|healthcare|institute|foundation|multispecialty|multispeciality)\b/i;

function isDoctorPrefixedQuery(rawQuery) {
    return /^(?:dr\.?|doctor)\s+\S/i.test(String(rawQuery || '').trim());
}

/**
 * Deterministically classifies Find Doctors search intent:
 * - 'none': empty query
 * - 'phoneOrPincode': numeric / phone-formatted input (e.g., "500100", "7095015195", "+91 91234 56780")
 * - 'doctorPrefix': explicitly prefixed doctor query (e.g., "Dr. Sri", "Doctor Loke")
 * - 'clinic': contains a facility keyword (e.g., "Srinus Clinic", "Raghu Hospital") or exact full clinic name
 * - 'plainText': partial name / specialty / location text (e.g., "sri", "rag", "Cardiology", "Banjara Hills")
 */
function classifySearchIntent(rawQuery, exactClinicNames = null) {
    const trimmed = String(rawQuery || '').trim();
    if (!trimmed) return 'none';
    if (!/[a-zA-Z]/.test(trimmed) && /\d/.test(trimmed)) return 'phoneOrPincode';
    if (isDoctorPrefixedQuery(trimmed)) return 'doctorPrefix';
    if (CLINIC_FACILITY_KEYWORD_RE.test(trimmed)) return 'clinic';
    if (exactClinicNames) {
        const lower = trimmed.toLowerCase();
        for (const name of exactClinicNames) {
            if (String(name || '').trim().toLowerCase() === lower) {
                return 'clinic';
            }
        }
    }
    return 'plainText';
}

function matchesDoctorNameOnly(doc, rawQuery) {
    const trimmed = String(rawQuery || '').trim();
    if (!trimmed || !doc || typeof doc !== 'object') return false;
    const rawName = String(doc.name || '').toLowerCase();
    const rawFullName = String(doc.fullName || '').toLowerCase();
    const strippedName = stripDoctorTitlePrefix(rawName);
    const strippedFullName = stripDoctorTitlePrefix(rawFullName);

    const tokenMatchesName = (tokLower) => {
        const strippedTok = stripDoctorTitlePrefix(tokLower);
        const hit = (needle) =>
            rawName.includes(needle) ||
            rawFullName.includes(needle) ||
            (strippedName && strippedName.includes(needle)) ||
            (strippedFullName && strippedFullName.includes(needle));
        if (hit(tokLower)) return true;
        if (strippedTok && strippedTok !== tokLower && hit(strippedTok)) return true;
        return false;
    };

    if (tokenMatchesName(trimmed.toLowerCase())) return true;
    const tokens = tokenizeDoctorSearchQuery(trimmed);
    if (tokens.length <= 1) return false;
    const nonTitleTokens = tokens.filter((t) => !isDoctorTitleToken(t));
    const effective = nonTitleTokens.length > 0 ? nonTitleTokens : tokens;
    return effective.every((t) => tokenMatchesName(t.toLowerCase()));
}

function matchesDoctorSpecialtyOrQualification(doc, rawQuery) {
    const trimmed = String(rawQuery || '').trim().toLowerCase();
    if (!trimmed || !doc || typeof doc !== 'object') return false;
    const check = (tok) =>
        (doc.specialty || '').toLowerCase().includes(tok) ||
        (doc.speciality || '').toLowerCase().includes(tok) ||
        (doc.department || '').toLowerCase().includes(tok) ||
        (doc.qualification || '').toLowerCase().includes(tok) ||
        (doc.languages || []).some((l) => String(l || '').toLowerCase().includes(tok));
    if (check(trimmed)) return true;
    const tokens = tokenizeDoctorSearchQuery(trimmed);
    return tokens.length > 1 && tokens.every((t) => check(t.toLowerCase()));
}

function matchesDoctorLocationOnly(doc, rawQuery) {
    const trimmed = String(rawQuery || '').trim().toLowerCase();
    if (!trimmed || !doc || typeof doc !== 'object') return false;
    const city = String(doc.city || '').toLowerCase();
    const district = String(doc.district || '').toLowerCase();
    const state = String(doc.state || '').toLowerCase();
    // Require exact city/district/state match (avoid 3-letter clinic prefixes hitting address fragments),
    // OR multi-word address phrase match (e.g., "Banjara Hills").
    if (
        (city && city === trimmed) ||
        (district && district === trimmed) ||
        (state && state === trimmed)
    ) {
        return true;
    }
    const tokens = tokenizeDoctorSearchQuery(trimmed);
    if (tokens.length >= 2) {
        const addr = `${doc.clinicAddress || ''} ${doc.location || ''} ${city} ${district} ${state}`.toLowerCase();
        return addr.includes(trimmed) || tokens.every((t) => addr.includes(t.toLowerCase()));
    }
    return false;
}

function matchesClinicNameOnly(clinic, rawQuery) {
    const trimmed = String(rawQuery || '').trim().toLowerCase();
    if (!trimmed || !clinic || typeof clinic !== 'object') return false;
    const name = String(clinic.clinicName || clinic.clinic_name || '').trim().toLowerCase();
    if (!name) return false;
    if (name.includes(trimmed)) return true;
    const tokens = tokenizeDoctorSearchQuery(trimmed);
    return tokens.length > 1 && tokens.every((t) => name.includes(t.toLowerCase()));
}

function matchesDoctorClinicNameOnly(doc, rawQuery) {
    const trimmed = String(rawQuery || '').trim().toLowerCase();
    if (!trimmed || !doc || typeof doc !== 'object') return false;
    const tokens = tokenizeDoctorSearchQuery(trimmed);
    const hit = (rawName) => {
        const name = String(rawName || '').trim().toLowerCase();
        if (!name) return false;
        if (name.includes(trimmed)) return true;
        return tokens.length > 1 && tokens.every((t) => name.includes(t.toLowerCase()));
    };
    if (hit(doc.clinicName || doc.clinic_name || '')) return true;
    return (doc.associatedClinics || []).some(
        (a) => isActiveClinicAssociation(a) && hit(a?.clinicName || a?.clinic_name || '')
    );
}

/**
 * Filters a list of formatted doctors according to deterministic search intent.
 * Doctor name, specialty/qualification, and location always take priority over partial
 * clinic names (so searching "sri" with "Dr. Sri" present never pulls in "Srinus Clinic").
 * If none of those match, falls back to partial clinic name matching (e.g., "gls" ->
 * "GLS DENTAL LASER & IMPLANT CENTRE").
 */
function filterDoctorsBySearchIntent(doctors, rawQuery, options = {}) {
    const list = Array.isArray(doctors) ? doctors : [];
    const trimmed = String(rawQuery || '').trim();
    if (!trimmed) return list;

    const exactClinicNames = options.exactClinicNames || new Set(
        list.map((d) => String(d?.clinicName || '').trim().toLowerCase()).filter(Boolean)
    );
    const intent = classifySearchIntent(trimmed, exactClinicNames);

    if (intent === 'phoneOrPincode' || intent === 'clinic') {
        return list.filter((d) => matchesDoctorSearchQuery(d, trimmed, {
            ...options,
            extraPhoneNumbers: options.getExtraPhoneNumbers ? options.getExtraPhoneNumbers(d) : options.extraPhoneNumbers,
        }));
    }
    if (intent === 'doctorPrefix') {
        return list.filter((d) => matchesDoctorNameOnly(d, trimmed));
    }

    // intent === 'plainText': strict priority order, with partial clinicName as final fallback
    const nameMatches = list.filter((d) => matchesDoctorNameOnly(d, trimmed));
    if (nameMatches.length > 0) return nameMatches;

    const specMatches = list.filter((d) => matchesDoctorSpecialtyOrQualification(d, trimmed));
    if (specMatches.length > 0) return specMatches;

    const locMatches = list.filter((d) => matchesDoctorLocationOnly(d, trimmed));
    if (locMatches.length > 0) return locMatches;

    return list.filter((d) => matchesDoctorClinicNameOnly(d, trimmed));
}

function filterClinicsBySearchIntent(clinics, rawQuery, options = {}) {
    const list = Array.isArray(clinics) ? clinics : [];
    const trimmed = String(rawQuery || '').trim();
    if (!trimmed) return list;

    const exactClinicNames = options.exactClinicNames || new Set(
        list.map((c) => String(c?.clinicName || c?.clinic_name || '').trim().toLowerCase()).filter(Boolean)
    );
    const intent = classifySearchIntent(trimmed, exactClinicNames);

    if (intent === 'phoneOrPincode' || intent === 'clinic') {
        return list.filter((c) => matchesClinicSearchQuery(c, trimmed, options));
    }
    if (intent === 'doctorPrefix') {
        return list.filter((c) =>
            (c.associatedDoctors || []).some((d) => isActiveClinicAssociation(d) && matchesDoctorNameOnly(d, trimmed))
        );
    }

    // intent === 'plainText': derive clinics from matching associated doctors first,
    // then fall back to partial clinic name match (e.g., "gls" -> "GLS DENTAL LASER & IMPLANT CENTRE").
    const byDocName = list.filter((c) =>
        (c.associatedDoctors || []).some((d) => isActiveClinicAssociation(d) && matchesDoctorNameOnly(d, trimmed))
    );
    if (byDocName.length > 0) return byDocName;

    const byDocSpec = list.filter((c) =>
        (c.associatedDoctors || []).some((d) => isActiveClinicAssociation(d) && matchesDoctorSpecialtyOrQualification(d, trimmed))
    );
    if (byDocSpec.length > 0) return byDocSpec;

    const byDocLoc = list.filter((c) =>
        (c.associatedDoctors || []).some((d) => isActiveClinicAssociation(d) && matchesDoctorLocationOnly(d, trimmed))
    );
    if (byDocLoc.length > 0) return byDocLoc;

    return list.filter((c) => matchesClinicNameOnly(c, trimmed));
}

module.exports = {
    normalizePhoneDigitsForSearch,
    extractSearchableDoctorPhoneDigits,
    extractSearchableClinicPhoneDigits,
    extractSearchablePatientPhoneDigits,
    tokenizeDoctorSearchQuery,
    classifySearchIntent,
    matchesDoctorNameOnly,
    matchesDoctorSpecialtyOrQualification,
    matchesDoctorLocationOnly,
    matchesClinicNameOnly,
    matchesDoctorClinicNameOnly,
    filterDoctorsBySearchIntent,
    filterClinicsBySearchIntent,
    matchesDoctorSearchQuery,
    matchesClinicSearchQuery,
    matchesPatientSearchQuery,
};
