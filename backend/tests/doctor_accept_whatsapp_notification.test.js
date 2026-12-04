/**
 * E2E Backend Tests: Doctor Accepts Referral -> Appointment Confirmed ->
 * Doctor Reviews & Triggers Backend WhatsApp Message -> Duplicate Prevention ->
 * Truthful Provider Delivery Confirmation -> Admin Notification & Appointment Tracking.
 *
 * Run: node tests/doctor_accept_whatsapp_notification.test.js
 */

process.env.NODE_ENV = 'test';
process.env.OTP_DELIVERY_MODE = 'disabled';

const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const whatsappService = require('../src/services/whatsappService');
const referralController = require('../src/controllers/referralController');

function createMockRes() {
    return {
        statusCode: 200,
        body: null,
        headers: {},
        set(k, v) { this.headers[k] = v; return this; },
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
    };
}

function getNextWeekdayYmd(offsetDays = 3) {
    const d = new Date();
    d.setDate(d.getDate() + offsetDays);
    while (d.getDay() === 0 || d.getDay() === 6) d.setDate(d.getDate() + 1);
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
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

    const users = new Map([
        ['pat-referrer', { id: 'pat-referrer', name: 'Referring Patient A', role: 'Patient', phone: '9000000001', city: 'Chennai', state: 'Tamil Nadu', pincode: '600001' }],
        ['pat-referred', { id: 'pat-referred', name: 'Referred Patient B', role: 'Patient', phone: '9000000002', city: 'Chennai', state: 'Tamil Nadu', pincode: '600002' }],
        ['doc-u1', { id: 'doc-u1', name: 'Dr. Kavya Rao', role: 'Dentist', phone: '9888800001', city: 'Chennai', state: 'Tamil Nadu', pincode: '600006' }],
        ['admin-u1', { id: 'admin-u1', name: 'Platform Admin', role: 'Admin', phone: '9900112233' }],
    ]);
    const clinics = new Map([
        ['clinic-1', {
            id: 'clinic-1',
            clinic_name: 'Apollo Dental Chennai',
            clinic_address: '42 Greams Road, Thousand Lights',
            city: 'Chennai',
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

    const targetDate = getNextWeekdayYmd(3);
    const referrals = new Map([
        ['ref-acc-1', {
            id: 'ref-acc-1',
            referral_code: 'REF-20261204-ACC001',
            referrer_patient_id: 'pat-referrer',
            referrer_id: 'pat-referrer',
            referred_patient_id: 'pat-referred',
            referred_user_id: 'pat-referred',
            referred_patient_name: 'Referred Patient B',
            referred_patient_mobile: '9000000002',
            referred_patient_city: 'Chennai',
            referred_patient_pincode: '600002',
            required_specialist: 'Orthodontics',
            clinical_complaint: `Braces review | Preferred Slot: ${targetDate} @ 10:30 AM (In-Person)`,
            doctor_id: 'dentist-1',
            assigned_doctor_id: 'dentist-1',
            clinic_id: 'clinic-1',
            doctor_name: 'Dr. Kavya Rao',
            doctor_clinic_name: 'Apollo Dental Chennai',
            status: 'Pending',
            whatsapp_status: 'NotSent',
            created_at: new Date().toISOString(),
            updated_at: new Date().toISOString(),
        }],
    ]);
    const appointments = new Map();
    const locks = new Map();
    let apptSeq = 0;

    // Save originals
    const originals = {
        UserFindById: Schemas.User.findById,
        UserFindOne: Schemas.User.findOne,
        UserFind: Schemas.User.find,
        DentistFindById: Schemas.Dentist.findById,
        DentistFindOne: Schemas.Dentist.findOne,
        ClinicFindById: Schemas.Clinic.findById,
        ClinicFindOne: Schemas.Clinic.findOne,
        ReferralFindById: Schemas.Referral.findById,
        ReferralFindByIdAndUpdate: Schemas.Referral.findByIdAndUpdate,
        ReferralFind: Schemas.Referral.find,
        NotificationCreate: Schemas.Notification.create,
        AppointmentFind: Schemas.Appointment.find,
        AppointmentFindById: Schemas.Appointment.findById,
        AppointmentCreate: Schemas.Appointment.create,
        AvailFindOne: Schemas.DoctorAvailability.findOne,
        AvailGetSchedule: Schemas.DoctorAvailability.getSchedule,
        AvailGetBlockedSlots: Schemas.DoctorAvailability.getBlockedSlotsForDate,
        LockFindActive: Schemas.AppointmentSlotLock.findActiveForDoctorAndDate,
        LockAcquire: Schemas.AppointmentSlotLock.acquire,
        LockConfirm: Schemas.AppointmentSlotLock.confirmBooking,
        LockRelease: Schemas.AppointmentSlotLock.release,
    };

    Schemas.User.findById = async (id) => users.get(String(id)) || null;
    Schemas.User.findOne = async () => null;
    Schemas.User.find = async () => [...users.values()];
    Schemas.Dentist.findById = async (id) => dentists.get(String(id)) || null;
    Schemas.Dentist.findOne = async (q) => {
        for (const d of dentists.values()) {
            if (q.id && d.id === q.id) return d;
            if (q.user_id && d.user_id === q.user_id) return d;
        }
        return null;
    };
    Schemas.Clinic.findById = async (id) => clinics.get(String(id)) || null;
    Schemas.Clinic.findOne = async () => null;
    Schemas.Referral.findById = async (id) => referrals.get(String(id)) || null;
    Schemas.Referral.findByIdAndUpdate = async (id, patch) => {
        const cur = referrals.get(String(id));
        if (!cur) return null;
        const next = { ...cur, ...patch, updated_at: new Date().toISOString() };
        referrals.set(String(id), next);
        return next;
    };
    Schemas.Referral.find = async () => [...referrals.values()];
    Schemas.Notification.create = async (p) => ({ id: 'n-1', ...p });
    Schemas.Appointment.find = async () => [...appointments.values()];
    Schemas.Appointment.findById = async (id) => appointments.get(String(id)) || null;
    Schemas.Appointment.create = async (data) => {
        apptSeq++;
        const row = { id: `APPT-CONF-${apptSeq}`, ...data };
        appointments.set(row.id, row);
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
    Schemas.AppointmentSlotLock.findActiveForDoctorAndDate = async () => [];
    Schemas.AppointmentSlotLock.acquire = async ({ dentistId, patientId, date, startTime }) => {
        const lockId = `lock-${locks.size + 1}`;
        locks.set(lockId, { id: lockId, dentistId, patientId, date, startTime, status: 'ACTIVE' });
        return { success: true, lockId };
    };
    Schemas.AppointmentSlotLock.confirmBooking = async ({ patientId, dentistId, clinicId, date, timeSlot, consultationType, treatment, status }) => {
        const appt = await Schemas.Appointment.create({
            patient_id: patientId,
            dentist_id: dentistId,
            clinic_id: clinicId,
            appointment_date: date,
            time_slot: timeSlot,
            consultation_type: consultationType,
            treatment,
            status,
        });
        return { success: true, appointment: appt };
    };
    Schemas.AppointmentSlotLock.release = async () => true;

    const sentCalls = [];
    let msgIdSeq = 0;
    whatsappService._internal.clearDispatchCacheForTesting();
    whatsappService._internal.setProviderTransportForTesting(async (payload) => {
        msgIdSeq++;
        sentCalls.push(payload);
        return {
            success: true,
            provider: 'meta_cloud_api',
            whatsappStatus: 'Sent',
            messageId: `wamid.acc.${msgIdSeq}`,
        };
    });

    console.log('\n🧪 Running Doctor Accept -> WhatsApp Notification -> Admin Tracking Tests...\n');

    await test('1. Sending accepted-referral WhatsApp BEFORE doctor accepts is blocked (400)', async () => {
        const req = {
            user: { id: 'doc-u1', role: 'Dentist' },
            params: { referralId: 'ref-acc-1' },
            body: { messageType: 'accepted', whatsappConsent: true },
            headers: {},
        };
        const res = createMockRes();
        await referralController.notifyWhatsApp(req, res);
        assert.strictEqual(res.statusCode, 400);
        assert.strictEqual(res.body.code, 'REFERRAL_NOT_ACCEPTED');
        assert.strictEqual(sentCalls.length, 0);
    });

    let confirmedApptId = '';
    await test('2. Doctor accepts referral -> confirms appointment, keeps statuses separate, does NOT auto-send WhatsApp', async () => {
        const req = {
            user: { id: 'doc-u1', role: 'Dentist' },
            params: { referralId: 'ref-acc-1' },
            body: {},
            headers: {},
        };
        const res = createMockRes();
        await referralController.acceptReferral(req, res);
        assert.strictEqual(res.statusCode, 200);
        assert.strictEqual(res.body.referral.status, 'Accepted');
        assert.strictEqual(res.body.referral.appointmentStatus, 'CONFIRMED');
        assert.strictEqual(res.body.referral.acceptedByDoctorName, 'Dr. Kavya Rao');
        assert.strictEqual(res.body.referral.whatsappStatus, 'Pending');
        assert.strictEqual(res.body.whatsappNotification.readyForDoctorDispatch, true);
        assert.strictEqual(sentCalls.length, 0, 'Must NOT auto-send WhatsApp without explicit doctor dispatch/consent');

        confirmedApptId = res.body.appointment.id;
        const preview = res.body.referral.acceptedWhatsAppPreview;
        assert.ok(preview.includes('Hello Referred Patient B,'));
        assert.ok(preview.includes('Dr. Kavya Rao'));
        assert.ok(preview.includes('Apollo Dental Chennai'));
        assert.ok(preview.includes('42 Greams Road, Thousand Lights'));
        assert.ok(preview.includes(targetDate));
        assert.ok(preview.includes('10:30 AM'));
        assert.ok(preview.includes('Consultation: In-Person'));
        assert.ok(preview.includes(`Appointment Reference: ${confirmedApptId}`));
        assert.ok(preview.includes('https://www.google.com/maps/search/'));
    });

    let sentMessageId = '';
    await test('3. Doctor sends WhatsApp via backend -> targets REFERRED patient mobile only, truthful Sent status', async () => {
        const req = {
            user: { id: 'doc-u1', role: 'Dentist' },
            params: { referralId: 'ref-acc-1' },
            body: { messageType: 'accepted', whatsappConsent: true },
            headers: {},
        };
        const res = createMockRes();
        await referralController.notifyWhatsApp(req, res);
        assert.strictEqual(res.statusCode, 200);
        assert.strictEqual(res.body.success, true);
        assert.strictEqual(sentCalls.length, 1);
        assert.strictEqual(sentCalls[0].recipient, '+919000000002', 'Must target REFERRED patient mobile, never referrer');
        assert.notStrictEqual(sentCalls[0].recipient, '+919000000001');
        assert.strictEqual(res.body.whatsappNotification.whatsappStatus, 'Sent');
        assert.strictEqual(res.body.whatsappNotification.deliveryConfirmed, false);
        assert.strictEqual(res.body.referral.whatsappStatus, 'Sent');
        assert.ok(res.body.referral.whatsappSentAt, 'Notification timestamp must be recorded');
        sentMessageId = res.body.whatsappNotification.messageId;
    });

    await test('4. Repeated click on Send WhatsApp is deduplicated (zero duplicate sends)', async () => {
        const req = {
            user: { id: 'doc-u1', role: 'Dentist' },
            params: { referralId: 'ref-acc-1' },
            body: { messageType: 'accepted', whatsappConsent: true },
            headers: {},
        };
        const res = createMockRes();
        await referralController.notifyWhatsApp(req, res);
        assert.strictEqual(res.statusCode, 200);
        assert.strictEqual(res.body.deduplicated, true);
        assert.strictEqual(res.body.alreadySent, true);
        assert.strictEqual(sentCalls.length, 1, 'Provider transport must NOT be called twice');
    });

    await test('5. Provider webhook confirms Delivered -> Admin sees acceptedBy, appointment details, status & timestamp', async () => {
        const hookReq = {
            body: {
                entry: [{
                    changes: [{
                        value: {
                            statuses: [{ id: sentMessageId, status: 'delivered' }],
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
        assert.strictEqual(adminRes.statusCode, 200);
        const ref = adminRes.body.referrals.find((r) => r.id === 'ref-acc-1');
        assert.ok(ref);
        assert.strictEqual(ref.status, 'Accepted');
        assert.strictEqual(ref.appointmentStatus, 'CONFIRMED');
        assert.strictEqual(ref.acceptedByDoctorName, 'Dr. Kavya Rao');
        assert.strictEqual(ref.appointmentId, confirmedApptId);
        assert.strictEqual(ref.appointmentDate, targetDate);
        assert.strictEqual(ref.appointmentTime, '10:30 AM');
        assert.strictEqual(ref.patientNotificationStatus, 'Delivered');
        assert.strictEqual(ref.whatsappStatus, 'Delivered');
        assert.strictEqual(ref.whatsappDeliveryConfirmed, true);
        assert.strictEqual(ref.whatsappDeliveryMethod, 'whatsapp_business_api');
        assert.ok(ref.whatsappApiResponse.includes('delivered'), 'Admin must see provider webhook API response');
        assert.strictEqual(ref.whatsappRecipient, '9000000002');
        assert.ok(ref.whatsappSentAt);
    });

    await test('6. Phone & country code validation rejects invalid numbers and accepts valid E.164 / 10-digit Indian numbers', async () => {
        const valid10 = whatsappService.validateAndFormatWhatsAppPhone('9876543210');
        assert.strictEqual(valid10.valid, true);
        assert.strictEqual(valid10.formatted, '919876543210');
        assert.strictEqual(valid10.e164, '+919876543210');

        const validIntl = whatsappService.validateAndFormatWhatsAppPhone('+1 415 555 2671');
        assert.strictEqual(validIntl.valid, true);
        assert.strictEqual(validIntl.formatted, '14155552671');

        const invalidShort = whatsappService.validateAndFormatWhatsAppPhone('12345');
        assert.strictEqual(invalidShort.valid, false);

        referrals.set('ref-bad-phone', {
            ...referrals.get('ref-acc-1'),
            id: 'ref-bad-phone',
            status: 'Accepted',
            referred_patient_id: null,
            referred_user_id: null,
            referred_patient_mobile: '12345',
            whatsapp_status: 'Pending',
        });
        const req = {
            user: { id: 'doc-u1', role: 'Dentist' },
            params: { referralId: 'ref-bad-phone' },
            body: { messageType: 'accepted', whatsappConsent: true },
            headers: {},
        };
        const res = createMockRes();
        await referralController.notifyWhatsApp(req, res);
        assert.strictEqual(res.statusCode, 400);
        assert.strictEqual(res.body.code, 'INVALID_PATIENT_PHONE');
    });

    await test('7. Manual WhatsApp fallback opens wa.me with referred patient phone and is strictly separated from API delivery', async () => {
        referrals.set('ref-manual-1', {
            ...referrals.get('ref-acc-1'),
            id: 'ref-manual-1',
            referral_code: 'REF-20261204-MAN01',
            status: 'Accepted',
            appointment_id: 'APPT-MAN-1',
            whatsapp_status: 'NotConfigured',
        });
        const req = {
            user: { id: 'doc-u1', role: 'Dentist' },
            params: { referralId: 'ref-manual-1' },
            body: { messageType: 'accepted', deliveryMode: 'manual_fallback', whatsappConsent: true },
            headers: {},
        };
        const res = createMockRes();
        await referralController.notifyWhatsApp(req, res);
        assert.strictEqual(res.statusCode, 200);
        assert.strictEqual(res.body.manualFallback, true);
        assert.strictEqual(res.body.deliveryMethod, 'manual_whatsapp_link');
        assert.strictEqual(res.body.whatsappNotification.whatsappStatus, 'ManualShareOpened');
        assert.strictEqual(res.body.whatsappNotification.deliveryConfirmed, false);
        assert.ok(res.body.waMeUrl.startsWith('https://wa.me/919000000002?text='));
        assert.strictEqual(res.body.referral.whatsappStatus, 'ManualShareOpened');
        assert.strictEqual(res.body.referral.whatsappDeliveryMethod, 'manual_whatsapp_link');
    });

    await test('8. API failure tracks Failed status, failureReason, API response & waMeUrl fallback in Admin view', async () => {
        whatsappService._internal.setProviderTransportForTesting(async () => ({
            success: false,
            retryable: false,
            apiStatusCode: 400,
            error: 'Template gs_health_referral_accepted not approved yet [code 132001]',
        }));
        referrals.set('ref-fail-1', {
            ...referrals.get('ref-acc-1'),
            id: 'ref-fail-1',
            referral_code: 'REF-20261204-FAIL01',
            status: 'Accepted',
            appointment_id: 'APPT-FAIL-1',
            whatsapp_status: 'Pending',
        });
        const req = {
            user: { id: 'doc-u1', role: 'Dentist' },
            params: { referralId: 'ref-fail-1' },
            body: { messageType: 'accepted', whatsappConsent: true },
            headers: {},
        };
        const res = createMockRes();
        await referralController.notifyWhatsApp(req, res);
        assert.strictEqual(res.statusCode, 200);
        assert.strictEqual(res.body.success, false);
        assert.strictEqual(res.body.whatsappNotification.whatsappStatus, 'Failed');
        assert.ok(res.body.whatsappNotification.failureReason.includes('132001'));
        assert.ok(res.body.waMeUrl.startsWith('https://wa.me/919000000002?text='));

        const adminReq = { user: { id: 'admin-u1', role: 'Admin' }, query: {}, headers: {} };
        const adminRes = createMockRes();
        await referralController.getAllReferralsAdmin(adminReq, adminRes);
        const failRef = adminRes.body.referrals.find((r) => r.id === 'ref-fail-1');
        assert.ok(failRef);
        assert.strictEqual(failRef.whatsappStatus, 'Failed');
        assert.ok(failRef.whatsappFailureReason.includes('132001'));
        assert.ok(failRef.whatsappApiResponse.includes('132001'));
        assert.strictEqual(failRef.appointmentId, 'APPT-FAIL-1');
        assert.strictEqual(failRef.displayReferralId, 'REF-20261204-FAIL01');
    });

    await test('9. Config status endpoint never leaks credentials and staging allowlist blocks unauthorized numbers', async () => {
        const prevToken = process.env.WHATSAPP_API_TOKEN;
        const prevPhoneId = process.env.WHATSAPP_PHONE_NUMBER_ID;
        const prevAllow = process.env.WHATSAPP_TEST_ALLOWLIST;
        const prevAllowLive = process.env.WHATSAPP_ALLOW_LIVE_IN_STAGING;
        try {
            process.env.WHATSAPP_API_TOKEN = 'SUPER_SECRET_TOKEN_DO_NOT_LEAK';
            process.env.WHATSAPP_PHONE_NUMBER_ID = '999888777666';
            process.env.WHATSAPP_ALLOW_LIVE_IN_STAGING = 'true';
            process.env.WHATSAPP_TEST_ALLOWLIST = '919999999999';

            const statusRes = createMockRes();
            referralController.getWhatsAppConfigStatus({}, statusRes);
            assert.strictEqual(statusRes.statusCode, 200);
            const serialized = JSON.stringify(statusRes.body);
            assert.ok(!serialized.includes('SUPER_SECRET_TOKEN_DO_NOT_LEAK'), 'Must NEVER expose API token');
            assert.ok(!serialized.includes('999888777666'), 'Must NEVER expose Phone Number ID');
            assert.strictEqual(statusRes.body.configured, true);
            assert.strictEqual(statusRes.body.readyForDirectSend, true);

            whatsappService._internal.setProviderTransportForTesting(null);
            const blocked = await whatsappService.dispatchWhatsApp({
                to: '9000000002',
                message: 'Staging test message',
                templateName: 'TEST_ALLOWLIST',
            });
            assert.strictEqual(blocked.success, false);
            assert.strictEqual(blocked.whatsappStatus, 'BlockedByTestAllowlist');
        } finally {
            if (prevToken === undefined) delete process.env.WHATSAPP_API_TOKEN; else process.env.WHATSAPP_API_TOKEN = prevToken;
            if (prevPhoneId === undefined) delete process.env.WHATSAPP_PHONE_NUMBER_ID; else process.env.WHATSAPP_PHONE_NUMBER_ID = prevPhoneId;
            if (prevAllow === undefined) delete process.env.WHATSAPP_TEST_ALLOWLIST; else process.env.WHATSAPP_TEST_ALLOWLIST = prevAllow;
            if (prevAllowLive === undefined) delete process.env.WHATSAPP_ALLOW_LIVE_IN_STAGING; else process.env.WHATSAPP_ALLOW_LIVE_IN_STAGING = prevAllowLive;
        }
    });

    // Restore originals
    Schemas.User.findById = originals.UserFindById;
    Schemas.User.findOne = originals.UserFindOne;
    Schemas.User.find = originals.UserFind;
    Schemas.Dentist.findById = originals.DentistFindById;
    Schemas.Dentist.findOne = originals.DentistFindOne;
    Schemas.Clinic.findById = originals.ClinicFindById;
    Schemas.Clinic.findOne = originals.ClinicFindOne;
    Schemas.Referral.findById = originals.ReferralFindById;
    Schemas.Referral.findByIdAndUpdate = originals.ReferralFindByIdAndUpdate;
    Schemas.Referral.find = originals.ReferralFind;
    Schemas.Notification.create = originals.NotificationCreate;
    Schemas.Appointment.find = originals.AppointmentFind;
    Schemas.Appointment.findById = originals.AppointmentFindById;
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
