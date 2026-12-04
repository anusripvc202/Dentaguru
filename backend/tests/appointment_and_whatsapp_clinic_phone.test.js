/**
 * Backend Tests: Clinic Contact Number Visibility in Appointments & WhatsApp Details
 * with Strict Doctor Personal-Number Privacy Enforcement.
 *
 * Run: node tests/appointment_and_whatsapp_clinic_phone.test.js
 */

process.env.NODE_ENV = 'test';
process.env.OTP_DELIVERY_MODE = 'disabled';

const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const appointmentController = require('../src/controllers/appointmentController');
const whatsappService = require('../src/services/whatsappService');
const privacyHelper = require('../src/utils/doctorContactPrivacyHelper');

function createMockRes() {
    return {
        statusCode: 200,
        body: null,
        headers: {},
        set(k, v) { this.headers[String(k).toLowerCase()] = v; return this; },
        status(code) { this.statusCode = code; return this; },
        json(payload) { this.body = payload; return this; },
    };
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

    const origApptFind = Schemas.Appointment.find;
    const origReferralFind = Schemas.Referral.find;
    const origUserFindById = Schemas.User.findById;
    const origClinicFindById = Schemas.Clinic.findById;
    const origDentistFindById = Schemas.Dentist.findById;
    const origDentistFindOne = Schemas.Dentist.findOne;

    const users = new Map([
        ['pat-1', { id: 'pat-1', name: 'Ravi Kumar', role: 'Patient', phone: '9000011111' }],
        ['doc-jai-user', {
            id: 'doc-jai-user',
            name: 'Dr. jai',
            role: 'DOCTOR',
            phone: '8985732911', // Private personal/login number
            device_token: JSON.stringify({
                doctorContacts: privacyHelper.buildStoredDoctorContactsObject({
                    personalPhone: '8985732911',
                    personalPhoneCountryCode: '+91',
                    clinicPhone: '8985732912',
                    clinicPhoneCountryCode: '+91',
                    useSameContactNumber: false,
                }),
            }),
        }],
        ['clinic-devis-user', {
            id: 'clinic-devis-user',
            name: 'Devis Clinic',
            role: 'Clinic',
            phone: '8985732915', // Standalone Clinic public number
        }],
        ['doc-devis-user', {
            id: 'doc-devis-user',
            name: 'Dr. Sita Devi',
            role: 'DOCTOR',
            phone: '9111122222', // Private doctor phone
            device_token: JSON.stringify({ clinicName: 'Devis Clinic' }),
        }],
        ['doc-legacy-user', {
            id: 'doc-legacy-user',
            name: 'Dr. Legacy Only',
            role: 'DOCTOR',
            phone: '9777766666', // Private legacy login phone — MUST NEVER leak!
            device_token: JSON.stringify({ clinicName: 'Legacy Solo Clinic' }),
        }],
    ]);

    const mockAppointments = [
        // 1. Individual Doctor with explicit dual numbers (personal 8985732911, clinic 8985732912)
        {
            id: 'appt-doc-dual',
            patient_id: 'pat-1',
            dentist_id: 'dent-jai',
            clinic_id: null,
            date: '2026-12-10',
            time_slot: '10:30 AM',
            treatment: 'Cardiology Consultation',
            status: 'CONFIRMED',
            patient: users.get('pat-1'),
            dentist: {
                id: 'dent-jai',
                user_id: 'doc-jai-user',
                speciality: 'Cardiology',
                users: users.get('doc-jai-user'),
                clinics: {
                    id: 'clinic-jai-solo',
                    user_id: 'doc-jai-user',
                    clinic_name: 'Jai Heart Care',
                    location: 'Hyderabad',
                    users: users.get('doc-jai-user'),
                },
            },
            clinic: null,
        },
        // 2. Standalone Clinic account (Devis Clinic — phone on Clinic-role users row)
        {
            id: 'appt-standalone-clinic',
            patient_id: 'pat-1',
            dentist_id: 'dent-devis',
            clinic_id: 'clinic-devis',
            date: '2026-12-11',
            time_slot: '11:00 AM',
            treatment: 'Dental Checkup',
            status: 'CONFIRMED',
            patient: users.get('pat-1'),
            dentist: {
                id: 'dent-devis',
                user_id: 'doc-devis-user',
                clinic_id: 'clinic-devis',
                speciality: 'Dentistry',
                users: users.get('doc-devis-user'),
                clinics: {
                    id: 'clinic-devis',
                    user_id: 'clinic-devis-user',
                    clinic_name: 'Devis Clinic',
                    location: 'Guntur',
                    phone: '',
                    users: users.get('clinic-devis-user'),
                },
            },
            clinic: {
                id: 'clinic-devis',
                user_id: 'clinic-devis-user',
                clinic_name: 'Devis Clinic',
                location: 'Guntur',
                phone: '',
                users: users.get('clinic-devis-user'),
            },
        },
        // 3. Clinic with explicit clinics.phone
        {
            id: 'appt-explicit-clinic-phone',
            patient_id: 'pat-1',
            dentist_id: 'dent-devis',
            clinic_id: 'clinic-apollo',
            date: '2026-12-12',
            time_slot: '02:00 PM',
            treatment: 'Implants',
            status: 'PENDING',
            patient: users.get('pat-1'),
            dentist: {
                id: 'dent-devis',
                user_id: 'doc-devis-user',
                clinic_id: 'clinic-apollo',
                speciality: 'Dentistry',
                users: users.get('doc-devis-user'),
            },
            clinic: {
                id: 'clinic-apollo',
                clinic_name: 'Apollo Dental',
                location: 'Chennai',
                phone: '9888800002',
            },
        },
        // 4. Legacy doctor with ONLY private users.phone — MUST return empty clinic phone, NEVER personal!
        {
            id: 'appt-legacy-no-clinic-phone',
            patient_id: 'pat-1',
            dentist_id: 'dent-legacy',
            clinic_id: 'clinic-legacy',
            date: '2026-12-13',
            time_slot: '04:00 PM',
            treatment: 'General Checkup',
            status: 'CONFIRMED',
            patient: users.get('pat-1'),
            dentist: {
                id: 'dent-legacy',
                user_id: 'doc-legacy-user',
                clinic_id: 'clinic-legacy',
                speciality: 'General',
                users: users.get('doc-legacy-user'),
                clinics: {
                    id: 'clinic-legacy',
                    user_id: 'doc-legacy-user',
                    clinic_name: 'Legacy Solo Clinic',
                    location: 'Vijayawada',
                    phone: '',
                    users: users.get('doc-legacy-user'),
                },
            },
            clinic: {
                id: 'clinic-legacy',
                user_id: 'doc-legacy-user',
                clinic_name: 'Legacy Solo Clinic',
                location: 'Vijayawada',
                phone: '',
                users: users.get('doc-legacy-user'),
            },
        },
    ];

    Schemas.Appointment.find = async () => mockAppointments;
    Schemas.Referral.find = async () => [];
    Schemas.User.findById = async (id) => users.get(String(id)) || null;
    Schemas.Clinic.findById = async () => null;
    Schemas.Dentist.findById = async () => null;
    Schemas.Dentist.findOne = async () => null;

    console.log('\n🧪 Running Appointment & WhatsApp Clinic Contact Visibility Tests...\n');

    try {
        await test('GET /appointments exposes public clinic phone for dual-number doctor & standalone clinics, NEVER leaks doctor personal phone', async () => {
            const res = createMockRes();
            await appointmentController.getAppointments(
                { user: { id: 'pat-1', role: 'Patient' }, query: { patientId: 'pat-1' } },
                res
            );
            assert.strictEqual(res.statusCode, 200);
            assert.strictEqual(res.body.success, true);
            const list = res.body.appointments;
            assert.strictEqual(list.length, 4);

            // 1. Dual-number doctor -> +91 8985732912 visible, 8985732911 NEVER leaked
            const apptDual = list.find((a) => a.id === 'appt-doc-dual');
            assert.strictEqual(apptDual.clinic_phone, '+91 8985732912');
            assert.strictEqual(apptDual.clinicPhoneFormatted, '+91 8985732912');
            assert.strictEqual(apptDual.clinic.phone, '+91 8985732912');
            assert.strictEqual(apptDual.selectedDoctor.clinicPhoneFormatted, '+91 8985732912');
            assert.ok(!JSON.stringify(apptDual).includes('8985732911'), 'MUST NOT leak doctor personal number 8985732911');

            // 2. Standalone Clinic account -> +91 8985732915 visible, doctor private 9111122222 NEVER leaked
            const apptDevis = list.find((a) => a.id === 'appt-standalone-clinic');
            assert.strictEqual(apptDevis.clinic_phone, '+91 8985732915');
            assert.strictEqual(apptDevis.clinic.phone, '+91 8985732915');
            assert.strictEqual(apptDevis.clinic.users, undefined);
            assert.ok(!JSON.stringify(apptDevis).includes('9111122222'), 'MUST NOT leak doctor personal number 9111122222');

            // 3. Explicit clinics.phone -> +91 9888800002 visible
            const apptApollo = list.find((a) => a.id === 'appt-explicit-clinic-phone');
            assert.strictEqual(apptApollo.clinic_phone, '+91 9888800002');
            assert.strictEqual(apptApollo.clinic.phone, '+91 9888800002');

            // 4. Legacy doctor with ONLY private users.phone -> empty clinic phone, 9777766666 NEVER leaked
            const apptLegacy = list.find((a) => a.id === 'appt-legacy-no-clinic-phone');
            assert.strictEqual(apptLegacy.clinic_phone, '');
            assert.strictEqual(apptLegacy.clinic.phone, '');
            assert.strictEqual(apptLegacy.clinicContactAvailable, false);
            assert.ok(!JSON.stringify(apptLegacy).includes('9777766666'), 'MUST NOT leak legacy doctor private phone 9777766666');
        });

        await test('buildReferralAcceptedWhatsAppMessage includes Clinic Contact line when provided', async () => {
            const msg = whatsappService.buildReferralAcceptedWhatsAppMessage({
                referredPatientName: 'Ravi Kumar',
                doctorName: 'Dr. jai',
                clinicName: 'Jai Heart Care',
                clinicContactNumber: '+91 8985732912',
                clinicAddress: 'Banjara Hills, Hyderabad',
                confirmedDate: '2026-12-10',
                confirmedTimeSlot: '10:30 AM',
                consultationMode: 'In-Person',
                appointmentReference: 'APPT-101',
            });
            assert.ok(msg.includes('Clinic: Jai Heart Care'));
            assert.ok(msg.includes('Clinic Contact: +91 8985732912'));
            assert.ok(!msg.includes('8985732911'));
        });

        await test('buildReferralAcceptedWhatsAppMessage omits Clinic Contact line cleanly when unavailable', async () => {
            const msg = whatsappService.buildReferralAcceptedWhatsAppMessage({
                referredPatientName: 'Ravi Kumar',
                doctorName: 'Dr. Legacy Only',
                clinicName: 'Legacy Solo Clinic',
                clinicContactNumber: '',
                clinicAddress: 'Vijayawada',
                confirmedDate: '2026-12-10',
                confirmedTimeSlot: '10:30 AM',
                consultationMode: 'In-Person',
                appointmentReference: 'APPT-102',
            });
            assert.ok(msg.includes('Clinic: Legacy Solo Clinic'));
            assert.ok(!msg.includes('Clinic Contact:'));
        });

        await test('WhatsApp booking and referral alerts include Clinic Contact number when supplied', async () => {
            const sentMessages = [];
            whatsappService._internal.setProviderTransportForTesting(async (payload) => {
                sentMessages.push(payload);
                return { success: true, messageId: `wamid.${sentMessages.length}`, whatsappStatus: 'Sent' };
            });
            whatsappService._internal.clearDispatchCacheForTesting();

            await whatsappService.sendDoctorBookingAlert({
                doctorPhone: '8985732911',
                doctorName: 'Dr. jai',
                clinicName: 'Jai Heart Care',
                clinicPhone: '+91 8985732912',
                patientName: 'Ravi Kumar',
                appointmentDate: '2026-12-10',
                appointmentTime: '10:30 AM',
                appointmentType: 'Cardiology',
                bookingId: 'bk-1',
            });
            await whatsappService.sendClinicBookingAlert({
                clinicPhone: '+91 8985732915',
                clinicName: 'Devis Clinic',
                doctorName: 'Dr. Sita Devi',
                patientName: 'Ravi Kumar',
                appointmentDate: '2026-12-11',
                appointmentTime: '11:00 AM',
                bookingId: 'bk-2',
            });
            await whatsappService.sendDoctorReferralAlert({
                doctorPhone: '8985732911',
                doctorName: 'Dr. jai',
                patientName: 'Ravi Kumar',
                clinicName: 'Jai Heart Care',
                clinicContactNumber: '+91 8985732912',
                referralId: 'REF-001',
            });

            assert.strictEqual(sentMessages.length, 3);
            assert.ok(sentMessages[0].message.includes('Clinic Contact: +91 8985732912'));
            assert.ok(sentMessages[1].message.includes('Clinic Contact: +91 8985732915'));
            assert.ok(sentMessages[2].message.includes('Clinic Contact: +91 8985732912'));

            whatsappService._internal.setProviderTransportForTesting(null);
        });
    } finally {
        Schemas.Appointment.find = origApptFind;
        Schemas.Referral.find = origReferralFind;
        Schemas.User.findById = origUserFindById;
        Schemas.Clinic.findById = origClinicFindById;
        Schemas.Dentist.findById = origDentistFindById;
        Schemas.Dentist.findOne = origDentistFindOne;
    }

    console.log(`\n📊 Results: ${passed} passed, ${failed} failed\n`);
    if (failed > 0) process.exit(1);
}

runTests().catch((err) => {
    console.error(err);
    process.exit(1);
});
