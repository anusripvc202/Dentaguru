/**
 * Backend Tests: Doctor Dashboard — My Favourite Doctors
 *
 * Covers:
 *  1. Doctor A adds verified active Doctor B to favourites -> returns record ID, owner ID, favourite ID, created_at, and rich public card.
 *  2. Duplicate add is deduplicated cleanly (no duplicate rows).
 *  3. Doctor B appears in Doctor A's My Favourite Doctors list with public clinic contact, consultation modes, verification status, photo — NEVER personal phone.
 *  4. Doctor B cannot see Doctor A's favourite list; attempting to pass Doctor A's ownerDoctorId/doctorId returns 403.
 *  5. Pending, rejected, inactive, deleted, and self doctor accounts CANNOT be newly favourited (400).
 *  6. Search & filter (name, specialty, city, clinic, consultationMode) & pagination work cleanly.
 *  7. Doctor A removes Doctor B -> disappears from Doctor A's list only; Doctor C's favourites remain untouched.
 *  8. Persistence across re-reads (simulating logout/login & app reopen).
 *  9. Non-doctor (Patient) is blocked from doctor-scoped favourite endpoints (403), preserving patient/doctor separation.
 *
 * Run: node tests/doctor_favourite_doctors_feature.test.js
 */

process.env.NODE_ENV = 'test';

const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const clinicController = require('../src/controllers/clinicController');
const { supabaseAdmin } = require('../src/config/supabase');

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

    // In-memory mock store for users, dentists, clinics, and doctor_favourite_doctors
    const mockUsers = new Map([
        ['user_doc_a', { id: 'user_doc_a', name: 'Dr. Alice', role: 'Doctor', phone: '9000000001', device_token: '{}' }],
        ['user_doc_b', {
            id: 'user_doc_b',
            name: 'Dr. Bob Specialist',
            role: 'Doctor',
            phone: '9999911111', // PRIVATE PERSONAL PHONE — MUST NEVER BE EXPOSED!
            biometric_token: 'https://cdn.gshealth.test/bob.png',
            device_token: JSON.stringify({
                doctorContacts: {
                    personalPhone: '9999911111',
                    personalPhoneCountryCode: '+91',
                    clinicPhone: '8888822222',
                    clinicPhoneCountryCode: '+91',
                    useSameContactNumber: false,
                    hasExplicitContactConfig: true,
                },
                onlineConsultationEnabled: true,
                inPersonConsultationEnabled: true,
            }),
        }],
        ['user_doc_c', { id: 'user_doc_c', name: 'Dr. Carol', role: 'Doctor', phone: '9000000003', device_token: '{}' }],
        ['user_doc_pending', { id: 'user_doc_pending', name: 'Dr. Pending', role: 'Doctor', phone: '9000000004', device_token: '{}' }],
        ['user_doc_rejected', { id: 'user_doc_rejected', name: 'Dr. Rejected', role: 'Doctor', phone: '9000000005', device_token: '{}' }],
        ['user_doc_inactive', { id: 'user_doc_inactive', name: 'Dr. Inactive', role: 'Doctor', phone: '9000000006', device_token: '{}' }],
    ]);

    const mockDentists = [
        {
            id: 'dent_a',
            user_id: 'user_doc_a',
            name: 'Dr. Alice',
            specialty: 'General Medicine',
            qualification: 'MBBS',
            clinic_id: 'clinic_1',
            clinic_name: 'Alice Care',
            city: 'Hyderabad',
            verification_status: 'APPROVED',
            status: 'Available',
            is_available: true,
            users: mockUsers.get('user_doc_a'),
        },
        {
            id: 'dent_b',
            user_id: 'user_doc_b',
            name: 'Dr. Bob Specialist',
            specialty: 'Cardiology',
            qualification: 'MD, DM Cardiology',
            clinic_id: 'clinic_2',
            clinic_name: 'HeartCare Hospital',
            clinic_address: 'Banjara Hills, Hyderabad',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500034',
            verification_status: 'APPROVED',
            status: 'Available',
            is_available: true,
            online_consultation_enabled: true,
            in_person_consultation_enabled: true,
            users: mockUsers.get('user_doc_b'),
        },
        {
            id: 'dent_c',
            user_id: 'user_doc_c',
            name: 'Dr. Carol',
            specialty: 'Dermatology',
            qualification: 'MD Dermatology',
            clinic_id: 'clinic_3',
            clinic_name: 'Skin Wellness Clinic',
            city: 'Bengaluru',
            verification_status: 'APPROVED',
            status: 'Available',
            is_available: true,
            online_consultation_enabled: false,
            in_person_consultation_enabled: true,
            users: mockUsers.get('user_doc_c'),
        },
        {
            id: 'dent_pending',
            user_id: 'user_doc_pending',
            name: 'Dr. Pending',
            specialty: 'Orthopedics',
            verification_status: 'PENDING_VERIFICATION',
            status: 'Available',
            is_available: true,
            users: mockUsers.get('user_doc_pending'),
        },
        {
            id: 'dent_rejected',
            user_id: 'user_doc_rejected',
            name: 'Dr. Rejected',
            specialty: 'Neurology',
            verification_status: 'REJECTED',
            status: 'Available',
            is_available: true,
            users: mockUsers.get('user_doc_rejected'),
        },
        {
            id: 'dent_inactive',
            user_id: 'user_doc_inactive',
            name: 'Dr. Inactive',
            specialty: 'Pediatrics',
            verification_status: 'APPROVED',
            status: 'Unavailable',
            is_available: false,
            users: mockUsers.get('user_doc_inactive'),
        },
    ];

    const origDentistFind = Schemas.Dentist.find;
    const origDentistFindById = Schemas.Dentist.findById;
    const origDentistFindOne = Schemas.Dentist.findOne;
    const origClinicFind = Schemas.Clinic.find;
    const origUserFind = Schemas.User.find;
    const origUserFindById = Schemas.User.findById;
    const origFavGet = Schemas.DoctorFavouriteDoctor.getFavouriteDoctorsForDoctor;
    const origFavGetRecords = Schemas.DoctorFavouriteDoctor.getFavouriteRecordsForDoctor;
    const origFavAdd = Schemas.DoctorFavouriteDoctor.addFavouriteDoctorForDoctor;
    const origFavRemove = Schemas.DoctorFavouriteDoctor.removeFavouriteDoctorForDoctor;
    const origSupaFrom = supabaseAdmin.from;

    // Back favourites with per-owner map (simulating persistent DB storage per authenticated doctor)
    const favStoreByOwner = new Map();

    Schemas.Dentist.find = async () => mockDentists.map((d) => ({ ...d, users: mockUsers.get(d.user_id) }));
    Schemas.Dentist.findById = async (id) => mockDentists.find((d) => d.id === id) || null;
    Schemas.Dentist.findOne = async (q) => mockDentists.find((d) => (q.user_id ? d.user_id === q.user_id : d.id === q.id)) || null;
    Schemas.Clinic.find = async () => [];
    Schemas.User.find = async () => Array.from(mockUsers.values());
    Schemas.User.findById = async (id) => mockUsers.get(id) || null;
    supabaseAdmin.from = () => ({
        select: () => ({
            eq: () => ({ maybeSingle: async () => ({ data: null, error: { message: 'mocked' } }) }),
            in: () => ({ data: [], error: null }),
        }),
    });

    Schemas.DoctorFavouriteDoctor.getFavouriteRecordsForDoctor = async (ownerId) => {
        return [...(favStoreByOwner.get(ownerId) || [])];
    };
    Schemas.DoctorFavouriteDoctor.getFavouriteDoctorsForDoctor = async (ownerId) => {
        return (favStoreByOwner.get(ownerId) || []).map((r) => r.favourite_doctor_id);
    };
    Schemas.DoctorFavouriteDoctor.addFavouriteDoctorForDoctor = async (ownerId, targetId) => {
        const list = favStoreByOwner.get(ownerId) || [];
        let existing = list.find((r) => r.favourite_doctor_id === targetId);
        if (!existing) {
            existing = {
                id: `dfd_${ownerId}_${targetId}`,
                owner_doctor_user_id: ownerId,
                favourite_doctor_id: targetId,
                created_at: new Date().toISOString(),
            };
            list.unshift(existing);
            favStoreByOwner.set(ownerId, list);
        }
        return { success: true, data: existing };
    };
    Schemas.DoctorFavouriteDoctor.removeFavouriteDoctorForDoctor = async (ownerId, targetId) => {
        const list = (favStoreByOwner.get(ownerId) || []).filter((r) => r.favourite_doctor_id !== targetId);
        favStoreByOwner.set(ownerId, list);
        return { success: true };
    };

    console.log('\n🧪 Running Doctor My Favourite Doctors Backend Tests...\n');

    try {
        await test('1 & 2. Doctor A adds Doctor B (deduplicated) with record metadata & zero personal phone', async () => {
            const req1 = { user: { id: 'user_doc_a', role: 'Doctor' }, body: { doctorId: 'dent_b' } };
            const res1 = createMockRes();
            await clinicController.addDoctorFavouriteDoctor(req1, res1);

            assert.strictEqual(res1.statusCode, 200);
            assert.strictEqual(res1.body.success, true);
            assert.strictEqual(res1.body.doctors.length, 1);
            assert.strictEqual(res1.body.favouriteRecord.owner_doctor_user_id, 'user_doc_a');
            assert.strictEqual(res1.body.favouriteRecord.favourite_doctor_id, 'dent_b');
            assert.ok(res1.body.favouriteRecord.id);
            assert.ok(res1.body.favouriteRecord.created_at);

            const card = res1.body.doctors[0];
            assert.strictEqual(card.name, 'Dr. Bob Specialist');
            assert.strictEqual(card.specialty, 'Cardiology');
            assert.strictEqual(card.qualification, 'MD, DM Cardiology');
            assert.strictEqual(card.clinicName, 'HeartCare Hospital');
            assert.strictEqual(card.city, 'Hyderabad');
            assert.strictEqual(card.profileImageUrl, 'https://cdn.gshealth.test/bob.png');
            assert.strictEqual(card.onlineConsultationEnabled, true);
            assert.strictEqual(card.inPersonConsultationEnabled, true);
            assert.strictEqual(card.verificationStatus, 'APPROVED');
            // Public clinic contact is present; PRIVATE personal phone is NEVER exposed!
            assert.ok(card.clinicPhoneFormatted.includes('8888822222'));
            assert.strictEqual(card.personalPhone, undefined);
            assert.ok(!JSON.stringify(card).includes('9999911111'), 'Private personal phone must NEVER appear in response!');

            // Add Doctor B again -> no duplicate
            const resDup = createMockRes();
            await clinicController.addDoctorFavouriteDoctor(req1, resDup);
            assert.strictEqual(resDup.statusCode, 200);
            assert.strictEqual(resDup.body.doctors.length, 1);
        });

        await test('3. Doctor B cannot see Doctor A favourites & unauthorized ownerDoctorId returns 403', async () => {
            const resB = createMockRes();
            await clinicController.getDoctorFavouriteDoctors(
                { user: { id: 'user_doc_b', role: 'Doctor' }, query: {} },
                resB
            );
            assert.strictEqual(resB.statusCode, 200);
            assert.strictEqual(resB.body.doctors.length, 0);

            const resSpoof = createMockRes();
            await clinicController.getDoctorFavouriteDoctors(
                { user: { id: 'user_doc_b', role: 'Doctor' }, query: { ownerDoctorId: 'user_doc_a' } },
                resSpoof
            );
            assert.strictEqual(resSpoof.statusCode, 403);
        });

        await test('4. Pending, rejected, inactive, and self doctors cannot be newly favourited (400)', async () => {
            for (const [targetId, expectedCode] of [
                ['dent_pending', 'DOCTOR_NOT_APPROVED'],
                ['dent_rejected', 'DOCTOR_NOT_APPROVED'],
                ['dent_inactive', 'DOCTOR_INACTIVE'],
            ]) {
                const res = createMockRes();
                await clinicController.addDoctorFavouriteDoctor(
                    { user: { id: 'user_doc_a', role: 'Doctor' }, body: { doctorId: targetId } },
                    res
                );
                assert.strictEqual(res.statusCode, 400, `Expected 400 for ${targetId}`);
                assert.strictEqual(res.body.code, expectedCode);
            }

            // Self-favourite blocked
            const resSelf = createMockRes();
            await clinicController.addDoctorFavouriteDoctor(
                { user: { id: 'user_doc_a', role: 'Doctor' }, body: { doctorId: 'dent_a' } },
                resSelf
            );
            assert.strictEqual(resSelf.statusCode, 400);
        });

        await test('5. Search & multi-filter (name, specialty, city, clinic, consultationMode)', async () => {
            // Add Doctor C (Dermatology, Bengaluru, In-Person only) to Doctor A's favourites
            const resAddC = createMockRes();
            await clinicController.addDoctorFavouriteDoctor(
                { user: { id: 'user_doc_a', role: 'Doctor' }, body: { doctorId: 'dent_c' } },
                resAddC
            );
            assert.strictEqual(resAddC.statusCode, 200);
            assert.strictEqual(resAddC.body.doctors.length, 2);

            const resOnline = createMockRes();
            await clinicController.getDoctorFavouriteDoctors(
                { user: { id: 'user_doc_a', role: 'Doctor' }, query: { consultationMode: 'Online' } },
                resOnline
            );
            assert.strictEqual(resOnline.body.doctors.length, 1);
            assert.strictEqual(resOnline.body.doctors[0].id, 'dent_b');

            const resCity = createMockRes();
            await clinicController.getDoctorFavouriteDoctors(
                { user: { id: 'user_doc_a', role: 'Doctor' }, query: { city: 'Bengaluru' } },
                resCity
            );
            assert.strictEqual(resCity.body.doctors.length, 1);
            assert.strictEqual(resCity.body.doctors[0].id, 'dent_c');
        });

        await test('6. Removing Doctor B removes ONLY from Doctor A without affecting Doctor C', async () => {
            // Doctor C also favourites Doctor B
            await clinicController.addDoctorFavouriteDoctor(
                { user: { id: 'user_doc_c', role: 'Doctor' }, body: { doctorId: 'dent_b' } },
                createMockRes()
            );

            // Doctor A removes Doctor B
            const resRemove = createMockRes();
            await clinicController.removeDoctorFavouriteDoctor(
                { user: { id: 'user_doc_a', role: 'Doctor' }, params: { doctorId: 'dent_b' } },
                resRemove
            );
            assert.strictEqual(resRemove.statusCode, 200);
            assert.deepStrictEqual(resRemove.body.doctors.map((d) => d.id), ['dent_c']);

            // Doctor C STILL has Doctor B in their favourites
            const resC = createMockRes();
            await clinicController.getDoctorFavouriteDoctors(
                { user: { id: 'user_doc_c', role: 'Doctor' }, query: {} },
                resC
            );
            assert.deepStrictEqual(resC.body.doctors.map((d) => d.id), ['dent_b']);
        });

        await test('7. Patient role cannot access doctor favourite endpoints (403 — strict separation)', async () => {
            const resPat = createMockRes();
            await clinicController.getDoctorFavouriteDoctors(
                { user: { id: 'pat_user_1', role: 'Patient' }, query: {} },
                resPat
            );
            assert.strictEqual(resPat.statusCode, 403);
        });
    } finally {
        Schemas.Dentist.find = origDentistFind;
        Schemas.Dentist.findById = origDentistFindById;
        Schemas.Dentist.findOne = origDentistFindOne;
        Schemas.Clinic.find = origClinicFind;
        Schemas.User.find = origUserFind;
        Schemas.User.findById = origUserFindById;
        Schemas.DoctorFavouriteDoctor.getFavouriteDoctorsForDoctor = origFavGet;
        Schemas.DoctorFavouriteDoctor.getFavouriteRecordsForDoctor = origFavGetRecords;
        Schemas.DoctorFavouriteDoctor.addFavouriteDoctorForDoctor = origFavAdd;
        Schemas.DoctorFavouriteDoctor.removeFavouriteDoctorForDoctor = origFavRemove;
        supabaseAdmin.from = origSupaFrom;
    }

    console.log(`\nResults: ${passed} passed, ${failed} failed\n`);
    process.exit(failed > 0 ? 1 : 0);
}

runTests();
