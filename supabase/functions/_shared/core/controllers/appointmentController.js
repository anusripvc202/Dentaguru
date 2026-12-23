// Auto-ported from backend/src/controllers/appointmentController.js for Supabase Edge Functions (Deno ESM)
import { Buffer } from 'node:buffer';
import { process, runInBackground as __edgeRunInBackground } from '../../env.js';
import { registerLazyModule, getLazyModule } from '../registry.js';
import __dep_0 from '../config/supabase.js';
import __dep_1 from '../config/secrets.js';
import __dep_2 from '../middleware/auth.js';
import __dep_3 from '../utils/paginationHelper.js';
import __dep_4 from '../models/Schemas.js';
import __dep_5 from '../services/notificationService.js';
import __dep_6 from '../utils/deviceTokenHelper.js';
import __dep_7 from './availabilityController.js';
import __dep_8 from './clinicController.js';
import __dep_9 from '../services/whatsappService.js';
import __dep_10 from '../utils/doctorContactPrivacyHelper.js';
import __dep_11 from '../utils/patientLanguageHelper.js';
import __dep_12 from '../services/smartSchedulingEngine.js';
import __dep_13 from '../services/releasedSlotNotificationService.js';
import __dep_14 from './recordController.js';
import __dep_15 from '../config/bookingRulesConfig.js';

const module = { exports: {} };
let exports = module.exports;
function require(spec) {
  switch (spec) {
    case "../config/supabase": return __dep_0;
    case "../config/secrets": return __dep_1;
    case "../middleware/auth": return __dep_2;
    case "../utils/paginationHelper": return __dep_3;
    case "../models/Schemas": return __dep_4;
    case "../services/notificationService": return __dep_5;
    case "../utils/deviceTokenHelper": return __dep_6;
    case "./availabilityController": return __dep_7;
    case "./clinicController": return __dep_8;
    case "../services/whatsappService": return __dep_9;
    case "../utils/doctorContactPrivacyHelper": return __dep_10;
    case "../utils/patientLanguageHelper": return __dep_11;
    case "../services/smartSchedulingEngine": return __dep_12;
    case "../services/releasedSlotNotificationService": return __dep_13;
    case "./recordController": return __dep_14;
    case "../config/bookingRulesConfig": return __dep_15;
    case "../utils/clinicPatientAccessHelper": return getLazyModule("utils/clinicPatientAccessHelper");
    default:
      throw new Error(`[EdgeRequire] Unmapped module "${spec}" in controllers/appointmentController`);
  }
}

const { supabaseAdmin } = require('../config/supabase');
const { isCloudEnv } = require('../config/secrets');
const { resolveCallerAccessContext } = require('../middleware/auth');
const { parsePaginationParams, paginateArray } = require('../utils/paginationHelper');
const {
    Appointment,
    AppointmentSlotLock,
    ReleasedSlot,
    DoctorSchedulingSettings,
    Clinic,
    Dentist,
    User,
    Notification,
    MedicalRecord,
    Referral,
    DoctorAvailability,
    PatientAssignmentHistory,
    AppointmentStatusHistory,
    PatientProblemRequest,
    DentistSuggestion,
    District,
    SubAdminDistrict,
    SubAdminPermission,
    ASSIGNMENT_SOURCES,
    isDoctorRecordAvailable,
    resolveDoctorConsultationModes,
    resolveClinicIds,
    resolveDentistIds,
} = require('../models/Schemas');
const { sendPushNotification } = require('../services/notificationService');
const { extractFcmToken, mergeDeviceTokenPayload } = require('../utils/deviceTokenHelper');
const { generateTimeSlots } = require('./availabilityController');
const { resolveClinicRecordAndDoctorIds } = require('./clinicController');
const { sendDoctorBookingAlert, sendClinicBookingAlert, sendAppointmentConfirmedWhatsApp, isWhatsAppProviderConfigured } = require('../services/whatsappService');
const {
    resolvePublicClinicPhone,
    sanitizeAppointmentDoctorForViewer,
} = require('../utils/doctorContactPrivacyHelper');
const { extractPatientLanguageInfo } = require('../utils/patientLanguageHelper');
const {
    sanitizeSmartSchedule,
    validateSlotAgainstSchedule,
    computeEarlyCompletionReleasedSlot,
} = require('../services/smartSchedulingEngine');
const { notifyEligiblePatientsForReleasedSlot } = require('../services/releasedSlotNotificationService');
const { formatRecord } = require('./recordController');

const FINALIZED_APPOINTMENT_STATUSES = new Set([
    'COMPLETED',
    'CANCELLED',
    'CANCELED',
    'REJECTED',
    'NO_SHOW',
    'NOSHOW',
]);

function _validateAppointmentTransition(appointment, {
    allowedStatuses = null,
    actionLabel = 'update appointment',
} = {}) {
    const currentStatusRaw = String(appointment?.status || 'PENDING').trim();
    const currentStatusUpper = currentStatusRaw.toUpperCase();
    if (currentStatusUpper === 'COMPLETED') {
        return {
            valid: false,
            status: 409,
            body: {
                success: false,
                code: 'APPOINTMENT_ALREADY_COMPLETED',
                message: `Cannot ${actionLabel} because this consultation has already been marked as completed.`,
            },
        };
    }
    if (FINALIZED_APPOINTMENT_STATUSES.has(currentStatusUpper)) {
        return {
            valid: false,
            status: 409,
            body: {
                success: false,
                code: 'APPOINTMENT_FINALIZED',
                message: `Cannot ${actionLabel} because appointment is already ${currentStatusRaw}.`,
            },
        };
    }
    if (allowedStatuses && !allowedStatuses.has(currentStatusUpper)) {
        return {
            valid: false,
            status: 409,
            body: {
                success: false,
                code: 'INVALID_STATUS_TRANSITION',
                message: `Cannot ${actionLabel} from current status ${currentStatusRaw}.`,
            },
        };
    }
    return { valid: true };
}
const {
    getBookingRulesConfig,
    getNowPartsInTimezone,
    normalizeDateToTimezoneYmd,
    checkSlotBookableForDateYmd,
    formatLocalYmd,
    parseClockSlotMinutes,
    validateCanMarkCompleted,
    minutesToClockSlot,
    normalizeConsultationType,
    getConsultationTimingForType,
    extractAppointmentScheduleMeta,
    encodeAppointmentQrWithMeta,
    intervalsOverlap,
    getAppointmentOccupiedInterval,
} = require('../config/bookingRulesConfig');

function isAdminFeeViewer(req) {
    const role = (req?.user?.role || '').toString().trim().toLowerCase();
    return (
        role === 'admin' ||
        role === 'superadmin' ||
        role === 'super_admin' ||
        role === 'primaryadmin' ||
        role === 'primary_admin' ||
        role === 'sub-admin' ||
        role === 'subadmin'
    );
}

function stripFeeFieldsFromRecord(obj) {
    if (!obj || typeof obj !== 'object') return obj;
    const copy = { ...obj };
    delete copy.consultation_fee;
    delete copy.consultationFee;
    delete copy.procedure_fee;
    delete copy.procedureFee;
    delete copy.procedure_fees;
    delete copy.procedureFees;
    delete copy.treatment_price;
    delete copy.treatmentPrice;
    delete copy.treatment_prices;
    delete copy.treatmentPrices;
    delete copy.pricing;
    delete copy.service_charges;
    delete copy.serviceCharges;
    return copy;
}

function enrichAppointmentRecord(a, options = {}) {
    if (!a || typeof a !== 'object') return a;
    const includeFees = Boolean(options?.includeFees);
    const patientObj = a.patient && typeof a.patient === 'object' ? a.patient : {};
    const dentistObj = a.dentist && typeof a.dentist === 'object' ? a.dentist : {};
    const dentistUserObj = dentistObj.users && typeof dentistObj.users === 'object' ? dentistObj.users : {};
    const dentistClinicObj = dentistObj.clinics && typeof dentistObj.clinics === 'object' ? dentistObj.clinics : {};
    const clinicObj = a.clinic && typeof a.clinic === 'object' ? a.clinic : {};

    let patientMeta = {};
    if (patientObj.device_token && typeof patientObj.device_token === 'string' && patientObj.device_token.startsWith('{')) {
        try {
            patientMeta = JSON.parse(patientObj.device_token);
        } catch (_) {}
    }

    const rawDocName = (dentistUserObj.name || dentistObj.name || a.dentist_name || '').toString().trim();
    const formattedDocName = rawDocName
        ? (rawDocName.toLowerCase().startsWith('dr.') || rawDocName.toLowerCase().startsWith('dr ')
            ? rawDocName
            : `Dr. ${rawDocName}`)
        : '';

    const resolvedSpecialty = (dentistObj.speciality || dentistObj.specialty || a.specialty || a.doctor_specialty || '').toString().trim();
    const resolvedClinicName = (
        clinicObj.clinic_name ||
        clinicObj.name ||
        dentistClinicObj.clinic_name ||
        dentistClinicObj.name ||
        a.clinic_name ||
        ''
    ).toString().trim();
    const resolvedClinicId = a.clinic_id || clinicObj.id || dentistObj.clinic_id || dentistClinicObj.id || null;
    const resolvedClinicContact = resolvePublicClinicPhone({
        clinic: clinicObj,
        dentistClinic: dentistClinicObj,
        dentist: dentistObj,
        explicitClinicPhone: a.clinicPhoneFormatted || a.clinic_phone || a.clinicPhone || '',
    });
    const resolvedClinicPhoneFormatted = resolvedClinicContact.clinicPhoneFormatted || '';
    const resolvedClinicPhoneDigits = resolvedClinicContact.clinicPhone || '';
    const resolvedPhoto = dentistUserObj.biometric_token || dentistObj.profilePhoto || a.doctor_photo || null;
    const resolvedFee = (dentistObj.consultation_fee || dentistObj.consultationFee || a.consultation_fee || '').toString().trim();
    const rawMeta = extractAppointmentScheduleMeta(a);
    const treatmentTextLower = String(a.treatment || '').toLowerCase();
    const resolvedConsultationMode = normalizeConsultationType(
        rawMeta.consultationType ||
        a.consultation_type ||
        a.consultationMode ||
        (treatmentTextLower.includes('online') || treatmentTextLower.includes('video') || treatmentTextLower.includes('teleconsult')
            ? 'Online'
            : 'In-Person')
    );
    const timing = getConsultationTimingForType(resolvedConsultationMode);
    const interval = getAppointmentOccupiedInterval(a);
    const resolvedDurationMinutes = Number(rawMeta.durationMinutes || interval?.durationMinutes || timing.durationMinutes);
    const resolvedBufferMinutes = rawMeta.bufferMinutes !== undefined
        ? Number(rawMeta.bufferMinutes)
        : (interval?.bufferMinutes ?? timing.bufferMinutes);
    const startSlotStr = (a.time_slot || a.timeSlot || rawMeta.scheduledStartTime || '').toString().trim();
    const startMins = parseClockSlotMinutes(startSlotStr);
    const scheduledEndTime = rawMeta.scheduledEndTime ||
        interval?.scheduledEndTime ||
        (startMins !== null ? minutesToClockSlot(startMins + resolvedDurationMinutes) : null);
    const bufferEndTime = rawMeta.bufferEndTime ||
        interval?.bufferEndTime ||
        (startMins !== null ? minutesToClockSlot(startMins + resolvedDurationMinutes + resolvedBufferMinutes) : null);
    const delayMinutes = Math.max(
        Number(rawMeta.delayMinutes || 0) || 0,
        Number(rawMeta.estimatedDelayMinutes || 0) || 0,
        Number(interval?.delayMinutes || 0) || 0
    );
    const estimatedStartTime = rawMeta.estimatedStartTime ||
        (delayMinutes > 0 && startMins !== null ? minutesToClockSlot(startMins + delayMinutes) : null);

    const resolvedPatientName = (patientObj.name || a.patient_name || '').toString().trim();
    const resolvedPatientPhone = (patientObj.phone || a.patient_phone || '').toString().trim();
    const resolvedPatientEmail = (patientObj.email || a.patient_email || '').toString().trim();
    const resolvedPatientCity = (patientObj.city || patientMeta.city || '').toString().trim();
    const resolvedPatientPincode = (patientObj.pincode || patientMeta.pincode || '').toString().trim();
    const resolvedPatientAge = (patientObj.age || patientMeta.age || '').toString().trim();
    const resolvedPatientGender = (patientObj.gender || patientMeta.gender || '').toString().trim();
    const resolvedPatientBloodGroup = (patientObj.blood_group || patientMeta.bloodGroup || '').toString().trim();
    const patientLangInfo = extractPatientLanguageInfo(patientObj, {
        overrideMeta: patientMeta,
        fallbackLanguages: a.patient_languages ?? a.patientLanguages,
        fallbackPreferredLanguage: a.patient_preferred_language ?? a.patientPreferredLanguage,
    });

    const baseRecord = includeFees ? { ...a } : stripFeeFieldsFromRecord(a);
    if (!includeFees) {
        if (baseRecord.dentist && typeof baseRecord.dentist === 'object') {
            const cleanDentist = stripFeeFieldsFromRecord(baseRecord.dentist);
            if (cleanDentist.clinics && typeof cleanDentist.clinics === 'object') {
                cleanDentist.clinics = stripFeeFieldsFromRecord(cleanDentist.clinics);
            }
            baseRecord.dentist = cleanDentist;
        }
        if (baseRecord.clinic && typeof baseRecord.clinic === 'object') {
            baseRecord.clinic = stripFeeFieldsFromRecord(baseRecord.clinic);
        }
    }

    return {
        ...baseRecord,
        patient_name: resolvedPatientName,
        patient_phone: resolvedPatientPhone,
        patient_email: resolvedPatientEmail,
        patient_city: resolvedPatientCity,
        patient_pincode: resolvedPatientPincode,
        patient_age: resolvedPatientAge,
        patient_gender: resolvedPatientGender,
        patient_languages: patientLangInfo.languages,
        patientLanguages: patientLangInfo.languages,
        patient_preferred_language: patientLangInfo.preferredLanguage,
        patientPreferredLanguage: patientLangInfo.preferredLanguage,
        dentist_name: formattedDocName,
        doctor_specialty: resolvedSpecialty,
        doctor_photo: resolvedPhoto,
        ...(includeFees ? {
            consultation_fee: resolvedFee,
            consultationFee: resolvedFee,
        } : {}),
        consultation_type: resolvedConsultationMode,
        consultationMode: resolvedConsultationMode,
        duration_minutes: resolvedDurationMinutes,
        buffer_minutes: resolvedBufferMinutes,
        scheduled_start_time: startSlotStr || null,
        scheduled_end_time: scheduledEndTime,
        buffer_end_time: bufferEndTime,
        actual_start_at: rawMeta.actualStartAt || a.actual_start_at || null,
        actual_end_at: rawMeta.actualEndAt || a.actual_end_at || null,
        delay_minutes: delayMinutes,
        estimated_start_time: estimatedStartTime,
        finished_early: Boolean(rawMeta.finishedEarly),
        reschedule_request: rawMeta.rescheduleRequest || null,
        patient_delay_choice: rawMeta.patientDelayChoice || null,
        no_show_at: rawMeta.noShowAt || null,
        cancelled_at: rawMeta.cancelledAt || null,
        clinic_id: resolvedClinicId,
        clinic_name: resolvedClinicName,
        clinic_phone: resolvedClinicPhoneFormatted,
        clinicPhone: resolvedClinicPhoneDigits,
        clinicPhoneFormatted: resolvedClinicPhoneFormatted,
        clinic_contact_number: resolvedClinicPhoneFormatted,
        clinicContactAvailable: resolvedClinicContact.clinicContactAvailable,
        booking_created_at: a.created_at || a.booking_created_at || null,
        selectedDoctor: {
            id: a.dentist_id || dentistObj.id || null,
            user_id: dentistObj.user_id || dentistUserObj.id || null,
            name: formattedDocName,
            specialty: resolvedSpecialty,
            qualification: dentistObj.qualifications || dentistObj.qualification || '',
            ...(includeFees ? { consultationFee: resolvedFee } : {}),
            profilePhoto: resolvedPhoto,
            clinicId: resolvedClinicId,
            clinicName: resolvedClinicName,
            phone: resolvedClinicPhoneFormatted,
            clinicPhone: resolvedClinicPhoneDigits,
            clinicPhoneFormatted: resolvedClinicPhoneFormatted,
            clinicContactAvailable: resolvedClinicContact.clinicContactAvailable,
        },
        patient: {
            id: a.patient_id || patientObj.id || null,
            name: resolvedPatientName,
            phone: resolvedPatientPhone,
            email: resolvedPatientEmail,
            city: resolvedPatientCity,
            pincode: resolvedPatientPincode,
            age: resolvedPatientAge,
            gender: resolvedPatientGender,
            bloodGroup: resolvedPatientBloodGroup,
            languages: patientLangInfo.languages,
            preferredLanguage: patientLangInfo.preferredLanguage,
            preferred_language: patientLangInfo.preferredLanguage,
        },
        clinic: {
            id: resolvedClinicId,
            clinic_name: resolvedClinicName,
            location: (clinicObj.location || dentistClinicObj.location || '').toString().trim(),
            phone: resolvedClinicPhoneFormatted,
        },
    };
}

// Per-doctor async mutex queue to serialize concurrent availability checks & slot bookings
const _doctorBookingLocks = new Map();
async function _withDoctorBookingLock(doctorKey, taskFn) {
    const key = String(doctorKey || 'global').trim().toLowerCase();
    const prev = _doctorBookingLocks.get(key) || Promise.resolve();
    let release;
    const next = new Promise(resolve => { release = resolve; });
    const chained = prev.then(() => next);
    _doctorBookingLocks.set(key, chained);

    await prev;
    try {
        return await taskFn();
    } finally {
        release();
        if (_doctorBookingLocks.get(key) === chained) {
            _doctorBookingLocks.delete(key);
        }
    }
}

// 1. BOOK APPOINTMENT (Patient -> Dentist) [Initial Status: PENDING, Mandatory Lock + Atomic Confirmation]
exports.bookAppointment = async (req, res) => {
    const {
        dentistId,
        clinicId,
        date,
        timeSlot,
        treatment,
        consultationMode,
        consultationType,
        patientId,
        requestId,
        lockId = undefined,
        releasedSlotId = null,
        requireLock = false,
    } = req.body;
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to book an appointment.'
            });
        }
        const callerRoleLower = String(req.user.role || '').trim().toLowerCase();
        const isCallerPatient = callerRoleLower === 'patient';
        const isCallerDoctor = callerRoleLower === 'dentist' || callerRoleLower === 'doctor';
        const isCallerClinic = callerRoleLower === 'clinic' || callerRoleLower === 'clinic_admin' || callerRoleLower === 'clinic_manager';
        if (isCallerPatient && patientId && String(patientId).trim() !== String(req.user.id).trim()) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Patients can only book appointments for themselves.'
            });
        }
        const callerCtx = await resolveCallerAccessContext(req);
        const targetPatientId = isCallerPatient ? req.user.id : (patientId || req.user.id);
        if (callerCtx.isSubAdmin && targetPatientId) {
            const targetPatientObj = await User.findById(targetPatientId).catch(() => null);
            if (targetPatientObj) {
                const distCheck = SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, targetPatientObj);
                if (!distCheck.allowed) {
                    return res.status(403).json({
                        success: false,
                        code: 'DISTRICT_ACCESS_DENIED',
                        message: 'Access Denied: You cannot book appointments for patients outside your assigned district.'
                    });
                }
            }
        }
        const requestedDateStr = date ? DoctorAvailability.extractDateYmd(date) : formatLocalYmd(new Date());
        const normalizedSlot = (timeSlot || '').toString().trim();
        if (!normalizedSlot) {
            return res.status(400).json({
                success: false,
                message: 'Please select an available time slot before booking.'
            });
        }

        // 🛡️ Mandatory lock enforcement:
        // 1. Direct booking of a released slot without an active owning lock is NEVER allowed
        if (releasedSlotId && !lockId) {
            return res.status(409).json({
                success: false,
                reason: 'LOCK_REQUIRED',
                message: 'An active slot lock is required to book a released slot.'
            });
        }
        // 2. Explicit requireLock=true or explicit lockId=null is ALWAYS rejected
        const hasExplicitLockKey = Object.prototype.hasOwnProperty.call(req.body || {}, 'lockId');
        if ((requireLock === true || (hasExplicitLockKey && !lockId)) && !lockId) {
            return res.status(409).json({
                success: false,
                reason: 'LOCK_REQUIRED',
                message: 'An active slot lock is required to confirm this booking.'
            });
        }

        // 🛡️ Prevent past-date, past-slot, and <30-minute advance bookings on regular slots
        if (!releasedSlotId) {
            const advanceCheck = checkSlotBookableForDateYmd(requestedDateStr, normalizedSlot);
            if (!advanceCheck.bookable) {
                return res.status(400).json({
                    success: false,
                    reason: advanceCheck.reason,
                    message: advanceCheck.message
                });
            }
        }

        // Serialize availability verification, unified conflict check, and atomic lock+confirm per doctor
        const resolvedLockIds = dentistId
            ? await resolveDentistIds(dentistId).catch(() => ({ canonicalId: dentistId }))
            : { canonicalId: null };
        const lockKey = resolvedLockIds.canonicalId || dentistId || targetPatientId || 'default';

        const bookingOutcome = await _withDoctorBookingLock(lockKey, async () => {
            const rules = getBookingRulesConfig();
            const rawModeInput = String(consultationMode || consultationType || '').trim();
            const baseTreatmentInput = (treatment || 'Medical Consultation').toString().trim();
            const requestedMode = normalizeConsultationType(rawModeInput || baseTreatmentInput);

            // 🛡️ Enforce Doctor Availability ON/OFF strictly at backend (prevents direct API bypass)
            let resolvedDoctor = null;
            if (dentistId) {
                resolvedDoctor = await Dentist.findById(dentistId);
                if (resolvedDoctor && !isDoctorRecordAvailable(resolvedDoctor)) {
                    return {
                        errorStatus: 409,
                        errorBody: {
                            success: false,
                            unavailable: true,
                            isAvailable: false,
                            message: 'Doctor is currently unavailable and not accepting new bookings.'
                        }
                    };
                }
            }

            const effectiveDentistId = resolvedDoctor?.id || dentistId || null;
            let timing = getConsultationTimingForType(requestedMode, rules);
            let capacityLane = 'SHARED';
            let candStartMin = parseClockSlotMinutes(normalizedSlot);
            let candConsultEndMin = candStartMin !== null ? candStartMin + timing.durationMinutes : null;
            let candOccupiedEndMin = candStartMin !== null ? candStartMin + timing.totalBlockedMinutes : null;

            // 🛡️ Full smart schedule validation (blocked date, working days, working hours, multiple breaks,
            //    separate Online/In-Person schedules, daily limit, blocked time ranges, capacity lane conflicts)
            if (dentistId) {
                const avail = await DoctorAvailability.findOne({ dentist_id: dentistId, date: requestedDateStr });
                const rawSchedule = await DoctorAvailability.getSchedule(dentistId);
                const docModes = resolveDoctorConsultationModes(resolvedDoctor, rawSchedule);

                // Strictly validate that the doctor supports the selected consultation mode (Online vs In-Person)
                if (resolvedDoctor && docModes.hasExplicitConfiguration) {
                    if (requestedMode === 'Online' && !docModes.onlineConsultationEnabled) {
                        return {
                            errorStatus: 400,
                            errorBody: {
                                success: false,
                                reason: 'CONSULTATION_MODE_NOT_SUPPORTED',
                                consultationType: 'Online',
                                message: 'This doctor does not offer Online consultations. Please select an In-Person clinic appointment or choose an online-enabled doctor.'
                            }
                        };
                    }
                    if (requestedMode === 'In-Person' && !docModes.inPersonConsultationEnabled) {
                        return {
                            errorStatus: 400,
                            errorBody: {
                                success: false,
                                reason: 'CONSULTATION_MODE_NOT_SUPPORTED',
                                consultationType: 'In-Person',
                                message: 'This doctor provides Online consultations only and is not available for In-Person clinic visits.'
                            }
                        };
                    }
                }

                const schedule = sanitizeSmartSchedule({
                    ...(rawSchedule || {}),
                    ...(docModes.hasExplicitConfiguration ? {
                        onlineEnabled: docModes.onlineConsultationEnabled,
                        inPersonEnabled: docModes.inPersonConsultationEnabled,
                    } : {}),
                });
                const blockedSlots = await DoctorAvailability.getBlockedSlotsForDate(dentistId, requestedDateStr);
                const existingDentistAppts = await Appointment.find({ dentistId });

                let releasedSlotRecord = null;
                if (releasedSlotId) {
                    releasedSlotRecord = await ReleasedSlot.findById(releasedSlotId);
                    if (!releasedSlotRecord) {
                        return {
                            errorStatus: 409,
                            errorBody: {
                                success: false,
                                reason: 'RELEASED_SLOT_UNAVAILABLE',
                                message: 'This slot is no longer available. Please select another time.'
                            }
                        };
                    }
                }

                const schedValidation = validateSlotAgainstSchedule({
                    schedule,
                    dateYmd: requestedDateStr,
                    timeSlot: normalizedSlot,
                    consultationType: requestedMode,
                    activeAppointments: existingDentistAppts,
                    blockedSlots,
                    explicitDateRecord: avail,
                    releasedSlot: releasedSlotRecord,
                    rulesOverride: rules,
                });

                if (!schedValidation.valid) {
                    return {
                        errorStatus: schedValidation.status || 409,
                        errorBody: {
                            success: false,
                            reason: schedValidation.reason,
                            isBlocked: Boolean(schedValidation.isBlocked),
                            conflict: Boolean(schedValidation.conflict),
                            message: schedValidation.message
                        }
                    };
                }

                timing = {
                    consultationType: schedValidation.timing.consultationType,
                    durationMinutes: schedValidation.timing.durationMinutes,
                    bufferMinutes: schedValidation.timing.bufferMinutes,
                    totalBlockedMinutes: schedValidation.timing.durationMinutes + schedValidation.timing.bufferMinutes,
                };
                capacityLane = schedValidation.timing.capacityLane;
                candStartMin = schedValidation.timing.startMin;
                candConsultEndMin = schedValidation.timing.consultEndMin;
                candOccupiedEndMin = schedValidation.timing.occupiedEndMin;
            }

            // 🛡️ Prevent same patient double-booking overlapping consultations
            if (targetPatientId) {
                const existingPatientAppts = await Appointment.find({ patientId: targetPatientId });
                const patientConflict = existingPatientAppts.find(a => {
                    const aStatus = (a.status || '').toUpperCase();
                    if (aStatus === 'CANCELLED' || aStatus === 'CANCELED' || aStatus === 'REJECTED' || aStatus === 'NO_SHOW') return false;
                    const aDateStr = (a.appointment_date || a.date || '').split('T')[0];
                    if (aDateStr !== requestedDateStr) return false;
                    const occ = getAppointmentOccupiedInterval(a, rules);
                    if (candStartMin !== null && occ) {
                        return intervalsOverlap(candStartMin, candConsultEndMin, occ.startMin, occ.scheduledEndMin);
                    }
                    const aSlot = (a.time_slot || a.timeSlot || '').trim();
                    return aSlot.toLowerCase() === normalizedSlot.toLowerCase();
                });
                if (patientConflict) {
                    return {
                        errorStatus: 409,
                        errorBody: {
                            success: false,
                            reason: 'PATIENT_CONFLICT',
                            message: `You already have an appointment booked for ${normalizedSlot} on this date. Please select another slot.`
                        }
                    };
                }
            }

            let effectiveClinicId = null;
            if (clinicId) {
                const resolvedExplicitClinic = await resolveClinicIds(clinicId);
                effectiveClinicId = resolvedExplicitClinic.clinicId || null;
            }
            if (!effectiveClinicId && resolvedDoctor?.clinic_id) {
                effectiveClinicId = resolvedDoctor.clinic_id;
            }
            if (!effectiveClinicId && resolvedDoctor) {
                const candidateClinicName = (resolvedDoctor.clinics?.clinic_name || resolvedDoctor.clinicName || '').toString().trim();
                const lower = candidateClinicName.toLowerCase();
                if (candidateClinicName && lower !== 'gs health practice' && lower !== 'independent practice') {
                    const matchedClinic = await Clinic.findOne({ clinic_name: candidateClinicName }).catch(() => null);
                    if (matchedClinic?.id) effectiveClinicId = matchedClinic.id;
                }
            }

            const isOnlineBooking = timing.consultationType === 'Online';
            const finalTreatment = (rawModeInput && !baseTreatmentInput.toLowerCase().includes('online') && !baseTreatmentInput.toLowerCase().includes('in-person'))
                ? `${isOnlineBooking ? 'Online' : 'In-Person'} - ${baseTreatmentInput}`
                : baseTreatmentInput;

            const scheduleMeta = {
                consultationType: timing.consultationType,
                durationMinutes: timing.durationMinutes,
                bufferMinutes: timing.bufferMinutes,
                scheduledStartTime: normalizedSlot,
                scheduledEndTime: candConsultEndMin !== null ? minutesToClockSlot(candConsultEndMin) : null,
                bufferEndTime: candOccupiedEndMin !== null ? minutesToClockSlot(candOccupiedEndMin) : null,
                delayMinutes: 0,
                releasedSlotId: releasedSlotId || null,
            };
            const qrPayload = encodeAppointmentQrWithMeta(`DENTAGURU-${targetPatientId || 'PATIENT'}-${Date.now()}`, scheduleMeta);

            // 🛡️ Atomic mandatory-lock booking confirmation path
            let appointment = null;
            if (effectiveDentistId && targetPatientId && candStartMin !== null) {
                let effectiveLockId = lockId || null;
                let acquiredInternally = false;

                if (!effectiveLockId) {
                    const internalLock = await AppointmentSlotLock.acquire({
                        dentistId: effectiveDentistId,
                        patientId: targetPatientId,
                        date: requestedDateStr,
                        startTime: normalizedSlot,
                        endTime: minutesToClockSlot(candOccupiedEndMin),
                        startMin: candStartMin,
                        endMin: candOccupiedEndMin,
                        consultationType: timing.consultationType,
                        releasedSlotId: null,
                        ttlSeconds: 60,
                    });
                    if (!internalLock.success) {
                        return {
                            errorStatus: 409,
                            errorBody: {
                                success: false,
                                conflict: true,
                                reason: internalLock.reason || 'SLOT_LOCKED',
                                message: internalLock.message || 'This slot is no longer available. Please select another time.'
                            }
                        };
                    }
                    effectiveLockId = internalLock.lockId;
                    acquiredInternally = true;
                }

                const confirmRes = await AppointmentSlotLock.confirmBooking({
                    patientId: targetPatientId,
                    dentistId: effectiveDentistId,
                    clinicId: effectiveClinicId,
                    requestId: requestId || null,
                    date: requestedDateStr,
                    timeSlot: normalizedSlot,
                    startMin: candStartMin,
                    durationMinutes: timing.durationMinutes,
                    bufferMinutes: timing.bufferMinutes,
                    consultationType: timing.consultationType,
                    treatment: finalTreatment,
                    status: 'PENDING',
                    qrCodeString: qrPayload,
                    lockId: effectiveLockId,
                    releasedSlotId: releasedSlotId || null,
                });

                if (!confirmRes.success) {
                    if (acquiredInternally && effectiveLockId) {
                        await AppointmentSlotLock.release(effectiveLockId, targetPatientId).catch(() => {});
                    }
                    return {
                        errorStatus: 409,
                        errorBody: {
                            success: false,
                            conflict: true,
                            reason: confirmRes.reason || 'BOOKING_CONFLICT',
                            message: confirmRes.message || 'This slot is no longer available. Please select another time.'
                        }
                    };
                }
                appointment = confirmRes.appointment;
            } else {
                appointment = await Appointment.create({
                    patient_id: targetPatientId,
                    dentist_id: effectiveDentistId,
                    clinic_id: effectiveClinicId,
                    request_id: requestId || null,
                    date: `${requestedDateStr}T00:00:00.000Z`,
                    appointment_date: requestedDateStr,
                    time_slot: normalizedSlot,
                    treatment: finalTreatment,
                    status: 'PENDING',
                    consultation_type: timing.consultationType,
                    capacity_lane: capacityLane,
                    duration_minutes: timing.durationMinutes,
                    buffer_minutes: timing.bufferMinutes,
                    scheduled_start_min: candStartMin,
                    released_slot_id: releasedSlotId || null,
                    qr_code_string: qrPayload,
                });
            }

            // Cross-process race safety check immediately after insert (defense-in-depth for pre-Migration-04 DBs)
            if (effectiveDentistId && appointment?.id) {
                try {
                    const postInsertAppts = await Appointment.find({ dentistId: effectiveDentistId });
                    const competing = postInsertAppts.filter(a => {
                        if (String(a.id) === String(appointment.id)) return false;
                        const aStatus = (a.status || '').toUpperCase();
                        if (aStatus === 'CANCELLED' || aStatus === 'CANCELED' || aStatus === 'REJECTED' || aStatus === 'NO_SHOW') return false;
                        const aDateStr = (a.appointment_date || a.date || '').split('T')[0];
                        if (aDateStr !== requestedDateStr) return false;
                        const occ = getAppointmentOccupiedInterval(a, rules);
                        if (candStartMin !== null && occ) {
                            if (capacityLane !== 'SHARED' && occ.consultationType.toUpperCase() !== capacityLane) return false;
                            return intervalsOverlap(candStartMin, candOccupiedEndMin, occ.startMin, occ.occupiedEndMin);
                        }
                        return String(a.time_slot || '').trim().toLowerCase() === normalizedSlot.toLowerCase();
                    });
                    if (competing.length > 0) {
                        const myKey = `${appointment.created_at || ''}_${appointment.id}`;
                        const earlierWinner = competing.some(c => `${c.created_at || ''}_${c.id}` < myKey);
                        if (earlierWinner) {
                            await supabaseAdmin.from('appointments').delete().eq('id', appointment.id);
                            return {
                                errorStatus: 409,
                                errorBody: {
                                    success: false,
                                    conflict: true,
                                    message: `The time slot (${normalizedSlot}) was just booked by another patient. Please select another slot.`
                                }
                            };
                        }
                    }
                } catch (_) {}
            }

            return { appointment };
        });

        if (bookingOutcome.errorStatus) {
            return res.status(bookingOutcome.errorStatus).json(bookingOutcome.errorBody);
        }
        const appointment = bookingOutcome.appointment;
        if (appointment?.id) {
            await AppointmentStatusHistory.logTransition({
                appointmentId: appointment.id,
                previousStatus: null,
                newStatus: appointment.status || 'PENDING',
                changedByUserId: req.user?.id || targetPatientId || null,
                changedByRole: req.user?.role || 'PATIENT',
                reason: treatment ? `Appointment booked for ${treatment}` : 'Appointment booked',
            });
        }

        // 📜 Immutable Patient Assignment Audit Record (Scenario A: Direct Booking)
        if (targetPatientId && dentistId) {
            try {
                const patientUser = await User.findById(targetPatientId).catch(() => null);
                const locRes = District.resolveDistrictFromLocation({
                    city: patientUser?.city,
                    district: patientUser?.district,
                    state: patientUser?.state,
                    pincode: patientUser?.pincode
                });

                const userRoleLower = (req.user?.role || '').toLowerCase();
                const isMainAdmin = userRoleLower === 'admin' || userRoleLower === 'primaryadmin' || userRoleLower === 'superadmin';
                const isSubAdmin = userRoleLower === 'sub-admin' || userRoleLower === 'subadmin';

                let source = ASSIGNMENT_SOURCES.PATIENT_DIRECT_BOOKING;
                let assignedRole = 'PATIENT';
                let assignedName = patientUser?.name || req.user?.name || 'Direct Patient Booking';
                let assignedUserId = targetPatientId;

                if (isMainAdmin) {
                    source = ASSIGNMENT_SOURCES.MAIN_ADMIN_ASSIGNMENT;
                    assignedRole = 'MAIN_ADMIN';
                    assignedName = req.user?.name || 'Main Admin';
                    assignedUserId = req.user?.id;
                } else if (isSubAdmin) {
                    source = ASSIGNMENT_SOURCES.SUB_ADMIN_ASSIGNMENT;
                    assignedRole = 'SUB_ADMIN';
                    assignedName = req.user?.name || 'Sub-Admin';
                    assignedUserId = req.user?.id;
                }

                await PatientAssignmentHistory.recordAssignment({
                    patientId: targetPatientId,
                    doctorId: dentistId,
                    appointmentId: appointment.id,
                    requestId: requestId || null,
                    assignedByUserId: assignedUserId,
                    assignedByName: assignedName,
                    assignedByRole: assignedRole,
                    assignmentSource: source,
                    districtId: locRes.districtId || null,
                    districtName: locRes.district || patientUser?.district || patientUser?.city || 'Unassigned / Review',
                    assignmentReason: treatment ? `Direct consultation booking for ${treatment}` : 'Patient consultation booking.',
                    status: 'ASSIGNED'
                });
            } catch (auditErr) {
                console.warn('⚠️ Patient assignment audit trail notice:', auditErr.message);
            }
        }

        // 🔗 Update Referral Attribution if patient was referred
        if (targetPatientId) {
            try {
                const docRec = dentistId ? await Dentist.findById(dentistId).catch(() => null) : null;
                const matchDoctorIds = Array.from(new Set(
                    [appointment.dentist_id, dentistId, docRec?.id, docRec?.user_id]
                        .filter(Boolean)
                        .map((v) => String(v).trim())
                ));
                await Referral.updateStatusForReferredUser(targetPatientId, 'CONSULTATION_BOOKED', {
                    appointment_id: appointment.id,
                    assigned_doctor_id: appointment.dentist_id || dentistId || null,
                    matchDoctorIds,
                });
            } catch (_) {}
        }

        // Fetch enriched record so notifications and response carry full patient, doctor, and clinic metadata
        const fullAppt = await Appointment.findById(appointment.id).catch(() => null);
        const includeFees = isAdminFeeViewer(req) || isCallerDoctor || isCallerClinic;
        const enrichedAppt = enrichAppointmentRecord(fullAppt || appointment, { includeFees });
        const patientDisplayName = enrichedAppt.patient_name || 'Patient';
        const doctorDisplayName = enrichedAppt.dentist_name || 'Selected Doctor';
        const resolvedClinicId = enrichedAppt.clinic_id || appointment.clinic_id || null;
        const clinicDisplayName = enrichedAppt.clinic_name || 'GS HEALTH Practice';
        const effectiveTreatment = appointment.treatment || treatment || 'Medical Consultation';

        // 🔔 1. Persistent Notification to Concerned Doctor (Doctor-isolated)
        const targetDoctorNotifId = String(appointment.dentist_id || dentistId || '').trim();
        if (targetDoctorNotifId && targetDoctorNotifId.toUpperCase() !== 'ALL') {
            await Notification.create({
                recipient_role: 'Dentist',
                recipient_id: targetDoctorNotifId,
                title: 'New Appointment Booking',
                message: `${patientDisplayName} booked an appointment (${effectiveTreatment}) with you on ${requestedDateStr} at ${normalizedSlot}. Status: PENDING.`,
                type: 'appointment_request',
                data: { appointmentId: String(appointment.id) }
            });
        }

        // 🔔 1b. Persistent Notification to Associated Clinic (ONLY when doctor belongs to a clinic)
        let clinicRecord = null;
        let clinicUser = null;
        if (resolvedClinicId) {
            clinicRecord = await Clinic.findById(resolvedClinicId).catch(() => null);
            if (clinicRecord?.user_id) {
                clinicUser = await User.findById(clinicRecord.user_id).catch(() => null);
            }
            await Notification.create({
                recipient_role: 'Clinic',
                recipient_id: resolvedClinicId,
                title: 'New Appointment Booking',
                message: `${patientDisplayName} booked an appointment with ${doctorDisplayName} on ${requestedDateStr} at ${normalizedSlot}. Status: PENDING.`,
                type: 'clinic_appointment_booked',
                data: { appointmentId: String(appointment.id), clinicId: String(resolvedClinicId) }
            });
        }

        // 🔔 2. Persistent Notification to Patient
        if (targetPatientId || appointment.patient_id) {
            await Notification.create({
                recipient_role: 'Patient',
                recipient_id: targetPatientId || appointment.patient_id,
                title: '✅ Appointment Booking Submitted',
                message: `Your appointment with ${doctorDisplayName} (${clinicDisplayName}) on ${requestedDateStr} at ${normalizedSlot} has been booked and is pending confirmation.`,
                type: 'appointment_booked',
                data: { appointmentId: String(appointment.id) }
            });
        }

        // 🔔 3. Persistent Notification to Admin
        await Notification.create({
            recipient_role: 'Admin',
            recipient_id: 'ALL_ADMINS',
            title: '📋 New Appointment Booked',
            message: `${patientDisplayName} booked an appointment with ${doctorDisplayName} (${clinicDisplayName}) on ${requestedDateStr} at ${normalizedSlot}.`,
            type: 'admin_appointment_booked'
        });

        // 🔔 4. Push & External Mobile Alerts (without simulating external SMS/WhatsApp delivery)
        let doctorExternalAlert = { success: false, providerConfigured: isWhatsAppProviderConfigured(), whatsappStatus: 'NotAttempted' };
        let clinicExternalAlert = { success: false, providerConfigured: isWhatsAppProviderConfigured(), whatsappStatus: 'NotAttempted' };
        try {
            const targetDocId = appointment.dentist_id || dentistId;
            const docAlertTask = targetDocId
                ? (async () => {
                    const docRec = await Dentist.findById(targetDocId).catch(() => null);
                    const docUser = docRec?.users || (docRec?.user_id ? await User.findById(docRec.user_id).catch(() => null) : null);
                    const docPhone = docUser?.phone || docRec?.phone || '';
                    if (!docPhone) return doctorExternalAlert;
                    const publicClinicContactForAlert = resolvePublicClinicPhone({
                        clinic: clinicRecord || null,
                        dentist: docRec ? { ...docRec, users: docUser || docRec.users } : null,
                    });
                    return await sendDoctorBookingAlert({
                        doctorPhone: docPhone,
                        doctorName: doctorDisplayName,
                        clinicName: clinicDisplayName,
                        clinicPhone: publicClinicContactForAlert.clinicPhoneFormatted || '',
                        patientName: patientDisplayName,
                        appointmentDate: requestedDateStr,
                        appointmentTime: normalizedSlot,
                        appointmentType: effectiveTreatment,
                        bookingId: String(appointment.id)
                    });
                })()
                : Promise.resolve(doctorExternalAlert);

            const clinicPhone = clinicRecord?.phone || clinicUser?.phone || '';
            const clinicAlertTask = (resolvedClinicId && clinicPhone)
                ? sendClinicBookingAlert({
                    clinicPhone,
                    clinicName: clinicDisplayName,
                    doctorName: doctorDisplayName,
                    patientName: patientDisplayName,
                    appointmentDate: requestedDateStr,
                    appointmentTime: normalizedSlot,
                    bookingId: String(appointment.id)
                })
                : Promise.resolve(clinicExternalAlert);

            const [docAlertRes, clinicAlertRes] = await Promise.allSettled([docAlertTask, clinicAlertTask]);
            if (docAlertRes.status === 'fulfilled' && docAlertRes.value) {
                doctorExternalAlert = docAlertRes.value;
            }
            if (clinicAlertRes.status === 'fulfilled' && clinicAlertRes.value) {
                clinicExternalAlert = clinicAlertRes.value;
            }
        } catch (extErr) {
            console.warn('⚠️ External booking notification dispatch notice:', extErr.message);
        }

        res.status(201).json({
            success: true,
            message: 'Appointment request submitted successfully.',
            appointment: enrichedAppt,
            notificationStatus: {
                inAppClinicNotified: Boolean(resolvedClinicId),
                inAppDoctorNotified: true,
                externalSmsWhatsappConfigured: isWhatsAppProviderConfigured(),
                doctorExternalAlert,
                clinicExternalAlert
            }
        });
    } catch (err) {
        console.error('Booking Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to book appointment.' });
    }
};

// 2. GET APPOINTMENTS
exports.getAppointments = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to fetch appointments.'
            });
        }

        const { patientId, dentistId, clinicId, status } = req.query;
        let query = {};
        if (status) query.status = status;

        const callerRoleLower = (req.user?.role || '').toString().trim().toLowerCase();
        const callerCtx = await resolveCallerAccessContext(req);
        if (callerCtx.isSubAdmin && typeof District.ensureHydrated === 'function') {
            await District.ensureHydrated().catch(() => { });
        }
        const isCallerPatient = callerRoleLower === 'patient';
        const isCallerDoctor = callerRoleLower === 'dentist' || callerRoleLower === 'doctor';
        const isCallerClinic = callerRoleLower === 'clinic' || callerRoleLower === 'clinic_admin' || callerRoleLower === 'clinic_manager';
        const isAdmin = callerCtx.isMainAdmin || callerCtx.isSubAdmin;

        if (!isCallerPatient && !isCallerDoctor && !isCallerClinic && !isAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Your role is not authorized to view appointments.'
            });
        }

        if (isCallerPatient) {
            const callerIdStr = String(req.user.id).trim();
            if (patientId && String(patientId).trim() !== callerIdStr) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: Patients can only view their own appointments.'
                });
            }
            const user = await User.findById(req.user.id).catch(() => null) || req.user;
            const possibleIds = [req.user.id];
            if (user && user.name) possibleIds.push(user.name);
            if (user && user.email) possibleIds.push(user.email);
            query.patient_id = { $in: possibleIds };
        } else if (patientId) {
            const user = await User.findById(patientId).catch(() => null);
            const possibleIds = [patientId];
            if (user && user.id) possibleIds.push(user.id);
            if (user && user.name) possibleIds.push(user.name);
            if (user && user.email) possibleIds.push(user.email);
            query.patient_id = { $in: possibleIds };
        }

        if (isCallerDoctor) {
            // Strict doctor RBAC isolation: logged-in doctor can ONLY read their own appointments
            const dentist = await Dentist.findById(req.user.id).catch(() => null)
                || await Dentist.findOne({ user_id: req.user.id }).catch(() => null);
            const ownDocIds = new Set([String(req.user.id).trim()]);
            if (dentist?.id) ownDocIds.add(String(dentist.id).trim());
            if (dentist?.user_id) ownDocIds.add(String(dentist.user_id).trim());

            const requestedDocId = dentistId ? String(dentistId).trim() : '';
            if (requestedDocId && !ownDocIds.has(requestedDocId)) {
                return res.status(403).json({
                    success: false,
                    message: "Access Denied: You cannot view another doctor's appointments."
                });
            }
            const possibleDocIds = Array.from(ownDocIds);
            if (dentist?.name) possibleDocIds.push(dentist.name);
            if (req.user.name) possibleDocIds.push(req.user.name);
            query.dentist_id = { $in: possibleDocIds };
        } else if (dentistId && !isCallerPatient && !isCallerClinic) {
            const dentist = await Dentist.findById(dentistId).catch(() => null) || await Dentist.findOne({ user_id: dentistId }).catch(() => null);
            const possibleDocIds = [dentistId];
            if (dentist) {
                if (dentist.id) possibleDocIds.push(dentist.id);
                if (dentist.user_id) possibleDocIds.push(dentist.user_id);
                if (dentist.name) possibleDocIds.push(dentist.name);
            }
            query.dentist_id = { $in: possibleDocIds };
        }

        if (isCallerClinic) {
            // Strict clinic RBAC isolation: clinic user can only read bookings of its own clinic
            let resolvedClinic = await resolveClinicRecordAndDoctorIds(req.user.id).catch(() => ({ clinicId: null, doctorIds: [] }));
            if (!resolvedClinic?.clinicId) {
                const ownClinicRow = await Clinic.findOne({ user_id: req.user.id }).catch(() => null)
                    || await Clinic.findById(req.user.id).catch(() => null);
                if (ownClinicRow?.id) {
                    resolvedClinic = { clinicId: String(ownClinicRow.id), doctorIds: [] };
                }
            }
            if (clinicId && String(clinicId).trim() !== String(resolvedClinic?.clinicId || '').trim() && String(clinicId).trim() !== String(req.user.id).trim()) {
                return res.status(403).json({
                    success: false,
                    message: "Access Denied: You cannot view another clinic's appointments."
                });
            }
            if (!resolvedClinic?.clinicId) {
                return res.json({ success: true, count: 0, appointments: [] });
            }
            query.clinic_id = resolvedClinic.clinicId;
            query.clinic_dentist_ids = resolvedClinic.doctorIds || [];
        } else if (clinicId && isAdmin) {
            const resolvedClinic = await resolveClinicRecordAndDoctorIds(clinicId);
            if (!resolvedClinic.clinicId) {
                return res.json({ success: true, count: 0, appointments: [] });
            }
            query.clinic_id = resolvedClinic.clinicId;
            query.clinic_dentist_ids = resolvedClinic.doctorIds;
        }

        // If Sub-Admin explicitly queries ?patientId= for a patient outside their assigned district, reject with 403
        if (callerCtx.isSubAdmin && patientId) {
            const targetPatient = await User.findById(patientId).catch(() => null);
            if (!targetPatient) {
                return res.status(404).json({ success: false, message: 'Patient record not found.' });
            }
            const check = SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, targetPatient);
            if (!check.allowed) {
                return res.status(403).json({
                    success: false,
                    code: 'DISTRICT_ACCESS_DENIED',
                    message: 'Access Denied: You cannot view appointments for patients outside your assigned district.'
                });
            }
        }

        const rawList = await Appointment.find(query);
        let subAdminPatientMap = null;
        if (callerCtx.isSubAdmin) {
            const allPatients = await User.find({ role: 'Patient' }).catch(() => []);
            subAdminPatientMap = new Map();
            for (const p of (allPatients || [])) {
                if (p?.id) subAdminPatientMap.set(String(p.id).trim(), p);
                if (p?.email) subAdminPatientMap.set(String(p.email).trim().toLowerCase(), p);
            }
        }

        // Deduplicate appointment records by primary id (and enforce strict Sub-Admin patient district scoping)
        const seenAppointmentIds = new Set();
        const uniqueRawList = [];
        for (const row of (rawList || [])) {
            const key = row && row.id != null ? String(row.id).trim() : '';
            if (key && seenAppointmentIds.has(key)) continue;
            if (callerCtx.isSubAdmin) {
                const pObj = (row.patient && typeof row.patient === 'object' && Object.keys(row.patient).length > 0)
                    ? row.patient
                    : (subAdminPatientMap?.get(String(row.patient_id || '').trim()) || subAdminPatientMap?.get(String(row.patient_id || '').trim().toLowerCase()) || null);
                const locPayload = pObj || {
                    city: row.patient_city || '',
                    pincode: row.patient_pincode || '',
                    state: row.patient_state || ''
                };
                if (!SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, locPayload).allowed) {
                    continue;
                }
            }
            if (key) seenAppointmentIds.add(key);
            uniqueRawList.push(row);
        }

        // Optional server-side scope filter (?scope=upcoming|past|cancelled) using IST timezone & status rules
        // Strictly additive and backward-compatible (when omitted, returns all authorized appointments).
        const scopeFilter = String(req.query.scope || '').trim().toLowerCase();
        let scopedRawList = uniqueRawList;
        if (scopeFilter === 'upcoming' || scopeFilter === 'past' || scopeFilter === 'cancelled') {
            let rules = { timezone: 'Asia/Kolkata' };
            try {
                const loadedRules = getBookingRulesConfig();
                if (loadedRules && typeof loadedRules === 'object') rules = loadedRules;
            } catch (_) {}
            const tz = rules?.timezone || 'Asia/Kolkata';
            const nowParts = getNowPartsInTimezone(new Date(), tz);
            const todayYmd = nowParts.ymd || formatLocalYmd(new Date());
            const nowMin = Number.isFinite(nowParts.minutes) ? nowParts.minutes : 0;

            const cancelledStatuses = new Set(['CANCELLED', 'CANCELED', 'REJECTED', 'DECLINED']);
            const pastOnlyStatuses = new Set(['COMPLETED', 'NO_SHOW', 'NO SHOW', 'CLOSED', 'EXPIRED']);

            const isFutureOrToday = (row) => {
                const rawDate = row.appointment_date || row.date || '';
                const ymd = normalizeDateToTimezoneYmd(rawDate, tz);
                if (!ymd) return false;
                if (ymd > todayYmd) return true;
                if (ymd < todayYmd) return false;
                const slot = String(row.time_slot || row.timeSlot || '').trim();
                const startMin = slot ? parseClockSlotMinutes(slot) : null;
                return startMin === null ? true : startMin >= nowMin;
            };

            scopedRawList = uniqueRawList.filter((row) => {
                const st = String(row?.status || '').trim().toUpperCase();
                if (scopeFilter === 'cancelled') return cancelledStatuses.has(st);
                if (scopeFilter === 'upcoming') {
                    if (cancelledStatuses.has(st) || pastOnlyStatuses.has(st)) return false;
                    return isFutureOrToday(row);
                }
                // scope === 'past'
                if (cancelledStatuses.has(st)) return false;
                if (pastOnlyStatuses.has(st)) return true;
                return !isFutureOrToday(row);
            });
        }

        const totalCount = scopedRawList.length;
        const parsedLimit = req.query.limit !== undefined ? parseInt(String(req.query.limit), 10) : NaN;
        const effectiveLimitForPage = Number.isFinite(parsedLimit) && parsedLimit > 0 ? Math.min(parsedLimit, 100) : 50;
        const parsedPage = req.query.page !== undefined ? parseInt(String(req.query.page), 10) : NaN;
        const parsedOffset = req.query.offset !== undefined
            ? parseInt(String(req.query.offset), 10)
            : (Number.isFinite(parsedPage) && parsedPage > 1 ? (parsedPage - 1) * effectiveLimitForPage : 0);
        const safeOffset = Number.isFinite(parsedOffset) && parsedOffset > 0 ? parsedOffset : 0;
        const effectiveSliceLimit = Number.isFinite(parsedLimit) && parsedLimit > 0
            ? Math.min(parsedLimit, 100)
            : (Number.isFinite(parsedPage) ? effectiveLimitForPage : NaN);
        const pagedRawList = Number.isFinite(effectiveSliceLimit) && effectiveSliceLimit > 0
            ? scopedRawList.slice(safeOffset, safeOffset + effectiveSliceLimit)
            : (safeOffset > 0 ? scopedRawList.slice(safeOffset) : scopedRawList);

        const allReferrals = await Referral.find().catch(() => []);
        const referralByApptId = new Map();
        for (const r of (allReferrals || [])) {
            if (r?.appointment_id) referralByApptId.set(String(r.appointment_id), r);
        }

        const includeFees = isAdminFeeViewer(req) || isCallerDoctor || isCallerClinic;
        const clinicCacheById = new Map();
        const dentistCacheById = new Map();
        const patientCacheById = new Map();
        const getCachedPatient = async (pid) => {
            const key = String(pid || '').trim();
            if (!key) return null;
            if (!patientCacheById.has(key)) {
                patientCacheById.set(key, await User.findById(key).catch(() => null));
            }
            return patientCacheById.get(key);
        };
        const getCachedClinic = async (cid) => {
            const key = String(cid || '').trim();
            if (!key) return null;
            if (!clinicCacheById.has(key)) {
                clinicCacheById.set(key, await Clinic.findById(key).catch(() => null));
            }
            return clinicCacheById.get(key);
        };
        const getCachedDentist = async (did) => {
            const key = String(did || '').trim();
            if (!key) return null;
            if (!dentistCacheById.has(key)) {
                const doc = await Dentist.findById(key).catch(() => null)
                    || await Dentist.findOne({ user_id: key }).catch(() => null);
                dentistCacheById.set(key, doc || null);
            }
            return dentistCacheById.get(key);
        };

        const enrichedList = await Promise.all(pagedRawList.map(async (a) => {
            let apptInput = a;
            const hasJoinedPatient = a?.patient && typeof a.patient === 'object' && Object.keys(a.patient).length > 0;
            if (!hasJoinedPatient && a?.patient_id) {
                const fetchedPatient = await getCachedPatient(a.patient_id);
                if (fetchedPatient) {
                    apptInput = { ...a, patient: fetchedPatient };
                }
            }
            const enriched = enrichAppointmentRecord(apptInput, { includeFees });
            const linkedRef = referralByApptId.get(String(a.id));
            if (linkedRef) {
                enriched.referral_id = linkedRef.id;
                enriched.referral_source = linkedRef.referrer_patient_name || 'Patient Referral';
            }
            if ((!enriched.dentist_name || !enriched.clinic_phone) && (a?.dentist_id || enriched.clinic_id)) {
                try {
                    const doc = a?.dentist_id ? await getCachedDentist(a.dentist_id) : null;
                    const user = doc?.users || (doc?.user_id ? await User.findById(doc.user_id).catch(() => null) : null)
                        || (a?.dentist_id ? await User.findById(a.dentist_id).catch(() => null) : null);
                    if (!enriched.dentist_name) {
                        const fallbackName = (user?.name || doc?.name || '').toString().trim();
                        if (fallbackName) {
                            const formatted = (fallbackName.toLowerCase().startsWith('dr.') || fallbackName.toLowerCase().startsWith('dr '))
                                ? fallbackName
                                : `Dr. ${fallbackName}`;
                            enriched.dentist_name = formatted;
                            if (enriched.selectedDoctor) {
                                enriched.selectedDoctor.name = formatted;
                                if (!enriched.selectedDoctor.specialty && (doc?.speciality || doc?.specialty)) {
                                    enriched.selectedDoctor.specialty = doc.speciality || doc.specialty;
                                    enriched.doctor_specialty = enriched.selectedDoctor.specialty;
                                }
                            }
                        }
                    }
                    if (!enriched.clinic_phone) {
                        const clinicRec = enriched.clinic_id
                            ? await getCachedClinic(enriched.clinic_id)
                            : (doc?.clinic_id ? await getCachedClinic(doc.clinic_id) : null);
                        const fallbackClinicContact = resolvePublicClinicPhone({
                            clinic: clinicRec,
                            dentistClinic: doc?.clinics || null,
                            dentist: doc ? { ...doc, users: user || doc.users } : null,
                        });
                        if (fallbackClinicContact.clinicContactAvailable) {
                            enriched.clinic_phone = fallbackClinicContact.clinicPhoneFormatted;
                            enriched.clinicPhone = fallbackClinicContact.clinicPhone;
                            enriched.clinicPhoneFormatted = fallbackClinicContact.clinicPhoneFormatted;
                            enriched.clinic_contact_number = fallbackClinicContact.clinicPhoneFormatted;
                            enriched.clinicContactAvailable = true;
                            if (enriched.clinic && typeof enriched.clinic === 'object') {
                                enriched.clinic.phone = fallbackClinicContact.clinicPhoneFormatted;
                            }
                            if (enriched.selectedDoctor && typeof enriched.selectedDoctor === 'object') {
                                enriched.selectedDoctor.phone = fallbackClinicContact.clinicPhoneFormatted;
                                enriched.selectedDoctor.clinicPhone = fallbackClinicContact.clinicPhone;
                                enriched.selectedDoctor.clinicPhoneFormatted = fallbackClinicContact.clinicPhoneFormatted;
                                enriched.selectedDoctor.clinicContactAvailable = true;
                            }
                        }
                    }
                } catch (_) {}
            }
            return sanitizeAppointmentDoctorForViewer(enriched, req);
        }));

        const effectiveLimit = (Number.isFinite(Number(req.query.limit)) && Number(req.query.limit) > 0)
            ? Math.min(Number(req.query.limit), 100)
            : 50;
        const effectivePage = Math.floor(safeOffset / effectiveLimit) + 1;
        const totalPages = totalCount === 0 ? 0 : Math.ceil(totalCount / effectiveLimit);
        const hasMore = safeOffset + enrichedList.length < totalCount;

        res.json({
            success: true,
            count: enrichedList.length,
            totalCount,
            offset: safeOffset,
            hasMore,
            pagination: {
                page: effectivePage,
                limit: effectiveLimit,
                total: totalCount,
                totalPages,
                hasMore,
            },
            appointments: enrichedList
        });
    } catch (err) {
        console.error('Get Appointments Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch appointments.' });
    }
};

// 3. DENTIST / CLINIC / ADMIN: ACCEPT APPOINTMENT [PENDING -> CONFIRMED]
exports.acceptAppointment = async (req, res) => {
    const { id } = req.params;
    try {
        const appointment = await Appointment.findById(id);
        if (!appointment) {
            return res.status(404).json({ success: false, message: 'Appointment not found.' });
        }

        const authResult = await _verifyAppointmentAccess(req, appointment, { allowPatientOwner: false });
        if (!authResult.authorized) {
            return res.status(authResult.status).json({ success: false, message: authResult.message });
        }

        const transitionCheck = _validateAppointmentTransition(appointment, {
            allowedStatuses: new Set(['PENDING', 'RESCHEDULED']),
            actionLabel: 'confirm appointment',
        });
        if (!transitionCheck.valid) {
            return res.status(transitionCheck.status).json(transitionCheck.body);
        }

        await Appointment.findByIdAndUpdate(id, { status: 'CONFIRMED' });
        await AppointmentStatusHistory.logTransition({
            appointmentId: id,
            previousStatus: appointment.status,
            newStatus: 'CONFIRMED',
            changedByUserId: req.user?.id || null,
            changedByRole: req.user?.role || 'STAFF',
            reason: 'Appointment confirmed'
        });
        const fullAppt = await Appointment.findById(id).catch(() => null);
        const enriched = enrichAppointmentRecord(fullAppt || { ...appointment, status: 'CONFIRMED' });
        const docName = enriched.dentist_name || 'your doctor';
        const patName = enriched.patient_name || 'Patient';
        const apptDateStr = (enriched.date || '').toString().split('T')[0];

        const acceptPatientId = String(appointment.patient_id || '').trim();
        if (acceptPatientId && acceptPatientId.toUpperCase() !== 'ALL') {
            await Notification.create({
                recipient_role: 'Patient',
                recipient_id: acceptPatientId,
                title: '🎉 Appointment Confirmed',
                message: `Your appointment with ${docName} for ${appointment.treatment} on ${apptDateStr} at ${appointment.time_slot} has been confirmed.`,
                type: 'appointment_confirmed',
                data: { appointmentId: String(id) }
            });
        }

        await Notification.create({
            recipient_role: 'Admin',
            recipient_id: 'ALL_ADMINS',
            title: '✅ Appointment Confirmed',
            message: `${docName} confirmed the appointment for ${patName} (${apptDateStr} at ${appointment.time_slot}).`,
            type: 'admin_appointment_confirmed',
            data: { appointmentId: String(id) }
        });

        const confirmedClinicId = enriched.clinic_id || appointment.clinic_id;
        if (confirmedClinicId) {
            await Notification.create({
                recipient_role: 'Clinic',
                recipient_id: confirmedClinicId,
                title: 'Appointment Confirmed',
                message: `${docName} confirmed visit for ${patName} (${apptDateStr} at ${appointment.time_slot}).`,
                type: 'clinic_appointment_confirmed',
                data: { appointmentId: String(id), clinicId: String(confirmedClinicId) }
            });
        }

        let whatsappNotification = {
            success: false,
            providerConfigured: isWhatsAppProviderConfigured(),
            whatsappStatus: 'NotAttempted',
            deliveryConfirmed: false,
        };
        try {
            const patientPhoneForWa = (enriched.patient_phone || appointment.patient_phone || '').toString().trim();
            const clinicLabelForWa = String(enriched.clinic_name || '').trim();
            whatsappNotification = await sendAppointmentConfirmedWhatsApp({
                appointmentId: String(id),
                patientPhone: patientPhoneForWa,
                patientName: patName,
                doctorName: docName,
                clinicName: clinicLabelForWa,
                appointmentDate: apptDateStr,
                appointmentTime: appointment.time_slot || '',
                consultationMode: enriched.consultation_mode || enriched.consultation_type || '',
            });
        } catch (waErr) {
            console.warn('⚠️ Appointment confirmation WhatsApp notice:', waErr.message);
            whatsappNotification = {
                success: false,
                providerConfigured: isWhatsAppProviderConfigured(),
                whatsappStatus: 'Failed',
                deliveryConfirmed: false,
                error: waErr.message,
            };
        }

        res.json({
            success: true,
            message: 'Appointment confirmed successfully.',
            appointment: enriched,
            whatsappNotification,
        });
    } catch (err) {
        console.error('Accept Appointment Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to accept appointment.' });
    }
};

// 4. DENTIST / CLINIC / ADMIN: REJECT APPOINTMENT [PENDING -> REJECTED]
exports.rejectAppointment = async (req, res) => {
    const { id } = req.params;
    const { reason } = req.body;
    try {
        const appointment = await Appointment.findById(id);
        if (!appointment) {
            return res.status(404).json({ success: false, message: 'Appointment not found.' });
        }

        const authResult = await _verifyAppointmentAccess(req, appointment, { allowPatientOwner: false });
        if (!authResult.authorized) {
            return res.status(authResult.status).json({ success: false, message: authResult.message });
        }

        const transitionCheck = _validateAppointmentTransition(appointment, {
            allowedStatuses: new Set(['PENDING', 'RESCHEDULED']),
            actionLabel: 'decline appointment',
        });
        if (!transitionCheck.valid) {
            return res.status(transitionCheck.status).json(transitionCheck.body);
        }

        await Appointment.findByIdAndUpdate(id, { status: 'REJECTED' });
        await AppointmentStatusHistory.logTransition({
            appointmentId: id,
            previousStatus: appointment.status,
            newStatus: 'REJECTED',
            changedByUserId: req.user?.id || null,
            changedByRole: req.user?.role || 'STAFF',
            reason: reason || 'Appointment declined'
        });
        const fullAppt = await Appointment.findById(id).catch(() => null);
        const enriched = enrichAppointmentRecord(fullAppt || { ...appointment, status: 'REJECTED' });
        const docName = enriched.dentist_name || 'Doctor';
        const patName = enriched.patient_name || 'Patient';

        const rejectPatientId = String(appointment.patient_id || '').trim();
        if (rejectPatientId && rejectPatientId.toUpperCase() !== 'ALL') {
            await Notification.create({
                recipient_role: 'Patient',
                recipient_id: rejectPatientId,
                title: '❌ Appointment Request Declined',
                message: `${docName} was unable to accept appointment. ${reason || 'Please select an alternate date or doctor.'}`,
                type: 'appointment_rejected',
                data: { appointmentId: String(id) }
            });
        }

        await Notification.create({
            recipient_role: 'Admin',
            recipient_id: 'ALL_ADMINS',
            title: '⚠️ Appointment Request Declined',
            message: `Appointment for ${patName} with ${docName} was declined. ${reason || ''}`.trim(),
            type: 'admin_appointment_rejected',
            data: { appointmentId: String(id) }
        });

        res.json({ success: true, message: 'Appointment rejected.', appointment: enriched });
    } catch (err) {
        console.error('Reject Appointment Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to reject appointment.' });
    }
};

// 5. RESCHEDULE APPOINTMENT [-> RESCHEDULED: Unified conflict + buffer + blocked slot protection]
exports.rescheduleAppointment = async (req, res) => {
    const { id } = req.params;
    const { date, timeSlot } = req.body;
    try {
        const appointment = await Appointment.findById(id);
        if (!appointment) {
            return res.status(404).json({ success: false, message: 'Appointment not found.' });
        }

        const authResult = await _verifyAppointmentAccess(req, appointment, { allowPatientOwner: true });
        if (!authResult.authorized) {
            return res.status(authResult.status).json({
                success: false,
                message: authResult.message || 'Access Denied: You are not authorized to reschedule this appointment.'
            });
        }

        const transitionCheck = _validateAppointmentTransition(appointment, {
            allowedStatuses: new Set(['PENDING', 'CONFIRMED', 'ACCEPTED', 'DENTIST_ACCEPTED', 'DELAYED', 'RESCHEDULED']),
            actionLabel: 'reschedule appointment',
        });
        if (!transitionCheck.valid) {
            return res.status(transitionCheck.status).json(transitionCheck.body);
        }

        const newDateStr = date ? DoctorAvailability.extractDateYmd(date) : (appointment.date ? DoctorAvailability.extractDateYmd(appointment.date) : '');
        const newSlot = (timeSlot || appointment.time_slot || '').trim();
        const reschedCheck = checkSlotBookableForDateYmd(newDateStr, newSlot);
        if (!reschedCheck.bookable) {
            return res.status(400).json({
                success: false,
                reason: reschedCheck.reason,
                message: reschedCheck.message
            });
        }

        const lockKey = appointment.dentist_id || id;
        const outcome = await _withDoctorBookingLock(lockKey, async () => {
            const rules = getBookingRulesConfig();
            const prevMeta = extractAppointmentScheduleMeta(appointment);
            const mode = normalizeConsultationType(prevMeta.consultationType || appointment.consultation_type, appointment.treatment || '');
            let timing = getConsultationTimingForType(mode, rules);
            let candStart = parseClockSlotMinutes(newSlot);
            let candConsultEnd = candStart !== null ? candStart + timing.durationMinutes : null;
            let candOccupiedEnd = candStart !== null ? candStart + timing.totalBlockedMinutes : null;
            let capacityLane = 'SHARED';

            if (appointment.dentist_id) {
                const resolvedDoctor = await Dentist.findById(appointment.dentist_id).catch(() => null);
                if (resolvedDoctor && !isDoctorRecordAvailable(resolvedDoctor)) {
                    return {
                        errorStatus: 409,
                        errorBody: { success: false, message: 'Doctor is currently unavailable for rescheduling.' }
                    };
                }
                const avail = await DoctorAvailability.findOne({ dentist_id: appointment.dentist_id, date: newDateStr });
                const schedule = sanitizeSmartSchedule(await DoctorAvailability.getSchedule(appointment.dentist_id));
                const blockedSlots = await DoctorAvailability.getBlockedSlotsForDate(appointment.dentist_id, newDateStr);
                const existingDentistAppts = await Appointment.find({ dentistId: appointment.dentist_id });

                const schedCheck = validateSlotAgainstSchedule({
                    schedule,
                    dateYmd: newDateStr,
                    timeSlot: newSlot,
                    consultationType: mode,
                    activeAppointments: existingDentistAppts,
                    blockedSlots,
                    explicitDateRecord: avail,
                    excludeAppointmentId: id,
                    rulesOverride: rules,
                });
                if (!schedCheck.valid) {
                    return {
                        errorStatus: schedCheck.status || 409,
                        errorBody: {
                            success: false,
                            reason: schedCheck.reason,
                            isBlocked: Boolean(schedCheck.isBlocked),
                            conflict: Boolean(schedCheck.conflict),
                            message: schedCheck.message,
                        }
                    };
                }

                timing = {
                    consultationType: schedCheck.timing.consultationType,
                    durationMinutes: schedCheck.timing.durationMinutes,
                    bufferMinutes: schedCheck.timing.bufferMinutes,
                    totalBlockedMinutes: schedCheck.timing.durationMinutes + schedCheck.timing.bufferMinutes,
                };
                capacityLane = schedCheck.timing.capacityLane;
                candStart = schedCheck.timing.startMin;
                candConsultEnd = schedCheck.timing.consultEndMin;
                candOccupiedEnd = schedCheck.timing.occupiedEndMin;

                // Ensure no other patient currently holds an active lock on the target rescheduled slot
                const activeLocks = await AppointmentSlotLock.findActiveForDoctorAndDate(appointment.dentist_id, newDateStr).catch(() => []);
                const lockConflict = (activeLocks || []).find(l =>
                    String(l.patient_id) !== String(appointment.patient_id || '') &&
                    (capacityLane === 'SHARED' || String(l.consultation_type || '').toUpperCase() === capacityLane) &&
                    intervalsOverlap(candStart, candOccupiedEnd, Number(l.start_min), Number(l.end_min))
                );
                if (lockConflict) {
                    return {
                        errorStatus: 409,
                        errorBody: {
                            success: false,
                            conflict: true,
                            reason: 'SLOT_LOCKED',
                            message: 'This slot is currently being reserved by another patient. Please select another time.'
                        }
                    };
                }
            }

            const nextMeta = {
                consultationType: timing.consultationType,
                durationMinutes: timing.durationMinutes,
                bufferMinutes: timing.bufferMinutes,
                scheduledStartTime: newSlot,
                scheduledEndTime: candConsultEnd !== null ? minutesToClockSlot(candConsultEnd) : null,
                bufferEndTime: candOccupiedEnd !== null ? minutesToClockSlot(candOccupiedEnd) : null,
                delayMinutes: 0,
                estimatedDelayMinutes: 0,
                estimatedStartTime: null,
                ...(prevMeta.rescheduleRequest
                    ? { rescheduleRequest: { ...prevMeta.rescheduleRequest, status: 'APPROVED', resolvedAt: new Date().toISOString() } }
                    : {}),
            };

            await Appointment.findByIdAndUpdate(id, {
                date: `${newDateStr}T00:00:00.000Z`,
                appointment_date: newDateStr,
                time_slot: newSlot,
                status: 'RESCHEDULED',
                consultation_type: timing.consultationType,
                capacity_lane: capacityLane,
                duration_minutes: timing.durationMinutes,
                buffer_minutes: timing.bufferMinutes,
                delay_minutes: 0,
                scheduled_start_min: candStart,
                qr_code_string: encodeAppointmentQrWithMeta(appointment.qr_code_string, nextMeta),
            });
            return { nextMeta };
        });

        if (outcome.errorStatus) {
            return res.status(outcome.errorStatus).json(outcome.errorBody);
        }

        await AppointmentStatusHistory.logTransition({
            appointmentId: id,
            previousStatus: appointment.status,
            newStatus: 'RESCHEDULED',
            changedByUserId: req.user?.id || null,
            changedByRole: req.user?.role || 'USER',
            reason: `Rescheduled to ${newDateStr} at ${newSlot}`,
        });

        const fullAppt = await Appointment.findById(id).catch(() => null);
        const enriched = enrichAppointmentRecord(fullAppt || {
            ...appointment,
            date: date ? new Date(date).toISOString() : appointment.date,
            time_slot: newSlot,
            status: 'RESCHEDULED'
        });
        const docName = enriched.dentist_name || 'Doctor';
        const patName = enriched.patient_name || 'Patient';

        const reschedPatientId = String(appointment.patient_id || '').trim();
        if (reschedPatientId && reschedPatientId.toUpperCase() !== 'ALL') {
            await Notification.create({
                recipient_role: 'Patient',
                recipient_id: reschedPatientId,
                title: '📅 Rescheduling confirmation',
                message: `Your appointment with ${docName} is confirmed for ${newDateStr} at ${newSlot}.`,
                type: 'appointment_rescheduled',
                data: { appointmentId: String(id) }
            });
        }

        if (appointment.dentist_id) {
            await Notification.create({
                recipient_role: 'Dentist',
                recipient_id: appointment.dentist_id,
                title: '📅 Rescheduling confirmation',
                message: `Appointment with ${patName} has been rescheduled to ${newDateStr} at ${newSlot}.`,
                type: 'appointment_rescheduled',
                data: { appointmentId: String(id) }
            });
        }

        await Notification.create({
            recipient_role: 'Admin',
            recipient_id: 'ALL_ADMINS',
            title: '📅 Appointment Rescheduled',
            message: `Appointment for ${patName} with ${docName} was rescheduled to ${newDateStr} at ${newSlot}.`,
            type: 'admin_appointment_rescheduled',
            data: { appointmentId: String(id) }
        });

        res.json({ success: true, message: 'Appointment rescheduled successfully.', appointment: enriched });
    } catch (err) {
        res.status(500).json({ success: false, message: 'Failed to reschedule appointment.' });
    }
};

// 6. CANCEL APPOINTMENT [-> CANCELLED: RELEASES SLOT IMMEDIATELY]
exports.cancelAppointment = async (req, res) => {
    const { id } = req.params;
    try {
        const appointment = await Appointment.findById(id);
        if (!appointment) {
            // Also support cancelling a patient's own Pending consultation/problem request
            // when the My Visits card references a patient_problem_requests record ID.
            const problemReq = await PatientProblemRequest.findById(id).catch(() => null);
            if (!problemReq) {
                return res.status(404).json({ success: false, message: 'Appointment not found.' });
            }
            const reqAuth = await _verifyAppointmentAccess(
                req,
                {
                    patient_id: problemReq.patient_id,
                    dentist_id: problemReq.suggested_dentist_id || null,
                    clinic_id: problemReq.clinic_id || null,
                },
                { allowPatientOwner: true }
            );
            if (!reqAuth.authorized) {
                return res.status(reqAuth.status).json({
                    success: false,
                    message: reqAuth.message || 'Access Denied: You are not authorized to cancel this appointment.'
                });
            }
            const reqStatusUpper = String(problemReq.status || 'PENDING').trim().toUpperCase();
            if (reqStatusUpper === 'COMPLETED' || FINALIZED_APPOINTMENT_STATUSES.has(reqStatusUpper) || reqStatusUpper === 'CLOSED') {
                return res.status(409).json({
                    success: false,
                    code: reqStatusUpper === 'COMPLETED' ? 'APPOINTMENT_ALREADY_COMPLETED' : 'APPOINTMENT_FINALIZED',
                    message: `Cannot cancel appointment because it is already ${problemReq.status}.`
                });
            }
            const updatedReq = await PatientProblemRequest.findByIdAndUpdate(id, {
                status: 'CANCELLED',
            });
            return res.json({
                success: true,
                message: 'Appointment cancelled successfully.',
                appointment: updatedReq || { ...problemReq, status: 'CANCELLED' },
            });
        }

        // Strict Role & Ownership Authorization Guard (Fail-Closed: never allows unauthenticated access)
        const authResult = await _verifyAppointmentAccess(req, appointment, { allowPatientOwner: true });
        if (!authResult.authorized) {
            return res.status(authResult.status).json({
                success: false,
                message: authResult.message || 'Access Denied: You are not authorized to cancel this appointment.'
            });
        }

        const transitionCheck = _validateAppointmentTransition(appointment, {
            allowedStatuses: null,
            actionLabel: 'cancel appointment',
        });
        if (!transitionCheck.valid) {
            return res.status(transitionCheck.status).json(transitionCheck.body);
        }

        await Appointment.findByIdAndUpdate(id, {
            status: 'CANCELLED',
            qr_code_string: encodeAppointmentQrWithMeta(appointment.qr_code_string, {
                cancelledAt: new Date().toISOString(),
            }),
        });
        await AppointmentStatusHistory.logTransition({
            appointmentId: id,
            previousStatus: appointment.status,
            newStatus: 'CANCELLED',
            changedByUserId: req.user?.id || null,
            changedByRole: req.user?.role || 'USER',
            reason: req.body?.reason || 'Appointment cancelled'
        });
        const prevApptStatus = String(appointment.status || '').trim().toUpperCase();
        if ((prevApptStatus === 'IN_PROGRESS' || prevApptStatus === 'DELAYED') && appointment.dentist_id) {
            await _updateDoctorLiveStatus(appointment.dentist_id, 'Available');
        }
        const fullAppt = await Appointment.findById(id).catch(() => null);
        const enriched = enrichAppointmentRecord(fullAppt || { ...appointment, status: 'CANCELLED' });
        const docName = enriched.dentist_name || 'Doctor';
        const patName = enriched.patient_name || 'Patient';
        const apptDateStr = (enriched.date || '').toString().split('T')[0];

        if (appointment.patient_id) {
            await Notification.create({
                recipient_role: 'Patient',
                recipient_id: appointment.patient_id,
                title: '🚫 Appointment Cancelled',
                message: `Your appointment with ${docName} on ${apptDateStr} at ${appointment.time_slot} has been cancelled.`,
                type: 'appointment_cancelled',
                data: { appointmentId: String(id) }
            });
        }

        if (appointment.dentist_id) {
            await Notification.create({
                recipient_role: 'Dentist',
                recipient_id: appointment.dentist_id,
                title: '🚫 Appointment Cancelled',
                message: `Appointment with ${patName} on ${apptDateStr} at ${appointment.time_slot} has been cancelled.`,
                type: 'appointment_cancelled',
                data: { appointmentId: String(id) }
            });
        }

        await Notification.create({
            recipient_role: 'Admin',
            recipient_id: 'ALL_ADMINS',
            title: '🚫 Appointment Cancelled',
            message: `Appointment for ${patName} with ${docName} (${apptDateStr} at ${appointment.time_slot}) was cancelled.`,
            type: 'admin_appointment_cancelled',
            data: { appointmentId: String(id) }
        });

        const cancelledClinicId = enriched.clinic_id || appointment.clinic_id;
        if (cancelledClinicId) {
            await Notification.create({
                recipient_role: 'Clinic',
                recipient_id: cancelledClinicId,
                title: 'Appointment Cancelled',
                message: `Appointment for ${patName} with ${docName} (${apptDateStr} at ${appointment.time_slot}) was cancelled.`,
                type: 'clinic_appointment_cancelled',
                data: { appointmentId: String(id), clinicId: String(cancelledClinicId) }
            });
        }

        res.json({ success: true, message: 'Appointment cancelled successfully. Slot has been released.', appointment: enriched });
    } catch (err) {
        res.status(500).json({ success: false, message: 'Failed to cancel appointment.' });
    }
};

// Helper: Persist Doctor Live Presence / Consultation Status
async function _updateDoctorLiveStatus(dentistId, liveStatus) {
    if (!dentistId || !liveStatus) return;
    try {
        const doc = await Dentist.findById(dentistId).catch(() => null);
        if (!doc) return;
        const curr = String(doc.availability_status || '').trim().toLowerCase();
        // Do not accidentally override Offline / Unavailable with Available
        if (liveStatus === 'Available' && (curr === 'unavailable' || curr === 'offline')) {
            return;
        }
        await Dentist.findByIdAndUpdate(doc.id, { availability_status: liveStatus });
        if (doc.user_id) {
            const docUser = await User.findById(doc.user_id).catch(() => null);
            const mergedToken = mergeDeviceTokenPayload(docUser?.device_token, { onlineStatus: liveStatus });
            await User.findByIdAndUpdate(doc.user_id, { device_token: mergedToken });
        }
    } catch (e) {
        console.warn('⚠️ _updateDoctorLiveStatus notice:', e.message);
    }
}

async function _verifyAppointmentAccess(req, appointment, { allowPatientOwner = false } = {}) {
    if (!req.user || !req.user.id) {
        return {
            authorized: false,
            status: 401,
            message: 'Authentication required for this appointment operation.'
        };
    }

    const role = (req.user.role || '').toString().trim().toLowerCase();
    const callerId = String(req.user.id || '').trim();

    if (role === 'admin' || role === 'super_admin' || role === 'superadmin' || role === 'primaryadmin' || role === 'primary_admin') {
        return { authorized: true, status: 200 };
    }

    if (role === 'sub-admin' || role === 'subadmin' || role === 'sub_admin' || role === 'coordinator') {
        const callerCtx = await resolveCallerAccessContext(req);
        const targetPatient = appointment.patient_id ? await User.findById(appointment.patient_id).catch(() => null) : null;
        if (!targetPatient) {
            return {
                authorized: false,
                status: 403,
                message: 'Access Denied: Unable to verify patient district for this appointment.'
            };
        }
        const check = SubAdminDistrict.canSubAdminAccessPatientSync(callerCtx.assignedDistricts, targetPatient);
        if (!check.allowed) {
            return {
                authorized: false,
                status: 403,
                message: 'Access Denied: You cannot manage appointments outside your assigned district.'
            };
        }
        return { authorized: true, status: 200 };
    }

    if (role === 'patient') {
        if (!allowPatientOwner) {
            return {
                authorized: false,
                status: 403,
                message: 'Access Denied: Only authorized clinical staff or Admin can perform this action.'
            };
        }
        if (callerId && callerId === String(appointment.patient_id || '').trim()) {
            return { authorized: true, status: 200 };
        }
        return {
            authorized: false,
            status: 403,
            message: 'Access Denied: You can only manage your own appointments.'
        };
    }

    if (role === 'dentist' || role === 'doctor') {
        const resolvedDoc = await resolveDentistIds(callerId).catch(() => ({ allIds: [] }));
        const dentistRow = await Dentist.findById(callerId).catch(() => null)
            || await Dentist.findOne({ user_id: callerId }).catch(() => null);
        const allowedDocIds = new Set([
            callerId,
            ...((resolvedDoc.allIds || []).map(String)),
            ...(dentistRow?.id ? [String(dentistRow.id).trim()] : []),
            ...(dentistRow?.user_id ? [String(dentistRow.user_id).trim()] : []),
        ]);
        const apptDocId = String(appointment.dentist_id || '').trim();
        const apptDocUserId = String(appointment.dentist?.user_id || '').trim();
        if ((apptDocId && allowedDocIds.has(apptDocId)) || (apptDocUserId && allowedDocIds.has(apptDocUserId))) {
            return { authorized: true, status: 200 };
        }
        return {
            authorized: false,
            status: 403,
            message: 'Access Denied: Only the assigned doctor can manage this appointment.'
        };
    }

    if (role === 'clinic' || role === 'clinic_admin') {
        let resolvedClinic = await resolveClinicRecordAndDoctorIds(callerId).catch(() => ({ clinicId: null, doctorIds: [] }));
        if (!resolvedClinic?.clinicId) {
            const ownClinicRow = await Clinic.findOne({ user_id: callerId }).catch(() => null)
                || await Clinic.findById(callerId).catch(() => null);
            if (ownClinicRow?.id) {
                resolvedClinic = { clinicId: String(ownClinicRow.id), doctorIds: [] };
            }
        }
        const ownClinicId = String(resolvedClinic?.clinicId || '').trim();
        const ownDoctorIds = new Set((resolvedClinic?.doctorIds || []).map(String));
        const apptClinicId = String(appointment.clinic_id || '').trim();
        const apptDocId = String(appointment.dentist_id || '').trim();
        if ((ownClinicId && apptClinicId && ownClinicId === apptClinicId) ||
            (apptDocId && ownDoctorIds.has(apptDocId))) {
            return { authorized: true, status: 200 };
        }
        return {
            authorized: false,
            status: 403,
            message: "Access Denied: You can only manage appointments belonging to your own clinic."
        };
    }

    return {
        authorized: false,
        status: 403,
        message: 'Access Denied: You are not authorized for this appointment.'
    };
}

// 7. DENTIST: COMPLETE CONSULTATION [CONFIRMED / IN_PROGRESS / DELAYED -> COMPLETED]
exports.completeConsultation = async (req, res) => {
    const { id } = req.params;
    const { symptoms, diagnosis, treatmentNotes, treatmentPlan, followUpDate, prescriptions, attachments, actualEndAt } = req.body;
    try {
        const appointment = await Appointment.findById(id);
        if (!appointment) {
            return res.status(404).json({ success: false, message: 'Appointment not found.' });
        }
        const staffAuth = await _verifyAppointmentAccess(req, appointment, { allowPatientOwner: false });
        if (!staffAuth.authorized) {
            return res.status(staffAuth.status).json({ success: false, message: staffAuth.message });
        }

        const transitionCheck = _validateAppointmentTransition(appointment, {
            allowedStatuses: new Set([
                'CONFIRMED',
                'ACCEPTED',
                'DENTIST_ACCEPTED',
                'IN_PROGRESS',
                'STARTED',
                'DELAYED',
                'RESCHEDULED',
            ]),
            actionLabel: 'mark consultation completed',
        });
        if (!transitionCheck.valid) {
            return res.status(transitionCheck.status).json(transitionCheck.body);
        }

        const rules = getBookingRulesConfig();
        const completionTimeCheck = validateCanMarkCompleted(
            appointment.appointment_date || appointment.date,
            appointment.time_slot || appointment.timeSlot,
            { timezone: rules.timezone }
        );
        if (!completionTimeCheck.allowed) {
            return res.status(400).json({
                success: false,
                code: completionTimeCheck.code,
                message: completionTimeCheck.message,
            });
        }
        const completedAtIso = actualEndAt ? new Date(actualEndAt).toISOString() : new Date().toISOString();
        const interval = getAppointmentOccupiedInterval({
            ...appointment,
            status: 'COMPLETED',
            qr_code_string: encodeAppointmentQrWithMeta(appointment.qr_code_string, { actualEndAt: completedAtIso }),
        }, rules);
        const completedParts = getNowPartsInTimezone(new Date(completedAtIso), rules.timezone);
        const finishedEarly = Boolean(
            interval &&
            completedParts.totalMinutes >= interval.startMin &&
            completedParts.totalMinutes < interval.scheduledEndMin
        );

        const nextMeta = {
            actualEndAt: completedAtIso,
            finishedEarly,
            delayMinutes: 0,
        };

        // 1. Mark Appointment Status COMPLETED with actual_end_at, truncated effective_end_min & early-finish detection
        await Appointment.findByIdAndUpdate(id, {
            status: 'COMPLETED',
            actual_end_at: completedAtIso,
            finished_early: finishedEarly,
            delay_minutes: 0,
            ...(interval?.occupiedEndMin ? { effective_end_min: interval.occupiedEndMin } : {}),
            qr_code_string: encodeAppointmentQrWithMeta(appointment.qr_code_string, nextMeta),
        });
        if (appointment.dentist_id) {
            await _updateDoctorLiveStatus(appointment.dentist_id, 'Available');
        }
        const fullAppt = await Appointment.findById(id).catch(() => null);
        const enriched = enrichAppointmentRecord(fullAppt || {
            ...appointment,
            status: 'COMPLETED',
            actual_end_at: completedAtIso,
            finished_early: finishedEarly,
            qr_code_string: encodeAppointmentQrWithMeta(appointment.qr_code_string, nextMeta),
        });
        const docName = enriched.dentist_name || 'Doctor';
        const patName = enriched.patient_name || 'Patient';

        // 1b. Early Completion -> Compute & Release Genuinely Available Slot + Notify Eligible Patients
        //     Never moves existing confirmed appointments; never creates duplicate released slots.
        let releasedSlot = null;
        let releasedSlotNotifications = null;
        if (finishedEarly && appointment.dentist_id) {
            try {
                const apptDateYmd = normalizeDateToTimezoneYmd(appointment.appointment_date || appointment.date, rules.timezone);
                const docSchedule = sanitizeSmartSchedule(await DoctorAvailability.getSchedule(appointment.dentist_id));
                const sameDocAppts = await Appointment.find({ dentistId: appointment.dentist_id });
                const blockedSlots = await DoctorAvailability.getBlockedSlotsForDate(appointment.dentist_id, apptDateYmd);
                const existingReleased = await ReleasedSlot.findForDoctorAndDate(appointment.dentist_id, apptDateYmd);

                const candidateRelease = computeEarlyCompletionReleasedSlot({
                    completedAppointment: {
                        ...appointment,
                        appointment_date: apptDateYmd,
                        actual_end_at: completedAtIso,
                        status: 'COMPLETED',
                    },
                    actualEndAt: completedAtIso,
                    schedule: docSchedule,
                    activeAppointments: sameDocAppts,
                    blockedSlots,
                    existingReleasedSlots: existingReleased,
                    rulesOverride: rules,
                });

                if (candidateRelease) {
                    releasedSlot = await ReleasedSlot.create(candidateRelease);
                    if (releasedSlot && releasedSlot.id) {
                        releasedSlotNotifications = await notifyEligiblePatientsForReleasedSlot({
                            dentistId: appointment.dentist_id,
                            doctorName: docName,
                            releasedSlot,
                            excludePatientId: appointment.patient_id,
                        });
                    }
                }
            } catch (relErr) {
                console.warn('⚠️ Early-completion released slot notice:', relErr.message);
            }
        }

        // 🔗 Update Linked Referral Attribution to CONSULTATION_COMPLETED (strictly scoped to completing doctor / appointment)
        let docMatchIds = [];
        if (appointment.dentist_id) {
            const resolvedDoc = await resolveDentistIds(appointment.dentist_id).catch(() => null);
            docMatchIds = [
                String(appointment.dentist_id).trim(),
                resolvedDoc?.dentistId,
                resolvedDoc?.userId,
            ].filter(Boolean);
        }
        if (appointment.patient_id) {
            try {
                await Referral.updateStatusForReferredUser(appointment.patient_id, 'CONSULTATION_COMPLETED', {
                    appointment_id: id,
                    assigned_doctor_id: appointment.dentist_id || null,
                    matchDoctorIds: docMatchIds,
                });
            } catch (_) {}
        }

        // 🔗 Close Linked Patient Problem Request Safely (Explicit `request_id` / QR meta, or unambiguous single active request for THIS doctor + patient)
        let closedProblemRequestId = null;
        try {
            const terminalProblemStatuses = new Set(['COMPLETED', 'CLOSED', 'CANCELLED', 'CANCELED', 'RESOLVED']);
            const qrMeta = false
                ? decodeAppointmentQrWithMeta(appointment.qr_code_string)
                : {};
            const explicitRequestId = String(
                appointment.request_id || appointment.requestId || qrMeta?.requestId || qrMeta?.request_id || ''
            ).trim();

            let targetProblemReq = null;
            if (explicitRequestId) {
                const foundReq = await PatientProblemRequest.findById(explicitRequestId).catch(() => null);
                if (foundReq && !terminalProblemStatuses.has(String(foundReq.status || '').trim().toUpperCase())) {
                    targetProblemReq = foundReq;
                }
            } else if (appointment.patient_id && docMatchIds.length > 0) {
                const patientReqs = await PatientProblemRequest.find({ patient_id: appointment.patient_id }).catch(() => []);
                const docIdSet = new Set(docMatchIds.map((v) => String(v).trim()));
                const assignableMatches = (Array.isArray(patientReqs) ? patientReqs : []).filter((pr) => {
                    const stUpper = String(pr.status || '').trim().toUpperCase();
                    if (terminalProblemStatuses.has(stUpper)) return false;
                    const assignedDoc = String(pr.suggested_dentist_id || '').trim();
                    return Boolean(assignedDoc && docIdSet.has(assignedDoc));
                });
                if (assignableMatches.length === 1) {
                    targetProblemReq = assignableMatches[0];
                }
            }

            if (targetProblemReq?.id) {
                const reqIdStr = String(targetProblemReq.id).trim();
                await PatientProblemRequest.findByIdAndUpdate(reqIdStr, {
                    status: 'COMPLETED',
                    updated_at: completedAtIso,
                });
                if (DentistSuggestion && typeof DentistSuggestion.find === 'function') {
                    const suggs = await DentistSuggestion.find({ request_id: reqIdStr }).catch(() => []);
                    for (const s of (Array.isArray(suggs) ? suggs : [])) {
                        const sUpper = String(s.status || '').trim().toUpperCase();
                        if (sUpper === 'SUGGESTED' || sUpper === 'ACCEPTED') {
                            await DentistSuggestion.findByIdAndUpdate(s.id, {
                                status: 'COMPLETED',
                                updated_at: completedAtIso,
                            }).catch(() => null);
                        }
                    }
                }
                if (appointment.patient_id && appointment.dentist_id) {
                    await PatientAssignmentHistory.recordAssignment({
                        patientId: appointment.patient_id,
                        doctorId: appointment.dentist_id,
                        appointmentId: id,
                        requestId: reqIdStr,
                        assignedByUserId: req.user?.id || null,
                        assignedByRole: req.user?.role || 'Dentist',
                        assignedByName: docName,
                        assignmentSource: ASSIGNMENT_SOURCES.PATIENT_DIRECT_BOOKING,
                        districtId: targetProblemReq.district_id || null,
                        districtName: targetProblemReq.district || '',
                        assignmentReason: `Linked consultation completed (${String(diagnosis || appointment.treatment || 'Medical Consultation').trim()}).`,
                        status: 'COMPLETED',
                    }).catch(() => null);
                }
                closedProblemRequestId = reqIdStr;
            }
        } catch (probCloseErr) {
            console.warn('⚠️ Linked problem request completion notice:', probCloseErr.message);
        }

        // 2. Create Medical Record & E-Prescription (persist structured clinical metadata so symptoms, treatment, attachments & follow-up date are never dropped)
        const cleanAttachments = Array.isArray(attachments) ? attachments.filter(Boolean) : [];
        const cleanFollowUpIso = followUpDate ? new Date(followUpDate).toISOString() : '';
        const cleanDiagnosis = String(diagnosis || appointment.treatment || 'Medical Consultation').trim();
        const cleanTreatment = String(treatmentPlan || treatmentNotes || appointment.treatment || '').trim();
        const consultationNotesMeta = {
            recordSource: 'doctor_issued',
            type: Array.isArray(prescriptions) && prescriptions.length > 0 ? 'prescription' : 'consultation',
            category: Array.isArray(prescriptions) && prescriptions.length > 0 ? 'Prescription' : 'Clinical Document',
            title: cleanDiagnosis,
            diagnosis: cleanDiagnosis,
            symptoms: String(symptoms || '').trim(),
            treatment: cleanTreatment,
            treatmentPlan: String(treatmentPlan || '').trim(),
            treatmentNotes: String(treatmentNotes || '').trim(),
            description: String(treatmentNotes || treatmentPlan || '').trim(),
            instructions: String(treatmentNotes || '').trim(),
            attachments: cleanAttachments,
            followUpDate: cleanFollowUpIso,
            dentistId: appointment.dentist_id || '',
            doctorName: docName || '',
            clinicName: enriched.clinic_name || '',
            appointmentId: String(id),
            approvedByDoctor: true,
            uploadedAt: completedAtIso,
            updatedAt: completedAtIso,
            sharedWith: []
        };

        const newRecord = await MedicalRecord.create({
            patient_id: appointment.patient_id,
            dentist_id: appointment.dentist_id,
            appointment_id: id,
            diagnosis: cleanDiagnosis,
            symptoms: String(symptoms || '').trim(),
            treatment: cleanTreatment,
            follow_up_date: cleanFollowUpIso || null,
            notes: JSON.stringify(consultationNotesMeta),
            prescriptions: prescriptions || [],
            lab_report_urls: cleanAttachments
        });
        await AppointmentStatusHistory.logTransition({
            appointmentId: id,
            previousStatus: appointment.status,
            newStatus: 'COMPLETED',
            changedByUserId: req.user?.id || null,
            changedByRole: req.user?.role || 'STAFF',
            reason: cleanDiagnosis
        });

        // 3. Dispatch Notifications to Patient & Admin
        const completedPatientId = String(appointment.patient_id || '').trim();
        if (completedPatientId && completedPatientId.toUpperCase() !== 'ALL') {
            await Notification.create({
                recipient_role: 'Patient',
                recipient_id: completedPatientId,
                title: '✅ Consultation Completed & E-Prescription Issued',
                message: `Your consultation with ${docName} is complete. Tap to view medical records and prescriptions.`,
                type: 'consultation_completed',
                data: { appointmentId: String(id), recordId: String(newRecord.id) }
            });
        }

        await Notification.create({
            recipient_role: 'Admin',
            recipient_id: 'ALL_ADMINS',
            title: '✅ Consultation Completed',
            message: `${docName} completed consultation for ${patName}${finishedEarly ? ' (finished early — upcoming slot buffer updated)' : ''}.`,
            type: 'admin_consultation_completed',
            data: { appointmentId: String(id), recordId: String(newRecord.id) }
        });

        const completedClinicId = enriched.clinic_id || appointment.clinic_id;
        if (completedClinicId) {
            await Notification.create({
                recipient_role: 'Clinic',
                recipient_id: completedClinicId,
                title: 'Consultation Completed',
                message: `${docName} completed consultation for ${patName}.`,
                type: 'clinic_consultation_completed',
                data: { appointmentId: String(id), clinicId: String(completedClinicId) }
            });
        }

        const completedDoctorRecipientId = String(appointment.dentist?.user_id || appointment.dentist_id || '').trim();
        if (completedDoctorRecipientId && completedDoctorRecipientId.toUpperCase() !== 'ALL') {
            await Notification.create({
                recipient_role: 'Dentist',
                recipient_id: completedDoctorRecipientId,
                title: '✅ Consultation Marked Completed',
                message: `Your consultation with ${patName} has been marked as completed.`,
                type: 'doctor_consultation_completed',
                data: { appointmentId: String(id), recordId: String(newRecord.id) }
            });
        }

        // Notify next queued confirmed patient on same day that doctor is available / ready soon
        if (appointment.dentist_id && interval) {
            try {
                const apptDateYmd = (appointment.date || appointment.appointment_date || '').split('T')[0];
                const sameDocAppts = await Appointment.find({ dentistId: appointment.dentist_id });
                const nextUp = sameDocAppts
                    .filter(a => String(a.id) !== String(id))
                    .filter(a => ['CONFIRMED', 'PENDING', 'RESCHEDULED', 'DELAYED'].includes(String(a.status || '').toUpperCase()))
                    .filter(a => (a.date || a.appointment_date || '').split('T')[0] === apptDateYmd)
                    .map(a => ({ appt: a, startMin: parseClockSlotMinutes(a.time_slot || a.timeSlot) }))
                    .filter(x => x.startMin !== null && x.startMin >= interval.startMin)
                    .sort((x, y) => x.startMin - y.startMin)[0];

                if (nextUp?.appt?.patient_id && finishedEarly) {
                    await Notification.create({
                        recipient_role: 'Patient',
                        recipient_id: nextUp.appt.patient_id,
                        title: '🩺 Doctor ready to start',
                        message: `${docName} finished the previous consultation early and is available for your ${nextUp.appt.time_slot} visit.`,
                        type: 'doctor_ready_to_start'
                    });
                }
            } catch (_) {}
        }

        res.json({
            success: true,
            message: 'Consultation completed and medical record generated successfully.',
            finishedEarly,
            releasedSlot,
            releasedSlotNotifications,
            closedProblemRequestId,
            doctorStatus: 'Available',
            appointment: enriched,
            record: formatRecord(newRecord)
        });
    } catch (err) {
        console.error('Complete Consultation Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to complete consultation.' });
    }
};

// 7B. START CONSULTATION [-> IN_PROGRESS & Busy – Online/In-Person Consultation]
exports.startConsultation = async (req, res) => {
    const { id } = req.params;
    try {
        const appointment = await Appointment.findById(id);
        if (!appointment) {
            return res.status(404).json({ success: false, message: 'Appointment not found.' });
        }
        const staffAuth = await _verifyAppointmentAccess(req, appointment, { allowPatientOwner: false });
        if (!staffAuth.authorized) {
            return res.status(staffAuth.status).json({ success: false, message: staffAuth.message });
        }

        const transitionCheck = _validateAppointmentTransition(appointment, {
            allowedStatuses: new Set([
                'CONFIRMED',
                'ACCEPTED',
                'DENTIST_ACCEPTED',
                'IN_PROGRESS',
                'STARTED',
                'DELAYED',
                'RESCHEDULED',
            ]),
            actionLabel: 'start consultation',
        });
        if (!transitionCheck.valid) {
            return res.status(transitionCheck.status).json(transitionCheck.body);
        }

        const prevMeta = extractAppointmentScheduleMeta(appointment);
        const mode = normalizeConsultationType(
            prevMeta.consultationType || appointment.consultation_type,
            appointment.treatment || ''
        );
        const doctorBusyStatus = mode === 'Online'
            ? 'Busy – Online Consultation'
            : 'Busy – In-Person Consultation';
        const actualStartIso = req.body?.actualStartAt
            ? new Date(req.body.actualStartAt).toISOString()
            : new Date().toISOString();

        const nextQr = encodeAppointmentQrWithMeta(appointment.qr_code_string, {
            actualStartAt: actualStartIso,
            consultationType: mode,
        });

        await Appointment.findByIdAndUpdate(id, {
            status: 'IN_PROGRESS',
            actual_start_at: actualStartIso,
            qr_code_string: nextQr,
        });
        await AppointmentStatusHistory.logTransition({
            appointmentId: id,
            previousStatus: appointment.status,
            newStatus: 'IN_PROGRESS',
            changedByUserId: req.user?.id || null,
            changedByRole: req.user?.role || 'STAFF',
            reason: 'Consultation started'
        });
        if (appointment.dentist_id) {
            await _updateDoctorLiveStatus(appointment.dentist_id, doctorBusyStatus);
        }

        const fullAppt = await Appointment.findById(id).catch(() => null);
        const enriched = enrichAppointmentRecord(fullAppt || {
            ...appointment,
            status: 'IN_PROGRESS',
            qr_code_string: nextQr,
        });
        const docName = enriched.dentist_name || 'your doctor';

        if (appointment.patient_id) {
            await Notification.create({
                recipient_role: 'Patient',
                recipient_id: appointment.patient_id,
                title: '🩺 Doctor ready to start',
                message: `${docName} has started your ${mode} consultation (${appointment.time_slot}).`,
                type: 'doctor_ready_to_start'
            });
        }

        res.json({
            success: true,
            message: `Consultation started. Doctor status updated to ${doctorBusyStatus}.`,
            doctorStatus: doctorBusyStatus,
            appointment: enriched,
        });
    } catch (err) {
        console.error('Start Consultation Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to start consultation.' });
    }
};

// 7C. MARK CONSULTATION DELAYED [-> DELAYED, notifies next patient + Admin threshold alert, never auto-cancels]
exports.markConsultationDelayed = async (req, res) => {
    const { id } = req.params;
    try {
        const appointment = await Appointment.findById(id);
        if (!appointment) {
            return res.status(404).json({ success: false, message: 'Appointment not found.' });
        }
        const staffAuth = await _verifyAppointmentAccess(req, appointment, { allowPatientOwner: false });
        if (!staffAuth.authorized) {
            return res.status(staffAuth.status).json({ success: false, message: staffAuth.message });
        }

        const transitionCheck = _validateAppointmentTransition(appointment, {
            allowedStatuses: new Set([
                'CONFIRMED',
                'ACCEPTED',
                'DENTIST_ACCEPTED',
                'IN_PROGRESS',
                'STARTED',
                'DELAYED',
                'RESCHEDULED',
            ]),
            actionLabel: 'mark consultation delayed',
        });
        if (!transitionCheck.valid) {
            return res.status(transitionCheck.status).json(transitionCheck.body);
        }

        const rules = getBookingRulesConfig();
        const interval = getAppointmentOccupiedInterval(appointment, rules);
        const requestedDelay = req.body?.delayMinutes !== undefined ? Number(req.body.delayMinutes) : null;
        let delayMinutes = requestedDelay !== null && !Number.isNaN(requestedDelay)
            ? Math.max(1, Math.round(requestedDelay))
            : 15;
        if (requestedDelay === null && interval) {
            const nowParts = getNowPartsInTimezone(new Date(), rules.timezone);
            const apptDateStr = (appointment.date || appointment.appointment_date || '').split('T')[0];
            if (apptDateStr === nowParts.ymd && nowParts.totalMinutes > interval.scheduledEndMin) {
                delayMinutes = Math.max(5, nowParts.totalMinutes - interval.scheduledEndMin);
            }
        }

        const delayedQr = encodeAppointmentQrWithMeta(appointment.qr_code_string, {
            delayMinutes,
            delayMarkedAt: new Date().toISOString(),
        });
        await Appointment.findByIdAndUpdate(id, {
            status: 'DELAYED',
            qr_code_string: delayedQr,
        });
        await AppointmentStatusHistory.logTransition({
            appointmentId: id,
            previousStatus: appointment.status,
            newStatus: 'DELAYED',
            changedByUserId: req.user?.id || null,
            changedByRole: req.user?.role || 'STAFF',
            reason: `Marked delayed by ${delayMinutes} minutes`,
        });
        if (appointment.dentist_id) {
            await _updateDoctorLiveStatus(appointment.dentist_id, 'Delayed');
        }

        const fullAppt = await Appointment.findById(id).catch(() => null);
        const enriched = enrichAppointmentRecord(fullAppt || {
            ...appointment,
            status: 'DELAYED',
            qr_code_string: delayedQr,
        });
        const docName = enriched.dentist_name || 'Doctor';
        const patName = enriched.patient_name || 'Patient';

        // Find next confirmed/pending appointment on the same calendar date & update its ETA without cancelling/moving it
        let nextAppointment = null;
        const apptDateYmd = (appointment.date || appointment.appointment_date || '').split('T')[0];
        if (appointment.dentist_id) {
            const allDocAppts = await Appointment.find({ dentistId: appointment.dentist_id });
            const curStartMin = parseClockSlotMinutes(appointment.time_slot || appointment.timeSlot) ?? -1;
            const candidates = allDocAppts
                .filter(a => String(a.id) !== String(id))
                .filter(a => {
                    const st = String(a.status || '').toUpperCase();
                    if (st === 'CANCELLED' || st === 'REJECTED' || st === 'COMPLETED' || st === 'NO_SHOW') return false;
                    return (a.date || a.appointment_date || '').split('T')[0] === apptDateYmd;
                })
                .map(a => ({ appt: a, startMin: parseClockSlotMinutes(a.time_slot || a.timeSlot) }))
                .filter(x => x.startMin !== null && x.startMin > curStartMin)
                .sort((a, b) => a.startMin - b.startMin);

            if (candidates.length > 0) {
                const nextRec = candidates[0].appt;
                const nextStartMin = candidates[0].startMin;
                const updatedEta = minutesToClockSlot(nextStartMin + delayMinutes);
                const nextQr = encodeAppointmentQrWithMeta(nextRec.qr_code_string, {
                    estimatedDelayMinutes: delayMinutes,
                    delayMinutes,
                    estimatedStartTime: updatedEta,
                    delayedByAppointmentId: String(id),
                    patientDelayOptions: ['WAIT', 'REQUEST_RESCHEDULE', 'SWITCH_DOCTOR'],
                });
                // Preserve confirmed status — NEVER auto-cancel or move confirmed booking
                await Appointment.findByIdAndUpdate(nextRec.id, { qr_code_string: nextQr });
                nextAppointment = enrichAppointmentRecord({ ...nextRec, qr_code_string: nextQr });

                if (nextRec.patient_id) {
                    await Notification.create({
                        recipient_role: 'Patient',
                        recipient_id: nextRec.patient_id,
                        title: '⏱️ Doctor running late',
                        message: `${docName} is running ${delayMinutes} minutes late. Your ${nextRec.time_slot} appointment remains active; you can Wait, Request Reschedule, or Switch Doctor.`,
                        type: 'doctor_running_late'
                    });
                    await Notification.create({
                        recipient_role: 'Patient',
                        recipient_id: nextRec.patient_id,
                        title: '🕒 Updated estimated consultation time',
                        message: `Updated estimated consultation time with ${docName}: ${updatedEta} (~${delayMinutes} min delay).`,
                        type: 'estimated_time_updated'
                    });
                }
            }
        }

        const adminAlertTriggered = delayMinutes >= rules.adminDelayAlertThresholdMinutes;
        if (adminAlertTriggered) {
            await Notification.create({
                recipient_role: 'Admin',
                recipient_id: 'ALL_ADMINS',
                title: '⚠️ Doctor Consultation Delay Alert',
                message: `${docName} is delayed by ${delayMinutes} mins on ${patName}'s ${appointment.time_slot} (${enriched.consultationMode}) visit.${nextAppointment ? ` Next patient notified (ETA ${nextAppointment.estimated_start_time}).` : ''}`,
                type: 'admin_doctor_delay_alert'
            });
        }

        res.json({
            success: true,
            message: `Consultation marked delayed by ${delayMinutes} minutes.`,
            delayMinutes,
            doctorStatus: 'Delayed',
            adminAlertTriggered,
            appointment: enriched,
            nextAppointment,
        });
    } catch (err) {
        console.error('Mark Delay Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to mark consultation delay.' });
    }
};

// 7D. MARK PATIENT NO-SHOW [-> NO_SHOW, releases slot + resets Doctor to Available]
exports.markPatientNoShow = async (req, res) => {
    const { id } = req.params;
    try {
        const appointment = await Appointment.findById(id);
        if (!appointment) {
            return res.status(404).json({ success: false, message: 'Appointment not found.' });
        }
        const staffAuth = await _verifyAppointmentAccess(req, appointment, { allowPatientOwner: false });
        if (!staffAuth.authorized) {
            return res.status(staffAuth.status).json({ success: false, message: staffAuth.message });
        }

        const transitionCheck = _validateAppointmentTransition(appointment, {
            allowedStatuses: new Set([
                'PENDING',
                'CONFIRMED',
                'ACCEPTED',
                'DENTIST_ACCEPTED',
                'DELAYED',
                'RESCHEDULED',
            ]),
            actionLabel: 'mark patient no-show',
        });
        if (!transitionCheck.valid) {
            return res.status(transitionCheck.status).json(transitionCheck.body);
        }

        const noShowQr = encodeAppointmentQrWithMeta(appointment.qr_code_string, {
            noShowAt: new Date().toISOString(),
            delayMinutes: 0,
        });
        await Appointment.findByIdAndUpdate(id, {
            status: 'NO_SHOW',
            qr_code_string: noShowQr,
        });
        await AppointmentStatusHistory.logTransition({
            appointmentId: id,
            previousStatus: appointment.status,
            newStatus: 'NO_SHOW',
            changedByUserId: req.user?.id || null,
            changedByRole: req.user?.role || 'STAFF',
            reason: 'Marked patient no-show'
        });
        if (appointment.dentist_id) {
            await _updateDoctorLiveStatus(appointment.dentist_id, 'Available');
        }

        const fullAppt = await Appointment.findById(id).catch(() => null);
        const enriched = enrichAppointmentRecord(fullAppt || {
            ...appointment,
            status: 'NO_SHOW',
            qr_code_string: noShowQr,
        });

        if (appointment.patient_id) {
            await Notification.create({
                recipient_role: 'Patient',
                recipient_id: appointment.patient_id,
                title: '⚠️ Missed Appointment (No-Show)',
                message: `Your ${appointment.time_slot} consultation with ${enriched.dentist_name || 'your doctor'} was marked No-Show.`,
                type: 'appointment_no_show'
            });
        }

        res.json({
            success: true,
            message: 'Appointment marked as Patient No-Show and slot released.',
            doctorStatus: 'Available',
            appointment: enriched,
        });
    } catch (err) {
        res.status(500).json({ success: false, message: 'Failed to mark patient no-show.' });
    }
};

// 7E. PATIENT RESPONSE TO DELAY (Wait / Request Reschedule / Switch Doctor — never alters confirmed bookings)
exports.submitPatientDelayResponse = async (req, res) => {
    const { id } = req.params;
    const { action, choice, requestedDate, requestedTimeSlot, reason } = req.body;
    try {
        const appointment = await Appointment.findById(id);
        if (!appointment) {
            return res.status(404).json({ success: false, message: 'Appointment not found.' });
        }
        const delayAuth = await _verifyAppointmentAccess(req, appointment, { allowPatientOwner: true });
        if (!delayAuth.authorized) {
            return res.status(delayAuth.status).json({ success: false, message: delayAuth.message });
        }
        const delayRoleLower = String(req.user?.role || '').trim().toLowerCase();
        if (delayRoleLower !== 'patient' && !['admin', 'super_admin', 'superadmin', 'primaryadmin', 'primary_admin', 'sub-admin', 'subadmin', 'sub_admin', 'coordinator'].includes(delayRoleLower)) {
            return res.status(403).json({ success: false, message: 'Access Denied: Only the appointment patient or Admin can submit a delay response.' });
        }
        const normalizedAction = String(action || choice || (requestedDate || requestedTimeSlot ? 'REQUEST_RESCHEDULE' : 'WAIT'))
            .trim()
            .toUpperCase();
        if (!['WAIT', 'REQUEST_RESCHEDULE', 'SWITCH_DOCTOR'].includes(normalizedAction)) {
            return res.status(400).json({
                success: false,
                message: 'Valid delay response action required: WAIT, REQUEST_RESCHEDULE, or SWITCH_DOCTOR.'
            });
        }

        const prevMeta = extractAppointmentScheduleMeta(appointment);
        const nextMetaUpdate = {
            patientDelayChoice: normalizedAction,
            patientDelayRespondedAt: new Date().toISOString(),
        };
        if (normalizedAction === 'REQUEST_RESCHEDULE') {
            nextMetaUpdate.rescheduleRequest = {
                status: 'PENDING',
                requestedDate: requestedDate || null,
                requestedTimeSlot: requestedTimeSlot || null,
                reason: String(reason || 'Requested reschedule due to schedule change').trim(),
                requestedAt: new Date().toISOString(),
            };
        }

        const updatedQr = encodeAppointmentQrWithMeta(appointment.qr_code_string, nextMetaUpdate);
        await Appointment.findByIdAndUpdate(id, { qr_code_string: updatedQr });

        const fullAppt = await Appointment.findById(id).catch(() => null);
        const enriched = enrichAppointmentRecord(fullAppt || {
            ...appointment,
            qr_code_string: updatedQr,
        });

        if (normalizedAction === 'REQUEST_RESCHEDULE') {
            await Notification.create({
                recipient_role: 'Admin',
                recipient_id: 'ALL_ADMINS',
                title: '📅 Pending Reschedule Request',
                message: `${enriched.patient_name || 'Patient'} requested rescheduling for ${enriched.dentist_name || 'Doctor'} (${appointment.time_slot}${requestedTimeSlot ? ` -> ${requestedTimeSlot}` : ''}).`,
                type: 'reschedule_request'
            });
            if (appointment.dentist_id) {
                await Notification.create({
                    recipient_role: 'Dentist',
                    recipient_id: appointment.dentist_id,
                    title: '📅 Patient Requested Reschedule',
                    message: `${enriched.patient_name || 'Patient'} requested to reschedule ${appointment.time_slot}.`,
                    type: 'reschedule_request'
                });
            }
        }

        let alternateDoctors = [];
        if (normalizedAction === 'SWITCH_DOCTOR') {
            const docs = await Dentist.find({}).catch(() => []);
            const targetSpec = String(enriched.doctor_specialty || prevMeta.specialty || '').trim().toLowerCase();
            alternateDoctors = docs
                .filter(d => String(d.id) !== String(appointment.dentist_id) && isDoctorRecordAvailable(d))
                .filter(d => !targetSpec || String(d.speciality || d.specialty || '').toLowerCase().includes(targetSpec))
                .slice(0, 10)
                .map(d => ({
                    id: d.id,
                    name: d.users?.name || d.name || 'Doctor',
                    specialty: d.speciality || d.specialty || 'General Medicine',
                    availability_status: d.availability_status || 'Available',
                }));
        }

        res.json({
            success: true,
            action: normalizedAction,
            appointment: enriched,
            alternateDoctors,
            message: normalizedAction === 'WAIT'
                ? 'Confirmed appointment preserved. You are queued to wait.'
                : normalizedAction === 'REQUEST_RESCHEDULE'
                    ? 'Reschedule request submitted without altering your confirmed booking.'
                    : 'Available alternate specialists retrieved.',
        });
    } catch (err) {
        console.error('Delay Response Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to record response.' });
    }
};

// 7F. LIVE SCHEDULING MONITOR FOR ADMIN / STAFF DASHBOARD
exports.getLiveSchedulingStatus = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({ success: false, message: 'Authentication required to view live scheduling status.' });
        }
        const liveRoleLower = String(req.user.role || '').trim().toLowerCase();
        if (liveRoleLower === 'patient') {
            return res.status(403).json({ success: false, message: 'Access Denied: Live scheduling monitor is restricted to staff and administrators.' });
        }
        const rules = getBookingRulesConfig();
        const now = req.query.now ? new Date(req.query.now) : new Date();
        const nowParts = getNowPartsInTimezone(now, rules.timezone);
        const targetDateYmd = req.query.date
            ? DoctorAvailability.extractDateYmd(req.query.date)
            : nowParts.ymd;
        const isTargetToday = targetDateYmd === nowParts.ymd;

        const [rawAllDoctors, rawAllAppts] = await Promise.all([
            Dentist.find({}).catch(() => []),
            Appointment.find({}).catch(() => []),
        ]);
        // Scope live scheduling data by caller role: Doctors see only themselves, Clinics see only affiliated doctors
        let allDoctors = rawAllDoctors || [];
        let rawAppts = rawAllAppts || [];
        if (liveRoleLower === 'doctor' || liveRoleLower === 'dentist') {
            const own = await resolveDentistIds(req.user.id);
            const ownSet = new Set([String(req.user.id), ...(own.allIds || []).map(String)]);
            allDoctors = allDoctors.filter(d => ownSet.has(String(d.id || '')) || ownSet.has(String(d.user_id || '')));
            rawAppts = rawAppts.filter(a => ownSet.has(String(a.dentist_id || a.doctor_id || '')));
        } else if (liveRoleLower === 'clinic' || liveRoleLower === 'clinic_admin' || liveRoleLower.includes('clinic')) {
            const { resolveStrictClinicScope } = require('../utils/clinicPatientAccessHelper');
            const scope = typeof resolveStrictClinicScope === 'function' ? await resolveStrictClinicScope(req.user.id) : null;
            if (scope) {
                allDoctors = allDoctors.filter(d =>
                    scope.doctorIds.has(String(d.id || '')) ||
                    scope.doctorIds.has(String(d.user_id || '')) ||
                    scope.allClinicIds.has(String(d.clinic_id || ''))
                );
                const allowedDocIds = new Set([...scope.doctorIds, ...allDoctors.map(d => String(d.id || '')), ...allDoctors.map(d => String(d.user_id || ''))]);
                rawAppts = rawAppts.filter(a => allowedDocIds.has(String(a.dentist_id || a.doctor_id || '')) || scope.allClinicIds.has(String(a.clinic_id || '')));
            } else {
                allDoctors = [];
                rawAppts = [];
            }
        }
        const enrichedAppts = (rawAppts || []).map(enrichAppointmentRecord);
        const missingSchedulePids = Array.from(new Set(
            enrichedAppts
                .filter(a => (!a.patient_name || String(a.patient_name).trim().toLowerCase() === 'patient') && a.patient_id)
                .map(a => String(a.patient_id).trim())
        ));
        if (missingSchedulePids.length > 0) {
            const pMap = new Map();
            await Promise.all(missingSchedulePids.map(async (pid) => {
                const u = await User.findById(pid).catch(() => null);
                if (u && u.name && String(u.name).trim().toLowerCase() !== 'patient') {
                    pMap.set(pid, String(u.name).trim());
                }
            }));
            for (const a of enrichedAppts) {
                const resolved = pMap.get(String(a.patient_id || '').trim());
                if (resolved) {
                    a.patient_name = resolved;
                    a.patientName = resolved;
                }
            }
        }

        const pendingRescheduleRequests = enrichedAppts
            .filter(a => a.reschedule_request && String(a.reschedule_request.status || '').toUpperCase() === 'PENDING')
            .map(a => ({
                appointmentId: a.id,
                patientName: a.patient_name || 'Patient',
                doctorId: a.dentist_id || null,
                doctorName: a.dentist_name || 'Doctor',
                currentDate: (a.date || '').split('T')[0],
                currentTimeSlot: a.time_slot || '',
                consultationType: a.consultationMode || 'In-Person',
                requestedDate: a.reschedule_request.requestedDate || null,
                requestedTimeSlot: a.reschedule_request.requestedTimeSlot || null,
                reason: a.reschedule_request.reason || '',
                requestedAt: a.reschedule_request.requestedAt || null,
            }));

        const isEligibleConfirmedOrActiveStatus = (rawStatus, actualEndAt) => {
            if (actualEndAt && String(actualEndAt).trim()) return false;
            const st = String(rawStatus || '').trim().toUpperCase();
            if ([
                'COMPLETED',
                'CANCELLED',
                'CANCELED',
                'REJECTED',
                'DECLINED',
                'NO_SHOW',
                'NOSHOW',
                'NO-SHOW',
                'PENDING',
                'PENDING_ADMIN_REVIEW',
                'PENDING ADMIN REVIEW',
                'SUBMITTED',
                'ADMIN REVIEW',
                'UNCONFIRMED',
                'EXPIRED',
            ].includes(st)) {
                return false;
            }
            return [
                'CONFIRMED',
                'ACCEPTED',
                'DENTIST_ACCEPTED',
                'APPROVED',
                'SCHEDULED',
                'DOCTOR_ASSIGNED',
                'IN_PROGRESS',
                'IN PROGRESS',
                'STARTED',
                'DELAYED',
                'RESCHEDULED',
            ].includes(st);
        };

        const isEligibleUpcomingNextStatus = (rawStatus, actualEndAt) => {
            if (!isEligibleConfirmedOrActiveStatus(rawStatus, actualEndAt)) return false;
            const st = String(rawStatus || '').trim().toUpperCase();
            return st !== 'IN_PROGRESS' && st !== 'IN PROGRESS' && st !== 'STARTED';
        };

        const patientIdentityKey = (a) => {
            const pid = String(a.patient_id || a.patient?.id || '').trim().toLowerCase();
            const pname = String(a.patient_name || a.patient?.name || '').trim().toLowerCase();
            const pphone = String(a.patient_phone || a.patient?.phone || '').replace(/\D/g, '');
            return pid || `${pname}|${pphone}`;
        };

        const doctorsSummary = (allDoctors || []).map(doc => {
            // Collect only appointments for this doctor on the target date (defaulting to today in Asia/Kolkata)
            const seenSlotPatientKeys = new Set();
            const docAppts = [];
            for (const a of enrichedAppts) {
                const st = String(a.status || '').toUpperCase();
                if (st === 'CANCELLED' || st === 'CANCELED' || st === 'REJECTED' || st === 'NO_SHOW' || st === 'NOSHOW') {
                    continue;
                }
                const dId = String(a.dentist_id || '');
                const matches = dId === String(doc.id) || (doc.user_id && dId === String(doc.user_id));
                if (!matches) continue;

                const apptDateYmd = normalizeDateToTimezoneYmd(a.date || a.appointment_date, rules.timezone);
                if (apptDateYmd !== targetDateYmd) continue;

                const startMin = parseClockSlotMinutes(a.scheduled_start_time || a.time_slot || '');
                if (startMin === null) continue;

                const cType = normalizeConsultationType(a.consultationMode || a.consultation_type, a.treatment || '');
                const timing = getConsultationTimingForType(cType, rules);
                const parsedEndMin = parseClockSlotMinutes(a.scheduled_end_time || '');
                const durationMin = (parsedEndMin !== null && parsedEndMin > startMin)
                    ? (parsedEndMin - startMin)
                    : (Number(a.duration_minutes) > 0 ? Number(a.duration_minutes) : timing.durationMinutes);
                const endMin = startMin + durationMin;

                const dedupKey = `${patientIdentityKey(a)}|${apptDateYmd}|${startMin}`;
                if (seenSlotPatientKeys.has(dedupKey)) continue;
                seenSlotPatientKeys.add(dedupKey);

                docAppts.push({
                    ...a,
                    _apptDateYmd: apptDateYmd,
                    _startMin: startMin,
                    _endMin: endMin,
                    _durationMin: durationMin,
                    _consultationType: cType,
                    _patientKey: patientIdentityKey(a),
                });
            }

            docAppts.sort((a, b) => a._startMin - b._startMin);

            // Prevent consecutive appointments on the same doctor schedule from overlapping their consultation intervals
            for (let i = 0; i < docAppts.length - 1; i++) {
                const cur = docAppts[i];
                const nxt = docAppts[i + 1];
                if (cur._startMin < nxt._startMin && cur._endMin > nxt._startMin) {
                    cur._endMin = nxt._startMin;
                }
            }

            // Current Patient: ONLY when target date is today in Asia/Kolkata and current time falls within [startMin, endMin)
            let activeCurrent = null;
            if (isTargetToday) {
                const currentCandidates = docAppts.filter(a =>
                    isEligibleConfirmedOrActiveStatus(a.status, a.actual_end_at) &&
                    a._startMin <= nowParts.totalMinutes &&
                    nowParts.totalMinutes < a._endMin
                );
                if (currentCandidates.length > 0) {
                    activeCurrent =
                        currentCandidates.find(a => ['IN_PROGRESS', 'DELAYED'].includes(String(a.status || '').toUpperCase())) ||
                        currentCandidates[currentCandidates.length - 1];
                }
            }

            // Next Patient: Next eligible confirmed appointment with start time strictly greater than current time
            let nextAppt = null;
            if (isTargetToday) {
                const nextCandidates = docAppts.filter(a => {
                    if (!isEligibleUpcomingNextStatus(a.status, a.actual_end_at)) return false;
                    if (a._startMin <= nowParts.totalMinutes) return false;
                    if (activeCurrent) {
                        if (String(a.id) === String(activeCurrent.id)) return false;
                        if (a._patientKey && a._patientKey === activeCurrent._patientKey) return false;
                        if (a._startMin < activeCurrent._endMin) return false;
                    }
                    return true;
                });
                nextCandidates.sort((a, b) => a._startMin - b._startMin);
                if (nextCandidates.length > 0) {
                    nextAppt = nextCandidates[0];
                }
            } else if (targetDateYmd > nowParts.ymd) {
                const futureCandidates = docAppts.filter(a =>
                    isEligibleUpcomingNextStatus(a.status, a.actual_end_at)
                );
                futureCandidates.sort((a, b) => a._startMin - b._startMin);
                if (futureCandidates.length > 0) {
                    nextAppt = futureCandidates[0];
                }
            }

            const explicitDelayedAppt = docAppts.find(a =>
                String(a.status || '').toUpperCase() === 'DELAYED' &&
                !a.actual_end_at
            );
            let delayDuration = Number(
                (activeCurrent && activeCurrent.delay_minutes) ||
                (explicitDelayedAppt && explicitDelayedAppt.delay_minutes) ||
                0
            ) || 0;

            let liveAvailability = doc.availability_status || 'Available';
            if (activeCurrent) {
                const curSt = String(activeCurrent.status || '').toUpperCase();
                if (curSt === 'DELAYED' || delayDuration > 0) {
                    liveAvailability = 'Delayed';
                } else {
                    liveAvailability = activeCurrent._consultationType === 'Online'
                        ? 'Busy – Online Consultation'
                        : 'Busy – In-Person Consultation';
                }
            } else if (explicitDelayedAppt && (!isTargetToday || explicitDelayedAppt._endMin > nowParts.totalMinutes)) {
                liveAvailability = 'Delayed';
            } else if (String(liveAvailability).startsWith('Busy')) {
                liveAvailability = 'Available';
            }

            const docNameRaw = (doc.users?.name || doc.name || 'Doctor').toString().trim();
            const docName = docNameRaw.toLowerCase().startsWith('dr') ? docNameRaw : `Dr. ${docNameRaw}`;
            return {
                doctorId: doc.id,
                doctorName: docName,
                specialty: doc.speciality || doc.specialty || 'General Medicine',
                currentAvailability: liveAvailability,
                isAvailable: isDoctorRecordAvailable(doc),
                delayDurationMinutes: delayDuration,
                currentAppointment: activeCurrent ? {
                    id: activeCurrent.id,
                    patientId: activeCurrent.patient_id || null,
                    patientName: activeCurrent.patient_name || 'Patient',
                    consultationType: activeCurrent._consultationType,
                    status: activeCurrent.status,
                    liveStatus: (String(activeCurrent.status || '').toUpperCase() === 'DELAYED' || delayDuration > 0)
                        ? 'Delayed'
                        : (String(activeCurrent.status || '').toUpperCase() === 'IN_PROGRESS' || activeCurrent.actual_start_at)
                            ? 'In Progress'
                            : 'Ongoing',
                    date: activeCurrent._apptDateYmd,
                    scheduledStartTime: minutesToClockSlot(activeCurrent._startMin),
                    scheduledEndTime: minutesToClockSlot(activeCurrent._endMin),
                    bufferEndTime: activeCurrent.buffer_end_time || '',
                    actualStartAt: activeCurrent.actual_start_at || null,
                    actualEndAt: activeCurrent.actual_end_at || null,
                    delayMinutes: delayDuration,
                } : null,
                nextAppointment: nextAppt ? {
                    id: nextAppt.id,
                    patientId: nextAppt.patient_id || null,
                    patientName: nextAppt.patient_name || 'Patient',
                    consultationType: nextAppt._consultationType,
                    status: nextAppt.status,
                    date: nextAppt._apptDateYmd,
                    scheduledStartTime: minutesToClockSlot(nextAppt._startMin),
                    scheduledEndTime: minutesToClockSlot(nextAppt._endMin),
                    estimatedStartTime: nextAppt.estimated_start_time || null,
                } : null,
                pendingRescheduleCount: docAppts.filter(a => a.reschedule_request?.status === 'PENDING').length,
            };
        });

        res.json({
            success: true,
            timezone: rules.timezone,
            serverNowYmd: nowParts.ymd,
            serverNowMinutes: nowParts.totalMinutes,
            rules,
            doctors: doctorsSummary,
            pendingRescheduleRequests,
        });
    } catch (err) {
        console.error('Get Live Scheduling Status Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to load live scheduling status.' });
    }
};

// 8. GET PERSISTENT NOTIFICATIONS (Patient, Doctor, Clinic, Admin — Strict Authenticated Ownership)
exports.getNotifications = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to fetch notifications.'
            });
        }

        const callerRole = String(req.user.role || '').trim();
        const callerRoleLower = callerRole.toLowerCase();
        const callerId = String(req.user.id).trim();
        const isMainAdmin = ['admin', 'primaryadmin', 'primary_admin', 'superadmin', 'super_admin', 'main_admin', 'mainadmin'].includes(callerRoleLower);
        const isSubAdmin = ['sub-admin', 'subadmin', 'sub_admin', 'coordinator', 'district_coordinator'].includes(callerRoleLower);

        const queryRole = (req.query.role || '').toString().trim();
        const queryUserId = (req.query.userId || '').toString().trim();

        let effectiveRole = callerRole;
        let effectiveUserId = callerId;
        let assignedDistrictIds = [];
        let assignedDistrictNames = [];

        if (isMainAdmin) {
            effectiveRole = queryRole || callerRole;
            effectiveUserId = queryUserId || callerId;
        } else if (isSubAdmin) {
            if (queryRole && !['admin', 'sub-admin', 'subadmin', 'sub_admin', 'coordinator', 'district_coordinator'].includes(queryRole.toLowerCase())) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: Coordinators cannot read notifications belonging to other user roles.'
                });
            }
            if (queryUserId && queryUserId !== callerId && queryUserId.toUpperCase() !== 'ALL_ADMINS') {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only view your own authorized coordinator notifications.'
                });
            }
            const callerCtx = await resolveCallerAccessContext(req).catch(() => ({ assignedDistricts: [] }));
            assignedDistrictIds = (callerCtx.assignedDistricts || []).map(d => d.id).filter(Boolean);
            assignedDistrictNames = (callerCtx.assignedDistricts || []).map(d => d.name).filter(Boolean);
            effectiveRole = callerRole;
            effectiveUserId = callerId;
        } else if (callerRoleLower === 'dentist' || callerRoleLower === 'doctor') {
            if (queryRole && !['dentist', 'doctor'].includes(queryRole.toLowerCase())) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only access notifications for your own doctor role.'
                });
            }
            const resolvedDoc = await resolveDentistIds(callerId).catch(() => ({ allIds: [] }));
            const allowedIds = new Set([callerId, ...((resolvedDoc.allIds || []).map(String))]);
            if (queryUserId && !allowedIds.has(queryUserId)) {
                return res.status(403).json({
                    success: false,
                    message: "Access Denied: You cannot view another doctor's notifications."
                });
            }
            effectiveRole = callerRole;
            effectiveUserId = queryUserId || callerId;
        } else if (callerRoleLower === 'clinic' || callerRoleLower === 'clinic_admin') {
            if (queryRole && !['clinic', 'clinic_admin'].includes(queryRole.toLowerCase())) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only access notifications for your own clinic role.'
                });
            }
            const resolvedClinic = await resolveClinicIds(callerId);
            const allowedIds = new Set([callerId, ...((resolvedClinic.allIds || []).map(String))]);
            if (queryUserId && !allowedIds.has(queryUserId)) {
                return res.status(403).json({
                    success: false,
                    message: "Access Denied: You cannot view another clinic's notifications."
                });
            }
            effectiveRole = callerRole;
            effectiveUserId = queryUserId || resolvedClinic.clinicId || callerId;
        } else if (callerRoleLower === 'patient') {
            if (queryRole && queryRole.toLowerCase() !== 'patient') {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: Patients can only access their own notifications.'
                });
            }
            if (queryUserId && queryUserId !== callerId) {
                return res.status(403).json({
                    success: false,
                    message: "Access Denied: You cannot view another patient's notifications."
                });
            }
            effectiveRole = 'Patient';
            effectiveUserId = callerId;
        } else {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Role not authorized for notifications.'
            });
        }

        const list = await Notification.findForUser({
            role: effectiveRole,
            userId: effectiveUserId,
            isSubAdmin,
            assignedDistrictIds,
            assignedDistrictNames,
        });
        const unreadCount = list.filter(n => !n.read).length;
        const pageParams = parsePaginationParams(req.query, { defaultLimit: 50 });
        const { items: pagedNotifications, pagination } = paginateArray(list, pageParams);

        res.json({
            success: true,
            count: pagedNotifications.length,
            totalCount: pagination.total,
            unreadCount,
            pagination,
            notifications: pagedNotifications
        });
    } catch (err) {
        console.error('Get Notifications Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to fetch notifications.' });
    }
};

// 9. MARK NOTIFICATION AS READ (STRICT OWNERSHIP VERIFICATION)
exports.markNotificationRead = async (req, res) => {
    const { id } = req.params;
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({ success: false, message: 'Authentication required to update notifications.' });
        }
        if (!id) {
            return res.status(400).json({ success: false, message: 'Notification ID is required.' });
        }

        const existing = await Notification.findById(id);
        if (!existing) {
            return res.status(404).json({ success: false, message: 'Notification not found.' });
        }

        const callerRoleLower = String(req.user.role || '').trim().toLowerCase();
        const callerId = String(req.user.id).trim();
        const nRoleLower = String(existing.recipient_role || '').trim().toLowerCase();
        const nRecId = String(existing.recipient_id || '').trim();
        const nRecUpper = nRecId.toUpperCase();

        let authorized = false;
        if (['admin', 'primaryadmin', 'primary_admin', 'superadmin', 'super_admin', 'main_admin', 'mainadmin'].includes(callerRoleLower)) {
            authorized = true;
        } else if (['sub-admin', 'subadmin', 'sub_admin', 'coordinator', 'district_coordinator'].includes(callerRoleLower)) {
            if (nRecId === callerId) {
                authorized = true;
            } else if ((nRoleLower === 'admin' || nRoleLower === 'sub-admin' || nRoleLower === 'subadmin' || nRoleLower === 'coordinator') &&
                (nRecUpper === 'ALL' || nRecUpper === 'ALL_ADMINS')) {
                const callerCtx = await resolveCallerAccessContext(req).catch(() => ({ assignedDistricts: [] }));
                const dIds = (callerCtx.assignedDistricts || []).map(d => d.id).filter(Boolean);
                const dNames = (callerCtx.assignedDistricts || []).map(d => d.name).filter(Boolean);
                authorized = Notification._isNotificationInDistrictScope(existing, dIds, dNames);
            }
        } else if (callerRoleLower === 'dentist' || callerRoleLower === 'doctor') {
            const resolvedDoc = await resolveDentistIds(callerId).catch(() => ({ allIds: [] }));
            const allowedIds = new Set([callerId, ...((resolvedDoc.allIds || []).map(String))]);
            authorized = (nRoleLower === 'dentist' || nRoleLower === 'doctor' || nRoleLower === 'all') && allowedIds.has(nRecId);
        } else if (callerRoleLower === 'clinic' || callerRoleLower === 'clinic_admin') {
            const resolvedClinic = await resolveClinicIds(callerId);
            const allowedIds = new Set([callerId, ...((resolvedClinic.allIds || []).map(String))]);
            authorized = (nRoleLower === 'clinic' || nRoleLower === 'clinic_admin' || nRoleLower === 'all') && allowedIds.has(nRecId);
        } else if (callerRoleLower === 'patient') {
            authorized = (nRoleLower === 'patient' || nRoleLower === 'all') && nRecId === callerId;
        }

        if (!authorized) {
            return res.status(403).json({
                success: false,
                message: "Access Denied: You cannot mark another user's notification as read."
            });
        }

        const updated = await Notification.markAsRead(id, { userId: callerId, existing });
        res.json({
            success: true,
            message: 'Notification marked as read.',
            notification: updated || { id, read: true }
        });
    } catch (err) {
        console.error('Mark Notification Read Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to mark notification as read.' });
    }
};

// 10. MARK ALL NOTIFICATIONS AS READ FOR AUTHENTICATED USER ONLY
exports.markAllNotificationsRead = async (req, res) => {
    try {
        if (!req.user || !req.user.id) {
            return res.status(401).json({ success: false, message: 'Authentication required to update notifications.' });
        }

        const callerRole = String(req.user.role || '').trim();
        const callerRoleLower = callerRole.toLowerCase();
        const callerId = String(req.user.id).trim();
        const isMainAdmin = ['admin', 'primaryadmin', 'primary_admin', 'superadmin', 'super_admin', 'main_admin', 'mainadmin'].includes(callerRoleLower);
        const isSubAdmin = ['sub-admin', 'subadmin', 'sub_admin', 'coordinator', 'district_coordinator'].includes(callerRoleLower);

        const requestedUserId = String(req.body?.userId || req.query?.userId || '').trim();
        const requestedRole = String(req.body?.role || req.query?.role || '').trim();

        let effectiveRole = callerRole;
        let effectiveUserId = callerId;
        let assignedDistrictIds = [];
        let assignedDistrictNames = [];

        if (isMainAdmin) {
            effectiveRole = requestedRole || callerRole;
            effectiveUserId = requestedUserId || callerId;
        } else if (isSubAdmin) {
            if (requestedUserId && requestedUserId !== callerId && requestedUserId.toUpperCase() !== 'ALL_ADMINS') {
                return res.status(403).json({ success: false, message: "Access Denied: Cannot mark another coordinator's notifications as read." });
            }
            const callerCtx = await resolveCallerAccessContext(req).catch(() => ({ assignedDistricts: [] }));
            assignedDistrictIds = (callerCtx.assignedDistricts || []).map(d => d.id).filter(Boolean);
            assignedDistrictNames = (callerCtx.assignedDistricts || []).map(d => d.name).filter(Boolean);
            effectiveRole = callerRole;
            effectiveUserId = callerId;
        } else if (callerRoleLower === 'dentist' || callerRoleLower === 'doctor') {
            const resolvedDoc = await resolveDentistIds(callerId).catch(() => ({ allIds: [] }));
            const allowedIds = new Set([callerId, ...((resolvedDoc.allIds || []).map(String))]);
            if (requestedUserId && !allowedIds.has(requestedUserId)) {
                return res.status(403).json({ success: false, message: "Access Denied: Cannot mark another user's notifications as read." });
            }
            effectiveUserId = requestedUserId || callerId;
        } else if (callerRoleLower === 'clinic' || callerRoleLower === 'clinic_admin') {
            const resolvedClinic = await resolveClinicIds(callerId);
            const allowedIds = new Set([callerId, ...((resolvedClinic.allIds || []).map(String))]);
            if (requestedUserId && !allowedIds.has(requestedUserId)) {
                return res.status(403).json({ success: false, message: "Access Denied: Cannot mark another clinic's notifications as read." });
            }
            effectiveUserId = requestedUserId || resolvedClinic.clinicId || callerId;
        } else if (callerRoleLower === 'patient') {
            if (requestedUserId && requestedUserId !== callerId) {
                return res.status(403).json({ success: false, message: "Access Denied: Cannot mark another patient's notifications as read." });
            }
            effectiveRole = 'Patient';
            effectiveUserId = callerId;
        }

        const updatedCount = await Notification.markAllAsReadForUser({
            role: effectiveRole,
            userId: effectiveUserId,
            isSubAdmin,
            assignedDistrictIds,
            assignedDistrictNames,
        });
        res.json({
            success: true,
            message: 'All notifications marked as read.',
            updatedCount
        });
    } catch (err) {
        console.error('Mark All Notifications Read Error:', err.message);
        res.status(500).json({ success: false, message: 'Failed to mark all notifications as read.' });
    }
};

// =============================================================================
// 11. CALENDAR-BASED VISIT MANAGEMENT (DOCTOR VISITS CALENDAR & ADMIN GLOBAL VISITS CALENDAR)
// =============================================================================

function _classifyCalendarAppointment(a) {
    const rawStatus = String(a?.status || 'PENDING').trim().toUpperCase();
    const isCompleted = rawStatus === 'COMPLETED';
    const isRejected = rawStatus === 'REJECTED' || rawStatus === 'DECLINED';
    const isCancelledOnly = rawStatus === 'CANCELLED' || rawStatus === 'CANCELED';
    const isCancelled = isCancelledOnly || isRejected;
    const isNoShow = rawStatus === 'NO_SHOW' || rawStatus === 'NOSHOW' || rawStatus === 'NO-SHOW';
    const isRescheduled = rawStatus === 'RESCHEDULED';
    const isInProgress = rawStatus === 'IN_PROGRESS' || rawStatus === 'IN PROGRESS' || rawStatus === 'STARTED';
    const isAccepted =
        rawStatus === 'ACCEPTED' ||
        rawStatus === 'CONFIRMED' ||
        rawStatus === 'APPROVED' ||
        rawStatus === 'DENTIST_ACCEPTED' ||
        isInProgress ||
        rawStatus === 'DELAYED';
    const isAwaitingPending =
        !isCompleted &&
        !isCancelled &&
        !isNoShow &&
        !isRescheduled &&
        !isAccepted;
    // Legacy aggregate pending count (awaiting action + accepted/confirmed + rescheduled) kept for backwards compatibility
    const isPending = !isCompleted && !isCancelled && !isNoShow;
    // Actual visit requires consultation completion or active in-progress session (never pending/cancelled/no-show/referral)
    const actuallyVisited = !isCancelled && !isNoShow && (
        isCompleted ||
        isInProgress ||
        Boolean(a?.actual_start_at) ||
        Boolean(a?.actual_end_at)
    );
    const consultType = normalizeConsultationType(
        a?.consultationMode || a?.consultation_type || a?.treatment || 'In-Person'
    );
    const isOnline = consultType === 'Online';
    const isInPerson = !isOnline;

    return {
        rawStatus,
        isCompleted,
        isAccepted,
        isAwaitingPending,
        isRejected,
        isCancelledOnly,
        isCancelled,
        isNoShow,
        isRescheduled,
        isInProgress,
        isPending,
        actuallyVisited,
        consultType,
        isOnline,
        isInPerson,
    };
}

function _getUniquePatientKeyFromAppointment(a) {
    const pid = String(a?.patient_id || a?.patient?.id || '').trim();
    if (pid) return `id:${pid}`;
    const rawPhone = String(a?.patient_phone || a?.patient?.phone || '').replace(/\D/g, '');
    const p10 = rawPhone.length >= 10 ? rawPhone.slice(-10) : rawPhone;
    if (p10.length >= 10) return `ph:${p10}`;
    return `appt:${a?.id || Math.random()}`;
}

async function _resolveCalendarCaller(req) {
    if (req.user && req.user.id) {
        return {
            id: String(req.user.id).trim(),
            role: String(req.user.role || '').trim(),
            permissions: Array.isArray(req.user.permissions) ? req.user.permissions : [],
            fromJwt: true,
        };
    }
    if (process.env.NODE_ENV !== 'test' || isCloudEnv()) {
        return null;
    }
    const headerUserId = (req.headers && req.headers['x-user-id'])
        ? String(req.headers['x-user-id']).trim()
        : '';
    if (!headerUserId) return null;

    const u = await User.findById(headerUserId).catch(() => null);
    if (u && u.id) {
        let perms = u.permissions || [];
        const rLower = String(u.role || '').trim().toLowerCase();
        if ((!perms || perms.length === 0) && (rLower === 'sub-admin' || rLower === 'subadmin' || rLower === 'sub_admin')) {
            perms = await SubAdminPermission.getPermissionsForUser(u.id).catch(() => []);
        }
        return {
            id: String(u.id).trim(),
            role: String(u.role || '').trim(),
            permissions: perms,
            fromJwt: false,
        };
    }
    const doc = await Dentist.findById(headerUserId).catch(() => null)
        || await Dentist.findOne({ user_id: headerUserId }).catch(() => null);
    if (doc) {
        return {
            id: String(doc.user_id || doc.id || headerUserId).trim(),
            role: 'Dentist',
            permissions: [],
            fromJwt: false,
        };
    }
    return null;
}

function _buildReferralTrackingEntry(ref, usersById, usersByPhone, doctorsById, matchingAppts, tz) {
    const referrerId = String(ref.referrer_patient_id || ref.referrer_id || '').trim();
    const referredId = String(ref.referred_patient_id || ref.referred_user_id || '').trim();
    const rawMobile = String(ref.referred_patient_mobile || '').trim();
    const mobile10 = rawMobile.replace(/\D/g, '').slice(-10);

    const referrerUser = (referrerId && usersById.get(referrerId)) || null;
    const referredUser = (referredId && usersById.get(referredId)) ||
        (mobile10.length === 10 && usersByPhone.get(mobile10)) ||
        null;

    const docId = String(ref.doctor_id || ref.assigned_doctor_id || '').trim();
    const docObj = (docId && doctorsById.get(docId)) || null;
    let rawDocName = String(ref.doctor_name || ref.doctorName || docObj?.users?.name || docObj?.name || '').trim();
    if (rawDocName && !rawDocName.toLowerCase().startsWith('dr') && !rawDocName.toLowerCase().startsWith('any ')) {
        rawDocName = `Dr. ${rawDocName}`;
    }

    const referralYmd = normalizeDateToTimezoneYmd(ref.referral_date || ref.created_at, tz);

    // Find if the referred patient booked or completed an appointment (strictly verified against actual appointments)
    const patientAppts = (matchingAppts || []).filter(a => {
        const aPid = String(a.patient_id || a.patient?.id || '').trim();
        const aPh10 = String(a.patient_phone || a.patient?.phone || '').replace(/\D/g, '').slice(-10);
        const targetId = referredId || (referredUser?.id ? String(referredUser.id).trim() : '');

        if (targetId && aPid) return targetId === aPid;
        if (mobile10.length === 10 && aPh10.length === 10) return mobile10 === aPh10;
        return false;
    });

    const nonCancelledAppts = patientAppts.filter(a => {
        const st = String(a.status || '').trim().toUpperCase();
        return st !== 'CANCELLED' && st !== 'CANCELED' && st !== 'REJECTED';
    });
    const completedAppt = nonCancelledAppts.find(a => String(a.status || '').trim().toUpperCase() === 'COMPLETED') || null;
    const activeAppt = completedAppt || nonCancelledAppts[0] || null;

    const referrerRoleLower = String(referrerUser?.role || 'Patient').trim().toLowerCase();
    const isReferredByPatient = !referrerUser || referrerRoleLower === 'patient';
    const referredLangInfo = extractPatientLanguageInfo(referredUser || {}, {
        fallbackLanguages: ref.referred_patient_languages ?? ref.referredPatientLanguages,
        fallbackPreferredLanguage: ref.referred_patient_preferred_language ?? ref.referredPatientPreferredLanguage,
    });

    return {
        referralId: ref.id,
        id: ref.id,
        referredPatientId: referredId || referredUser?.id || null,
        referredPatientName: ref.referred_patient_name || referredUser?.name || 'Referred Patient',
        referredPatientMobile: rawMobile || referredUser?.phone || '',
        referredPatientLanguages: referredLangInfo.languages,
        referredPatientPreferredLanguage: referredLangInfo.preferredLanguage,
        referred_patient_preferred_language: referredLangInfo.preferredLanguage,
        referringPatientId: referrerId || null,
        referringPatientName: referrerUser?.name || ref.referrer_patient_name || 'Referring Patient',
        referringPatientPhone: referrerUser?.phone || ref.referrer_patient_phone || '',
        referringPatientEmail: referrerUser?.email || '',
        isReferredByPatient,
        referredDoctorId: docId || null,
        referredDoctorName: rawDocName || 'Unassigned',
        specialty: ref.required_specialist || docObj?.speciality || docObj?.specialty || 'General Medicine',
        clinicalComplaint: ref.clinical_complaint || '',
        referralDate: referralYmd,
        referralTimestamp: ref.referral_date || ref.created_at || null,
        referralStatus: ref.status || 'Pending',
        hasBookedAppointment: nonCancelledAppts.length > 0,
        bookedAppointmentId: activeAppt ? activeAppt.id : null,
        bookedAppointmentDate: activeAppt ? normalizeDateToTimezoneYmd(activeAppt.date, tz) : null,
        bookedAppointmentTimeSlot: activeAppt ? (activeAppt.time_slot || '') : null,
        bookedAppointmentStatus: activeAppt ? activeAppt.status : null,
        hasCompletedConsultation: Boolean(completedAppt),
    };
}

// 11A. DOCTOR DASHBOARD VISITS CALENDAR API
exports.getDoctorVisitsCalendar = async (req, res) => {
    try {
        const rules = getBookingRulesConfig();
        const tz = rules.timezone || 'Asia/Kolkata';
        const nowParts = getNowPartsInTimezone(rules.debugNowOverride || new Date(), tz);

        const caller = await _resolveCalendarCaller(req);
        if (!caller && isCloudEnv()) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to access the Doctor Visits Calendar.',
            });
        }
        const callerRoleLower = String(caller?.role || '').trim().toLowerCase();
        const isCallerAdmin = ['admin', 'primaryadmin', 'primary_admin', 'superadmin', 'super_admin', 'sub-admin', 'subadmin', 'sub_admin'].includes(callerRoleLower);
        const isCallerDoctor = ['dentist', 'doctor'].includes(callerRoleLower);

        if (caller && callerRoleLower === 'patient') {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Patients are not authorized to access the Doctor Visits Calendar.',
            });
        }

        const requestedDoctorId = String(req.query.doctorId || req.query.dentistId || '').trim();
        let targetDoctorId = requestedDoctorId;

        const isCallerClinic = callerRoleLower === 'clinic' || callerRoleLower === 'clinic_admin' || callerRoleLower.includes('clinic');
        if (isCallerDoctor) {
            const ownResolved = await resolveDentistIds(caller.id);
            const ownIdSet = new Set([
                String(caller.id),
                ...(ownResolved.allIds || []).map(String),
            ]);
            if (requestedDoctorId && !ownIdSet.has(requestedDoctorId)) {
                return res.status(403).json({
                    success: false,
                    message: "Access Denied: You cannot access another doctor's visit records.",
                });
            }
            targetDoctorId = ownResolved.dentistId || caller.id;
        } else if (isCallerClinic) {
            const { resolveStrictClinicScope } = require('../utils/clinicPatientAccessHelper');
            const scope = typeof resolveStrictClinicScope === 'function' ? await resolveStrictClinicScope(caller.id) : null;
            if (!scope || !targetDoctorId) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only view visit calendars for doctors affiliated with your clinic.',
                });
            }
            const reqDocResolved = await resolveDentistIds(targetDoctorId);
            const reqDocIds = [targetDoctorId, ...(reqDocResolved.allIds || []).map(String)];
            if (!reqDocIds.some((id) => scope.doctorIds.has(id))) {
                return res.status(403).json({
                    success: false,
                    message: 'Access Denied: You can only view visit calendars for doctors affiliated with your clinic.',
                });
            }
        } else if (!targetDoctorId && caller?.id) {
            targetDoctorId = caller.id;
        }

        if (!targetDoctorId) {
            return res.status(400).json({
                success: false,
                message: 'doctorId is required to load the Doctor Visits Calendar.',
            });
        }

        const resolvedDoc = await resolveDentistIds(targetDoctorId);
        const doctorIdSet = new Set([
            targetDoctorId,
            ...(resolvedDoc.allIds || []).map(String),
        ].filter(Boolean));

        const selectedDate = normalizeDateToTimezoneYmd(req.query.date, tz) || nowParts.ymd;
        const selectedMonth = (req.query.month && /^\d{4}-\d{2}$/.test(String(req.query.month).trim()))
            ? String(req.query.month).trim()
            : selectedDate.slice(0, 7);

        const filterConsultationType = String(req.query.consultationType || '').trim();
        const filterStatus = String(req.query.status || '').trim().toUpperCase();
        const filterSpecialty = String(req.query.specialty || '').trim().toLowerCase();
        const filterReferredOnly = String(req.query.referredOnly || '').trim().toLowerCase() === 'true';

        const [allAppts, allReferrals, allUsers, allDoctors, allRecords] = await Promise.all([
            Appointment.find({}).catch(() => []),
            Referral.find({}).catch(() => []),
            User.find({}).catch(() => []),
            Dentist.find({}).catch(() => []),
            MedicalRecord.find({}).catch(() => []),
        ]);

        const usersById = new Map();
        const usersByPhone = new Map();
        for (const u of (allUsers || [])) {
            if (u?.id) usersById.set(String(u.id).trim(), u);
            const ph10 = String(u?.phone || '').replace(/\D/g, '').slice(-10);
            if (ph10.length === 10) usersByPhone.set(ph10, u);
        }

        const doctorsById = new Map();
        let currentDoctorObj = null;
        for (const d of (allDoctors || [])) {
            if (d?.id) doctorsById.set(String(d.id).trim(), d);
            if (d?.user_id) doctorsById.set(String(d.user_id).trim(), d);
            if ((d?.id && doctorIdSet.has(String(d.id).trim())) || (d?.user_id && doctorIdSet.has(String(d.user_id).trim()))) {
                currentDoctorObj = d;
            }
        }

        // Filter strictly to appointments assigned to this doctor
        const doctorAppts = (allAppts || [])
            .filter(a => {
                const dId = String(a?.dentist_id || a?.dentist?.id || '').trim();
                const dUserId = String(a?.dentist?.user_id || '').trim();
                return (dId && doctorIdSet.has(dId)) || (dUserId && doctorIdSet.has(dUserId));
            })
            .map(a => {
                const enriched = enrichAppointmentRecord(a);
                const apptYmd = normalizeDateToTimezoneYmd(enriched.date, tz);
                return { ...enriched, asiaKolkataDate: apptYmd };
            });

        // Filter strictly to referrals assigned to this receiving specialist doctor and deduplicate by referral ID
        const seenReferralIds = new Set();
        const doctorReferralsRaw = (allReferrals || []).filter(r => {
            const receivingDocId = String(r?.assigned_doctor_id || r?.doctor_id || '').trim();
            const isMine = Boolean(receivingDocId && doctorIdSet.has(receivingDocId));
            if (!isMine) return false;
            const refIdKey = String(r?.id || '').trim();
            if (refIdKey && seenReferralIds.has(refIdKey)) return false;
            if (refIdKey) seenReferralIds.add(refIdKey);
            return true;
        });

        const doctorReferrals = doctorReferralsRaw.map(r =>
            _buildReferralTrackingEntry(r, usersById, usersByPhone, doctorsById, doctorAppts, tz)
        );

        // Index referrals by referred patient ID and phone so visit cards show referral source when applicable
        const referralByPatientId = new Map();
        const referralByPatientPhone = new Map();
        for (const refItem of doctorReferrals) {
            if (refItem.referredPatientId) {
                referralByPatientId.set(String(refItem.referredPatientId).trim(), refItem);
            }
            const ph10 = String(refItem.referredPatientMobile || '').replace(/\D/g, '').slice(-10);
            if (ph10.length === 10) {
                referralByPatientPhone.set(ph10, refItem);
            }
        }

        // Index prescriptions/medical records for this doctor
        const doctorRecords = (allRecords || []).filter(rec => {
            const rDocId = String(rec?.dentist_id || '').trim();
            return !rDocId || doctorIdSet.has(rDocId);
        });

        // Monthly Calendar Aggregation for `selectedMonth`
        const monthlyCalendar = {};
        const ensureMonthDay = (ymd) => {
            if (!monthlyCalendar[ymd]) {
                monthlyCalendar[ymd] = {
                    date: ymd,
                    totalAppointments: 0,
                    actualPatientVisits: 0,
                    _visitedPatientsSet: new Set(),
                    completedConsultations: 0,
                    acceptedAppointments: 0,
                    pendingAppointments: 0,
                    pendingConsultations: 0,
                    rejectedAppointments: 0,
                    rescheduledAppointments: 0,
                    cancelledAppointments: 0,
                    noShowAppointments: 0,
                    onlineConsultations: 0,
                    inPersonConsultations: 0,
                    patientReferralsReceived: 0,
                    hasCompleted: false,
                    hasAccepted: false,
                    hasPending: false,
                    hasRejected: false,
                    hasRescheduled: false,
                    hasCancelled: false,
                    hasNoShow: false,
                    hasReferrals: false,
                };
            }
            return monthlyCalendar[ymd];
        };

        for (const a of doctorAppts) {
            const ymd = a.asiaKolkataDate;
            if (!ymd || !ymd.startsWith(selectedMonth)) continue;
            const bucket = ensureMonthDay(ymd);
            const cls = _classifyCalendarAppointment(a);
            bucket.totalAppointments += 1;
            if (cls.actuallyVisited) {
                bucket._visitedPatientsSet.add(_getUniquePatientKeyFromAppointment(a));
            }
            if (cls.isCompleted) {
                bucket.completedConsultations += 1;
                bucket.hasCompleted = true;
            } else if (cls.isRejected) {
                bucket.rejectedAppointments += 1;
                bucket.hasRejected = true;
                bucket.hasCancelled = true;
            } else if (cls.isCancelledOnly) {
                bucket.cancelledAppointments += 1;
                bucket.hasCancelled = true;
            } else if (cls.isNoShow) {
                bucket.noShowAppointments += 1;
                bucket.hasNoShow = true;
            } else if (cls.isRescheduled) {
                bucket.rescheduledAppointments += 1;
                bucket.pendingConsultations += 1;
                bucket.hasRescheduled = true;
                bucket.hasPending = true;
            } else if (cls.isAccepted) {
                bucket.acceptedAppointments += 1;
                bucket.pendingConsultations += 1;
                bucket.hasAccepted = true;
                bucket.hasPending = true;
            } else if (cls.isAwaitingPending) {
                bucket.pendingAppointments += 1;
                bucket.pendingConsultations += 1;
                bucket.hasPending = true;
            }
            if (cls.isOnline) bucket.onlineConsultations += 1;
            else bucket.inPersonConsultations += 1;
        }

        for (const refItem of doctorReferrals) {
            const ymd = refItem.referralDate;
            if (!ymd || !ymd.startsWith(selectedMonth)) continue;
            const bucket = ensureMonthDay(ymd);
            bucket.patientReferralsReceived += 1;
            bucket.hasReferrals = true;
        }

        for (const ymd of Object.keys(monthlyCalendar)) {
            monthlyCalendar[ymd].actualPatientVisits = monthlyCalendar[ymd]._visitedPatientsSet.size;
            delete monthlyCalendar[ymd]._visitedPatientsSet;
        }

        // All appointments for this doctor on the selected date (used for accurate daily summary stats)
        const allApptsOnSelectedDate = doctorAppts.filter(a => a.asiaKolkataDate === selectedDate);

        // Filtered appointments list for selected date based on active filter query params
        const apptsOnSelectedDate = allApptsOnSelectedDate.filter(a => {
            const cls = _classifyCalendarAppointment(a);
            if (filterConsultationType && filterConsultationType.toLowerCase() !== 'all') {
                const wantType = normalizeConsultationType(filterConsultationType);
                if (cls.consultType !== wantType) return false;
            }
            if (filterStatus && filterStatus !== 'ALL') {
                if (filterStatus === 'ACCEPTED' || filterStatus === 'CONFIRMED') {
                    if (!cls.isAccepted) return false;
                } else if (filterStatus === 'PENDING') {
                    if (!cls.isAwaitingPending) return false;
                } else if (filterStatus === 'COMPLETED') {
                    if (!cls.isCompleted) return false;
                } else if (filterStatus === 'REJECTED') {
                    if (!cls.isRejected) return false;
                } else if (filterStatus === 'CANCELLED' || filterStatus === 'CANCELED') {
                    if (!cls.isCancelledOnly) return false;
                } else if (filterStatus === 'RESCHEDULED') {
                    if (!cls.isRescheduled) return false;
                } else if (filterStatus === 'NO_SHOW' || filterStatus === 'NOSHOW') {
                    if (!cls.isNoShow) return false;
                } else if (cls.rawStatus !== filterStatus) {
                    return false;
                }
            }
            if (filterSpecialty && filterSpecialty !== 'all') {
                const sp = String(a.doctor_specialty || currentDoctorObj?.speciality || currentDoctorObj?.specialty || '').trim().toLowerCase();
                if (!sp.includes(filterSpecialty)) return false;
            }
            if (filterReferredOnly) {
                const pId = String(a.patient_id || a.patient?.id || '').trim();
                const pUser = (pId && usersById.get(pId)) || null;
                const ph10 = String(a.patient_phone || a.patient?.phone || pUser?.phone || '').replace(/\D/g, '').slice(-10);
                const matchedRef = (pId && referralByPatientId.get(pId)) ||
                    (ph10.length === 10 && referralByPatientPhone.get(ph10)) ||
                    null;
                if (!matchedRef) return false;
            }
            return true;
        });

        apptsOnSelectedDate.sort((a, b) => {
            const ma = parseClockSlotMinutes(a.time_slot || '') ?? 9999;
            const mb = parseClockSlotMinutes(b.time_slot || '') ?? 9999;
            return ma - mb;
        });

        const referralsOnSelectedDate = doctorReferrals.filter(r => r.referralDate === selectedDate);
        const visitedPatientsOnDate = new Set();
        let completedCount = 0;
        let acceptedCount = 0;
        let awaitingPendingCount = 0;
        let pendingLegacyCount = 0;
        let rejectedCount = 0;
        let rescheduledCount = 0;
        let cancelledCount = 0;
        let noShowCount = 0;
        let onlineCount = 0;
        let inPersonCount = 0;
        let referredApptsCount = 0;

        for (const a of allApptsOnSelectedDate) {
            const cls = _classifyCalendarAppointment(a);
            if (cls.actuallyVisited) {
                visitedPatientsOnDate.add(_getUniquePatientKeyFromAppointment(a));
            }
            if (cls.isCompleted) completedCount += 1;
            else if (cls.isRejected) rejectedCount += 1;
            else if (cls.isCancelledOnly) cancelledCount += 1;
            else if (cls.isNoShow) noShowCount += 1;
            else if (cls.isRescheduled) {
                rescheduledCount += 1;
                pendingLegacyCount += 1;
            } else if (cls.isAccepted) {
                acceptedCount += 1;
                pendingLegacyCount += 1;
            } else if (cls.isAwaitingPending) {
                awaitingPendingCount += 1;
                pendingLegacyCount += 1;
            }

            if (cls.isOnline) onlineCount += 1;
            else inPersonCount += 1;

            const pId = String(a.patient_id || a.patient?.id || '').trim();
            const pUser = (pId && usersById.get(pId)) || null;
            const ph10 = String(a.patient_phone || a.patient?.phone || pUser?.phone || '').replace(/\D/g, '').slice(-10);
            if ((pId && referralByPatientId.has(pId)) || (ph10.length === 10 && referralByPatientPhone.has(ph10))) {
                referredApptsCount += 1;
            }
        }

        // Referral breakdown for selected date (deduplicated, never double-counted)
        let acceptedReferralsCount = 0;
        let pendingReferralsCount = 0;
        let rejectedReferralsCount = 0;
        let completedReferredVisitsCount = 0;
        for (const r of referralsOnSelectedDate) {
            const rSt = String(r.referralStatus || 'Pending').trim().toUpperCase();
            if (rSt === 'ACCEPTED' || rSt === 'CONFIRMED' || rSt === 'APPROVED') {
                acceptedReferralsCount += 1;
            } else if (rSt === 'REJECTED' || rSt === 'DECLINED' || rSt === 'CANCELLED') {
                rejectedReferralsCount += 1;
            } else if (rSt !== 'COMPLETED') {
                pendingReferralsCount += 1;
            }
            if (r.hasCompletedConsultation || rSt === 'COMPLETED') {
                completedReferredVisitsCount += 1;
            }
        }

        // Check role permissions for contact & prescription visibility
        let canViewPatientContact = true;
        const canAccessConsultationDetails = true;
        const canAccessPrescription = true;
        if (isCallerAdmin && callerRoleLower.includes('sub')) {
            const permsUpper = (caller?.permissions || []).map(p => String(p || '').toUpperCase());
            canViewPatientContact = permsUpper.includes('*') || permsUpper.includes('ALL') || permsUpper.includes('PATIENT_VIEW');
        }

        const visitsList = apptsOnSelectedDate.map(a => {
            const cls = _classifyCalendarAppointment(a);
            const pId = String(a.patient_id || a.patient?.id || '').trim();
            const pUser = (pId && usersById.get(pId)) || null;
            const ph10 = String(a.patient_phone || a.patient?.phone || pUser?.phone || '').replace(/\D/g, '').slice(-10);
            const matchedRef = (pId && referralByPatientId.get(pId)) ||
                (ph10.length === 10 && referralByPatientPhone.get(ph10)) ||
                null;
            const patientPrescriptions = doctorRecords.filter(rec => {
                const recPid = String(rec?.patient_id || '').trim();
                return pId && recPid === pId;
            });

            const rawNotes = String(a.notes || '').trim();
            const cleanNotes = rawNotes && !rawNotes.startsWith('{') ? rawNotes : '';
            const resolvedProblem = cleanNotes || a.problem_description || a.reason || a.treatment || 'Medical Consultation';
            const patientLangInfo = extractPatientLanguageInfo(pUser || a.patient || {}, {
                fallbackLanguages: a.patient_languages ?? a.patientLanguages,
                fallbackPreferredLanguage: a.patient_preferred_language ?? a.patientPreferredLanguage,
            });

            return {
                appointmentId: a.id,
                id: a.id,
                patientId: pId || null,
                patientName: (a.patient_name && String(a.patient_name).trim().toLowerCase() !== 'patient')
                    ? a.patient_name
                    : (pUser?.name || a.patient_name || 'Patient'),
                patientProfileImage: pUser?.profile_image_url || pUser?.profile_photo || pUser?.biometric_token || a.patient?.profile_image_url || a.patient?.profilePhoto || null,
                patientPhone: canViewPatientContact ? (a.patient_phone || pUser?.phone || '') : null,
                patientEmail: canViewPatientContact ? (a.patient_email || pUser?.email || '') : null,
                patientCity: a.patient_city || pUser?.city || '',
                patientAge: a.patient_age || pUser?.age || '',
                patientGender: a.patient_gender || pUser?.gender || '',
                patientLanguages: patientLangInfo.languages,
                patientPreferredLanguage: patientLangInfo.preferredLanguage,
                patient_preferred_language: patientLangInfo.preferredLanguage,
                consultationDate: a.asiaKolkataDate,
                consultationTime: a.time_slot || '',
                scheduledEndTime: a.scheduled_end_time || null,
                actualStartAt: a.actual_start_at || null,
                actualEndAt: a.actual_end_at || null,
                consultationType: cls.consultType,
                specialty: a.doctor_specialty || currentDoctorObj?.speciality || currentDoctorObj?.specialty || 'General Medicine',
                clinicName: a.clinic_name || '',
                treatment: a.treatment || 'Medical Consultation',
                problemDescription: resolvedProblem,
                symptoms: a.symptoms || '',
                status: cls.rawStatus,
                actuallyVisited: cls.actuallyVisited,
                delayMinutes: Number(a.delay_minutes || 0) || 0,
                isReferred: Boolean(matchedRef),
                referralSource: matchedRef ? {
                    referralId: matchedRef.referralId,
                    referringPatientName: matchedRef.referringPatientName,
                    referringPatientPhone: canViewPatientContact ? matchedRef.referringPatientPhone : null,
                    referralDate: matchedRef.referralDate,
                    referralStatus: matchedRef.referralStatus,
                    clinicalComplaint: matchedRef.clinicalComplaint || '',
                } : null,
                canViewPatientContact,
                canAccessConsultationDetails,
                canAccessPrescription,
                hasPrescription: patientPrescriptions.length > 0,
                prescriptionCount: patientPrescriptions.length,
                latestPrescriptionId: patientPrescriptions[0]?.id || null,
            };
        });

        const selectedDateReferralStats = {
            totalReferralsReceived: referralsOnSelectedDate.length,
            acceptedReferrals: acceptedReferralsCount,
            pendingReferrals: pendingReferralsCount,
            rejectedReferrals: rejectedReferralsCount,
            completedReferredVisits: completedReferredVisitsCount,
        };

        const selectedDateStats = {
            date: selectedDate,
            totalAppointments: allApptsOnSelectedDate.length,
            actualPatientVisits: visitedPatientsOnDate.size,
            acceptedAppointments: acceptedCount,
            pendingAppointments: awaitingPendingCount,
            completedConsultations: completedCount,
            pendingConsultations: pendingLegacyCount,
            rejectedAppointments: rejectedCount,
            rescheduledAppointments: rescheduledCount,
            cancelledAppointments: cancelledCount,
            noShowAppointments: noShowCount,
            onlineConsultations: onlineCount,
            inPersonConsultations: inPersonCount,
            referredAppointments: referredApptsCount,
            patientReferralsReceived: referralsOnSelectedDate.length,
            acceptedReferrals: acceptedReferralsCount,
            pendingReferrals: pendingReferralsCount,
            rejectedReferrals: rejectedReferralsCount,
            completedReferredVisits: completedReferredVisitsCount,
            patientsReferredByOtherPatients: referralsOnSelectedDate.filter(r => r.isReferredByPatient).length,
            totalReferralsAllTime: doctorReferrals.length,
        };

        // Include doctor's smart schedule, blocked ranges, released slots, and 7-day weekly calendar summary
        const effectiveDocCalendarId = resolvedDoc.dentistId || targetDoctorId;
        const doctorSchedule = sanitizeSmartSchedule(
            await DoctorAvailability.getSchedule(effectiveDocCalendarId).catch(() => ({}))
        );
        const selectedDateBlockedSlots = await DoctorAvailability.getBlockedSlotsForDate(
            effectiveDocCalendarId,
            selectedDate
        ).catch(() => []);
        const selectedDateAvailRec = await DoctorAvailability.findOne({
            dentist_id: effectiveDocCalendarId,
            date: selectedDate,
        }).catch(() => null);
        const selectedDateReleasedSlots = await ReleasedSlot.findForDoctorAndDate(
            effectiveDocCalendarId,
            selectedDate,
            { onlyAvailable: true }
        ).catch(() => []);

        // Build 7-day Mon..Sun weekly calendar around selectedDate
        const selParts = selectedDate.split('-').map(n => parseInt(n, 10));
        const selUtc = new Date(Date.UTC(selParts[0], selParts[1] - 1, selParts[2], 12, 0, 0));
        const dayOfWeekIso = (selUtc.getUTCDay() + 6) % 7; // 0=Mon..6=Sun
        const weekStartUtc = new Date(selUtc.getTime() - dayOfWeekIso * 86400000);
        const weeklyCalendar = [];
        for (let i = 0; i < 7; i++) {
            const dUtc = new Date(weekStartUtc.getTime() + i * 86400000);
            const ymd = dUtc.toISOString().split('T')[0];
            const bucket = monthlyCalendar[ymd] || null;
            const dayAppts = doctorAppts.filter(a => a.asiaKolkataDate === ymd);
            weeklyCalendar.push({
                date: ymd,
                dayOfWeek: ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][i],
                totalAppointments: bucket ? bucket.totalAppointments : dayAppts.length,
                completedConsultations: bucket ? bucket.completedConsultations : dayAppts.filter(a => _classifyCalendarAppointment(a).isCompleted).length,
                acceptedAppointments: bucket ? bucket.acceptedAppointments : dayAppts.filter(a => _classifyCalendarAppointment(a).isAccepted).length,
                pendingAppointments: bucket ? bucket.pendingAppointments : dayAppts.filter(a => _classifyCalendarAppointment(a).isAwaitingPending).length,
                onlineConsultations: bucket ? bucket.onlineConsultations : dayAppts.filter(a => _classifyCalendarAppointment(a).isOnline).length,
                inPersonConsultations: bucket ? bucket.inPersonConsultations : dayAppts.filter(a => _classifyCalendarAppointment(a).isInPerson).length,
            });
        }

        res.json({
            success: true,
            timezone: tz,
            doctorId: effectiveDocCalendarId,
            doctorName: currentDoctorObj?.users?.name || currentDoctorObj?.name || 'Doctor',
            specialty: currentDoctorObj?.speciality || currentDoctorObj?.specialty || 'General Medicine',
            selectedDate,
            month: selectedMonth,
            selectedDateStats,
            selectedDateReferralStats,
            monthlyCalendar,
            weeklyCalendar,
            schedule: {
                ...doctorSchedule,
                selectedDateBlocked: Boolean(selectedDateAvailRec?.is_blocked),
                selectedDateBlockedReason: selectedDateAvailRec?.blocked_reason || null,
                selectedDateBlockedSlots,
            },
            releasedSlots: selectedDateReleasedSlots,
            visits: visitsList,
            referralsOnDate: referralsOnSelectedDate,
            allReferrals: doctorReferrals,
        });
    } catch (err) {
        console.error('Get Doctor Visits Calendar Error:', err.message);
        res.status(500).json({
            success: false,
            message: 'Failed to load Doctor Visits Calendar.',
        });
    }
};

// 11B. ADMIN GLOBAL VISITS CALENDAR API (Platform-Wide + Sub-Admin District Scoping)
exports.getAdminGlobalVisitsCalendar = async (req, res) => {
    try {
        const rules = getBookingRulesConfig();
        const tz = rules.timezone || 'Asia/Kolkata';
        const nowParts = getNowPartsInTimezone(rules.debugNowOverride || new Date(), tz);

        const caller = await _resolveCalendarCaller(req);
        if (!caller && isCloudEnv()) {
            return res.status(401).json({
                success: false,
                message: 'Authentication required to access the Admin Visits Calendar.',
            });
        }
        const callerRoleLower = String(caller?.role || '').trim().toLowerCase();
        const isMainAdmin = !caller || ['admin', 'primaryadmin', 'primary_admin', 'superadmin', 'super_admin'].includes(callerRoleLower);
        const isSubAdmin = ['sub-admin', 'subadmin', 'sub_admin'].includes(callerRoleLower);

        if (caller && !isMainAdmin && !isSubAdmin) {
            return res.status(403).json({
                success: false,
                message: 'Access Denied: Only Administrators and authorized Coordinators can access the Global Visits Calendar.',
            });
        }

        let assignedDistricts = [];
        let canViewPatientContact = true;
        if (isSubAdmin && caller?.id) {
            const permsUpper = (caller.permissions || []).map(p => String(p || '').toUpperCase());
            const hasCalendarPerm = permsUpper.includes('*') ||
                permsUpper.includes('ALL') ||
                permsUpper.includes('APPOINTMENT_VIEW') ||
                permsUpper.includes('REPORT_VIEW') ||
                permsUpper.includes('CLINIC_VIEW') ||
                permsUpper.includes('DENTIST_VIEW');
            if (!hasCalendarPerm) {
                return res.status(403).json({
                    success: false,
                    message: "Access Denied: Your Coordinator account lacks 'APPOINTMENT_VIEW' or 'REPORT_VIEW' permission.",
                });
            }
            canViewPatientContact = permsUpper.includes('*') || permsUpper.includes('ALL') || permsUpper.includes('PATIENT_VIEW');
            assignedDistricts = await SubAdminDistrict.getDistrictsForSubAdmin(caller.id).catch(() => []);
        }

        const authDistrictIds = new Set((assignedDistricts || []).map(d => String(d.id || '').trim()).filter(Boolean));
        const authDistrictNames = new Set((assignedDistricts || []).map(d => String(d.name || '').trim().toLowerCase()).filter(Boolean));

        const isLocationPermittedForSubAdmin = ({ districtId, districtName, city, state, pincode, location }) => {
            if (!isSubAdmin) return true;
            if (authDistrictIds.size === 0 && authDistrictNames.size === 0) return false;
            if (districtId && authDistrictIds.has(String(districtId).trim())) return true;
            if (districtName && authDistrictNames.has(String(districtName).trim().toLowerCase())) return true;
            if (city && authDistrictNames.has(String(city).trim().toLowerCase())) return true;

            const resolved = District.resolveDistrictFromLocation({
                city: city || location || '',
                district: districtName || '',
                state: state || '',
                pincode: pincode || '',
            });
            if (resolved?.districtId && authDistrictIds.has(String(resolved.districtId).trim())) return true;
            if (resolved?.districtName && authDistrictNames.has(String(resolved.districtName).trim().toLowerCase())) return true;
            if (location) {
                const locLower = String(location).toLowerCase();
                for (const dName of authDistrictNames) {
                    if (dName && locLower.includes(dName)) return true;
                }
            }
            return false;
        };

        const reqDistrictFilter = String(req.query.district || req.query.districtId || '').trim();
        if (isSubAdmin && reqDistrictFilter && reqDistrictFilter.toLowerCase() !== 'all') {
            const permitted = authDistrictIds.has(reqDistrictFilter) ||
                authDistrictNames.has(reqDistrictFilter.toLowerCase());
            if (!permitted) {
                return res.status(403).json({
                    success: false,
                    message: `Access Denied: District '${reqDistrictFilter}' is outside your assigned Coordinator jurisdiction.`,
                });
            }
        }

        const selectedDate = normalizeDateToTimezoneYmd(req.query.date, tz) || nowParts.ymd;
        const selectedMonth = (req.query.month && /^\d{4}-\d{2}$/.test(String(req.query.month).trim()))
            ? String(req.query.month).trim()
            : selectedDate.slice(0, 7);

        const filterClinic = String(req.query.clinicId || req.query.hospital || req.query.clinic || '').trim();
        const filterDoctor = String(req.query.doctorId || req.query.doctor || '').trim();
        const filterSpecialty = String(req.query.specialty || '').trim().toLowerCase();
        const filterConsultationType = String(req.query.consultationType || '').trim();

        const [rawAppts, rawReferrals, rawUsers, rawDoctors, rawClinics] = await Promise.all([
            Appointment.find({}).catch(() => []),
            Referral.find({}).catch(() => []),
            User.find({}).catch(() => []),
            Dentist.find({}).catch(() => []),
            Clinic.find({}).catch(() => []),
        ]);

        const usersById = new Map();
        const usersByPhone = new Map();
        for (const u of (rawUsers || [])) {
            if (u?.id) usersById.set(String(u.id).trim(), u);
            const ph10 = String(u?.phone || '').replace(/\D/g, '').slice(-10);
            if (ph10.length === 10) usersByPhone.set(ph10, u);
        }

        // Scope clinics and doctors for Sub-Admin if applicable
        const permittedClinics = (rawClinics || []).filter(c =>
            isLocationPermittedForSubAdmin({
                districtId: c.district_id,
                districtName: c.district,
                city: c.city,
                state: c.state,
                pincode: c.pincode,
                location: c.location,
            })
        );
        const permittedClinicIds = new Set(permittedClinics.map(c => String(c.id).trim()));
        const clinicsById = new Map();
        for (const c of permittedClinics) {
            if (c?.id) clinicsById.set(String(c.id).trim(), c);
        }

        const permittedDoctors = (rawDoctors || []).filter(d => {
            if (!isSubAdmin) return true;
            if (d.clinic_id && permittedClinicIds.has(String(d.clinic_id).trim())) return true;
            return isLocationPermittedForSubAdmin({
                districtId: d.district_id || d.users?.district_id,
                districtName: d.district || d.users?.district,
                city: d.city || d.users?.city,
                state: d.state || d.users?.state,
                pincode: d.pincode || d.users?.pincode,
                location: d.clinic_address || d.location,
            });
        });
        const doctorsById = new Map();
        const permittedDoctorIds = new Set();
        for (const d of permittedDoctors) {
            if (d?.id) {
                doctorsById.set(String(d.id).trim(), d);
                permittedDoctorIds.add(String(d.id).trim());
            }
            if (d?.user_id) {
                doctorsById.set(String(d.user_id).trim(), d);
                permittedDoctorIds.add(String(d.user_id).trim());
            }
        }

        // Enrich and scope appointments (Strictly by PATIENT's verified districtId for Sub-Admins; never doctor/clinic district!)
        const includeFees = isAdminFeeViewer(req) || isCallerDoctor || isCallerClinic;
        const allPermittedAppts = (rawAppts || [])
            .map(a => {
                const enriched = enrichAppointmentRecord(a, { includeFees });
                const apptYmd = normalizeDateToTimezoneYmd(enriched.date, tz);
                return { ...enriched, asiaKolkataDate: apptYmd };
            })
            .filter(a => {
                if (!isSubAdmin) return true;
                const pUser = (a.patient_id && usersById.get(String(a.patient_id).trim())) ||
                    (a.patient && typeof a.patient === 'object' ? a.patient : null);
                const patientLocPayload = pUser || {
                    city: a.patient_city || a.patient?.city || '',
                    pincode: a.patient_pincode || a.patient?.pincode || '',
                    state: a.patient_state || a.patient?.state || '',
                };
                return SubAdminDistrict.canSubAdminAccessPatientSync(assignedDistricts, patientLocPayload).allowed;
            });

        // Apply optional query filters (hospital/clinic, doctor, specialty, consultationType, district)
        const matchesQueryFilters = (a) => {
            if (filterClinic && filterClinic.toLowerCase() !== 'all') {
                const cId = String(a.clinic_id || a.clinic?.id || '').trim();
                const cName = String(a.clinic_name || a.clinic?.clinic_name || '').trim().toLowerCase();
                const fLower = filterClinic.toLowerCase();
                if (cId !== filterClinic && !cName.includes(fLower)) return false;
            }
            if (filterDoctor && filterDoctor.toLowerCase() !== 'all') {
                const dId = String(a.dentist_id || a.selectedDoctor?.id || '').trim();
                const dUserId = String(a.selectedDoctor?.user_id || '').trim();
                const dName = String(a.dentist_name || a.selectedDoctor?.name || '').trim().toLowerCase();
                const fLower = filterDoctor.toLowerCase();
                if (dId !== filterDoctor && dUserId !== filterDoctor && !dName.includes(fLower)) return false;
            }
            if (filterSpecialty && filterSpecialty !== 'all') {
                const sp = String(a.doctor_specialty || a.selectedDoctor?.specialty || '').trim().toLowerCase();
                if (!sp.includes(filterSpecialty)) return false;
            }
            if (filterConsultationType && filterConsultationType.toLowerCase() !== 'all') {
                const cls = _classifyCalendarAppointment(a);
                const wantType = normalizeConsultationType(filterConsultationType);
                if (cls.consultType !== wantType) return false;
            }
            if (reqDistrictFilter && reqDistrictFilter.toLowerCase() !== 'all') {
                const resolvedFilter = District.resolveDistrictFromLocation({ districtId: reqDistrictFilter, district: reqDistrictFilter });
                const wantIdLower = String(resolvedFilter?.districtId || reqDistrictFilter).toLowerCase();
                const pUser = (a.patient_id && usersById.get(String(a.patient_id).trim())) ||
                    (a.patient && typeof a.patient === 'object' ? a.patient : null);
                const pResolved = District.resolvePatientDistrictStrict(pUser || {
                    city: a.patient_city || '',
                    pincode: a.patient_pincode || ''
                });
                if (!pResolved.districtId || String(pResolved.districtId).toLowerCase() !== wantIdLower) {
                    return false;
                }
            }
            return true;
        };

        const filteredAppts = allPermittedAppts.filter(matchesQueryFilters);

        // Scope referrals & map to tracking entries (Strictly by PATIENT's verified districtId for Sub-Admins; never doctor/clinic district!)
        const permittedReferralsRaw = (rawReferrals || []).filter(r => {
            if (!isSubAdmin) return true;
            const refPatientId = r.referred_patient_id || r.referred_user_id;
            const refPhone10 = String(r.referred_patient_mobile || '').replace(/\D/g, '').slice(-10);
            const refPatientUser = (refPatientId && usersById.get(String(refPatientId).trim())) ||
                (refPhone10.length === 10 ? usersByPhone.get(refPhone10) : null);
            const patientLoc = (refPatientUser || r.referred_patient_city || r.referred_patient_pincode)
                ? {
                    districtId: refPatientUser?.district_id || refPatientUser?.districtId || r.referred_patient_district_id || null,
                    district: refPatientUser?.district || r.referred_patient_district || null,
                    city: refPatientUser?.city || r.referred_patient_city || '',
                    state: refPatientUser?.state || r.referred_patient_state || '',
                    pincode: refPatientUser?.pincode || r.referred_patient_pincode || '',
                    device_token: refPatientUser?.device_token || null,
                }
                : ((r.referrer_patient_id || r.referrer_id) ? usersById.get(String(r.referrer_patient_id || r.referrer_id).trim()) : null);
            return SubAdminDistrict.canSubAdminAccessPatientSync(assignedDistricts, patientLoc || {}).allowed;
        });

        const allReferralEntries = permittedReferralsRaw
            .map(r => _buildReferralTrackingEntry(r, usersById, usersByPhone, doctorsById, allPermittedAppts, tz))
            .filter(refItem => {
                if (filterDoctor && filterDoctor.toLowerCase() !== 'all') {
                    const fLower = filterDoctor.toLowerCase();
                    const matchesDoc = refItem.referredDoctorId === filterDoctor ||
                        String(refItem.referredDoctorName || '').toLowerCase().includes(fLower);
                    if (!matchesDoc) return false;
                }
                if (filterSpecialty && filterSpecialty !== 'all') {
                    if (!String(refItem.specialty || '').toLowerCase().includes(filterSpecialty)) return false;
                }
                return true;
            });

        // Scope patient users for new registration counts (Strictly by verified districtId for Sub-Admins)
        const permittedPatients = (rawUsers || []).filter(u => {
            const rLower = String(u?.role || 'Patient').trim().toLowerCase();
            if (rLower !== 'patient') return false;
            if (!isSubAdmin) return true;
            return SubAdminDistrict.canSubAdminAccessPatientSync(assignedDistricts, u).allowed;
        });

        // Build Monthly Calendar Aggregation for `selectedMonth`
        const monthlyCalendar = {};
        const ensureMonthDay = (ymd) => {
            if (!monthlyCalendar[ymd]) {
                monthlyCalendar[ymd] = {
                    date: ymd,
                    totalScheduledAppointments: 0,
                    actualPatientVisits: 0,
                    _visitedPatientsSet: new Set(),
                    completedAppointments: 0,
                    pendingAppointments: 0,
                    cancelledAppointments: 0,
                    noShowAppointments: 0,
                    onlineConsultations: 0,
                    inPersonConsultations: 0,
                    newPatientRegistrations: 0,
                    patientReferrals: 0,
                    hasCompleted: false,
                    hasPending: false,
                    hasCancelled: false,
                    hasNoShow: false,
                    hasReferrals: false,
                };
            }
            return monthlyCalendar[ymd];
        };

        for (const a of filteredAppts) {
            const ymd = a.asiaKolkataDate;
            if (!ymd || !ymd.startsWith(selectedMonth)) continue;
            const bucket = ensureMonthDay(ymd);
            const cls = _classifyCalendarAppointment(a);
            bucket.totalScheduledAppointments += 1;
            if (cls.actuallyVisited) {
                bucket._visitedPatientsSet.add(_getUniquePatientKeyFromAppointment(a));
            }
            if (cls.isCompleted) {
                bucket.completedAppointments += 1;
                bucket.hasCompleted = true;
            } else if (cls.isCancelled) {
                bucket.cancelledAppointments += 1;
                bucket.hasCancelled = true;
            } else if (cls.isNoShow) {
                bucket.noShowAppointments += 1;
                bucket.hasNoShow = true;
            } else if (cls.isPending) {
                bucket.pendingAppointments += 1;
                bucket.hasPending = true;
            }
            if (cls.isOnline) bucket.onlineConsultations += 1;
            else bucket.inPersonConsultations += 1;
        }

        for (const refItem of allReferralEntries) {
            const ymd = refItem.referralDate;
            if (!ymd || !ymd.startsWith(selectedMonth)) continue;
            const bucket = ensureMonthDay(ymd);
            bucket.patientReferrals += 1;
            bucket.hasReferrals = true;
        }

        for (const p of permittedPatients) {
            const regYmd = normalizeDateToTimezoneYmd(p.created_at, tz);
            if (!regYmd || !regYmd.startsWith(selectedMonth)) continue;
            const bucket = ensureMonthDay(regYmd);
            bucket.newPatientRegistrations += 1;
        }

        for (const ymd of Object.keys(monthlyCalendar)) {
            monthlyCalendar[ymd].actualPatientVisits = monthlyCalendar[ymd]._visitedPatientsSet.size;
            delete monthlyCalendar[ymd]._visitedPatientsSet;
        }

        // Selected Date Platform-Wide Statistics
        const apptsOnSelectedDate = filteredAppts.filter(a => a.asiaKolkataDate === selectedDate);
        apptsOnSelectedDate.sort((a, b) => {
            const ma = parseClockSlotMinutes(a.time_slot || '') ?? 9999;
            const mb = parseClockSlotMinutes(b.time_slot || '') ?? 9999;
            return ma - mb;
        });

        const referralsOnSelectedDate = allReferralEntries.filter(r => r.referralDate === selectedDate);
        const newRegistrationsOnSelectedDate = permittedPatients.filter(
            p => normalizeDateToTimezoneYmd(p.created_at, tz) === selectedDate
        );

        const uniqueVisitedPatientsOnDate = new Set();
        let completedCount = 0;
        let pendingCount = 0;
        let cancelledCount = 0;
        let noShowCount = 0;
        let onlineCount = 0;
        let inPersonCount = 0;

        for (const a of apptsOnSelectedDate) {
            const cls = _classifyCalendarAppointment(a);
            if (cls.actuallyVisited) {
                uniqueVisitedPatientsOnDate.add(_getUniquePatientKeyFromAppointment(a));
            }
            if (cls.isCompleted) completedCount += 1;
            else if (cls.isCancelled) cancelledCount += 1;
            else if (cls.isNoShow) noShowCount += 1;
            else if (cls.isPending) pendingCount += 1;

            if (cls.isOnline) onlineCount += 1;
            else inPersonCount += 1;
        }

        // Map referral by patient for visit enrichment
        const referralByPatientId = new Map();
        const referralByPatientPhone = new Map();
        for (const r of allReferralEntries) {
            if (r.referredPatientId) referralByPatientId.set(String(r.referredPatientId).trim(), r);
            const ph10 = String(r.referredPatientMobile || '').replace(/\D/g, '').slice(-10);
            if (ph10.length === 10) referralByPatientPhone.set(ph10, r);
        }

        const buildVisitItem = (a) => {
            const cls = _classifyCalendarAppointment(a);
            const pId = String(a.patient_id || a.patient?.id || '').trim();
            const pUser = (pId && usersById.get(pId)) || null;
            const ph10 = String(a.patient_phone || a.patient?.phone || pUser?.phone || '').replace(/\D/g, '').slice(-10);
            const matchedRef = (pId && referralByPatientId.get(pId)) ||
                (ph10.length === 10 && referralByPatientPhone.get(ph10)) ||
                null;
            const dId = String(a.dentist_id || a.selectedDoctor?.id || '').trim();
            const dObj = (dId && doctorsById.get(dId)) || null;
            const cId = String(a.clinic_id || a.clinic?.id || dObj?.clinic_id || '').trim();
            const cObj = (cId && clinicsById.get(cId)) || null;
            const clinicName = a.clinic_name || cObj?.clinic_name || dObj?.clinics?.clinic_name || dObj?.clinic_name || '';
            const patientLangInfo = extractPatientLanguageInfo(pUser || a.patient || {}, {
                fallbackLanguages: a.patient_languages ?? a.patientLanguages,
                fallbackPreferredLanguage: a.patient_preferred_language ?? a.patientPreferredLanguage,
            });

            return {
                appointmentId: a.id,
                id: a.id,
                patientId: pId || null,
                patientName: (a.patient_name && String(a.patient_name).trim().toLowerCase() !== 'patient')
                    ? a.patient_name
                    : (pUser?.name || a.patient_name || 'Patient'),
                patientProfileImage: pUser?.biometric_token || null,
                patientPhone: canViewPatientContact ? (a.patient_phone || pUser?.phone || '') : null,
                patientEmail: canViewPatientContact ? (a.patient_email || pUser?.email || '') : null,
                patientCity: a.patient_city || pUser?.city || '',
                patientLanguages: patientLangInfo.languages,
                patientPreferredLanguage: patientLangInfo.preferredLanguage,
                patient_preferred_language: patientLangInfo.preferredLanguage,
                doctorId: dId || null,
                doctorName: a.dentist_name || dObj?.users?.name || dObj?.name || 'Doctor',
                specialty: a.doctor_specialty || dObj?.speciality || dObj?.specialty || 'General Medicine',
                clinicId: cId || null,
                clinicName,
                consultationDate: a.asiaKolkataDate,
                consultationTime: a.time_slot || '',
                scheduledEndTime: a.scheduled_end_time || null,
                actualStartAt: a.actual_start_at || null,
                actualEndAt: a.actual_end_at || null,
                consultationType: cls.consultType,
                treatment: a.treatment || 'Medical Consultation',
                status: cls.rawStatus,
                actuallyVisited: cls.actuallyVisited,
                referralSource: matchedRef ? {
                    referralId: matchedRef.referralId,
                    referringPatientName: matchedRef.referringPatientName,
                    referralDate: matchedRef.referralDate,
                    referralStatus: matchedRef.referralStatus,
                } : null,
                canViewPatientContact,
            };
        };

        const visitsList = apptsOnSelectedDate.map(buildVisitItem);

        // Hospital / Clinic Breakdown on `selectedDate`
        const hospitalMap = new Map();
        for (const c of permittedClinics) {
            const cId = String(c.id).trim();
            hospitalMap.set(cId, {
                clinicId: cId,
                clinicName: c.clinic_name || c.name || 'Hospital / Clinic',
                location: c.location || '',
                city: c.city || '',
                district: c.district || '',
                pincode: c.pincode || '',
                scheduledVisits: 0,
                actualPatientVisits: 0,
                _visitedPatientsSet: new Set(),
                completedVisits: 0,
                pendingVisits: 0,
                cancelledVisits: 0,
                noShowVisits: 0,
                onlineVisits: 0,
                inPersonVisits: 0,
                assignedDoctors: [],
                _doctorIdsSet: new Set(),
                visits: [],
            });
        }

        // Attach assigned doctors to their respective hospitals/clinics
        for (const d of permittedDoctors) {
            const cId = String(d.clinic_id || d.clinics?.id || '').trim();
            const cName = String(d.clinics?.clinic_name || d.clinic_name || '').trim();
            let bucket = (cId && hospitalMap.get(cId)) || null;
            if (!bucket && cName) {
                for (const b of hospitalMap.values()) {
                    if (b.clinicName.trim().toLowerCase() === cName.toLowerCase()) {
                        bucket = b;
                        break;
                    }
                }
                if (!bucket) {
                    const synthKey = cId || `clinic:${cName.toLowerCase()}`;
                    bucket = {
                        clinicId: synthKey,
                        clinicName: cName,
                        location: d.clinic_address || d.location || '',
                        city: d.city || '',
                        district: d.district || '',
                        pincode: d.pincode || '',
                        scheduledVisits: 0,
                        actualPatientVisits: 0,
                        _visitedPatientsSet: new Set(),
                        completedVisits: 0,
                        pendingVisits: 0,
                        cancelledVisits: 0,
                        noShowVisits: 0,
                        onlineVisits: 0,
                        inPersonVisits: 0,
                        assignedDoctors: [],
                        _doctorIdsSet: new Set(),
                        visits: [],
                    };
                    hospitalMap.set(synthKey, bucket);
                }
            }
            if (bucket && d.id && !bucket._doctorIdsSet.has(String(d.id))) {
                bucket._doctorIdsSet.add(String(d.id));
                const rawName = String(d.users?.name || d.name || 'Doctor').trim();
                const docName = rawName.toLowerCase().startsWith('dr') ? rawName : `Dr. ${rawName}`;
                bucket.assignedDoctors.push({
                    doctorId: d.id,
                    doctorName: docName,
                    specialty: d.speciality || d.specialty || 'General Medicine',
                });
            }
        }

        // Populate hospital/clinic visit counts for `selectedDate`
        for (let i = 0; i < apptsOnSelectedDate.length; i++) {
            const a = apptsOnSelectedDate[i];
            const vItem = visitsList[i];
            const cls = _classifyCalendarAppointment(a);
            const cId = String(vItem.clinicId || '').trim();
            const cName = String(vItem.clinicName || '').trim();
            let bucket = (cId && hospitalMap.get(cId)) || null;
            if (!bucket && cName) {
                for (const b of hospitalMap.values()) {
                    if (b.clinicName.trim().toLowerCase() === cName.toLowerCase()) {
                        bucket = b;
                        break;
                    }
                }
            }
            if (!bucket && (cId || cName)) {
                const key = cId || `clinic:${cName.toLowerCase()}`;
                bucket = {
                    clinicId: key,
                    clinicName: cName || 'Hospital / Clinic',
                    location: a.clinic?.location || '',
                    city: a.patient_city || '',
                    district: '',
                    pincode: '',
                    scheduledVisits: 0,
                    actualPatientVisits: 0,
                    _visitedPatientsSet: new Set(),
                    completedVisits: 0,
                    pendingVisits: 0,
                    cancelledVisits: 0,
                    noShowVisits: 0,
                    onlineVisits: 0,
                    inPersonVisits: 0,
                    assignedDoctors: [],
                    _doctorIdsSet: new Set(),
                    visits: [],
                };
                hospitalMap.set(key, bucket);
            }
            if (bucket) {
                bucket.scheduledVisits += 1;
                if (cls.actuallyVisited) {
                    bucket._visitedPatientsSet.add(_getUniquePatientKeyFromAppointment(a));
                }
                if (cls.isCompleted) bucket.completedVisits += 1;
                else if (cls.isCancelled) bucket.cancelledVisits += 1;
                else if (cls.isNoShow) bucket.noShowVisits += 1;
                else if (cls.isPending) bucket.pendingVisits += 1;

                if (cls.isOnline) bucket.onlineVisits += 1;
                else bucket.inPersonVisits += 1;
                bucket.visits.push(vItem);
            }
        }

        const hospitalClinicBreakdown = Array.from(hospitalMap.values())
            .filter(b => {
                if (filterClinic && filterClinic.toLowerCase() !== 'all') {
                    const fLower = filterClinic.toLowerCase();
                    return b.clinicId === filterClinic || b.clinicName.toLowerCase().includes(fLower);
                }
                return true;
            })
            .map(b => {
                const actualPatientVisits = b._visitedPatientsSet.size;
                const copy = { ...b, actualPatientVisits };
                delete copy._visitedPatientsSet;
                delete copy._doctorIdsSet;
                return copy;
            });

        // Doctor-wise Consultation Breakdown on `selectedDate`
        const doctorStatsMap = new Map();
        for (const d of permittedDoctors) {
            const dId = String(d.id).trim();
            const rawName = String(d.users?.name || d.name || 'Doctor').trim();
            const docName = rawName.toLowerCase().startsWith('dr') ? rawName : `Dr. ${rawName}`;
            const cObj = (d.clinic_id && clinicsById.get(String(d.clinic_id).trim())) || null;
            doctorStatsMap.set(dId, {
                doctorId: dId,
                userId: d.user_id || null,
                doctorName: docName,
                specialty: d.speciality || d.specialty || 'General Medicine',
                clinicId: d.clinic_id || null,
                clinicName: cObj?.clinic_name || d.clinics?.clinic_name || d.clinic_name || '',
                scheduledConsultations: 0,
                actualPatientVisits: 0,
                _visitedPatientsSet: new Set(),
                completedConsultations: 0,
                pendingConsultations: 0,
                cancelledConsultations: 0,
                noShowConsultations: 0,
                onlineConsultations: 0,
                inPersonConsultations: 0,
            });
        }

        for (const a of apptsOnSelectedDate) {
            const cls = _classifyCalendarAppointment(a);
            const rawDocId = String(a.dentist_id || a.selectedDoctor?.id || '').trim();
            const docObj = (rawDocId && doctorsById.get(rawDocId)) || null;
            const canonicalDocId = docObj?.id ? String(docObj.id).trim() : rawDocId;
            let dBucket = canonicalDocId ? doctorStatsMap.get(canonicalDocId) : null;
            if (!dBucket && canonicalDocId) {
                dBucket = {
                    doctorId: canonicalDocId,
                    userId: null,
                    doctorName: a.dentist_name || 'Doctor',
                    specialty: a.doctor_specialty || 'General Medicine',
                    clinicId: a.clinic_id || null,
                    clinicName: a.clinic_name || '',
                    scheduledConsultations: 0,
                    actualPatientVisits: 0,
                    _visitedPatientsSet: new Set(),
                    completedConsultations: 0,
                    pendingConsultations: 0,
                    cancelledConsultations: 0,
                    noShowConsultations: 0,
                    onlineConsultations: 0,
                    inPersonConsultations: 0,
                };
                doctorStatsMap.set(canonicalDocId, dBucket);
            }
            if (dBucket) {
                dBucket.scheduledConsultations += 1;
                if (cls.actuallyVisited) {
                    dBucket._visitedPatientsSet.add(_getUniquePatientKeyFromAppointment(a));
                }
                if (cls.isCompleted) dBucket.completedConsultations += 1;
                else if (cls.isCancelled) dBucket.cancelledConsultations += 1;
                else if (cls.isNoShow) dBucket.noShowConsultations += 1;
                else if (cls.isPending) dBucket.pendingConsultations += 1;

                if (cls.isOnline) dBucket.onlineConsultations += 1;
                else dBucket.inPersonConsultations += 1;
            }
        }

        const doctorBreakdown = Array.from(doctorStatsMap.values())
            .filter(d => {
                if (filterDoctor && filterDoctor.toLowerCase() !== 'all') {
                    const fLower = filterDoctor.toLowerCase();
                    return d.doctorId === filterDoctor ||
                        d.userId === filterDoctor ||
                        d.doctorName.toLowerCase().includes(fLower);
                }
                return true;
            })
            .map(d => {
                const actualPatientVisits = d._visitedPatientsSet.size;
                const copy = { ...d, actualPatientVisits };
                delete copy._visitedPatientsSet;
                return copy;
            });

        const selectedDateStats = {
            date: selectedDate,
            totalScheduledAppointments: apptsOnSelectedDate.length,
            actualPatientVisits: uniqueVisitedPatientsOnDate.size,
            completedAppointments: completedCount,
            pendingAppointments: pendingCount,
            cancelledAppointments: cancelledCount,
            noShowAppointments: noShowCount,
            onlineConsultations: onlineCount,
            inPersonConsultations: inPersonCount,
            newPatientRegistrations: newRegistrationsOnSelectedDate.length,
            patientReferrals: referralsOnSelectedDate.length,
            hospitalCount: hospitalClinicBreakdown.length,
            doctorCount: doctorBreakdown.length,
        };

        res.json({
            success: true,
            timezone: tz,
            selectedDate,
            month: selectedMonth,
            isSubAdminScoped: isSubAdmin,
            assignedDistricts: isSubAdmin ? assignedDistricts : [],
            selectedDateStats,
            monthlyCalendar,
            hospitalClinicBreakdown,
            doctorBreakdown,
            visits: visitsList,
            referralsOnDate: referralsOnSelectedDate,
            allReferrals: allReferralEntries,
        });
    } catch (err) {
        console.error('Get Admin Global Visits Calendar Error:', err.message);
        res.status(500).json({
            success: false,
            message: 'Failed to load Admin Global Visits Calendar.',
        });
    }
};

exports.enrichAppointmentRecord = enrichAppointmentRecord;





registerLazyModule("controllers/appointmentController", module.exports);
export default module.exports;
