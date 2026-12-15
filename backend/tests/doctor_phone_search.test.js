/**
 * Backend Tests: Doctor Search by Mobile Number (Full, Partial, +91, Formatting,
 * Combined Name/Speciality/Number, Pagination across All Doctors, Anti-Enumeration,
 * and Strict Personal Phone Privacy Controls).
 *
 * Run: node backend/tests/doctor_phone_search.test.js
 */

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://ojinzcdldwugpnxrnjcq.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im9qaW56Y2RsZHd1Z3BueHJuamNxIiwicm9sZSI6ImFub24ifQ.dummy';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im9qaW56Y2RsZHd1Z3BueHJuamNxIiwicm9sZSI6InNlcnZpY2Vfcm9sZSJ9.dummy';

const assert = require('assert');
const { Dentist, User } = require('../src/models/Schemas');
const clinicController = require('../src/controllers/clinicController');
const privacyHelper = require('../src/utils/doctorContactPrivacyHelper');

function createMockRes() {
    let statusCode = 200;
    let body = null;
    return {
        set() { return this; },
        status(code) { statusCode = code; return this; },
        json(payload) { body = payload; return this; },
        getStatus: () => statusCode,
        getBody: () => body,
    };
}

function buildDoctorFixture({
    id,
    userId,
    name,
    specialty,
    clinicName,
    city,
    pincode,
    personalPhone,
    clinicPhone,
    useSameContactNumber = false,
    linkedClinicPhone = '',
    createdAt,
}) {
    const userObj = {
        id: userId,
        name,
        role: 'DOCTOR',
        email: `${id}@gshealth.test`,
        phone: personalPhone,
        city,
        state: 'Telangana',
        pincode,
        account_status: 'ACTIVE',
        is_deleted: false,
        device_token: JSON.stringify({
            doctorContacts: privacyHelper.buildStoredDoctorContactsObject({
                personalPhone,
                personalPhoneCountryCode: '+91',
                clinicPhone,
                clinicPhoneCountryCode: '+91',
                useSameContactNumber,
            }),
        }),
    };

    return {
        id,
        user_id: userId,
        clinic_id: `clinic-${id}`,
        name,
        speciality: specialty,
        qualifications: 'MBBS, MD',
        experience_years: 8,
        clinic_name: clinicName,
        clinic_address: `${city} Main Road`,
        city,
        district: city,
        state: 'Telangana',
        pincode,
        languages: ['English', 'Telugu'],
        availability_status: 'Available',
        online_status: 'Online',
        online_consultation_enabled: true,
        in_person_consultation_enabled: true,
        verification_status: 'VERIFIED',
        certificate_url: 'https://example.com/cert.pdf',
        certificate_reviewed_by: 'admin-1',
        is_deleted: false,
        account_status: 'ACTIVE',
        created_at: createdAt,
        users: userObj,
        clinics: {
            id: `clinic-${id}`,
            clinic_name: clinicName,
            address: `${city} Main Road`,
            city,
            state: 'Telangana',
            pincode,
            ...(linkedClinicPhone ? { phone: linkedClinicPhone } : {}),
        },
    };
}

const FIXTURE_DOCTORS = [
    buildDoctorFixture({
        id: 'doc-1',
        userId: 'u-doc-1',
        name: 'Dr. Aarav Sharma',
        specialty: 'Cardiology',
        clinicName: 'Apollo Heart Care',
        city: 'Hyderabad',
        pincode: '500034',
        personalPhone: '9888811111', // Strictly private!
        clinicPhone: '9123456780',   // Public clinic number
        createdAt: '2026-12-10T10:00:00.000Z',
    }),
    buildDoctorFixture({
        id: 'doc-2',
        userId: 'u-doc-2',
        name: 'Dr. Bhavna Nair',
        specialty: 'Orthodontics',
        clinicName: 'Smile Craft Dental',
        city: 'Bengaluru',
        pincode: '560001',
        personalPhone: '9777722222',
        clinicPhone: '9777722222',
        useSameContactNumber: true,
        createdAt: '2026-12-09T10:00:00.000Z',
    }),
    buildDoctorFixture({
        id: 'doc-3',
        userId: 'u-doc-3',
        name: 'Dr. Chirag PrivateOnly',
        specialty: 'Neurology',
        clinicName: 'Neuro Care Center',
        city: 'Pune',
        pincode: '411001',
        personalPhone: '9666633333', // Strictly private — NO public clinic phone!
        clinicPhone: '',
        createdAt: '2026-12-08T10:00:00.000Z',
    }),
    buildDoctorFixture({
        id: 'doc-4',
        userId: 'u-doc-4',
        name: 'Dr. Divya Rao',
        specialty: 'Cardiology',
        clinicName: 'Metro Cardio Clinic',
        city: 'Chennai',
        pincode: '600001',
        personalPhone: '9555544444',
        clinicPhone: '',
        linkedClinicPhone: '+91 94444 88899', // Public linked clinic phone
        createdAt: '2026-12-07T10:00:00.000Z',
    }),
    buildDoctorFixture({
        id: 'doc-5',
        userId: 'u-doc-5',
        name: 'Dr. Eshan Verma',
        specialty: 'Dermatology',
        clinicName: 'Glow Skin Clinic',
        city: 'Hyderabad',
        pincode: '500081',
        personalPhone: '9333355555',
        clinicPhone: '9000177788', // Doctor on page 3 when limit=2
        createdAt: '2026-12-01T10:00:00.000Z',
    }),
];

async function runTests() {
    const origDentistFind = Dentist.find;
    const origUserFind = User.find;
    let passed = 0;
    let failed = 0;

    Dentist.find = async () => FIXTURE_DOCTORS;
    User.find = async () => FIXTURE_DOCTORS.map((d) => d.users);

    const patientUser = { id: 'pat-1', role: 'Patient' };
    const adminUser = { id: 'adm-1', role: 'ADMIN' };

    async function callGetAllDentists(query, user = patientUser) {
        const req = { query, user };
        const res = createMockRes();
        await clinicController.getAllDentists(req, res);
        assert.strictEqual(res.getStatus(), 200);
        return res.getBody();
    }

    async function testCase(name, fn) {
        try {
            await fn();
            console.log(`  ✅ ${name}`);
            passed++;
        } catch (err) {
            console.error(`  ❌ ${name}\n     ${err.stack || err.message}`);
            failed++;
        }
    }

    console.log('\n🧪 Running Doctor Mobile Number Search & Privacy Tests\n');

    try {
        await testCase('1. Full 10-digit public clinic mobile number finds exact matching doctor', async () => {
            const body = await callGetAllDentists({ search: '9123456780' });
            assert.deepStrictEqual(body.dentists.map((d) => d.id), ['doc-1']);
            assert.strictEqual(body.dentists[0].personalPhone, undefined, 'Must not expose personalPhone');
        });

        await testCase('2. Partial mobile number (prefix, middle, suffix >=3 digits) finds matching doctor', async () => {
            const prefix = await callGetAllDentists({ search: '91234' });
            assert.deepStrictEqual(prefix.dentists.map((d) => d.id), ['doc-1']);

            const middle = await callGetAllDentists({ search: '34567' });
            assert.deepStrictEqual(middle.dentists.map((d) => d.id), ['doc-1']);

            const suffix = await callGetAllDentists({ search: '6780' });
            assert.deepStrictEqual(suffix.dentists.map((d) => d.id), ['doc-1']);

            // Partial substring starting with zeros (e.g., "00017" inside 9000177788) must NOT be stripped
            const leadingZeroPartial = await callGetAllDentists({ search: '00017' });
            assert.deepStrictEqual(leadingZeroPartial.dentists.map((d) => d.id), ['doc-5']);
        });

        await testCase('3. +91 country code, spaces, dashes, parentheses, and leading 0 formats all match', async () => {
            for (const q of [
                '+919123456780',
                '+91 91234 56780',
                '+91-91234-56780',
                '(+91) 91234 56780',
                '91 91234 56780',
                '09123456780',
                '91234 56780',
                '+91 9123',
            ]) {
                const body = await callGetAllDentists({ search: q });
                assert.deepStrictEqual(body.dentists.map((d) => d.id), ['doc-1'], `Failed for format: "${q}"`);
            }
        });

        await testCase('4. Linked clinic phone number also matches cleanly', async () => {
            const body = await callGetAllDentists({ search: '+91 94444 88899' });
            assert.deepStrictEqual(body.dentists.map((d) => d.id), ['doc-4']);
        });

        await testCase('5. Combined name/speciality + mobile number search works accurately', async () => {
            const bySpecAndNum = await callGetAllDentists({ search: 'Cardiology 91234' });
            assert.deepStrictEqual(bySpecAndNum.dentists.map((d) => d.id), ['doc-1']);

            const byNameAndFormattedNum = await callGetAllDentists({ search: 'Aarav +91 91234 56780' });
            assert.deepStrictEqual(byNameAndFormattedNum.dentists.map((d) => d.id), ['doc-1']);

            const mismatchedSpecAndNum = await callGetAllDentists({ search: 'Orthodontics 91234' });
            assert.strictEqual(mismatchedSpecAndNum.dentists.length, 0);
        });

        await testCase('6. Invalid or non-existent numbers return clean empty results', async () => {
            for (const q of ['0000000000', '9999999999', '+91 00000 00000', '111222333444555666']) {
                const body = await callGetAllDentists({ search: q });
                assert.strictEqual(body.dentists.length, 0, `Expected 0 results for "${q}"`);
            }
        });

        await testCase('7. Anti-enumeration: 1-2 digit queries and "+91" / "+91 91" do NOT match by phone', async () => {
            for (const q of ['9', '91', '+91', '+91 91', '78']) {
                const body = await callGetAllDentists({ search: q });
                assert.strictEqual(body.dentists.length, 0, `Expected 0 results for anti-enum query "${q}"`);
            }
            // Unauthenticated callers require >= 4 digits for phone search
            const unauthShort = await callGetAllDentists({ search: '912' }, null);
            assert.strictEqual(unauthShort.dentists.length, 0, 'Unauthenticated 3-digit query should not match phone');
            const unauthFour = await callGetAllDentists({ search: '9123' }, null);
            assert.deepStrictEqual(unauthFour.dentists.map((d) => d.id), ['doc-1']);
        });

        await testCase('8. Privacy: Separated personal_phone is blocked; legacy single-number doctor matches server-side WITHOUT leaking phone in response', async () => {
            // doc-1 explicitly separated clinic_phone (9123456780) from personal_phone (9888811111) -> personal MUST NOT match for patient
            const priv1 = await callGetAllDentists({ search: '9888811111' }, patientUser);
            assert.strictEqual(priv1.dentists.length, 0, 'Explicitly separated personal phone of doc-1 must NOT match for patient');

            // doc-3 has NO separate clinic_phone (only registered mobile 9666633333) -> authenticated patient finds doc-3 by full/partial (>=4 digits)
            const legacyFull = await callGetAllDentists({ search: '+91 96666-33333' }, patientUser);
            assert.deepStrictEqual(legacyFull.dentists.map((d) => d.id), ['doc-3']);
            // Response MUST NEVER expose personalPhone / personal_phone / users.phone!
            assert.strictEqual(legacyFull.dentists[0].personalPhone, undefined);
            assert.strictEqual(legacyFull.dentists[0].personal_phone, undefined);
            assert.ok(!JSON.stringify(legacyFull.dentists[0]).includes('9666633333'), 'Must NOT leak registered phone in API response');

            const legacyPartial = await callGetAllDentists({ search: '33333' }, patientUser);
            assert.deepStrictEqual(legacyPartial.dentists.map((d) => d.id), ['doc-3']);

            // Anti-enumeration: short 3-digit or unauthenticated 5-digit query must NOT match non-public registered phone
            const legacyShortAuth = await callGetAllDentists({ search: '966' }, patientUser);
            assert.strictEqual(legacyShortAuth.dentists.length, 0);
            const legacyShortUnauth = await callGetAllDentists({ search: '96666' }, null);
            assert.strictEqual(legacyShortUnauth.dentists.length, 0);

            // Ensure unfiltered response never leaks personalPhone fields
            const allForPatient = await callGetAllDentists({}, patientUser);
            const serialized = JSON.stringify(allForPatient.dentists);
            assert.ok(!serialized.includes('9888811111'), 'Must not leak doc-1 personal phone');
            assert.ok(!serialized.includes('9666633333'), 'Must not leak doc-3 personal phone');
        });

        await testCase('9. Authorized Admin CAN search by both clinic phone and personal phone', async () => {
            const byPersonal = await callGetAllDentists({ search: '9666633333' }, adminUser);
            assert.deepStrictEqual(byPersonal.dentists.map((d) => d.id), ['doc-3']);

            const byClinic = await callGetAllDentists({ search: '9123456780' }, adminUser);
            assert.deepStrictEqual(byClinic.dentists.map((d) => d.id), ['doc-1']);
        });

        await testCase('10. Search works across ALL doctors beyond page 1 and preserves pagination & clear-search', async () => {
            // Unfiltered page 1 with limit=2 returns only doc-1 and doc-2 (doc-5 is on page 3)
            const page1 = await callGetAllDentists({ page: '1', limit: '2' });
            assert.deepStrictEqual(page1.dentists.map((d) => d.id), ['doc-1', 'doc-2']);
            assert.strictEqual(page1.total, 5);
            assert.strictEqual(page1.hasMore, true);

            // Searching doc-5's mobile number with limit=2 finds doc-5 immediately on page 1!
            const searchDoc5 = await callGetAllDentists({ search: '9000177788', page: '1', limit: '2' });
            assert.deepStrictEqual(searchDoc5.dentists.map((d) => d.id), ['doc-5']);
            assert.strictEqual(searchDoc5.total, 1);
            assert.strictEqual(searchDoc5.hasMore, false);

            // Clearing search restores all 5 doctors
            const cleared = await callGetAllDentists({ search: '' });
            assert.strictEqual(cleared.total, 5);
        });
    } finally {
        Dentist.find = origDentistFind;
        User.find = origUserFind;
    }

    console.log(`\n📊 Results: ${passed} passed, ${failed} failed\n`);
    process.exit(failed > 0 ? 1 : 0);
}

runTests();
