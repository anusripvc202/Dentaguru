// Auto-ported from backend/src/utils/doctorClinicLocationHelper.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {

    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in utils/doctorClinicLocationHelper`);
  }
}

/**
 * Doctor Clinic Details & OpenStreetMap Coordinates Validation Helper
 * Shared across authController, clinicController, and Schemas.js.
 */

function parseCoordinateValue(raw, min, max) {
    if (raw === undefined) return undefined;
    if (raw === null || String(raw).trim() === '') return null;
    const num = Number(raw);
    if (!Number.isFinite(num) || num < min || num > max) {
        return NaN;
    }
    return num;
}

/**
 * Validates latitude/longitude pair.
 * - Both omitted -> { ok: true, hasUpdate: false, latitude: undefined, longitude: undefined }
 * - clearLocation === true or both explicitly null/empty -> { ok: true, hasUpdate: true, latitude: null, longitude: null }
 * - One provided without the other or out of range -> { ok: false, message }
 */
function validateCoordinates(rawLat, rawLng, clearLocation = false) {
    if (clearLocation === true) {
        return { ok: true, hasUpdate: true, latitude: null, longitude: null };
    }
    const lat = parseCoordinateValue(rawLat, -90, 90);
    const lng = parseCoordinateValue(rawLng, -180, 180);

    if (lat === undefined && lng === undefined) {
        return { ok: true, hasUpdate: false, latitude: undefined, longitude: undefined };
    }
    if (lat === null && lng === null) {
        return { ok: true, hasUpdate: true, latitude: null, longitude: null };
    }
    if (Number.isNaN(lat) || Number.isNaN(lng)) {
        return {
            ok: false,
            message: 'Invalid map coordinates. Latitude must be between -90 and 90, and longitude between -180 and 180.'
        };
    }
    if (lat === null || lat === undefined || lng === null || lng === undefined) {
        return {
            ok: false,
            message: 'Both latitude and longitude must be provided together when setting a map location.'
        };
    }
    return {
        ok: true,
        hasUpdate: true,
        latitude: Number(lat.toFixed(6)),
        longitude: Number(lng.toFixed(6))
    };
}

function isValidIndianPincode(raw) {
    if (raw === undefined || raw === null) return false;
    return /^\d{6}$/.test(String(raw).trim());
}

/**
 * Validates whether a string is a safe Google Maps / GMB URL.
 */
function isValidGoogleMapsUrl(raw) {
    const str = String(raw || '').trim();
    if (!str) return false;
    let normalized = str;
    if (!normalized.includes('://')) {
        normalized = `https://${normalized}`;
    }
    try {
        const parsed = new URL(normalized);
        const host = parsed.hostname.toLowerCase();
        const allowed = new Set([
            'google.com',
            'www.google.com',
            'maps.google.com',
            'google.co.in',
            'www.google.co.in',
            'maps.google.co.in',
            'maps.app.goo.gl',
            'goo.gl',
            'g.page',
            'share.google',
        ]);
        if (!allowed.has(host)) return false;
        if (host === 'goo.gl' && !parsed.pathname.toLowerCase().startsWith('/maps')) return false;
        if ((host === 'google.com' || host === 'www.google.com' || host === 'google.co.in' || host === 'www.google.co.in') &&
            !parsed.pathname.toLowerCase().startsWith('/maps')) {
            return false;
        }
        return true;
    } catch (_) {
        return false;
    }
}

/**
 * Validates all required doctor clinic registration fields.
 */
function validateDoctorRegistrationClinicFields({
    clinicName,
    clinicAddress,
    city,
    state,
    pincode,
    latitude,
    longitude,
    placeId,
    mapsUrl
}) {
    const cleanClinicName = (clinicName || '').toString().trim();
    const cleanClinicAddress = (clinicAddress || '').toString().trim();
    const cleanCity = (city || '').toString().trim();
    const cleanState = (state || '').toString().trim();
    const cleanPincode = (pincode !== undefined && pincode !== null) ? String(pincode).trim() : '';

    if (!cleanClinicName) {
        return { ok: false, message: 'Clinic name is required for doctor registration.' };
    }
    if (!cleanClinicAddress) {
        return { ok: false, message: 'Clinic address is required for doctor registration.' };
    }
    if (!cleanCity) {
        return { ok: false, message: 'City is required for doctor registration.' };
    }
    if (!cleanState) {
        return { ok: false, message: 'State is required for doctor registration.' };
    }
    if (!cleanPincode || !isValidIndianPincode(cleanPincode)) {
        return { ok: false, message: 'Please enter a valid 6-digit pincode.' };
    }

    const hasMapsLink = isValidGoogleMapsUrl(mapsUrl) || isValidGoogleMapsUrl(placeId);
    const coordCheck = validateCoordinates(latitude, longitude, false);
    if (!coordCheck.ok) {
        return coordCheck;
    }
    if (!hasMapsLink && (!coordCheck.hasUpdate || coordCheck.latitude === null || coordCheck.longitude === null)) {
        return { ok: false, message: 'Please add a valid Google Maps / GMB directions link.' };
    }

    return {
        ok: true,
        clinicName: cleanClinicName,
        clinicAddress: cleanClinicAddress,
        city: cleanCity,
        state: cleanState,
        pincode: cleanPincode,
        latitude: coordCheck.hasUpdate ? coordCheck.latitude : null,
        longitude: coordCheck.hasUpdate ? coordCheck.longitude : null
    };
}

/**
 * Validates Doctor Registration fields:
 * - Mandatory: Doctor Name, Speciality, Languages You Consult In (>= 1), Qualification, City, and 6-digit Pincode.
 * - Optional: Clinic Name, Clinic Address, State, Years of Practice, and Clinic Map Coordinates.
 * - Any optional field provided by the doctor is still validated properly.
 * - Never injects default or hardcoded coordinates when map location is omitted.
 */
function validateOptionalDoctorRegistrationFields({
    name,
    specialty,
    qualification,
    languages,
    clinicName,
    clinicAddress,
    city,
    state,
    pincode,
    latitude,
    longitude,
    experienceYears
}) {
    const cleanName = (name || '').toString().trim();
    const cleanSpecialty = (specialty || '').toString().trim();
    const cleanQualification = (qualification || '').toString().trim();
    const cleanClinicName = (clinicName || '').toString().trim();
    const cleanClinicAddress = (clinicAddress || '').toString().trim();
    const cleanCity = (city || '').toString().trim();
    const cleanState = (state || '').toString().trim();
    const cleanPincode = (pincode !== undefined && pincode !== null) ? String(pincode).trim() : '';

    let cleanLanguages = [];
    if (Array.isArray(languages)) {
        cleanLanguages = languages.map((l) => (l || '').toString().trim()).filter(Boolean);
    } else if (typeof languages === 'string' && languages.trim().length > 0) {
        cleanLanguages = languages.split(',').map((s) => s.trim()).filter(Boolean);
    }

    if (!cleanName) {
        return { ok: false, message: 'Doctor name is required.' };
    }
    const lowerSpec = cleanSpecialty.toLowerCase();
    const INVALID_SPECIALTIES = new Set([
        '', 'null', 'undefined', 'none', 'n/a', 'na', 'all', 'all specialties',
        'not available', 'specialization not available', 'speciality not available',
    ]);
    if (!cleanSpecialty || INVALID_SPECIALTIES.has(lowerSpec)) {
        return { ok: false, message: 'Please select your specialization.' };
    }
    if (cleanLanguages.length === 0) {
        return { ok: false, message: 'Please select at least one language you consult in.' };
    }
    if (!cleanQualification) {
        return { ok: false, message: 'Qualification is required.' };
    }
    if (!cleanCity) {
        return { ok: false, message: 'City is required for doctor registration.' };
    }
    if (!cleanPincode || !isValidIndianPincode(cleanPincode)) {
        return { ok: false, message: 'Please enter a valid 6-digit pincode.' };
    }

    let parsedExperienceYears = null;
    if (experienceYears !== undefined && experienceYears !== null && String(experienceYears).trim() !== '') {
        const rawExp = String(experienceYears).trim();
        if (!/^\d+$/.test(rawExp)) {
            return { ok: false, message: 'Please enter valid years of practice (0-70).' };
        }
        const numExp = parseInt(rawExp, 10);
        if (Number.isNaN(numExp) || numExp < 0 || numExp > 70) {
            return { ok: false, message: 'Please enter valid years of practice (0-70).' };
        }
        parsedExperienceYears = numExp;
    }

    const coordCheck = validateCoordinates(latitude, longitude, false);
    if (!coordCheck.ok) {
        return coordCheck;
    }
    const resolvedLat = (coordCheck.hasUpdate && coordCheck.latitude !== undefined) ? coordCheck.latitude : null;
    const resolvedLng = (coordCheck.hasUpdate && coordCheck.longitude !== undefined) ? coordCheck.longitude : null;

    return {
        ok: true,
        name: cleanName,
        specialty: cleanSpecialty,
        qualification: cleanQualification,
        languages: cleanLanguages,
        clinicName: cleanClinicName,
        clinicAddress: cleanClinicAddress,
        city: cleanCity,
        state: cleanState,
        pincode: cleanPincode,
        experienceYears: parsedExperienceYears,
        latitude: resolvedLat,
        longitude: resolvedLng
    };
}

function parseUserDeviceMeta(rawDeviceToken) {
    if (!rawDeviceToken || typeof rawDeviceToken !== 'string') return {};
    const trimmed = rawDeviceToken.trim();
    if (!trimmed.startsWith('{')) return {};
    try {
        const parsed = JSON.parse(trimmed);
        return parsed && typeof parsed === 'object' ? parsed : {};
    } catch (_) {
        return {};
    }
}

module.exports = {
    parseCoordinateValue,
    validateCoordinates,
    isValidIndianPincode,
    validateDoctorRegistrationClinicFields,
    validateOptionalDoctorRegistrationFields,
    parseUserDeviceMeta
};


registerLazyModule("utils/doctorClinicLocationHelper", module.exports);
export default module.exports;
