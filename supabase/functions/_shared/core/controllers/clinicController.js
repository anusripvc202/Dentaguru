// Auto-ported from backend/src/controllers/clinicController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from 'node:crypto';
import __dep_1 from '../../multerCompat.js';
import __dep_2 from '../config/supabase.js';
import __dep_3 from '../config/secrets.js';
import __dep_4 from '../services/supabaseStorageService.js';
import __dep_5 from '../utils/clinicPatientAccessHelper.js';
import __dep_6 from '../middleware/auth.js';
import __dep_7 from '../utils/paginationHelper.js';
import __dep_8 from '../models/Schemas.js';
import __dep_9 from '../utils/doctorClinicLocationHelper.js';
import __dep_10 from '../utils/certificateVerificationHelper.js';
import __dep_11 from '../utils/doctorContactPrivacyHelper.js';
import __dep_12 from '../utils/doctorSearchHelper.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "crypto": return __dep_0;
    case "multer": return __dep_1;
    case "../config/supabase": return __dep_2;
    case "../config/secrets": return __dep_3;
    case "../services/supabaseStorageService": return __dep_4;
    case "../utils/clinicPatientAccessHelper": return __dep_5;
    case "../middleware/auth": return __dep_6;
    case "../utils/paginationHelper": return __dep_7;
    case "../models/Schemas": return __dep_8;
    case "../utils/doctorClinicLocationHelper": return __dep_9;
    case "../utils/certificateVerificationHelper": return __dep_10;
    case "../utils/doctorContactPrivacyHelper": return __dep_11;
    case "../utils/doctorSearchHelper": return __dep_12;
    case "../utils/accountStatusHelper": return getLazyModule("utils/accountStatusHelper");
    case "../services/smartSchedulingEngine": return getLazyModule("services/smartSchedulingEngine");
    case "../utils/doctorPatientAccessHelper": return getLazyModule("utils/doctorPatientAccessHelper");
    case "../utils/accountPurgeHelper": return getLazyModule("utils/accountPurgeHelper");
    case "./authController": return getLazyModule("controllers/authController");
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/clinicController`);
  }
}

const crypto = require('crypto');
const multer = require('multer');
const { supabaseAdmin } = require('../config/supabase');
const { isCloudEnv } = require('../config/secrets');
const supabaseStorageService = require('../services/supabaseStorageService');
const { resolveStrictClinicScope } = require('../utils/clinicPatientAccessHelper');
const { resolveCallerAccessContext } = require('../middleware/auth');
const { parsePaginationParams, paginateArray } = require('../utils/paginationHelper');
const {
    User,
    Clinic,
    ClinicDoctor,
    Dentist,
    District,
    SubAdminDistrict,
    SubAdminPermission,
    Notification,
    resolveClinicIds,
    resolveMedicalSpecialtyRecord,
    resolveClinicDepartmentsSelection,
    matchesSpecialtyQuery,
    getDefaultQualificationForSpecialty,
    isDoctorRecordAvailable,
    normalizeAvailabilityStatus,
    resolveDoctorConsultationModes,
    normalizeLanguagesList,
    parseLanguageFilters,
    extractDoctorLanguages,
    doctorMatchesLanguages,
    mergeSupportedAndDoctorLanguages
} = require('../models/Schemas');
const {
    validateCoordinates,
    validateDoctorRegistrationClinicFields,
    isValidIndianPincode,
    parseUserDeviceMeta
} = require('../utils/doctorClinicLocationHelper');
const {
    VERIFICATION_STATUS,
    isAdminVerifier,
    resolveCertificateInfo,
    isDoctorPubliclyApproved,
    isClinicPubliclyApproved,
    hasVerificationStatusTamperingAttempt,
} = require('../utils/certificateVerificationHelper');
const {
    sanitizeDisplayEmail,
    validateContactPhone,
    canViewDoctorPersonalPhone,
    extractDoctorContactInfo,
    buildContactFieldsForViewer,
    sanitizeNestedDoctorUserForViewer,
    buildStoredDoctorContactsObject,
} = require('../utils/doctorContactPrivacyHelper');
const {
    matchesDoctorSearchQuery,
    matchesClinicSearchQuery,
    filterDoctorsBySearchIntent,
    filterClinicsBySearchIntent,
} = require('../utils/doctorSearchHelper');

function isAdminFeeViewer(req, targetEntity = null) {
    const role = (req?.user?.role || '').toString().trim().toLowerCase();
    if (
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
    ) {
        return true;
    }
    if (targetEntity && typeof targetEntity === 'object') {
        const callerId = String(req?.user?.id || '').trim();
        if (!callerId) return false;
        if (role === 'dentist' || role === 'doctor') {
            return callerId === String(targetEntity.user_id || targetEntity.users?.id || '').trim() ||
                callerId === String(targetEntity.id || '').trim();
        }
        if (role === 'clinic' || role === 'clinic_admin' || role === 'clinic_manager') {
            return callerId === String(targetEntity.user_id || targetEntity.users?.id || '').trim() ||
                callerId === String(targetEntity.id || targetEntity.clinic_id || '').trim();
        }
    }
    return false;
}

const CLINIC_CONTROLLER_PERMISSION_ALIASES = {
    CLINIC_VIEW: ['CLINIC_VIEW', 'CLINICS', 'CLINIC_MANAGE', 'MANAGE_CLINICS', 'VIEW_CLINICS'],
    CLINIC_MANAGE: ['CLINIC_MANAGE', 'CLINICS', 'MANAGE_CLINICS'],
    DENTIST_VIEW: ['DENTIST_VIEW', 'DOCTORS', 'DOCTOR_VIEW', 'DENTIST_MANAGE', 'DENTIST_VERIFY', 'DENTIST_EDIT', 'DENTIST_CREATE', 'VIEW_DENTISTS', 'MANAGE_DOCTORS'],
    DENTIST_EDIT: ['DENTIST_EDIT', 'DOCTORS', 'DENTIST_VERIFY', 'DENTIST_MANAGE', 'MANAGE_DOCTORS'],
    DENTIST_CREATE: ['DENTIST_CREATE', 'DOCTORS', 'DENTIST_MANAGE', 'MANAGE_DOCTORS'],
    DENTIST_MANAGE: ['DENTIST_MANAGE', 'DOCTORS', 'DENTIST_EDIT', 'MANAGE_DOCTORS'],
};

function buildEntityLocationPayload(entity) {
    if (!entity || typeof entity !== 'object') return null;
    const nestedClinic = Array.isArray(entity.clinics) ? (entity.clinics[0] || {}) : (entity.clinics || {});
    const nestedUser = Array.isArray(entity.users) ? (entity.users[0] || {}) : (entity.users || {});
    const loc = {
        districtId: entity.district_id || entity.districtId || nestedClinic.district_id || nestedUser.district_id || '',
        district: entity.district || nestedClinic.district || nestedUser.district || '',
        city: entity.city || nestedClinic.city || nestedUser.city || '',
        state: entity.state || nestedClinic.state || nestedUser.state || '',
        pincode: entity.pincode || nestedClinic.pincode || nestedUser.pincode || '',
        location: entity.location || entity.clinic_address || nestedClinic.location || '',
        device_token: nestedUser.device_token || entity.device_token || null,
    };
    const hasAnyLoc = Boolean(loc.districtId || loc.district || loc.city || loc.state || loc.pincode || loc.location);
    return hasAnyLoc ? loc : null;
}

/**
 * Strict Admin / Coordinator RBAC + District scoping check for clinic & doctor operations.
 * - Main Admin: unrestricted global access.
 * - Sub-Admin / Coordinator: MUST be ACTIVE, MUST hold at least one required permission,
 *   AND (when targetEntity is provided) targetEntity MUST fall within assigned districts.
 * - All other roles: returns { isAdmin: false, allowed: false }.
 */
async function authorizeClinicOrDoctorAdminAction(req, { requiredPermissions = [], targetEntity = null } = {}) {
    if (!req?.user?.id) {
        return { isAdmin: false, isMainAdmin: false, isSubAdmin: false, allowed: false, status: 401, message: 'Authentication required.' };
    }
    const ctx = await resolveCallerAccessContext(req);
    if (ctx.isMainAdmin) {
        return { isAdmin: true, isMainAdmin: true, isSubAdmin: false, allowed: true, ctx };
    }
    if (!ctx.isSubAdmin) {
        return { isAdmin: false, isMainAdmin: false, isSubAdmin: false, allowed: false, ctx };
    }

    const statusUpper = String(ctx.user?.status || req.user?.status || 'ACTIVE').trim().toUpperCase();
    if (['INACTIVE', 'DEACTIVATED', 'SUSPENDED', 'BLOCKED', 'DELETED'].includes(statusUpper)) {
        return {
            isAdmin: true,
            isMainAdmin: false,
            isSubAdmin: true,
            allowed: false,
            status: 403,
            code: 'ACCOUNT_DEACTIVATED',
            message: 'Access Denied: Your Coordinator account has been deactivated.',
            ctx
        };
    }

    let callerPerms = Array.isArray(ctx.user?.permissions) ? ctx.user.permissions : [];
    if (callerPerms.length === 0 && ctx.userId && SubAdminPermission && typeof SubAdminPermission.getPermissionsForUser === 'function') {
        callerPerms = await SubAdminPermission.getPermissionsForUser(ctx.userId).catch(() => []);
    }
    const upperCallerPerms = new Set(callerPerms.map(p => String(p || '').trim().toUpperCase()).filter(Boolean));

    if (requiredPermissions.length > 0) {
        const accepted = new Set();
        for (const reqPerm of requiredPermissions) {
            const key = String(reqPerm || '').trim().toUpperCase();
            if (!key) continue;
            accepted.add(key);
            const aliases = CLINIC_CONTROLLER_PERMISSION_ALIASES[key] || [];
            for (const a of aliases) accepted.add(a);
        }
        const hasPerm = Array.from(accepted).some(p => upperCallerPerms.has(p));
        if (!hasPerm) {
            return {
                isAdmin: true,
                isMainAdmin: false,
                isSubAdmin: true,
                allowed: false,
                status: 403,
                code: 'FORBIDDEN_MISSING_PERMISSION',
                message: `Access Denied: Missing required Coordinator permission (${requiredPermissions.join(' or ')}).`,
                ctx
            };
        }
    }

    if (targetEntity) {
        if (!Array.isArray(ctx.assignedDistricts) || ctx.assignedDistricts.length === 0) {
            return {
                isAdmin: true,
                isMainAdmin: false,
                isSubAdmin: true,
                allowed: false,
                status: 403,
                code: 'FORBIDDEN_DISTRICT_SCOPE',
                message: 'Access Denied: No districts are assigned to your Coordinator account.',
                ctx
            };
        }
        const locPayload = buildEntityLocationPayload(targetEntity);
        const districtCheck = locPayload
            ? SubAdminDistrict.canSubAdminAccessPatientSync(ctx.assignedDistricts, locPayload)
            : { allowed: false };
        if (!districtCheck.allowed) {
            return {
                isAdmin: true,
                isMainAdmin: false,
                isSubAdmin: true,
                allowed: false,
                status: 403,
                code: 'FORBIDDEN_DISTRICT_SCOPE',
                message: 'Access Denied: This clinic or doctor is outside your assigned district(s).',
                ctx
            };
        }
    }

    return { isAdmin: true, isMainAdmin: false, isSubAdmin: true, allowed: true, ctx };
}

function stripFeeAndPricingFields(obj) {
    if (!obj || typeof obj !== 'object') return obj;
    const copy = { ...obj };
    delete copy.pricing;
    delete copy.procedure_fees;
    delete copy.procedureFees;
    delete copy.treatment_prices;
    delete copy.treatmentPrices;
    delete copy.consultation_fee;
    delete copy.consultationFee;
    delete copy.service_charges;
    delete copy.serviceCharges;
    return copy;
}

function formatClinicRecord(c, associatedDoctorsCount = null, options = {}) {
    if (!c) return null;
    const includeFees = Boolean(options?.includeFees);
    const baseRecord = includeFees ? { ...c } : stripFeeAndPricingFields(c);
    delete baseRecord.certificate_storage_path;
    delete baseRecord.certificate_storage_bucket;
    delete baseRecord.certificateStoragePath;
    delete baseRecord.certificateStorageBucket;
    const certInfo = resolveCertificateInfo(c, 'clinic');
    const uObj = Array.isArray(c.users) ? (c.users[0] || {}) : (c.users || {});
    const uMeta = parseUserDeviceMeta(uObj.device_token);
    const clinicAddress = String(c.clinic_address || c.clinicAddress || c.location || uMeta.clinicAddress || '').trim();
    const city = String(c.city || uObj.city || uMeta.city || '').trim();
    const district = String(c.district || uObj.district || uMeta.district || '').trim();
    const state = String(c.state || uObj.state || uMeta.state || '').trim();
    const pincode = String(c.pincode || uObj.pincode || uMeta.pincode || '').trim();
    const country = String(c.country || uMeta.country || 'India').trim() || 'India';
    const resolvedClinicPhone = String(c.phone || uObj.phone || uMeta.phone || '').trim();
    const placeId = String(c.place_id || c.placeId || uMeta.placeId || uMeta.place_id || '').trim();
    const rawLat = c.latitude ?? uObj.latitude ?? uMeta.latitude ?? null;
    const rawLng = c.longitude ?? uObj.longitude ?? uMeta.longitude ?? null;
    const latitude = rawLat !== null && rawLat !== '' && Number.isFinite(Number(rawLat)) ? Number(rawLat) : null;
    const longitude = rawLng !== null && rawLng !== '' && Number.isFinite(Number(rawLng)) ? Number(rawLng) : null;
    const hasRowCover = c.cover_image_url !== undefined && c.cover_image_url !== null;
    const coverImageUrl = hasRowCover
        ? String(c.cover_image_url || '').trim()
        : String(c.coverImageUrl ?? uMeta.coverImageUrl ?? '').trim();
    const isFeatured = Boolean(c.is_featured ?? c.isFeatured ?? uMeta.isFeatured ?? false);
    const featuredPlan = String(c.featured_plan ?? c.featuredPlan ?? uMeta.featuredPlan ?? '').trim();

    return {
        ...baseRecord,
        id: c.id,
        clinicId: c.id,
        user_id: c.user_id || uObj.id || null,
        userId: c.user_id || uObj.id || null,
        clinic_name: c.clinic_name || c.clinicName || uObj.name || '',
        clinicName: c.clinic_name || c.clinicName || uObj.name || '',
        clinic_address: clinicAddress,
        clinicAddress,
        phone: resolvedClinicPhone,
        location: c.location || clinicAddress,
        city,
        district,
        state,
        pincode,
        country,
        place_id: placeId,
        placeId,
        latitude,
        longitude,
        cover_image_url: coverImageUrl,
        coverImageUrl,
        is_featured: isFeatured,
        isFeatured,
        featured_plan: featuredPlan,
        featuredPlan,
        email: c.email || uObj.email || '',
        verified: certInfo.isApproved,
        verificationStatus: certInfo.verificationStatus,
        verification_status: certInfo.verificationStatus,
        statusLabel: certInfo.statusLabel,
        isApproved: certInfo.isApproved,
        hasCertificate: certInfo.hasCertificate,
        rejectionReason: certInfo.rejectionReason,
        services: Array.isArray(c.services) ? c.services : [],
        departments: Array.isArray(c.departments) ? c.departments : (Array.isArray(c.services) ? c.services : []),
        departmentIds: Array.isArray(c.departmentIds) ? c.departmentIds : (Array.isArray(c.department_ids) ? c.department_ids : []),
        department_ids: Array.isArray(c.department_ids) ? c.department_ids : (Array.isArray(c.departmentIds) ? c.departmentIds : []),
        ...(includeFees ? { pricing: Array.isArray(c.pricing) ? c.pricing : [] } : {}),
        ...(associatedDoctorsCount !== null ? {
            associatedDoctorsCount,
            totalDoctors: associatedDoctorsCount
        } : {})
    };
}

function isPrivilegedDoctorViewer(req, targetDoctor = null) {
    const role = (req.user?.role || '').toString().trim().toLowerCase();
    if (
        role === 'admin' ||
        role === 'superadmin' ||
        role === 'super_admin' ||
        role === 'primaryadmin' ||
        role === 'sub-admin' ||
        role === 'subadmin' ||
        role === 'clinic' ||
        role === 'clinic_admin' ||
        role === 'clinic_manager'
    ) {
        return true;
    }
    if (role === 'dentist' || role === 'doctor') {
        if (!targetDoctor) return true;
        const callerId = String(req.user?.id || '').trim();
        if (!callerId) return false;
        return callerId === String(targetDoctor.id || '').trim() ||
            callerId === String(targetDoctor.user_id || targetDoctor.users?.id || '').trim();
    }
    return false;
}

function combineNameParts(obj = {}) {
    if (!obj || typeof obj !== 'object') return '';
    const first = String(obj.first_name ?? obj.firstName ?? '').trim();
    const middle = String(obj.middle_name ?? obj.middleName ?? '').trim();
    const last = String(obj.last_name ?? obj.lastName ?? '').trim();
    return [first, middle, last].filter(Boolean).join(' ').replace(/\s+/g, ' ').trim();
}

function normalizeDoctorDisplayName(raw) {
    const cleaned = String(raw || '').replace(/\s+/g, ' ').trim();
    if (!cleaned) return 'Doctor';
    const withoutPrefix = cleaned.replace(/^(dr\.?\s+)+/i, '').trim();
    if (!withoutPrefix) return 'Doctor';
    if (withoutPrefix.toLowerCase() === 'doctor') return 'Doctor';
    return `Dr. ${withoutPrefix}`;
}

function resolveDoctorFullName(d = {}, uObjInput = null) {
    const uObj = uObjInput || (Array.isArray(d.users) ? (d.users[0] || {}) : (d.users || d.user || {}));
    const uMeta = parseUserDeviceMeta(uObj.device_token);
    const isGeneric = (v) => {
        const s = String(v || '').replace(/\s+/g, ' ').trim().toLowerCase();
        return !s || s === 'doctor' || s === 'dr.' || s === 'dr. doctor' || s === 'dentist' || s === 'dr. dentist' || s === 'specialist';
    };

    const candidates = [
        d.full_name,
        d.fullName,
        d.doctor_name,
        d.doctorName,
        d.dentist_name,
        combineNameParts(d),
        d.name,
        uObj.full_name,
        uObj.fullName,
        combineNameParts(uObj),
        uObj.name,
        uMeta.fullName,
        uMeta.full_name,
        combineNameParts(uMeta),
        uMeta.name
    ];

    let best = '';
    for (const c of candidates) {
        const trimmed = String(c || '').replace(/\s+/g, ' ').trim();
        if (!trimmed) continue;
        if (!isGeneric(trimmed)) {
            // Prefer the most complete (longest) non-generic full name if a candidate has more words than a partial one
            if (!best || trimmed.split(' ').length > best.split(' ').length) {
                best = trimmed;
            }
        }
    }

    return normalizeDoctorDisplayName(best || 'Doctor');
}

function resolveDoctorAccountStatus(d = {}, userLookup = null) {
    const uObj = Array.isArray(d.users) ? (d.users[0] || {}) : (d.users || d.user || {});
    const matchedUser = (d.user_id && userLookup && typeof userLookup.get === 'function')
        ? (userLookup.get(String(d.user_id).trim()) || {})
        : {};
    const raw = String(
        d.accountStatus ??
        d.account_status ??
        uObj.status ??
        matchedUser.status ??
        'ACTIVE'
    ).trim().toUpperCase();
    return raw || 'ACTIVE';
}

function isDoctorAccountActiveStatus(d = {}, userLookup = null) {
    const st = resolveDoctorAccountStatus(d, userLookup);
    return st === 'ACTIVE';
}

function formatDentistRecord(d, options = {}) {
    const includeFees = Boolean(options?.includeFees);
    const canViewPersonal = Boolean(options?.canViewPersonal);
    const uObj = Array.isArray(d.users) ? (d.users[0] || {}) : (d.users || d.user || {});
    const rawClinicObj = Array.isArray(d.clinics) ? (d.clinics[0] || {}) : (d.clinics || d.clinic || {});
    const cObj = includeFees ? rawClinicObj : stripFeeAndPricingFields(rawClinicObj);
    const formattedName = resolveDoctorFullName(d, uObj);
    const contactFields = buildContactFieldsForViewer(d, { canViewPersonal });
    const safeUserObj = sanitizeNestedDoctorUserForViewer(uObj, { canViewPersonal });

    const doctorLangs = extractDoctorLanguages(d);

    const resolvedSpec = d.speciality || d.specialty || d.medical_specialties?.name || 'General Medicine';
    const resolvedQual = d.qualifications || d.qualification || getDefaultQualificationForSpecialty(resolvedSpec);
    const availabilityStatus = d.availability_status || d.status || 'Available';
    const rawAccountStatus = resolveDoctorAccountStatus(d);
    const isAccountActive = rawAccountStatus === 'ACTIVE';
    const isAvailable = isAccountActive && isDoctorRecordAvailable(d);
    const normStatusLower = String(availabilityStatus || '').trim().toLowerCase();
    let metaOnline = '';
    if (uObj.device_token && typeof uObj.device_token === 'string' && uObj.device_token.trim().startsWith('{')) {
        try {
            const parsedMeta = JSON.parse(uObj.device_token);
            if (parsedMeta && parsedMeta.onlineStatus) {
                metaOnline = String(parsedMeta.onlineStatus).trim().toLowerCase();
            }
        } catch (_) { }
    }
    const explicitOnline = String(d.online_status || d.onlineStatus || metaOnline || '').trim();
    const explicitOnlineLower = explicitOnline.toLowerCase();
    const isOnline = isAvailable && (explicitOnlineLower
        ? (explicitOnlineLower === 'online' || explicitOnlineLower.includes('busy') || explicitOnlineLower === 'delayed')
        : (normStatusLower === 'online' || normStatusLower === 'available' || normStatusLower.includes('busy') || normStatusLower === 'delayed'));
    const reviewCountVal = Number(d.reviews_count ?? d.reviewCount ?? 0) || 0;
    const resolvedOnlineStatus = !isAvailable
        ? (normStatusLower === 'offline' ? 'Offline' : 'Unavailable')
        : (explicitOnline || (normStatusLower.includes('busy') || normStatusLower === 'delayed' ? availabilityStatus : (isOnline ? 'Online' : 'Offline')));

    const { parseUserDeviceMeta } = require('../utils/doctorClinicLocationHelper');
    const uMeta = parseUserDeviceMeta(uObj.device_token);
    const rawLat = d.latitude ?? cObj.latitude ?? uObj.latitude ?? uMeta.latitude ?? null;
    const rawLng = d.longitude ?? cObj.longitude ?? uObj.longitude ?? uMeta.longitude ?? null;
    const resolvedLat = rawLat !== null && rawLat !== '' && Number.isFinite(Number(rawLat)) ? Number(rawLat) : null;
    const resolvedLng = rawLng !== null && rawLng !== '' && Number.isFinite(Number(rawLng)) ? Number(rawLng) : null;
    const resolvedPlaceId = String(d.place_id || d.placeId || cObj.place_id || cObj.placeId || uMeta.placeId || uMeta.place_id || '').trim();
    const resolvedMapsUrl = String(d.maps_url || d.mapsUrl || cObj.maps_url || cObj.mapsUrl || uMeta.mapsUrl || uMeta.maps_url || (resolvedPlaceId.startsWith('http') ? resolvedPlaceId : '')).trim();
    const consultModes = resolveDoctorConsultationModes(d);
    const certInfo = resolveCertificateInfo(d, 'doctor');

    return {
        id: d.id,
        user_id: d.user_id || uObj.id,
        clinic_id: d.clinic_id || cObj.id || null,
        clinicId: d.clinic_id || cObj.id || null,
        name: formattedName,
        fullName: formattedName,
        full_name: formattedName,
        email: sanitizeDisplayEmail(uMeta.emailCleared === true ? '' : (uMeta.contactEmail ?? d.email ?? uObj.email ?? '')),
        ...contactFields,
        speciality: resolvedSpec,
        specialty: resolvedSpec,
        specialty_id: d.specialty_id || d.medical_specialties?.id || null,
        specialtyId: d.specialty_id || d.medical_specialties?.id || null,
        department: d.department || d.medical_specialties?.department || '',
        license_number: d.license_number || d.licenseNumber || '',
        licenseNumber: d.license_number || d.licenseNumber || '',
        qualification: resolvedQual,
        experienceYears: d.experience_years || d.experienceYears || 5,
        experience_years: d.experience_years || d.experienceYears || 5,
        ...(includeFees ? {
            consultation_fee: d.consultation_fee || d.consultationFee || '',
            consultationFee: d.consultation_fee || d.consultationFee || '',
        } : {}),
        bio: d.bio || '',
        rating: reviewCountVal > 0 ? (Number(d.rating) || 0) : 0,
        reviews_count: reviewCountVal,
        clinicName: d.clinic_name || cObj.clinic_name || d.clinicName || uMeta.clinicName || '',
        clinicAddress: d.clinic_address || cObj.address || cObj.location || d.clinicAddress || d.location || uMeta.clinicAddress || '',
        district: d.district || cObj.district || uObj.district || uMeta.district || '',
        state: d.state || cObj.state || uObj.state || uMeta.state || '',
        city: d.city || cObj.city || uObj.city || uMeta.city || '',
        pincode: d.pincode || cObj.pincode || uObj.pincode || uMeta.pincode || '',
        languages: doctorLangs,
        latitude: resolvedLat,
        longitude: resolvedLng,
        place_id: resolvedPlaceId,
        placeId: resolvedPlaceId,
        maps_url: resolvedMapsUrl,
        mapsUrl: resolvedMapsUrl,
        availability_status: isAccountActive ? availabilityStatus : 'Unavailable',
        status: isAccountActive ? availabilityStatus : 'Unavailable',
        accountStatus: rawAccountStatus,
        account_status: rawAccountStatus,
        onlineStatus: isAccountActive ? resolvedOnlineStatus : 'Unavailable',
        liveStatus: isAccountActive ? resolvedOnlineStatus : 'Unavailable',
        isAvailable,
        isOnline,
        online_consultation_enabled: consultModes.onlineConsultationEnabled,
        onlineConsultationEnabled: consultModes.onlineConsultationEnabled,
        in_person_consultation_enabled: consultModes.inPersonConsultationEnabled,
        inPersonConsultationEnabled: consultModes.inPersonConsultationEnabled,
        supportsOnlineConsultation: isAvailable && consultModes.onlineConsultationEnabled,
        supportsInPersonConsultation: isAvailable && consultModes.inPersonConsultationEnabled,
        consultationModes: consultModes.consultationModes,
        consultationModeLabel: consultModes.consultationModeLabel,
        verificationStatus: certInfo.verificationStatus,
        verification_status: certInfo.verificationStatus,
        statusLabel: certInfo.statusLabel,
        isApproved: certInfo.isApproved,
        hasCertificate: certInfo.hasCertificate,
        rejectionReason: certInfo.rejectionReason,
        profilePhoto: uObj.biometric_token || d.profilePhoto || null,
        users: safeUserObj,
        clinics: cObj
    };
}

/**
 * Resolve canonical clinic record, clinic identifiers (clinics.id + user_id + clinic_name),
 * and attached doctor IDs for strict multi-clinic scoping across bookings, referrals & notifications.
 */
exports.resolveClinicRecordAndDoctorIds = async (rawClinicIdentifier) => {
    const resolved = await resolveClinicIds(rawClinicIdentifier);
    let clinic = resolved.clinicRecord || (resolved.clinicId ? await Clinic.findById(resolved.clinicId) : null);
    if (!clinic && rawClinicIdentifier) {
        const cleanRaw = String(rawClinicIdentifier).trim();
        clinic = await Clinic.findById(cleanRaw).catch(() => null)
            || await Clinic.findOne({ user_id: cleanRaw }).catch(() => null)
            || await Clinic.findOne({ clinic_name: cleanRaw }).catch(() => null);
    }
    const clinicId = clinic?.id || resolved.clinicId || null;
    const clinicName = (clinic?.clinic_name || resolved.clinicName || '').trim();
    const doctorIds = new Set();

    if (clinicId) {
        const byClinicId = await Dentist.find({ clinic_id: clinicId }).catch(() => []);
        for (const d of (byClinicId || [])) {
            if (d?.id) doctorIds.add(String(d.id));
            if (d?.user_id) doctorIds.add(String(d.user_id));
        }
    }

    if (clinicName && clinicName.toLowerCase() !== 'gs health practice' && clinicName.toLowerCase() !== 'independent practice') {
        const allDocs = await Dentist.find({}).catch(() => []);
        const targetLower = clinicName.toLowerCase();
        for (const d of (allDocs || [])) {
            const cName = (d.clinics?.clinic_name || d.clinicName || '').toString().trim().toLowerCase();
            if (cName && cName === targetLower) {
                if (d?.id) doctorIds.add(String(d.id));
                if (d?.user_id) doctorIds.add(String(d.user_id));
            }
        }
    }

    return {
        clinic,
        clinicId,
        clinicUserId: clinic?.user_id || resolved.clinicUserId || null,
        clinicName,
        allClinicIds: resolved.allIds,
        doctorIds: Array.from(doctorIds),
    };
};

function ensureClinicOrDoctorMutationAuth(req, res) {
    if (req.user) {
        const callerRole = (req.user.role || '').toString().trim().toLowerCase();
        if (callerRole === 'patient') {
            res.status(403).json({
                success: false,
                message: 'Forbidden: Patients are not authorized to modify clinic or doctor records.'
            });
            return false;
        }
        return true;
    }

    const allowLegacyTestHeader = process.env.NODE_ENV === 'test' && !isCloudEnv() && Boolean(req.headers && req.headers['x-user-id']);
    if (!allowLegacyTestHeader) {
        res.status(401).json({
            success: false,
            message: 'Authentication required.'
        });
        return false;
    }
    return true;
}

/**
 * Resolves all active clinics (with their true registered mobile number from `clinics.phone || users.phone`)
 * and `clinic_doctors` junction rows so every doctor listing endpoint can return accurate single- or
 * multi-clinic associations without ever confusing a doctor's personal phone with a clinic's phone.
 */
async function buildDoctorAssociatedClinicsIndex(userLookup) {
    const rawClinics = await Clinic.find({}).catch(() => []);
    const clinicById = new Map();
    const clinicByName = new Map();

    const formatClinicPhoneDisplay = (raw) => {
        const clean = String(raw || '').trim();
        if (!clean) return { digits: '', formatted: '' };
        const digits = clean.replace(/[^0-9]/g, '');
        if (!digits) return { digits: '', formatted: '' };
        if (digits.length === 10) {
            return { digits, formatted: `+91 ${digits}` };
        }
        if (digits.length === 12 && digits.startsWith('91')) {
            return { digits: digits.slice(2), formatted: `+91 ${digits.slice(2)}` };
        }
        return { digits, formatted: clean };
    };

    for (const c of (rawClinics || [])) {
        if (isClinicRowDeletedWithUsers(c, userLookup)) continue;
        const fc = formatClinicRecord(c, 0);
        const cUserId = String(c.user_id || fc?.userId || '').trim();
        const cUser = (c.users && typeof c.users === 'object' && !Array.isArray(c.users) ? c.users : null)
            || (cUserId && userLookup?.byId ? userLookup.byId.get(cUserId) : null)
            || null;
        const rawPhone = String(fc?.phone || c.phone || cUser?.phone || '').trim();
        const phoneInfo = formatClinicPhoneDisplay(rawPhone);
        const enriched = {
            clinicId: String(fc?.id || c.id || '').trim(),
            userId: cUserId,
            clinicName: String(fc?.clinicName || c.clinic_name || '').trim(),
            phone: phoneInfo.formatted,
            phoneDigits: phoneInfo.digits,
            city: String(fc?.city || c.city || cUser?.city || '').trim(),
            clinicAddress: String(fc?.clinicAddress || fc?.location || c.clinic_address || c.location || '').trim(),
        };
        if (enriched.clinicId) clinicById.set(enriched.clinicId, enriched);
        if (enriched.userId) clinicById.set(enriched.userId, enriched);
        if (enriched.clinicName) clinicByName.set(enriched.clinicName.toLowerCase(), enriched);
    }

    // Load optional clinic_doctors junction table for multi-clinic associations
    const junctionByDoctorId = new Map();
    try {
        if (supabaseAdmin) {
            const { data: jRows, error: jErr } = await supabaseAdmin
                .from('clinic_doctors')
                .select('clinic_id, doctor_id');
            if (!jErr && Array.isArray(jRows)) {
                for (const row of jRows) {
                    const cId = String(row?.clinic_id || '').trim();
                    const dId = String(row?.doctor_id || '').trim();
                    if (!cId || !dId) continue;
                    if (!junctionByDoctorId.has(dId)) junctionByDoctorId.set(dId, new Set());
                    junctionByDoctorId.get(dId).add(cId);
                }
            }
        }
    } catch (_) { }

    const resolveClinicsForDoctor = (d) => {
        const seenClinicIds = new Set();
        const associatedClinics = [];
        const addClinic = (cObj) => {
            if (!cObj || !cObj.clinicName) return;
            const key = cObj.clinicId || cObj.clinicName.toLowerCase();
            if (seenClinicIds.has(key)) return;
            seenClinicIds.add(key);
            associatedClinics.push({
                clinicId: cObj.clinicId,
                clinicName: cObj.clinicName,
                phone: cObj.phone,
                phoneDigits: cObj.phoneDigits,
                city: cObj.city,
                clinicAddress: cObj.clinicAddress,
            });
        };

        const directCid = String(d?.clinic_id || d?.clinicId || d?.clinics?.id || '').trim();
        if (directCid && clinicById.has(directCid)) {
            addClinic(clinicById.get(directCid));
        }

        const docKeys = [d?.id, d?.user_id, d?.userId].filter(Boolean).map((v) => String(v).trim());
        for (const dk of docKeys) {
            const cIds = junctionByDoctorId.get(dk);
            if (cIds) {
                for (const cId of cIds) {
                    if (clinicById.has(cId)) addClinic(clinicById.get(cId));
                }
            }
        }

        if (associatedClinics.length === 0) {
            const nameKey = String(d?.clinic_name || d?.clinicName || d?.clinics?.clinic_name || '').trim().toLowerCase();
            if (nameKey && clinicByName.has(nameKey)) {
                addClinic(clinicByName.get(nameKey));
            }
        }

        const primary = associatedClinics[0] || null;
        return {
            associatedClinics,
            primaryClinic: primary,
        };
    };

    return { clinicById, clinicByName, resolveClinicsForDoctor };
}

function applyAssociatedClinicsToDoctorRecord(formattedDoc, resolved) {
    if (!formattedDoc || !resolved) return formattedDoc;
    const list = Array.isArray(resolved.associatedClinics) ? resolved.associatedClinics : [];
    const primary = resolved.primaryClinic || null;
    const primaryPhoneFormatted = primary?.phone || '';
    const primaryPhoneDigits = primary?.phoneDigits || '';

    const effectiveClinicPhone = formattedDoc.clinicPhone || primaryPhoneDigits;
    const effectiveClinicPhoneFormatted = formattedDoc.clinicPhoneFormatted || primaryPhoneFormatted;

    return {
        ...formattedDoc,
        clinicId: formattedDoc.clinicId || primary?.clinicId || null,
        clinicName: formattedDoc.clinicName || primary?.clinicName || '',
        clinicPhone: effectiveClinicPhone,
        clinicPhoneFormatted: effectiveClinicPhoneFormatted,
        clinicContactAvailable: Boolean(effectiveClinicPhoneFormatted),
        phone: formattedDoc.phone || effectiveClinicPhoneFormatted,
        associatedClinics: list.map((c) => ({
            clinicId: c.clinicId,
            clinicName: c.clinicName,
            phone: c.phone,
            city: c.city,
            clinicAddress: c.clinicAddress,
        })),
    };
}

// 1. REGISTER CLINIC PROFILE (Independent of Doctor Registration, Full Address + OSM Coordinates)
exports.registerClinicProfile = async (req, res) => {
    if (!ensureClinicOrDoctorMutationAuth(req, res)) return;
    const {
        clinicName,
        clinicAddress,
        location,
        city,
        district,
        state,
        pincode,
        country,
        place_id: rawRegPlaceIdSnake,
        placeId: rawRegPlaceId,
        latitude,
        longitude,
        departmentIds,
        department_ids,
        departments,
        services,
        pricing,
        coordinates
    } = req.body;
    try {
        const role = String(req.user?.role || '').trim().toLowerCase();
        const cleanName = String(clinicName || '').trim();
        const cleanAddress = String(clinicAddress || location || '').trim();
        const cleanCity = String(city || '').trim();
        const cleanDistrict = String(district || '').trim();
        const cleanState = String(state || '').trim();
        const cleanPincode = String(pincode || '').trim();
        const cleanCountry = String(country || 'India').trim() || 'India';
        const cleanPlaceId = String(rawRegPlaceId ?? rawRegPlaceIdSnake ?? '').trim();

        const rawLat = latitude !== undefined ? latitude : (coordinates?.[1] ?? undefined);
        const rawLng = longitude !== undefined ? longitude : (coordinates?.[0] ?? undefined);

        // Mandatory Clinic Registration fields: Clinic Name, City, and 6-digit Indian Pincode
        if (!cleanName) {
            return res.status(400).json({
                success: false,
                field: 'clinicName',
                message: 'Clinic name is required.'
            });
        }
        if (!cleanCity) {
            return res.status(400).json({
                success: false,
                field: 'city',
                message: 'City is required.'
            });
        }
        if (!cleanPincode) {
            return res.status(400).json({
                success: false,
                field: 'pincode',
                message: 'Pincode is required.'
            });
        }
        if (!/^\d{6}$/.test(cleanPincode)) {
            return res.status(400).json({
                success: false,
                field: 'pincode',
                message: 'Please enter a valid 6-digit pincode.'
            });
        }

        // When structured clinic fields are provided (new Clinic Registration flow), validate strictly
        const isStructuredRegistration = Boolean(
            clinicAddress !== undefined ||
            city !== undefined ||
            state !== undefined ||
            rawLat !== undefined ||
            rawLng !== undefined
        );
        let resolvedLat = null;
        let resolvedLng = null;

        if (isStructuredRegistration) {
            const check = validateDoctorRegistrationClinicFields({
                clinicName: cleanName,
                clinicAddress: cleanAddress,
                city: cleanCity,
                state: cleanState,
                pincode: cleanPincode,
                latitude: rawLat,
                longitude: rawLng,
            });
            if (!check.ok) {
                return res.status(400).json({ success: false, message: check.message });
            }
            resolvedLat = check.latitude;
            resolvedLng = check.longitude;
        } else if (!cleanName) {
            return res.status(400).json({ success: false, message: 'Clinic name is required.' });
        }

        const isAdminCaller = role === 'superadmin' || role === 'super_admin' || role === 'admin' || role === 'primaryadmin' || role === 'primary_admin';
        if (cleanName) {
            const byName = await Clinic.findOne({ clinic_name: cleanName }).catch(() => null);
            if (byName) {
                const callerIdStr = String(req.user?.id || '').trim();
                const ownerIdStr = String(byName.user_id || '').trim();
                const isOwnClinic = Boolean(ownerIdStr && callerIdStr && ownerIdStr === callerIdStr);
                if (!isAdminCaller && !isOwnClinic) {
                    return res.status(409).json({
                        success: false,
                        code: 'CLINIC_NAME_ALREADY_REGISTERED',
                        message: 'A clinic with this name is already registered. Only the clinic owner or Admin can update it.'
                    });
                }
                const patch = {
                    ...(cleanAddress ? { clinic_address: cleanAddress, location: cleanAddress } : {}),
                    ...(cleanCity ? { city: cleanCity } : {}),
                    ...(cleanDistrict ? { district: cleanDistrict } : {}),
                    ...(cleanState ? { state: cleanState } : {}),
                    ...(cleanPincode ? { pincode: cleanPincode } : {}),
                    ...(cleanCountry ? { country: cleanCountry } : {}),
                    ...(cleanPlaceId ? { place_id: cleanPlaceId } : {}),
                    ...(resolvedLat !== null && resolvedLng !== null ? { latitude: resolvedLat, longitude: resolvedLng } : {}),
                };
                const updated = Object.keys(patch).length > 0
                    ? await Clinic.findByIdAndUpdate(byName.id, patch)
                    : byName;
                return res.status(200).json({
                    success: true,
                    message: 'Existing clinic profile linked.',
                    clinic: formatClinicRecord(updated)
                });
            }
        }
        if (!isAdminCaller && req.user?.id) {
            const clinic = await Clinic.findOne({ user_id: req.user.id });
            if (clinic) {
                return res.status(200).json({
                    success: true,
                    message: 'Clinic profile already exists.',
                    clinic: formatClinicRecord(clinic)
                });
            }
        }

        const hasDeptSelection =
            Array.isArray(departmentIds) ||
            Array.isArray(department_ids) ||
            Array.isArray(departments) ||
            Array.isArray(services);
        const resolvedDeptBundle = hasDeptSelection
            ? await resolveClinicDepartmentsSelection({
                departmentIds: Array.isArray(departmentIds) ? departmentIds : department_ids,
                departments,
                services
            })
            : null;

        const clinic = await Clinic.create({
            userId: req.user?.id || null,
            clinicName: cleanName,
            clinicAddress: cleanAddress,
            location: cleanAddress,
            city: cleanCity,
            district: cleanDistrict,
            state: cleanState,
            pincode: cleanPincode,
            country: cleanCountry,
            place_id: cleanPlaceId,
            latitude: resolvedLat,
            longitude: resolvedLng,
            verified: false,
            verification_status: VERIFICATION_STATUS.PENDING,
            services: resolvedDeptBundle ? resolvedDeptBundle.departments : services,
            department_ids: resolvedDeptBundle ? resolvedDeptBundle.departmentIds : undefined,
            pricing,
            coordinates: coordinates ? { type: 'Point', coordinates } : undefined
        });

        try {
            await Notification.create({
                recipient_role: 'Admin',
                recipient_id: 'ALL_ADMINS',
                title: '🏥 New Clinic Profile Registered',
                message: `Clinic "${cleanName || 'GS Health Clinic'}" registered at ${cleanCity || cleanAddress || 'Healthcare Hub'}.`,
                type: 'clinic_registered'
            });
        } catch (_) { }

        res.status(201).json({
            success: true,
            message: 'Clinic profile created in Supabase PostgreSQL.',
            clinic: formatClinicRecord(clinic, 0)
        });
    } catch (err) {
        console.error('Clinic Profile Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to create clinic profile.' });
    }
};

// 2. GET ALL CLINICS (Dynamic Case-Insensitive Search across Name, ID, City, State, Pincode, Address + Pagination)
exports.getClinics = async (req, res) => {
    const { search, q, service, city, state, pincode, page, pageSize, limit } = req.query;
    try {
        const callerCtx = await resolveCallerAccessContext(req).catch(() => ({ isSubAdmin: false, assignedDistricts: [], assignedDistrictIds: new Set() }));
        if (callerCtx.isSubAdmin) {
            if (typeof District.ensureHydrated === 'function') {
                await District.ensureHydrated().catch(() => { });
            }
            const reqDistrictId = String(req.query.districtId || req.query.district_id || '').trim();
            const reqDistrictName = String(req.query.district || '').trim();
            if ((reqDistrictId || reqDistrictName) && reqDistrictName.toLowerCase() !== 'all' && reqDistrictId.toLowerCase() !== 'all') {
                let requestedIdLower = reqDistrictId.toLowerCase();
                if (!requestedIdLower && reqDistrictName) {
                    const resolvedFilter = District.resolveDistrictFromLocation({ district: reqDistrictName });
                    requestedIdLower = resolvedFilter?.districtId ? String(resolvedFilter.districtId).toLowerCase() : '__unmatched__';
                }
                if (!callerCtx.assignedDistrictIds.has(requestedIdLower)) {
                    return res.status(403).json({
                        success: false,
                        code: 'DISTRICT_ACCESS_DENIED',
                        message: 'Access Denied: You cannot view clinics outside your assigned district.'
                    });
                }
            }
        }

        const [rawClinics, allDentists] = await Promise.all([
            Clinic.find({}),
            Dentist.find({}).catch(() => [])
        ]);

        // Compute associated doctors count & lightweight summary per clinic (without duplicates)
        const docCountByClinicId = new Map();
        const docCountByClinicName = new Map();
        const docsByClinicId = new Map();
        const docsByClinicName = new Map();
        const seenDocClinicPairs = new Set();
        for (const d of (allDentists || [])) {
            if (!d || isRecordDeleted(d)) continue;
            const docKey = String(d.id || d.user_id || '').trim();
            if (!docKey) continue;
            const cId = String(d.clinic_id || d.clinics?.id || '').trim();
            const cNameLower = String(d.clinic_name || d.clinics?.clinic_name || d.clinicName || '').trim().toLowerCase();
            const uDoc = Array.isArray(d.users) ? (d.users[0] || {}) : (d.users || {});
            const docSummary = {
                id: docKey,
                name: String(d.name || uDoc.name || '').trim(),
                specialty: String(d.specialty || d.speciality || '').trim(),
                pincode: String(d.pincode || uDoc.pincode || '').trim(),
                city: String(d.city || uDoc.city || '').trim(),
            };
            const isDocPublic = isDoctorPubliclyApproved(d);
            if (cId) {
                const pair = `${cId}|${docKey}`;
                if (!seenDocClinicPairs.has(pair)) {
                    seenDocClinicPairs.add(pair);
                    docCountByClinicId.set(cId, (docCountByClinicId.get(cId) || 0) + 1);
                    if (isDocPublic) {
                        const list = docsByClinicId.get(cId) || [];
                        list.push(docSummary);
                        docsByClinicId.set(cId, list);
                    }
                }
            } else if (cNameLower && cNameLower !== 'independent practice') {
                const pair = `name:${cNameLower}|${docKey}`;
                if (!seenDocClinicPairs.has(pair)) {
                    seenDocClinicPairs.add(pair);
                    docCountByClinicName.set(cNameLower, (docCountByClinicName.get(cNameLower) || 0) + 1);
                    if (isDocPublic) {
                        const list = docsByClinicName.get(cNameLower) || [];
                        list.push(docSummary);
                        docsByClinicName.set(cNameLower, list);
                    }
                }
            }
        }

        let isAdminCaller = false;
        let canViewAdminFees = false;
        if (isAdminVerifier(req)) {
            const adminReadAuth = await authorizeClinicOrDoctorAdminAction(req, {
                requiredPermissions: ['CLINIC_VIEW', 'DENTIST_VIEW'],
                targetEntity: null
            });
            isAdminCaller = Boolean(adminReadAuth.allowed);
            canViewAdminFees = Boolean(adminReadAuth.allowed);
        }
        const callerId = String(req.user?.id || '').trim();
        const callerRoleLower = String(req.user?.role || '').trim().toLowerCase();
        const isClinicRoleCaller = callerRoleLower === 'clinic' || callerRoleLower === 'clinic_admin' || callerRoleLower === 'clinic_manager';

        let formatted = (rawClinics || [])
            .filter((c) => {
                if (!c || isRecordDeleted(c) || (c.users && isRecordDeleted(c.users))) return false;
                if (isAdminCaller) return true;
                if (isClinicPubliclyApproved(c)) return true;
                // Allow a logged-in clinic owner to fetch ONLY their own clinic for dashboard/re-upload UI
                if (isClinicRoleCaller && callerId && (callerId === String(c.user_id || '').trim() || callerId === String(c.id || '').trim())) {
                    return true;
                }
                return false;
            })
            .map((c) => {
                const cId = String(c.id || '').trim();
                const cNameLower = String(c.clinic_name || c.clinicName || '').trim().toLowerCase();
                const count = (cId && docCountByClinicId.has(cId))
                    ? docCountByClinicId.get(cId)
                    : (docCountByClinicName.get(cNameLower) || 0);
                const includeFeesForRow = callerCtx.isSubAdmin
                    ? canViewAdminFees
                    : isAdminFeeViewer(req, c);
                const rec = formatClinicRecord(c, count, { includeFees: includeFeesForRow });
                const resolvedDist = District.resolveClinicDistrictStrict({ ...c, ...rec });
                const assocDocs = (cId && docsByClinicId.has(cId))
                    ? docsByClinicId.get(cId)
                    : (docsByClinicName.get(cNameLower) || []);
                return {
                    ...rec,
                    associatedDoctors: assocDocs,
                    districtId: rec.districtId || resolvedDist?.districtId || null,
                    district: rec.district || resolvedDist?.districtName || '',
                };
            });

        if (callerCtx.isSubAdmin) {
            formatted = formatted.filter((c) =>
                SubAdminDistrict.canSubAdminAccessClinicSync(callerCtx.assignedDistricts, c).allowed
            );
        }

        const rawSearchQuery = String(search || q || '').trim();
        if (rawSearchQuery) {
            const minClinicPhoneDigits = req.user ? 3 : 4;
            formatted = filterClinicsBySearchIntent(formatted, rawSearchQuery, {
                minPhoneDigits: minClinicPhoneDigits,
            });
        }
        if (city && String(city).trim()) {
            const cityKw = String(city).trim().toLowerCase();
            formatted = formatted.filter((c) =>
                String(c.city || '').toLowerCase().includes(cityKw) ||
                String(c.clinicAddress || '').toLowerCase().includes(cityKw)
            );
        }
        if (state && String(state).trim()) {
            const stateKw = String(state).trim().toLowerCase();
            formatted = formatted.filter((c) => String(c.state || '').toLowerCase().includes(stateKw));
        }
        if (pincode && String(pincode).trim()) {
            const pinKw = String(pincode).trim().toLowerCase();
            formatted = formatted.filter((c) =>
                String(c.pincode || '').toLowerCase().includes(pinKw) ||
                String(c.location || '').toLowerCase().includes(pinKw) ||
                String(c.clinicAddress || '').toLowerCase().includes(pinKw) ||
                (c.associatedDoctors || []).some((d) => String(d?.pincode || '').toLowerCase().includes(pinKw))
            );
        }
        if (service && String(service).trim()) {
            const servKw = String(service).trim().toLowerCase();
            formatted = formatted.filter((c) =>
                (c.services || []).some((s) => String(s || '').toLowerCase().includes(servKw))
            );
        }

        const pageParams = parsePaginationParams(
            { page, limit: limit ?? pageSize },
            { defaultLimit: 50, maxLimit: 100 }
        );
        const { items: paginated, pagination: pageMeta } = paginateArray(formatted, pageParams);
        const pagination = {
            ...pageMeta,
            pageSize: pageMeta.limit,
            totalItems: pageMeta.total,
        };

        res.json({
            success: true,
            count: paginated.length,
            totalCount: pageMeta.total,
            pagination,
            clinics: paginated
        });
    } catch (err) {
        res.status(500).json({ success: false, message: 'Failed to fetch clinics list.' });
    }
};

// 3. GET CLINIC DENTISTS (With Dynamic Doctor Search, Specialization, Department Filters & Pagination)
exports.getClinicDentists = async (req, res) => {
    const { clinicId } = req.params;
    try {
        const includeUnavailableRequested = String(req.query.includeUnavailable || '').trim().toLowerCase() === 'true';
        const allowUnavailable = isPrivilegedDoctorViewer(req) && (includeUnavailableRequested || req.query.includeUnavailable === undefined);

        const resolvedScope = await exports.resolveClinicRecordAndDoctorIds(clinicId);
        const canonicalClinicId = resolvedScope.clinicId || clinicId;
        const rawDentists = canonicalClinicId ? await Dentist.find({ clinic_id: canonicalClinicId }) : [];

        // Include clinic_doctors junction associations (when Migration 06 is active) + resolved clinic doctors
        const seenIds = new Set(rawDentists.map(d => String(d.id || '')));
        const seenUserIds = new Set(rawDentists.map(d => String(d.user_id || d.users?.id || '')).filter(Boolean));
        const junctionIds = canonicalClinicId
            ? await ClinicDoctor.getDoctorIdsForClinic(canonicalClinicId).catch(() => [])
            : [];
        const combinedScopedIds = new Set([
            ...(resolvedScope.doctorIds || []).map(id => String(id)),
            ...junctionIds.map(id => String(id)),
        ]);

        if (combinedScopedIds.size > 0) {
            const allDentists = await Dentist.find({});
            for (const d of (allDentists || [])) {
                if (!seenIds.has(String(d.id || '')) && (combinedScopedIds.has(String(d.id || '')) || combinedScopedIds.has(String(d.user_id || '')))) {
                    rawDentists.push(d);
                    seenIds.add(String(d.id || ''));
                    if (d.user_id) seenUserIds.add(String(d.user_id));
                }
            }
        }

        // Also include Dentist/Doctor-role user accounts linked via device_token metadata if they don't yet have a dentists row
        if (canonicalClinicId || resolvedScope.clinicName) {
            const doctorRoleUsers = await User.find({ role: { $in: ['DOCTOR', 'Doctor', 'Dentist'] } }).catch(() => []);
            const targetClinicNameLower = (resolvedScope.clinicName || '').trim().toLowerCase();
            for (const u of doctorRoleUsers) {
                const uid = String(u.id || '').trim();
                if (!uid || seenUserIds.has(uid) || seenIds.has(uid)) continue;
                const meta = parseUserDeviceMeta(u.device_token);
                const metaCid = String(meta.clinicId || meta.clinic_id || '').trim();
                const metaCName = String(meta.clinicName || u.clinic_name || '').trim().toLowerCase();
                const matchesClinic = (canonicalClinicId && metaCid && metaCid === String(canonicalClinicId)) ||
                    (targetClinicNameLower && metaCName && metaCName === targetClinicNameLower);
                if (matchesClinic) {
                    const uSpec = u.specialty || meta.specialty || 'General Medicine';
                    rawDentists.push({
                        id: u.id,
                        user_id: u.id,
                        clinic_id: canonicalClinicId || null,
                        name: u.name,
                        speciality: uSpec,
                        specialty: uSpec,
                        specialty_id: meta.specialtyId || null,
                        department: meta.department || '',
                        qualifications: u.qualification || meta.qualification || getDefaultQualificationForSpecialty(uSpec),
                        experience_years: u.experienceYears || meta.experienceYears || 5,
                        clinicName: resolvedScope.clinicName || meta.clinicName || '',
                        phone: u.phone || '',
                        email: u.email || '',
                        state: u.state || '',
                        city: u.city || '',
                        pincode: u.pincode || '',
                        languages: extractDoctorLanguages({ languages: u.languages, users: u }),
                        availability_status: 'Available',
                        users: u,
                        clinics: resolvedScope.clinic || {}
                    });
                    seenIds.add(uid);
                    seenUserIds.add(uid);
                }
            }
        }

        // Ensure every clinic dentist record has hydrated user full name (never drops to 'Doctor')
        const missingNameUserIds = new Set();
        for (const d of rawDentists) {
            const uObj = Array.isArray(d.users) ? (d.users[0] || {}) : (d.users || {});
            if (!d.name && !uObj.name && d.user_id) {
                missingNameUserIds.add(String(d.user_id));
            }
        }
        if (missingNameUserIds.size > 0) {
            const fallbackUsers = await User.find({ role: { $in: ['DOCTOR', 'Doctor', 'Dentist'] } }).catch(() => []);
            const userMap = new Map((fallbackUsers || []).map(u => [String(u.id), u]));
            for (const d of rawDentists) {
                const uid = String(d.user_id || '');
                if (uid && userMap.has(uid)) {
                    const uObj = Array.isArray(d.users) ? (d.users[0] || {}) : (d.users || {});
                    if (!uObj.name) {
                        d.users = { ...uObj, ...userMap.get(uid) };
                    }
                }
            }
        }

        const includeFees = isAdminFeeViewer(req);
        const adminReadAuth = req.user
            ? await authorizeClinicOrDoctorAdminAction(req, {
                requiredPermissions: ['CLINIC_VIEW', 'DENTIST_VIEW'],
                targetEntity: resolvedScope.clinic || null
            })
            : { allowed: false };
        const isAdminCaller = Boolean(adminReadAuth.allowed);
        const callerId = String(req.user?.id || '').trim();
        const isClinicOwner = Boolean(
            callerId &&
            resolvedScope.clinic &&
            (callerId === String(resolvedScope.clinic.user_id || '').trim() ||
                callerId === String(resolvedScope.clinic.id || '').trim())
        );
        if (!isAdminCaller && !isClinicOwner && resolvedScope.clinic && !isClinicPubliclyApproved(resolvedScope.clinic)) {
            return res.status(403).json({
                success: false,
                code: 'CLINIC_NOT_APPROVED',
                message: 'Clinic profile is pending verification and not publicly visible.'
            });
        }

        const userLookupForScope = await loadUserLookupMap();
        const clinicIndexForScope = await buildDoctorAssociatedClinicsIndex(userLookupForScope);
        const formattedDentists = rawDentists.map((d) => {
            const baseFormatted = formatDentistRecord(d, {
                includeFees,
                canViewPersonal: canViewDoctorPersonalPhone(req, d),
            });
            return applyAssociatedClinicsToDoctorRecord(
                baseFormatted,
                clinicIndexForScope.resolveClinicsForDoctor(d)
            );
        });
        let visibleDentists = allowUnavailable
            ? formattedDentists
            : formattedDentists.filter(d => d.isAvailable);
        if (!isAdminCaller && !isClinicOwner) {
            visibleDentists = visibleDentists.filter(d => d.isApproved === true);
        }

        const rawConsultMode = String(req.query.consultationMode || req.query.consultationType || '').trim().toLowerCase();
        if (rawConsultMode === 'online' || rawConsultMode === 'online consultation') {
            visibleDentists = visibleDentists.filter(d => d.onlineConsultationEnabled === true);
        } else if (
            rawConsultMode === 'offline' ||
            rawConsultMode === 'in-person' ||
            rawConsultMode === 'in_person' ||
            rawConsultMode === 'clinic' ||
            rawConsultMode === 'visit clinic' ||
            rawConsultMode === 'offline consultation'
        ) {
            visibleDentists = visibleDentists.filter(d => d.inPersonConsultationEnabled === true);
        }

        // Apply dynamic Doctor Search, Specialization, and Department (existing field) filters
        const searchKw = String(req.query.search || req.query.q || '').trim().toLowerCase();
        const specFilter = String(req.query.specialty || req.query.speciality || '').trim();
        const deptFilter = String(req.query.department || '').trim();

        if (searchKw) {
            const searchDigits = searchKw.replace(/\D/g, '');
            visibleDentists = visibleDentists.filter((d) => {
                const nameMatch = String(d.name || '').toLowerCase().includes(searchKw);
                const specMatch = String(d.specialty || d.speciality || '').toLowerCase().includes(searchKw);
                const idMatch = String(d.id || '').toLowerCase().includes(searchKw) ||
                    String(d.user_id || '').toLowerCase().includes(searchKw);
                const phoneMatch = String(d.phone || '').toLowerCase().includes(searchKw) ||
                    (searchDigits.length >= 3 && String(d.phone || '').replace(/\D/g, '').includes(searchDigits));
                const deptMatch = String(d.department || '').toLowerCase().includes(searchKw);
                return nameMatch || specMatch || idMatch || phoneMatch || deptMatch;
            });
        }
        if (specFilter && specFilter.toLowerCase() !== 'all') {
            visibleDentists = visibleDentists.filter((d) => matchesSpecialtyQuery(d.specialty || d.speciality, specFilter));
        }
        if (deptFilter && deptFilter.toLowerCase() !== 'all') {
            const deptLower = deptFilter.toLowerCase();
            visibleDentists = visibleDentists.filter((d) => String(d.department || '').trim().toLowerCase() === deptLower);
        }

        const totalItems = visibleDentists.length;
        const hasPagination = req.query.page !== undefined || req.query.pageSize !== undefined || req.query.limit !== undefined;
        let paginated = visibleDentists;
        let pagination = null;
        if (hasPagination) {
            const safePageSize = Math.min(100, Math.max(1, parseInt(req.query.pageSize || req.query.limit, 10) || 25));
            const totalPages = Math.max(1, Math.ceil(totalItems / safePageSize));
            const safePage = Math.min(Math.max(1, parseInt(req.query.page, 10) || 1), totalPages);
            const start = (safePage - 1) * safePageSize;
            paginated = visibleDentists.slice(start, start + safePageSize);
            pagination = { page: safePage, pageSize: safePageSize, totalItems, totalPages };
        }

        res.json({
            success: true,
            count: paginated.length,
            totalCount: totalItems,
            ...(pagination ? { pagination } : {}),
            clinic: resolvedScope.clinic ? formatClinicRecord(resolvedScope.clinic, formattedDentists.length, { includeFees }) : null,
            dentists: paginated,
            doctors: paginated
        });
    } catch (err) {
        res.status(500).json({ success: false, message: 'Failed to fetch clinic doctors.' });
    }
};

const {
    isRecordDeleted,
    isDoctorAccountDeleted,
    isClinicAccountDeleted
} = require('../utils/accountStatusHelper');

/**
 * Helper: Build active-user lookup map and exclude soft-deleted or orphaned permanently-deleted doctor records.
 */
const loadUserLookupMap = async () => {
    const allUsers = await User.find({}).catch(() => []);
    const byId = new Map();
    for (const u of (allUsers || [])) {
        if (u && u.id) byId.set(String(u.id).trim(), u);
    }
    return { byId, hasUsersTableData: byId.size > 0 };
};

const UUID_LIKE_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const isDoctorRowDeletedWithUsers = (docRow, userLookup) => {
    if (!docRow) return true;
    const dUserId = String(docRow.user_id || docRow.userId || '').trim();
    const linkedUser = dUserId ? (userLookup?.byId?.get(dUserId) || null) : null;
    const userLookupPerformed = Boolean(userLookup?.hasUsersTableData && dUserId && UUID_LIKE_RE.test(dUserId));
    return isDoctorAccountDeleted(docRow, linkedUser, { userLookupPerformed });
};

const isClinicRowDeletedWithUsers = (clinicRow, userLookup) => {
    if (!clinicRow) return true;
    const cUserId = String(clinicRow.user_id || clinicRow.userId || '').trim();
    const linkedUser = cUserId ? (userLookup?.byId?.get(cUserId) || null) : null;
    const userLookupPerformed = Boolean(userLookup?.hasUsersTableData && cUserId && UUID_LIKE_RE.test(cUserId));
    return isClinicAccountDeleted(clinicRow, linkedUser, { userLookupPerformed });
};

// 4. GET ALL DENTISTS / DOCTORS (with optional state/city/pincode/specialty/search/availability/language filters)
// Enforces Doctor Availability ON/OFF strictly on the backend:
// - Patient / public callers ONLY receive available doctors (OFF doctors are hidden).
// - Admin / Sub-Admin / Clinic / Doctor callers may view unavailable doctors with includeUnavailable=true (or by default for Admin/Clinic/Doctor).
exports.getAllDentists = async (req, res) => {
    try {
        if (typeof res.set === 'function') {
            res.set('Cache-Control', 'no-store, no-cache, must-revalidate, proxy-revalidate');
            res.set('Pragma', 'no-cache');
            res.set('Expires', '0');
        }

        const {
            state,
            city,
            pincode,
            specialty,
            speciality,
            search,
            availability,
            language,
            languages,
            includeUnavailable,
            patientLat,
            patientLng,
            lat,
            lng,
            page: rawPage,
            limit: rawLimit
        } = req.query;
        const callerCtx = await resolveCallerAccessContext(req).catch(() => ({ isSubAdmin: false, assignedDistricts: [], assignedDistrictIds: new Set() }));
        if (callerCtx.isSubAdmin) {
            if (typeof District.ensureHydrated === 'function') {
                await District.ensureHydrated().catch(() => { });
            }
            const reqDistrictId = String(req.query.districtId || req.query.district_id || '').trim();
            const reqDistrictName = String(req.query.district || '').trim();
            if ((reqDistrictId || reqDistrictName) && reqDistrictName.toLowerCase() !== 'all' && reqDistrictId.toLowerCase() !== 'all') {
                let requestedIdLower = reqDistrictId.toLowerCase();
                if (!requestedIdLower && reqDistrictName) {
                    const resolvedFilter = District.resolveDistrictFromLocation({ district: reqDistrictName });
                    requestedIdLower = resolvedFilter?.districtId ? String(resolvedFilter.districtId).toLowerCase() : '__unmatched__';
                }
                if (!callerCtx.assignedDistrictIds.has(requestedIdLower)) {
                    return res.status(403).json({
                        success: false,
                        code: 'DISTRICT_ACCESS_DENIED',
                        message: 'Access Denied: You cannot view doctors outside your assigned district.'
                    });
                }
            }
        }

        const effectiveSpecialty = (specialty || speciality || '').trim();
        const searchKw = (search || '').trim().toLowerCase();
        const explicitIncludeUnavailable = String(includeUnavailable || '').trim().toLowerCase() === 'true';
        const explicitHideUnavailable = String(includeUnavailable || '').trim().toLowerCase() === 'false';
        const privilegedCaller = isPrivilegedDoctorViewer(req);
        const allowUnavailable = !explicitHideUnavailable && privilegedCaller && Boolean(req.user) && (explicitIncludeUnavailable || true);
        const selectedLangFilters = parseLanguageFilters(languages || language);

        // Fetch all dentist rows before applying location/specialty/language filters so:
        // 1) OFF doctors are never resurrected by User merge,
        // 2) availableLanguages always reflects all eligible registered doctors, and
        // 3) city/pincode/specialty match consistently across dentists, users, and clinics fields.
        const rawDentists = await Dentist.find({});
        const { User } = require('../models/Schemas');
        const userLookup = await loadUserLookupMap();
        // Exclude soft-deleted or permanently-deleted doctor accounts before any merge or filtering
        const dentists = (rawDentists || []).filter((d) => !isDoctorRowDeletedWithUsers(d, userLookup));

        // Track ALL existing dentist rows (including OFF and deleted ones) so the User fallback merge cannot create duplicate doctor records or resurrect an OFF or DELETED doctor
        const existingEmails = new Set((rawDentists || []).map(d => (d.email || d.users?.email || '').toLowerCase()).filter(Boolean));
        const existingUserIds = new Set((rawDentists || []).map(d => String(d.user_id || d.users?.id || d.id || '').trim()).filter(Boolean));
        const normPhone10 = (p) => {
            const digits = String(p || '').replace(/[^0-9]/g, '');
            return digits.length >= 10 ? digits.slice(-10) : digits;
        };
        const existingPhones = new Set((rawDentists || []).map(d => normPhone10(d.phone || d.users?.phone)).filter(Boolean));

        // Also fetch user-based dentists / doctors and merge (those not yet in dentists table, excluding deleted accounts)
        const dentistUsers = (await User.find({ role: { $in: ['DOCTOR', 'Doctor', 'doctor', 'Dentist', 'DENTIST', 'dentist'] } }))
            .filter((u) => u && !isRecordDeleted(u));

        for (const u of dentistUsers) {
            const emailClean = (u.email || '').toLowerCase();
            const userIdClean = String(u.id || '').trim();
            const phoneClean = normPhone10(u.phone);
            const alreadyMatched = (emailClean && existingEmails.has(emailClean)) ||
                (userIdClean && existingUserIds.has(userIdClean)) ||
                (phoneClean && existingPhones.has(phoneClean));
            if (!alreadyMatched) {
                let userMeta = {};
                if (u.device_token && typeof u.device_token === 'string' && u.device_token.startsWith('{')) {
                    try {
                        userMeta = JSON.parse(u.device_token);
                    } catch (_) { }
                }
                const userLangs = extractDoctorLanguages({ languages: u.languages, users: u });
                const uSpec = u.specialty || userMeta.specialty || 'General Medicine';
                const uQual = u.qualification || userMeta.qualification || getDefaultQualificationForSpecialty(uSpec);
                const uExp = u.experienceYears || userMeta.experienceYears || 5;
                dentists.push({
                    id: u.id,
                    user_id: u.id,
                    role: u.role || 'DOCTOR',
                    name: u.name.startsWith('Dr.') ? u.name : `Dr. ${u.name}`,
                    speciality: uSpec,
                    specialty: uSpec,
                    qualification: uQual,
                    experienceYears: uExp,
                    rating: 5.0,
                    reviews_count: 1,
                    clinicName: u.clinic_name || userMeta.clinicName || '',
                    phone: u.phone || '',
                    email: u.email || '',
                    state: u.state || '',
                    city: u.city || '',
                    pincode: u.pincode || '',
                    languages: userLangs,
                    latitude: u.latitude || null,
                    longitude: u.longitude || null,
                    availability_status: 'Available',
                    verification_status: u.verification_status || userMeta.verificationStatus || 'PENDING_VERIFICATION',
                    created_at: u.created_at || u.updated_at || null,
                    license_number: userMeta.licenseNumber || 'MED-LIC-REG',
                    users: { id: u.id, role: u.role, name: u.name, email: u.email, phone: u.phone, state: u.state || '', city: u.city || '', pincode: u.pincode || '', languages: userLangs, latitude: u.latitude, longitude: u.longitude, device_token: u.device_token, biometric_token: u.biometric_token, created_at: u.created_at }
                });
                if (emailClean) existingEmails.add(emailClean);
                if (userIdClean) existingUserIds.add(userIdClean);
                if (phoneClean) existingPhones.add(phoneClean);
            }
        }

        const includeFees = isAdminFeeViewer(req);
        const adminReadAuth = req.user
            ? await authorizeClinicOrDoctorAdminAction(req, {
                requiredPermissions: ['CLINIC_VIEW', 'DENTIST_VIEW'],
                targetEntity: null
            })
            : { allowed: false };
        const isAdminCaller = Boolean(adminReadAuth.allowed);
        const callerId = String(req.user?.id || '').trim();
        const callerRoleLower = String(req.user?.role || '').trim().toLowerCase();
        const isDoctorRoleCaller = callerRoleLower === 'dentist' || callerRoleLower === 'doctor';
        let pendingApprovalCount = 0;
        // Server-side-only lookup of registered doctor mobile numbers for doctors who have NOT
        // configured a separate public clinic_phone (never attached to serialized response objects).
        const fallbackRegisteredPhonesByKey = new Map();
        const clinicIndex = await buildDoctorAssociatedClinicsIndex(userLookup);
        const rawApprovedFormatted = dentists
            .filter((d) => {
                if (isAdminCaller) return true;
                if (!isDoctorAccountActiveStatus(d, userLookup)) return false;
                if (isDoctorPubliclyApproved(d)) return true;
                if (isDoctorRoleCaller && callerId && (callerId === String(d.user_id || '').trim() || callerId === String(d.id || '').trim())) {
                    return true;
                }
                pendingApprovalCount++;
                return false;
            })
            .map((d) => {
                const canViewPersonal = canViewDoctorPersonalPhone(req, d);
                const formatted = applyAssociatedClinicsToDoctorRecord(
                    formatDentistRecord(d, {
                        includeFees: isAdminFeeViewer(req, d),
                        canViewPersonal,
                    }),
                    clinicIndex.resolveClinicsForDoctor(d)
                );
                if (!canViewPersonal) {
                    const contactInfo = extractDoctorContactInfo(d);
                    const dUid = String(d.user_id || '').trim();
                    const uObj = Array.isArray(d.users) ? (d.users[0] || {}) : (d.users || d.user || {});
                    const lookupUser = dUid && userLookup?.byId ? userLookup.byId.get(dUid) : null;
                    const fallbackPhones = [
                        contactInfo.personalPhone,
                        uObj?.phone,
                        lookupUser?.phone,
                        d.phone,
                    ]
                        .map((v) => String(v || '').trim())
                        .filter(Boolean);
                    if (fallbackPhones.length > 0) {
                        const key = String(formatted.id || formatted.user_id || '').trim();
                        if (key) fallbackRegisteredPhonesByKey.set(key, fallbackPhones);
                    }
                }
                return formatted;
            });

        // Deduplicate by canonical doctor id & user_id so no doctor is ever returned twice
        const seenDocIds = new Set();
        const seenDocUserIds = new Set();
        let formattedDentists = [];
        for (const doc of rawApprovedFormatted) {
            const dId = String(doc.id || '').trim();
            const uId = String(doc.user_id || '').trim();
            if (dId && seenDocIds.has(dId)) continue;
            if (uId && seenDocUserIds.has(uId)) continue;
            if (dId) seenDocIds.add(dId);
            if (uId) seenDocUserIds.add(uId);
            formattedDentists.push(doc);
        }
        const totalEligibleDoctors = formattedDentists.length;

        // Enforce Availability ON/OFF & Online presence visibility on backend
        const onlineOnlyRequested = String(req.query.onlineOnly || '').trim().toLowerCase() === 'true';
        const rawConsultationMode = String(req.query.consultationMode || req.query.consultationType || '').trim().toLowerCase();
        if (rawConsultationMode === 'online' || rawConsultationMode === 'online consultation') {
            formattedDentists = formattedDentists.filter(d => d.onlineConsultationEnabled === true && (allowUnavailable || d.isAvailable));
        } else if (
            rawConsultationMode === 'offline' ||
            rawConsultationMode === 'in-person' ||
            rawConsultationMode === 'in_person' ||
            rawConsultationMode === 'clinic' ||
            rawConsultationMode === 'visit clinic' ||
            rawConsultationMode === 'offline consultation'
        ) {
            formattedDentists = formattedDentists.filter(d => d.inPersonConsultationEnabled === true && (allowUnavailable || d.isAvailable));
        } else if (onlineOnlyRequested) {
            formattedDentists = formattedDentists.filter(d => d.isOnline);
        } else if (availability && availability.trim()) {
            const rawAvailLower = availability.trim().toLowerCase();
            if (rawAvailLower === 'online') {
                formattedDentists = formattedDentists.filter(d => d.isOnline);
            } else {
                const availNormalized = normalizeAvailabilityStatus(availability.trim());
                if (availNormalized === 'Available') {
                    formattedDentists = formattedDentists.filter(d => d.isAvailable);
                } else if (availNormalized === 'Unavailable') {
                    formattedDentists = allowUnavailable ? formattedDentists.filter(d => !d.isAvailable) : [];
                } else {
                    formattedDentists = formattedDentists.filter(d =>
                        (d.availability_status || '').trim().toLowerCase() === rawAvailLower &&
                        (allowUnavailable || d.isAvailable)
                    );
                }
            }
        } else if (!allowUnavailable) {
            formattedDentists = formattedDentists.filter(d => d.isAvailable);
        }

        // Collect supported application languages + all languages spoken by eligible registered doctors
        const availableLanguages = mergeSupportedAndDoctorLanguages(
            formattedDentists.flatMap(d => d.languages || [])
        );

        // Apply combined State, City, Pincode, Specialty, Search, and Language filters at backend level (AND logic)
        if (state && state.trim()) {
            const stateKw = state.trim().toLowerCase();
            formattedDentists = formattedDentists.filter(d =>
                (d.state || '').toLowerCase().includes(stateKw) ||
                (d.clinicAddress || '').toLowerCase().includes(stateKw) ||
                (d.location || '').toLowerCase().includes(stateKw)
            );
        }
        if (city && city.trim()) {
            const cityKw = city.trim().toLowerCase();
            formattedDentists = formattedDentists.filter(d =>
                (d.city || '').toLowerCase().includes(cityKw) ||
                (d.district || '').toLowerCase().includes(cityKw) ||
                (d.state || '').toLowerCase().includes(cityKw) ||
                (d.clinicAddress || '').toLowerCase().includes(cityKw) ||
                (d.location || '').toLowerCase().includes(cityKw) ||
                (d.clinicName || '').toLowerCase().includes(cityKw)
            );
        }
        if (pincode && pincode.trim()) {
            const pinKw = pincode.trim().toLowerCase();
            formattedDentists = formattedDentists.filter(d =>
                (d.pincode || '').toLowerCase().includes(pinKw) ||
                (d.clinicAddress || '').toLowerCase().includes(pinKw) ||
                (d.location || '').toLowerCase().includes(pinKw)
            );
        }
        if (effectiveSpecialty && effectiveSpecialty.toLowerCase() !== 'all' && effectiveSpecialty.toLowerCase() !== 'all specialties') {
            formattedDentists = formattedDentists.filter(d => matchesSpecialtyQuery(d.specialty || d.speciality, effectiveSpecialty));
        }

        if (searchKw) {
            const minPhoneDigits = req.user ? 3 : 4;
            const extraPhoneMinDigits = req.user ? 3 : 4;
            formattedDentists = filterDoctorsBySearchIntent(formattedDentists, search, {
                minPhoneDigits,
                extraPhoneMinDigits,
                getExtraPhoneNumbers: (d) => {
                    const key = String(d.id || d.user_id || '').trim();
                    return key ? fallbackRegisteredPhonesByKey.get(key) : undefined;
                },
            });
        }

        if (selectedLangFilters.length > 0) {
            formattedDentists = formattedDentists.filter(d => doctorMatchesLanguages(d, selectedLangFilters));
        }

        // Optional date & timeSlot availability filtering
        const filterDateRaw = String(req.query.date || req.query.appointmentDate || '').trim();
        const filterTimeSlotRaw = String(req.query.timeSlot || req.query.slot || '').trim();
        if (filterDateRaw || filterTimeSlotRaw) {
            const { DoctorAvailability, Appointment } = require('../models/Schemas');
            const { sanitizeSmartSchedule, generateDynamicSlots } = require('../services/smartSchedulingEngine');
            const cleanDate = filterDateRaw ? DoctorAvailability.extractDateYmd(filterDateRaw) : DoctorAvailability.extractDateYmd(new Date());
            const targetModeForSlots = (rawConsultationMode === 'online' || rawConsultationMode === 'online consultation')
                ? 'Online'
                : 'In-Person';
            const filteredBySchedule = [];
            for (const doc of formattedDentists) {
                try {
                    const [availRec, rawSched, allAppts, blockedSlots] = await Promise.all([
                        DoctorAvailability.findOne({ dentist_id: doc.id, date: cleanDate }).catch(() => null),
                        DoctorAvailability.getSchedule(doc.id).catch(() => null),
                        Appointment.find({ dentistId: doc.id }).catch(() => []),
                        DoctorAvailability.getBlockedSlotsForDate(doc.id, cleanDate).catch(() => []),
                    ]);
                    if (availRec && availRec.is_blocked) continue;
                    const schedule = sanitizeSmartSchedule({
                        ...(rawSched || {}),
                        onlineEnabled: doc.onlineConsultationEnabled,
                        inPersonEnabled: doc.inPersonConsultationEnabled,
                    });
                    const activeAppts = (allAppts || []).filter(a => {
                        const st = String(a.status || '').toUpperCase();
                        if (st === 'CANCELLED' || st === 'REJECTED' || st === 'NO_SHOW') return false;
                        return DoctorAvailability.extractDateYmd(a.date || a.appointment_date) === cleanDate;
                    });
                    const dynamic = generateDynamicSlots({
                        schedule,
                        dateYmd: cleanDate,
                        consultationType: targetModeForSlots,
                        activeAppointments: activeAppts,
                        blockedSlots,
                        explicitDateRecord: availRec,
                    });
                    if (dynamic.isBlocked || !dynamic.isWorkingDay || (dynamic.availableSlots || []).length === 0) {
                        continue;
                    }
                    if (filterTimeSlotRaw) {
                        const slotGoal = filterTimeSlotRaw.toLowerCase();
                        const hasSlot = (dynamic.availableSlots || []).some(s => String(s || '').trim().toLowerCase() === slotGoal);
                        if (!hasSlot) continue;
                    }
                    doc.availableSlots = dynamic.availableSlots;
                    filteredBySchedule.push(doc);
                } catch (_) {
                    filteredBySchedule.push(doc);
                }
            }
            formattedDentists = filteredBySchedule;
        }

        const pCity = (req.query.patientCity || req.query.city || '').trim().toLowerCase();
        const pPin = (req.query.patientPincode || req.query.pincode || '').trim();
        const parsedPatientLat = Number(patientLat ?? lat);
        const parsedPatientLng = Number(patientLng ?? lng);
        const hasPatientCoords =
            (patientLat !== undefined || lat !== undefined) &&
            (patientLng !== undefined || lng !== undefined) &&
            Number.isFinite(parsedPatientLat) &&
            Number.isFinite(parsedPatientLng) &&
            parsedPatientLat >= -90 && parsedPatientLat <= 90 &&
            parsedPatientLng >= -180 && parsedPatientLng <= 180;

        if (hasPatientCoords) {
            const toRad = (deg) => (deg * Math.PI) / 180;
            const haversineKm = (lat1, lng1, lat2, lng2) => {
                const R = 6371;
                const dLat = toRad(lat2 - lat1);
                const dLng = toRad(lng2 - lng1);
                const a = Math.sin(dLat / 2) ** 2 +
                    Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2;
                return Number((R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))).toFixed(2));
            };
            for (const doc of formattedDentists) {
                if (Number.isFinite(Number(doc.latitude)) && Number.isFinite(Number(doc.longitude))) {
                    doc.distanceKm = haversineKm(parsedPatientLat, parsedPatientLng, Number(doc.latitude), Number(doc.longitude));
                } else {
                    doc.distanceKm = null;
                }
            }
            formattedDentists.sort((a, b) => {
                const da = typeof a.distanceKm === 'number' ? a.distanceKm : Number.POSITIVE_INFINITY;
                const db = typeof b.distanceKm === 'number' ? b.distanceKm : Number.POSITIVE_INFINITY;
                if (da !== db) return da - db;
                return (b.rating || 0) - (a.rating || 0);
            });
        } else if (pCity || pPin) {
            formattedDentists.sort((a, b) => {
                const aCity = (a.city || '').trim().toLowerCase();
                const aPin = (a.pincode || '').trim();
                const bCity = (b.city || '').trim().toLowerCase();
                const bPin = (b.pincode || '').trim();

                let scoreA = 3; // Other location
                if (pPin && aPin && aPin === pPin) scoreA = 1; // Same Pincode
                else if (pCity && aCity && (aCity === pCity || aCity.includes(pCity) || pCity.includes(aCity))) scoreA = 2; // Same City

                let scoreB = 3;
                if (pPin && bPin && bPin === pPin) scoreB = 1;
                else if (pCity && bCity && (bCity === pCity || bCity.includes(pCity) || pCity.includes(bCity))) scoreB = 2;

                if (scoreA !== scoreB) return scoreA - scoreB;
                return (b.rating || 5.0) - (a.rating || 5.0);
            });
        } else {
            // Deterministic sort for Admin & unfiltered directory views (created_at DESC, name ASC, id ASC)
            formattedDentists.sort((a, b) => {
                const tA = Date.parse(a.created_at || a.createdAt || '') || 0;
                const tB = Date.parse(b.created_at || b.createdAt || '') || 0;
                if (tA !== tB) return tB - tA;
                const nA = String(a.name || '').trim().toLowerCase();
                const nB = String(b.name || '').trim().toLowerCase();
                if (nA !== nB) return nA.localeCompare(nB);
                return String(a.id || '').localeCompare(String(b.id || ''));
            });
        }

        // Enforce strict Sub-Admin / Coordinator district scoping on doctor directory responses
        if (callerCtx.isSubAdmin) {
            const allClinicsForScope = await Clinic.find({}).catch(() => []);
            const clinicsById = new Map();
            for (const c of (allClinicsForScope || [])) {
                if (c?.id) clinicsById.set(String(c.id).trim(), c);
            }
            formattedDentists = formattedDentists
                .map((d) => {
                    const resolved = District.resolveDoctorDistrictStrict(d, clinicsById);
                    return {
                        ...d,
                        districtId: d.districtId || d.district_id || resolved?.districtId || null,
                        district: d.district || resolved?.districtName || '',
                    };
                })
                .filter((d) =>
                    SubAdminDistrict.canSubAdminAccessDoctorSync(callerCtx.assignedDistricts, d, clinicsById).allowed
                );
        }

        const pageParams = parsePaginationParams(
            { page: rawPage, limit: rawLimit },
            { defaultLimit: 50, maxLimit: 100 }
        );
        const { items: pagedDentists, pagination } = paginateArray(formattedDentists, pageParams);

        // Strip redundant nested users.profile_photo/profilePhoto when top-level profilePhoto
        // is already set (avoids duplicating large inline base64 images) and omit the identical
        // `doctors` alias array to cut response payload size by >50-75%.
        const compactDentists = pagedDentists.map((doc) => {
            if (doc && doc.users && typeof doc.users === 'object' && doc.profilePhoto) {
                const { profile_photo, profilePhoto, ...restUser } = doc.users;
                return { ...doc, users: restUser };
            }
            return doc;
        });

        res.json({
            success: true,
            scope: isAdminCaller ? 'admin_all' : 'public_approved',
            isAdminView: isAdminCaller,
            count: compactDentists.length,
            total: pagination.total,
            totalEligibleDoctors,
            pendingApprovalCount,
            page: pagination.page,
            limit: pagination.limit,
            hasMore: pagination.hasMore,
            pagination,
            dentists: compactDentists,
            availableLanguages
        });
    } catch (err) {
        console.error('Get All Doctors Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch all doctors.' });
    }
};

// 4b. STRICTLY AUTHENTICATED ADMIN DOCTORS DIRECTORY
// Never silently downgrades to Patient public filters when JWT is missing/expired:
// returns 401/403 so the client refreshes the token and retries cleanly.
exports.getAdminDentists = async (req, res) => {
    if (typeof res.set === 'function') {
        res.set('Cache-Control', 'no-store, no-cache, must-revalidate, proxy-revalidate');
        res.set('Pragma', 'no-cache');
        res.set('Expires', '0');
    }

    if (!req.user || !req.user.id) {
        return res.status(401).json({
            success: false,
            code: 'AUTH_REQUIRED',
            message: 'Admin authentication required to view all doctors.'
        });
    }
    if (!isAdminVerifier(req)) {
        return res.status(403).json({
            success: false,
            code: 'ADMIN_ROLE_REQUIRED',
            message: 'Access denied: Admin or Coordinator role required.'
        });
    }

    req.query = {
        ...(req.query || {}),
        includeUnavailable: req.query?.includeUnavailable ?? 'true',
    };
    return exports.getAllDentists(req, res);
};

// 4a. GET DISTINCT AVAILABLE LANGUAGES FROM REGISTERED DOCTORS
exports.getAvailableDoctorLanguages = async (req, res) => {
    try {
        const includeUnavailableRequested = String(req.query.includeUnavailable || '').trim().toLowerCase() === 'true';
        const explicitHideUnavailable = String(req.query.includeUnavailable || '').trim().toLowerCase() === 'false';
        const allowUnavailable = !explicitHideUnavailable && isPrivilegedDoctorViewer(req) && Boolean(req.user) && (includeUnavailableRequested || true);

        const dentists = await Dentist.find({});
        const { User } = require('../models/Schemas');
        const existingEmails = new Set(dentists.map(d => (d.email || d.users?.email || '').toLowerCase()).filter(Boolean));
        const existingUserIds = new Set(dentists.map(d => String(d.user_id || d.users?.id || d.id || '').trim()).filter(Boolean));

        const doctorRoleUsers = await User.find({ role: { $in: ['DOCTOR', 'Doctor', 'Dentist'] } });
        for (const u of doctorRoleUsers) {
            const emailClean = (u.email || '').toLowerCase();
            const userIdClean = String(u.id || '').trim();
            if ((!emailClean || !existingEmails.has(emailClean)) && (!userIdClean || !existingUserIds.has(userIdClean))) {
                dentists.push({
                    id: u.id,
                    user_id: u.id,
                    availability_status: 'Available',
                    languages: extractDoctorLanguages({ languages: u.languages, users: u }),
                    users: u
                });
            }
        }

        const eligible = allowUnavailable ? dentists : dentists.filter(d => isDoctorRecordAvailable(d));
        const languages = mergeSupportedAndDoctorLanguages(
            eligible.flatMap(d => extractDoctorLanguages(d))
        );

        res.json({
            success: true,
            count: languages.length,
            languages
        });
    } catch (err) {
        console.error('Get Doctor Languages Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch available doctor languages.' });
    }
};

// 4b. GET SINGLE DOCTOR PROFILE BY ID (Strictly hides details from patients when availability is OFF)
exports.getDoctorById = async (req, res) => {
    const { id } = req.params;
    try {
        if (!id || !String(id).trim()) {
            return res.status(400).json({ success: false, message: 'Doctor ID is required.' });
        }

        const doctor = await Dentist.findById(id);
        if (!doctor) {
            return res.status(404).json({ success: false, message: 'Doctor profile not found.' });
        }

        const isAvailable = isDoctorRecordAvailable(doctor);
        const canViewUnavailable = isPrivilegedDoctorViewer(req, doctor);
        const adminReadAuth = req.user
            ? await authorizeClinicOrDoctorAdminAction(req, {
                requiredPermissions: ['DENTIST_VIEW'],
                targetEntity: doctor
            })
            : { allowed: false };
        const isAdminCaller = Boolean(adminReadAuth.allowed);
        const callerId = String(req.user?.id || '').trim();
        const isSelfDoctor = Boolean(
            callerId &&
            (callerId === String(doctor.id || '').trim() ||
                callerId === String(doctor.user_id || doctor.users?.id || '').trim())
        );

        if (!isAdminCaller && !isSelfDoctor && !isDoctorPubliclyApproved(doctor)) {
            return res.status(403).json({
                success: false,
                code: 'DOCTOR_NOT_APPROVED',
                message: 'Doctor profile is pending verification and not publicly visible.'
            });
        }

        if (!isAvailable && !canViewUnavailable) {
            return res.status(403).json({
                success: false,
                unavailable: true,
                isAvailable: false,
                message: 'Doctor is currently unavailable.'
            });
        }

        const formatted = formatDentistRecord(doctor, {
            includeFees: isAdminFeeViewer(req, doctor),
            canViewPersonal: canViewDoctorPersonalPhone(req, doctor),
        });
        res.json({
            success: true,
            isAvailable: formatted.isAvailable,
            availability_status: formatted.availability_status,
            doctor: formatted
        });
    } catch (err) {
        console.error('Get Doctor By ID Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch doctor profile.' });
    }
};

// 4c. TOGGLE / UPDATE DOCTOR AVAILABILITY ON/OFF (Persists availability_status in Supabase without touching profile/appointments/records)
exports.updateDoctorAvailability = async (req, res) => {
    if (!ensureClinicOrDoctorMutationAuth(req, res)) return;
    const { id } = req.params;
    try {
        if (!id || !String(id).trim()) {
            return res.status(400).json({ success: false, message: 'Doctor ID is required.' });
        }

        const callerRole = (req.user?.role || '').toString().trim().toLowerCase();
        if (callerRole === 'patient') {
            return res.status(403).json({
                success: false,
                message: 'Forbidden: Patients cannot modify doctor availability.'
            });
        }

        const explicitOnlineStatus = req.body.onlineStatus !== undefined
            ? String(req.body.onlineStatus).trim()
            : (req.body.online_status !== undefined ? String(req.body.online_status).trim() : '');
        const rawInput = req.body.isAvailable !== undefined
            ? req.body.isAvailable
            : (req.body.available !== undefined
                ? req.body.available
                : (req.body.availability_status !== undefined ? req.body.availability_status : req.body.status));

        // Support distinguishing Online Presence ('Offline' presence while schedule remains 'Available')
        let normalizedStatus = normalizeAvailabilityStatus(rawInput);
        let resolvedOnlinePresence = explicitOnlineStatus;
        if (!normalizedStatus && explicitOnlineStatus) {
            const ol = explicitOnlineStatus.toLowerCase();
            if (ol === 'online') normalizedStatus = 'Online';
            else if (ol === 'busy') normalizedStatus = 'Busy';
            else if (ol === 'offline') normalizedStatus = 'Available';
        }
        if (!normalizedStatus) {
            return res.status(400).json({
                success: false,
                message: 'Valid availability status is required (Online, Offline, Available, Busy, Unavailable, or isAvailable: true/false).'
            });
        }

        let existingDoctor = await Dentist.findById(id);
        if (!existingDoctor && req.user?.id) {
            existingDoctor = await Dentist.findById(req.user.id);
        }
        if (!existingDoctor && String(id).toUpperCase().startsWith('DOC-')) {
            const allDentists = await Dentist.find({});
            if (allDentists.length === 1) {
                existingDoctor = allDentists[0];
            }
        }
        if (!existingDoctor) {
            return res.status(404).json({ success: false, message: 'Doctor not found.' });
        }

        // Doctors may only update their own availability; Clinics may only update doctors affiliated with their clinic
        if ((callerRole === 'dentist' || callerRole === 'doctor') && req.user?.id) {
            const callerId = String(req.user.id).trim();
            const ownsRecord = callerId === String(existingDoctor.id || '').trim() ||
                callerId === String(existingDoctor.user_id || '').trim();
            if (!ownsRecord) {
                return res.status(403).json({
                    success: false,
                    message: 'Forbidden: You can only update your own availability status.'
                });
            }
        } else if ((callerRole === 'clinic' || callerRole === 'clinic_admin' || callerRole.includes('clinic')) && req.user?.id) {
            const scope = await resolveStrictClinicScope(req.user.id);
            const docClinicId = String(existingDoctor.clinic_id || '').trim();
            const docIds = [String(existingDoctor.id || '').trim(), String(existingDoctor.user_id || '').trim()].filter(Boolean);
            const isAffiliated = Boolean(
                scope && (
                    (docClinicId && scope.allClinicIds.has(docClinicId)) ||
                    docIds.some((did) => scope.doctorIds.has(did))
                )
            );
            if (!isAffiliated) {
                return res.status(403).json({
                    success: false,
                    message: 'Forbidden: You can only update availability for doctors affiliated with your clinic.'
                });
            }
        } else {
            const adminAvailAuth = await authorizeClinicOrDoctorAdminAction(req, {
                requiredPermissions: ['DENTIST_EDIT', 'DENTIST_MANAGE'],
                targetEntity: existingDoctor
            });
            if (!adminAvailAuth.allowed) {
                return res.status(adminAvailAuth.status || 403).json({
                    success: false,
                    code: adminAvailAuth.code || 'FORBIDDEN_AVAILABILITY_UPDATE',
                    message: adminAvailAuth.message || 'Forbidden: You are not authorized to update doctor availability.'
                });
            }
        }

        const updatedDoctor = await Dentist.findByIdAndUpdate(existingDoctor.id, {
            availability_status: normalizedStatus
        });
        if (resolvedOnlinePresence && existingDoctor.user_id) {
            try {
                const docUser = await User.findById(existingDoctor.user_id);
                let meta = {};
                if (docUser?.device_token && typeof docUser.device_token === 'string' && docUser.device_token.trim().startsWith('{')) {
                    try { meta = JSON.parse(docUser.device_token); } catch (_) { }
                }
                meta.onlineStatus = resolvedOnlinePresence;
                await User.findByIdAndUpdate(existingDoctor.user_id, { device_token: JSON.stringify(meta) });
            } catch (_) { }
        }
        const refreshed = await Dentist.findById(existingDoctor.id) || updatedDoctor || existingDoctor;
        const formatted = formatDentistRecord({
            ...refreshed,
            availability_status: normalizedStatus,
            ...(resolvedOnlinePresence ? { onlineStatus: resolvedOnlinePresence } : {})
        }, {
            includeFees: isAdminFeeViewer(req, refreshed),
            canViewPersonal: canViewDoctorPersonalPhone(req, refreshed),
        });
        const isAvailable = normalizedStatus !== 'Unavailable';

        res.json({
            success: true,
            isAvailable,
            availability_status: normalizedStatus,
            message: isAvailable
                ? 'Availability turned ON. Your profile is now visible to patients and open for new bookings.'
                : 'Availability turned OFF. Your profile is hidden from patient search and new bookings.',
            doctor: formatted
        });
    } catch (err) {
        console.error('Update Doctor Availability Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to update doctor availability.' });
    }
};

// Helper: Resolve & authorize authenticated patient ID for Favourite Doctors endpoints.
// Always derives patientId from req.user.id (never trusts arbitrary client-supplied patientId).
const resolveAuthorizedPatientForFavourites = (req) => {
    const authUser = req.user;
    const authId = (authUser?.id || '').toString().trim();
    if (!authId) {
        return {
            ok: false,
            status: 401,
            message: 'Authentication required to access Favourite Doctors.'
        };
    }

    const roleLower = String(authUser.role || '').trim().toLowerCase();
    const isPatientRole = roleLower === '' || roleLower === 'patient';
    if (!isPatientRole) {
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: Only authenticated patients can manage their Favourite Doctors list.'
        };
    }

    const requestedPatientId = (
        req.query?.patientId ||
        req.body?.patientId ||
        ''
    ).toString().trim();

    if (requestedPatientId && requestedPatientId !== authId) {
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: You can only view or modify your own Favourite Doctors list.'
        };
    }

    return { ok: true, patientId: authId };
};

// Helper: Filter favourite doctor IDs so deleted (soft or permanently deleted) doctor accounts
// can NEVER be returned or selected from favourite lists.
const filterActiveFavouriteDoctorIds = async (rawDoctorIds) => {
    const ids = Array.isArray(rawDoctorIds) ? rawDoctorIds : [];
    if (ids.length === 0) return [];
    const [rawDentists, userLookup] = await Promise.all([
        Dentist.find({}).catch(() => []),
        loadUserLookupMap()
    ]);
    const doctorRoleUsers = Array.from(userLookup.byId.values()).filter((u) => {
        const r = String(u.role || '').trim().toLowerCase();
        return r === 'doctor' || r === 'dentist';
    });
    if (!rawDentists || rawDentists.length === 0) {
        // If dentists table has no rows (e.g. isolated unit test mocking only users/patient_doctors),
        // still filter out any ID explicitly marked deleted in users.
        return ids.filter((id) => {
            const clean = String(id || '').trim();
            const u = userLookup.byId.get(clean);
            if (u && isRecordDeleted(u)) return false;
            return true;
        });
    }
    const activeIds = new Set();
    for (const d of (rawDentists || [])) {
        if (isDoctorRowDeletedWithUsers(d, userLookup)) continue;
        if (!isDoctorPubliclyApproved(d)) continue;
        if (d.id) activeIds.add(String(d.id).trim());
        if (d.user_id) activeIds.add(String(d.user_id).trim());
    }
    return ids.filter((id) => activeIds.has(String(id || '').trim()));
};

const filterActiveFavouriteClinicIds = async (rawClinicIds) => {
    const ids = Array.isArray(rawClinicIds) ? rawClinicIds : [];
    if (ids.length === 0) return [];
    const [rawClinics, userLookup] = await Promise.all([
        Clinic.find({}).catch(() => []),
        loadUserLookupMap()
    ]);
    if (!rawClinics || rawClinics.length === 0) {
        return ids;
    }
    const activeIds = new Set();
    for (const c of (rawClinics || [])) {
        if (isClinicRowDeletedWithUsers(c, userLookup)) continue;
        if (!isClinicPubliclyApproved(c)) continue;
        if (c.id) activeIds.add(String(c.id).trim());
        if (c.user_id) activeIds.add(String(c.user_id).trim());
    }
    return ids.filter((id) => activeIds.has(String(id || '').trim()));
};

// 5. GET PATIENT SAVED DOCTORS (My Favourite Doctors — strictly scoped to authenticated patient)
exports.getPatientDoctors = async (req, res) => {
    try {
        const authCheck = resolveAuthorizedPatientForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const { PatientDoctor } = require('../models/Schemas');
        const rawDoctorIds = await PatientDoctor.getDoctorsForPatient(authCheck.patientId);
        const doctorIds = await filterActiveFavouriteDoctorIds(rawDoctorIds);
        let doctors = [];
        if (doctorIds.length > 0 && typeof buildSafeSpecialistRecords === 'function') {
            try {
                const favSet = new Set(doctorIds.map((id) => String(id || '').trim()).filter(Boolean));
                const allApproved = await buildSafeSpecialistRecords({
                    favouriteIdSet: favSet,
                    includeUnavailable: true,
                });
                doctors = allApproved.filter((d) => d.isFavourite);
            } catch (_) {
                doctors = [];
            }
        }
        res.json({
            success: true,
            patientId: authCheck.patientId,
            count: doctorIds.length,
            doctorIds,
            doctors,
        });
    } catch (err) {
        console.error('Get Patient Doctors Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch patient doctors.' });
    }
};

// 6. ADD DOCTOR TO PATIENT'S FAVOURITE DOCTORS (strictly scoped to authenticated patient)
exports.addPatientDoctor = async (req, res) => {
    try {
        const authCheck = resolveAuthorizedPatientForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const { PatientDoctor } = require('../models/Schemas');
        const doctorId = (req.body?.doctorId || '').toString().trim();

        if (!doctorId) {
            return res.status(400).json({ success: false, message: 'doctorId is required' });
        }

        // Reject adding deleted doctor accounts to favourites
        const activeCheck = await filterActiveFavouriteDoctorIds([doctorId]);
        if (activeCheck.length === 0) {
            return res.status(400).json({
                success: false,
                code: 'DOCTOR_ACCOUNT_DELETED',
                message: 'Selected doctor account has been deleted and cannot be added to favourites.'
            });
        }

        const result = await PatientDoctor.addDoctorForPatient(authCheck.patientId, doctorId);
        if (!result.success) {
            return res.status(400).json({ success: false, message: result.message || 'Unable to add favourite doctor.' });
        }

        const rawDoctorIds = await PatientDoctor.getDoctorsForPatient(authCheck.patientId);
        const doctorIds = await filterActiveFavouriteDoctorIds(rawDoctorIds);
        res.json({
            success: true,
            patientId: authCheck.patientId,
            doctorId,
            doctorIds,
            message: 'Doctor added to Favourite Doctors successfully.',
            data: result.data
        });
    } catch (err) {
        console.error('Add Patient Doctor Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to add doctor to patient list.' });
    }
};

// 7. REMOVE DOCTOR FROM PATIENT'S FAVOURITE DOCTORS (strictly scoped to authenticated patient)
exports.removePatientDoctor = async (req, res) => {
    try {
        const authCheck = resolveAuthorizedPatientForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const { PatientDoctor } = require('../models/Schemas');
        const doctorId = (req.params?.doctorId || req.body?.doctorId || req.query?.doctorId || '').toString().trim();

        if (!doctorId) {
            return res.status(400).json({ success: false, message: 'doctorId is required' });
        }

        await PatientDoctor.removeDoctorForPatient(authCheck.patientId, doctorId);
        const rawDoctorIds = await PatientDoctor.getDoctorsForPatient(authCheck.patientId);
        const doctorIds = await filterActiveFavouriteDoctorIds(rawDoctorIds);
        res.json({
            success: true,
            patientId: authCheck.patientId,
            doctorId,
            doctorIds,
            message: 'Doctor removed from Favourite Doctors successfully.'
        });
    } catch (err) {
        console.error('Remove Patient Doctor Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to remove doctor from patient list.' });
    }
};

// 7b. GET PATIENT FAVOURITE CLINICS (My Favourite Clinics — strictly scoped to authenticated patient)
exports.getPatientFavouriteClinics = async (req, res) => {
    try {
        const authCheck = resolveAuthorizedPatientForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const { PatientClinic } = require('../models/Schemas');
        const rawClinicIds = await PatientClinic.getClinicsForPatient(authCheck.patientId);
        const clinicIds = await filterActiveFavouriteClinicIds(rawClinicIds);
        res.json({
            success: true,
            patientId: authCheck.patientId,
            count: clinicIds.length,
            clinicIds
        });
    } catch (err) {
        console.error('Get Patient Favourite Clinics Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch favourite clinics.' });
    }
};

// 7c. ADD CLINIC TO PATIENT'S FAVOURITE CLINICS (strictly scoped to authenticated patient)
exports.addPatientFavouriteClinic = async (req, res) => {
    try {
        const authCheck = resolveAuthorizedPatientForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const { PatientClinic } = require('../models/Schemas');
        const clinicId = (req.body?.clinicId || '').toString().trim();

        if (!clinicId) {
            return res.status(400).json({ success: false, message: 'clinicId is required' });
        }

        const activeClinicCheck = await filterActiveFavouriteClinicIds([clinicId]);
        if (activeClinicCheck.length === 0) {
            return res.status(400).json({
                success: false,
                code: 'CLINIC_ACCOUNT_DELETED',
                message: 'Selected clinic account has been deleted and cannot be added to favourites.'
            });
        }

        const result = await PatientClinic.addClinicForPatient(authCheck.patientId, clinicId);
        if (!result.success) {
            return res.status(400).json({ success: false, message: result.message || 'Unable to add favourite clinic.' });
        }

        const rawClinicIds = await PatientClinic.getClinicsForPatient(authCheck.patientId);
        const clinicIds = await filterActiveFavouriteClinicIds(rawClinicIds);
        res.json({
            success: true,
            patientId: authCheck.patientId,
            clinicId,
            clinicIds,
            message: 'Clinic added to Favourite Clinics successfully.',
            data: result.data
        });
    } catch (err) {
        console.error('Add Patient Favourite Clinic Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to add clinic to favourites.' });
    }
};

// 7d. REMOVE CLINIC FROM PATIENT'S FAVOURITE CLINICS (removes association ONLY; never deletes clinic record)
exports.removePatientFavouriteClinic = async (req, res) => {
    try {
        const authCheck = resolveAuthorizedPatientForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const { PatientClinic } = require('../models/Schemas');
        const clinicId = (req.params?.clinicId || req.body?.clinicId || req.query?.clinicId || '').toString().trim();

        if (!clinicId) {
            return res.status(400).json({ success: false, message: 'clinicId is required' });
        }

        await PatientClinic.removeClinicForPatient(authCheck.patientId, clinicId);
        const clinicIds = await PatientClinic.getClinicsForPatient(authCheck.patientId);
        res.json({
            success: true,
            patientId: authCheck.patientId,
            clinicId,
            clinicIds,
            message: 'Clinic removed from Favourite Clinics successfully.'
        });
    } catch (err) {
        console.error('Remove Patient Favourite Clinic Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to remove clinic from favourites.' });
    }
};

// 7e. UNIFIED REFERRAL SEARCH — Search Doctors (name, speciality, clinic, pincode, address) & Clinics (name, pincode, address)
exports.searchDoctorsAndClinicsForReferral = async (req, res) => {
    try {
        const rawQuery = String(req.query.q || req.query.search || '').trim();
        const searchKw = rawQuery.toLowerCase();
        const rawSpecialty = String(req.query.specialty || req.query.speciality || '').trim();
        const filterSpecialty = rawSpecialty && rawSpecialty.toLowerCase() !== 'all' && rawSpecialty.toLowerCase() !== 'all specialties'
            ? rawSpecialty
            : '';

        const [rawDentists, rawClinics, userLookup] = await Promise.all([
            Dentist.find({}).catch(() => []),
            Clinic.find({}).catch(() => []),
            loadUserLookupMap(),
        ]);

        // Exclude soft-deleted, permanently-deleted, and unapproved clinics before indexing
        const activeClinics = (rawClinics || []).filter(
            (c) => !isClinicRowDeletedWithUsers(c, userLookup) && isClinicPubliclyApproved(c)
        );

        // Index active clinics by ID & lowercase name so doctors inherit clinic address/pincode when needed
        const clinicById = new Map();
        const clinicByName = new Map();
        for (const c of activeClinics) {
            const fc = formatClinicRecord(c, 0);
            if (fc.id) clinicById.set(String(fc.id).trim(), fc);
            if (fc.userId) clinicById.set(String(fc.userId).trim(), fc);
            if (fc.clinicName) clinicByName.set(fc.clinicName.trim().toLowerCase(), fc);
        }

        // Format available active doctors & collect associated doctors per clinic
        const doctorsByClinicId = new Map();
        const doctorsByClinicName = new Map();
        const allAvailableDoctors = [];
        // Server-side-only registered phone fallback for doctors without a public clinic_phone
        // (never serialized onto public doctor objects).
        const fallbackRegisteredPhonesByKey = new Map();
        const doctorClinicRefByKey = new Map();

        for (const d of (rawDentists || [])) {
            if (isDoctorRowDeletedWithUsers(d, userLookup)) continue;
            if (!isDoctorAccountActiveStatus(d, userLookup)) continue;
            if (!isDoctorPubliclyApproved(d)) continue;
            if (!isDoctorRecordAvailable(d)) continue;
            const cObj = (d.clinic_id && clinicById.get(String(d.clinic_id).trim()))
                || (d.clinics?.id && clinicById.get(String(d.clinics.id).trim()))
                || (d.clinic_name && clinicByName.get(String(d.clinic_name).trim().toLowerCase()))
                || null;

            const dUserId = String(d.user_id || '').trim();
            const uObj = (d.users && typeof d.users === 'object' ? d.users : null)
                || (dUserId ? userLookup?.byId?.get(dUserId) : null)
                || {};
            const name = String(d.name || uObj.name || '').trim();
            if (!name) continue;
            const specialty = String(d.specialty || d.speciality || 'General Physician / MBBS').trim();
            const clinicId = String(d.clinic_id || cObj?.id || '').trim();
            const clinicName = String(d.clinic_name || d.clinics?.clinic_name || cObj?.clinicName || '').trim();
            const clinicAddress = String(d.clinic_address || d.location || cObj?.clinicAddress || cObj?.location || '').trim();
            const city = String(d.city || cObj?.city || uObj.city || '').trim();
            const district = String(d.district || cObj?.district || uObj.district || '').trim();
            const state = String(d.state || cObj?.state || uObj.state || '').trim();
            const pincode = String(d.pincode || cObj?.pincode || uObj.pincode || '').trim();
            const docContactInfo = extractDoctorContactInfo(d);
            // Public patient referral search ONLY exposes the doctor's Clinic Contact Number (never personal phone)
            const phone = docContactInfo.clinicPhoneFormatted;

            const docItem = {
                id: String(d.id || d.user_id || '').trim(),
                userId: dUserId,
                clinicId,
                name,
                specialty,
                qualification: String(d.qualification || '').trim(),
                experienceYears: Number(d.experience_years || d.experienceYears || 0),
                clinicName,
                clinicAddress,
                location: clinicAddress || city,
                city,
                district,
                state,
                pincode,
                phone,
                clinicPhone: docContactInfo.clinicPhone,
                clinicPhoneCountryCode: docContactInfo.clinicPhone ? docContactInfo.clinicPhoneCountryCode : '',
                clinicPhoneFormatted: docContactInfo.clinicPhoneFormatted,
                clinicContactAvailable: docContactInfo.clinicContactAvailable,
                email: sanitizeDisplayEmail(d.email || uObj.email || ''),
                status: isDoctorRecordAvailable(d) ? 'Available' : String(d.availability_status || d.status || 'Unavailable'),
                isAvailable: isDoctorRecordAvailable(d),
                resultType: 'doctor',
            };
            allAvailableDoctors.push(docItem);

            if (docItem.id && cObj?.phone) {
                doctorClinicRefByKey.set(docItem.id, cObj.phone);
            }
            if (docItem.id) {
                const lookupUser = dUserId && userLookup?.byId ? userLookup.byId.get(dUserId) : null;
                const fallbackPhones = [
                    docContactInfo.personalPhone,
                    uObj?.phone,
                    lookupUser?.phone,
                    d.phone,
                ]
                    .map((v) => String(v || '').trim())
                    .filter(Boolean);
                if (fallbackPhones.length > 0) {
                    fallbackRegisteredPhonesByKey.set(docItem.id, fallbackPhones);
                }
            }

            const docSummary = { id: docItem.id, userId: docItem.userId, name: docItem.name, specialty: docItem.specialty };
            if (clinicId) {
                const arr = doctorsByClinicId.get(clinicId) || [];
                if (!arr.some((x) => x.id === docSummary.id)) arr.push(docSummary);
                doctorsByClinicId.set(clinicId, arr);
            }
            if (clinicName) {
                const key = clinicName.toLowerCase();
                const arr = doctorsByClinicName.get(key) || [];
                if (!arr.some((x) => x.id === docSummary.id)) arr.push(docSummary);
                doctorsByClinicName.set(key, arr);
            }
        }

        // Filter Doctors by specialty + search query (name, specialty, clinic name, pincode, address, & privacy-safe mobile/clinic phone)
        let matchedDoctors = allAvailableDoctors;
        if (filterSpecialty) {
            matchedDoctors = matchedDoctors.filter((d) => matchesSpecialtyQuery(d.specialty, filterSpecialty));
        }
        if (searchKw) {
            const minPhoneDigits = req.user ? 3 : 4;
            const extraPhoneMinDigits = req.user ? 3 : 4;
            matchedDoctors = matchedDoctors.filter((d) => {
                const extraPhoneNumbers = d.id ? fallbackRegisteredPhonesByKey.get(d.id) : undefined;
                const assocClinicPhone = d.id ? doctorClinicRefByKey.get(d.id) : undefined;
                const searchTarget = assocClinicPhone
                    ? { ...d, clinics: { phone: assocClinicPhone } }
                    : d;
                return matchesDoctorSearchQuery(searchTarget, rawQuery, {
                    minPhoneDigits,
                    extraPhoneNumbers,
                    extraPhoneMinDigits,
                });
            });
        }

        // Format & filter active (non-deleted) Clinics by clinic name, pincode, address, city, district, state (and associated doctor specialty if filtered)
        let matchedClinics = activeClinics.map((c) => {
            const cId = String(c.id || '').trim();
            const cUserId = String(c.user_id || c.userId || '').trim();
            const cNameLower = String(c.clinic_name || c.clinicName || '').trim().toLowerCase();
            const assocDocs = (cId && doctorsByClinicId.get(cId))
                || (cUserId && doctorsByClinicId.get(cUserId))
                || (cNameLower && doctorsByClinicName.get(cNameLower))
                || [];
            const fc = formatClinicRecord(c, assocDocs.length);
            return {
                ...fc,
                district: String(c.district || c.district_name || c.districtName || '').trim(),
                associatedDoctors: assocDocs,
                resultType: 'clinic',
            };
        });

        if (filterSpecialty) {
            matchedClinics = matchedClinics.filter((c) =>
                (c.associatedDoctors || []).some((d) => matchesSpecialtyQuery(d.specialty, filterSpecialty)) ||
                (c.services || []).some((s) => String(s || '').toLowerCase().includes(filterSpecialty.toLowerCase()))
            );
        }

        if (searchKw) {
            const minPhoneDigits = req.user ? 3 : 4;
            matchedClinics = matchedClinics.filter((c) =>
                matchesClinicSearchQuery(c, rawQuery, { minPhoneDigits })
            );
        }

        res.json({
            success: true,
            query: rawQuery,
            doctorsCount: matchedDoctors.length,
            clinicsCount: matchedClinics.length,
            doctors: matchedDoctors,
            clinics: matchedClinics,
        });
    } catch (err) {
        console.error('Unified Referral Search Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to search doctors and clinics.' });
    }
};

// Helper: Resolve & authorize authenticated doctor identity for Doctor Favourite Doctors & Specialist Search.
// Always derives ownerDoctorUserId strictly from verified req.user.id (never trusts client-supplied owner IDs).
const resolveAuthorizedDoctorForReferrals = async (req) => {
    const authUser = req.user;
    const authId = (authUser?.id || '').toString().trim();
    if (!authId) {
        return {
            ok: false,
            status: 401,
            message: 'Authentication required to access specialist search and favourite doctors.'
        };
    }

    const roleLower = String(authUser.role || '').trim().toLowerCase();
    const isDoctor = roleLower === 'doctor' || roleLower === 'dentist';
    if (!isDoctor) {
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: Only authenticated doctors can access this endpoint.'
        };
    }

    const { resolveStrictDoctorIds } = require('../utils/doctorPatientAccessHelper');
    const ownIds = await resolveStrictDoctorIds(authId);

    const requestedOwnerId = (
        req.query?.ownerDoctorId ||
        req.query?.doctorUserId ||
        req.query?.referrerDoctorId ||
        req.body?.ownerDoctorId ||
        req.body?.doctorUserId ||
        req.body?.referrerDoctorId ||
        ''
    ).toString().trim();

    if (requestedOwnerId && !ownIds.allIds.has(requestedOwnerId)) {
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: You can only view or modify your own Favourite Doctors list.'
        };
    }

    return {
        ok: true,
        doctorUserId: ownIds.userId || authId,
        ownDoctorIds: ownIds.allIds
    };
};

// Safe specialist card serializer (omits private personal doctor phone/email,
// exposes ONLY public clinic contact + consultation modes + photo + verification status,
// and strictly excludes soft-deleted, unapproved, or inactive doctor accounts)
const buildSafeSpecialistRecords = async ({
    excludeDoctorIds = new Set(),
    favouriteIdSet = new Set(),
    favouriteRecordByDocId = new Map(),
    includeUnavailable = false,
} = {}) => {
    const [rawDentists, userLookup] = await Promise.all([
        Dentist.find({}).catch(() => []),
        loadUserLookupMap(),
    ]);
    const specialistClinicIndex = await buildDoctorAssociatedClinicsIndex(userLookup);

    const specialists = [];
    const seenIds = new Set();
    for (const d of (rawDentists || [])) {
        if (isDoctorRowDeletedWithUsers(d, userLookup)) continue;
        if (!isDoctorPubliclyApproved(d)) continue;
        if (!includeUnavailable && !isDoctorRecordAvailable(d)) continue;
        const dId = String(d.id || '').trim();
        const dUserId = String(d.user_id || '').trim();
        if ((dId && excludeDoctorIds.has(dId)) || (dUserId && excludeDoctorIds.has(dUserId))) {
            continue;
        }
        const canonicalId = dId || dUserId;
        if (!canonicalId || seenIds.has(canonicalId)) continue;
        seenIds.add(canonicalId);

        const resolvedClinics = specialistClinicIndex.resolveClinicsForDoctor(d);
        const cObj = resolvedClinics.primaryClinic;
        const uObj = (d.users && typeof d.users === 'object' ? d.users : null)
            || (dUserId ? userLookup?.byId?.get(dUserId) : null)
            || {};
        const name = String(d.name || uObj.name || '').trim();
        if (!name) continue;

        const specialty = String(d.specialty || d.speciality || 'General Medicine').trim();
        const qualification = String(d.qualification || d.qualifications || '').trim();
        const clinicId = String(d.clinic_id || cObj?.clinicId || '').trim();
        const clinicName = String(d.clinic_name || d.clinics?.clinic_name || cObj?.clinicName || '').trim();
        const clinicAddress = String(d.clinic_address || d.location || cObj?.clinicAddress || '').trim();
        const city = String(d.city || cObj?.city || uObj.city || '').trim();
        const district = String(d.district || uObj.district || '').trim();
        const state = String(d.state || uObj.state || '').trim();
        const pincode = String(d.pincode || uObj.pincode || '').trim();
        const isFav = (dId && favouriteIdSet.has(dId)) || (dUserId && favouriteIdSet.has(dUserId));
        const favMeta = favouriteRecordByDocId.get(dId) || favouriteRecordByDocId.get(dUserId) || null;

        // Strictly public clinic contact ONLY — NEVER expose doctor's private personal phone!
        const contactInfo = extractDoctorContactInfo(d, uObj);
        const publicClinicPhoneFormatted = contactInfo.clinicPhoneFormatted || cObj?.phone || '';
        const publicClinicPhoneDigits = contactInfo.clinicPhone || cObj?.phoneDigits || '';
        const consultModes = resolveDoctorConsultationModes(d);
        const rawPhoto = String(uObj.biometric_token || d.profile_photo || d.profileImageUrl || '').trim();
        const profileImageUrl = rawPhoto && rawPhoto.toLowerCase() !== 'null' ? rawPhoto : null;
        const verificationStatus = String(d.verification_status || d.verificationStatus || 'VERIFIED').trim().toUpperCase();
        const languages = extractDoctorLanguages ? extractDoctorLanguages(d, uObj) : [];

        specialists.push({
            id: canonicalId,
            userId: dUserId,
            clinicId,
            name,
            specialty,
            qualification,
            experienceYears: Number(d.experience_years || d.experienceYears || 0),
            rating: Number(d.rating || 0),
            reviewCount: Number(d.reviews_count || d.reviewCount || 0),
            clinicName,
            clinicAddress,
            location: clinicAddress || city,
            city,
            district,
            state,
            pincode,
            phone: publicClinicPhoneFormatted,
            clinicPhone: publicClinicPhoneDigits,
            clinicPhoneFormatted: publicClinicPhoneFormatted,
            clinicPhoneCountryCode: contactInfo.clinicPhoneCountryCode || '+91',
            clinicContactAvailable: Boolean(publicClinicPhoneFormatted),
            associatedClinics: resolvedClinics.associatedClinics.map((c) => ({
                clinicId: c.clinicId,
                clinicName: c.clinicName,
                phone: c.phone,
                city: c.city,
                clinicAddress: c.clinicAddress,
            })),
            onlineConsultationEnabled: Boolean(consultModes.onlineConsultationEnabled),
            inPersonConsultationEnabled: Boolean(consultModes.inPersonConsultationEnabled),
            verificationStatus,
            profileImageUrl,
            languages,
            status: isDoctorRecordAvailable(d) ? 'Available' : String(d.availability_status || d.status || 'Unavailable'),
            isAvailable: isDoctorRecordAvailable(d),
            isFavourite: Boolean(isFav),
            ...(favMeta ? {
                favouriteRecordId: favMeta.id,
                favouriteCreatedAt: favMeta.created_at,
            } : {}),
        });
    }

    return specialists;
};

// 7f. DOCTOR: SEARCH SPECIALIST DOCTORS (Strictly search-based: returns EMPTY list when query is empty)
exports.searchSpecialistsForDoctor = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedDoctorForReferrals(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const rawQuery = String(req.query.q || req.query.search || '').trim();
        const searchKw = rawQuery.toLowerCase();

        // Do NOT return all registered doctors by default when no search query is entered
        if (!searchKw) {
            return res.json({
                success: true,
                query: '',
                count: 0,
                doctors: []
            });
        }

        const { DoctorFavouriteDoctor } = require('../models/Schemas');
        const favIds = await DoctorFavouriteDoctor.getFavouriteDoctorsForDoctor(authCheck.doctorUserId);
        const favSet = new Set(favIds);

        const allSpecialists = await buildSafeSpecialistRecords({
            excludeDoctorIds: authCheck.ownDoctorIds,
            favouriteIdSet: favSet
        });

        const matched = allSpecialists.filter((d) =>
            matchesDoctorSearchQuery(d, rawQuery, { minPhoneDigits: 3 })
        );

        matched.sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()));

        return res.json({
            success: true,
            query: rawQuery,
            count: matched.length,
            doctors: matched
        });
    } catch (err) {
        console.error('Doctor Specialist Search Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to search specialist doctors.' });
    }
};

// 7g. DOCTOR: GET OWN FAVOURITE SPECIALIST DOCTORS
exports.getDoctorFavouriteDoctors = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedDoctorForReferrals(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const requestedDoctorId = String(req.query?.doctorId || '').trim();
        if (requestedDoctorId && !authCheck.ownDoctorIds.has(requestedDoctorId)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: You can only view your own Favourite Doctors list.'
            });
        }

        const { DoctorFavouriteDoctor } = require('../models/Schemas');
        const favRecords = typeof DoctorFavouriteDoctor.getFavouriteRecordsForDoctor === 'function'
            ? await DoctorFavouriteDoctor.getFavouriteRecordsForDoctor(authCheck.doctorUserId)
            : (await DoctorFavouriteDoctor.getFavouriteDoctorsForDoctor(authCheck.doctorUserId)).map((id) => ({
                id: `dfd_${authCheck.doctorUserId}_${id}`,
                owner_doctor_user_id: authCheck.doctorUserId,
                favourite_doctor_id: id,
                created_at: new Date().toISOString(),
            }));
        const favSet = new Set(favRecords.map((r) => r.favourite_doctor_id));
        const favRecordByDocId = new Map(favRecords.map((r) => [r.favourite_doctor_id, r]));

        const allSpecialists = await buildSafeSpecialistRecords({
            excludeDoctorIds: authCheck.ownDoctorIds,
            favouriteIdSet: favSet,
            favouriteRecordByDocId: favRecordByDocId,
        });
        let favouriteDoctors = allSpecialists.filter((d) => d.isFavourite);

        // Preserve saved order (most recently added first)
        const orderIndex = new Map(favRecords.map((r, idx) => [r.favourite_doctor_id, idx]));
        favouriteDoctors.sort((a, b) => {
            const ia = orderIndex.has(a.id) ? orderIndex.get(a.id) : (orderIndex.get(a.userId) ?? 999999);
            const ib = orderIndex.has(b.id) ? orderIndex.get(b.id) : (orderIndex.get(b.userId) ?? 999999);
            return ia - ib;
        });

        // Optional server-side filtering & pagination
        const qSearch = String(req.query?.search || req.query?.q || '').trim().toLowerCase();
        const qSpecialty = String(req.query?.specialty || req.query?.specialization || '').trim().toLowerCase();
        const qCity = String(req.query?.city || '').trim().toLowerCase();
        const qClinic = String(req.query?.clinic || '').trim().toLowerCase();
        const qMode = String(req.query?.consultationMode || req.query?.mode || '').trim().toLowerCase();

        if (qSearch) {
            favouriteDoctors = favouriteDoctors.filter((d) =>
                matchesDoctorSearchQuery(d, qSearch, { minPhoneDigits: 3 })
            );
        }
        if (qSpecialty && qSpecialty !== 'all') {
            favouriteDoctors = favouriteDoctors.filter((d) =>
                String(d.specialty || '').toLowerCase().includes(qSpecialty)
            );
        }
        if (qCity && qCity !== 'all') {
            favouriteDoctors = favouriteDoctors.filter((d) =>
                String(d.city || '').toLowerCase().includes(qCity)
            );
        }
        if (qClinic && qClinic !== 'all') {
            favouriteDoctors = favouriteDoctors.filter((d) =>
                String(d.clinicName || '').toLowerCase().includes(qClinic)
            );
        }
        if (qMode && qMode !== 'all') {
            if (qMode === 'online') {
                favouriteDoctors = favouriteDoctors.filter((d) => d.onlineConsultationEnabled);
            } else if (qMode === 'in-person' || qMode === 'in_person' || qMode === 'offline' || qMode === 'clinic') {
                favouriteDoctors = favouriteDoctors.filter((d) => d.inPersonConsultationEnabled);
            }
        }

        const totalCount = favouriteDoctors.length;
        const parsedLimit = req.query?.limit !== undefined ? parseInt(String(req.query.limit), 10) : NaN;
        const parsedOffset = req.query?.offset !== undefined ? parseInt(String(req.query.offset), 10) : 0;
        const safeOffset = Number.isFinite(parsedOffset) && parsedOffset > 0 ? parsedOffset : 0;
        const pagedDoctors = Number.isFinite(parsedLimit) && parsedLimit > 0
            ? favouriteDoctors.slice(safeOffset, safeOffset + parsedLimit)
            : (safeOffset > 0 ? favouriteDoctors.slice(safeOffset) : favouriteDoctors);

        const activeDocIdSet = new Set(favouriteDoctors.flatMap((d) => [d.id, d.userId].filter(Boolean)));
        const activeRecords = favRecords.filter((r) => activeDocIdSet.has(r.favourite_doctor_id));
        const activeFavIds = favouriteDoctors.map((d) => d.id);

        return res.json({
            success: true,
            doctorUserId: authCheck.doctorUserId,
            totalCount,
            count: pagedDoctors.length,
            favourites: activeRecords,
            doctorIds: activeFavIds,
            doctors: pagedDoctors
        });
    } catch (err) {
        console.error('Get Doctor Favourite Doctors Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to fetch favourite doctors.' });
    }
};

// 7h. DOCTOR: ADD SPECIALIST TO OWN FAVOURITE DOCTORS (Deduplicated, blocks self-favourite)
exports.addDoctorFavouriteDoctor = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedDoctorForReferrals(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const targetDoctorId = String(
            req.body?.targetDoctorId || req.body?.favouriteDoctorId || req.body?.doctorId || ''
        ).trim();
        if (!targetDoctorId) {
            return res.status(400).json({ success: false, message: 'doctorId is required.' });
        }

        if (authCheck.ownDoctorIds.has(targetDoctorId)) {
            return res.status(400).json({
                success: false,
                message: 'You cannot add yourself to your Favourite Doctors list.'
            });
        }

        // Verify target specialist exists, is NOT deleted, is Admin-approved, and is active/available
        let targetDoc = await Dentist.findById(targetDoctorId).catch(() => null);
        if (!targetDoc) {
            targetDoc = await Dentist.findOne({ user_id: targetDoctorId }).catch(() => null);
        }
        const userLookup = await loadUserLookupMap();
        if (!targetDoc || isDoctorRowDeletedWithUsers(targetDoc, userLookup)) {
            return res.status(400).json({
                success: false,
                code: 'DOCTOR_ACCOUNT_DELETED',
                message: 'Selected specialist doctor account has been deleted and cannot be added to favourites.'
            });
        }
        if (!isDoctorPubliclyApproved(targetDoc)) {
            return res.status(400).json({
                success: false,
                code: 'DOCTOR_NOT_APPROVED',
                message: 'Only active, verified doctors can be added to Favourite Doctors.'
            });
        }
        if (!isDoctorRecordAvailable(targetDoc)) {
            return res.status(400).json({
                success: false,
                code: 'DOCTOR_INACTIVE',
                message: 'Inactive or unavailable doctors cannot be added to Favourite Doctors.'
            });
        }
        const canonicalTargetId = String(targetDoc.id || targetDoctorId).trim();

        const { DoctorFavouriteDoctor } = require('../models/Schemas');
        const result = await DoctorFavouriteDoctor.addFavouriteDoctorForDoctor(
            authCheck.doctorUserId,
            canonicalTargetId
        );
        if (!result.success) {
            return res.status(400).json({ success: false, message: result.message || 'Unable to add favourite doctor.' });
        }

        const favRecords = typeof DoctorFavouriteDoctor.getFavouriteRecordsForDoctor === 'function'
            ? await DoctorFavouriteDoctor.getFavouriteRecordsForDoctor(authCheck.doctorUserId)
            : [];
        const favIds = favRecords.length > 0
            ? favRecords.map((r) => r.favourite_doctor_id)
            : await DoctorFavouriteDoctor.getFavouriteDoctorsForDoctor(authCheck.doctorUserId);
        const favSet = new Set(favIds);
        const favRecordByDocId = new Map(favRecords.map((r) => [r.favourite_doctor_id, r]));
        const allSpecialists = await buildSafeSpecialistRecords({
            excludeDoctorIds: authCheck.ownDoctorIds,
            favouriteIdSet: favSet,
            favouriteRecordByDocId: favRecordByDocId,
        });
        const favouriteDoctors = allSpecialists.filter((d) => d.isFavourite);

        return res.json({
            success: true,
            doctorUserId: authCheck.doctorUserId,
            doctorId: canonicalTargetId,
            favouriteRecord: result.data || null,
            favourites: favRecords,
            doctorIds: favouriteDoctors.map((d) => d.id),
            doctors: favouriteDoctors,
            message: 'Doctor added to My Favourite Doctors.'
        });
    } catch (err) {
        console.error('Add Doctor Favourite Doctor Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to add favourite doctor.' });
    }
};

// 7i. DOCTOR: REMOVE SPECIALIST FROM OWN FAVOURITE DOCTORS (Removes association ONLY)
exports.removeDoctorFavouriteDoctor = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedDoctorForReferrals(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const targetDoctorId = String(
            req.params?.doctorId || req.body?.targetDoctorId || req.body?.doctorId || req.query?.doctorId || ''
        ).trim();
        if (!targetDoctorId) {
            return res.status(400).json({ success: false, message: 'doctorId is required.' });
        }

        const { DoctorFavouriteDoctor } = require('../models/Schemas');
        await DoctorFavouriteDoctor.removeFavouriteDoctorForDoctor(authCheck.doctorUserId, targetDoctorId);

        const favIds = await DoctorFavouriteDoctor.getFavouriteDoctorsForDoctor(authCheck.doctorUserId);
        const favSet = new Set(favIds);
        const allSpecialists = await buildSafeSpecialistRecords({
            excludeDoctorIds: authCheck.ownDoctorIds,
            favouriteIdSet: favSet
        });
        const favouriteDoctors = allSpecialists.filter((d) => d.isFavourite);

        return res.json({
            success: true,
            doctorUserId: authCheck.doctorUserId,
            doctorId: targetDoctorId,
            doctorIds: favouriteDoctors.map((d) => d.id),
            doctors: favouriteDoctors,
            message: 'Specialist removed from Favourite Doctors.'
        });
    } catch (err) {
        console.error('Remove Doctor Favourite Doctor Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to remove favourite doctor.' });
    }
};

// 7j. DOCTOR: GET OWN FAVOURITE CLINICS (strictly scoped to authenticated doctor)
exports.getDoctorFavouriteClinics = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedDoctorForReferrals(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const requestedDoctorId = String(req.query?.doctorId || '').trim();
        if (requestedDoctorId && !authCheck.ownDoctorIds.has(requestedDoctorId)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: You can only view your own Favourite Clinics list.'
            });
        }

        const { DoctorFavouriteClinic } = require('../models/Schemas');
        const rawClinicIds = await DoctorFavouriteClinic.getFavouriteClinicsForDoctor(authCheck.doctorUserId);
        const clinicIds = await filterActiveFavouriteClinicIds(rawClinicIds);
        return res.json({
            success: true,
            doctorUserId: authCheck.doctorUserId,
            count: clinicIds.length,
            clinicIds
        });
    } catch (err) {
        console.error('Get Doctor Favourite Clinics Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to fetch favourite clinics.' });
    }
};

// 7k. DOCTOR: ADD CLINIC TO OWN FAVOURITE CLINICS (strictly scoped to authenticated doctor)
exports.addDoctorFavouriteClinic = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedDoctorForReferrals(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const clinicId = String(req.body?.clinicId || req.body?.targetClinicId || '').trim();
        if (!clinicId) {
            return res.status(400).json({ success: false, message: 'clinicId is required.' });
        }

        const activeClinicCheck = await filterActiveFavouriteClinicIds([clinicId]);
        if (activeClinicCheck.length === 0) {
            return res.status(400).json({
                success: false,
                code: 'CLINIC_ACCOUNT_DELETED',
                message: 'Selected clinic account is unavailable and cannot be added to favourites.'
            });
        }

        const { DoctorFavouriteClinic } = require('../models/Schemas');
        const result = await DoctorFavouriteClinic.addFavouriteClinicForDoctor(authCheck.doctorUserId, clinicId);
        if (!result.success) {
            return res.status(400).json({ success: false, message: result.message || 'Unable to add favourite clinic.' });
        }

        const rawClinicIds = await DoctorFavouriteClinic.getFavouriteClinicsForDoctor(authCheck.doctorUserId);
        const clinicIds = await filterActiveFavouriteClinicIds(rawClinicIds);
        return res.json({
            success: true,
            doctorUserId: authCheck.doctorUserId,
            clinicId,
            count: clinicIds.length,
            clinicIds,
            data: result.data,
            message: 'Clinic added to Favourite Clinics.'
        });
    } catch (err) {
        console.error('Add Doctor Favourite Clinic Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to add clinic to favourites.' });
    }
};

// 7l. DOCTOR: REMOVE CLINIC FROM OWN FAVOURITE CLINICS (never deletes the clinic record)
exports.removeDoctorFavouriteClinic = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedDoctorForReferrals(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const clinicId = String(req.params?.clinicId || req.body?.clinicId || req.query?.clinicId || '').trim();
        if (!clinicId) {
            return res.status(400).json({ success: false, message: 'clinicId is required.' });
        }

        const { DoctorFavouriteClinic } = require('../models/Schemas');
        await DoctorFavouriteClinic.removeFavouriteClinicForDoctor(authCheck.doctorUserId, clinicId);
        const rawClinicIds = await DoctorFavouriteClinic.getFavouriteClinicsForDoctor(authCheck.doctorUserId);
        const clinicIds = await filterActiveFavouriteClinicIds(rawClinicIds);
        return res.json({
            success: true,
            doctorUserId: authCheck.doctorUserId,
            clinicId,
            count: clinicIds.length,
            clinicIds,
            message: 'Clinic removed from Favourite Clinics.'
        });
    } catch (err) {
        console.error('Remove Doctor Favourite Clinic Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to remove clinic from favourites.' });
    }
};

// ─────────────────────────────────────────────────────────────────────────────
// 7m. CLINIC FAVOURITE DOCTORS & FAVOURITE CLINICS (Strictly Clinic-Scoped)
// ─────────────────────────────────────────────────────────────────────────────

async function resolveAuthorizedClinicForFavourites(req) {
    const authUser = req.user;
    const authId = String(authUser?.id || '').trim();
    if (!authId) {
        return {
            ok: false,
            status: 401,
            message: 'Authentication required to access Clinic Favourites.'
        };
    }

    const roleLower = String(authUser?.role || '').trim().toLowerCase();
    const isClinicRole = roleLower === 'clinic' || roleLower === 'clinic_admin' || roleLower === 'clinic_manager';
    if (!isClinicRole) {
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: Only authorized Clinic accounts can manage Clinic Favourites.'
        };
    }

    const ownClinicIds = new Set([authId]);
    let ownClinicRecord = null;
    try {
        ownClinicRecord = await Clinic.findOne({ user_id: authId }).catch(() => null);
        if (!ownClinicRecord) {
            ownClinicRecord = await Clinic.findById(authId).catch(() => null);
        }
        if (ownClinicRecord) {
            if (ownClinicRecord.id) ownClinicIds.add(String(ownClinicRecord.id).trim());
            if (ownClinicRecord.user_id) ownClinicIds.add(String(ownClinicRecord.user_id).trim());
        }
    } catch (_) { }

    const requestedOwner = String(
        req.query?.ownerClinicId || req.query?.clinicUserId || req.body?.ownerClinicId || ''
    ).trim();
    if (requestedOwner && !ownClinicIds.has(requestedOwner)) {
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: You can only access your own clinic\'s favourites.'
        };
    }

    return {
        ok: true,
        clinicUserId: authId,
        ownClinicRecord,
        ownClinicIds,
    };
}

// 7m-1. CLINIC: GET OWN FAVOURITE DOCTORS (strictly scoped to authenticated clinic account)
exports.getClinicFavouriteDoctors = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedClinicForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const { ClinicFavouriteDoctor } = require('../models/Schemas');
        const favRecords = typeof ClinicFavouriteDoctor.getFavouriteRecordsForClinic === 'function'
            ? await ClinicFavouriteDoctor.getFavouriteRecordsForClinic(authCheck.clinicUserId)
            : [];
        const favIds = favRecords.length > 0
            ? favRecords.map((r) => r.favourite_doctor_id)
            : await ClinicFavouriteDoctor.getFavouriteDoctorsForClinic(authCheck.clinicUserId);
        const favSet = new Set(favIds);
        const favRecordByDocId = new Map(favRecords.map((r) => [r.favourite_doctor_id, r]));

        const allSpecialists = await buildSafeSpecialistRecords({
            excludeDoctorIds: new Set(),
            favouriteIdSet: favSet,
            favouriteRecordByDocId: favRecordByDocId,
        });
        const favouriteDoctors = allSpecialists.filter((d) => d.isFavourite);

        return res.json({
            success: true,
            clinicUserId: authCheck.clinicUserId,
            count: favouriteDoctors.length,
            favourites: favRecords,
            doctorIds: favouriteDoctors.map((d) => d.id),
            doctors: favouriteDoctors,
        });
    } catch (err) {
        console.error('Get Clinic Favourite Doctors Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to fetch clinic favourite doctors.' });
    }
};

// 7m-2. CLINIC: ADD DOCTOR TO OWN FAVOURITE DOCTORS (deduplicated, permanently persisted)
exports.addClinicFavouriteDoctor = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedClinicForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const targetDoctorId = String(
            req.body?.targetDoctorId || req.body?.doctorId || req.body?.dentistId || ''
        ).trim();
        if (!targetDoctorId) {
            return res.status(400).json({ success: false, message: 'targetDoctorId is required.' });
        }

        let targetDoc = await Dentist.findById(targetDoctorId).catch(() => null);
        if (!targetDoc) {
            targetDoc = await Dentist.findOne({ user_id: targetDoctorId }).catch(() => null);
        }
        const userLookup = await loadUserLookupMap();
        if (!targetDoc || isDoctorRowDeletedWithUsers(targetDoc, userLookup)) {
            return res.status(400).json({
                success: false,
                code: 'DOCTOR_ACCOUNT_DELETED',
                message: 'Selected doctor account has been deleted and cannot be added to favourites.'
            });
        }
        if (!isDoctorPubliclyApproved(targetDoc)) {
            return res.status(400).json({
                success: false,
                code: 'DOCTOR_NOT_APPROVED',
                message: 'Only active, verified doctors can be added to Favourite Doctors.'
            });
        }
        if (!isDoctorRecordAvailable(targetDoc)) {
            return res.status(400).json({
                success: false,
                code: 'DOCTOR_INACTIVE',
                message: 'Inactive or unavailable doctors cannot be added to Favourite Doctors.'
            });
        }
        const canonicalTargetId = String(targetDoc.id || targetDoctorId).trim();

        const { ClinicFavouriteDoctor } = require('../models/Schemas');
        const result = await ClinicFavouriteDoctor.addFavouriteDoctorForClinic(
            authCheck.clinicUserId,
            canonicalTargetId
        );
        if (!result.success) {
            return res.status(400).json({ success: false, message: result.message || 'Unable to add favourite doctor.' });
        }

        const favRecords = typeof ClinicFavouriteDoctor.getFavouriteRecordsForClinic === 'function'
            ? await ClinicFavouriteDoctor.getFavouriteRecordsForClinic(authCheck.clinicUserId)
            : [];
        const favIds = favRecords.length > 0
            ? favRecords.map((r) => r.favourite_doctor_id)
            : await ClinicFavouriteDoctor.getFavouriteDoctorsForClinic(authCheck.clinicUserId);
        const favSet = new Set(favIds);
        const favRecordByDocId = new Map(favRecords.map((r) => [r.favourite_doctor_id, r]));
        const allSpecialists = await buildSafeSpecialistRecords({
            excludeDoctorIds: new Set(),
            favouriteIdSet: favSet,
            favouriteRecordByDocId: favRecordByDocId,
        });
        const favouriteDoctors = allSpecialists.filter((d) => d.isFavourite);

        return res.json({
            success: true,
            clinicUserId: authCheck.clinicUserId,
            doctorId: canonicalTargetId,
            favouriteRecord: result.data || null,
            favourites: favRecords,
            count: favouriteDoctors.length,
            doctorIds: favouriteDoctors.map((d) => d.id),
            doctors: favouriteDoctors,
            message: 'Doctor added to Favourite Doctors.'
        });
    } catch (err) {
        console.error('Add Clinic Favourite Doctor Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to add doctor to favourites.' });
    }
};

// 7m-3. CLINIC: REMOVE DOCTOR FROM OWN FAVOURITE DOCTORS (removes association ONLY)
exports.removeClinicFavouriteDoctor = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedClinicForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const targetDoctorId = String(
            req.params?.doctorId || req.body?.targetDoctorId || req.body?.doctorId || req.query?.doctorId || ''
        ).trim();
        if (!targetDoctorId) {
            return res.status(400).json({ success: false, message: 'doctorId is required.' });
        }

        const { ClinicFavouriteDoctor } = require('../models/Schemas');
        await ClinicFavouriteDoctor.removeFavouriteDoctorForClinic(authCheck.clinicUserId, targetDoctorId);

        const favIds = await ClinicFavouriteDoctor.getFavouriteDoctorsForClinic(authCheck.clinicUserId);
        const favSet = new Set(favIds);
        const allSpecialists = await buildSafeSpecialistRecords({
            excludeDoctorIds: new Set(),
            favouriteIdSet: favSet,
        });
        const favouriteDoctors = allSpecialists.filter((d) => d.isFavourite);

        return res.json({
            success: true,
            clinicUserId: authCheck.clinicUserId,
            doctorId: targetDoctorId,
            count: favouriteDoctors.length,
            doctorIds: favouriteDoctors.map((d) => d.id),
            doctors: favouriteDoctors,
            message: 'Doctor removed from Favourite Doctors.'
        });
    } catch (err) {
        console.error('Remove Clinic Favourite Doctor Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to remove doctor from favourites.' });
    }
};

// 7m-4. CLINIC: GET OWN FAVOURITE CLINICS (strictly scoped to authenticated clinic account)
exports.getClinicFavouriteClinics = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedClinicForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const requestedClinicId = String(req.query?.clinicId || '').trim();
        if (requestedClinicId && !authCheck.ownClinicIds.has(requestedClinicId)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: You can only view your own Favourite Clinics list.'
            });
        }

        const { ClinicFavouriteClinic } = require('../models/Schemas');
        const rawClinicIds = await ClinicFavouriteClinic.getFavouriteClinicsForClinic(authCheck.clinicUserId);
        const filteredIds = (await filterActiveFavouriteClinicIds(rawClinicIds))
            .filter((id) => !authCheck.ownClinicIds.has(String(id || '').trim()));

        return res.json({
            success: true,
            clinicUserId: authCheck.clinicUserId,
            count: filteredIds.length,
            clinicIds: filteredIds,
        });
    } catch (err) {
        console.error('Get Clinic Favourite Clinics Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to fetch clinic favourite clinics.' });
    }
};

// 7m-5. CLINIC: ADD ANOTHER CLINIC TO OWN FAVOURITE CLINICS (deduplicated, permanently persisted)
exports.addClinicFavouriteClinic = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedClinicForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const targetClinicId = String(req.body?.clinicId || req.body?.targetClinicId || '').trim();
        if (!targetClinicId) {
            return res.status(400).json({ success: false, message: 'clinicId is required.' });
        }

        if (authCheck.ownClinicIds.has(targetClinicId)) {
            return res.status(400).json({
                success: false,
                code: 'CANNOT_FAVOURITE_OWN_CLINIC',
                message: 'You cannot add your own clinic to Favourite Clinics.'
            });
        }

        const activeClinicCheck = await filterActiveFavouriteClinicIds([targetClinicId]);
        if (activeClinicCheck.length === 0) {
            return res.status(400).json({
                success: false,
                code: 'CLINIC_ACCOUNT_DELETED',
                message: 'Selected clinic account is unavailable and cannot be added to favourites.'
            });
        }

        const { ClinicFavouriteClinic } = require('../models/Schemas');
        const result = await ClinicFavouriteClinic.addFavouriteClinicForClinic(
            authCheck.clinicUserId,
            targetClinicId
        );
        if (!result.success) {
            return res.status(400).json({ success: false, message: result.message || 'Unable to add favourite clinic.' });
        }

        const rawClinicIds = await ClinicFavouriteClinic.getFavouriteClinicsForClinic(authCheck.clinicUserId);
        const clinicIds = (await filterActiveFavouriteClinicIds(rawClinicIds))
            .filter((id) => !authCheck.ownClinicIds.has(String(id || '').trim()));

        return res.json({
            success: true,
            clinicUserId: authCheck.clinicUserId,
            clinicId: targetClinicId,
            count: clinicIds.length,
            clinicIds,
            data: result.data,
            message: 'Clinic added to Favourite Clinics.'
        });
    } catch (err) {
        console.error('Add Clinic Favourite Clinic Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to add clinic to favourites.' });
    }
};

// 7m-6. CLINIC: REMOVE CLINIC FROM OWN FAVOURITE CLINICS (removes association ONLY)
exports.removeClinicFavouriteClinic = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedClinicForFavourites(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const targetClinicId = String(req.params?.clinicId || req.body?.clinicId || req.query?.clinicId || '').trim();
        if (!targetClinicId) {
            return res.status(400).json({ success: false, message: 'clinicId is required.' });
        }

        const { ClinicFavouriteClinic } = require('../models/Schemas');
        await ClinicFavouriteClinic.removeFavouriteClinicForClinic(authCheck.clinicUserId, targetClinicId);
        const rawClinicIds = await ClinicFavouriteClinic.getFavouriteClinicsForClinic(authCheck.clinicUserId);
        const clinicIds = (await filterActiveFavouriteClinicIds(rawClinicIds))
            .filter((id) => !authCheck.ownClinicIds.has(String(id || '').trim()));

        return res.json({
            success: true,
            clinicUserId: authCheck.clinicUserId,
            clinicId: targetClinicId,
            count: clinicIds.length,
            clinicIds,
            message: 'Clinic removed from Favourite Clinics.'
        });
    } catch (err) {
        console.error('Remove Clinic Favourite Clinic Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to remove clinic from favourites.' });
    }
};

// 8. DELETE DENTIST (PERMANENT REMOVAL)
exports.deleteDentist = async (req, res) => {
    const { id } = req.params;
    try {
        if (!id || !String(id).trim()) {
            return res.status(400).json({ success: false, message: 'Doctor ID is required.' });
        }
        const cleanId = String(id).trim();
        const callerId = String(req.user?.id || '').trim();
        const callerRoleLower = String(req.user?.role || '').trim().toLowerCase();
        const isMainAdminCaller = callerRoleLower === 'admin' || callerRoleLower === 'primaryadmin' || callerRoleLower === 'superadmin' || callerRoleLower === 'super_admin';

        if (!callerId) {
            return res.status(401).json({ success: false, message: 'Authentication required to delete a doctor account.' });
        }

        const { supabaseAdmin } = require('../config/supabase');
        const { purgeAccountCompletely } = require('../utils/accountPurgeHelper');

        // Verify authorization: either Main Admin OR the authenticated doctor deleting their own account
        let matchedDentist = null;
        if (UUID_LIKE_RE.test(cleanId)) {
            try {
                const { data: dData } = await supabaseAdmin
                    .from('dentists')
                    .select('id, user_id')
                    .or(`id.eq.${cleanId},user_id.eq.${cleanId}`)
                    .maybeSingle();
                matchedDentist = dData || null;
            } catch (_) { }
        }

        const isSelfDoctor = callerId === cleanId ||
            (matchedDentist && (callerId === String(matchedDentist.user_id || '').trim() || callerId === String(matchedDentist.id || '').trim()));

        if (!isMainAdminCaller && !isSelfDoctor) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only the Primary Admin or the doctor account owner can delete this account.'
            });
        }

        await purgeAccountCompletely(supabaseAdmin, {
            dentistId: matchedDentist?.id || cleanId,
            userId: matchedDentist?.user_id || (isSelfDoctor ? callerId : cleanId),
            roleHint: 'Doctor'
        });

        res.json({ success: true, deleted: true, message: 'Doctor account and all associated records permanently deleted.' });
    } catch (err) {
        console.error('Delete Dentist Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to delete doctor.' });
    }
};

// 8b. MAIN ADMIN: ACTIVATE / DEACTIVATE / SUSPEND DOCTOR ACCOUNT
// Never modifies or bypasses `dentists.verification_status` (Certificate Verification remains strict).
exports.updateDoctorAccountStatus = async (req, res) => {
    try {
        const { id } = req.params;
        const cleanId = String(id || '').trim();
        if (!cleanId) {
            return res.status(400).json({ success: false, message: 'Doctor ID is required.' });
        }

        const rawStatus = String(req.body?.status || '').trim().toUpperCase();
        const normalizedStatus = (rawStatus === 'INACTIVE' || rawStatus === 'DISABLED')
            ? 'DEACTIVATED'
            : rawStatus;
        if (!['ACTIVE', 'DEACTIVATED', 'SUSPENDED'].includes(normalizedStatus)) {
            return res.status(400).json({
                success: false,
                code: 'INVALID_ACCOUNT_STATUS',
                message: 'Invalid doctor status. Allowed values: ACTIVE, DEACTIVATED, SUSPENDED.'
            });
        }

        let dentist = await Dentist.findById(cleanId).catch(() => null);
        if (!dentist) {
            dentist = await Dentist.findOne({ $or: [{ id: cleanId }, { user_id: cleanId }, { _id: cleanId }] }).catch(() => null);
        }
        if (!dentist) {
            return res.status(404).json({ success: false, code: 'DOCTOR_NOT_FOUND', message: 'Doctor record not found.' });
        }
        if (isRecordDeleted(dentist)) {
            return res.status(409).json({ success: false, code: 'DOCTOR_DELETED', message: 'Deleted doctor accounts cannot be modified.' });
        }

        const { User, Notification, AuditLog } = require('../models/Schemas');
        const userId = String(dentist.user_id || dentist.id || '').trim();
        let targetUser = userId ? await User.findById(userId).catch(() => null) : null;
        if (targetUser && isRecordDeleted(targetUser)) {
            return res.status(409).json({ success: false, code: 'DOCTOR_DELETED', message: 'Deleted doctor accounts cannot be modified.' });
        }

        const prevUserStatus = String(targetUser?.status || 'ACTIVE').trim().toUpperCase();
        if (targetUser) {
            const userPatch = {
                status: normalizedStatus,
                ...(normalizedStatus !== 'ACTIVE' ? { refresh_tokens: [] } : {}),
            };
            targetUser = await User.findByIdAndUpdate(targetUser.id, userPatch);
        }

        const nextAvailability = normalizedStatus === 'ACTIVE' ? 'Available' : 'Unavailable';
        const updatedDentist = await Dentist.findByIdAndUpdate(dentist.id, {
            availability_status: nextAvailability,
            is_available: normalizedStatus === 'ACTIVE',
        }).catch(() => dentist);

        const reason = String(req.body?.reason || '').trim();
        if (userId) {
            await Notification.create({
                recipient_role: 'Dentist',
                recipient_id: userId,
                title: normalizedStatus === 'ACTIVE'
                    ? '✅ Doctor Account Activated'
                    : (normalizedStatus === 'SUSPENDED' ? '⛔ Doctor Account Suspended' : '⏸️ Doctor Account Deactivated'),
                message: normalizedStatus === 'ACTIVE'
                    ? 'Your GS Health doctor account has been reactivated by Main Admin.'
                    : `Your GS Health doctor account has been marked ${normalizedStatus}${reason ? `: ${reason}` : '.'}`,
                type: 'account_status_updated',
            }).catch(() => null);
        }

        try {
            if (AuditLog && typeof AuditLog.create === 'function') {
                await AuditLog.create({
                    user_id: req.user?.id || null,
                    user_email: req.user?.email || null,
                    user_role: req.user?.role || 'ADMIN',
                    action: 'DOCTOR_ACCOUNT_STATUS_UPDATED',
                    target_resource: dentist.id,
                    details: {
                        targetType: 'doctor',
                        userId,
                        previousStatus: prevUserStatus,
                        newStatus: normalizedStatus,
                        reason,
                    },
                });
            }
        } catch (_) { }

        return res.status(200).json({
            success: true,
            status: normalizedStatus,
            accountStatus: normalizedStatus,
            doctorId: dentist.id,
            userId,
            verificationStatus: dentist.verification_status || updatedDentist?.verification_status || 'PENDING_VERIFICATION',
            message: `Doctor account status updated to ${normalizedStatus}.`,
        });
    } catch (err) {
        console.error('Update Doctor Account Status Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to update doctor account status.' });
    }
};

// 9. UPDATE DOCTOR PROFESSIONAL PROFILE (Specialty, Qualification, Experience, Clinic, Location, Availability)
exports.updateDoctorProfile = async (req, res) => {
    if (!ensureClinicOrDoctorMutationAuth(req, res)) return;
    if (!isAdminVerifier(req) && hasVerificationStatusTamperingAttempt(req.body)) {
        return res.status(403).json({
            success: false,
            code: 'VERIFICATION_STATUS_FORBIDDEN',
            message: 'Access denied. Only authorized Admin users can modify doctor verification status.'
        });
    }
    const { id } = req.params;
    const {
        name,
        email,
        clearEmail,
        specialty,
        speciality,
        specialtyId,
        specialty_id,
        specialtyName,
        medicalSpecialty,
        department,
        qualification,
        qualifications,
        experienceYears,
        experience_years,
        licenseNumber,
        license_number,
        clinicName,
        clinic_name,
        clinicAddress,
        clinic_address,
        consultationFee,
        consultation_fee,
        bio,
        city,
        pincode,
        state,
        latitude,
        longitude,
        placeId,
        place_id,
        mapsUrl,
        maps_url,
        clearLocation,
        status,
        availability_status,
        languages,
        languagesKnown,
        phone,
        personalPhone,
        personal_phone,
        personalPhoneCountryCode,
        personal_phone_country_code,
        clinicPhone,
        clinic_phone,
        clinicPhoneCountryCode,
        clinic_phone_country_code,
        useSameContactNumber,
        use_same_contact_number,
        profilePhoto,
        removeProfilePhoto,
        onlineConsultationEnabled,
        online_consultation_enabled,
        supportsOnlineConsultation,
        inPersonConsultationEnabled,
        in_person_consultation_enabled,
        supportsInPersonConsultation,
        consultationMode
    } = req.body;
    try {
        if (!id) {
            return res.status(400).json({ success: false, message: 'Doctor ID is required.' });
        }

        // Strict RBAC & ownership check: prevent cross-doctor/cross-clinic profile hijacking
        const callerIdStr = String(req.user?.id || '').trim();
        const callerRoleStr = String(req.user?.role || '').trim().toLowerCase();
        const existingTargetDoc = await Dentist.findById(id).catch(() => null)
            || await Dentist.findOne({ user_id: id }).catch(() => null);
        const adminEditAuth = await authorizeClinicOrDoctorAdminAction(req, {
            requiredPermissions: ['DENTIST_EDIT', 'DENTIST_MANAGE'],
            targetEntity: existingTargetDoc
        });
        const isMainAdminProfileEditor = Boolean(adminEditAuth.isMainAdmin && adminEditAuth.allowed);
        const isAdminProfileEditor = Boolean(adminEditAuth.allowed);
        const isDoctorCaller = callerRoleStr === 'doctor' || callerRoleStr === 'dentist';
        const isClinicCaller = callerRoleStr === 'clinic' || callerRoleStr === 'clinic_admin' || callerRoleStr.includes('clinic');
        if (adminEditAuth.isSubAdmin && !adminEditAuth.allowed) {
            return res.status(adminEditAuth.status || 403).json({
                success: false,
                code: adminEditAuth.code || 'FORBIDDEN_DOCTOR_PROFILE_UPDATE',
                message: adminEditAuth.message || 'Forbidden: You are not authorized to update this doctor profile.'
            });
        }
        if (!isAdminProfileEditor && req.user) {
            if (isDoctorCaller) {
                const targetIds = new Set([
                    String(id).trim(),
                    String(existingTargetDoc?.id || '').trim(),
                    String(existingTargetDoc?.user_id || '').trim(),
                ].filter(Boolean));
                if (!callerIdStr || !targetIds.has(callerIdStr)) {
                    return res.status(403).json({
                        success: false,
                        code: 'FORBIDDEN_DOCTOR_PROFILE_UPDATE',
                        message: 'Forbidden: You can only update your own doctor profile.'
                    });
                }
            } else if (isClinicCaller) {
                const scope = await resolveStrictClinicScope(callerIdStr);
                const docClinicId = String(existingTargetDoc?.clinic_id || '').trim();
                const docIds = [
                    String(id).trim(),
                    String(existingTargetDoc?.id || '').trim(),
                    String(existingTargetDoc?.user_id || '').trim(),
                ].filter(Boolean);
                const affiliated = Boolean(
                    scope && (
                        (docClinicId && scope.allClinicIds.has(docClinicId)) ||
                        docIds.some((did) => scope.doctorIds.has(did))
                    )
                );
                if (!affiliated) {
                    return res.status(403).json({
                        success: false,
                        code: 'FORBIDDEN_DOCTOR_PROFILE_UPDATE',
                        message: 'Forbidden: You can only update profiles for doctors affiliated with your clinic.'
                    });
                }
            } else {
                return res.status(403).json({
                    success: false,
                    code: 'FORBIDDEN_DOCTOR_PROFILE_UPDATE',
                    message: 'Forbidden: You are not authorized to update doctor profiles.'
                });
            }
        }

        const { User, DoctorAvailability } = require('../models/Schemas');
        const { _resolveAndUploadProfilePhoto } = require('./authController');
        const { validateCoordinates } = require('../utils/doctorClinicLocationHelper');

        const parseBoolOpt = (v) => {
            if (typeof v === 'boolean') return v;
            if (typeof v === 'number') return v !== 0;
            if (typeof v === 'string') {
                const s = v.trim().toLowerCase();
                if (s === 'true' || s === '1' || s === 'yes' || s === 'on') return true;
                if (s === 'false' || s === '0' || s === 'no' || s === 'off') return false;
            }
            return undefined;
        };
        let requestedOnlineFlag = parseBoolOpt(
            onlineConsultationEnabled ?? online_consultation_enabled ?? supportsOnlineConsultation
        );
        let requestedInPersonFlag = parseBoolOpt(
            inPersonConsultationEnabled ?? in_person_consultation_enabled ?? supportsInPersonConsultation
        );
        if (consultationMode && typeof consultationMode === 'string') {
            const cm = consultationMode.trim().toLowerCase();
            if (cm === 'both' || cm === 'hybrid') {
                if (requestedOnlineFlag === undefined) requestedOnlineFlag = true;
                if (requestedInPersonFlag === undefined) requestedInPersonFlag = true;
            } else if (cm === 'online' || cm === 'online only' || cm === 'online_only') {
                if (requestedOnlineFlag === undefined) requestedOnlineFlag = true;
                if (requestedInPersonFlag === undefined) requestedInPersonFlag = false;
            } else if (cm === 'offline' || cm === 'in-person' || cm === 'in_person' || cm === 'offline only' || cm === 'in-person only') {
                if (requestedOnlineFlag === undefined) requestedOnlineFlag = false;
                if (requestedInPersonFlag === undefined) requestedInPersonFlag = true;
            }
        }
        if (requestedOnlineFlag !== undefined || requestedInPersonFlag !== undefined) {
            const existingDocForMode = await Dentist.findById(id).catch(() => null);
            const currentModes = resolveDoctorConsultationModes(existingDocForMode || {});
            const nextOnline = requestedOnlineFlag !== undefined ? requestedOnlineFlag : currentModes.onlineConsultationEnabled;
            const nextInPerson = requestedInPersonFlag !== undefined ? requestedInPersonFlag : currentModes.inPersonConsultationEnabled;
            if (!nextOnline && !nextInPerson) {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_CONSULTATION_MODES',
                    message: 'At least one consultation mode (Online Consultation or In-Person Clinic Consultation) must be enabled.'
                });
            }
            requestedOnlineFlag = nextOnline;
            requestedInPersonFlag = nextInPerson;
        }

        const cleanPincode = pincode !== undefined && pincode !== null ? String(pincode).trim() : undefined;
        if (cleanPincode !== undefined && cleanPincode.length > 0 && !/^\d{6}$/.test(cleanPincode)) {
            return res.status(400).json({ success: false, message: 'Please enter a valid 6-digit pincode.' });
        }

        const coordValidation = validateCoordinates(latitude, longitude, clearLocation === true);
        if (!coordValidation.ok) {
            return res.status(400).json({ success: false, message: coordValidation.message });
        }

        const hasExplicitPhotoField = Object.prototype.hasOwnProperty.call(req.body || {}, 'profilePhoto');
        const shouldRemovePhoto = removeProfilePhoto === true ||
            (hasExplicitPhotoField && (profilePhoto === null || String(profilePhoto).trim() === '' || String(profilePhoto).trim().toLowerCase() === 'null'));

        let uploadedPhotoUrl;
        if (shouldRemovePhoto) {
            uploadedPhotoUrl = null;
        } else if (hasExplicitPhotoField && profilePhoto) {
            const photoResolution = await _resolveAndUploadProfilePhoto(profilePhoto, { roleFolder: 'doctors' });
            if (!photoResolution.ok) {
                return res.status(photoResolution.status || 400).json({
                    success: false,
                    code: photoResolution.code || 'PROFILE_IMAGE_UPLOAD_FAILED',
                    message: photoResolution.message || 'Failed to upload profile image.'
                });
            }
            uploadedPhotoUrl = photoResolution.photoUrl;
        }

        const normalizedLanguages = (languages !== undefined || languagesKnown !== undefined)
            ? normalizeLanguagesList(languages ?? languagesKnown)
            : null;
        const requestedSpec = (specialty || speciality || specialtyName || medicalSpecialty || '').toString().trim();
        const requestedSpecId = (specialtyId || specialty_id || '').toString().trim() || undefined;
        const incomingClinicName = clinicName !== undefined ? clinicName : clinic_name;
        const incomingClinicAddress = clinicAddress !== undefined ? clinicAddress : clinic_address;
        const cleanClinicName = incomingClinicName !== undefined && incomingClinicName !== null
            ? String(incomingClinicName).trim()
            : undefined;
        const cleanClinicAddress = incomingClinicAddress !== undefined && incomingClinicAddress !== null
            ? String(incomingClinicAddress).trim()
            : undefined;
        const cleanState = state !== undefined && state !== null ? String(state).trim() : undefined;
        const cleanCity = city !== undefined && city !== null ? String(city).trim() : undefined;

        let clinicId = undefined;
        if (cleanClinicName && cleanClinicName.length > 0) {
            let clinic = await Clinic.findOne({ clinic_name: cleanClinicName });
            const composedLoc = cleanClinicAddress && cleanClinicAddress.length > 0
                ? cleanClinicAddress
                : (cleanCity ? `${cleanCity}${cleanPincode ? ' - ' + cleanPincode : ''}` : 'GS HEALTH Medical Center');
            if (!clinic) {
                clinic = await Clinic.create({
                    clinic_name: cleanClinicName,
                    location: composedLoc,
                    latitude: coordValidation.hasUpdate ? coordValidation.latitude : null,
                    longitude: coordValidation.hasUpdate ? coordValidation.longitude : null,
                    verified: isMainAdminProfileEditor,
                    verification_status: isMainAdminProfileEditor ? VERIFICATION_STATUS.APPROVED : VERIFICATION_STATUS.PENDING,
                    services: [requestedSpec || 'General Medicine']
                });
            } else if (isAdminProfileEditor || (clinic.user_id && String(clinic.user_id).trim() === callerIdStr)) {
                const clinicPatch = {};
                if (cleanClinicAddress && cleanClinicAddress.length > 0) {
                    clinicPatch.location = cleanClinicAddress;
                }
                if (coordValidation.hasUpdate && coordValidation.latitude !== null && coordValidation.longitude !== null) {
                    clinicPatch.latitude = coordValidation.latitude;
                    clinicPatch.longitude = coordValidation.longitude;
                }
                if (Object.keys(clinicPatch).length > 0) {
                    await Clinic.findByIdAndUpdate(clinic.id, clinicPatch);
                }
            }
            if (clinic && clinic.id) clinicId = clinic.id;
        }

        const dentistUpdatePayload = {
            ...(requestedSpec ? { speciality: requestedSpec } : {}),
            ...(requestedSpecId ? { specialty_id: requestedSpecId } : {}),
            ...(department ? { department } : {}),
            ...(qualification || qualifications ? { qualifications: qualification || qualifications } : {}),
            ...(experienceYears !== undefined || experience_years !== undefined ? { experience_years: experienceYears ?? experience_years } : {}),
            ...(licenseNumber || license_number ? { license_number: licenseNumber || license_number } : {}),
            ...(consultationFee !== undefined || consultation_fee !== undefined ? { consultation_fee: consultationFee ?? consultation_fee } : {}),
            ...(bio !== undefined ? { bio } : {}),
            ...(status || availability_status ? { availability_status: status || availability_status } : {}),
            ...(clinicId !== undefined ? { clinic_id: clinicId } : {}),
            ...(cleanClinicName !== undefined ? { clinic_name: cleanClinicName } : {}),
            ...(cleanClinicAddress !== undefined ? { clinic_address: cleanClinicAddress } : {}),
            ...(cleanState !== undefined ? { state: cleanState } : {}),
            ...(cleanPincode !== undefined ? { pincode: cleanPincode } : {}),
            ...(coordValidation.hasUpdate ? { latitude: coordValidation.latitude, longitude: coordValidation.longitude } : {}),
            ...(cleanCity !== undefined ? { city: cleanCity } : {}),
            ...(normalizedLanguages && normalizedLanguages.length > 0 ? { languages: normalizedLanguages } : {}),
            ...(requestedOnlineFlag !== undefined ? { online_consultation_enabled: requestedOnlineFlag } : {}),
            ...(requestedInPersonFlag !== undefined ? { in_person_consultation_enabled: requestedInPersonFlag } : {})
        };

        const updatedDentist = await Dentist.findByIdAndUpdate(id, dentistUpdatePayload);

        const targetUserId = updatedDentist?.user_id || id;
        let existingUserMeta = {};
        let existingUserRow = null;
        try {
            existingUserRow = await User.findById(targetUserId).catch(() => null);
            if (existingUserRow?.device_token && typeof existingUserRow.device_token === 'string' && existingUserRow.device_token.trim().startsWith('{')) {
                existingUserMeta = JSON.parse(existingUserRow.device_token);
            }
        } catch (_) { }
        const metaPatch = { ...existingUserMeta };
        if (cleanClinicName !== undefined) metaPatch.clinicName = cleanClinicName;
        if (cleanClinicAddress !== undefined) metaPatch.clinicAddress = cleanClinicAddress;
        if (cleanState !== undefined) metaPatch.state = cleanState;
        if (cleanPincode !== undefined) metaPatch.pincode = cleanPincode;
        if (coordValidation.hasUpdate) {
            metaPatch.latitude = coordValidation.latitude;
            metaPatch.longitude = coordValidation.longitude;
        }
        const resolvedDentistPlaceId = placeId !== undefined ? String(placeId || '').trim() : (place_id !== undefined ? String(place_id || '').trim() : undefined);
        const resolvedDentistMapsUrl = mapsUrl !== undefined ? String(mapsUrl || '').trim() : (maps_url !== undefined ? String(maps_url || '').trim() : undefined);
        if (clearLocation === true) {
            metaPatch.placeId = '';
            metaPatch.place_id = '';
            metaPatch.mapsUrl = '';
            metaPatch.maps_url = '';
        } else {
            if (resolvedDentistPlaceId !== undefined) {
                metaPatch.placeId = resolvedDentistPlaceId;
                metaPatch.place_id = resolvedDentistPlaceId;
            }
            if (resolvedDentistMapsUrl !== undefined) {
                metaPatch.mapsUrl = resolvedDentistMapsUrl;
                metaPatch.maps_url = resolvedDentistMapsUrl;
            }
        }
        if (requestedOnlineFlag !== undefined) {
            metaPatch.onlineConsultationEnabled = requestedOnlineFlag;
            metaPatch.online_consultation_enabled = requestedOnlineFlag;
        }
        if (requestedInPersonFlag !== undefined) {
            metaPatch.inPersonConsultationEnabled = requestedInPersonFlag;
            metaPatch.in_person_consultation_enabled = requestedInPersonFlag;
        }

        // Separate Personal & Clinic Contact Number update (strictly preserving login/OTP users.phone!)
        const hasPersonalPhoneUpdate =
            personalPhone !== undefined ||
            personal_phone !== undefined ||
            personalPhoneCountryCode !== undefined ||
            personal_phone_country_code !== undefined;
        const hasClinicPhoneUpdate =
            clinicPhone !== undefined ||
            clinic_phone !== undefined ||
            clinicPhoneCountryCode !== undefined ||
            clinic_phone_country_code !== undefined;
        const hasSameFlagUpdate =
            useSameContactNumber !== undefined || use_same_contact_number !== undefined;
        const hasContactFieldsUpdate = hasPersonalPhoneUpdate || hasClinicPhoneUpdate || hasSameFlagUpdate;

        if (hasContactFieldsUpdate) {
            const existingContacts = extractDoctorContactInfo({
                users: { phone: existingUserRow?.phone || '', device_token: JSON.stringify(existingUserMeta) }
            });
            const nextSameFlag = hasSameFlagUpdate
                ? (useSameContactNumber === true || use_same_contact_number === true ||
                    String(useSameContactNumber ?? use_same_contact_number ?? '').trim().toLowerCase() === 'true')
                : existingContacts.useSameContactNumber;

            const targetPersonalRaw = (personalPhone !== undefined || personal_phone !== undefined)
                ? (personalPhone ?? personal_phone ?? '')
                : existingContacts.personalPhone;
            const targetPersonalCc = (personalPhoneCountryCode !== undefined || personal_phone_country_code !== undefined)
                ? (personalPhoneCountryCode ?? personal_phone_country_code ?? '+91')
                : existingContacts.personalPhoneCountryCode;
            const personalCheck = validateContactPhone(targetPersonalRaw, targetPersonalCc, {
                required: Boolean(targetPersonalRaw),
                fieldLabel: 'Personal Contact Number',
            });
            if (!personalCheck.ok) {
                return res.status(400).json({
                    success: false,
                    code: 'INVALID_PERSONAL_PHONE',
                    message: personalCheck.message,
                });
            }

            const targetClinicRaw = nextSameFlag
                ? personalCheck.number
                : ((clinicPhone !== undefined || clinic_phone !== undefined)
                    ? (clinicPhone ?? clinic_phone ?? '')
                    : existingContacts.clinicPhone);
            const targetClinicCc = nextSameFlag
                ? personalCheck.countryCode
                : ((clinicPhoneCountryCode !== undefined || clinic_phone_country_code !== undefined)
                    ? (clinicPhoneCountryCode ?? clinic_phone_country_code ?? '+91')
                    : existingContacts.clinicPhoneCountryCode);
            const clinicCheck = validateContactPhone(targetClinicRaw, targetClinicCc, {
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

            metaPatch.doctorContacts = buildStoredDoctorContactsObject({
                personalPhone: personalCheck.number,
                personalPhoneCountryCode: personalCheck.countryCode || '+91',
                clinicPhone: clinicCheck.number,
                clinicPhoneCountryCode: clinicCheck.countryCode || '+91',
                useSameContactNumber: nextSameFlag,
            });
        }

        // Optional Email update / clear (keeps internal auth placeholder in DB when cleared so NOT NULL/UNIQUE never breaks)
        const hasEmailUpdate = email !== undefined || clearEmail === true;
        let nextDbEmail = undefined;
        let nextDisplayEmail = undefined;
        if (hasEmailUpdate) {
            const rawEmailStr = clearEmail === true ? '' : String(email ?? '').trim().toLowerCase();
            const sanitizedInputEmail = sanitizeDisplayEmail(rawEmailStr);
            if (rawEmailStr.length === 0 || sanitizedInputEmail.length === 0) {
                const loginDigits = String(existingUserRow?.phone || targetUserId || '').replace(/[^0-9]/g, '') || String(targetUserId || Date.now());
                nextDbEmail = `user_${loginDigits}@dentaguru.internal`;
                nextDisplayEmail = '';
                metaPatch.contactEmail = '';
                metaPatch.emailCleared = true;
            } else {
                if (!/^\S+@\S+\.\S+$/.test(sanitizedInputEmail)) {
                    return res.status(400).json({
                        success: false,
                        code: 'INVALID_EMAIL',
                        message: 'Please enter a valid email address.',
                    });
                }
                const existingOwner = await User.findOne({ email: sanitizedInputEmail }).catch(() => null);
                if (existingOwner && String(existingOwner.id) !== String(targetUserId)) {
                    return res.status(400).json({
                        success: false,
                        code: 'EMAIL_ALREADY_REGISTERED',
                        message: 'An account with this email already exists.',
                    });
                }
                nextDbEmail = sanitizedInputEmail;
                nextDisplayEmail = sanitizedInputEmail;
                metaPatch.contactEmail = sanitizedInputEmail;
                metaPatch.emailCleared = false;
            }
        }

        const hasMetaChanges =
            cleanClinicName !== undefined ||
            cleanClinicAddress !== undefined ||
            cleanState !== undefined ||
            cleanPincode !== undefined ||
            coordValidation.hasUpdate ||
            requestedOnlineFlag !== undefined ||
            requestedInPersonFlag !== undefined ||
            hasContactFieldsUpdate ||
            hasEmailUpdate;
        const userUpdates = {
            ...(name ? { name } : {}),
            ...(nextDbEmail !== undefined ? { email: nextDbEmail } : {}),
            // Preserve existing login/OTP phone untouched when updating separate doctor contact fields
            ...(!hasContactFieldsUpdate && phone ? { phone } : {}),
            ...(cleanCity !== undefined ? { city: cleanCity } : {}),
            ...(cleanPincode !== undefined ? { pincode: cleanPincode } : {}),
            ...(cleanState !== undefined ? { state: cleanState } : {}),
            ...(coordValidation.hasUpdate ? { latitude: coordValidation.latitude, longitude: coordValidation.longitude } : {}),
            ...(normalizedLanguages && normalizedLanguages.length > 0 ? { languages: normalizedLanguages } : {}),
            ...(uploadedPhotoUrl !== undefined ? { biometric_token: uploadedPhotoUrl } : {}),
            ...(hasMetaChanges ? { device_token: JSON.stringify(metaPatch) } : {})
        };
        const hasLinkedUserId = Boolean(updatedDentist?.user_id && String(updatedDentist.user_id).trim().length > 0);
        const hasRequiredUserFields =
            Boolean(name) ||
            hasEmailUpdate ||
            (!hasContactFieldsUpdate && Boolean(phone)) ||
            uploadedPhotoUrl !== undefined ||
            hasContactFieldsUpdate;

        if (Object.keys(userUpdates).length > 0) {
            if (!hasLinkedUserId && !existingUserRow) {
                // Legitimate unlinked legacy doctor record: allow dentists-only updates,
                // but fail truthfully if caller attempted to modify users-owned account fields.
                if (hasRequiredUserFields) {
                    return res.status(422).json({
                        success: false,
                        code: 'LINKED_USER_NOT_FOUND',
                        message: 'Doctor profile is not linked to a valid user account; required user fields could not be updated.'
                    });
                }
            } else {
                let syncedUser = null;
                try {
                    syncedUser = await User.findByIdAndUpdate(targetUserId, userUpdates);
                } catch (userSyncErr) {
                    console.error('Update Doctor Profile User Sync Error:', userSyncErr.message);
                    return res.status(500).json({
                        success: false,
                        code: 'USER_PROFILE_SYNC_FAILED',
                        message: 'Failed to synchronize doctor user profile details. Please try again.'
                    });
                }
                if (!syncedUser) {
                    return res.status(500).json({
                        success: false,
                        code: 'USER_PROFILE_SYNC_FAILED',
                        message: 'Doctor user account record was not found or could not be updated.'
                    });
                }
            }
        }
        if (requestedOnlineFlag !== undefined || requestedInPersonFlag !== undefined) {
            try {
                const targetDocId = updatedDentist?.id || id;
                const currentSched = await DoctorAvailability.getSchedule(targetDocId).catch(() => null);
                if (currentSched && currentSched.isConfigured) {
                    await DoctorAvailability.saveSchedule(targetDocId, {
                        ...currentSched,
                        ...(requestedOnlineFlag !== undefined ? { onlineEnabled: requestedOnlineFlag } : {}),
                        ...(requestedInPersonFlag !== undefined ? { inPersonEnabled: requestedInPersonFlag } : {}),
                    });
                }
            } catch (_) { }
        }

        const refreshed = await Dentist.findById(updatedDentist?.id || id) || updatedDentist;
        const includeFees = isAdminFeeViewer(req);
        const canViewPersonal = canViewDoctorPersonalPhone(req, refreshed || updatedDentist);
        const formattedDoctor = refreshed
            ? formatDentistRecord(refreshed, { includeFees, canViewPersonal })
            : (includeFees ? updatedDentist : stripFeeAndPricingFields(updatedDentist));
        if (formattedDoctor) {
            if (nextDisplayEmail !== undefined) formattedDoctor.email = nextDisplayEmail;
            if (uploadedPhotoUrl !== undefined) formattedDoctor.profilePhoto = uploadedPhotoUrl;
            if (cleanClinicName !== undefined) formattedDoctor.clinicName = cleanClinicName;
            if (cleanClinicAddress !== undefined) formattedDoctor.clinicAddress = cleanClinicAddress;
            if (cleanState !== undefined) formattedDoctor.state = cleanState;
            if (cleanPincode !== undefined) formattedDoctor.pincode = cleanPincode;
            if (coordValidation.hasUpdate) {
                formattedDoctor.latitude = coordValidation.latitude;
                formattedDoctor.longitude = coordValidation.longitude;
            }
            if (clearLocation === true) {
                formattedDoctor.placeId = '';
                formattedDoctor.place_id = '';
                formattedDoctor.mapsUrl = '';
                formattedDoctor.maps_url = '';
            } else {
                if (resolvedDentistPlaceId !== undefined) {
                    formattedDoctor.placeId = resolvedDentistPlaceId;
                    formattedDoctor.place_id = resolvedDentistPlaceId;
                }
                if (resolvedDentistMapsUrl !== undefined) {
                    formattedDoctor.mapsUrl = resolvedDentistMapsUrl;
                    formattedDoctor.maps_url = resolvedDentistMapsUrl;
                }
            }
            if (requestedOnlineFlag !== undefined) {
                formattedDoctor.onlineConsultationEnabled = requestedOnlineFlag;
                formattedDoctor.online_consultation_enabled = requestedOnlineFlag;
                formattedDoctor.supportsOnlineConsultation = Boolean(formattedDoctor.isAvailable && requestedOnlineFlag);
            }
            if (requestedInPersonFlag !== undefined) {
                formattedDoctor.inPersonConsultationEnabled = requestedInPersonFlag;
                formattedDoctor.in_person_consultation_enabled = requestedInPersonFlag;
                formattedDoctor.supportsInPersonConsultation = Boolean(formattedDoctor.isAvailable && requestedInPersonFlag);
            }
        }
        res.json({
            success: true,
            message: 'Doctor professional profile updated successfully.',
            doctor: formattedDoctor
        });
    } catch (err) {
        console.error('Update Doctor Profile Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to update doctor profile.' });
    }
};

// ── Clinic Cover Photo Helpers (JPG / JPEG / PNG / WebP, max 5 MB, strict ownership) ──
const MAX_CLINIC_COVER_BYTES = 5 * 1024 * 1024;
const ALLOWED_COVER_MIME_TYPES = new Set([
    'image/jpeg',
    'image/jpg',
    'image/png',
    'image/webp'
]);

const clinicCoverMulter = multer({
    storage: multer.memoryStorage(),
    limits: { fileSize: 10 * 1024 * 1024 } // Allow up to 10 MB into memory so we return a clean 400 COVER_IMAGE_TOO_LARGE for > 5 MB
});

function detectCoverImageMagicType(buffer) {
    if (!Buffer.isBuffer(buffer) || buffer.length < 12) return null;
    // JPEG: FF D8 FF
    if (buffer[0] === 0xFF && buffer[1] === 0xD8 && buffer[2] === 0xFF) {
        return { mimeType: 'image/jpeg', ext: 'jpg' };
    }
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (
        buffer[0] === 0x89 &&
        buffer[1] === 0x50 &&
        buffer[2] === 0x4E &&
        buffer[3] === 0x47 &&
        buffer[4] === 0x0D &&
        buffer[5] === 0x0A &&
        buffer[6] === 0x1A &&
        buffer[7] === 0x0A
    ) {
        return { mimeType: 'image/png', ext: 'png' };
    }
    // WebP: RIFF....WEBP
    if (
        buffer[0] === 0x52 &&
        buffer[1] === 0x49 &&
        buffer[2] === 0x46 &&
        buffer[3] === 0x46 &&
        buffer[8] === 0x57 &&
        buffer[9] === 0x45 &&
        buffer[10] === 0x42 &&
        buffer[11] === 0x50
    ) {
        return { mimeType: 'image/webp', ext: 'webp' };
    }
    return null;
}

function validateClinicCoverImageInput({ buffer, declaredMime = '' }) {
    if (!Buffer.isBuffer(buffer) || buffer.length === 0) {
        return {
            ok: false,
            status: 400,
            code: 'EMPTY_COVER_IMAGE',
            message: 'Selected cover photo is empty. Please select a valid image.'
        };
    }
    if (buffer.length > MAX_CLINIC_COVER_BYTES) {
        return {
            ok: false,
            status: 400,
            code: 'COVER_IMAGE_TOO_LARGE',
            message: 'Cover photo exceeds the 5 MB size limit. Please choose a smaller image.'
        };
    }

    const cleanDeclared = String(declaredMime || '').trim().toLowerCase();
    if (cleanDeclared && !ALLOWED_COVER_MIME_TYPES.has(cleanDeclared)) {
        return {
            ok: false,
            status: 400,
            code: 'INVALID_COVER_IMAGE_TYPE',
            message: 'Unsupported image format. Please select a JPG, JPEG, PNG, or WebP image.'
        };
    }

    const detected = detectCoverImageMagicType(buffer);
    if (!detected) {
        return {
            ok: false,
            status: 400,
            code: 'INVALID_COVER_IMAGE_TYPE',
            message: 'Invalid image file. Only JPG, JPEG, PNG, and WebP images are supported.'
        };
    }
    return {
        ok: true,
        mimeType: detected.mimeType,
        ext: detected.ext
    };
}

async function authorizeClinicProfileOwnerOrAdmin(req, res, targetClinicId, { requiredPermissions = ['CLINIC_MANAGE'] } = {}) {
    if (!req.user || !req.user.id) {
        res.status(401).json({
            success: false,
            code: 'AUTH_REQUIRED',
            message: 'Authentication required to update clinic profile.'
        });
        return null;
    }

    const role = String(req.user.role || '').trim().toLowerCase();
    const isClinicCaller = role === 'clinic' || role === 'clinic_admin' || role.includes('clinic');

    const cleanTargetId = String(targetClinicId || '').trim();
    let clinic = cleanTargetId
        ? (await Clinic.findById(cleanTargetId).catch(() => null)
            || await Clinic.findOne({ user_id: cleanTargetId }).catch(() => null))
        : null;

    if (isClinicCaller) {
        const scope = await resolveStrictClinicScope(req.user.id);
        if (!clinic && scope?.clinicId) {
            clinic = await Clinic.findById(scope.clinicId).catch(() => null);
        }
        if (!clinic) {
            res.status(404).json({
                success: false,
                code: 'CLINIC_NOT_FOUND',
                message: 'Clinic profile not found.'
            });
            return null;
        }
        const ownsClinic = Boolean(
            scope && (
                scope.allClinicIds.has(String(clinic.id || '').trim()) ||
                (clinic.user_id && scope.allClinicIds.has(String(clinic.user_id).trim())) ||
                (cleanTargetId && scope.allClinicIds.has(cleanTargetId))
            )
        );
        if (!ownsClinic) {
            res.status(403).json({
                success: false,
                code: 'FORBIDDEN_CLINIC_UPDATE',
                message: 'Access Denied: You can only update your own clinic profile.'
            });
            return null;
        }
        return clinic;
    }

    const adminAuth = await authorizeClinicOrDoctorAdminAction(req, {
        requiredPermissions,
        targetEntity: clinic
    });
    if (!adminAuth.allowed) {
        res.status(adminAuth.status || 403).json({
            success: false,
            code: adminAuth.code || 'FORBIDDEN_CLINIC_UPDATE',
            message: adminAuth.message || 'Forbidden: Only authorized clinic or admin accounts can update clinic details.'
        });
        return null;
    }

    if (!clinic) {
        res.status(404).json({
            success: false,
            code: 'CLINIC_NOT_FOUND',
            message: 'Clinic profile not found.'
        });
        return null;
    }
    return clinic;
}

async function syncClinicOwnerMetadata(clinic, patchMeta = {}) {
    if (!clinic?.user_id) return;
    try {
        const ownerUser = await User.findById(clinic.user_id).catch(() => null);
        if (!ownerUser) return;
        const existingMeta = parseUserDeviceMeta(ownerUser.device_token);
        const nextMeta = {
            ...existingMeta,
            ...patchMeta
        };
        await User.findByIdAndUpdate(ownerUser.id, {
            ...(patchMeta.city !== undefined ? { city: patchMeta.city } : {}),
            ...(patchMeta.state !== undefined ? { state: patchMeta.state } : {}),
            ...(patchMeta.pincode !== undefined ? { pincode: patchMeta.pincode } : {}),
            ...(patchMeta.latitude !== undefined && patchMeta.longitude !== undefined
                ? { latitude: patchMeta.latitude, longitude: patchMeta.longitude }
                : {}),
            device_token: JSON.stringify(nextMeta),
        }).catch(() => null);
    } catch (_) { }
}

// 10a. UPLOAD CLINIC COVER PHOTO (Gallery/File Upload -> Supabase Cloud Storage)
exports.uploadClinicCoverPhoto = [
    (req, res, next) => {
        const ct = String(req.headers['content-type'] || '').toLowerCase();
        if (ct.includes('multipart/form-data')) {
            clinicCoverMulter.any()(req, res, (err) => {
                if (err) {
                    const isSize = err.code === 'LIMIT_FILE_SIZE';
                    return res.status(400).json({
                        success: false,
                        code: isSize ? 'COVER_IMAGE_TOO_LARGE' : 'INVALID_COVER_IMAGE_UPLOAD',
                        message: isSize
                            ? 'Cover photo exceeds the 5 MB size limit. Please choose a smaller image.'
                            : (err.message || 'Invalid cover photo upload.')
                    });
                }
                next();
            });
        } else {
            next();
        }
    },
    async (req, res) => {
        try {
            const clinic = await authorizeClinicProfileOwnerOrAdmin(req, res, req.params.id);
            if (!clinic) return;

            let fileBuffer = null;
            let declaredMime = '';

            // 1. Multipart file upload (`coverPhoto` or `file`)
            const uploadedFile = req.file || (Array.isArray(req.files) && req.files.length > 0 ? req.files[0] : null);
            if (uploadedFile && Buffer.isBuffer(uploadedFile.buffer)) {
                fileBuffer = uploadedFile.buffer;
                declaredMime = String(uploadedFile.mimetype || '').trim().toLowerCase();
            } else {
                // 2. JSON base64 data URI (`imageData` / `coverImageData` / `fileBase64`)
                const rawData = String(
                    req.body?.imageData || req.body?.coverImageData || req.body?.fileBase64 || ''
                ).trim();
                if (!rawData) {
                    return res.status(400).json({
                        success: false,
                        code: 'EMPTY_COVER_IMAGE',
                        message: 'No cover photo file provided.'
                    });
                }
                const dataUriMatch = rawData.match(/^data:([^;]+);base64,([A-Za-z0-9+/=\s]+)$/i);
                if (dataUriMatch) {
                    declaredMime = String(dataUriMatch[1] || '').trim().toLowerCase();
                    fileBuffer = Buffer.from(dataUriMatch[2].replace(/\s+/g, ''), 'base64');
                } else {
                    declaredMime = String(req.body?.mimeType || '').trim().toLowerCase();
                    fileBuffer = Buffer.from(rawData.replace(/\s+/g, ''), 'base64');
                }
            }

            const validation = validateClinicCoverImageInput({ buffer: fileBuffer, declaredMime });
            if (!validation.ok) {
                return res.status(validation.status).json({
                    success: false,
                    code: validation.code,
                    message: validation.message
                });
            }

            const safeClinicId = String(clinic.id || 'clinic').replace(/[^a-zA-Z0-9_-]/g, '');
            const filePath = `clinic-covers/${safeClinicId}/${Date.now()}_${crypto.randomBytes(4).toString('hex')}.${validation.ext}`;

            let uploadedUrl = '';
            let storagePath = filePath;
            try {
                const uploaded = await supabaseStorageService.uploadFile(
                    fileBuffer,
                    filePath,
                    validation.mimeType
                );
                if (!uploaded || !uploaded.publicUrl) {
                    throw new Error('Storage did not return a public cover photo URL.');
                }
                uploadedUrl = String(uploaded.publicUrl).trim();
                storagePath = uploaded.path || filePath;
            } catch (uploadErr) {
                console.error('Clinic Cover Photo Storage Upload Error:', uploadErr.message);
                // Critical safety guarantee: NEVER overwrite or lose the existing saved cover photo on failure!
                return res.status(502).json({
                    success: false,
                    code: 'COVER_IMAGE_UPLOAD_FAILED',
                    message: 'Failed to upload cover photo to storage. Your existing clinic details were preserved. Please try again.'
                });
            }

            const updated = await Clinic.findByIdAndUpdate(clinic.id, {
                cover_image_url: uploadedUrl
            });
            await syncClinicOwnerMetadata(clinic, {
                coverImageUrl: uploadedUrl
            });

            const formatted = formatClinicRecord(updated ? { ...updated, cover_image_url: uploadedUrl } : { ...clinic, cover_image_url: uploadedUrl });
            return res.status(200).json({
                success: true,
                message: 'Clinic cover photo uploaded and saved successfully.',
                coverImageUrl: uploadedUrl,
                storagePath,
                clinic: formatted
            });
        } catch (err) {
            console.error('Upload Clinic Cover Photo Error:', err.message);
            return res.status(500).json({
                success: false,
                code: 'COVER_IMAGE_UPLOAD_ERROR',
                message: 'Unexpected error while uploading clinic cover photo.'
            });
        }
    }
];

// 10b. REMOVE CLINIC COVER PHOTO (Clears cover photo cleanly while preserving all other clinic details)
exports.removeClinicCoverPhoto = async (req, res) => {
    try {
        const clinic = await authorizeClinicProfileOwnerOrAdmin(req, res, req.params.id);
        if (!clinic) return;

        const updated = await Clinic.findByIdAndUpdate(clinic.id, {
            cover_image_url: ''
        });
        await syncClinicOwnerMetadata(clinic, {
            coverImageUrl: ''
        });

        const formatted = formatClinicRecord(updated ? { ...updated, cover_image_url: '' } : { ...clinic, cover_image_url: '' });
        return res.status(200).json({
            success: true,
            message: 'Clinic cover photo removed successfully.',
            coverImageUrl: '',
            clinic: formatted
        });
    } catch (err) {
        console.error('Remove Clinic Cover Photo Error:', err.message);
        return res.status(500).json({
            success: false,
            message: 'Failed to remove clinic cover photo.'
        });
    }
};

// 10. UPDATE CLINIC DETAILS, LOCATION & DEPARTMENTS (Multi-Specialty Clinic Management)
exports.updateClinicDepartments = async (req, res) => {
    if (!ensureClinicOrDoctorMutationAuth(req, res)) return;
    if (!isAdminVerifier(req) && hasVerificationStatusTamperingAttempt(req.body)) {
        return res.status(403).json({
            success: false,
            code: 'VERIFICATION_STATUS_FORBIDDEN',
            message: 'Access denied. Only authorized Admin users can modify clinic verification status.'
        });
    }
    const { id } = req.params;
    const {
        clinicName: rawClinicName,
        clinic_name: rawClinicNameSnake,
        clinicAddress: rawClinicAddress,
        clinic_address: rawClinicAddressSnake,
        location,
        city,
        district,
        state,
        pincode,
        country,
        place_id: rawPlaceIdSnake,
        placeId: rawPlaceId,
        latitude,
        longitude,
        clearLocation,
        departmentIds: rawDepartmentIds,
        department_ids: rawDepartmentIdsSnake,
        departments,
        services,
        pricing,
        coverImageUrl: rawCoverImageUrl,
        cover_image_url: rawCoverImageUrlSnake,
        removeCoverPhoto,
        isFeatured: rawIsFeatured,
        is_featured: rawIsFeaturedSnake,
        featuredPlan: rawFeaturedPlan,
        featured_plan: rawFeaturedPlanSnake
    } = req.body;
    const clinicName = rawClinicName !== undefined ? rawClinicName : rawClinicNameSnake;
    const clinicAddress = rawClinicAddress !== undefined ? rawClinicAddress : rawClinicAddressSnake;
    const hasCoverUpdate = removeCoverPhoto === true || rawCoverImageUrl !== undefined || rawCoverImageUrlSnake !== undefined;
    const resolvedCoverInput = removeCoverPhoto === true
        ? ''
        : (rawCoverImageUrl !== undefined
            ? String(rawCoverImageUrl || '').trim()
            : (rawCoverImageUrlSnake !== undefined ? String(rawCoverImageUrlSnake || '').trim() : undefined));
    const resolvedFeatured = rawIsFeatured !== undefined ? rawIsFeatured : rawIsFeaturedSnake;
    const resolvedFeaturedPlan = rawFeaturedPlan !== undefined ? rawFeaturedPlan : rawFeaturedPlanSnake;
    try {
        // Strict ownership + Coordinator permission/district check for ALL non-Main-Admin callers
        const callerRoleLower = String(req.user?.role || '').trim().toLowerCase();
        const isMainAdminCaller = callerRoleLower === 'admin' || callerRoleLower === 'superadmin' ||
            callerRoleLower === 'super_admin' || callerRoleLower === 'primaryadmin' || callerRoleLower === 'primary_admin' ||
            callerRoleLower === 'mainadmin' || callerRoleLower === 'main_admin';
        let authorizedOwnedClinic = null;
        if (!isMainAdminCaller) {
            if (!id || id === 'default') {
                return res.status(403).json({
                    success: false,
                    code: 'FORBIDDEN_CLINIC_UPDATE',
                    message: 'Access Denied: A valid clinic ID is required to update clinic details.'
                });
            }
            authorizedOwnedClinic = await authorizeClinicProfileOwnerOrAdmin(req, res, id, { requiredPermissions: ['CLINIC_MANAGE'] });
            if (!authorizedOwnedClinic) return;
        }

        const cleanPincode = pincode !== undefined ? String(pincode || '').trim() : undefined;
        if (cleanPincode !== undefined && cleanPincode.length > 0 && !isValidIndianPincode(cleanPincode)) {
            return res.status(400).json({ success: false, message: 'Please enter a valid 6-digit pincode.' });
        }
        const coordCheck = validateCoordinates(latitude, longitude, clearLocation === true);
        if (!coordCheck.ok) {
            return res.status(400).json({ success: false, message: coordCheck.message });
        }

        const hasDeptUpdate =
            rawDepartmentIds !== undefined ||
            rawDepartmentIdsSnake !== undefined ||
            departments !== undefined ||
            services !== undefined;
        let resolvedDeptSelection = null;
        if (hasDeptUpdate) {
            resolvedDeptSelection = await resolveClinicDepartmentsSelection({
                departmentIds: rawDepartmentIds !== undefined ? rawDepartmentIds : rawDepartmentIdsSnake,
                departments,
                services
            });
        }

        const cleanAddress = clinicAddress !== undefined
            ? String(clinicAddress || '').trim()
            : (location !== undefined ? String(location || '').trim() : undefined);
        const cleanCity = city !== undefined ? String(city || '').trim() : undefined;
        const cleanDistrict = district !== undefined ? String(district || '').trim() : undefined;
        const cleanState = state !== undefined ? String(state || '').trim() : undefined;
        const cleanCountry = country !== undefined ? (String(country || '').trim() || 'India') : undefined;
        const resolvedPlaceIdInput = rawPlaceId !== undefined ? rawPlaceId : rawPlaceIdSnake;
        const cleanPlaceId = resolvedPlaceIdInput !== undefined ? String(resolvedPlaceIdInput || '').trim() : undefined;

        const updatePayload = {};
        if (clinicName !== undefined && String(clinicName).trim()) updatePayload.clinic_name = String(clinicName).trim();
        if (cleanAddress !== undefined) {
            updatePayload.clinic_address = cleanAddress;
            updatePayload.location = cleanAddress;
        }
        if (cleanCity !== undefined) updatePayload.city = cleanCity;
        if (cleanDistrict !== undefined) updatePayload.district = cleanDistrict;
        if (cleanState !== undefined) updatePayload.state = cleanState;
        if (cleanPincode !== undefined) updatePayload.pincode = cleanPincode;
        if (cleanCountry !== undefined) updatePayload.country = cleanCountry;
        if (cleanPlaceId !== undefined) updatePayload.place_id = cleanPlaceId;
        if (coordCheck.hasUpdate) {
            updatePayload.latitude = coordCheck.latitude;
            updatePayload.longitude = coordCheck.longitude;
        }
        if (hasCoverUpdate) updatePayload.cover_image_url = resolvedCoverInput;
        if (resolvedFeatured !== undefined && isMainAdminCaller) updatePayload.is_featured = Boolean(resolvedFeatured);
        if (resolvedFeaturedPlan !== undefined && isMainAdminCaller) updatePayload.featured_plan = String(resolvedFeaturedPlan || '').trim();
        if (resolvedDeptSelection) {
            updatePayload.services = resolvedDeptSelection.departments;
            updatePayload.department_ids = resolvedDeptSelection.departmentIds;
        }
        if (pricing) updatePayload.pricing = pricing;

        let clinic = null;
        if (id && id !== 'default') {
            clinic = await Clinic.findByIdAndUpdate(id, updatePayload);
            if (!clinic) {
                return res.status(404).json({
                    success: false,
                    message: 'Clinic record not found.'
                });
            }
        } else if (clinicName) {
            const existing = await Clinic.findOne({ clinic_name: String(clinicName).trim() });
            if (existing) {
                clinic = await Clinic.findByIdAndUpdate(existing.id, updatePayload);
                if (!clinic) {
                    return res.status(404).json({
                        success: false,
                        message: 'Clinic record not found.'
                    });
                }
            } else {
                clinic = await Clinic.create({
                    clinic_name: String(clinicName).trim(),
                    clinic_address: cleanAddress || 'GS HEALTH Multi-Specialty Center',
                    location: cleanAddress || 'GS HEALTH Multi-Specialty Center',
                    city: cleanCity || '',
                    district: cleanDistrict || '',
                    state: cleanState || '',
                    pincode: cleanPincode || '',
                    country: cleanCountry || 'India',
                    place_id: cleanPlaceId || '',
                    latitude: coordCheck.hasUpdate ? coordCheck.latitude : null,
                    longitude: coordCheck.hasUpdate ? coordCheck.longitude : null,
                    services: resolvedDeptSelection ? resolvedDeptSelection.departments : ['General Medicine', 'Dentistry'],
                    department_ids: resolvedDeptSelection ? resolvedDeptSelection.departmentIds : [],
                    pricing: pricing || []
                });
            }
        }

        // Sync structured address/coordinates/cover photo/departments to linked clinic owner user row for pre-migration persistence
        await syncClinicOwnerMetadata(clinic, {
            ...(updatePayload.clinic_name ? { clinicName: updatePayload.clinic_name } : {}),
            ...(cleanAddress !== undefined ? { clinicAddress: cleanAddress, location: cleanAddress } : {}),
            ...(cleanCity !== undefined ? { city: cleanCity } : {}),
            ...(cleanDistrict !== undefined ? { district: cleanDistrict } : {}),
            ...(cleanState !== undefined ? { state: cleanState } : {}),
            ...(cleanPincode !== undefined ? { pincode: cleanPincode } : {}),
            ...(cleanCountry !== undefined ? { country: cleanCountry } : {}),
            ...(cleanPlaceId !== undefined ? { placeId: cleanPlaceId, place_id: cleanPlaceId } : {}),
            ...(coordCheck.hasUpdate ? { latitude: coordCheck.latitude, longitude: coordCheck.longitude } : {}),
            ...(hasCoverUpdate ? { coverImageUrl: resolvedCoverInput } : {}),
            ...(resolvedDeptSelection ? {
                departments: resolvedDeptSelection.departments,
                departmentIds: resolvedDeptSelection.departmentIds
            } : {}),
            ...(resolvedFeatured !== undefined && isMainAdminCaller ? { isFeatured: Boolean(resolvedFeatured) } : {}),
            ...(resolvedFeaturedPlan !== undefined && isMainAdminCaller ? { featuredPlan: String(resolvedFeaturedPlan || '').trim() } : {}),
        });

        res.json({
            success: true,
            message: 'Clinic profile updated successfully.',
            clinic: clinic ? formatClinicRecord({
                ...clinic,
                ...(hasCoverUpdate ? { cover_image_url: resolvedCoverInput } : {}),
                ...(resolvedDeptSelection ? {
                    services: resolvedDeptSelection.departments,
                    departments: resolvedDeptSelection.departments,
                    departmentIds: resolvedDeptSelection.departmentIds,
                    department_ids: resolvedDeptSelection.departmentIds
                } : {})
            }) : null
        });
    } catch (err) {
        console.error('Update Clinic Departments Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to update clinic details.' });
    }
};

// 10b. ADD NEW DOCTOR DIRECTLY UNDER A CLINIC (Supports Multiple Doctors per Clinic)
exports.addClinicDoctor = async (req, res) => {
    if (!ensureClinicOrDoctorMutationAuth(req, res)) return;
    const { clinicId } = req.params;
    const {
        name,
        fullName,
        full_name,
        firstName,
        first_name,
        middleName,
        middle_name,
        lastName,
        last_name,
        phone,
        email,
        specialty,
        speciality,
        specialtyId,
        specialty_id,
        qualification,
        qualifications,
        experienceYears,
        experience_years,
        licenseNumber,
        license_number,
        consultationFee,
        consultation_fee,
        bio,
        city,
        pincode,
        state,
        clinicAddress,
        clinic_address,
        latitude,
        longitude,
        profilePhoto,
        languages,
        clinicName,
        rejectExistingAccount,
        preventDuplicateAccount
    } = req.body;
    try {
        const combinedPartsName = combineNameParts({
            firstName,
            first_name,
            middleName,
            middle_name,
            lastName,
            last_name
        });
        const rawCandidateName = String(fullName || full_name || name || combinedPartsName || '').replace(/\s+/g, ' ').trim();
        const cleanName = (combinedPartsName && combinedPartsName.split(' ').length > rawCandidateName.split(' ').length)
            ? combinedPartsName
            : rawCandidateName;
        const rawPhone = String(phone || '').trim();
        const phoneDigits = rawPhone.replace(/[^0-9]/g, '');
        const cleanPhone = phoneDigits.length === 12 && phoneDigits.startsWith('91')
            ? phoneDigits.slice(2)
            : (phoneDigits.length === 11 && phoneDigits.startsWith('0') ? phoneDigits.slice(1) : phoneDigits);

        if (!cleanName || cleanPhone.length < 10) {
            return res.status(400).json({
                success: false,
                message: 'Doctor full name and valid 10-digit phone number are required.'
            });
        }

        const resolvedScope = await exports.resolveClinicRecordAndDoctorIds(clinicId !== 'default' ? clinicId : (clinicName || ''));
        let targetClinic = resolvedScope.clinic;
        const addDocAdminAuth = await authorizeClinicOrDoctorAdminAction(req, {
            requiredPermissions: ['CLINIC_MANAGE', 'DENTIST_CREATE'],
            targetEntity: targetClinic
        });
        const isMainAdminAddingDoc = Boolean(addDocAdminAuth.isMainAdmin && addDocAdminAuth.allowed);
        const isAdminAddingDoc = Boolean(addDocAdminAuth.allowed);
        if (addDocAdminAuth.isSubAdmin && !addDocAdminAuth.allowed) {
            return res.status(addDocAdminAuth.status || 403).json({
                success: false,
                code: addDocAdminAuth.code || 'FORBIDDEN_CLINIC_UPDATE',
                message: addDocAdminAuth.message || 'Forbidden: You are not authorized to add doctors to this clinic.'
            });
        }
        if (!isAdminAddingDoc) {
            const ownedClinic = await authorizeClinicProfileOwnerOrAdmin(req, res, clinicId !== 'default' ? clinicId : '', { requiredPermissions: ['CLINIC_MANAGE', 'DENTIST_CREATE'] });
            if (!ownedClinic) return;
            if (!targetClinic) targetClinic = ownedClinic;
        }

        if (!targetClinic && isMainAdminAddingDoc && clinicName && String(clinicName).trim()) {
            targetClinic = await Clinic.findOne({ clinic_name: String(clinicName).trim() }).catch(() => null);
            if (!targetClinic) {
                targetClinic = await Clinic.create({
                    clinic_name: String(clinicName).trim(),
                    location: [city, pincode].filter(Boolean).join(' - ') || 'GS HEALTH Medical Center',
                    verified: false,
                    verification_status: VERIFICATION_STATUS.PENDING,
                    services: [specialty || speciality || 'General Medicine']
                });
            }
        }
        const canonicalClinicId = targetClinic?.id || (clinicId && clinicId !== 'default' ? clinicId : null);
        const resolvedClinicName = targetClinic?.clinic_name || String(clinicName || '').trim();

        const rawSpecInput = String(specialty || speciality || '').trim();
        const specResolution = await resolveMedicalSpecialtyRecord(
            rawSpecInput || 'General Medicine',
            specialtyId || specialty_id || null
        );
        const resolvedSpec = specResolution.specialty;
        const resolvedQual = String(qualification || qualifications || '').trim() || getDefaultQualificationForSpecialty(resolvedSpec);
        const resolvedExp = parseInt(experienceYears ?? experience_years ?? 5, 10) || 5;
        const cleanLangs = normalizeLanguagesList(languages);
        const finalLangs = cleanLangs.length > 0 ? cleanLangs : ['English'];

        // Check if doctor account already exists by phone or email
        let user = await User.findByMobile(cleanPhone).catch(() => null);
        const cleanEmailInput = String(email || '').trim().toLowerCase();
        if (!user && cleanEmailInput && cleanEmailInput.includes('@')) {
            user = await User.findOne({ email: cleanEmailInput }).catch(() => null);
        }

        // Also check dentists table directly in case a dentist row exists with this 10-digit mobile
        let existingDentistByPhone = null;
        if (user) {
            existingDentistByPhone = await Dentist.findOne({ user_id: user.id }).catch(() => null);
        }
        if (!existingDentistByPhone) {
            const allDentists = await Dentist.find({}).catch(() => []);
            existingDentistByPhone = (allDentists || []).find((d) => {
                const dDigits = String(d.phone || d.users?.phone || '').replace(/[^0-9]/g, '');
                return dDigits.length >= 10 && dDigits.slice(-10) === cleanPhone.slice(-10);
            }) || null;
        }

        const shouldRejectDuplicate = Boolean(rejectExistingAccount || preventDuplicateAccount);
        if (shouldRejectDuplicate && (user || existingDentistByPhone)) {
            const existingFormatted = existingDentistByPhone
                ? formatDentistRecord({ ...existingDentistByPhone, users: existingDentistByPhone.users || user || {} })
                : {
                    id: user.id,
                    user_id: user.id,
                    userId: user.id,
                    name: user.name || 'Doctor',
                    phone: user.phone || cleanPhone,
                    email: user.email || '',
                    specialty: resolvedSpec,
                    qualification: resolvedQual,
                    experience_years: resolvedExp,
                    clinic_id: null,
                    clinicName: ''
                };
            const alreadyInThisClinic = Boolean(
                canonicalClinicId &&
                String(existingDentistByPhone?.clinic_id || existingFormatted.clinic_id || '').trim() === String(canonicalClinicId).trim()
            );
            return res.status(409).json({
                success: false,
                code: 'MOBILE_ALREADY_REGISTERED',
                existingRole: user?.role || 'DOCTOR',
                existingDoctor: existingFormatted,
                alreadyInThisClinic,
                message: alreadyInThisClinic
                    ? `${existingFormatted.name} (${cleanPhone}) is already registered and associated with this clinic.`
                    : `A registered doctor account (${existingFormatted.name}) already exists for mobile number ${cleanPhone}. You can attach the existing account to this clinic instead of creating a duplicate.`
            });
        }

        const rawPhotoStr = (profilePhoto !== undefined && profilePhoto !== null && String(profilePhoto).trim() !== '' && String(profilePhoto).trim().toLowerCase() !== 'null')
            ? String(profilePhoto).trim()
            : null;
        const effectiveAddress = String(clinicAddress || clinic_address || targetClinic?.clinic_address || targetClinic?.location || '').trim();
        const effectiveCity = String(city || targetClinic?.city || '').trim();
        const effectiveState = String(state || targetClinic?.state || '').trim();
        const effectivePincode = String(pincode || targetClinic?.pincode || '').trim();
        const effectiveLat = (latitude !== undefined && latitude !== null && Number.isFinite(Number(latitude)))
            ? Number(latitude)
            : (targetClinic?.latitude ?? null);
        const effectiveLng = (longitude !== undefined && longitude !== null && Number.isFinite(Number(longitude)))
            ? Number(longitude)
            : (targetClinic?.longitude ?? null);

        let licNum = String(licenseNumber || license_number || '').trim();
        if (!licNum || licNum.toLowerCase() === 'med-lic-reg' || licNum.toLowerCase() === 'med-lic-registered') {
            licNum = `MED-LIC-${Date.now()}-${Math.floor(1000 + Math.random() * 9000)}`;
        } else {
            const existingLic = await Dentist.findOne({ license_number: licNum }).catch(() => null);
            if (existingLic && (!user || String(existingLic.user_id) !== String(user.id))) {
                licNum = `${licNum}-${Date.now().toString().slice(-4)}`;
            }
        }

        if (!user) {
            const generatedEmail = (cleanEmailInput && cleanEmailInput.includes('@'))
                ? cleanEmailInput
                : `user_${cleanPhone}@dentaguru.internal`;
            const effectivePassword = `OTP_SECURE_${require('crypto').randomBytes(12).toString('hex')}`;
            const formattedDocName = normalizeDoctorDisplayName(cleanName);
            const metaObj = {
                fullName: formattedDocName,
                city: effectiveCity,
                state: effectiveState,
                pincode: effectivePincode,
                location: effectiveAddress,
                address: effectiveAddress,
                clinicAddress: effectiveAddress,
                latitude: effectiveLat,
                longitude: effectiveLng,
                languages: finalLangs,
                specialty: resolvedSpec,
                specialtyId: specResolution.specialty_id || null,
                department: specResolution.department || '',
                qualification: resolvedQual,
                experienceYears: resolvedExp,
                clinicId: canonicalClinicId,
                clinicName: resolvedClinicName,
                licenseNumber: licNum,
                ...(rawPhotoStr ? { profilePhoto: rawPhotoStr } : {})
            };
            user = await User.create({
                name: formattedDocName,
                email: generatedEmail,
                password: effectivePassword,
                phone: cleanPhone,
                role: 'DOCTOR',
                state: effectiveState,
                city: effectiveCity,
                pincode: effectivePincode,
                latitude: effectiveLat,
                longitude: effectiveLng,
                languages: finalLangs,
                device_token: JSON.stringify(metaObj),
                ...(rawPhotoStr ? { biometric_token: rawPhotoStr } : {})
            });
        }

        // Check if this user already has a dentists row
        let dentistRec = existingDentistByPhone || await Dentist.findOne({ user_id: user.id }).catch(() => null);
        if (dentistRec) {
            dentistRec = await Dentist.findByIdAndUpdate(dentistRec.id, {
                ...(canonicalClinicId ? { clinic_id: canonicalClinicId } : {}),
                ...(resolvedClinicName ? { clinic_name: resolvedClinicName } : {}),
                ...(effectiveAddress ? { clinic_address: effectiveAddress } : {}),
                ...(rawSpecInput ? { speciality: resolvedSpec, specialty_id: specResolution.specialty_id, department: specResolution.department } : {}),
                qualifications: resolvedQual,
                experience_years: resolvedExp,
                ...(consultationFee || consultation_fee ? { consultation_fee: String(consultationFee || consultation_fee) } : {}),
                ...(bio !== undefined ? { bio: String(bio || '') } : {}),
                availability_status: 'Available'
            });
        } else {
            dentistRec = await Dentist.create({
                user_id: user.id,
                clinic_id: canonicalClinicId,
                clinic_name: resolvedClinicName,
                clinic_address: effectiveAddress,
                speciality: resolvedSpec,
                specialty_id: specResolution.specialty_id || null,
                department: specResolution.department || '',
                license_number: licNum,
                experience_years: resolvedExp,
                qualifications: resolvedQual,
                availability_status: 'Available',
                consultation_fee: String(consultationFee || consultation_fee || ''),
                bio: String(bio || ''),
                state: effectiveState,
                city: effectiveCity,
                pincode: effectivePincode,
                latitude: effectiveLat,
                longitude: effectiveLng,
                languages: finalLangs,
                rating: 5.0,
                reviews_count: 0
            });
        }

        if (canonicalClinicId && dentistRec?.id) {
            await ClinicDoctor.associate(canonicalClinicId, dentistRec.id).catch(() => null);
        }

        if (targetClinic && resolvedSpec) {
            const currentServices = Array.isArray(targetClinic.services) ? [...targetClinic.services] : [];
            if (!currentServices.some(s => String(s).toLowerCase() === resolvedSpec.toLowerCase())) {
                currentServices.push(resolvedSpec);
                await Clinic.findByIdAndUpdate(targetClinic.id, { services: currentServices }).catch(() => null);
            }
        }

        await Notification.create({
            recipient_role: 'Admin',
            recipient_id: 'ALL_ADMINS',
            title: '🩺 New Clinic Doctor Added',
            message: `${user.name} (${resolvedSpec}) added to ${resolvedClinicName || 'Clinic'}.`,
            type: 'doctor_registered'
        }).catch(() => null);

        const fetchedAfterSave = dentistRec?.id ? await Dentist.findById(dentistRec.id).catch(() => null) : null;
        const fetchedUserObj = fetchedAfterSave
            ? (Array.isArray(fetchedAfterSave.users) ? (fetchedAfterSave.users[0] || {}) : (fetchedAfterSave.users || {}))
            : {};
        const refreshedDoctor = {
            ...(dentistRec || {}),
            ...(fetchedAfterSave || {}),
            name: fetchedUserObj.name || user?.name || normalizeDoctorDisplayName(cleanName),
            users: fetchedUserObj.name ? fetchedAfterSave.users : user,
            clinics: (fetchedAfterSave && fetchedAfterSave.clinics && Object.keys(fetchedAfterSave.clinics).length > 0)
                ? fetchedAfterSave.clinics
                : (targetClinic || {})
        };
        const formatted = formatDentistRecord(refreshedDoctor);
        const allClinicDoctors = canonicalClinicId
            ? (await Dentist.find({ clinic_id: canonicalClinicId }).catch(() => [])).map((d) => {
                const du = Array.isArray(d.users) ? (d.users[0] || {}) : (d.users || {});
                if (!du.name && String(d.user_id || '') === String(user?.id || '')) {
                    return formatDentistRecord({ ...d, users: user, clinics: d.clinics || targetClinic || {} });
                }
                return formatDentistRecord(d);
            })
            : [formatted];

        res.status(201).json({
            success: true,
            message: 'Doctor added to clinic successfully.',
            doctor: formatted,
            doctors: allClinicDoctors
        });
    } catch (err) {
        console.error('Add Clinic Doctor Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to add doctor to clinic.' });
    }
};

// 11. ASSOCIATE ONE OR MULTIPLE EXISTING REGISTERED DOCTORS WITH CLINIC (No Duplicate Accounts or Duplicate Associations)
exports.associateClinicDoctor = async (req, res) => {
    if (!ensureClinicOrDoctorMutationAuth(req, res)) return;
    const { clinicId } = req.params;
    const {
        doctorId,
        doctorIds,
        phone,
        email,
        licenseNumber,
        clinicName,
        specialty,
        consultationFee,
        availableDays,
        availableSlots
    } = req.body;
    try {
        let resolvedClinic = null;
        let resolvedClinicId = clinicId && clinicId !== 'default' ? String(clinicId).trim() : '';
        if (resolvedClinicId) {
            resolvedClinic = await Clinic.findById(resolvedClinicId).catch(() => null);
        }
        if (!resolvedClinic && clinicName && String(clinicName).trim()) {
            resolvedClinic = await Clinic.findOne({ clinic_name: String(clinicName).trim() }).catch(() => null);
            if (resolvedClinic?.id) resolvedClinicId = String(resolvedClinic.id).trim();
        }
        if (!resolvedClinicId) {
            return res.status(400).json({
                success: false,
                message: 'A valid registered Clinic ID is required to associate doctors.'
            });
        }
        const ownedClinic = await authorizeClinicProfileOwnerOrAdmin(req, res, resolvedClinicId, { requiredPermissions: ['CLINIC_MANAGE', 'DENTIST_EDIT'] });
        if (!ownedClinic) return;

        const requestedIds = Array.isArray(doctorIds)
            ? Array.from(new Set(doctorIds.map(v => String(v || '').trim()).filter(Boolean)))
            : (doctorId ? [String(doctorId).trim()] : []);

        const allDentists = await Dentist.find({}).catch(() => []);
        const findExistingRegisteredDoctor = async (lookupId = '') => {
            if (lookupId) {
                const direct = await Dentist.findById(lookupId).catch(() => null)
                    || await Dentist.findOne({ user_id: lookupId }).catch(() => null)
                    || allDentists.find(d => String(d.id) === lookupId || String(d.user_id) === lookupId);
                if (direct) return direct;
            }
            if (phone || email || licenseNumber) {
                const qPhone = String(phone || '').replace(/[^0-9]/g, '');
                const qEmail = String(email || '').trim().toLowerCase();
                const qLic = String(licenseNumber || '').trim().toLowerCase();
                return allDentists.find(d => {
                    const dPhone = String(d.phone || d.users?.phone || '').replace(/[^0-9]/g, '');
                    if (qPhone.length >= 10 && dPhone.length >= 10 && dPhone.slice(-10) === qPhone.slice(-10)) return true;
                    if (qEmail && String(d.email || d.users?.email || '').toLowerCase() === qEmail) return true;
                    if (qLic && String(d.license_number || '').toLowerCase() === qLic) return true;
                    return false;
                }) || null;
            }
            return null;
        };

        const existingAssocIds = new Set(
            (await ClinicDoctor.getDoctorIdsForClinic(resolvedClinicId).catch(() => [])).map(String)
        );
        for (const d of allDentists) {
            if (String(d.clinic_id || '').trim() === resolvedClinicId) {
                existingAssocIds.add(String(d.id));
            }
        }

        const targets = requestedIds.length > 0 ? requestedIds : ['__lookup__'];
        const associatedDoctors = [];
        const alreadyAssociated = [];
        const notFound = [];

        for (const tid of targets) {
            const targetDoctor = await findExistingRegisteredDoctor(tid === '__lookup__' ? '' : tid);
            if (!targetDoctor) {
                notFound.push(tid);
                continue;
            }
            const canonicalDocId = String(targetDoctor.id).trim();
            const isDuplicateInClinic = existingAssocIds.has(canonicalDocId) ||
                String(targetDoctor.clinic_id || '').trim() === resolvedClinicId;

            if (isDuplicateInClinic) {
                alreadyAssociated.push(formatDentistRecord(targetDoctor));
                continue;
            }

            // Record association in clinic_doctors (when migrated) AND synchronize dentists.clinic_id
            const assocRes = await ClinicDoctor.associate(resolvedClinicId, canonicalDocId);
            if (assocRes.duplicate) {
                alreadyAssociated.push(formatDentistRecord(targetDoctor));
                continue;
            }

            const updated = await Dentist.findByIdAndUpdate(canonicalDocId, {
                clinic_id: resolvedClinicId,
                ...(specialty ? { speciality: specialty } : {}),
                ...(resolvedClinic?.clinic_name ? { clinic_name: resolvedClinic.clinic_name } : {}),
            });
            existingAssocIds.add(canonicalDocId);
            const updatedUserObj = updated
                ? (Array.isArray(updated.users) ? (updated.users[0] || {}) : (updated.users || {}))
                : {};
            const hydratedAssocRecord = {
                ...targetDoctor,
                ...(updated || {}),
                clinic_id: resolvedClinicId,
                ...(resolvedClinic?.clinic_name ? { clinic_name: resolvedClinic.clinic_name } : {}),
                users: updatedUserObj.name ? updated.users : (targetDoctor.users || {}),
                clinics: (updated?.clinics && Object.keys(updated.clinics).length > 0)
                    ? updated.clinics
                    : (resolvedClinic || targetDoctor.clinics || {}),
            };
            associatedDoctors.push(formatDentistRecord(hydratedAssocRecord));
        }

        if (associatedDoctors.length === 0 && alreadyAssociated.length > 0 && notFound.length === 0) {
            return res.status(409).json({
                success: false,
                code: 'ALREADY_ASSOCIATED',
                message: 'Selected doctor is already associated with this clinic.',
                alreadyAssociated
            });
        }

        if (associatedDoctors.length === 0 && alreadyAssociated.length === 0) {
            return res.status(404).json({
                success: false,
                message: 'No existing registered GS HEALTH doctor account found matching the provided details.'
            });
        }

        res.json({
            success: true,
            associated: true,
            addedCount: associatedDoctors.length,
            duplicateSkippedCount: alreadyAssociated.length,
            message: associatedDoctors.length > 1
                ? `${associatedDoctors.length} existing doctors associated with clinic successfully.`
                : 'Existing doctor associated with clinic successfully without creating a duplicate account.',
            doctor: associatedDoctors[0] || alreadyAssociated[0],
            doctors: associatedDoctors,
            alreadyAssociated,
            notFound,
            extra: {
                ...(isAdminFeeViewer(req) ? { consultationFee } : {}),
                availableDays,
                availableSlots
            }
        });
    } catch (err) {
        console.error('Associate Clinic Doctor Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to associate doctor with clinic.' });
    }
};

// 12. REMOVE DOCTOR FROM CLINIC (Preserves Global Doctor Account & Patient Records)
exports.removeDoctorFromClinic = async (req, res) => {
    if (!ensureClinicOrDoctorMutationAuth(req, res)) return;
    const { clinicId, doctorId } = req.params;
    try {
        if (!doctorId) {
            return res.status(400).json({ success: false, message: 'Doctor ID is required.' });
        }
        const ownedClinic = await authorizeClinicProfileOwnerOrAdmin(req, res, clinicId, { requiredPermissions: ['CLINIC_MANAGE', 'DENTIST_EDIT'] });
        if (!ownedClinic) return;

        const existingDoc = await Dentist.findById(doctorId).catch(() => null)
            || await Dentist.findOne({ user_id: doctorId }).catch(() => null);
        if (!existingDoc) {
            return res.status(404).json({
                success: false,
                message: 'Doctor record not found.'
            });
        }
        const canonicalDocId = existingDoc.id;

        await ClinicDoctor.remove(clinicId, canonicalDocId).catch(() => false);

        // Only clear clinic association (clinic_id: null) — never delete the user or dentist record
        const updated = await Dentist.findByIdAndUpdate(canonicalDocId, {
            clinic_id: null
        });
        if (!updated) {
            return res.status(500).json({
                success: false,
                message: 'Failed to remove doctor association from clinic.'
            });
        }

        res.json({
            success: true,
            message: 'Doctor association removed from clinic. Doctor account and patient records preserved.',
            doctor: formatDentistRecord(updated)
        });
    } catch (err) {
        console.error('Remove Doctor From Clinic Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to remove doctor association from clinic.' });
    }
};

// 13. DELETE CLINIC (PERMANENT REMOVAL ACROSS SUPABASE & BACKEND)
exports.deleteClinic = async (req, res) => {
    const { id } = req.params;
    try {
        if (!id || !String(id).trim()) {
            return res.status(400).json({ success: false, message: 'Clinic ID is required.' });
        }
        const cleanId = String(id).trim();
        const callerId = String(req.user?.id || '').trim();
        const callerRoleLower = String(req.user?.role || '').trim().toLowerCase();
        const isMainAdminCaller = callerRoleLower === 'admin' || callerRoleLower === 'primaryadmin' || callerRoleLower === 'superadmin' || callerRoleLower === 'super_admin';

        if (!callerId) {
            return res.status(401).json({ success: false, message: 'Authentication required to delete a clinic account.' });
        }

        let matchedClinic = null;
        if (supabaseAdmin && UUID_LIKE_RE.test(cleanId)) {
            try {
                const { data: cData } = await supabaseAdmin
                    .from('clinics')
                    .select('id, user_id')
                    .or(`id.eq.${cleanId},user_id.eq.${cleanId}`)
                    .maybeSingle();
                matchedClinic = cData || null;
            } catch (_) { }
        }

        const isSelfClinic = callerId === cleanId ||
            (matchedClinic && (callerId === String(matchedClinic.user_id || '').trim() || callerId === String(matchedClinic.id || '').trim()));

        if (!isMainAdminCaller && !isSelfClinic) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only the Primary Admin or the clinic account owner can delete this clinic.'
            });
        }

        const { purgeAccountCompletely } = require('../utils/accountPurgeHelper');
        await purgeAccountCompletely(supabaseAdmin, {
            clinicId: matchedClinic?.id || cleanId,
            userId: matchedClinic?.user_id || (isSelfClinic ? callerId : null),
            roleHint: 'Clinic'
        });

        return res.json({
            success: true,
            deleted: true,
            message: 'Clinic facility and all associated records permanently deleted.'
        });
    } catch (err) {
        console.error('Delete Clinic Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to delete clinic.' });
    }
};

// 14. CLINIC-SCOPED PATIENT LIST & REFERRAL DESTINATION SEARCH (Authenticated & Strictly Clinic-Scoped)
const resolveAuthorizedClinicCaller = async (req) => {
    const authUser = req.user;
    const authId = String(authUser?.id || '').trim();
    if (!authId) {
        return {
            ok: false,
            status: 401,
            message: 'Authentication required to access clinic referral tools.'
        };
    }

    const roleLower = String(authUser?.role || '').trim().toLowerCase();
    const isClinic = roleLower === 'clinic' || roleLower === 'clinic_admin';
    const isAdmin = roleLower === 'admin' || roleLower === 'primaryadmin' || roleLower === 'superadmin' || roleLower === 'super_admin';
    if (!isClinic && !isAdmin) {
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: Only authorized Clinic/Hospital accounts can access this endpoint.'
        };
    }

    const { resolveStrictClinicScope } = require('../utils/clinicPatientAccessHelper');
    const requestedClinicId = String(req.query?.clinicId || req.body?.clinicId || '').trim();
    const scope = await resolveStrictClinicScope(isAdmin && requestedClinicId ? requestedClinicId : authId);

    if (isClinic && requestedClinicId && !scope.allClinicIds.has(requestedClinicId)) {
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: You cannot access another clinic\'s patient records.'
        };
    }

    return { ok: true, isClinic, isAdmin, authId, scope };
};

exports.getClinicPatients = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedClinicCaller(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const { getAuthorizedPatientsForClinic } = require('../utils/clinicPatientAccessHelper');
        const search = String(req.query?.search || req.query?.q || '').trim();
        const targetClinicKey = authCheck.scope.clinicId || authCheck.authId;
        const patients = await getAuthorizedPatientsForClinic(targetClinicKey, { search });

        return res.json({
            success: true,
            clinicId: authCheck.scope.clinicId,
            clinicName: authCheck.scope.clinicName,
            count: patients.length,
            patients
        });
    } catch (err) {
        console.error('Get Clinic Patients Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to fetch clinic patients.' });
    }
};

exports.getClinicPatientById = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedClinicCaller(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const patientId = String(req.params?.id || '').trim();
        if (!patientId) {
            return res.status(400).json({ success: false, message: 'Patient ID is required.' });
        }

        const { isPatientAuthorizedForClinic } = require('../utils/clinicPatientAccessHelper');
        const targetClinicKey = authCheck.scope.clinicId || authCheck.authId;
        const check = await isPatientAuthorizedForClinic(targetClinicKey, { patientId });
        if (check.deleted) {
            return res.status(404).json({
                success: false,
                code: 'PATIENT_ACCOUNT_DELETED',
                message: 'This patient account has been deleted and is not eligible for referrals.'
            });
        }
        if (!check.authorized || !check.patient) {
            return res.status(403).json({
                success: false,
                code: 'CLINIC_PATIENT_ACCESS_DENIED',
                message: 'Access Denied: You can only view patients associated with your clinic.'
            });
        }

        return res.json({
            success: true,
            patient: check.patient
        });
    } catch (err) {
        console.error('Get Clinic Patient By ID Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to retrieve clinic patient.' });
    }
};

// Strictly search-based referral destination discovery for Clinic/Hospital accounts:
// - Returns EMPTY lists when search query `q` is empty (never dumps all clinics/doctors by default).
// - Excludes calling clinic itself, deleted accounts, and inactive/unavailable destinations.
exports.searchClinicReferralDestinations = async (req, res) => {
    try {
        const authCheck = await resolveAuthorizedClinicCaller(req);
        if (!authCheck.ok) {
            return res.status(authCheck.status).json({ success: false, message: authCheck.message });
        }

        const rawQuery = String(req.query?.q || req.query?.search || '').trim();
        const searchKw = rawQuery.toLowerCase();
        const rawType = String(req.query?.type || 'all').trim().toLowerCase();
        const wantClinics = rawType === 'all' || rawType === 'clinic' || rawType === 'clinics' || rawType === 'hospital';
        const wantDoctors = rawType === 'all' || rawType === 'doctor' || rawType === 'doctors' || rawType === 'specialist';

        if (!searchKw) {
            return res.json({
                success: true,
                query: '',
                type: rawType,
                clinics: [],
                doctors: []
            });
        }

        const { isTemporarilyDeactivated } = require('../utils/accountStatusHelper');
        const userLookup = await loadUserLookupMap();
        let matchedClinics = [];
        let matchedDoctors = [];

        if (wantClinics) {
            const rawClinics = await Clinic.find({}).catch(() => []);
            for (const c of (rawClinics || [])) {
                if (isClinicRowDeletedWithUsers(c, userLookup)) continue;
                if (isTemporarilyDeactivated(c)) continue;
                if (!isClinicPubliclyApproved(c)) continue;
                const cId = String(c.id || '').trim();
                const cUserId = String(c.user_id || '').trim();
                // Exclude calling clinic itself
                if ((cId && authCheck.scope.allClinicIds.has(cId)) || (cUserId && authCheck.scope.allClinicIds.has(cUserId))) {
                    continue;
                }
                const fc = formatClinicRecord(c);
                const cUserObj = (c.users && typeof c.users === 'object' ? c.users : null)
                    || (cUserId && userLookup?.byId ? userLookup.byId.get(cUserId) : null)
                    || null;
                const resolvedPhone = fc.phone || String(cUserObj?.phone || '').trim();
                const resolvedPincode = fc.pincode || String(cUserObj?.pincode || '').trim();
                const resolvedDistrict = String(c.district || c.district_name || c.districtName || cUserObj?.district || '').trim();
                const enrichedClinic = {
                    ...fc,
                    phone: resolvedPhone,
                    pincode: resolvedPincode,
                    district: resolvedDistrict,
                };
                if (!matchesClinicSearchQuery(enrichedClinic, rawQuery, { minPhoneDigits: 3 })) continue;
                matchedClinics.push({
                    id: fc.id,
                    clinicId: fc.id,
                    clinicName: fc.clinicName,
                    clinicAddress: fc.clinicAddress || fc.location,
                    location: fc.location || fc.clinicAddress,
                    city: fc.city,
                    district: resolvedDistrict,
                    state: fc.state,
                    pincode: resolvedPincode,
                    phone: resolvedPhone,
                    resultType: 'clinic'
                });
            }
            matchedClinics.sort((a, b) => a.clinicName.toLowerCase().localeCompare(b.clinicName.toLowerCase()));
        }

        if (wantDoctors) {
            const allSpecialists = await buildSafeSpecialistRecords();
            matchedDoctors = allSpecialists.filter((d) =>
                matchesDoctorSearchQuery(d, rawQuery, { minPhoneDigits: 3 })
            ).map((d) => ({
                ...d,
                resultType: 'doctor'
            }));
            matchedDoctors.sort((a, b) => a.name.toLowerCase().localeCompare(b.name.toLowerCase()));
        }

        return res.json({
            success: true,
            query: rawQuery,
            type: rawType,
            clinicsCount: matchedClinics.length,
            doctorsCount: matchedDoctors.length,
            clinics: matchedClinics,
            doctors: matchedDoctors
        });
    } catch (err) {
        console.error('Search Clinic Referral Destinations Error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to search referral destinations.' });
    }
};

// Trusted server-side Clinic Sponsored Banner / Advertisement Request (replaces direct client notifications INSERT)
exports.submitClinicAdRequest = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to submit a sponsored banner request.'
            });
        }

        const roleLower = String(req.user.role || '').trim().toLowerCase();
        const isClinic = roleLower === 'clinic' || roleLower === 'clinic_admin' || roleLower === 'clinic_manager';
        const isMainAdmin = ['admin', 'primaryadmin', 'primary_admin', 'superadmin', 'super_admin'].includes(roleLower);
        if (!isClinic && !isMainAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only authorized clinic accounts can submit sponsored banner requests.'
            });
        }

        const headline = String(req.body?.headline || '').trim();
        const targetAudience = String(req.body?.targetAudience || '').trim();
        const notes = String(req.body?.notes || '').trim();

        if (headline.length < 3 || headline.length > 180) {
            return res.status(400).json({
                success: false,
                message: 'Banner headline must be between 3 and 180 characters.'
            });
        }
        if (!targetAudience || targetAudience.length > 120) {
            return res.status(400).json({
                success: false,
                message: 'Target audience is required (max 120 characters).'
            });
        }
        if (notes.length > 500) {
            return res.status(400).json({
                success: false,
                message: 'Additional notes must be 500 characters or fewer.'
            });
        }

        // Resolve canonical clinic identity from authenticated user (never trust client-supplied clinic ownership)
        const ownedClinic = isClinic
            ? await Clinic.findOne({ user_id: req.user.id }).catch(() => null)
            : null;
        const resolvedClinicName = String(
            ownedClinic?.clinic_name || req.body?.clinicName || req.user.name || 'Clinic'
        ).trim();

        const summaryMsg = notes
            ? `${resolvedClinicName} requested a GS HEALTH sponsored banner for ${targetAudience}: "${headline}" (${notes}).`
            : `${resolvedClinicName} requested a GS HEALTH sponsored banner for ${targetAudience}: "${headline}".`;

        const notification = await Notification.create({
            recipient_role: 'Admin',
            recipient_id: 'ALL_ADMINS',
            title: 'Sponsored Banner Request',
            message: summaryMsg,
            type: 'CLINIC_AD_REQUEST'
        });

        if (!notification) {
            return res.status(500).json({
                success: false,
                message: 'Failed to submit sponsored banner request.'
            });
        }

        return res.status(201).json({
            success: true,
            message: 'Sponsored banner request submitted.',
            notification
        });
    } catch (err) {
        console.error('Submit Clinic Ad Request Error:', err.message);
        return res.status(500).json({
            success: false,
            message: 'Failed to submit sponsored banner request.'
        });
    }
};

exports._resolveDoctorFullName = resolveDoctorFullName;
exports._formatDentistRecord = formatDentistRecord;



registerLazyModule("controllers/clinicController", module.exports);
export default module.exports;
