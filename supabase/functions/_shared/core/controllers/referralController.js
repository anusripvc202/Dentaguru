// Auto-ported from backend/src/controllers/referralController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from 'node:crypto';
import __dep_1 from '../models/Schemas.js';
import __dep_2 from '../config/secrets.js';
import __dep_3 from '../services/notificationService.js';
import __dep_4 from '../middleware/auth.js';
import __dep_5 from '../utils/paginationHelper.js';
import __dep_6 from '../services/whatsappService.js';
import __dep_7 from '../config/bookingRulesConfig.js';
import __dep_8 from '../services/smartSchedulingEngine.js';
import __dep_9 from './clinicController.js';
import __dep_10 from '../utils/doctorPatientAccessHelper.js';
import __dep_11 from '../utils/clinicPatientAccessHelper.js';
import __dep_12 from '../utils/accountStatusHelper.js';
import __dep_13 from '../utils/doctorContactPrivacyHelper.js';
import __dep_14 from '../utils/patientLanguageHelper.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "crypto": return __dep_0;
    case "../models/Schemas": return __dep_1;
    case "../config/secrets": return __dep_2;
    case "../services/notificationService": return __dep_3;
    case "../middleware/auth": return __dep_4;
    case "../utils/paginationHelper": return __dep_5;
    case "../services/whatsappService": return __dep_6;
    case "../config/bookingRulesConfig": return __dep_7;
    case "../services/smartSchedulingEngine": return __dep_8;
    case "./clinicController": return __dep_9;
    case "../utils/doctorPatientAccessHelper": return __dep_10;
    case "../utils/clinicPatientAccessHelper": return __dep_11;
    case "../utils/accountStatusHelper": return __dep_12;
    case "../utils/doctorContactPrivacyHelper": return __dep_13;
    case "../utils/patientLanguageHelper": return __dep_14;
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/referralController`);
  }
}

const crypto = require('crypto');
const {
    Referral,
    User,
    Appointment,
    AppointmentStatusHistory,
    AppointmentSlotLock,
    Dentist,
    Clinic,
    Notification,
    PatientProblemRequest,
    District,
    SubAdminDistrict,
    DoctorAvailability,
    isDoctorRecordAvailable,
    resolveDoctorConsultationModes,
    canonicalPhone10
} = require('../models/Schemas');
const { isCloudEnv } = require('../config/secrets');
const { sendPushNotification } = require('../services/notificationService');
const { resolveCallerAccessContext } = require('../middleware/auth');
const { parsePaginationParams, paginateArray } = require('../utils/paginationHelper');
const {
    sendNewReferralWhatsApp,
    sendReferralAcceptedWhatsApp,
    sendReferralRejectedWhatsApp,
    sendDoctorReferralAlert,
    sendClinicReferralAlert,
    sendAdminReferralAlert,
    isWhatsAppProviderConfigured,
    getWhatsAppConfigHealth,
    validateAndFormatWhatsAppPhone,
    buildWhatsAppManualShareUrl,
    buildClinicGoogleMapsUrl,
    buildReferralAcceptedWhatsAppMessage,
    hasAcceptedWhatsAppAlreadyBeenDispatched,
    recordManualWhatsAppShareFallback,
    getLatestWhatsAppDeliveryLog,
    getWhatsAppDeliverySummaryForReferral,
    processDeliveryStatusUpdate
} = require('../services/whatsappService');
const {
    getBookingRulesConfig,
    normalizeConsultationType,
    normalizeDateToTimezoneYmd,
    parseClockSlotMinutes,
    validateCanMarkCompleted,
    minutesToClockSlot,
    encodeAppointmentQrWithMeta,
    intervalsOverlap,
    getAppointmentOccupiedInterval,
    getConsultationTimingForType,
} = require('../config/bookingRulesConfig');
const {
    sanitizeSmartSchedule,
    validateSlotAgainstSchedule,
} = require('../services/smartSchedulingEngine');
const { resolveClinicRecordAndDoctorIds } = require('./clinicController');
const { isPatientAuthorizedForDoctor } = require('../utils/doctorPatientAccessHelper');
const {
    resolveStrictClinicScope,
    isPatientAuthorizedForClinic
} = require('../utils/clinicPatientAccessHelper');
const {
    isRecordDeleted,
    isTemporarilyDeactivated,
    getAccountDeletionState,
    isDoctorAccountDeleted,
    isClinicAccountDeleted,
    isPatientAccountDeleted
} = require('../utils/accountStatusHelper');
const {
    extractDoctorContactInfo,
    resolvePublicClinicPhone,
} = require('../utils/doctorContactPrivacyHelper');
const { extractPatientLanguageInfo } = require('../utils/patientLanguageHelper');

/**
 * Helper to extract user ID from authenticated request
 */
const getUserIdFromReq = (req) => {
    if (req.user && req.user.id) return req.user.id;
    if (req.headers && req.headers['x-user-id']) return req.headers['x-user-id'];
    if (req.query && req.query.userId) return req.query.userId;
    return null;
};

const isAdminRoleString = (role) => {
    const r = String(role || '').trim().toLowerCase();
    return r === 'admin' || r === 'sub-admin' || r === 'subadmin' || r === 'sub_admin' || r === 'primaryadmin' || r === 'superadmin' || r === 'super_admin';
};

const isDoctorRoleString = (role) => {
    const r = String(role || '').trim().toLowerCase();
    return r === 'dentist' || r === 'doctor';
};

const isClinicRoleString = (role) => {
    const r = String(role || '').trim().toLowerCase();
    return r === 'clinic' || r === 'clinic_admin' || r === 'clinic_manager';
};

const isSyntheticPatientId = (rawId) => {
    const s = String(rawId || '').trim().toLowerCase();
    return s.startsWith('assoc_') || s.startsWith('ref_pat_');
};

/**
 * Disable HTTP caching/ETag 304 reuse on sensitive user-scoped referral endpoints
 * so switching accounts in a browser never reuses another doctor's cached payload.
 */
const setNoCacheHeaders = (res) => {
    if (res && typeof res.set === 'function') {
        res.set('Cache-Control', 'no-store, no-cache, must-revalidate, private');
        res.set('Pragma', 'no-cache');
        res.set('Expires', '0');
    }
};

/**
 * Resolve authenticated caller identity strictly from verified req.user (JWT / Supabase session).
 * - If a Bearer token was supplied and failed verification (req.user is absent), ALWAYS return null (401).
 * - Never trust frontend-supplied x-user-id headers in development, staging, or production.
 * - Legacy x-user-id header fallback is strictly restricted to NODE_ENV === 'test' unit tests.
 */
const resolveCallerIdentity = async (req) => {
    if (req.user && req.user.id) {
        return {
            id: String(req.user.id).trim(),
            role: String(req.user.role || '').trim(),
            fromJwt: true
        };
    }
    const authHeader = req.headers && (req.headers.authorization || req.headers.Authorization);
    if (authHeader && String(authHeader).trim().toLowerCase().startsWith('bearer ')) {
        // Bearer token was provided but rejected by optionalAuth (invalid/expired signature) — never fall back to x-user-id!
        return null;
    }
    const nodeEnv = String(process.env.NODE_ENV || '').trim().toLowerCase();
    if (isCloudEnv() || nodeEnv !== 'test') {
        return null;
    }
    const headerUserId = (req.headers && req.headers['x-user-id']) ? String(req.headers['x-user-id']).trim() : '';
    if (!headerUserId) return null;

    const user = await User.findById(headerUserId).catch(() => null);
    if (user && user.id) {
        return {
            id: String(user.id).trim(),
            role: String(user.role || '').trim(),
            fromJwt: false
        };
    }
    const doc = await Dentist.findById(headerUserId).catch(() => null)
        || await Dentist.findOne({ user_id: headerUserId }).catch(() => null);
    if (doc) {
        const linkedUser = doc.user_id ? await User.findById(doc.user_id).catch(() => null) : null;
        return {
            id: String(doc.user_id || doc.id || headerUserId).trim(),
            role: String(linkedUser?.role || 'DOCTOR').trim(),
            fromJwt: false
        };
    }
    const clinic = await Clinic.findById(headerUserId).catch(() => null)
        || await Clinic.findOne({ user_id: headerUserId }).catch(() => null);
    if (clinic) {
        return {
            id: String(clinic.user_id || clinic.id || headerUserId).trim(),
            role: 'Clinic',
            fromJwt: false
        };
    }
    return { id: headerUserId, role: '', fromJwt: false };
};

/**
 * Resolve strict IDs (dentists.id & dentists.user_id ONLY) for a single doctor — never clinic or other doctors.
 */
const resolveStrictDoctorIds = async (doctorOrUserId) => {
    const id = String(doctorOrUserId || '').trim();
    const allIds = new Set();
    if (!id) return { dentistId: null, userId: null, allIds };
    allIds.add(id);

    let doc = await Dentist.findById(id).catch(() => null);
    if (!doc) {
        doc = await Dentist.findOne({ user_id: id }).catch(() => null);
    }
    if (doc?.id) allIds.add(String(doc.id).trim());
    if (doc?.user_id) allIds.add(String(doc.user_id).trim());

    return {
        dentistId: doc?.id ? String(doc.id).trim() : null,
        userId: doc?.user_id ? String(doc.user_id).trim() : null,
        allIds
    };
};

/**
 * Strict receiving specialist doctor match:
 * Authoritative receiving specialist ID is `assigned_doctor_id || doctor_id` (NEVER referrer_patient_id or clinic_id).
 */
const getReceivingSpecialistDoctorId = (ref) => {
    if (!ref) return '';
    return String(ref.assigned_doctor_id || ref.doctor_id || '').trim();
};

const isReferralAssignedToDoctor = (ref, doctorIdSet) => {
    if (!ref || !doctorIdSet || doctorIdSet.size === 0) return false;
    const receivingDocId = getReceivingSpecialistDoctorId(ref);
    if (!receivingDocId) return false;
    return doctorIdSet.has(receivingDocId);
};

const isSubAdminRoleString = (role) => {
    const r = String(role || '').trim().toLowerCase();
    return r === 'sub-admin' || r === 'subadmin' || r === 'sub_admin';
};

/**
 * Resolves the patient location for a referral strictly from the REFERRED PATIENT (or REFERRING PATIENT if referred location is absent).
 * NEVER uses doctor_city, doctor_pincode, doctor_location, or clinic location as a substitute for patient district!
 */
const resolveReferralPatientLocationStrict = async (ref) => {
    if (!ref) return {};
    const referredId = ref.referred_patient_id || ref.referred_user_id;
    let referredUser = null;
    if (referredId) {
        referredUser = await User.findById(referredId).catch(() => null);
    } else if (ref.referred_patient_mobile) {
        referredUser = await User.findOne({ phone: ref.referred_patient_mobile }).catch(() => null);
    }

    const hasReferredLoc = Boolean(
        referredUser?.district_id ||
        referredUser?.district ||
        referredUser?.city ||
        referredUser?.pincode ||
        ref.referred_patient_district_id ||
        ref.referred_patient_district ||
        ref.referred_patient_city ||
        ref.referred_patient_pincode
    );

    if (hasReferredLoc) {
        return {
            districtId: referredUser?.district_id || referredUser?.districtId || ref.referred_patient_district_id || null,
            district: referredUser?.district || ref.referred_patient_district || null,
            city: (referredUser?.city && String(referredUser.city).trim()) ? referredUser.city : (ref.referred_patient_city || ''),
            state: (referredUser?.state && String(referredUser.state).trim()) ? referredUser.state : (ref.referred_patient_state || ''),
            pincode: (referredUser?.pincode && String(referredUser.pincode).trim()) ? referredUser.pincode : (ref.referred_patient_pincode || ''),
            device_token: referredUser?.device_token || null
        };
    }

    // Fallback to referring patient (ONLY if the referrer is a Patient, never a Doctor!)
    const referrerId = ref.referrer_patient_id || ref.referrer_id;
    if (referrerId) {
        const referrerUser = await User.findById(referrerId).catch(() => null);
        if (referrerUser && String(referrerUser.role || 'Patient').trim().toLowerCase() === 'patient') {
            return {
                districtId: referrerUser.district_id || referrerUser.districtId || null,
                district: referrerUser.district || null,
                city: referrerUser.city || '',
                state: referrerUser.state || '',
                pincode: referrerUser.pincode || '',
                device_token: referrerUser.device_token || null
            };
        }
    }

    return {};
};

/**
 * Enforce backend RBAC & ownership before reading or mutating a referral record.
 * @returns {Promise<{ ok: true, caller: { id: string, role: string, fromJwt: boolean }, status?: number, message?: string } | { ok: false, status: number, message: string, caller?: any }>}
 */
const authorizeReferralAccess = async (req, ref, { forStatusMutation = false } = {}) => {
    const caller = await resolveCallerIdentity(req);
    if (!caller || !caller.id) {
        return { ok: false, status: 401, message: 'Authentication required to access referral records.' };
    }

    if (isSubAdminRoleString(caller.role)) {
        const assignedDistricts = await SubAdminDistrict.getDistrictsForSubAdmin(caller.id);
        const patientLoc = await resolveReferralPatientLocationStrict(ref);
        const check = SubAdminDistrict.canSubAdminAccessPatientSync(assignedDistricts, patientLoc);
        if (!check.allowed) {
            return {
                ok: false,
                status: 403,
                message: 'Access Denied: You cannot access or manage referrals involving patients outside your assigned district.'
            };
        }
        return { ok: true, caller };
    }

    if (isAdminRoleString(caller.role)) {
        return { ok: true, caller };
    }

    let callerIsDoctor = isDoctorRoleString(caller.role);
    let resolvedDoctorScope = null;
    if (!callerIsDoctor && !isClinicRoleString(caller.role) && !caller.role) {
        resolvedDoctorScope = await resolveStrictDoctorIds(caller.id);
        callerIsDoctor = Boolean(resolvedDoctorScope?.dentistId);
    }

    if (callerIsDoctor) {
        const { allIds } = resolvedDoctorScope || await resolveStrictDoctorIds(caller.id);
        if (isReferralAssignedToDoctor(ref, allIds)) {
            return { ok: true, caller };
        }
        const scope = String(req.query?.scope || '').trim().toLowerCase();
        if (!forStatusMutation && scope !== 'received') {
            const refCreatorIds = [ref.referrer_patient_id, ref.referrer_id].filter(Boolean).map(v => String(v).trim());
            if (refCreatorIds.some(cid => allIds.has(cid))) {
                return { ok: true, caller };
            }
        }
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: You are not authorized to access or update another doctor\'s patient referral.'
        };
    }

    if (isClinicRoleString(caller.role)) {
        const clinicScope = await resolveStrictClinicScope(caller.id);
        const refClinicId = ref.clinic_id ? String(ref.clinic_id).trim() : '';
        const refDocId = getReceivingSpecialistDoctorId(ref);
        const refSenderId = String(ref.referrer_patient_id || ref.referrer_id || '').trim();
        const belongsToDestinationClinic = Boolean(clinicScope?.clinicId) && (
            (refClinicId && refClinicId === String(clinicScope.clinicId)) ||
            (refDocId && clinicScope.doctorIds.has(refDocId))
        );
        const sentByThisClinic = Boolean(refSenderId && clinicScope.allClinicIds.has(refSenderId));

        if (belongsToDestinationClinic && (!forStatusMutation || !sentByThisClinic || refDocId)) {
            return { ok: true, caller };
        }
        if (!forStatusMutation && sentByThisClinic) {
            return { ok: true, caller };
        }
        return {
            ok: false,
            status: 403,
            message: forStatusMutation
                ? 'Access Denied: Only the destination doctor or receiving clinic can update referral status.'
                : 'Access Denied: This referral belongs to another clinic.'
        };
    }

    if (forStatusMutation) {
        return {
            ok: false,
            status: 403,
            message: 'Access Denied: Only the intended specialist doctor or authorized clinic can update referral status.'
        };
    }

    const participantIds = [
        ref.referrer_patient_id,
        ref.referrer_id,
        ref.referred_patient_id,
        ref.referred_user_id
    ].filter(Boolean).map(v => String(v).trim());
    if (participantIds.includes(caller.id)) {
        return { ok: true, caller };
    }

    return {
        ok: false,
        status: 403,
        message: 'Access Denied: You are not authorized to view this referral.'
    };
};

const generateUniqueReferralCode = () => {
    const now = new Date();
    const ymd = `${now.getFullYear()}${String(now.getMonth() + 1).padStart(2, '0')}${String(now.getDate()).padStart(2, '0')}`;
    const rand = crypto.randomBytes(3).toString('hex').toUpperCase();
    return `REF-${ymd}-${rand}`;
};

const extractEmailFromComplaint = (rawComplaint) => {
    const text = String(rawComplaint || '');
    const m = text.match(/(?:^|\n|\|\s*)Friend Email:\s*([^\s|,\n]+@[^\s|,\n]+)/i);
    return m ? m[1].trim() : '';
};

const extractPreferredSlotFromComplaint = (rawComplaint) => {
    const text = String(rawComplaint || '');
    const m = text.match(/(?:^|\n|\|\s*)Preferred Slot:\s*([0-9]{4}-[0-9]{2}-[0-9]{2})\s*@\s*([0-9]{1,2}:[0-9]{2}\s*(?:AM|PM))(?:\s*\(([^)]+)\))?/i);
    if (!m) {
        return { preferredDate: '', preferredTime: '', consultationMode: '' };
    }
    return {
        preferredDate: String(m[1] || '').trim(),
        preferredTime: String(m[2] || '').trim().toUpperCase(),
        consultationMode: m[3] ? normalizeConsultationType(m[3]) : 'In-Person',
    };
};

const formatPreferredSlotMarker = ({ preferredDate, preferredTime, consultationMode }) => {
    const d = String(preferredDate || '').trim();
    const t = String(preferredTime || '').trim();
    if (!d || !t) return '';
    const mode = normalizeConsultationType(consultationMode || 'In-Person');
    return `Preferred Slot: ${d} @ ${t} (${mode})`;
};

const stripEmailMetaFromComplaint = (rawComplaint) => {
    return String(rawComplaint || '')
        .replace(/\s*\|\s*Friend Email:\s*[^\s|,\n]+@[^\s|,\n]+/ig, '')
        .replace(/(?:^|\n)Friend Email:\s*[^\s|,\n]+@[^\s|,\n]+\s*/ig, '')
        .replace(/\s*\|\s*Preferred Slot:\s*[0-9]{4}-[0-9]{2}-[0-9]{2}\s*@\s*[0-9]{1,2}:[0-9]{2}\s*(?:AM|PM)(?:\s*\([^)]+\))?/ig, '')
        .replace(/(?:^|\n)Preferred Slot:\s*[0-9]{4}-[0-9]{2}-[0-9]{2}\s*@\s*[0-9]{1,2}:[0-9]{2}\s*(?:AM|PM)(?:\s*\([^)]+\))?\s*/ig, '')
        .trim();
};

/**
 * Shared real-time slot validation reusing the existing Smart Scheduling Engine,
 * DoctorAvailability, Appointment bookings, and AppointmentSlotLock records.
 */
const validateDoctorSlotForReferral = async ({
    dentistId,
    doctorRecord = null,
    dateYmd,
    timeSlot,
    consultationMode = 'In-Person',
    patientId = null,
}) => {
    const cleanDate = DoctorAvailability.extractDateYmd(dateYmd);
    const cleanSlot = String(timeSlot || '').trim();
    const requestedMode = normalizeConsultationType(consultationMode || 'In-Person');
    if (!cleanDate || !cleanSlot) {
        return { valid: false, status: 400, reason: 'INVALID_SLOT', message: 'Preferred appointment date and time slot are required.' };
    }

    const parsedStart = parseClockSlotMinutes(cleanSlot);
    if (parsedStart === null) {
        return { valid: false, status: 400, reason: 'INVALID_TIME_FORMAT', message: 'Invalid appointment time slot format.' };
    }
    const canonicalSlot = minutesToClockSlot(parsedStart);

    const doc = doctorRecord || (dentistId ? await Dentist.findById(dentistId).catch(() => null) : null);
    if (doc && !isDoctorRecordAvailable(doc)) {
        return {
            valid: false,
            status: 409,
            reason: 'DOCTOR_UNAVAILABLE',
            message: 'Selected doctor is currently unavailable and not accepting appointment slots.'
        };
    }

    const effectiveDentistId = doc?.id || dentistId;
    const rawSchedule = effectiveDentistId ? await DoctorAvailability.getSchedule(effectiveDentistId).catch(() => null) : null;
    const docModes = resolveDoctorConsultationModes(doc, rawSchedule);

    if (doc && docModes.hasExplicitConfiguration) {
        if (requestedMode === 'Online' && !docModes.onlineConsultationEnabled) {
            return {
                valid: false,
                status: 409,
                reason: 'CONSULTATION_MODE_NOT_SUPPORTED',
                message: 'This doctor does not offer Online consultations. Please select In-Person or choose another doctor.'
            };
        }
        if (requestedMode === 'In-Person' && !docModes.inPersonConsultationEnabled) {
            return {
                valid: false,
                status: 409,
                reason: 'CONSULTATION_MODE_NOT_SUPPORTED',
                message: 'This doctor only offers Online consultations and is unavailable for In-Person visits.'
            };
        }
    }

    const rules = getBookingRulesConfig();
    const schedule = sanitizeSmartSchedule({
        ...(rawSchedule || {}),
        ...(doc && docModes.hasExplicitConfiguration ? {
            onlineEnabled: docModes.onlineConsultationEnabled,
            inPersonEnabled: docModes.inPersonConsultationEnabled,
        } : {}),
    });

    const explicitDateRecord = effectiveDentistId
        ? await DoctorAvailability.findOne({ dentist_id: effectiveDentistId, date: cleanDate }).catch(() => null)
        : null;
    const blockedSlots = effectiveDentistId
        ? await DoctorAvailability.getBlockedSlotsForDate(effectiveDentistId, cleanDate).catch(() => [])
        : [];
    const existingDentistAppts = effectiveDentistId
        ? await Appointment.find({ dentistId: effectiveDentistId }).catch(() => [])
        : [];

    const schedValidation = validateSlotAgainstSchedule({
        schedule,
        dateYmd: cleanDate,
        timeSlot: canonicalSlot,
        consultationType: requestedMode,
        activeAppointments: existingDentistAppts,
        blockedSlots,
        explicitDateRecord,
        rulesOverride: rules,
    });

    if (!schedValidation.valid) {
        return {
            valid: false,
            status: schedValidation.status || 409,
            reason: schedValidation.reason || 'SLOT_UNAVAILABLE',
            message: schedValidation.message || 'This time slot is no longer available. Please select another available slot.'
        };
    }

    const timing = schedValidation.timing || {
        consultationType: requestedMode,
        durationMinutes: getConsultationTimingForType(requestedMode, rules).durationMinutes,
        bufferMinutes: getConsultationTimingForType(requestedMode, rules).bufferMinutes,
        startMin: parsedStart,
        consultEndMin: parsedStart + getConsultationTimingForType(requestedMode, rules).durationMinutes,
        occupiedEndMin: parsedStart + getConsultationTimingForType(requestedMode, rules).totalBlockedMinutes,
    };

    // Check active atomic slot locks held by another patient
    if (effectiveDentistId && typeof AppointmentSlotLock?.findActiveForDoctorAndDate === 'function') {
        const activeLocks = await AppointmentSlotLock.findActiveForDoctorAndDate(effectiveDentistId, cleanDate).catch(() => []);
        const conflictingLock = (activeLocks || []).find((lock) => {
            if (patientId && String(lock.patient_id || '') === String(patientId)) return false;
            const lStart = Number(lock.start_min);
            const lEnd = Number(lock.end_min);
            if (Number.isFinite(lStart) && Number.isFinite(lEnd)) {
                return intervalsOverlap(timing.startMin, timing.occupiedEndMin, lStart, lEnd);
            }
            return String(lock.start_time || '').trim().toLowerCase() === canonicalSlot.toLowerCase();
        });
        if (conflictingLock) {
            return {
                valid: false,
                status: 409,
                reason: 'SLOT_LOCKED',
                message: 'This time slot is currently reserved by another patient. Please select another available slot.'
            };
        }
    }

    // Check patient double-booking overlap
    if (patientId) {
        const existingPatientAppts = await Appointment.find({ patientId }).catch(() => []);
        const patientConflict = (existingPatientAppts || []).find((a) => {
            const st = String(a.status || '').toUpperCase();
            if (st === 'CANCELLED' || st === 'CANCELED' || st === 'REJECTED' || st === 'NO_SHOW') return false;
            const aDate = DoctorAvailability.extractDateYmd(a.appointment_date || a.date);
            if (aDate !== cleanDate) return false;
            const occ = getAppointmentOccupiedInterval(a, rules);
            if (occ) {
                return intervalsOverlap(timing.startMin, timing.consultEndMin, occ.startMin, occ.scheduledEndMin);
            }
            return String(a.time_slot || a.timeSlot || '').trim().toLowerCase() === canonicalSlot.toLowerCase();
        });
        if (patientConflict) {
            return {
                valid: false,
                status: 409,
                reason: 'PATIENT_CONFLICT',
                message: `The referred patient already has an appointment booked around ${canonicalSlot} on ${cleanDate}. Please select another slot.`
            };
        }
    }

    return {
        valid: true,
        dateYmd: cleanDate,
        timeSlot: canonicalSlot,
        consultationMode: timing.consultationType || requestedMode,
        timing,
    };
};

const splitReasonAndNotes = (cleanedComplaint) => {
    const raw = String(cleanedComplaint || '').trim();
    if (!raw) return { referralReason: '', notes: '' };
    const idx = raw.search(/\s*\|\s*Notes:\s*/i);
    if (idx === -1) {
        return { referralReason: raw, notes: '' };
    }
    const reason = raw.slice(0, idx).trim();
    const notes = raw.slice(idx).replace(/^\s*\|\s*Notes:\s*/i, '').trim();
    return { referralReason: reason, notes };
};

const notifyReferrerStatusChange = async ({ ref, populated, type, title, message }) => {
    const referrerId = String(ref?.referrer_patient_id || ref?.referrer_id || '').trim();
    if (!referrerId) return;
    const refType = String(populated?.referrerType || '').trim().toLowerCase();
    const recipientRole = refType === 'clinic'
        ? 'Clinic'
        : (refType === 'doctor' ? 'Dentist' : 'Patient');

    const notifiedIds = new Set();
    const sendOnce = async (role, recipientId) => {
        const cleanId = String(recipientId || '').trim();
        if (!cleanId) return;
        const key = `${role}:${cleanId}`;
        if (notifiedIds.has(key)) return;
        notifiedIds.add(key);
        await Notification.create({
            recipient_role: role,
            recipient_id: cleanId,
            referral_id: ref.id,
            type,
            title,
            message
        }).catch(() => { });
    };

    await sendOnce(recipientRole, referrerId);
    if (recipientRole === 'Clinic') {
        const referringClinicScope = await resolveStrictClinicScope(referrerId).catch(() => null);
        if (referringClinicScope?.clinicId) {
            await sendOnce('Clinic', referringClinicScope.clinicId);
        }
        if (referringClinicScope?.clinicUserId) {
            await sendOnce('Clinic', referringClinicScope.clinicUserId);
        }
    }
};

const isValidEmailFormat = (email) => /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(String(email || '').trim());

const formatDisplayReferralId = (ref) => {
    const code = String(ref?.referral_code || ref?.referralCode || '').trim();
    if (code) return code.toUpperCase();
    const rawId = String(ref?.id || '').replace(/[^a-zA-Z0-9]/g, '').toUpperCase();
    if (!rawId) return 'REF-PENDING';
    return `REF-${rawId.slice(0, 8)}`;
};

const formatDoctorDisplayName = (rawName) => {
    let clean = String(rawName || '').trim();
    if (!clean) return '';
    while (
        clean.toLowerCase().startsWith('dr. dr.') ||
        clean.toLowerCase().startsWith('dr. dr ') ||
        clean.toLowerCase().startsWith('dr dr ')
    ) {
        clean = clean.substring(3).trim();
        if (clean.startsWith('.')) clean = clean.substring(1).trim();
    }
    if (!clean.toLowerCase().startsWith('dr.') && !clean.toLowerCase().startsWith('dr ')) {
        clean = `Dr. ${clean}`;
    }
    return clean;
};

/**
 * Resolves the true referring source (Doctor, Clinic, Patient, or Other) strictly from
 * the referral's referrer ID — NEVER falling back to the receiving specialist doctor
 * OR the receiving destination clinic.
 * Missing legacy referrer details safely resolve to 'Not Available' without inventing data.
 */
const resolveReferrerSourceDetails = async (ref, receivingGuard = new Set()) => {
    const receivingDoctorIds = receivingGuard instanceof Set
        ? receivingGuard
        : (receivingGuard?.receivingDoctorIds instanceof Set ? receivingGuard.receivingDoctorIds : new Set());
    const receivingClinicIds = receivingGuard instanceof Set
        ? new Set()
        : (receivingGuard?.receivingClinicIds instanceof Set ? receivingGuard.receivingClinicIds : new Set());

    const referrerId = String(ref?.referrer_patient_id || ref?.referrer_id || '').trim();
    const explicitSnapshotName = String(ref?.referrer_name || ref?.referrer_patient_name || '').trim();
    const explicitSnapshotPhone = String(ref?.referrer_phone || ref?.referrer_patient_phone || '').trim();
    const explicitSnapshotType = String(ref?.referrer_type || ref?.referral_source_type || '').trim();

    const isReceivingEntityId = (id) => {
        const clean = String(id || '').trim();
        if (!clean) return false;
        return receivingDoctorIds.has(clean) || receivingClinicIds.has(clean);
    };

    // Guard: never display the receiving doctor or receiving clinic as the referring source
    if (!referrerId || isReceivingEntityId(referrerId)) {
        return {
            referrerUser: null,
            name: (!referrerId && explicitSnapshotName && explicitSnapshotName.toLowerCase() !== 'patient referrer')
                ? explicitSnapshotName
                : 'Not Available',
            phone: !referrerId ? (explicitSnapshotPhone || '') : '',
            email: '',
            type: (!referrerId && ['Doctor', 'Clinic', 'Patient', 'Other'].includes(explicitSnapshotType))
                ? explicitSnapshotType
                : 'Other',
            clinicName: '',
            specialty: ''
        };
    }

    let referrerUser = await User.findById(referrerId).catch(() => null);
    let referrerDentist = null;
    let referrerClinic = null;

    if (!referrerUser) {
        referrerDentist = await Dentist.findById(referrerId).catch(() => null);
        if (referrerDentist?.user_id) {
            referrerUser = await User.findById(referrerDentist.user_id).catch(() => null);
        }
    } else if (isDoctorRoleString(referrerUser.role)) {
        referrerDentist = await Dentist.findOne({ user_id: referrerUser.id }).catch(() => null);
    }

    if (!referrerDentist) {
        if (!referrerUser) {
            referrerClinic = await Clinic.findById(referrerId).catch(() => null);
            if (referrerClinic?.user_id) {
                referrerUser = await User.findById(referrerClinic.user_id).catch(() => null);
            }
        } else if (isClinicRoleString(referrerUser.role)) {
            referrerClinic = await Clinic.findOne({ user_id: referrerUser.id }).catch(() => null);
        }
    }

    // Secondary guard: if the resolved doctor/clinic/user matches the receiving doctor OR receiving clinic, never expose them as referrer
    const resolvedEntityIds = [
        referrerUser?.id,
        referrerDentist?.id,
        referrerDentist?.user_id,
        referrerClinic?.id,
        referrerClinic?.user_id
    ].filter(Boolean).map((v) => String(v).trim());
    if (resolvedEntityIds.some((id) => isReceivingEntityId(id))) {
        return {
            referrerUser: null,
            name: 'Not Available',
            phone: '',
            email: '',
            type: 'Other',
            clinicName: '',
            specialty: ''
        };
    }

    // 1. Clinic referral source
    if (referrerClinic || isClinicRoleString(referrerUser?.role)) {
        const clinicName = String(
            referrerClinic?.clinic_name ||
            referrerClinic?.name ||
            referrerUser?.name ||
            explicitSnapshotName ||
            ''
        ).trim();
        const clinicPhone = String(
            referrerClinic?.phone ||
            referrerClinic?.users?.phone ||
            referrerUser?.phone ||
            explicitSnapshotPhone ||
            ''
        ).trim();
        return {
            referrerUser,
            name: clinicName || 'Not Available',
            phone: clinicPhone,
            email: String(referrerClinic?.email || referrerClinic?.users?.email || referrerUser?.email || '').trim(),
            type: 'Clinic',
            clinicName: clinicName || '',
            specialty: ''
        };
    }

    // 2. Doctor referral source
    if (referrerDentist || isDoctorRoleString(referrerUser?.role)) {
        const rawName = String(
            referrerUser?.name ||
            referrerDentist?.users?.name ||
            referrerDentist?.name ||
            explicitSnapshotName ||
            ''
        ).trim();
        const docPhone = String(
            referrerUser?.phone ||
            referrerDentist?.users?.phone ||
            referrerDentist?.phone ||
            explicitSnapshotPhone ||
            ''
        ).trim();
        const docClinicName = String(
            referrerDentist?.clinics?.clinic_name ||
            referrerDentist?.clinic_name ||
            ''
        ).trim();
        const docSpecialty = String(
            referrerDentist?.speciality ||
            referrerDentist?.specialty ||
            ''
        ).trim();
        return {
            referrerUser,
            name: rawName ? formatDoctorDisplayName(rawName) : 'Not Available',
            phone: docPhone,
            email: String(referrerUser?.email || referrerDentist?.email || '').trim(),
            type: 'Doctor',
            clinicName: docClinicName,
            specialty: docSpecialty
        };
    }

    // 3. Patient / Individual referral source
    if (referrerUser) {
        const roleLower = String(referrerUser.role || 'patient').trim().toLowerCase();
        const sourceType = (roleLower === 'patient' || roleLower === '') ? 'Patient' : 'Other';
        const personName = String(referrerUser.name || explicitSnapshotName || '').trim();
        const personPhone = String(referrerUser.phone || explicitSnapshotPhone || '').trim();
        return {
            referrerUser,
            name: personName || 'Not Available',
            phone: personPhone,
            email: String(referrerUser.email || '').trim(),
            type: sourceType,
            clinicName: '',
            specialty: ''
        };
    }

    // 4. Legacy / Missing referrer record — never invent details
    return {
        referrerUser: null,
        name: explicitSnapshotName && explicitSnapshotName.toLowerCase() !== 'patient referrer'
            ? explicitSnapshotName
            : 'Not Available',
        phone: explicitSnapshotPhone || '',
        email: '',
        type: ['Doctor', 'Clinic', 'Patient', 'Other'].includes(explicitSnapshotType)
            ? explicitSnapshotType
            : 'Other',
        clinicName: '',
        specialty: ''
    };
};

/**
 * Helper to populate rich referral object with referrer, doctor, clinic, and patient info
 */
const populateReferralData = async (ref) => {
    if (!ref) return null;

    const referrerId = ref.referrer_patient_id || ref.referrer_id;
    const referredId = ref.referred_patient_id || ref.referred_user_id;
    const doctorId = ref.doctor_id || ref.assigned_doctor_id;

    // 1. Fetch Receiving Doctor & Clinic Info first so we can strictly guard against receiving-doctor confusion
    let doctor = null;
    let doctorLinkedUser = null;
    let doctorAccountDeleted = false;
    let clinic = null;
    if (doctorId) {
        doctor = await Dentist.findById(doctorId);
        if (!doctor) {
            doctor = await Dentist.findOne({ user_id: doctorId });
        }
        if (!doctor) {
            const userDoc = await User.findById(doctorId);
            if (userDoc) {
                doctorLinkedUser = userDoc;
                doctor = {
                    id: userDoc.id,
                    user_id: userDoc.id,
                    clinic_id: null,
                    name: userDoc.name,
                    phone: userDoc.phone,
                    city: userDoc.city,
                    pincode: userDoc.pincode,
                    specialty: userDoc.specialty,
                    speciality: userDoc.specialty,
                    clinic_name: userDoc.clinic_name,
                    status: userDoc.status,
                    is_deleted: userDoc.is_deleted,
                    deleted_at: userDoc.deleted_at,
                    clinics: null,
                    clinic_address: '',
                    location: '',
                    languages: userDoc.languages || ['English'],
                    users: userDoc
                };
            }
        } else if (doctor.user_id) {
            doctorLinkedUser = await User.findById(doctor.user_id).catch(() => null);
        }

        if (!doctor) {
            // Historical referral references a doctor who has since been permanently deleted
            doctorAccountDeleted = true;
        } else {
            const hasDocUserId = Boolean(doctor.user_id);
            doctorAccountDeleted = isDoctorAccountDeleted(doctor, doctorLinkedUser, {
                userLookupPerformed: hasDocUserId
            });
        }

        if (ref.clinic_id) {
            clinic = await Clinic.findById(ref.clinic_id).catch(() => null);
        }
        if (!clinic && doctor && doctor.clinic_id) {
            clinic = await Clinic.findById(doctor.clinic_id).catch(() => null);
        }
    }
    if (!clinic && ref.clinic_id) {
        clinic = await Clinic.findById(ref.clinic_id).catch(() => null);
    }
    const candidateClinicNameForLookup = String(ref.doctor_clinic_name || ref.doctorClinicName || doctor?.clinics?.clinic_name || doctor?.clinic_name || '').trim();
    const candidateClinicLookupLower = candidateClinicNameForLookup.toLowerCase();
    if (!clinic && candidateClinicNameForLookup &&
        candidateClinicLookupLower !== 'gs health partner clinic' &&
        candidateClinicLookupLower !== 'gs health practice' &&
        candidateClinicLookupLower !== 'independent practice') {
        const byName = await Clinic.findOne({ clinic_name: candidateClinicNameForLookup }).catch(() => null);
        // Never adopt the referring clinic as the destination clinic
        if (byName && (!referrerId || (String(byName.id) !== String(referrerId) && String(byName.user_id || '') !== String(referrerId)))) {
            clinic = byName;
        }
    }

    const receivingDoctorIds = new Set(
        [doctorId, ref.doctor_id, ref.assigned_doctor_id, doctor?.id, doctor?.user_id]
            .filter(Boolean)
            .map((v) => String(v).trim())
    );
    const receivingClinicIds = new Set(
        [ref.clinic_id, clinic?.id, clinic?.user_id]
            .filter(Boolean)
            .map((v) => String(v).trim())
    );

    // 2. Fetch Actual Referring Source (Doctor, Clinic, Patient, or Other — never the receiving doctor OR receiving clinic)
    const referrerInfo = await resolveReferrerSourceDetails(ref, {
        receivingDoctorIds,
        receivingClinicIds
    });
    const referrer = referrerInfo.referrerUser;
    const referrerAccountDeleted = Boolean(
        referrerId &&
        !receivingDoctorIds.has(referrerId) &&
        !receivingClinicIds.has(referrerId) &&
        ((!referrer && referrerInfo.name === 'Not Available') || (referrer && isRecordDeleted(referrer)))
    );

    // 3. Fetch Existing Referred User if linked (NEVER mutates or deletes historical referral)
    let referredUser = null;
    if (referredId) {
        referredUser = await User.findById(referredId).catch(() => null);
    }
    if (!referredUser && ref.referred_patient_mobile) {
        referredUser = await User.findByMobile(ref.referred_patient_mobile).catch(() => null);
        if (!referredUser) {
            referredUser = await User.findOne({ phone: ref.referred_patient_mobile }).catch(() => null);
        }
    }
    const referredPatientLangInfo = extractPatientLanguageInfo(referredUser, {
        fallbackLanguages: ref.referred_patient_languages ?? ref.patient_languages,
        fallbackPreferredLanguage: ref.referred_patient_preferred_language ?? ref.patient_preferred_language,
    });
    const referredPatientAccountDeleted = Boolean(
        (referredId && !referredUser) ||
        (referredUser && isPatientAccountDeleted(referredUser))
    );

    const clinicName = ref.doctor_clinic_name || ref.doctorClinicName || clinic?.clinic_name || doctor?.clinics?.clinic_name || doctor?.clinic_name || '';
    let rawDocName = ref.doctor_name || ref.doctorName || doctor?.users?.name || doctor?.name || '';
    if (!doctorId && (!rawDocName || rawDocName === 'Doctor' || rawDocName === 'Specialist')) {
        rawDocName = '';
    }
    while (rawDocName.toLowerCase().startsWith('dr. dr.') || rawDocName.toLowerCase().startsWith('dr. dr ') || rawDocName.toLowerCase().startsWith('dr dr ')) {
        rawDocName = rawDocName.substring(3).trim();
        if (rawDocName.startsWith('.')) rawDocName = rawDocName.substring(1).trim();
    }
    const isClinicOnlyReferral = !doctorId && Boolean(ref.clinic_id || clinic?.id) && Boolean(clinicName);
    const formattedDoctorName = isClinicOnlyReferral
        ? clinicName
        : (doctorAccountDeleted && !rawDocName.trim()
            ? 'Account Deleted'
            : ((!rawDocName.trim() || rawDocName.toLowerCase().startsWith('any '))
                ? (rawDocName.trim() || 'Any Available Specialist')
                : ((rawDocName.toLowerCase().startsWith('dr.') || rawDocName.toLowerCase().startsWith('dr '))
                    ? rawDocName
                    : `Dr. ${rawDocName}`)));
    const docSpecialty = doctor?.speciality || doctor?.specialty || ref.required_specialist || 'Specialist Consultation';

    const referrerName = referrerInfo.name;
    const referrerPhone = referrerInfo.phone;
    const referrerEmail = referrerInfo.email;
    const referrerType = referrerInfo.type;

    const patientLocForDistrict = (referredUser || ref.referred_patient_city || ref.referred_patient_pincode)
        ? {
            districtId: referredUser?.district_id || referredUser?.districtId || ref.referred_patient_district_id || null,
            district: referredUser?.district || ref.referred_patient_district || null,
            city: (referredUser?.city && String(referredUser.city).trim()) ? referredUser.city : (ref.referred_patient_city || ''),
            state: (referredUser?.state && String(referredUser.state).trim()) ? referredUser.state : (ref.referred_patient_state || ''),
            pincode: (referredUser?.pincode && String(referredUser.pincode).trim()) ? referredUser.pincode : (ref.referred_patient_pincode || ''),
            device_token: referredUser?.device_token || null
        }
        : (referrer && String(referrer.role || 'Patient').trim().toLowerCase() === 'patient' ? referrer : {});
    const patientDistInfo = District.resolvePatientDistrictStrict(patientLocForDistrict);

    const rawComplaint = ref.clinical_complaint || '';
    const extractedEmail = extractEmailFromComplaint(rawComplaint);
    const extractedSlot = extractPreferredSlotFromComplaint(rawComplaint);
    const strippedComplaint = stripEmailMetaFromComplaint(rawComplaint);
    const preferredAppointmentDate = String(ref.preferred_appointment_date || ref.preferredDate || extractedSlot.preferredDate || '').trim();
    const preferredAppointmentTime = String(ref.preferred_appointment_time || ref.preferredTime || extractedSlot.preferredTime || '').trim();
    const consultationMode = String(ref.consultation_mode || ref.consultationMode || extractedSlot.consultationMode || '').trim() || (preferredAppointmentTime ? 'In-Person' : '');
    const preferredSlotLabel = [preferredAppointmentDate, preferredAppointmentTime].filter(Boolean).join(' • ');
    const { referralReason: parsedReason, notes: parsedNotes } = splitReasonAndNotes(strippedComplaint);
    const resolvedReferralReason = String(ref.referral_reason || parsedReason || strippedComplaint || '').trim();
    const resolvedReferralNotes = String(ref.notes || parsedNotes || '').trim();
    const referredUserEmail = (referredUser?.email && !String(referredUser.email).toLowerCase().endsWith('@dentaguru.internal'))
        ? String(referredUser.email).trim()
        : '';
    const resolvedFriendEmail = String(ref.referred_patient_email || extractedEmail || referredUserEmail || '').trim();
    const displayReferralId = formatDisplayReferralId(ref);
    const destinationType = doctorId ? 'doctor' : ((ref.clinic_id || clinic?.id) ? 'clinic' : 'doctor');
    const resolvedDestinationClinicId = ref.clinic_id || clinic?.id || doctor?.clinic_id || null;

    // Build structured destination clinic address strictly from actual destination clinic / doctor records
    // (never referring clinic, never hardcoded Hyderabad/dummy address)
    const isClinicDistinctFromReferrer = Boolean(clinic) &&
        !(referrerType === 'Clinic' && referrerId && (String(clinic.id) === String(referrerId) || String(clinic.user_id || '') === String(referrerId)));
    const destClinicObj = isClinicDistinctFromReferrer ? clinic : null;

    const destClinicCity = String(destClinicObj?.city || doctor?.city || ref.doctor_city || ref.doctorCity || '').trim();
    const destClinicDistrict = String(destClinicObj?.district || doctor?.district || '').trim();
    const destClinicState = String(destClinicObj?.state || doctor?.state || '').trim();
    const destClinicPincode = String(destClinicObj?.pincode || doctor?.pincode || ref.doctor_pincode || ref.doctorPincode || '').trim();
    const destClinicCountry = String(destClinicObj?.country || (destClinicCity || destClinicState ? 'India' : '')).trim();
    const rawDestAddr = String(
        destClinicObj?.clinic_address ||
        destClinicObj?.location ||
        doctor?.clinic_address ||
        doctor?.clinics?.location ||
        doctor?.location ||
        ref.doctor_location ||
        ref.doctorLocation ||
        ''
    ).trim();

    const rawAddrSegments = rawDestAddr
        ? rawDestAddr.split(',').map((s) => s.trim()).filter(Boolean)
        : [];
    const destClinicBuildingStreet = rawAddrSegments.length > 0 ? rawAddrSegments[0] : '';
    const destClinicAreaLocality = rawAddrSegments.length > 1 &&
        rawAddrSegments[1].toLowerCase() !== destClinicCity.toLowerCase() &&
        rawAddrSegments[1].toLowerCase() !== destClinicState.toLowerCase() &&
        rawAddrSegments[1] !== destClinicPincode
        ? rawAddrSegments[1]
        : '';

    const completeAddrParts = [];
    const pushUniquePart = (val) => {
        const clean = String(val || '').trim();
        if (!clean) return;
        const lower = clean.toLowerCase();
        if (!completeAddrParts.some((p) => p.toLowerCase().includes(lower))) {
            completeAddrParts.push(clean);
        }
    };
    pushUniquePart(rawDestAddr);
    pushUniquePart(destClinicCity);
    if (destClinicDistrict && destClinicDistrict.toLowerCase() !== destClinicCity.toLowerCase()) {
        pushUniquePart(destClinicDistrict);
    }
    pushUniquePart(destClinicState);
    pushUniquePart(destClinicPincode);
    const destClinicCompleteAddress = completeAddrParts.join(', ');

    const docForContact = doctor ? { ...doctor, users: doctor.users || doctorLinkedUser || {} } : null;
    const docContactInfo = extractDoctorContactInfo(docForContact);
    const publicDoctorClinicPhone = docContactInfo.clinicPhoneFormatted || '';

    const resolvedDestClinicContact = resolvePublicClinicPhone({
        clinic: destClinicObj,
        dentistClinic: doctor?.clinics || null,
        dentist: docForContact,
    });
    const destClinicPhone = String(
        resolvedDestClinicContact.clinicPhoneFormatted ||
        publicDoctorClinicPhone ||
        ''
    ).trim();

    const rawDestLat = destClinicObj?.latitude ?? doctor?.latitude ?? null;
    const rawDestLng = destClinicObj?.longitude ?? doctor?.longitude ?? null;
    const destClinicLatitude = rawDestLat !== null && rawDestLat !== '' && Number.isFinite(Number(rawDestLat)) ? Number(rawDestLat) : null;
    const destClinicLongitude = rawDestLng !== null && rawDestLng !== '' && Number.isFinite(Number(rawDestLng)) ? Number(rawDestLng) : null;
    const destClinicPlaceId = String(destClinicObj?.place_id || destClinicObj?.placeId || '').trim();
    const destClinicMapsUrl = buildClinicGoogleMapsUrl({
        latitude: destClinicLatitude,
        longitude: destClinicLongitude,
        placeId: destClinicPlaceId,
        clinicName: clinicName,
    });

    const waLog = await getLatestWhatsAppDeliveryLog(ref.id);
    const waDeliverySummary = await getWhatsAppDeliverySummaryForReferral(ref.id);
    const waConfigHealth = getWhatsAppConfigHealth();
    const effectiveWaStatus = String(ref.whatsapp_status || waLog?.whatsappStatus || 'NotSent').trim();
    const effectiveWaRecipient = String(ref.referred_patient_mobile || referredUser?.phone || waLog?.recipient || '').trim();

    // Fetch linked confirmed appointment so Referral Status & Appointment Status remain cleanly separate
    const linkedApptId = ref.appointment_id || ref.appointmentId || null;
    let linkedAppointment = null;
    if (linkedApptId) {
        if (typeof Appointment.findById === 'function') {
            linkedAppointment = await Appointment.findById(linkedApptId).catch(() => null);
        }
        if (!linkedAppointment && typeof Appointment.find === 'function') {
            const docAppts = doctorId ? await Appointment.find({ dentistId: doctorId }).catch(() => []) : [];
            linkedAppointment = (docAppts || []).find((a) => String(a.id) === String(linkedApptId)) || null;
        }
    }
    const appointmentStatus = String(linkedAppointment?.status || (linkedApptId ? 'CONFIRMED' : '')).trim();
    const confirmedAppointmentDate = String(
        linkedAppointment?.appointment_date ||
        (linkedAppointment?.date ? String(linkedAppointment.date).split('T')[0] : '') ||
        preferredAppointmentDate ||
        ''
    ).trim();
    const confirmedAppointmentTime = String(
        linkedAppointment?.time_slot ||
        linkedAppointment?.timeSlot ||
        preferredAppointmentTime ||
        ''
    ).trim();
    const confirmedConsultationMode = String(
        linkedAppointment?.consultation_type ||
        linkedAppointment?.consultationMode ||
        consultationMode ||
        'In-Person'
    ).trim();
    const statusLowerForAccept = String(ref.status || 'Pending').trim().toLowerCase();
    const isAcceptedLifecycle = statusLowerForAccept === 'accepted' ||
        statusLowerForAccept === 'contacted' ||
        statusLowerForAccept === 'completed';
    const acceptedByDoctorName = isAcceptedLifecycle
        ? (String(waLog?.acceptedByDoctorName || '').trim() || formattedDoctorName)
        : '';
    const acceptedByDoctorId = isAcceptedLifecycle ? (doctorId || null) : null;
    const acceptedWhatsAppPreview = isAcceptedLifecycle
        ? buildReferralAcceptedWhatsAppMessage({
            referredPatientName: ref.referred_patient_name || referredUser?.name || 'Patient',
            doctorName: acceptedByDoctorName || formattedDoctorName,
            clinicName: clinicName || 'GS Health Partner Clinic',
            clinicAddress: destClinicCompleteAddress || 'Address available in GS Health App',
            clinicContactNumber: destClinicPhone,
            confirmedDate: confirmedAppointmentDate || 'To be confirmed',
            confirmedTimeSlot: confirmedAppointmentTime || 'To be confirmed',
            consultationMode: confirmedConsultationMode || 'In-Person',
            appointmentReference: linkedApptId || displayReferralId,
            clinicMapsUrl: destClinicMapsUrl,
        })
        : '';

    return {
        id: ref.id,
        referralId: ref.id,
        displayReferralId,
        referrerPatientId: referrerId,
        referringPatientId: referrerType === 'Patient' ? referrerId : null,
        referrerName,
        referrerPatientName: referrerName,
        referrerPhone,
        referrerPatientPhone: referrerPhone,
        referrerEmail,
        referrerPatientEmail: referrerEmail,
        referrerType,
        referralSourceType: referrerType,
        referrerClinicName: referrerInfo.clinicName || '',
        referrerSpecialty: referrerInfo.specialty || '',
        referringClinicId: referrerType === 'Clinic' ? referrerId : null,
        destinationClinicAddress: destClinicCompleteAddress,
        destinationClinicBuildingStreet: destClinicBuildingStreet,
        destinationClinicAreaLocality: destClinicAreaLocality,
        destinationClinicCity: destClinicCity,
        destinationClinicDistrict: destClinicDistrict,
        destinationClinicState: destClinicState,
        destinationClinicPincode: destClinicPincode,
        destinationClinicCountry: destClinicCountry || 'India',
        destinationClinicLatitude: destClinicLatitude,
        destinationClinicLongitude: destClinicLongitude,
        destinationClinicPlaceId: destClinicPlaceId,
        destinationClinicMapsUrl: destClinicMapsUrl,
        destinationClinicPhone: destClinicPhone,
        referrerAccountDeleted,
        referrerAccountStatus: referrerAccountDeleted ? 'DELETED' : getAccountDeletionState(referrer),

        referredPatientId: referredId || referredUser?.id || null,
        referredPatientName: ref.referred_patient_name || referredUser?.name || (referredPatientAccountDeleted ? 'Account Deleted' : 'Referred Patient'),
        referredPatientMobile: ref.referred_patient_mobile || referredUser?.phone || '',
        referredPatientEmail: resolvedFriendEmail,
        referredPatientAccountDeleted,
        referredPatientAccountStatus: referredPatientAccountDeleted ? 'DELETED' : getAccountDeletionState(referredUser),
        referredPatientAge: ref.referred_patient_age || '',
        referredPatientGender: ref.referred_patient_gender || '',
        referredPatientCity: ref.referred_patient_city || referredUser?.city || '',
        referredPatientState: patientDistInfo.state || ref.referred_patient_state || referredUser?.state || '',
        referredPatientDistrict: patientDistInfo.districtName || '',
        referredPatientDistrictId: patientDistInfo.districtId || null,
        patientDistrictId: patientDistInfo.districtId || null,
        patientDistrict: patientDistInfo.districtName || '',
        patientState: patientDistInfo.state || '',
        districtIdentificationStatus: patientDistInfo.isVerified ? 'VERIFIED' : 'UNVERIFIED',
        referredPatientPincode: ref.referred_patient_pincode || referredUser?.pincode || '',
        referredPatientLocation: ref.referred_patient_location || '',
        referredPatientLanguages: referredPatientLangInfo.languages,
        referredPatientPreferredLanguage: referredPatientLangInfo.preferredLanguage,
        patientLanguages: referredPatientLangInfo.languages,
        patientPreferredLanguage: referredPatientLangInfo.preferredLanguage,

        requiredSpecialist: ref.required_specialist || docSpecialty,
        clinicalComplaint: strippedComplaint,
        referralReason: resolvedReferralReason,
        notes: resolvedReferralNotes,
        preferredDate: preferredAppointmentDate,
        preferredTime: preferredAppointmentTime,
        preferredAppointmentDate,
        preferredAppointmentTime,
        preferredSlotLabel,
        consultationMode,
        appointmentId: linkedApptId,
        appointmentStatus,
        appointmentDate: confirmedAppointmentDate,
        appointmentTime: confirmedAppointmentTime,
        appointmentConsultationMode: confirmedConsultationMode,
        acceptedByDoctorId,
        acceptedByDoctorName,
        patientNotificationStatus: effectiveWaStatus,
        acceptedWhatsAppPreview,

        destinationType,
        destinationClinicId: resolvedDestinationClinicId,
        destinationClinicName: clinicName,
        destinationDoctorId: doctorId || null,
        destinationDoctorName: doctorId ? formattedDoctorName : '',
        receivingDoctorId: doctorId || null,
        receivingSpecialistDoctorId: doctorId || null,
        assignedDoctorId: ref.assigned_doctor_id || doctorId || null,
        referringDoctorId: referrerType === 'Doctor' ? referrerId : null,

        doctorId: doctorId,
        clinicId: resolvedDestinationClinicId,
        doctorName: formattedDoctorName,
        doctorAccountDeleted,
        doctorAccountStatus: doctorAccountDeleted ? 'DELETED' : getAccountDeletionState(doctorLinkedUser || doctor),
        doctorSpecialty: docSpecialty,
        doctorClinicName: clinicName,
        doctorCity: ref.doctor_city || ref.doctorCity || doctor?.city || clinic?.location || '',
        doctorPincode: ref.doctor_pincode || ref.doctorPincode || doctor?.pincode || '',
        doctorLocation: ref.doctor_location || ref.doctorLocation || doctor?.clinic_address || doctor?.clinics?.location || doctor?.location || clinic?.location || '',
        // Strictly public clinic contact number only — NEVER expose doctor's personal/login phone
        doctorPhone: publicDoctorClinicPhone,
        doctorClinicPhone: publicDoctorClinicPhone,
        doctorClinicContactAvailable: docContactInfo.clinicContactAvailable,
        doctorLanguages: doctor?.languages || ['English'],

        status: ref.status || 'Pending',
        referralStatus: ref.status || 'Pending',
        rejectionReason: ref.rejection_reason || null,
        whatsappStatus: effectiveWaStatus,
        whatsappRecipient: effectiveWaRecipient,
        whatsappMessageId: String(waLog?.messageId || '').trim(),
        whatsappSentAt: waLog?.timestamp || null,
        whatsappProvider: String(waLog?.provider || '').trim(),
        whatsappDeliveryMethod: String(waLog?.deliveryMethod || (effectiveWaStatus === 'ManualShareOpened' ? 'manual_whatsapp_link' : (waLog?.provider && waLog.provider !== 'none' ? 'whatsapp_business_api' : 'none'))).trim(),
        whatsappApiStatusCode: waLog?.apiStatusCode != null ? Number(waLog.apiStatusCode) : null,
        whatsappApiResponse: String(waLog?.apiResponseSummary || '').trim(),
        whatsappError: waLog?.error || null,
        whatsappFailureReason: waLog?.failureReason || waLog?.error || null,
        whatsappProviderConfigured: waConfigHealth.readyForDirectSend,
        whatsappManualFallbackUrl: (isAcceptedLifecycle && acceptedWhatsAppPreview && effectiveWaRecipient)
            ? buildWhatsAppManualShareUrl(effectiveWaRecipient, acceptedWhatsAppPreview)
            : '',
        whatsappDeliveryConfirmed: effectiveWaStatus === 'Delivered',
        whatsappDeliverySummary: waDeliverySummary,
        referralDate: ref.referral_date || ref.created_at || new Date().toISOString(),
        createdAt: ref.created_at || new Date().toISOString(),
        updatedAt: ref.updated_at || new Date().toISOString(),

        // Backward compatibility
        referrerId: referrerId,
        referredUserId: referredId,
        referralCode: ref.referral_code || displayReferralId
    };
};

/**
 * 1. CREATE REFERRAL (Patient Refers Another Patient to Doctor)
 * Flow: Patient A (Referrer) -> Patient B (Referred Patient) -> Doctor C (Receiving Doctor)
 */
exports.createReferral = async (req, res) => {
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required: Logged-in user must be the referrer.'
            });
        }
        const bodyReferrerId = String(
            req.body?.referrerPatientId || req.body?.referrerId || req.body?.referrer_patient_id || req.body?.referrer_id || ''
        ).trim();
        const loggedInRawId = String(caller.id).trim();

        // Resolve canonical user ID if a dentist or clinic table ID was passed as referrer
        let loggedInUserId = loggedInRawId;
        let resolvedReferrerUser = null;
        let resolvedReferrerDentist = null;
        let resolvedReferrerClinic = null;
        try {
            resolvedReferrerUser = await User.findById(loggedInRawId);
            if (!resolvedReferrerUser) {
                resolvedReferrerDentist = await Dentist.findById(loggedInRawId);
                if (resolvedReferrerDentist?.user_id) {
                    loggedInUserId = resolvedReferrerDentist.user_id;
                    resolvedReferrerUser = await User.findById(loggedInUserId).catch(() => null);
                }
            }
            if (!resolvedReferrerUser) {
                resolvedReferrerClinic = await Clinic.findById(loggedInRawId).catch(() => null);
                if (resolvedReferrerClinic?.user_id) {
                    loggedInUserId = resolvedReferrerClinic.user_id;
                    resolvedReferrerUser = await User.findById(loggedInUserId).catch(() => null);
                }
            }
        } catch (_) { }

        // Block deleted accounts from acting as a referral source (both soft-delete and permanent-delete)
        const referrerIsSoftDeleted = Boolean(
            (resolvedReferrerUser && isRecordDeleted(resolvedReferrerUser)) ||
            (resolvedReferrerDentist && isRecordDeleted(resolvedReferrerDentist)) ||
            (resolvedReferrerClinic && isRecordDeleted(resolvedReferrerClinic))
        );
        // Memoized once-per-request check so we never run 3 redundant full-table User.find({}) scans.
        let _cachedHasAnyUsers = null;
        const hasUsersInDb = async () => {
            if (_cachedHasAnyUsers !== null) return _cachedHasAnyUsers;
            const anyUsers = await User.find({}).catch(() => []);
            _cachedHasAnyUsers = Array.isArray(anyUsers) && anyUsers.length > 0;
            return _cachedHasAnyUsers;
        };

        let referrerIsPermanentlyDeleted = false;
        if (!resolvedReferrerUser && !resolvedReferrerClinic) {
            if (await hasUsersInDb()) {
                referrerIsPermanentlyDeleted = true;
            }
        }
        if (referrerIsSoftDeleted || referrerIsPermanentlyDeleted) {
            return res.status(403).json({
                success: false,
                code: 'REFERRER_ACCOUNT_DELETED',
                message: 'Deleted accounts cannot submit referrals.'
            });
        }

        const callerIsDoctor = Boolean(
            (caller && isDoctorRoleString(caller.role)) ||
            (resolvedReferrerUser && isDoctorRoleString(resolvedReferrerUser.role))
        );
        const callerIsClinic = Boolean(
            !callerIsDoctor && (
                (caller && isClinicRoleString(caller.role)) ||
                (resolvedReferrerUser && isClinicRoleString(resolvedReferrerUser.role)) ||
                Boolean(resolvedReferrerClinic)
            )
        );
        let callerClinicScope = null;
        if (callerIsClinic) {
            callerClinicScope = await resolveStrictClinicScope(caller?.id || loggedInRawId);
            if (callerClinicScope?.clinicUserId) {
                loggedInUserId = callerClinicScope.clinicUserId;
            } else if (callerClinicScope?.clinicId) {
                loggedInUserId = callerClinicScope.clinicId;
            }
            if (bodyReferrerId && callerClinicScope && !callerClinicScope.allClinicIds.has(bodyReferrerId)) {
                return res.status(403).json({
                    success: false,
                    code: 'CLINIC_REFERRER_MISMATCH',
                    message: 'Access Denied: You cannot submit referrals on behalf of another clinic.'
                });
            }
        }

        // Prevent a logged-in doctor from spoofing another referrer ID in the request payload
        if (callerIsDoctor && caller?.id && bodyReferrerId) {
            const { allIds: callerDocIds } = await resolveStrictDoctorIds(caller.id);
            if (!callerDocIds.has(bodyReferrerId)) {
                return res.status(403).json({
                    success: false,
                    code: 'DOCTOR_REFERRER_MISMATCH',
                    message: 'Access Denied: You cannot submit referrals on behalf of another doctor.'
                });
            }
        }

        // Prevent a logged-in patient from spoofing another patient as the referring patient
        const callerIsAdmin = Boolean(caller && isAdminRoleString(caller.role));
        if (!callerIsDoctor && !callerIsClinic && !callerIsAdmin && caller?.id && bodyReferrerId && bodyReferrerId !== caller.id) {
            return res.status(403).json({
                success: false,
                code: 'PATIENT_REFERRER_MISMATCH',
                message: 'Access Denied: You cannot submit referrals on behalf of another patient.'
            });
        }

        const {
            referredPatientId: rawReferredPatientId,
            referred_patient_id: rawReferredPatientIdSnake,
            patientId: rawPatientId,
            referredPatientName: rawName,
            friendName,
            referredPatientMobile: rawMobile,
            friendMobile,
            referredPatientEmail: rawEmail,
            friendEmail,
            referredPatientAge,
            referredPatientGender,
            referredPatientCity,
            referredPatientPincode,
            referredPatientLocation,
            requiredSpecialist: rawRequiredSpecialist,
            clinicalComplaint: rawComplaint,
            referralReason: rawReferralReason,
            referral_reason: rawReferralReasonSnake,
            notes: rawNotes,
            additionalNotes: rawAdditionalNotes,
            referralMessage,
            isFriendReferral: isFriendFlag,
            isNewPatientReferral: isNewPatientFlag,
            is_new_patient_referral: isNewPatientSnake,
            autoCreateReferredPatient,
            source: referralSource,
            doctorId: rawDoctorId,
            doctor_id: rawDoctorIdSnake,
            assignedDoctorId: rawAssignedDoctorId,
            assigned_doctor_id: rawAssignedDoctorIdSnake,
            destinationDoctorId: rawDestDoctorId,
            receivingDoctorId: rawReceivingDoctorId,
            receiving_doctor_id: rawReceivingDoctorIdSnake,
            receivingSpecialistDoctorId: rawReceivingSpecDoctorId,
            receiving_specialist_doctor_id: rawReceivingSpecDoctorIdSnake,
            clinicId: rawClinicId,
            clinic_id: rawClinicIdSnake,
            destinationClinicId: rawDestClinicId,
            clinicName: incomingExplicitClinicName,
            clinicAddress: incomingExplicitClinicAddress,
            doctorName: incomingDocName,
            doctorClinicName: incomingClinicName,
            doctorLocation: incomingLocation,
            doctorCity: incomingCity,
            doctorPincode: incomingPincode,
            doctorPhone: incomingPhone,
            preferredDate: rawPreferredDate,
            preferred_date: rawPreferredDateSnake,
            preferredAppointmentDate: rawPreferredApptDate,
            preferredTime: rawPreferredTime,
            preferred_time: rawPreferredTimeSnake,
            preferredTimeSlot: rawPreferredTimeSlot,
            preferredAppointmentTime: rawPreferredApptTime,
            consultationMode: rawConsultationMode,
            consultation_mode: rawConsultationModeSnake,
            consultationType: rawConsultationType,
        } = req.body;

        const rawSlotDateInput = String(rawPreferredDate || rawPreferredDateSnake || rawPreferredApptDate || '').trim();
        const rawSlotTimeInput = String(rawPreferredTime || rawPreferredTimeSnake || rawPreferredTimeSlot || rawPreferredApptTime || '').trim();
        const rawConsultModeInput = String(rawConsultationMode || rawConsultationModeSnake || rawConsultationType || '').trim();
        let validatedPreferredDate = rawSlotDateInput ? DoctorAvailability.extractDateYmd(rawSlotDateInput) : '';
        let validatedPreferredTime = rawSlotTimeInput;
        let validatedConsultationMode = rawConsultModeInput ? normalizeConsultationType(rawConsultModeInput) : (rawSlotTimeInput ? 'In-Person' : '');

        const doctorId = rawReceivingSpecDoctorId ||
            rawReceivingSpecDoctorIdSnake ||
            rawReceivingDoctorId ||
            rawReceivingDoctorIdSnake ||
            rawAssignedDoctorId ||
            rawAssignedDoctorIdSnake ||
            rawDoctorId ||
            rawDoctorIdSnake ||
            rawDestDoctorId ||
            '';
        const cleanExplicitClinicId = String(rawClinicId || rawClinicIdSnake || rawDestClinicId || '').trim();
        const effectiveIncomingClinicName = (incomingClinicName || incomingExplicitClinicName || '').toString().trim();
        const effectiveIncomingLocation = (incomingLocation || incomingExplicitClinicAddress || '').toString().trim();

        const explicitReferredPatientId = String(rawReferredPatientId || rawReferredPatientIdSnake || rawPatientId || '').trim();
        const explicitNewPatientRequested = req.body?.isNewPatient === true || req.body?.is_new_patient === true;
        let referredPatientName = (rawName || friendName || '').toString().trim();
        let referredPatientMobile = (rawMobile || friendMobile || '').toString().trim();
        let referredPatientEmail = (rawEmail || friendEmail || '').toString().trim();
        const isFriendReferral = isFriendFlag === true ||
            String(referralSource || '').trim().toLowerCase() === 'favourite_doctor' ||
            autoCreateReferredPatient === false;
        const explicitReason = String(rawReferralReason || rawReferralReasonSnake || '').trim();
        const extraNotes = String(rawNotes || rawAdditionalNotes || '').trim();
        const baseComplaint = explicitReason || String(rawComplaint || referralMessage || '').trim();
        const combinedReasonAndNotes = extraNotes && baseComplaint && !baseComplaint.toLowerCase().includes(extraNotes.toLowerCase())
            ? `${baseComplaint} | Notes: ${extraNotes}`
            : baseComplaint;
        const resolvedComplaint = combinedReasonAndNotes || (isFriendReferral
            ? `Friend referral consultation${incomingDocName ? ' with ' + String(incomingDocName).trim() : ''}`
            : (callerIsDoctor ? 'Specialist referral consultation requested' : ''));
        let requiredSpecialist = String(rawRequiredSpecialist || '').trim() ||
            (callerIsClinic && cleanExplicitClinicId && !doctorId ? 'Clinic Referral' : '');

        let resolvedAge = String(referredPatientAge || (isFriendReferral || callerIsClinic || callerIsDoctor ? 'Not specified' : '')).trim();
        let resolvedGender = String(referredPatientGender || (isFriendReferral || callerIsClinic || callerIsDoctor ? 'Not specified' : '')).trim();
        let resolvedCity = String(referredPatientCity || (isFriendReferral || callerIsClinic || callerIsDoctor ? (incomingCity || 'Not specified') : '')).trim();
        let resolvedPincode = String(referredPatientPincode || (isFriendReferral || callerIsClinic || callerIsDoctor ? (incomingPincode || '000000') : '')).trim();
        let resolvedLocation = String(referredPatientLocation || (isFriendReferral || callerIsClinic || callerIsDoctor ? (incomingLocation || incomingClinicName || resolvedCity || 'Not specified') : '')).trim();

        // STRICT CLINIC-PATIENT OWNERSHIP & AUTO-FILL (runs before name/mobile validation so clinic
        // API callers passing referredPatientId are strictly ownership-checked and auto-populated):
        let clinicOwnershipVerified = false;
        if (callerIsClinic) {
            if (!baseComplaint) {
                return res.status(400).json({ success: false, message: 'Referral Reason is required.' });
            }
            if (!String(doctorId || '').trim() && !cleanExplicitClinicId) {
                return res.status(400).json({ success: false, message: 'Please select a destination clinic or doctor.' });
            }

            if (explicitReferredPatientId && !isSyntheticPatientId(explicitReferredPatientId)) {
                const explicitUserCheck = await User.findById(explicitReferredPatientId).catch(() => null);
                if (!explicitUserCheck || isPatientAccountDeleted(explicitUserCheck)) {
                    return res.status(400).json({
                        success: false,
                        code: 'PATIENT_ACCOUNT_DELETED',
                        message: 'Selected patient account has been deleted and cannot be referred.'
                    });
                }
            }

            const clinicOwnershipCheck = await isPatientAuthorizedForClinic(caller?.id || loggedInUserId, {
                patientId: explicitReferredPatientId,
                mobile: canonicalPhone10(referredPatientMobile) || referredPatientMobile
            }).catch(() => ({ authorized: false, deleted: false, patient: null }));
            if (clinicOwnershipCheck.deleted) {
                return res.status(400).json({
                    success: false,
                    code: 'PATIENT_ACCOUNT_DELETED',
                    message: 'Selected patient account has been deleted and cannot be referred.'
                });
            }
            const allowClinicNewPatient = !explicitReferredPatientId || explicitNewPatientRequested;
            if (!clinicOwnershipCheck.authorized && !allowClinicNewPatient) {
                return res.status(403).json({
                    success: false,
                    code: 'CLINIC_PATIENT_ACCESS_DENIED',
                    message: 'Access Denied: You can only refer patients who are associated with your clinic.'
                });
            }
            clinicOwnershipVerified = true;
            const cp = clinicOwnershipCheck.authorized ? (clinicOwnershipCheck.patient || {}) : {};
            if (!referredPatientName && cp.name) referredPatientName = String(cp.name).trim();
            if (!referredPatientMobile && cp.phone) referredPatientMobile = String(cp.phone).trim();
            if (!referredPatientEmail && cp.email) referredPatientEmail = String(cp.email).trim();
            if (resolvedAge === 'Not specified' && cp.age) resolvedAge = String(cp.age).trim();
            if (resolvedGender === 'Not specified' && cp.gender) resolvedGender = String(cp.gender).trim();
            if (resolvedCity === 'Not specified' && cp.city) resolvedCity = String(cp.city).trim();
            if (resolvedPincode === '000000' && cp.pincode) resolvedPincode = String(cp.pincode).trim();
            if (resolvedLocation === 'Not specified' && (cp.address || cp.city)) {
                resolvedLocation = String(cp.address || cp.city).trim();
            }
        }

        // Mandatory Field Validation
        if (!referredPatientName || referredPatientName.length < 2) {
            return res.status(400).json({ success: false, message: 'Friend / Patient full name is required (at least 2 characters).' });
        }
        if (!referredPatientMobile) {
            return res.status(400).json({ success: false, message: 'Mobile Number is required.' });
        }
        const normalizedMobile10 = canonicalPhone10(referredPatientMobile);
        if (!normalizedMobile10 || !/^[6-9]\d{9}$/.test(normalizedMobile10) && !/^\d{10}$/.test(normalizedMobile10)) {
            return res.status(400).json({ success: false, message: 'Please enter a valid 10-digit mobile number.' });
        }
        if (referredPatientEmail && !isValidEmailFormat(referredPatientEmail)) {
            return res.status(400).json({ success: false, message: 'Please enter a valid email address.' });
        }
        if (!callerIsClinic && !isFriendReferral) {
            if (!resolvedAge) {
                return res.status(400).json({ success: false, message: 'Age is required.' });
            }
            if (!resolvedGender) {
                return res.status(400).json({ success: false, message: 'Gender is required.' });
            }
            if (!resolvedCity) {
                return res.status(400).json({ success: false, message: 'City is required.' });
            }
            if (!resolvedPincode) {
                return res.status(400).json({ success: false, message: 'Pincode is required.' });
            }
            if (!resolvedLocation) {
                return res.status(400).json({ success: false, message: 'Location is required.' });
            }
            if (!resolvedComplaint) {
                return res.status(400).json({ success: false, message: 'Problem / Clinical Complaint is required.' });
            }
        }
        if (!requiredSpecialist || !String(requiredSpecialist).trim()) {
            if (callerIsClinic && String(doctorId || '').trim()) {
                requiredSpecialist = 'Specialist Consultation';
            } else {
                return res.status(400).json({ success: false, message: 'Required Specialist / Category is required.' });
            }
        }

        const cleanDoctorId = doctorId ? String(doctorId).trim() : '';
        if (cleanDoctorId) {
            // Strictly reject deleted (soft or permanently deleted) doctor accounts before checking availability
            let targetReferralDoc = await Dentist.findById(cleanDoctorId).catch(() => null)
                || await Dentist.findOne({ user_id: cleanDoctorId }).catch(() => null);
            let targetDocUser = null;
            if (!targetReferralDoc) {
                const userFallback = await User.findById(cleanDoctorId).catch(() => null);
                if (userFallback && isDoctorRoleString(userFallback.role)) {
                    targetDocUser = userFallback;
                    targetReferralDoc = userFallback;
                }
            } else if (targetReferralDoc.user_id) {
                targetDocUser = await User.findById(targetReferralDoc.user_id).catch(() => null);
            }

            if (!targetReferralDoc) {
                return res.status(400).json({
                    success: false,
                    code: 'DOCTOR_ACCOUNT_DELETED',
                    message: 'Selected doctor account has been deleted and cannot receive referrals.'
                });
            }

            const hasUsersData = targetDocUser !== null || await hasUsersInDb();
            const docIsDeleted = isDoctorAccountDeleted(targetReferralDoc, targetDocUser, {
                userLookupPerformed: Boolean(targetReferralDoc.user_id && hasUsersData)
            });
            if (docIsDeleted) {
                return res.status(400).json({
                    success: false,
                    code: 'DOCTOR_ACCOUNT_DELETED',
                    message: 'Selected doctor account has been deleted and cannot receive referrals.'
                });
            }

            // Enforce Doctor Availability ON/OFF strictly on backend before creating a new referral
            if (!isDoctorRecordAvailable(targetReferralDoc)) {
                return res.status(409).json({
                    success: false,
                    unavailable: true,
                    isAvailable: false,
                    message: 'Selected doctor is currently unavailable for new referrals.'
                });
            }
        }

        if (cleanExplicitClinicId) {
            const targetClinic = await Clinic.findById(cleanExplicitClinicId).catch(() => null)
                || await Clinic.findOne({ user_id: cleanExplicitClinicId }).catch(() => null);
            if (!targetClinic) {
                return res.status(400).json({
                    success: false,
                    code: 'CLINIC_ACCOUNT_DELETED',
                    message: 'Selected clinic account has been deleted and cannot receive referrals.'
                });
            }
            const targetClinicUser = targetClinic.user_id
                ? await User.findById(targetClinic.user_id).catch(() => null)
                : null;
            const hasUsersData = targetClinicUser !== null || await hasUsersInDb();
            if (isClinicAccountDeleted(targetClinic, targetClinicUser, {
                userLookupPerformed: Boolean(targetClinic.user_id && hasUsersData)
            })) {
                return res.status(400).json({
                    success: false,
                    code: 'CLINIC_ACCOUNT_DELETED',
                    message: 'Selected clinic account has been deleted and cannot receive referrals.'
                });
            }
            if (isTemporarilyDeactivated(targetClinic) || (targetClinicUser && isTemporarilyDeactivated(targetClinicUser))) {
                return res.status(409).json({
                    success: false,
                    unavailable: true,
                    code: 'CLINIC_UNAVAILABLE',
                    message: 'Selected clinic is currently inactive and cannot receive new referrals.'
                });
            }
            if (callerIsClinic && callerClinicScope && !cleanDoctorId && (
                callerClinicScope.allClinicIds.has(String(targetClinic.id || '').trim()) ||
                (targetClinic.user_id && callerClinicScope.allClinicIds.has(String(targetClinic.user_id).trim()))
            )) {
                return res.status(400).json({
                    success: false,
                    code: 'SELF_CLINIC_REFERRAL_NOT_ALLOWED',
                    message: 'You cannot refer a patient to your own clinic. Please select another clinic or doctor.'
                });
            }
        }

        const cleanMobile = normalizedMobile10 || referredPatientMobile;

        // STRICT DELETED PATIENT ACCOUNT VALIDATION (applies to ALL callers — Doctor, Clinic, Patient)
        if (explicitReferredPatientId && !isSyntheticPatientId(explicitReferredPatientId)) {
            const explicitUser = await User.findById(explicitReferredPatientId).catch(() => null);
            if (!explicitUser || isPatientAccountDeleted(explicitUser)) {
                return res.status(400).json({
                    success: false,
                    code: 'PATIENT_ACCOUNT_DELETED',
                    message: 'Selected patient account has been deleted and cannot be referred.'
                });
            }
        }
        const phoneMatchedUser = await User.findOne({ phone: cleanMobile }).catch(() => null);
        if (phoneMatchedUser && isPatientAccountDeleted(phoneMatchedUser)) {
            return res.status(400).json({
                success: false,
                code: 'PATIENT_ACCOUNT_DELETED',
                message: 'This patient account has been deleted and cannot be referred.'
            });
        }
        if (referredPatientEmail) {
            const emailMatchedUser = await User.findOne({ email: referredPatientEmail }).catch(() => null);
            if (emailMatchedUser && isPatientAccountDeleted(emailMatchedUser)) {
                return res.status(400).json({
                    success: false,
                    code: 'PATIENT_ACCOUNT_DELETED',
                    message: 'This patient account has been deleted and cannot be referred.'
                });
            }
        }

        // DOCTOR-TO-SPECIALIST REFERRAL VALIDATION:
        // - A logged-in doctor cannot refer to themselves.
        // - When an explicit referredPatientId is supplied, it must belong to a verified patient of this doctor
        //   (blocks cross-doctor patient ID hijacking).
        // - When referring a new or unlisted patient (no explicit referredPatientId, or Add New Patient flow),
        //   deleted accounts are still blocked, while non-associated / unregistered persons are allowed without
        //   creating duplicate patient accounts.
        let authorizedDoctorPatient = null;
        if (callerIsDoctor) {
            if (cleanDoctorId) {
                const { allIds: selfDocIds } = await resolveStrictDoctorIds(loggedInUserId);
                if (selfDocIds.has(cleanDoctorId)) {
                    return res.status(400).json({
                        success: false,
                        code: 'SELF_REFERRAL_NOT_ALLOWED',
                        message: 'You cannot refer a patient to yourself. Please select another specialist.'
                    });
                }
            }
            const ownershipCheck = await isPatientAuthorizedForDoctor(loggedInUserId, {
                patientId: explicitReferredPatientId,
                mobile: cleanMobile
            }).catch(() => ({ authorized: false, deleted: false, patient: null }));
            if (ownershipCheck.deleted) {
                return res.status(400).json({
                    success: false,
                    code: 'PATIENT_ACCOUNT_DELETED',
                    message: 'Selected patient account has been deleted and cannot be referred.'
                });
            }
            const allowUnlistedNewPatient = !explicitReferredPatientId || explicitNewPatientRequested;
            if (!ownershipCheck.authorized && !allowUnlistedNewPatient) {
                return res.status(403).json({
                    success: false,
                    code: 'DOCTOR_PATIENT_ACCESS_DENIED',
                    message: 'Access Denied: You can only refer patients who are associated with your practice.'
                });
            }
            authorizedDoctorPatient = ownershipCheck.authorized ? (ownershipCheck.patient || null) : null;
        }

        // STRICT CLINIC-PATIENT OWNERSHIP ENFORCEMENT (fallback guard if not already verified above):
        if (callerIsClinic && !clinicOwnershipVerified) {
            const clinicOwnershipCheck = await isPatientAuthorizedForClinic(caller?.id || loggedInUserId, {
                patientId: explicitReferredPatientId,
                mobile: cleanMobile
            }).catch(() => ({ authorized: false, deleted: false, patient: null }));
            if (clinicOwnershipCheck.deleted) {
                return res.status(400).json({
                    success: false,
                    code: 'PATIENT_ACCOUNT_DELETED',
                    message: 'Selected patient account has been deleted and cannot be referred.'
                });
            }
            const allowClinicNewPatient = !explicitReferredPatientId || explicitNewPatientRequested;
            if (!clinicOwnershipCheck.authorized && !allowClinicNewPatient) {
                return res.status(403).json({
                    success: false,
                    code: 'CLINIC_PATIENT_ACCESS_DENIED',
                    message: 'Access Denied: You can only refer patients who are associated with your clinic.'
                });
            }
            const cp = clinicOwnershipCheck.authorized ? (clinicOwnershipCheck.patient || {}) : {};
            if (resolvedAge === 'Not specified' && cp.age) resolvedAge = String(cp.age).trim();
            if (resolvedGender === 'Not specified' && cp.gender) resolvedGender = String(cp.gender).trim();
            if (resolvedCity === 'Not specified' && cp.city) resolvedCity = String(cp.city).trim();
            if (resolvedPincode === '000000' && cp.pincode) resolvedPincode = String(cp.pincode).trim();
            if (resolvedLocation === 'Not specified' && (cp.address || cp.city)) {
                resolvedLocation = String(cp.address || cp.city).trim();
            }
        }

        // 1. Duplicate Active Referral Prevention Check (allows repeat referral once previous referral is Completed)
        const existingActive = await Referral.checkDuplicate(
            loggedInUserId,
            cleanMobile,
            cleanDoctorId || null,
            cleanExplicitClinicId || null
        );
        if (existingActive) {
            const targetLabel = cleanDoctorId
                ? 'this doctor'
                : (cleanExplicitClinicId ? 'this clinic' : 'this specialist');
            const activeStatusLabel = String(existingActive.status || 'Pending').trim();
            return res.status(409).json({
                success: false,
                isDuplicate: true,
                code: 'ACTIVE_REFERRAL_EXISTS',
                message: `An active (${activeStatusLabel}) referral for ${referredPatientName} to ${targetLabel} already exists. You can refer again once it is completed.`,
                referral: await populateReferralData(existingActive)
            });
        }

        // 2. Existing Patient Check (only auto-create patient user when NOT a friend referral and NOT a doctor referral)
        let linkedPatientId = null;
        const raw10 = normalizedMobile10;
        const patientEmail = referredPatientEmail || `user_${raw10}@dentaguru.internal`;

        let existingPatientUser = explicitReferredPatientId
            ? await User.findById(explicitReferredPatientId).catch(() => null)
            : null;
        if (!existingPatientUser) {
            existingPatientUser = await User.findOne({ phone: cleanMobile });
        }
        if (!existingPatientUser && referredPatientMobile !== cleanMobile) {
            existingPatientUser = await User.findOne({ phone: referredPatientMobile });
        }
        if (!existingPatientUser && !callerIsDoctor) {
            existingPatientUser = await User.findOne({ email: patientEmail });
        }

        if (existingPatientUser && existingPatientUser.id) {
            linkedPatientId = existingPatientUser.id;
        } else if (callerIsDoctor && authorizedDoctorPatient?.id && !isSyntheticPatientId(authorizedDoctorPatient.id)) {
            linkedPatientId = authorizedDoctorPatient.id;
        } else if (!callerIsDoctor && !isFriendReferral && autoCreateReferredPatient !== false) {
            // Legacy clinical referral flow: register the referred patient into DB 'users' table
            try {
                const newPatientUser = await User.create({
                    name: referredPatientName,
                    email: patientEmail,
                    password: `OTP_SECURE_${crypto.randomBytes(16).toString('hex')}`,
                    phone: raw10,
                    role: 'Patient',
                    city: resolvedCity,
                    pincode: resolvedPincode,
                    state: resolvedLocation,
                    age: resolvedAge,
                    gender: resolvedGender,
                    emergency_contact: cleanMobile,
                });
                if (newPatientUser && newPatientUser.id) {
                    linkedPatientId = newPatientUser.id;
                }
            } catch (err) {
                console.error('⚠️ Could not auto-create referred patient user in DB:', err.message);
            }
        }

        // 3. Fetch Referrer & Doctor Details
        const referrerUser = resolvedReferrerUser || await User.findById(loggedInUserId);
        let referrerName = referrerUser?.name || 'Patient';
        if (referrerUser && isDoctorRoleString(referrerUser.role)) {
            referrerName = formatDoctorDisplayName(referrerName);
        } else if (referrerUser && isClinicRoleString(referrerUser.role)) {
            const refClinic = await Clinic.findOne({ user_id: referrerUser.id }).catch(() => null);
            if (refClinic?.clinic_name) {
                referrerName = String(refClinic.clinic_name).trim();
            }
        }

        let doctor = null;
        if (cleanDoctorId) {
            doctor = await Dentist.findById(cleanDoctorId);
            if (!doctor) doctor = await Dentist.findOne({ user_id: cleanDoctorId });
            if (!doctor) doctor = await Dentist.findOne({ id: cleanDoctorId });
            if (!doctor) {
                const userDoc = await User.findById(cleanDoctorId);
                if (userDoc) {
                    doctor = {
                        id: userDoc.id,
                        user_id: userDoc.id,
                        clinic_id: null,
                        name: userDoc.name,
                        phone: userDoc.phone,
                        city: userDoc.city,
                        pincode: userDoc.pincode,
                        specialty: userDoc.specialty,
                        speciality: userDoc.specialty,
                        clinic_name: userDoc.clinic_name,
                        clinics: null,
                        clinic_address: userDoc.address || '',
                        location: '',
                        languages: userDoc.languages || ['English'],
                        users: userDoc
                    };
                }
            }
        }

        let clinic = null;
        if (cleanExplicitClinicId) {
            clinic = await Clinic.findById(cleanExplicitClinicId).catch(() => null)
                || await Clinic.findOne({ user_id: cleanExplicitClinicId }).catch(() => null);
        }
        if (!clinic && doctor?.clinic_id) {
            clinic = await Clinic.findById(doctor.clinic_id).catch(() => null);
        }
        const candidateClinicName = (effectiveIncomingClinicName || clinic?.clinic_name || doctor?.clinics?.clinic_name || doctor?.clinic_name || '').toString().trim();
        const candidateClinicLower = candidateClinicName.toLowerCase();
        if (!clinic && candidateClinicName &&
            candidateClinicLower !== 'gs health partner clinic' &&
            candidateClinicLower !== 'gs health practice' &&
            candidateClinicLower !== 'independent practice') {
            clinic = await Clinic.findOne({ clinic_name: candidateClinicName }).catch(() => null);
        }
        const resolvedClinicId = clinic?.id || cleanExplicitClinicId || doctor?.clinic_id || null;
        let doctorName = incomingDocName || doctor?.users?.name || doctor?.name || '';
        if (!cleanDoctorId && (!doctorName || doctorName === 'Doctor' || doctorName === 'Specialist')) {
            doctorName = '';
        }
        if (incomingDocName && incomingDocName.trim() && incomingDocName !== 'Dr. Specialist' && incomingDocName !== 'Doctor') {
            doctorName = incomingDocName.trim();
        }
        while (doctorName.toLowerCase().startsWith('dr. dr.') || doctorName.toLowerCase().startsWith('dr. dr ') || doctorName.toLowerCase().startsWith('dr dr ')) {
            doctorName = doctorName.substring(3).trim();
            if (doctorName.startsWith('.')) doctorName = doctorName.substring(1).trim();
        }
        const formattedDoctorName = !doctorName.trim()
            ? (candidateClinicName && resolvedClinicId ? candidateClinicName : 'Any Available Specialist')
            : ((doctorName.toLowerCase().startsWith('dr.') || doctorName.toLowerCase().startsWith('dr '))
                ? doctorName
                : `Dr. ${doctorName}`);
        const doctorClinic = candidateClinicName || '';
        const doctorSpecialty = doctor?.speciality || doctor?.specialty || requiredSpecialist;
        const doctorLocation = effectiveIncomingLocation || doctor?.clinic_address || doctor?.clinics?.location || clinic?.clinic_address || clinic?.address || clinic?.location || '';
        const doctorCity = incomingCity || doctor?.city || clinic?.city || '';
        const doctorPincode = incomingPincode || doctor?.pincode || clinic?.pincode || '';
        const doctorPhone = incomingPhone || doctor?.users?.phone || doctor?.phone || clinic?.phone || '';

        // 3b. Validate preferred appointment slot against real-time doctor availability (does NOT confirm/book appointment yet)
        if (validatedPreferredDate && validatedPreferredTime && (doctor?.id || cleanDoctorId)) {
            const slotCheck = await validateDoctorSlotForReferral({
                dentistId: doctor?.id || cleanDoctorId,
                doctorRecord: doctor,
                dateYmd: validatedPreferredDate,
                timeSlot: validatedPreferredTime,
                consultationMode: validatedConsultationMode || 'In-Person',
                patientId: linkedPatientId,
            });
            if (!slotCheck.valid) {
                return res.status(slotCheck.status || 409).json({
                    success: false,
                    conflict: true,
                    reason: slotCheck.reason || 'SLOT_UNAVAILABLE',
                    message: slotCheck.message || 'The selected time slot is no longer available. Please choose another available slot.'
                });
            }
            validatedPreferredDate = slotCheck.dateYmd;
            validatedPreferredTime = slotCheck.timeSlot;
            validatedConsultationMode = slotCheck.consultationMode;
        }

        // 4. Create Referral Record (store canonical dentist.id & clinic.id so FK, clinic & doctor queries match)
        const canonicalDoctorId = doctor?.id || (cleanDoctorId || null);
        const referralTimestamp = new Date().toISOString();
        const uniqueReferralCode = generateUniqueReferralCode();
        const complaintParts = [resolvedComplaint];
        if (referredPatientEmail) {
            complaintParts.push(`Friend Email: ${referredPatientEmail}`);
        }
        const preferredSlotMarker = formatPreferredSlotMarker({
            preferredDate: validatedPreferredDate,
            preferredTime: validatedPreferredTime,
            consultationMode: validatedConsultationMode,
        });
        if (preferredSlotMarker) {
            complaintParts.push(preferredSlotMarker);
        }
        const storedComplaint = complaintParts.filter(Boolean).join(' | ');
        const newReferralRecord = await Referral.create({
            referrer_patient_id: loggedInUserId,
            referred_patient_id: linkedPatientId,
            referred_user_id: linkedPatientId,
            referrer_id: loggedInUserId,
            referred_patient_name: referredPatientName,
            referred_patient_mobile: cleanMobile,
            referred_patient_age: resolvedAge,
            referred_patient_gender: resolvedGender,
            referred_patient_city: resolvedCity,
            referred_patient_pincode: resolvedPincode,
            referred_patient_location: resolvedLocation,
            required_specialist: String(requiredSpecialist).trim(),
            clinical_complaint: storedComplaint,
            doctor_id: canonicalDoctorId,
            assigned_doctor_id: canonicalDoctorId,
            clinic_id: resolvedClinicId,
            doctor_name: formattedDoctorName,
            doctor_clinic_name: doctorClinic,
            doctor_location: doctorLocation,
            doctor_city: doctorCity,
            doctor_pincode: doctorPincode,
            doctor_phone: doctorPhone,
            referral_code: uniqueReferralCode,
            status: 'Pending',
            whatsapp_status: 'NotSent',
            referral_date: referralTimestamp
        });

        // 5. Create Deduplicated In-App Notifications for Receiving Doctor, Referring Patient, Clinic, Referred Patient & Admin
        const doctorRecipientId = doctor?.user_id || doctor?.id || canonicalDoctorId;
        const refDateOnly = referralTimestamp.split('T')[0];
        const hasNamedClinic = Boolean(resolvedClinicId) &&
            doctorClinic.toLowerCase() !== 'gs health partner clinic' &&
            doctorClinic.toLowerCase() !== 'gs health practice';
        const notifiedKeys = new Set();
        const createUniqueNotification = async (payload) => {
            const key = `${payload.recipient_role}:${payload.recipient_id}:${payload.type}:${payload.referral_id}`;
            if (!payload.recipient_id || notifiedKeys.has(key)) return false;
            notifiedKeys.add(key);
            await Notification.create(payload);
            return true;
        };

        const referrerRoleForNotif = callerIsClinic
            ? 'Clinic'
            : (callerIsDoctor ? 'Dentist' : 'Patient');
        const effectiveReferrerLabel = callerIsClinic && callerClinicScope?.clinicName
            ? callerClinicScope.clinicName
            : referrerName;
        const referrerPhoneSuffix = callerIsClinic && callerClinicScope?.clinicPhone
            ? ` (Contact: ${callerClinicScope.clinicPhone})`
            : '';

        let inAppReferrerNotified = false;
        let inAppDoctorNotified = false;
        let inAppClinicNotified = false;
        try {
            const notifTasks = [];
            const queueNotif = (payload, onCreated) => {
                const key = `${payload.recipient_role}:${payload.recipient_id}:${payload.type}:${payload.referral_id}`;
                if (!payload.recipient_id || notifiedKeys.has(key)) return;
                notifiedKeys.add(key);
                if (onCreated) onCreated();
                notifTasks.push(Notification.create(payload).catch(() => null));
            };

            if (doctorRecipientId) {
                queueNotif({
                    recipient_role: 'Dentist',
                    recipient_id: doctorRecipientId,
                    referral_id: newReferralRecord.id,
                    type: 'NEW_REFERRAL',
                    title: 'New Patient Referral',
                    message: `${effectiveReferrerLabel}${referrerPhoneSuffix} referred ${referredPatientName} (${doctorSpecialty}) — ID: ${uniqueReferralCode}${hasNamedClinic ? ' at ' + doctorClinic : ''} on ${refDateOnly}. Status: Pending.`
                }, () => { inAppDoctorNotified = true; });
            }
            if (loggedInUserId) {
                queueNotif({
                    recipient_role: referrerRoleForNotif,
                    recipient_id: callerIsClinic && callerClinicScope?.clinicId ? callerClinicScope.clinicId : loggedInUserId,
                    referral_id: newReferralRecord.id,
                    type: 'REFERRAL_SUBMITTED',
                    title: 'Referral Submitted Successfully',
                    message: `Your referral for ${referredPatientName} to ${formattedDoctorName} (${doctorSpecialty}) was submitted. Referral ID: ${uniqueReferralCode}.`
                }, () => { inAppReferrerNotified = true; });
                if (callerIsClinic && callerClinicScope?.clinicUserId && callerClinicScope.clinicUserId !== callerClinicScope.clinicId) {
                    queueNotif({
                        recipient_role: 'Clinic',
                        recipient_id: callerClinicScope.clinicUserId,
                        referral_id: newReferralRecord.id,
                        type: 'REFERRAL_SUBMITTED',
                        title: 'Referral Submitted Successfully',
                        message: `Your referral for ${referredPatientName} to ${formattedDoctorName} (${doctorSpecialty}) was submitted. Referral ID: ${uniqueReferralCode}.`
                    });
                }
            }
            const isDestDifferentFromSenderClinic = !callerIsClinic ||
                !callerClinicScope ||
                !callerClinicScope.allClinicIds.has(String(resolvedClinicId || '').trim());
            if (resolvedClinicId && isDestDifferentFromSenderClinic) {
                const clinicNotifMessage = callerIsClinic
                    ? `${effectiveReferrerLabel}${referrerPhoneSuffix} referred patient ${referredPatientName} to ${formattedDoctorName} (${uniqueReferralCode}) on ${refDateOnly}. Status: Pending.`
                    : `${effectiveReferrerLabel} has referred ${formattedDoctorName}, ${doctorSpecialty} for ${referredPatientName} (${uniqueReferralCode}) on ${refDateOnly}. Status: Pending.`;
                queueNotif({
                    recipient_role: 'Clinic',
                    recipient_id: resolvedClinicId,
                    referral_id: newReferralRecord.id,
                    type: 'clinic_new_referral',
                    title: 'New Patient Referral',
                    message: clinicNotifMessage
                }, () => { inAppClinicNotified = true; });
                if (clinic?.user_id && String(clinic.user_id) !== String(resolvedClinicId)) {
                    queueNotif({
                        recipient_role: 'Clinic',
                        recipient_id: clinic.user_id,
                        referral_id: newReferralRecord.id,
                        type: 'clinic_new_referral',
                        title: 'New Patient Referral',
                        message: clinicNotifMessage
                    });
                }
            }
            if (linkedPatientId && String(linkedPatientId) !== String(loggedInUserId)) {
                queueNotif({
                    recipient_role: 'Patient',
                    recipient_id: linkedPatientId,
                    referral_id: newReferralRecord.id,
                    type: 'NEW_REFERRAL',
                    title: 'Specialist Referral Received',
                    message: `${referrerName} referred you for ${doctorSpecialty}${canonicalDoctorId ? ' with ' + formattedDoctorName : ''} (ID: ${uniqueReferralCode}).`
                });
            }
            queueNotif({
                recipient_role: 'Admin',
                recipient_id: 'ALL_ADMINS',
                referral_id: newReferralRecord.id,
                type: 'NEW_REFERRAL',
                title: 'New Patient Referral Submitted',
                message: `${referrerName} referred ${referredPatientName} (${doctorSpecialty})${canonicalDoctorId ? ' to ' + formattedDoctorName : ' (No specific doctor)'} — ID: ${uniqueReferralCode}.`
            });
            await Promise.allSettled(notifTasks);
        } catch (_) { }

        // Multi-device FCM pushes are dispatched automatically via Notification.create -> dispatchNotificationPush.
        // Dispatch WhatsApp / Registered Mobile Alerts (Doctor, Clinic, Admin, Referred Patient) in PARALLEL
        // instead of sequentially so total latency is bounded by the slowest single call (not 4x sequential timeouts).
        let doctorMobileAlert = { success: false, providerConfigured: isWhatsAppProviderConfigured(), whatsappStatus: 'NotAttempted' };
        let clinicMobileAlert = { success: false, providerConfigured: isWhatsAppProviderConfigured(), whatsappStatus: 'NotAttempted' };
        let adminMobileAlert = { success: false, providerConfigured: isWhatsAppProviderConfigured(), whatsappStatus: 'NotAttempted' };
        const destClinicAddressForWa = String(
            clinic?.clinic_address ||
            clinic?.location ||
            doctor?.clinic_address ||
            doctorLocation ||
            ''
        ).trim();
        const publicClinicContactForAlerts = resolvePublicClinicPhone({
            clinic: clinic || null,
            dentistClinic: doctor?.clinics || null,
            dentist: doctor || null,
            explicitClinicPhone: doctorPhone || '',
        }).clinicPhoneFormatted || '';

        const doctorAlertPromise = doctorPhone
            ? sendDoctorReferralAlert({
                referralDbId: newReferralRecord.id,
                doctorPhone,
                doctorName: formattedDoctorName,
                patientName: referredPatientName,
                referrerName: effectiveReferrerLabel,
                specialty: doctorSpecialty,
                clinicName: doctorClinic,
                clinicAddress: destClinicAddressForWa,
                clinicContactNumber: publicClinicContactForAlerts,
                preferredDate: validatedPreferredDate,
                preferredTime: validatedPreferredTime,
                consultationMode: validatedConsultationMode,
                referralDate: refDateOnly,
                referralStatus: 'Pending',
                referralId: uniqueReferralCode
            }).catch(() => doctorMobileAlert)
            : Promise.resolve(doctorMobileAlert);

        const clinicAlertPromise = resolvedClinicId
            ? (async () => {
                try {
                    const clinicUser = clinic?.user_id ? await User.findById(clinic.user_id).catch(() => null) : null;
                    const clinicPhone = clinic?.phone || clinicUser?.phone || '';
                    if (!clinicPhone) return clinicMobileAlert;
                    return await sendClinicReferralAlert({
                        referralDbId: newReferralRecord.id,
                        clinicPhone,
                        clinicName: doctorClinic,
                        clinicAddress: destClinicAddressForWa,
                        clinicContactNumber: publicClinicContactForAlerts || clinicPhone,
                        doctorName: formattedDoctorName,
                        specialty: doctorSpecialty,
                        patientName: referredPatientName,
                        referrerName: effectiveReferrerLabel,
                        preferredDate: validatedPreferredDate,
                        preferredTime: validatedPreferredTime,
                        consultationMode: validatedConsultationMode,
                        referralDate: refDateOnly,
                        referralStatus: 'Pending',
                        referralId: uniqueReferralCode
                    }).catch(() => clinicMobileAlert);
                } catch (_) {
                    return clinicMobileAlert;
                }
            })()
            : Promise.resolve(clinicMobileAlert);

        const adminAlertPromise = (async () => {
            try {
                let configuredAdminPhone = String(process.env.ADMIN_WHATSAPP_NUMBER || process.env.ADMIN_WHATSAPP_PHONE || '').trim();
                if (!configuredAdminPhone) {
                    const adminUsers = await User.find({ role: 'Admin' }).catch(() => []);
                    const activeAdmin = (adminUsers || []).find((u) => u && !isRecordDeleted(u) && String(u.phone || '').replace(/\D/g, '').length >= 10);
                    if (activeAdmin?.phone) configuredAdminPhone = String(activeAdmin.phone).trim();
                }
                if (!configuredAdminPhone) return adminMobileAlert;
                return await sendAdminReferralAlert({
                    referralDbId: newReferralRecord.id,
                    adminPhone: configuredAdminPhone,
                    referralId: uniqueReferralCode,
                    referrerName: effectiveReferrerLabel,
                    patientName: referredPatientName,
                    doctorName: formattedDoctorName,
                    clinicName: doctorClinic,
                    clinicAddress: destClinicAddressForWa,
                    clinicContactNumber: publicClinicContactForAlerts,
                    preferredDate: validatedPreferredDate,
                    preferredTime: validatedPreferredTime,
                    consultationMode: validatedConsultationMode,
                    referralStatus: 'Pending',
                }).catch(() => adminMobileAlert);
            } catch (_) {
                return adminMobileAlert;
            }
        })();

        // 6. Send WhatsApp Notification to the REFERRED PATIENT (never the referrer) unless explicitly opted out
        const explicitOptOut = req.body?.sendWhatsApp === false || req.body?.whatsappConsent === false;
        const wantsWhatsApp = !explicitOptOut && Boolean(cleanMobile);
        const destClinicCityForWa = String(clinic?.city || doctor?.city || doctorCity || '').trim();
        const destClinicDistrictForWa = String(clinic?.district || doctor?.district || '').trim();
        const destClinicStateForWa = String(clinic?.state || doctor?.state || '').trim();
        const destClinicPincodeForWa = String(clinic?.pincode || doctor?.pincode || doctorPincode || '').trim();
        const resolvedWaClinicContact = resolvePublicClinicPhone({
            clinic: clinic || null,
            dentistClinic: doctor?.clinics || null,
            dentist: doctor || null,
            explicitClinicPhone: doctorPhone || '',
        });
        const destClinicPhoneForWa = String(resolvedWaClinicContact.clinicPhoneFormatted || doctorPhone || '').trim();
        const destClinicLatForWa = clinic?.latitude ?? doctor?.latitude ?? null;
        const destClinicLngForWa = clinic?.longitude ?? doctor?.longitude ?? null;
        const destClinicPlaceIdForWa = String(clinic?.place_id || clinic?.placeId || '').trim();
        const destClinicMapsUrlForWa = buildClinicGoogleMapsUrl({
            latitude: destClinicLatForWa,
            longitude: destClinicLngForWa,
            placeId: destClinicPlaceIdForWa,
            clinicName: doctorClinic,
        });

        let waResult = {
            success: false,
            skipped: !wantsWhatsApp,
            whatsappStatus: explicitOptOut ? 'ConsentNotGranted' : 'Pending',
            deliveryConfirmed: false,
            recipient: cleanMobile,
        };
        const patientWaPromise = wantsWhatsApp
            ? (async () => {
                try {
                    const sent = await sendNewReferralWhatsApp({
                        referralDbId: newReferralRecord.id,
                        referralId: uniqueReferralCode,
                        referredPatientName: referredPatientName,
                        referredPatientMobile: cleanMobile,
                        doctorName: formattedDoctorName,
                        doctorSpecialty: doctorSpecialty,
                        clinicName: doctorClinic,
                        doctorClinic: doctorClinic,
                        clinicAddress: destClinicAddressForWa,
                        doctorAddress: destClinicAddressForWa,
                        doctorCity: destClinicCityForWa,
                        doctorDistrict: destClinicDistrictForWa,
                        doctorState: destClinicStateForWa,
                        doctorPincode: destClinicPincodeForWa,
                        clinicContactNumber: destClinicPhoneForWa,
                        doctorPhone: doctorPhone,
                        clinicLatitude: destClinicLatForWa,
                        clinicLongitude: destClinicLngForWa,
                        clinicPlaceId: destClinicPlaceIdForWa,
                        clinicMapsUrl: destClinicMapsUrlForWa,
                        referrerName: effectiveReferrerLabel,
                        referralReason: resolvedComplaint,
                        clinicalComplaint: resolvedComplaint,
                        preferredDate: validatedPreferredDate,
                        preferredTime: validatedPreferredTime,
                        consultationMode: validatedConsultationMode,
                        referralStatus: 'Pending',
                        consentGranted: !explicitOptOut,
                    });

                    const persistedWaStatus = sent?.whatsappStatus || 'Failed';
                    await Referral.findByIdAndUpdate(newReferralRecord.id, {
                        whatsapp_status: persistedWaStatus
                    }).catch(() => null);
                    newReferralRecord.whatsapp_status = persistedWaStatus;
                    return sent;
                } catch (waErr) {
                    console.error('⚠️ WhatsApp notification error (non-fatal):', waErr.message);
                    const failed = {
                        success: false,
                        whatsappStatus: 'Failed',
                        deliveryConfirmed: false,
                        recipient: cleanMobile,
                        error: waErr.message,
                    };
                    await Referral.findByIdAndUpdate(newReferralRecord.id, {
                        whatsapp_status: 'Failed'
                    }).catch(() => null);
                    newReferralRecord.whatsapp_status = 'Failed';
                    return failed;
                }
            })()
            : Promise.resolve(waResult);

        const [docAlertRes, clinicAlertRes, adminAlertRes, patientWaRes, populated] = await Promise.all([
            doctorAlertPromise,
            clinicAlertPromise,
            adminAlertPromise,
            patientWaPromise,
            populateReferralData(newReferralRecord),
        ]);
        doctorMobileAlert = docAlertRes;
        clinicMobileAlert = clinicAlertRes;
        adminMobileAlert = adminAlertRes;
        waResult = patientWaRes;
        populated.whatsappStatus = newReferralRecord.whatsapp_status || populated.whatsappStatus;

        return res.status(201).json({
            success: true,
            message: 'Referral submitted successfully.',
            referral: populated,
            referralId: populated.displayReferralId || populated.id,
            whatsappNotification: waResult,
            notificationStatus: {
                inAppDoctorNotified,
                inAppReferrerNotified,
                inAppClinicNotified,
                externalSmsWhatsappConfigured: isWhatsAppProviderConfigured(),
                doctorMobileAlert,
                clinicMobileAlert,
                adminMobileAlert
            }
        });
    } catch (err) {
        console.error('❌ Error creating referral:', err);
        return res.status(500).json({
            success: false,
            message: 'Failed to create patient referral.'
        });
    }
};

const isReferralForDeletedAccount = (populated) => {
    if (!populated) return true;
    return Boolean(
        populated.referrerAccountDeleted ||
        populated.referredPatientAccountDeleted ||
        populated.doctorAccountDeleted
    );
};

/**
 * 2. GET MY CREATED REFERRALS (Referrer View)
 * Returns referrals created by the logged-in patient + organic stats
 */
exports.getMyReferrals = async (req, res) => {
    setNoCacheHeaders(res);
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to fetch referrals.'
            });
        }
        const callerIsAdmin = isAdminRoleString(caller.role);
        const rawUserId = callerIsAdmin
            ? (getUserIdFromReq(req) || caller.id)
            : caller.id;

        let user = await User.findById(rawUserId);
        let userId = rawUserId;
        if (!user) {
            const doc = await Dentist.findById(rawUserId);
            if (doc?.user_id) {
                userId = doc.user_id;
                user = await User.findById(userId);
            }
        }
        const referralCode = user?.referral_code || `DG-${(user?.name || 'USER').substring(0, 3).toUpperCase()}${user?.phone ? user.phone.slice(-4) : '2026'}`;

        // Fetch patient/doctor referrals created by this user
        const allReferrals = await Referral.find();
        const rawReferrals = allReferrals.filter(r =>
            r.referrer_patient_id === userId ||
            r.referrer_id === userId ||
            r.referrer_patient_id === rawUserId ||
            r.referrer_id === rawUserId
        );
        const populatedResults = await Promise.all(
            rawReferrals.map((ref) => populateReferralData(ref).catch(() => null))
        );
        const populatedList = populatedResults.filter((item) => item && !isReferralForDeletedAccount(item));

        const totalReferred = populatedList.length;
        const pending = populatedList.filter(r => r.status === 'Pending').length;
        const accepted = populatedList.filter(r => r.status === 'Accepted').length;
        const rejected = populatedList.filter(r => r.status === 'Rejected').length;
        const contacted = populatedList.filter(r => r.status === 'Contacted').length;
        const completed = populatedList.filter(r => r.status === 'Completed').length;

        return res.status(200).json({
            success: true,
            referralCode,
            stats: {
                totalReferred,
                registered: accepted + pending + contacted + completed,
                consultationBooked: accepted + completed,
                consultationsCompleted: completed,
                pending,
                accepted,
                rejected,
                contacted,
                completed
            },
            referrals: populatedList
        });
    } catch (err) {
        console.error('❌ Error fetching patient referrals:', err);
        return res.status(500).json({
            success: false,
            message: 'Failed to retrieve referral data.'
        });
    }
};

/**
 * 3. GET DOCTOR REFERRALS (Receiving Specialist Doctor View)
 * Strict Doctor Isolation:
 * - Always resolves logged-in doctor strictly from authenticated token/session (`caller.id`).
 * - Never trusts a frontend-supplied doctorId/userId for non-admin callers.
 * - Returns ONLY referrals where `receiving_specialist_doctor_id = authenticated_logged_in_doctor_id`.
 * - Supports backend-enforced `search`, `status`, and `limit` query filters so Recent Referrals,
 *   View All Referrals, Referral History, Search, and Filters share one strict source of truth.
 */
exports.getDoctorReferrals = async (req, res) => {
    setNoCacheHeaders(res);
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to fetch doctor referrals.'
            });
        }

        const callerIsAdmin = isAdminRoleString(caller.role);
        let callerIsDoctor = isDoctorRoleString(caller.role);

        // If role string is blank on legacy token, verify an actual Dentist profile exists
        if (!callerIsAdmin && !callerIsDoctor && !caller.role) {
            const { dentistId } = await resolveStrictDoctorIds(caller.id);
            callerIsDoctor = Boolean(dentistId);
        }

        if (!callerIsAdmin && !callerIsDoctor) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only authorized doctors can access doctor referrals.'
            });
        }

        const requestedDoctorId = (req.query?.doctorId || req.query?.userId || '').toString().trim();

        let targetLookupId = caller.id;
        if (callerIsAdmin && requestedDoctorId) {
            targetLookupId = requestedDoctorId;
        }

        const { dentistId, userId, allIds: docIdSet } = await resolveStrictDoctorIds(targetLookupId);

        // Reject attempts by Doctor A to pass ?doctorId=<Doctor B> or ?userId=<Doctor B>
        if (!callerIsAdmin && requestedDoctorId && !docIdSet.has(requestedDoctorId)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: You are not authorized to view another doctor\'s patient referrals.'
            });
        }

        // Non-admin doctor must resolve to a valid doctor identity (never query empty/wildcard set)
        const idArray = Array.from(docIdSet).filter(Boolean);
        if (idArray.length === 0) {
            return res.status(200).json({
                success: true,
                count: 0,
                totalCount: 0,
                doctorId: dentistId || userId || caller.id,
                referrals: []
            });
        }

        const scopedReferrals = await Referral.find({ doctor_id: { $in: idArray } });
        const doctorReferrals = (scopedReferrals || []).filter(r => isReferralAssignedToDoctor(r, docIdSet));

        let populated = [];
        for (const r of doctorReferrals) {
            const item = await populateReferralData(r);
            if (item && !isReferralForDeletedAccount(item)) populated.push(item);
        }

        // Optional backend status filter (strictly within this doctor's own referrals)
        const statusFilter = String(req.query?.status || '').trim().toLowerCase();
        if (statusFilter && statusFilter !== 'all') {
            populated = populated.filter(r => String(r.status || '').trim().toLowerCase() === statusFilter);
        }

        // Optional backend search filter (strictly within this doctor's own referrals)
        const searchQuery = String(req.query?.search || req.query?.q || '').trim().toLowerCase();
        if (searchQuery) {
            populated = populated.filter(r =>
                String(r.referredPatientName || '').toLowerCase().includes(searchQuery) ||
                String(r.referredPatientMobile || '').toLowerCase().includes(searchQuery) ||
                String(r.displayReferralId || '').toLowerCase().includes(searchQuery) ||
                String(r.id || '').toLowerCase().includes(searchQuery) ||
                String(r.referrerName || r.referrerPatientName || '').toLowerCase().includes(searchQuery) ||
                String(r.referrerPhone || r.referrerPatientPhone || '').toLowerCase().includes(searchQuery) ||
                String(r.requiredSpecialist || r.doctorSpecialty || '').toLowerCase().includes(searchQuery) ||
                String(r.referralReason || r.clinicalComplaint || '').toLowerCase().includes(searchQuery)
            );
        }

        // Sort newest first consistently across Recent Referrals & View All
        populated.sort((a, b) => {
            const tA = new Date(a.referralDate || a.createdAt || 0).getTime() || 0;
            const tB = new Date(b.referralDate || b.createdAt || 0).getTime() || 0;
            return tB - tA;
        });

        const pageParams = parsePaginationParams(req.query, { defaultLimit: 50 });
        const { items: resultReferrals, pagination } = paginateArray(populated, pageParams);

        return res.status(200).json({
            success: true,
            count: resultReferrals.length,
            totalCount: pagination.total,
            pagination,
            doctorId: dentistId || userId || caller.id,
            referrals: resultReferrals
        });
    } catch (err) {
        console.error('❌ Error fetching doctor referrals:', err);
        return res.status(500).json({
            success: false,
            message: 'Failed to fetch doctor referrals.'
        });
    }
};

/**
 * 3b. GET CLINIC REFERRALS (Incoming + Outgoing Clinic View - Strict Multi-Clinic Isolation)
 */
exports.getClinicReferrals = async (req, res) => {
    setNoCacheHeaders(res);
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to access clinic referrals and contact details.'
            });
        }
        const callerRoleLower = String(caller?.role || req.user?.role || '').trim().toLowerCase();
        const isCallerClinic = isClinicRoleString(callerRoleLower);
        const isCallerAdmin = isAdminRoleString(callerRoleLower);

        if (!isCallerClinic && !isCallerAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only authorized Clinic/Hospital accounts or Admins can access clinic referrals.'
            });
        }

        const requestedClinicId = String(req.query?.clinicId || '').trim();
        const rawClinicIdentifier = isCallerClinic
            ? (caller?.id || req.user?.id)
            : (requestedClinicId || req.query.clinicName || getUserIdFromReq(req));

        if (!rawClinicIdentifier) {
            return res.status(401).json({
                success: false,
                message: 'Authentication or Clinic ID is required to fetch clinic referrals.'
            });
        }

        const strictScope = await resolveStrictClinicScope(rawClinicIdentifier);
        if (isCallerClinic && requestedClinicId && !strictScope.allClinicIds.has(requestedClinicId)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: You can only view referrals belonging to your own clinic.'
            });
        }

        const resolved = strictScope.clinicId
            ? strictScope
            : await resolveClinicRecordAndDoctorIds(rawClinicIdentifier);
        const resolvedClinicId = resolved.clinicId || strictScope.clinicId;
        const resolvedClinicName = resolved.clinicName || strictScope.clinicName || '';
        const clinicDocIds = new Set([
            ...(Array.isArray(resolved.doctorIds) ? resolved.doctorIds : Array.from(resolved.doctorIds || [])),
            ...Array.from(strictScope.doctorIds || [])
        ]);
        const allSenderIds = strictScope.allClinicIds || new Set([resolvedClinicId].filter(Boolean));

        if (!resolvedClinicId && allSenderIds.size === 0) {
            return res.status(200).json({
                success: true,
                count: 0,
                incomingCount: 0,
                outgoingCount: 0,
                clinicId: null,
                clinicName: resolvedClinicName,
                incomingReferrals: [],
                outgoingReferrals: [],
                referrals: []
            });
        }

        const targetClinicLower = resolvedClinicName.toLowerCase();
        const allReferrals = await Referral.find();

        const incomingRaw = [];
        const outgoingRaw = [];

        for (const r of (allReferrals || [])) {
            const refSenderId = String(r.referrer_patient_id || r.referrer_id || '').trim();
            const isOutgoing = Boolean(refSenderId && allSenderIds.has(refSenderId));

            const assignedDocId = getReceivingSpecialistDoctorId(r);
            const docClinicId = String(r.doctor?.clinic_id || '').trim();
            const refClinicName = (r.doctor_clinic_name || r.doctorClinicName || r.doctor?.clinics?.clinic_name || '').toString().trim().toLowerCase();
            const addressedToThisClinic = Boolean(
                (resolvedClinicId && r.clinic_id && String(r.clinic_id) === String(resolvedClinicId)) ||
                (assignedDocId && clinicDocIds.has(assignedDocId)) ||
                (resolvedClinicId && docClinicId && docClinicId === String(resolvedClinicId)) ||
                (targetClinicLower && refClinicName && refClinicName === targetClinicLower)
            );

            if (isOutgoing) {
                outgoingRaw.push(r);
            }
            if (addressedToThisClinic && (!isOutgoing || (assignedDocId && clinicDocIds.has(assignedDocId)))) {
                incomingRaw.push(r);
            }
        }

        const incomingReferrals = [];
        const outgoingReferrals = [];
        const combinedMap = new Map();

        for (const r of incomingRaw) {
            const item = await populateReferralData(r);
            if (item && !isReferralForDeletedAccount(item)) {
                const tagged = { ...item, direction: 'incoming' };
                incomingReferrals.push(tagged);
                combinedMap.set(tagged.id, tagged);
            }
        }
        for (const r of outgoingRaw) {
            const item = await populateReferralData(r);
            if (item && !isReferralForDeletedAccount(item)) {
                const tagged = { ...item, direction: 'outgoing' };
                outgoingReferrals.push(tagged);
                if (!combinedMap.has(tagged.id)) {
                    combinedMap.set(tagged.id, tagged);
                }
            }
        }

        const sortDesc = (a, b) => new Date(b.referralDate || b.createdAt || 0) - new Date(a.referralDate || a.createdAt || 0);
        incomingReferrals.sort(sortDesc);
        outgoingReferrals.sort(sortDesc);
        const allCombinedReferrals = Array.from(combinedMap.values()).sort(sortDesc);

        const hasExplicitPagination = req.query?.page !== undefined || req.query?.limit !== undefined;
        let pagedReferrals = allCombinedReferrals;
        let pagination = null;
        if (hasExplicitPagination) {
            const parsedLimit = Math.min(Math.max(parseInt(String(req.query.limit || 50), 10) || 50, 1), 100);
            const parsedPage = Math.max(parseInt(String(req.query.page || 1), 10) || 1, 1);
            const offset = (parsedPage - 1) * parsedLimit;
            pagedReferrals = allCombinedReferrals.slice(offset, offset + parsedLimit);
            const total = allCombinedReferrals.length;
            const totalPages = total === 0 ? 0 : Math.ceil(total / parsedLimit);
            pagination = {
                page: parsedPage,
                limit: parsedLimit,
                total,
                totalPages,
                hasMore: offset + pagedReferrals.length < total,
            };
        }

        return res.status(200).json({
            success: true,
            count: pagedReferrals.length,
            totalCount: allCombinedReferrals.length,
            incomingCount: incomingReferrals.length,
            outgoingCount: outgoingReferrals.length,
            clinicId: resolvedClinicId,
            clinicName: resolvedClinicName,
            ...(pagination ? { pagination } : {}),
            incomingReferrals,
            outgoingReferrals,
            referrals: pagedReferrals
        });
    } catch (err) {
        console.error('❌ Error fetching clinic referrals:', err);
        return res.status(500).json({
            success: false,
            message: 'Failed to fetch clinic referrals.'
        });
    }
};

/**
 * 4. GET REFERRALS FOR REFERRED PATIENT (Referred Patient View - Section 20)
 */
exports.getReferralsForReferredPatient = async (req, res) => {
    setNoCacheHeaders(res);
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to fetch referred patient referrals.'
            });
        }
        const callerIsAdmin = isAdminRoleString(caller.role);
        const userId = callerIsAdmin
            ? (getUserIdFromReq(req) || caller.id)
            : caller.id;
        let phone = callerIsAdmin ? req.query.phone : null;

        if (userId) {
            const u = await User.findById(userId);
            if (u && u.phone) phone = u.phone;
        }
        if (!userId && !phone) {
            return res.status(200).json({
                success: true,
                count: 0,
                referrals: []
            });
        }

        const allReferrals = await Referral.find();
        const normalizedPhone10 = phone ? String(phone).replace(/[^0-9]/g, '').slice(-10) : '';
        const matching = allReferrals.filter(r => {
            if (userId && (r.referred_patient_id === userId || r.referred_user_id === userId)) return true;
            if (normalizedPhone10.length >= 10 && r.referred_patient_mobile) {
                const refDigits10 = String(r.referred_patient_mobile).replace(/[^0-9]/g, '').slice(-10);
                if (refDigits10 && refDigits10 === normalizedPhone10) return true;
            }
            return false;
        });

        const populated = [];
        for (const r of matching) {
            const item = await populateReferralData(r);
            if (item && !isReferralForDeletedAccount(item)) populated.push(item);
        }

        const pageParams = parsePaginationParams(req.query, { defaultLimit: 50 });
        const { items: pagedReferrals, pagination } = paginateArray(populated, pageParams);

        return res.status(200).json({
            success: true,
            count: pagedReferrals.length,
            totalCount: pagination.total,
            pagination,
            referrals: pagedReferrals
        });
    } catch (err) {
        console.error('❌ Error fetching referred patient referrals:', err);
        return res.status(500).json({
            success: false,
            message: 'Failed to retrieve referrals for patient.'
        });
    }
};

/**
 * 5. GET SINGLE REFERRAL (Section 11 — Enforces Ownership/RBAC)
 */
exports.getReferralById = async (req, res) => {
    setNoCacheHeaders(res);
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to view referral details.'
            });
        }
        const { referralId } = req.params;
        const ref = await Referral.findById(referralId);
        if (!ref) {
            return res.status(404).json({
                success: false,
                message: 'Referral not found.'
            });
        }

        const auth = await authorizeReferralAccess(req, ref, { forStatusMutation: false });
        if (!auth.ok) {
            return res.status(auth.status || 403).json({
                success: false,
                message: auth.message
            });
        }

        const populated = await populateReferralData(ref);
        if (!populated || isReferralForDeletedAccount(populated)) {
            return res.status(404).json({
                success: false,
                message: 'Referral not found.'
            });
        }
        return res.status(200).json({
            success: true,
            referral: populated
        });
    } catch (err) {
        return res.status(500).json({
            success: false,
            message: 'Failed to retrieve referral details.'
        });
    }
};

/**
 * 6. ACCEPT REFERRAL (Intended Doctor or Authorized Clinic Only - Section 12 & 15)
 */
exports.acceptReferral = async (req, res) => {
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({ success: false, message: 'Authentication required to accept referrals.' });
        }
        const { referralId } = req.params;
        const {
            confirmedDate,
            confirmedTimeSlot,
            preferredDate,
            preferredTime,
            consultationMode,
            consultationType,
        } = req.body || {};

        const ref = await Referral.findById(referralId);
        if (!ref) {
            return res.status(404).json({ success: false, message: 'Referral not found.' });
        }

        const auth = await authorizeReferralAccess(req, ref, { forStatusMutation: true });
        if (!auth.ok) {
            return res.status(auth.status || 403).json({ success: false, message: auth.message });
        }

        const currentRefStatus = String(ref.status || '').trim().toLowerCase();
        if (currentRefStatus === 'completed' || currentRefStatus === 'rejected' || currentRefStatus === 'cancelled') {
            return res.status(409).json({
                success: false,
                code: 'REFERRAL_ALREADY_FINALIZED',
                message: `Cannot accept a referral that is already ${ref.status}.`
            });
        }
        if (currentRefStatus === 'accepted') {
            return res.status(409).json({
                success: false,
                code: 'REFERRAL_ALREADY_ACCEPTED',
                message: 'This referral has already been accepted.'
            });
        }

        const extractedSlot = extractPreferredSlotFromComplaint(ref.clinical_complaint || '');
        const hasExplicitPreferredSlot = Boolean(
            confirmedDate || confirmedTimeSlot || preferredDate || preferredTime ||
            ref.preferred_appointment_date || ref.preferred_appointment_time ||
            (extractedSlot.preferredDate && extractedSlot.preferredTime)
        );
        const todayIstYmd = normalizeDateToTimezoneYmd(new Date(), 'Asia/Kolkata') || new Date().toISOString().split('T')[0];
        const targetDateYmd = DoctorAvailability.extractDateYmd(
            confirmedDate || preferredDate || ref.preferred_appointment_date || extractedSlot.preferredDate || todayIstYmd
        ) || todayIstYmd;
        const rawTargetSlot = String(
            confirmedTimeSlot || preferredTime || ref.preferred_appointment_time || extractedSlot.preferredTime || '10:00 AM'
        ).trim();
        const targetMode = normalizeConsultationType(
            consultationMode || consultationType || ref.consultation_mode || extractedSlot.consultationMode || 'In-Person'
        );

        const patientId = ref.referred_patient_id || ref.referred_user_id;
        const doctorId = getReceivingSpecialistDoctorId(ref);
        let docRec = null;
        let docClinicId = ref.clinic_id || null;
        if (doctorId) {
            docRec = await Dentist.findById(doctorId).catch(() => null);
            if (!docClinicId) docClinicId = docRec?.clinic_id || null;
        }

        // 1a. Final real-time slot validation & atomic slot lock + confirmation (prevents double booking!)
        let createdAppointment = null;
        let resolvedSlotDate = targetDateYmd;
        let resolvedSlotTime = rawTargetSlot;
        let resolvedConsultMode = targetMode;

        if (patientId && doctorId && !ref.appointment_id) {
            if (hasExplicitPreferredSlot) {
                const finalCheck = await validateDoctorSlotForReferral({
                    dentistId: doctorId,
                    doctorRecord: docRec,
                    dateYmd: targetDateYmd,
                    timeSlot: rawTargetSlot,
                    consultationMode: targetMode,
                    patientId,
                });
                if (!finalCheck.valid) {
                    return res.status(finalCheck.status || 409).json({
                        success: false,
                        conflict: true,
                        reason: finalCheck.reason || 'SLOT_UNAVAILABLE',
                        message: finalCheck.message || 'The selected time slot is no longer available. Please choose another available time slot before accepting.'
                    });
                }
                resolvedSlotDate = finalCheck.dateYmd;
                resolvedSlotTime = finalCheck.timeSlot;
                resolvedConsultMode = finalCheck.consultationMode;
                const timing = finalCheck.timing;
                const scheduleMeta = {
                    consultationType: resolvedConsultMode,
                    durationMinutes: timing.durationMinutes,
                    bufferMinutes: timing.bufferMinutes,
                    scheduledStartTime: resolvedSlotTime,
                    scheduledEndTime: minutesToClockSlot(timing.consultEndMin),
                    bufferEndTime: minutesToClockSlot(timing.occupiedEndMin),
                    delayMinutes: 0,
                    referralId: ref.id,
                };
                const qrPayload = encodeAppointmentQrWithMeta(`DENTAGURU-REF-${ref.id}-${Date.now()}`, scheduleMeta);
                const treatmentLabel = `${resolvedConsultMode} - ${ref.required_specialist || 'Specialist Consultation'}`;

                if (typeof AppointmentSlotLock?.acquire === 'function' && typeof AppointmentSlotLock?.confirmBooking === 'function') {
                    const lockRes = await AppointmentSlotLock.acquire({
                        dentistId: doctorId,
                        patientId,
                        date: resolvedSlotDate,
                        startTime: resolvedSlotTime,
                        endTime: minutesToClockSlot(timing.occupiedEndMin),
                        startMin: timing.startMin,
                        endMin: timing.occupiedEndMin,
                        consultationType: resolvedConsultMode,
                        releasedSlotId: null,
                        ttlSeconds: 60,
                    });
                    if (!lockRes.success) {
                        return res.status(409).json({
                            success: false,
                            conflict: true,
                            reason: lockRes.reason || 'SLOT_LOCKED',
                            message: lockRes.message || 'This time slot was just reserved. Please select another available slot.'
                        });
                    }
                    const confirmRes = await AppointmentSlotLock.confirmBooking({
                        patientId,
                        dentistId: doctorId,
                        clinicId: docClinicId,
                        date: resolvedSlotDate,
                        timeSlot: resolvedSlotTime,
                        startMin: timing.startMin,
                        durationMinutes: timing.durationMinutes,
                        bufferMinutes: timing.bufferMinutes,
                        consultationType: resolvedConsultMode,
                        treatment: treatmentLabel,
                        status: 'CONFIRMED',
                        qrCodeString: qrPayload,
                        lockId: lockRes.lockId,
                        releasedSlotId: null,
                    });
                    if (!confirmRes.success) {
                        await AppointmentSlotLock.release(lockRes.lockId, patientId).catch(() => { });
                        return res.status(409).json({
                            success: false,
                            conflict: true,
                            reason: confirmRes.reason || 'BOOKING_CONFLICT',
                            message: confirmRes.message || 'This time slot is no longer available. Please choose another available slot.'
                        });
                    }
                    createdAppointment = confirmRes.appointment;
                } else {
                    createdAppointment = await Appointment.create({
                        patient_id: patientId,
                        dentist_id: doctorId,
                        clinic_id: docClinicId,
                        date: `${resolvedSlotDate}T00:00:00.000Z`,
                        appointment_date: resolvedSlotDate,
                        time_slot: resolvedSlotTime,
                        consultation_type: resolvedConsultMode,
                        duration_minutes: timing.durationMinutes,
                        buffer_minutes: timing.bufferMinutes,
                        scheduled_start_min: timing.startMin,
                        treatment: treatmentLabel,
                        status: 'CONFIRMED',
                        qr_code_string: qrPayload,
                        notes: `Referred Patient: ${ref.referred_patient_name} (${ref.referred_patient_mobile}).`
                    });
                }
            } else {
                // Legacy referral without explicit preferred slot
                try {
                    const parsedStart = parseClockSlotMinutes(rawTargetSlot);
                    const safeStartMin = parsedStart !== null ? parsedStart : 600;
                    const safeSlot = parsedStart !== null ? minutesToClockSlot(parsedStart) : '10:00 AM';
                    resolvedSlotTime = safeSlot;
                    createdAppointment = await Appointment.create({
                        patient_id: patientId,
                        dentist_id: doctorId,
                        clinic_id: docClinicId,
                        date: `${resolvedSlotDate}T00:00:00.000Z`,
                        appointment_date: resolvedSlotDate,
                        time_slot: safeSlot,
                        consultation_type: resolvedConsultMode,
                        duration_minutes: 30,
                        buffer_minutes: 10,
                        scheduled_start_min: safeStartMin,
                        treatment: ref.required_specialist || 'Specialist Consultation',
                        status: 'CONFIRMED',
                        notes: `Referred Patient: ${ref.referred_patient_name} (${ref.referred_patient_mobile}). Clinical complaint: ${stripEmailMetaFromComplaint(ref.clinical_complaint || '')}`
                    });
                } catch (apptErr) {
                    console.warn('⚠️ Appointment auto-creation on referral accept notice:', apptErr.message);
                }
            }
        }

        // 1b. Update referral status to Accepted (keeping referral status & appointment status strictly separate)
        const updateFields = {
            status: 'Accepted',
            rejection_reason: null,
            ...(createdAppointment?.id ? { appointment_id: createdAppointment.id } : {}),
        };
        const updated = await Referral.findByIdAndUpdate(referralId, updateFields);

        let populated = await populateReferralData(updated || { ...ref, ...updateFields });
        if (!populated) {
            return res.status(500).json({ success: false, message: 'Failed to populate accepted referral.' });
        }

        // 2. Notify Referrer (Patient, Doctor, or Referring Clinic)
        await notifyReferrerStatusChange({
            ref,
            populated,
            type: 'REFERRAL_ACCEPTED',
            title: 'Referral Accepted',
            message: `Your referral for ${populated.referredPatientName} has been accepted by ${populated.doctorName}${hasExplicitPreferredSlot ? ` (${resolvedSlotDate} at ${resolvedSlotTime})` : ''}.`
        });

        // 3. Respect Rule 5: Do NOT auto-send WhatsApp without explicit notification consent & configured provider.
        //    Doctor reviews & triggers Send WhatsApp explicitly from accepted referral details, unless explicitly opted-in.
        const shouldAutoSendWa = req.body?.autoSendWhatsApp === true &&
            req.body?.whatsappConsent === true &&
            isWhatsAppProviderConfigured();
        let waResult = {
            success: false,
            skipped: true,
            readyForDoctorDispatch: true,
            whatsappStatus: 'Pending',
            deliveryConfirmed: false,
            recipient: populated.referredPatientMobile,
            messagePreview: populated.acceptedWhatsAppPreview,
        };
        if (shouldAutoSendWa) {
            try {
                waResult = await sendReferralAcceptedWhatsApp({
                    referralDbId: ref.id,
                    referralId: populated.displayReferralId || populated.referralCode || ref.id,
                    referredPatientName: populated.referredPatientName,
                    referredPatientMobile: populated.referredPatientMobile,
                    doctorName: populated.doctorName,
                    doctorSpecialty: populated.doctorSpecialty,
                    clinicName: populated.destinationClinicName || populated.doctorClinicName,
                    doctorClinic: populated.doctorClinicName,
                    clinicAddress: populated.destinationClinicAddress,
                    clinicContactNumber: populated.destinationClinicPhone || populated.doctorClinicPhone || populated.doctorPhone,
                    clinicMapsUrl: populated.destinationClinicMapsUrl,
                    confirmedDate: populated.appointmentDate || resolvedSlotDate,
                    confirmedTimeSlot: populated.appointmentTime || resolvedSlotTime,
                    consultationMode: populated.appointmentConsultationMode || resolvedConsultMode,
                    appointmentId: populated.appointmentId || createdAppointment?.id || populated.displayReferralId,
                    acceptedByDoctorName: populated.acceptedByDoctorName || populated.doctorName,
                    consentGranted: true,
                });
                const nextWaStatus = waResult?.whatsappStatus || 'Failed';
                await Referral.findByIdAndUpdate(referralId, { whatsapp_status: nextWaStatus });
                populated = await populateReferralData({ ...(updated || ref), ...updateFields, whatsapp_status: nextWaStatus });
            } catch (waErr) {
                console.error('⚠️ WhatsApp accept alert error (non-fatal):', waErr.message);
            }
        } else {
            await Referral.findByIdAndUpdate(referralId, { whatsapp_status: 'Pending' }).catch(() => null);
            populated = await populateReferralData({ ...(updated || ref), ...updateFields, whatsapp_status: 'Pending' });
        }

        return res.status(200).json({
            success: true,
            message: `Referral for ${populated.referredPatientName} has been accepted.`,
            referral: populated,
            appointment: createdAppointment || null,
            whatsappNotification: waResult
        });
    } catch (err) {
        console.error('❌ Error accepting referral:', err);
        return res.status(500).json({
            success: false,
            message: 'Failed to accept referral.'
        });
    }
};

/**
 * 7. REJECT REFERRAL (Intended Doctor or Authorized Clinic Only - Section 13 & 16)
 */
exports.rejectReferral = async (req, res) => {
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({ success: false, message: 'Authentication required to reject referrals.' });
        }
        const { referralId } = req.params;
        const { rejectionReason, reason } = req.body;
        const finalReason = rejectionReason || reason || 'Doctor is currently unavailable';

        const ref = await Referral.findById(referralId);
        if (!ref) {
            return res.status(404).json({ success: false, message: 'Referral not found.' });
        }

        const auth = await authorizeReferralAccess(req, ref, { forStatusMutation: true });
        if (!auth.ok) {
            return res.status(auth.status || 403).json({ success: false, message: auth.message });
        }

        const currentRefStatus = String(ref.status || '').trim().toLowerCase();
        if (currentRefStatus === 'completed' || currentRefStatus === 'rejected' || currentRefStatus === 'cancelled') {
            return res.status(409).json({
                success: false,
                code: 'REFERRAL_ALREADY_FINALIZED',
                message: `Cannot accept a referral that is already ${ref.status}.`
            });
        }
        if (currentRefStatus === 'accepted') {
            return res.status(409).json({
                success: false,
                code: 'REFERRAL_ALREADY_ACCEPTED',
                message: 'This referral has already been accepted.'
            });
        }

        // 1. Update status to Rejected with reason
        const updated = await Referral.findByIdAndUpdate(referralId, {
            status: 'Rejected',
            rejection_reason: finalReason
        });

        const populated = await populateReferralData(updated || ref);
        if (!populated) {
            return res.status(500).json({ success: false, message: 'Failed to populate rejected referral.' });
        }

        // 2. Notify Referrer (Patient, Doctor, or Referring Clinic)
        await notifyReferrerStatusChange({
            ref,
            populated,
            type: 'REFERRAL_REJECTED',
            title: 'Referral Update',
            message: `Your referral for ${populated.referredPatientName} was not accepted by ${populated.doctorName}.`
        });

        // 3. Send WhatsApp Notification to REFERRED PATIENT (Section 16)
        let waResult = { success: false, whatsappStatus: 'Pending' };
        try {
            waResult = await sendReferralRejectedWhatsApp({
                referralDbId: ref.id,
                referralId: populated.displayReferralId || populated.referralCode || ref.id,
                referredPatientName: populated.referredPatientName,
                referredPatientMobile: populated.referredPatientMobile,
                doctorName: populated.doctorName,
                rejectionReason: finalReason
            });
        } catch (waErr) {
            console.error('⚠️ WhatsApp reject alert error (non-fatal):', waErr.message);
        }

        return res.status(200).json({
            success: true,
            message: `Referral for ${populated.referredPatientName} has been rejected.`,
            referral: populated,
            whatsappNotification: waResult
        });
    } catch (err) {
        console.error('❌ Error rejecting referral:', err);
        return res.status(500).json({
            success: false,
            message: 'Failed to reject referral.'
        });
    }
};

const VALID_REFERRAL_STATUSES = {
    pending: 'Pending',
    accepted: 'Accepted',
    rejected: 'Rejected',
    declined: 'Rejected',
    contacted: 'Contacted',
    completed: 'Completed',
    cancelled: 'Cancelled',
    canceled: 'Cancelled',
};

const REFERRAL_TERMINAL_STATUSES = new Set([
    'completed',
    'consultation_completed',
    'rejected',
    'cancelled',
    'canceled',
    'expired',
]);

const ALLOWED_REFERRAL_TRANSITIONS = {
    pending: new Set(['Accepted', 'Rejected', 'Contacted', 'Completed', 'Cancelled']),
    accepted: new Set(['Contacted', 'Completed', 'Cancelled']),
    consultation_booked: new Set(['Contacted', 'Completed', 'Cancelled']),
    contacted: new Set(['Completed', 'Cancelled']),
};

/**
 * 7b. UPDATE REFERRAL STATUS
 * Enforces explicit forward transition validation:
 *   Pending -> Accepted | Rejected | Contacted | Completed | Cancelled
 *   Accepted / Consultation_Booked -> Contacted | Completed | Cancelled
 *   Contacted -> Completed | Cancelled
 *   Terminal statuses (Completed, Consultation_Completed, Rejected, Cancelled, Expired) -> locked
 */
exports.updateReferralStatus = async (req, res) => {
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({ success: false, message: 'Authentication required to update referral status.' });
        }
        const { referralId } = req.params;
        const rawStatus = String(req.body?.status || '').trim().toLowerCase();
        const normalizedStatus = VALID_REFERRAL_STATUSES[rawStatus];
        if (!normalizedStatus) {
            return res.status(400).json({
                success: false,
                message: 'Invalid referral status. Allowed values: Pending, Accepted, Rejected, Contacted, Completed, Cancelled.',
            });
        }

        const ref = await Referral.findById(referralId);
        if (!ref) {
            return res.status(404).json({ success: false, message: 'Referral not found.' });
        }

        const auth = await authorizeReferralAccess(req, ref, { forStatusMutation: true });
        if (!auth.ok) {
            return res.status(auth.status || 403).json({ success: false, message: auth.message });
        }

        const currentRefStatus = String(ref.status || 'Pending').trim().toLowerCase();
        if (REFERRAL_TERMINAL_STATUSES.has(currentRefStatus)) {
            return res.status(409).json({
                success: false,
                code: 'REFERRAL_ALREADY_FINALIZED',
                message: `Cannot change status because referral is already finalized as '${ref.status}'.`
            });
        }
        if (currentRefStatus === 'accepted' && normalizedStatus === 'Accepted') {
            return res.status(409).json({
                success: false,
                code: 'REFERRAL_ALREADY_ACCEPTED',
                message: 'This referral has already been accepted.'
            });
        }
        if (currentRefStatus === normalizedStatus.toLowerCase()) {
            return res.status(409).json({
                success: false,
                code: 'REFERRAL_STATUS_UNCHANGED',
                message: `Referral is already marked "${normalizedStatus}".`
            });
        }

        const allowedNext = ALLOWED_REFERRAL_TRANSITIONS[currentRefStatus];
        if (allowedNext && !allowedNext.has(normalizedStatus)) {
            return res.status(409).json({
                success: false,
                code: 'INVALID_STATUS_TRANSITION',
                fromStatus: ref.status,
                toStatus: normalizedStatus,
                message: `Invalid referral status transition from '${ref.status}' to '${normalizedStatus}'.`
            });
        }

        let prePopulatedForCompletion = null;
        if (normalizedStatus === 'Completed') {
            const rules = getBookingRulesConfig();
            prePopulatedForCompletion = await populateReferralData(ref).catch(() => null);
            const scheduledDate =
                prePopulatedForCompletion?.appointmentDate ||
                prePopulatedForCompletion?.preferredAppointmentDate ||
                ref.preferred_appointment_date ||
                '';
            const scheduledTime =
                prePopulatedForCompletion?.appointmentTime ||
                prePopulatedForCompletion?.preferredAppointmentTime ||
                ref.preferred_appointment_time ||
                '';
            const completionTimeCheck = validateCanMarkCompleted(
                scheduledDate,
                scheduledTime,
                { timezone: rules.timezone }
            );
            if (!completionTimeCheck.allowed) {
                return res.status(400).json({
                    success: false,
                    code: completionTimeCheck.code,
                    message: completionTimeCheck.message,
                });
            }
        }

        const reason = String(req.body?.rejectionReason || req.body?.reason || '').trim();
        const updatePayload = {
            status: normalizedStatus,
            rejection_reason: normalizedStatus === 'Rejected' ? (reason || 'Unavailable') : null,
        };
        const updated = await Referral.findByIdAndUpdate(referralId, updatePayload);

        // Keep linked appointment in sync so Visit & Completed counts increment together
        if (normalizedStatus === 'Completed') {
            const linkedApptId = String(
                ref.appointment_id || prePopulatedForCompletion?.appointmentId || ''
            ).trim();
            if (linkedApptId) {
                try {
                    const linkedAppt = await Appointment.findById(linkedApptId);
                    const linkedUpper = String(linkedAppt?.status || '').trim().toUpperCase();
                    if (linkedAppt && !['COMPLETED', 'CANCELLED', 'CANCELED', 'REJECTED'].includes(linkedUpper)) {
                        const completedAtIso = new Date().toISOString();
                        await Appointment.findByIdAndUpdate(linkedApptId, {
                            status: 'COMPLETED',
                            actual_end_at: completedAtIso,
                            delay_minutes: 0,
                        });
                        if (AppointmentStatusHistory?.logTransition) {
                            await AppointmentStatusHistory.logTransition({
                                appointmentId: linkedApptId,
                                previousStatus: linkedAppt.status,
                                newStatus: 'COMPLETED',
                                changedByUserId: caller.id || null,
                                changedByRole: caller.role || 'Dentist',
                                reason: 'Linked referral marked Completed',
                            }).catch(() => null);
                        }
                    }
                } catch (syncErr) {
                    console.warn('⚠️ Could not sync linked appointment completion:', syncErr?.message || syncErr);
                }
            }
        }

        const populated = await populateReferralData(updated || { ...ref, ...updatePayload });

        if (populated) {
            await notifyReferrerStatusChange({
                ref,
                populated,
                type: `REFERRAL_${normalizedStatus.toUpperCase()}`,
                title: `Referral ${normalizedStatus}`,
                message: `Your referral for ${populated.referredPatientName} is now marked "${normalizedStatus}".`
            });
        }

        return res.status(200).json({
            success: true,
            message: `Referral status updated to ${normalizedStatus}.`,
            referral: populated,
        });
    } catch (err) {
        console.error('❌ Error updating referral status:', err);
        return res.status(500).json({
            success: false,
            message: 'Failed to update referral status.',
        });
    }
};

/**
 * 8. CHECK PATIENT EXISTS BY MOBILE NUMBER (Section 5)
 */
exports.checkPatientExists = async (req, res) => {
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to check patient details.'
            });
        }

        const phone = req.body.phone || req.body.mobile || req.query.phone || req.query.mobile;
        if (!phone) {
            return res.status(400).json({ success: false, message: 'Phone number is required.' });
        }

        const cleanDigits = String(phone).replace(/[^0-9]/g, '').slice(-10);

        // Doctors may ONLY look up patients legitimately associated with their practice (prevent cross-doctor enumeration)
        if (isDoctorRoleString(caller.role)) {
            const ownershipCheck = await isPatientAuthorizedForDoctor(caller.id, { mobile: cleanDigits });
            if (ownershipCheck.deleted) {
                return res.status(400).json({
                    success: false,
                    exists: false,
                    accountDeleted: true,
                    code: 'PATIENT_ACCOUNT_DELETED',
                    message: 'This patient account has been deleted and cannot be referred.'
                });
            }
            if (!ownershipCheck.authorized || !ownershipCheck.patient) {
                return res.status(403).json({
                    success: false,
                    code: 'DOCTOR_PATIENT_ACCESS_DENIED',
                    message: 'Access Denied: You can only look up patients associated with your practice.'
                });
            }
            const p = ownershipCheck.patient;
            return res.status(200).json({
                success: true,
                exists: true,
                patient: {
                    id: p.id,
                    name: p.name,
                    phone: p.phone,
                    email: p.email || '',
                    city: p.city || '',
                    pincode: p.pincode || ''
                }
            });
        }

        // Clinics may ONLY look up patients legitimately associated with their own clinic
        if (isClinicRoleString(caller.role)) {
            const clinicOwnershipCheck = await isPatientAuthorizedForClinic(caller.id, { mobile: cleanDigits });
            if (clinicOwnershipCheck.deleted) {
                return res.status(400).json({
                    success: false,
                    exists: false,
                    accountDeleted: true,
                    code: 'PATIENT_ACCOUNT_DELETED',
                    message: 'This patient account has been deleted and cannot be referred.'
                });
            }
            if (!clinicOwnershipCheck.authorized || !clinicOwnershipCheck.patient) {
                return res.status(403).json({
                    success: false,
                    code: 'CLINIC_PATIENT_ACCESS_DENIED',
                    message: 'Access Denied: You can only look up patients associated with your clinic.'
                });
            }
            const p = clinicOwnershipCheck.patient;
            return res.status(200).json({
                success: true,
                exists: true,
                patient: {
                    id: p.id,
                    name: p.name,
                    phone: p.phone,
                    email: p.email || '',
                    city: p.city || '',
                    pincode: p.pincode || ''
                }
            });
        }

        const user = await User.findOne({ phone: cleanDigits });

        if (user && isPatientAccountDeleted(user)) {
            return res.status(200).json({
                success: true,
                exists: false,
                accountDeleted: true,
                code: 'PATIENT_ACCOUNT_DELETED',
                message: 'This account has been deleted and cannot be referred.'
            });
        }

        if (user && user.id) {
            if (!isAdminRoleString(caller.role)) {
                return res.status(200).json({
                    success: true,
                    exists: true,
                    message: 'Patient has an existing GS HEALTH account.'
                });
            }
            return res.status(200).json({
                success: true,
                exists: true,
                patient: {
                    id: user.id,
                    name: user.name,
                    phone: user.phone,
                    email: user.email,
                    city: user.city,
                    pincode: user.pincode
                }
            });
        }

        return res.status(200).json({
            success: true,
            exists: false,
            message: 'Patient does not currently have a registered GS HEALTH account.'
        });
    } catch (err) {
        console.error('❌ Error checking patient existence:', err);
        return res.status(500).json({ success: false, message: 'Failed to check patient details.' });
    }
};

/**
 * 9a. CREDENTIAL-FREE WHATSAPP CONFIGURATION STATUS
 * Lets the Doctor/Admin UI know whether direct WhatsApp Business API sending is available
 * without EVER exposing tokens, phone number IDs, or credentials.
 */
exports.getWhatsAppConfigStatus = async (req, res) => {
    setNoCacheHeaders(res);
    const caller = await resolveCallerIdentity(req);
    if (!caller || !caller.id) {
        return res.status(401).json({
            success: false,
            message: 'Authentication required to view WhatsApp integration status.',
        });
    }
    const roleLower = String(caller.role || '').trim().toLowerCase();
    const allowedRoles = new Set([
        'admin', 'primaryadmin', 'primary_admin', 'mainadmin', 'main_admin', 'superadmin', 'super_admin',
        'sub-admin', 'subadmin', 'sub_admin', 'coordinator', 'district_coordinator',
        'doctor', 'dentist', 'clinic', 'clinic_admin', 'clinic_manager'
    ]);
    if (!allowedRoles.has(roleLower)) {
        return res.status(403).json({
            success: false,
            message: 'Access Denied: Only authorized clinical or admin staff can view WhatsApp integration status.',
        });
    }
    const health = getWhatsAppConfigHealth();
    return res.status(200).json({
        success: true,
        ...health,
    });
};

/**
 * 9. NOTIFY WHATSAPP MANUAL TRIGGER (Section 25 — Owner RBAC enforced)
 */
exports.notifyWhatsApp = async (req, res) => {
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({ success: false, message: 'Authentication required to trigger WhatsApp notifications.' });
        }
        const { referralId } = req.params;
        const ref = await Referral.findById(referralId);
        if (!ref) return res.status(404).json({ success: false, message: 'Referral not found' });

        const auth = await authorizeReferralAccess(req, ref, { forStatusMutation: false });
        if (!auth.ok) {
            return res.status(auth.status || 403).json({ success: false, message: auth.message });
        }

        const populated = await populateReferralData(ref);
        const refStatusLower = String(populated.status || '').trim().toLowerCase();
        const requestedMessageType = String(req.body?.messageType || '').trim().toLowerCase();
        const requestedDeliveryMode = String(req.body?.deliveryMode || '').trim().toLowerCase();
        const isManualFallback = requestedDeliveryMode === 'manual_fallback' || req.body?.manualFallback === true;
        const isAcceptedStatus = refStatusLower === 'accepted' || refStatusLower === 'contacted' || refStatusLower === 'completed';
        const isAcceptedFlow = requestedMessageType === 'accepted' || (!requestedMessageType && isAcceptedStatus);

        if (requestedMessageType === 'accepted' && !isAcceptedStatus) {
            return res.status(400).json({
                success: false,
                code: 'REFERRAL_NOT_ACCEPTED',
                message: 'WhatsApp confirmation can only be sent after the doctor accepts the referral.'
            });
        }

        if (req.body?.whatsappConsent === false) {
            return res.status(400).json({
                success: false,
                whatsappStatus: 'ConsentNotGranted',
                message: 'Patient notification consent is required before sending WhatsApp.'
            });
        }

        // Strictly target the REFERRED patient's registered mobile number (never the referring patient's mobile)
        const targetMobile = String(populated.referredPatientMobile || '').trim();
        const phoneValidation = validateAndFormatWhatsAppPhone(targetMobile);
        if (!phoneValidation.valid) {
            return res.status(400).json({
                success: false,
                code: 'INVALID_PATIENT_PHONE',
                whatsappStatus: targetMobile ? 'InvalidPhone' : 'NoRecipientPhone',
                message: phoneValidation.error || 'Referred patient mobile number is invalid or missing.'
            });
        }

        // Manual WhatsApp fallback (`wa.me`) — strictly separated from WhatsApp Business API delivery
        if (isManualFallback) {
            if (!isAcceptedStatus) {
                return res.status(400).json({
                    success: false,
                    code: 'REFERRAL_NOT_ACCEPTED',
                    message: 'Manual WhatsApp sharing is only available after the doctor accepts the referral.'
                });
            }
            const manualMsg = String(req.body?.customMessage || populated.acceptedWhatsAppPreview || '').trim();
            const manualRes = await recordManualWhatsAppShareFallback({
                referralDbId: ref.id,
                referralId: populated.displayReferralId || populated.referralCode || ref.id,
                referredPatientMobile: targetMobile,
                appointmentId: populated.appointmentId || populated.displayReferralId,
                acceptedByDoctorName: populated.acceptedByDoctorName || populated.doctorName,
                messagePreview: manualMsg,
            });
            const existingWaLower = String(ref.whatsapp_status || '').trim().toLowerCase();
            let updatedRef = ref;
            // Never overwrite a verified API 'Sent' or 'Delivered' status with manual share
            if (existingWaLower !== 'sent' && existingWaLower !== 'delivered') {
                updatedRef = await Referral.findByIdAndUpdate(referralId, {
                    whatsapp_status: manualRes.whatsappStatus
                });
            }
            const refreshedPopulated = await populateReferralData(updatedRef || { ...ref, whatsapp_status: manualRes.whatsappStatus });
            return res.status(200).json({
                success: Boolean(manualRes.success),
                manualFallback: true,
                deliveryMethod: 'manual_whatsapp_link',
                waMeUrl: manualRes.waMeUrl,
                whatsappNotification: manualRes,
                referral: refreshedPopulated,
            });
        }

        let waResult;
        if (isAcceptedFlow) {
            // Prevent duplicate messages from repeated button clicks
            const alreadyDispatched = await hasAcceptedWhatsAppAlreadyBeenDispatched(ref.id);
            if (alreadyDispatched && req.body?.forceResend !== true) {
                return res.status(200).json({
                    success: true,
                    deduplicated: true,
                    alreadySent: true,
                    message: 'WhatsApp confirmation was already sent to this patient. Duplicate send prevented.',
                    whatsappNotification: alreadyDispatched,
                    referral: populated,
                });
            }

            waResult = await sendReferralAcceptedWhatsApp({
                referralDbId: ref.id,
                referralId: populated.displayReferralId || populated.referralCode || ref.id,
                referredPatientName: populated.referredPatientName,
                referredPatientMobile: targetMobile,
                doctorName: populated.doctorName,
                doctorSpecialty: populated.doctorSpecialty,
                clinicName: populated.destinationClinicName || populated.doctorClinicName,
                doctorClinic: populated.doctorClinicName,
                clinicAddress: populated.destinationClinicAddress,
                clinicContactNumber: populated.destinationClinicPhone || populated.doctorClinicPhone || populated.doctorPhone,
                clinicMapsUrl: populated.destinationClinicMapsUrl,
                confirmedDate: populated.appointmentDate || populated.preferredAppointmentDate,
                confirmedTimeSlot: populated.appointmentTime || populated.preferredAppointmentTime,
                consultationMode: populated.appointmentConsultationMode || populated.consultationMode || 'In-Person',
                appointmentId: populated.appointmentId || populated.displayReferralId,
                acceptedByDoctorName: populated.acceptedByDoctorName || populated.doctorName,
                customMessage: req.body?.customMessage,
                consentGranted: req.body?.whatsappConsent !== false,
            });
        } else {
            waResult = await sendNewReferralWhatsApp({
                referralDbId: ref.id,
                referralId: populated.displayReferralId,
                referredPatientName: populated.referredPatientName,
                referredPatientMobile: targetMobile,
                doctorName: populated.doctorName,
                doctorSpecialty: populated.doctorSpecialty,
                clinicName: populated.destinationClinicName || populated.doctorClinicName,
                doctorClinic: populated.destinationClinicName || populated.doctorClinicName,
                clinicAddress: populated.destinationClinicAddress,
                doctorAddress: populated.destinationClinicAddress,
                doctorCity: populated.destinationClinicCity,
                doctorDistrict: populated.destinationClinicDistrict,
                doctorState: populated.destinationClinicState,
                doctorPincode: populated.destinationClinicPincode,
                clinicContactNumber: populated.destinationClinicPhone || populated.doctorPhone,
                doctorPhone: populated.doctorPhone,
                clinicLatitude: populated.destinationClinicLatitude,
                clinicLongitude: populated.destinationClinicLongitude,
                clinicPlaceId: populated.destinationClinicPlaceId,
                clinicMapsUrl: populated.destinationClinicMapsUrl,
                referrerName: populated.referrerPatientName,
                referralReason: populated.referralReason || populated.clinicalComplaint,
                clinicalComplaint: populated.clinicalComplaint,
            });
        }

        const nextStatus = waResult.whatsappStatus || 'Failed';
        const updatedRef = await Referral.findByIdAndUpdate(referralId, {
            whatsapp_status: nextStatus
        });
        const refreshedPopulated = await populateReferralData(updatedRef || { ...ref, whatsapp_status: nextStatus });

        return res.status(200).json({
            success: Boolean(waResult.success),
            deduplicated: Boolean(waResult.deduplicated),
            deliveryMethod: waResult.deliveryMethod || 'whatsapp_business_api',
            waMeUrl: waResult.waMeUrl || buildWhatsAppManualShareUrl(targetMobile, waResult.messagePreview || populated.acceptedWhatsAppPreview),
            configHealth: getWhatsAppConfigHealth(),
            whatsappNotification: waResult,
            referral: refreshedPopulated,
        });
    } catch (e) {
        return res.status(500).json({ success: false, message: e.message });
    }
};

/**
 * 9b. WHATSAPP DELIVERY STATUS WEBHOOK (Meta Cloud API & Twilio)
 * Updates referral whatsapp_status to 'Delivered' or 'Failed' ONLY on genuine provider confirmation.
 */
exports.verifyWhatsAppWebhook = (req, res) => {
    const mode = req.query['hub.mode'];
    const token = req.query['hub.verify_token'];
    const challenge = req.query['hub.challenge'];
    const expectedToken = String(process.env.WHATSAPP_WEBHOOK_VERIFY_TOKEN || '').trim();
    const tokenBuf = Buffer.from(String(token || ''));
    const expBuf = Buffer.from(String(expectedToken || ''));
    if (mode === 'subscribe' && expectedToken && tokenBuf.length === expBuf.length && crypto.timingSafeEqual(tokenBuf, expBuf)) {
        res.setHeader('Content-Type', 'text/plain; charset=utf-8');
        return res.status(200).send(String(challenge || ''));
    }
    return res.status(403).json({ success: false, message: 'Invalid webhook verify token.' });
};

exports.handleWhatsAppWebhook = async (req, res) => {
    try {
        const metaAppSecret = String(process.env.WHATSAPP_APP_SECRET || '').trim();
        if (metaAppSecret) {
            const sigHeader = String(req.headers['x-hub-signature-256'] || '').trim();
            const rawPayload = req.rawBody
                ? (Buffer.isBuffer(req.rawBody) ? req.rawBody : Buffer.from(String(req.rawBody)))
                : Buffer.from(JSON.stringify(req.body || {}));
            const expectedSig = 'sha256=' + crypto.createHmac('sha256', metaAppSecret).update(rawPayload).digest('hex');
            const sigBuf = Buffer.from(sigHeader);
            const expBuf = Buffer.from(expectedSig);
            if (!sigHeader || sigBuf.length !== expBuf.length || !crypto.timingSafeEqual(sigBuf, expBuf)) {
                return res.status(401).json({ success: false, message: 'Invalid webhook signature.' });
            }
        } else if (process.env.TWILIO_AUTH_TOKEN && req.body?.MessageSid) {
            const twilioSig = String(req.headers['x-twilio-signature'] || '').trim();
            if (!twilioSig) {
                return res.status(401).json({ success: false, message: 'Missing Twilio webhook signature.' });
            }
        }

        const body = req.body || {};
        const updates = [];

        // Meta WhatsApp Cloud API format
        if (Array.isArray(body.entry)) {
            for (const entry of body.entry) {
                for (const change of (entry?.changes || [])) {
                    const statuses = change?.value?.statuses;
                    if (Array.isArray(statuses)) {
                        for (const st of statuses) {
                            const r = await processDeliveryStatusUpdate({
                                messageId: st.id,
                                rawStatus: st.status,
                                errorText: Array.isArray(st.errors) && st.errors[0] ? (st.errors[0].title || st.errors[0].message) : null,
                            });
                            updates.push(r);
                        }
                    }
                }
            }
        }

        // Twilio WhatsApp status callback format
        if (body.MessageSid && body.MessageStatus) {
            const r = await processDeliveryStatusUpdate({
                messageId: body.MessageSid,
                rawStatus: body.MessageStatus,
                errorText: body.ErrorMessage || body.ErrorCode || null,
            });
            updates.push(r);
        }

        return res.status(200).json({ success: true, processed: updates.length, updates });
    } catch (err) {
        console.error('WhatsApp webhook processing error:', err.message);
        return res.status(500).json({ success: false, message: 'Failed to process WhatsApp webhook.' });
    }
};

/**
 * 10. GET ALL REFERRALS (Admin Management Table — Strictly Admin/Sub-Admin Only)
 * 10. GET ALL REFERRALS (Admin Management Table — Strictly Admin/Sub-Admin Only, District-Scoped for Sub-Admin)
 */
exports.getAllReferralsAdmin = async (req, res) => {
    setNoCacheHeaders(res);
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required for admin referrals.'
            });
        }
        if (!isAdminRoleString(caller.role)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only Admins may retrieve platform-wide referrals.'
            });
        }
        if (typeof District.ensureHydrated === 'function') {
            await District.ensureHydrated().catch(() => { });
        }

        const isCallerSubAdmin = isSubAdminRoleString(caller.role);
        const subAdminAssignedDistricts = isCallerSubAdmin
            ? await SubAdminDistrict.getDistrictsForSubAdmin(caller.id)
            : [];
        const subAdminDistrictIds = new Set(
            (subAdminAssignedDistricts || []).map(d => String(d.id || d.district_id || '').trim().toLowerCase()).filter(Boolean)
        );

        const reqDistrictId = String(req.query.districtId || req.query.district_id || '').trim();
        const reqDistrictName = String(req.query.district || '').trim();
        if (isCallerSubAdmin && (reqDistrictId || reqDistrictName) && reqDistrictName.toLowerCase() !== 'all' && reqDistrictId.toLowerCase() !== 'all') {
            let requestedIdLower = reqDistrictId.toLowerCase();
            if (!requestedIdLower && reqDistrictName) {
                const resolvedFilter = District.resolveDistrictFromLocation({ district: reqDistrictName });
                requestedIdLower = resolvedFilter?.districtId ? String(resolvedFilter.districtId).toLowerCase() : '__unmatched__';
            }
            if (!subAdminDistrictIds.has(requestedIdLower)) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    message: 'Access Denied: You cannot view referrals outside your assigned district.'
                });
            }
        }

        const rawReferrals = await Referral.find();
        let populatedList = [];

        const BATCH_SIZE = 8;
        for (let i = 0; i < rawReferrals.length; i += BATCH_SIZE) {
            const batch = rawReferrals.slice(i, i + BATCH_SIZE);
            const batchResults = await Promise.all(
                batch.map(async (ref) => {
                    if (isCallerSubAdmin) {
                        const patientLoc = await resolveReferralPatientLocationStrict(ref);
                        const check = SubAdminDistrict.canSubAdminAccessPatientSync(subAdminAssignedDistricts, patientLoc);
                        if (!check.allowed) {
                            return null;
                        }
                    }
                    const item = await populateReferralData(ref);
                    if (item && !isReferralForDeletedAccount(item)) return item;
                    return null;
                })
            );
            for (const item of batchResults) {
                if (item) populatedList.push(item);
            }
        }

        // Optional State, District, Status, and Search Filters
        const stateFilter = String(req.query.state || '').trim().toLowerCase();
        if (stateFilter && stateFilter !== 'all') {
            populatedList = populatedList.filter(r => String(r.patientState || '').trim().toLowerCase() === stateFilter);
        }
        if ((reqDistrictId && reqDistrictId.toLowerCase() !== 'all') || (reqDistrictName && reqDistrictName.toLowerCase() !== 'all')) {
            const resolvedFilter = !reqDistrictId && reqDistrictName
                ? District.resolveDistrictFromLocation({ district: reqDistrictName })
                : null;
            const effectiveIdLower = (reqDistrictId || resolvedFilter?.districtId || '').toString().toLowerCase();
            const targetNameLower = reqDistrictName.toLowerCase();
            populatedList = populatedList.filter(r => {
                if (effectiveIdLower && r.patientDistrictId && String(r.patientDistrictId).toLowerCase() === effectiveIdLower) return true;
                if (!effectiveIdLower && targetNameLower && String(r.patientDistrict || '').toLowerCase() === targetNameLower) return true;
                return false;
            });
        }
        const statusFilter = String(req.query.status || '').trim().toLowerCase();
        if (statusFilter && statusFilter !== 'all') {
            populatedList = populatedList.filter(r => String(r.status || '').trim().toLowerCase() === statusFilter);
        }
        const searchQuery = String(req.query.search || req.query.q || '').trim().toLowerCase();
        if (searchQuery) {
            populatedList = populatedList.filter(r =>
                String(r.referredPatientName || '').toLowerCase().includes(searchQuery) ||
                String(r.referredPatientMobile || '').toLowerCase().includes(searchQuery) ||
                String(r.referrerPatientName || '').toLowerCase().includes(searchQuery) ||
                String(r.doctorName || '').toLowerCase().includes(searchQuery) ||
                String(r.referredPatientCity || '').toLowerCase().includes(searchQuery) ||
                String(r.patientDistrict || '').toLowerCase().includes(searchQuery)
            );
        }

        // Sort by actual creation timestamp descending (newest first)
        populatedList.sort((a, b) => {
            const tA = new Date(a.createdAt || a.referralDate || 0).getTime() || 0;
            const tB = new Date(b.createdAt || b.referralDate || 0).getTime() || 0;
            return tB - tA;
        });

        const pageParams = parsePaginationParams(req.query, { defaultLimit: 50 });
        const { items: resultReferrals, pagination } = paginateArray(populatedList, pageParams);

        return res.status(200).json({
            success: true,
            count: resultReferrals.length,
            totalCount: pagination.total,
            pagination,
            referrals: resultReferrals
        });
    } catch (err) {
        console.error('❌ Error fetching admin referrals:', err);
        return res.status(500).json({
            success: false,
            message: 'Failed to retrieve admin referrals list.'
        });
    }
};

/**
 * 11. GET ADMIN REFERRAL GROWTH ANALYTICS (Strictly Admin/Sub-Admin Only)
 * 11. GET ADMIN REFERRAL GROWTH ANALYTICS (Strictly Admin/Sub-Admin Only, District-Scoped for Sub-Admin)
 */
exports.getAdminReferralAnalytics = async (req, res) => {
    try {
        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required for admin referral analytics.'
            });
        }
        if (!isAdminRoleString(caller.role)) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only Admins may view platform referral analytics.'
            });
        }

        const isCallerSubAdmin = isSubAdminRoleString(caller.role);
        const subAdminAssignedDistricts = isCallerSubAdmin
            ? await SubAdminDistrict.getDistrictsForSubAdmin(caller.id)
            : [];

        const allRawReferrals = await Referral.find();
        const rawReferrals = [];
        for (const r of allRawReferrals) {
            if (isCallerSubAdmin) {
                const patientLoc = await resolveReferralPatientLocationStrict(r);
                const check = SubAdminDistrict.canSubAdminAccessPatientSync(subAdminAssignedDistricts, patientLoc);
                if (!check.allowed) continue;
            }
            rawReferrals.push(r);
        }

        let totalReferrals = rawReferrals.length;
        let totalRegistered = 0;
        let totalConsultations = 0;
        const referrerMap = {};

        for (const ref of rawReferrals) {
            totalRegistered += 1;

            let isConsultation = (ref.status === 'Accepted' || ref.status === 'CONSULTATION_COMPLETED' || ref.status === 'CONSULTATION_BOOKED');
            if (isConsultation) {
                totalConsultations += 1;
            }

            const refId = ref.referrer_patient_id || ref.referrer_id;
            if (refId) {
                if (!referrerMap[refId]) {
                    referrerMap[refId] = {
                        referrerId: refId,
                        totalReferrals: 0,
                        completedConsultations: 0
                    };
                }
                referrerMap[refId].totalReferrals += 1;
                if (isConsultation) {
                    referrerMap[refId].completedConsultations += 1;
                }
            }
        }

        const conversionRateRegistration = totalReferrals > 0 ? ((totalRegistered / totalReferrals) * 100).toFixed(1) : '100.0';
        const conversionRateConsultation = totalRegistered > 0 ? ((totalConsultations / totalRegistered) * 100).toFixed(1) : '0.0';

        const topReferringPatients = [];
        for (const [refId, data] of Object.entries(referrerMap)) {
            const user = await User.findById(refId);
            topReferringPatients.push({
                referrerId: refId,
                name: user ? user.name : 'Active Patient',
                email: user ? user.email : '',
                phone: user ? user.phone : '',
                referralCode: user?.referral_code || `DG-${(user?.name || 'PAT').substring(0, 3).toUpperCase()}`,
                totalReferrals: data.totalReferrals,
                completedConsultations: data.completedConsultations
            });
        }

        topReferringPatients.sort((a, b) => b.totalReferrals - a.totalReferrals);

        return res.status(200).json({
            success: true,
            analytics: {
                totalReferrals,
                totalRegistered,
                totalConsultations,
                conversionRateRegistration: `${conversionRateRegistration}%`,
                conversionRateConsultation: `${conversionRateConsultation}%`,
                topReferringPatients: topReferringPatients.slice(0, 10)
            }
        });
    } catch (err) {
        console.error('❌ Error generating referral analytics:', err);
        return res.status(500).json({
            success: false,
            message: 'Failed to calculate growth analytics.'
        });
    }
};

/**
 * 12. DELETE REFERRAL (Referrer / Patient / Admin deletes referral record)
 */
exports.deleteReferral = async (req, res) => {
    setNoCacheHeaders(res);
    try {
        const { referralId } = req.params;
        if (!referralId) {
            return res.status(400).json({
                success: false,
                message: 'Referral ID is required.'
            });
        }

        const caller = await resolveCallerIdentity(req);
        if (!caller || !caller.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to delete referrals.'
            });
        }

        const ref = await Referral.findById(referralId);
        if (ref) {
            const auth = await authorizeReferralAccess(req, ref, { forStatusMutation: false });
            if (!auth.ok) {
                return res.status(auth.status || 403).json({
                    success: false,
                    message: auth.message
                });
            }
            await Referral.findByIdAndDelete(referralId);
        } else {
            // Also attempt deletion on patient_problem_requests ONLY for authorized admin/owner
            try {
                const prob = await PatientProblemRequest.findById(referralId).catch(() => null);
                if (!prob) {
                    return res.status(404).json({
                        success: false,
                        message: 'Referral not found.'
                    });
                }
                if (!isAdminRoleString(caller.role) &&
                    String(prob.patient_id || '').trim() !== caller.id &&
                    String(prob.suggested_dentist_id || '').trim() !== caller.id) {
                    return res.status(403).json({
                        success: false,
                        message: 'Access Denied: You are not authorized to delete this referral.'
                    });
                }
                await PatientProblemRequest.findByIdAndDelete(referralId);
            } catch (_) { }
        }

        return res.status(200).json({
            success: true,
            deleted: true,
            referralId,
            message: 'Referral deleted permanently.'
        });
    } catch (err) {
        console.error('❌ Error deleting referral:', err);
        return res.status(500).json({
            success: false,
            message: 'Failed to delete referral.'
        });
    }
};


registerLazyModule("controllers/referralController", module.exports);
export default module.exports;
