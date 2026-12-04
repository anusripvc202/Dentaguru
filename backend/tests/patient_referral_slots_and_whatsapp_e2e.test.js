/**
 * End-to-End Verification Tests:
 * Patient-to-Patient Referral + Real-Time Doctor Availability + Smart Time Slot Validation
 * + Atomic Slot-Locked Acceptance (Zero Double Booking) + Multi-Recipient WhatsApp Dispatch
 * (Doctor, Clinic, Admin, Referred Patient) + Lifecycle Statuses (Pending/Accepted/Rejected/Completed).
 *
 * Run: node tests/patient_referral_slots_and_whatsapp_e2e.test.js
 */

process.env.NODE_ENV = 'test';
process.env.OTP_DELIVERY_MODE = 'disabled';
process.env.ADMIN_WHATSAPP_NUMBER = '919900112233';

const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const whatsappService = require('../src/services/whatsappService');
const referralController = require('../src/controllers/referralController');

function createMockRes() {
    const res = {
        statusCode: 200,
        body: null,
        headers: {},
        set(k, v) { this.headers[k] = v; return this; },
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
    };
    return res;
}

// Pick a guaranteed future weekday (Monday-Friday) so working-day rules pass deterministically
function getNextWeekdayYmd(offsetDays = 2) {
    const d = new Date();
    d.setDate(d.getDate() + offsetDays);
    while (d.getDay() === 0 || d.getDay() === 6) {
        d.setDate(d.getDate() + 1);
    }
    const y = d.getFullYear();
    const m = String(d.getMonth() + 1).padStart(2, '0');
    const day = String(d.getDate()).padStart(2, '0');
    return `${y}-${m}-${day}`;
}

async function runTests() {
    let passed = 0;
    let failed = 0;

    async function test(name, fn) {
        try {
            await fn();
            console.log(`  ✅ ${name}`);
            passed++;
        } catch (err) {
            console.error(`  ❌ ${name}\n     ${err.stack || err.message}`);
            failed++;
        }
    }

    // In-memory stores (zero DB writes to staging/prod)
    const users = new Map([
        ['pat-a', { id: 'pat-a', name: 'Patient A (Referrer)', role: 'Patient', phone: '9000000001', city: 'Chennai', state: 'Tamil Nadu', pincode: '600001' }],
        ['pat-b', { id: 'pat-b', name: 'Patient B (Referred)', role: 'Patient', phone: '9000000002', city: 'Chennai', state: 'Tamil Nadu', pincode: '600002' }],
        ['pat-c', { id: 'pat-c', name: 'Patient C (Other)', role: 'Patient', phone: '9000000003', city: 'Chennai', state: 'Tamil Nadu', pincode: '600003' }],
        ['doc-u1', { id: 'doc-u1', name: 'Dr. Kavya Rao', role: 'Dentist', phone: '9888800001', city: 'Chennai', state: 'Tamil Nadu', pincode: '600018' }],
        ['clinic-u1', { id: 'clinic-u1', name: 'Apollo Dental Chennai', role: 'Clinic', phone: '9888800002' }],
        ['admin-u1', { id: 'admin-u1', name: 'Platform Admin', role: 'Admin', phone: '9900112233' }],
    ]);
    const clinics = new Map([
        ['clinic-1', {
            id: 'clinic-1',
            user_id: 'clinic-u1',
            clinic_name: 'Apollo Dental Chennai',
            clinic_address: '42 Greams Road, Thousand Lights',
            city: 'Chennai',
            district: 'Chennai',
            state: 'Tamil Nadu',
            pincode: '600006',
            phone: '9888800002',
            latitude: 13.0635,
            longitude: 80.2518,
        }],
    ]);
    const dentists = new Map([
        ['dentist-1', {
            id: 'dentist-1',
            user_id: 'doc-u1',
            clinic_id: 'clinic-1',
            name: 'Dr. Kavya Rao',
            speciality: 'Orthodontics',
            specialty: 'Orthodontics',
            clinic_name: 'Apollo Dental Chennai',
            clinic_address: '42 Greams Road, Thousand Lights',
            city: 'Chennai',
            state: 'Tamil Nadu',
            pincode: '600006',
            phone: '9888800001',
            availability_status: 'Available',
            is_available: true,
            online_consultation_enabled: true,
            in_person_consultation_enabled: true,
            users: users.get('doc-u1'),
            clinics: clinics.get('clinic-1'),
        }],
    ]);
    const referrals = new Map();
    const appointments = [];
    const notifications = [];
    const locks = new Map();
    let apptCounter = 0;

    // Backup originals
    const originals = {
        UserFindById: Schemas.User.findById,
        UserFindOne: Schemas.User.findOne,
        UserFind: Schemas.User.find,
        DentistFindById: Schemas.Dentist.findById,
        DentistFindOne: Schemas.Dentist.findOne,
        ClinicFindById: Schemas.Clinic.findById,
        ClinicFindOne: Schemas.Clinic.findOne,
        ReferralCreate: Schemas.Referral.create,
        ReferralFindById: Schemas.Referral.findById,
        ReferralFindByIdAndUpdate: Schemas.Referral.findByIdAndUpdate,
        ReferralFind: Schemas.Referral.find,
        ReferralCheckDuplicate: Schemas.Referral.checkDuplicate,
        NotificationCreate: Schemas.Notification.create,
        AppointmentFind: Schemas.Appointment.find,
        AppointmentCreate: Schemas.Appointment.create,
        AvailFindOne: Schemas.DoctorAvailability.findOne,
        AvailGetSchedule: Schemas.DoctorAvailability.getSchedule,
        AvailGetBlockedSlots: Schemas.DoctorAvailability.getBlockedSlotsForDate,
        LockFindActive: Schemas.AppointmentSlotLock.findActiveForDoctorAndDate,
        LockAcquire: Schemas.AppointmentSlotLock.acquire,
        LockConfirm: Schemas.AppointmentSlotLock.confirmBooking,
        LockRelease: Schemas.AppointmentSlotLock.release,
    };

    // Stub Schemas cleanly in-memory
    Schemas.User.findById = async (id) => users.get(String(id)) || null;
    Schemas.User.findOne = async (q) => {
        for (const u of users.values()) {
            if (q.phone && String(u.phone).endsWith(String(q.phone).slice(-10))) return u;
            if (q.email && u.email === q.email) return u;
        }
        return null;
    };
    Schemas.User.find = async (q = {}) => {
        return [...users.values()].filter((u) => !q.role || String(u.role).toLowerCase() === String(q.role).toLowerCase());
    };
    Schemas.Dentist.findById = async (id) => dentists.get(String(id)) || null;
    Schemas.Dentist.findOne = async (q) => {
        for (const d of dentists.values()) {
            if (q.id && d.id === q.id) return d;
            if (q.user_id && d.user_id === q.user_id) return d;
        }
        return null;
    };
    Schemas.Clinic.findById = async (id) => clinics.get(String(id)) || null;
    Schemas.Clinic.findOne = async (q) => {
        for (const c of clinics.values()) {
            if (q.user_id && c.user_id === q.user_id) return c;
            if (q.clinic_name && c.clinic_name === q.clinic_name) return c;
        }
        return null;
    };
    Schemas.Notification.create = async (payload) => { notifications.push(payload); return { id: `notif-${notifications.length}`, ...payload }; };
    Schemas.Referral.checkDuplicate = async (referrerId, mobile, docId) => {
        for (const r of referrals.values()) {
            if (r.referrer_patient_id === referrerId && r.referred_patient_mobile === mobile && r.doctor_id === docId && r.status === 'Pending') {
                return r;
            }
        }
        return null;
    };
    Schemas.Referral.create = async (data) => {
        const id = `ref-${referrals.size + 1}`;
        const row = { id, created_at: new Date().toISOString(), updated_at: new Date().toISOString(), ...data };
        referrals.set(id, row);
        return row;
    };
    Schemas.Referral.findById = async (id) => referrals.get(String(id)) || null;
    Schemas.Referral.findByIdAndUpdate = async (id, patch) => {
        const cur = referrals.get(String(id));
        if (!cur) return null;
        const next = { ...cur, ...patch, updated_at: new Date().toISOString() };
        referrals.set(String(id), next);
        return next;
    };
    Schemas.Referral.find = async (query = {}) => {
        const all = [...referrals.values()];
        return all.filter((r) => {
            if (query.doctor_id) {
                if (typeof query.doctor_id === 'object' && Array.isArray(query.doctor_id.$in)) {
                    const allowed = query.doctor_id.$in.map(String);
                    if (!allowed.includes(String(r.doctor_id)) && !allowed.includes(String(r.assigned_doctor_id))) return false;
                } else if (r.doctor_id !== query.doctor_id && r.assigned_doctor_id !== query.doctor_id) {
                    return false;
                }
            }
            if (query.referrer_patient_id && r.referrer_patient_id !== query.referrer_patient_id) return false;
            return true;
        });
    };
    Schemas.Appointment.find = async (q = {}) => {
        return appointments.filter((a) => {
            if (q.dentistId && a.dentist_id !== q.dentistId) return false;
            if (q.patientId && a.patient_id !== q.patientId) return false;
            return true;
        });
    };
    Schemas.Appointment.create = async (data) => {
        apptCounter++;
        const row = { id: `appt-${apptCounter}`, ...data };
        appointments.push(row);
        return row;
    };
    Schemas.DoctorAvailability.findOne = async () => null;
    Schemas.DoctorAvailability.getSchedule = async () => ({
        workingDays: ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday'],
        startTime: '09:00 AM',
        endTime: '05:00 PM',
        slotDurationMinutes: 30,
        hasBreak: true,
        breakStartTime: '01:00 PM',
        breakEndTime: '02:00 PM',
        inPersonEnabled: true,
        inPersonDurationMinutes: 30,
        inPersonBufferMinutes: 10,
        onlineEnabled: true,
        onlineDurationMinutes: 20,
        onlineBufferMinutes: 5,
    });
    Schemas.DoctorAvailability.getBlockedSlotsForDate = async () => [];
    Schemas.AppointmentSlotLock.findActiveForDoctorAndDate = async (dentistId, dateYmd) => {
        return [...locks.values()].filter((l) => l.dentist_id === dentistId && l.date === dateYmd && l.status === 'ACTIVE');
    };
    Schemas.AppointmentSlotLock.acquire = async ({ dentistId, patientId, date, startTime, startMin, endMin, consultationType }) => {
        const conflict = [...locks.values()].find((l) => l.dentist_id === dentistId && l.date === date && l.status === 'ACTIVE' && l.start_time === startTime);
        if (conflict) return { success: false, reason: 'SLOT_LOCKED', message: 'Slot is locked.' };
        const lockId = `lock-${locks.size + 1}`;
        locks.set(lockId, { id: lockId, dentist_id: dentistId, patient_id: patientId, date, start_time: startTime, start_min: startMin, end_min: endMin, consultation_type: consultationType, status: 'ACTIVE' });
        return { success: true, lockId };
    };
    Schemas.AppointmentSlotLock.confirmBooking = async ({ patientId, dentistId, clinicId, date, timeSlot, startMin, durationMinutes, bufferMinutes, consultationType, treatment, status, qrCodeString, lockId }) => {
        const existingAppt = appointments.find((a) => a.dentist_id === dentistId && a.appointment_date === date && a.time_slot === timeSlot && a.status !== 'CANCELLED');
        if (existingAppt) return { success: false, reason: 'BOOKING_CONFLICT', message: 'Already booked.' };
        const lock = locks.get(lockId);
        if (lock) lock.status = 'CONFIRMED';
        const appt = await Schemas.Appointment.create({
            patient_id: patientId,
            dentist_id: dentistId,
            clinic_id: clinicId,
            date: `${date}T00:00:00.000Z`,
            appointment_date: date,
            time_slot: timeSlot,
            scheduled_start_min: startMin,
            duration_minutes: durationMinutes,
            buffer_minutes: bufferMinutes,
            consultation_type: consultationType,
            treatment,
            status,
            qr_code_string: qrCodeString,
        });
        return { success: true, appointment: appt };
    };
    Schemas.AppointmentSlotLock.release = async (lockId) => {
        const lock = locks.get(lockId);
        if (lock) lock.status = 'RELEASED';
        return true;
    };

    const sentWhatsAppMessages = [];
    let msgCounter = 0;
    whatsappService._internal.clearDispatchCacheForTesting();
    whatsappService._internal.setProviderTransportForTesting(async (payload) => {
        msgCounter++;
        sentWhatsAppMessages.push(payload);
        return {
            success: true,
            provider: 'meta_cloud_api',
            whatsappStatus: 'Sent', // Provider accepted -> Sent (NOT Delivered until webhook!)
            messageId: `wamid.test.${msgCounter}`,
        };
    });

    const targetDate = getNextWeekdayYmd(2);
    let createdReferralId = '';
    let patientWaMsgId = '';

    console.log('\n🧪 Running Patient Referral + Smart Slots + Atomic Accept + WhatsApp E2E Tests...\n');

    await test('1. Patient A creates referral for Patient B with preferred slot (Pending only — NO auto-confirmed appointment)', async () => {
        const req = {
            user: { id: 'pat-a', role: 'Patient' },
            headers: {},
            body: {
                referredPatientId: 'pat-b',
                referredPatientName: 'Patient B (Referred)',
                referredPatientMobile: '9000000002',
                referredPatientAge: '29',
                referredPatientGender: 'Female',
                referredPatientCity: 'Chennai',
                referredPatientPincode: '600002',
                referredPatientLocation: 'Chennai, Tamil Nadu',
                requiredSpecialist: 'Orthodontics',
                clinicalComplaint: 'Braces alignment check',
                doctorId: 'dentist-1',
                clinicId: 'clinic-1',
                preferredDate: targetDate,
                preferredTime: '10:00 AM',
                consultationMode: 'In-Person',
                whatsappConsent: true,
            },
        };
        const res = createMockRes();
        await referralController.createReferral(req, res);

        assert.strictEqual(res.statusCode, 201, `Expected 201, got ${res.statusCode}: ${JSON.stringify(res.body)}`);
        assert.strictEqual(res.body.success, true);
        assert.strictEqual(res.body.referral.referrerPatientId, 'pat-a');
        assert.strictEqual(res.body.referral.referredPatientId, 'pat-b');
        assert.notStrictEqual(res.body.referral.referrerPatientId, res.body.referral.referredPatientId);
        assert.strictEqual(res.body.referral.clinicId, 'clinic-1');
        assert.strictEqual(res.body.referral.doctorId, 'dentist-1');
        assert.strictEqual(res.body.referral.preferredAppointmentDate, targetDate);
        assert.strictEqual(res.body.referral.preferredAppointmentTime, '10:00 AM');
        assert.strictEqual(res.body.referral.consultationMode, 'In-Person');
        assert.strictEqual(res.body.referral.status, 'Pending');
        assert.ok(String(res.body.referral.displayReferralId).startsWith('REF-'), 'Unique REF-* code required');

        // CRITICAL: Must NOT auto-confirm or create an appointment on referral creation!
        assert.strictEqual(appointments.length, 0, 'Appointment must NOT be created before doctor accepts referral');

        createdReferralId = res.body.referral.id;
    });

    await test('2. WhatsApp alerts dispatched to Doctor, Clinic, Admin, and Referred Patient with truthful Sent status (not Delivered)', async () => {
        const templates = sentWhatsAppMessages.map((m) => m.templateName);
        assert.ok(templates.includes('DOCTOR_NEW_REFERRAL'), 'Doctor WhatsApp alert must be sent');
        assert.ok(templates.includes('CLINIC_NEW_REFERRAL'), 'Clinic WhatsApp alert must be sent');
        assert.ok(templates.includes('ADMIN_NEW_REFERRAL'), 'Admin WhatsApp alert must be sent');
        assert.ok(templates.includes('NEW_REFERRAL_PATIENT'), 'Referred Patient WhatsApp alert must be sent when consent granted');

        const patientMsg = sentWhatsAppMessages.find((m) => m.templateName === 'NEW_REFERRAL_PATIENT');
        assert.ok(patientMsg.message.includes('10:00 AM'), 'WhatsApp message should include preferred slot');
        assert.ok(patientMsg.message.includes('Apollo Dental Chennai'), 'WhatsApp message should include clinic name');

        // Check truthful status in Admin view: must be 'Sent', NOT 'Delivered'
        const adminReq = { user: { id: 'admin-u1', role: 'Admin' }, query: {}, headers: {} };
        const adminRes = createMockRes();
        await referralController.getAllReferralsAdmin(adminReq, adminRes);
        assert.strictEqual(adminRes.statusCode, 200);
        const refInAdmin = adminRes.body.referrals.find((r) => r.id === createdReferralId);
        assert.ok(refInAdmin, 'Referral must appear in Admin Referral Management');
        assert.strictEqual(refInAdmin.whatsappStatus, 'Sent');
        assert.strictEqual(refInAdmin.whatsappDeliveryConfirmed, false);
        assert.ok(refInAdmin.whatsappDeliverySummary.doctor, 'Admin summary tracks doctor WhatsApp');
        assert.ok(refInAdmin.whatsappDeliverySummary.clinic, 'Admin summary tracks clinic WhatsApp');
        assert.ok(refInAdmin.whatsappDeliverySummary.admin, 'Admin summary tracks admin WhatsApp');
        assert.ok(refInAdmin.whatsappDeliverySummary.patient, 'Admin summary tracks patient WhatsApp');
        patientWaMsgId = refInAdmin.whatsappMessageId;
        assert.ok(patientWaMsgId.startsWith('wamid.test.'));
    });

    await test('3. WhatsApp webhook transitions status to Delivered ONLY on genuine provider confirmation', async () => {
        const hookReq = {
            body: {
                entry: [{
                    changes: [{
                        value: {
                            statuses: [{ id: patientWaMsgId, status: 'delivered' }],
                        },
                    }],
                }],
            },
        };
        const hookRes = createMockRes();
        await referralController.handleWhatsAppWebhook(hookReq, hookRes);
        assert.strictEqual(hookRes.statusCode, 200);

        const adminReq = { user: { id: 'admin-u1', role: 'Admin' }, query: {}, headers: {} };
        const adminRes = createMockRes();
        await referralController.getAllReferralsAdmin(adminReq, adminRes);
        const updated = adminRes.body.referrals.find((r) => r.id === createdReferralId);
        assert.strictEqual(updated.whatsappStatus, 'Delivered');
        assert.strictEqual(updated.whatsappDeliveryConfirmed, true);
    });

    await test('4. Receiving Doctor sees incoming referral with preferred slot and accepts it (atomically confirms appointment)', async () => {
        const docListReq = { user: { id: 'doc-u1', role: 'Dentist' }, query: {}, headers: {} };
        const docListRes = createMockRes();
        await referralController.getDoctorReferrals(docListReq, docListRes);
        assert.strictEqual(docListRes.statusCode, 200);
        const incoming = docListRes.body.referrals.find((r) => r.id === createdReferralId);
        assert.ok(incoming, 'Receiving doctor must see incoming referral');
        assert.strictEqual(incoming.preferredAppointmentTime, '10:00 AM');

        const acceptReq = {
            user: { id: 'doc-u1', role: 'Dentist' },
            params: { referralId: createdReferralId },
            body: {},
            headers: {},
        };
        const acceptRes = createMockRes();
        await referralController.acceptReferral(acceptReq, acceptRes);
        assert.strictEqual(acceptRes.statusCode, 200, `Accept failed: ${JSON.stringify(acceptRes.body)}`);
        assert.strictEqual(acceptRes.body.referral.status, 'Accepted');
        assert.ok(acceptRes.body.appointment && acceptRes.body.appointment.id, 'Confirmed appointment must be created on accept');
        assert.strictEqual(acceptRes.body.appointment.time_slot, '10:00 AM');
        assert.strictEqual(acceptRes.body.appointment.appointment_date, targetDate);
        assert.strictEqual(acceptRes.body.appointment.status, 'CONFIRMED');
        assert.strictEqual(appointments.length, 1);
    });

    await test('5. Creating another referral for the already-booked slot is blocked (409 conflict — prevents double booking)', async () => {
        const req = {
            user: { id: 'pat-a', role: 'Patient' },
            headers: {},
            body: {
                referredPatientId: 'pat-c',
                referredPatientName: 'Patient C (Other)',
                referredPatientMobile: '9000000003',
                referredPatientAge: '34',
                referredPatientGender: 'Male',
                referredPatientCity: 'Chennai',
                referredPatientPincode: '600003',
                referredPatientLocation: 'Chennai, Tamil Nadu',
                requiredSpecialist: 'Orthodontics',
                clinicalComplaint: 'Routine checkup',
                doctorId: 'dentist-1',
                clinicId: 'clinic-1',
                preferredDate: targetDate,
                preferredTime: '10:00 AM', // Already booked by accepted referral!
                consultationMode: 'In-Person',
                whatsappConsent: false,
            },
        };
        const res = createMockRes();
        await referralController.createReferral(req, res);
        assert.strictEqual(res.statusCode, 409, `Expected 409 conflict for booked slot, got ${res.statusCode}`);
        assert.strictEqual(res.body.conflict, true);
    });

    await test('6. WhatsApp consent opt-out skips patient message, and Rejection records reason + Completed lifecycle works', async () => {
        const beforeCount = sentWhatsAppMessages.length;
        const req = {
            user: { id: 'pat-a', role: 'Patient' },
            headers: {},
            body: {
                referredPatientId: 'pat-c',
                referredPatientName: 'Patient C (Other)',
                referredPatientMobile: '9000000003',
                referredPatientAge: '34',
                referredPatientGender: 'Male',
                referredPatientCity: 'Chennai',
                referredPatientPincode: '600003',
                referredPatientLocation: 'Chennai, Tamil Nadu',
                requiredSpecialist: 'Orthodontics',
                clinicalComplaint: 'Follow-up consultation',
                doctorId: 'dentist-1',
                clinicId: 'clinic-1',
                preferredDate: targetDate,
                preferredTime: '11:30 AM', // Available slot
                consultationMode: 'In-Person',
                whatsappConsent: false, // Opted out!
            },
        };
        const res = createMockRes();
        await referralController.createReferral(req, res);
        assert.strictEqual(res.statusCode, 201);
        assert.strictEqual(res.body.whatsappNotification.whatsappStatus, 'ConsentNotGranted');
        const newlySentPatientMsgs = sentWhatsAppMessages.slice(beforeCount).filter((m) => m.templateName === 'NEW_REFERRAL_PATIENT');
        assert.strictEqual(newlySentPatientMsgs.length, 0, 'Patient WhatsApp must be skipped when consent is false');

        const secondRefId = res.body.referral.id;
        // Reject with explicit reason
        const rejectReq = {
            user: { id: 'doc-u1', role: 'Dentist' },
            params: { referralId: secondRefId },
            body: { rejectionReason: 'Doctor attending surgical camp' },
            headers: {},
        };
        const rejectRes = createMockRes();
        await referralController.rejectReferral(rejectReq, rejectRes);
        assert.strictEqual(rejectRes.statusCode, 200);
        assert.strictEqual(rejectRes.body.referral.status, 'Rejected');
        assert.strictEqual(rejectRes.body.referral.rejectionReason, 'Doctor attending surgical camp');

        // Mark first referral Completed
        const completeReq = {
            user: { id: 'doc-u1', role: 'Dentist' },
            params: { referralId: createdReferralId },
            body: { status: 'Completed' },
            headers: {},
        };
        const completeRes = createMockRes();
        await referralController.updateReferralStatus(completeReq, completeRes);
        assert.strictEqual(completeRes.statusCode, 200);
        assert.strictEqual(completeRes.body.referral.status, 'Completed');
    });

    // Restore originals
    Schemas.User.findById = originals.UserFindById;
    Schemas.User.findOne = originals.UserFindOne;
    Schemas.User.find = originals.UserFind;
    Schemas.Dentist.findById = originals.DentistFindById;
    Schemas.Dentist.findOne = originals.DentistFindOne;
    Schemas.Clinic.findById = originals.ClinicFindById;
    Schemas.Clinic.findOne = originals.ClinicFindOne;
    Schemas.Referral.create = originals.ReferralCreate;
    Schemas.Referral.findById = originals.ReferralFindById;
    Schemas.Referral.findByIdAndUpdate = originals.ReferralFindByIdAndUpdate;
    Schemas.Referral.find = originals.ReferralFind;
    Schemas.Referral.checkDuplicate = originals.ReferralCheckDuplicate;
    Schemas.Notification.create = originals.NotificationCreate;
    Schemas.Appointment.find = originals.AppointmentFind;
    Schemas.Appointment.create = originals.AppointmentCreate;
    Schemas.DoctorAvailability.findOne = originals.AvailFindOne;
    Schemas.DoctorAvailability.getSchedule = originals.AvailGetSchedule;
    Schemas.DoctorAvailability.getBlockedSlotsForDate = originals.AvailGetBlockedSlots;
    Schemas.AppointmentSlotLock.findActiveForDoctorAndDate = originals.LockFindActive;
    Schemas.AppointmentSlotLock.acquire = originals.LockAcquire;
    Schemas.AppointmentSlotLock.confirmBooking = originals.LockConfirm;
    Schemas.AppointmentSlotLock.release = originals.LockRelease;
    whatsappService._internal.setProviderTransportForTesting(null);

    console.log(`\nResult: ${passed}/${passed + failed} passed`);
    if (failed > 0) process.exit(1);
}

runTests().catch((e) => {
    console.error(e);
    process.exit(1);
});
