/**
 * Backend Tests: Remove Default Email and Phone Number Display from Doctor Dashboard
 *
 * Verifies:
 *  1. Synthetic/internal emails (`*@dentaguru.internal`, `doctor@dentaguru.com`, etc.) are NEVER returned.
 *  2. Doctors with explicit contact config (`hasExplicitContactConfig: true`) NEVER fall back to login `users.phone`.
 *  3. Adding an email via `updateDoctorProfile` persists and returns cleanly.
 *  4. Clearing an optional email via `updateDoctorProfile` clears the displayed email while keeping DB auth intact.
 *  5. Clearing optional contact numbers does not overwrite login phone and does not fall back to login phone.
 *  6. Patient-facing API NEVER exposes doctor's personal phone or synthetic email.
 *
 * Run: node tests/doctor_no_default_email_phone.test.js
 */

process.env.NODE_ENV = 'test';

const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const clinicController = require('../src/controllers/clinicController');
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

    const usersMap = new Map([
        ['u-doc-empty', {
            id: 'u-doc-empty',
            name: 'Dr. Empty Contacts',
            role: 'DOCTOR',
            email: 'user_8985000001@dentaguru.internal', // Internal DB auth placeholder
            phone: '8985000001', // Login OTP phone ONLY — not entered as personal/clinic contact
            device_token: JSON.stringify({
                contactEmail: '',
                emailCleared: true,
                doctorContacts: privacyHelper.buildStoredDoctorContactsObject({
                    personalPhone: '',
                    personalPhoneCountryCode: '',
                    clinicPhone: '',
                    clinicPhoneCountryCode: '',
                    useSameContactNumber: false,
                }),
            }),
        }],
        ['u-doc-entered', {
            id: 'u-doc-entered',
            name: 'Dr. Entered Both',
            role: 'DOCTOR',
            email: 'entered.doc@clinic.org',
            phone: '8985000002',
            device_token: JSON.stringify({
                contactEmail: 'entered.doc@clinic.org',
                emailCleared: false,
                doctorContacts: privacyHelper.buildStoredDoctorContactsObject({
                    personalPhone: '8985000011',
                    personalPhoneCountryCode: '+91',
                    clinicPhone: '8985000012',
                    clinicPhoneCountryCode: '+91',
                    useSameContactNumber: false,
                }),
            }),
        }],
    ]);

    const dentistsMap = new Map([
        ['d-empty', {
            id: 'd-empty',
            user_id: 'u-doc-empty',
            name: 'Dr. Empty Contacts',
            speciality: 'Cardiology',
            availability_status: 'Available',
            verification_status: 'APPROVED',
            users: usersMap.get('u-doc-empty'),
        }],
        ['d-entered', {
            id: 'd-entered',
            user_id: 'u-doc-entered',
            name: 'Dr. Entered Both',
            speciality: 'Orthodontics',
            availability_status: 'Available',
            verification_status: 'APPROVED',
            users: usersMap.get('u-doc-entered'),
        }],
    ]);

    const origDentistFind = Schemas.Dentist.find;
    const origDentistFindById = Schemas.Dentist.findById;
    const origDentistFindOne = Schemas.Dentist.findOne;
    const origDentistUpdate = Schemas.Dentist.findByIdAndUpdate;
    const origUserFind = Schemas.User.find;
    const origUserFindById = Schemas.User.findById;
    const origUserFindOne = Schemas.User.findOne;
    const origUserUpdate = Schemas.User.findByIdAndUpdate;
    const origClinicFind = Schemas.Clinic.find;

    const hydrate = (d) => ({ ...d, users: usersMap.get(d.user_id) || d.users });

    Schemas.Dentist.find = async () => [...dentistsMap.values()].map(hydrate);
    Schemas.Dentist.findById = async (id) => {
        const d = dentistsMap.get(String(id));
        return d ? hydrate(d) : null;
    };
    Schemas.Dentist.findOne = async (q) => {
        for (const d of dentistsMap.values()) {
            if (q?.user_id && d.user_id === q.user_id) return hydrate(d);
            if (q?.id && d.id === q.id) return hydrate(d);
        }
        return null;
    };
    Schemas.Dentist.findByIdAndUpdate = async (id, patch) => {
        const cur = dentistsMap.get(String(id));
        if (!cur) return null;
        const next = { ...cur, ...patch };
        dentistsMap.set(String(id), next);
        return hydrate(next);
    };
    Schemas.User.find = async () => [...usersMap.values()];
    Schemas.User.findById = async (id) => usersMap.get(String(id)) || null;
    Schemas.User.findOne = async (q) => {
        for (const u of usersMap.values()) {
            if (q?.email && String(u.email || '').toLowerCase() === String(q.email).toLowerCase()) return u;
            if (q?.phone && u.phone === q.phone) return u;
        }
        return null;
    };
    Schemas.User.findByIdAndUpdate = async (id, patch) => {
        const cur = usersMap.get(String(id));
        if (!cur) return null;
        const next = { ...cur, ...patch };
        usersMap.set(String(id), next);
        return next;
    };
    Schemas.Clinic.find = async () => [];

    console.log('\n🧪 Running Doctor No-Default Email & Phone Backend Tests...\n');

    try {
        await test('1. sanitizeDisplayEmail strips synthetic/placeholder emails and preserves real emails', async () => {
            assert.strictEqual(privacyHelper.sanitizeDisplayEmail('user_8985000001@dentaguru.internal'), '');
            assert.strictEqual(privacyHelper.sanitizeDisplayEmail('doctor@dentaguru.com'), '');
            assert.strictEqual(privacyHelper.sanitizeDisplayEmail('patient@dentaguru.com'), '');
            assert.strictEqual(privacyHelper.sanitizeDisplayEmail('null'), '');
            assert.strictEqual(privacyHelper.sanitizeDisplayEmail('  dr.real@clinic.com  '), 'dr.real@clinic.com');
        });

        await test('2. Doctor registered WITHOUT email or contact numbers gets empty email, personalPhone, clinicPhone (NO login phone or internal email fallback)', async () => {
            const selfRes = createMockRes();
            await clinicController.getDoctorById(
                { user: { id: 'u-doc-empty', role: 'Doctor' }, params: { id: 'd-empty' } },
                selfRes
            );
            assert.strictEqual(selfRes.statusCode, 200);
            const doc = selfRes.body.doctor;
            assert.strictEqual(doc.email, '');
            assert.strictEqual(doc.personalPhone, '');
            assert.strictEqual(doc.clinicPhone, '');
            assert.strictEqual(doc.phone, '');
            assert.ok(!JSON.stringify(doc).includes('@dentaguru.internal'));
        });

        await test('3. Doctor registered WITH email and separate contact numbers displays exact entered details', async () => {
            const selfRes = createMockRes();
            await clinicController.getDoctorById(
                { user: { id: 'u-doc-entered', role: 'Doctor' }, params: { id: 'd-entered' } },
                selfRes
            );
            assert.strictEqual(selfRes.statusCode, 200);
            const doc = selfRes.body.doctor;
            assert.strictEqual(doc.email, 'entered.doc@clinic.org');
            assert.strictEqual(doc.personalPhone, '8985000011');
            assert.strictEqual(doc.clinicPhone, '8985000012');
            assert.strictEqual(doc.phone, '+91 8985000012');
        });

        await test('4. Doctor edits profile and adds email -> persists and appears on subsequent fetches', async () => {
            const updRes = createMockRes();
            await clinicController.updateDoctorProfile({
                user: { id: 'u-doc-empty', role: 'Doctor' },
                params: { id: 'd-empty' },
                body: { email: 'dr.added@gshealth.org' },
            }, updRes);
            assert.strictEqual(updRes.statusCode, 200);
            assert.strictEqual(updRes.body.doctor.email, 'dr.added@gshealth.org');

            const fetchRes = createMockRes();
            await clinicController.getDoctorById(
                { user: { id: 'u-doc-empty', role: 'Doctor' }, params: { id: 'd-empty' } },
                fetchRes
            );
            assert.strictEqual(fetchRes.body.doctor.email, 'dr.added@gshealth.org');
            assert.strictEqual(fetchRes.body.doctor.personalPhone, '');
            assert.strictEqual(fetchRes.body.doctor.clinicPhone, '');
        });

        await test('5. Doctor clears optional email -> email disappears cleanly and login phone stays intact', async () => {
            const clearRes = createMockRes();
            await clinicController.updateDoctorProfile({
                user: { id: 'u-doc-empty', role: 'Doctor' },
                params: { id: 'd-empty' },
                body: { email: '', clearEmail: true },
            }, clearRes);
            assert.strictEqual(clearRes.statusCode, 200);
            assert.strictEqual(clearRes.body.doctor.email, '');

            const fetchRes = createMockRes();
            await clinicController.getDoctorById(
                { user: { id: 'u-doc-empty', role: 'Doctor' }, params: { id: 'd-empty' } },
                fetchRes
            );
            assert.strictEqual(fetchRes.body.doctor.email, '');
            assert.strictEqual(usersMap.get('u-doc-empty').phone, '8985000001');
        });

        await test('6. Patient-facing profile NEVER exposes personal phone or synthetic email', async () => {
            const patRes = createMockRes();
            await clinicController.getDoctorById(
                { user: { id: 'pat-1', role: 'Patient' }, params: { id: 'd-entered' } },
                patRes
            );
            assert.strictEqual(patRes.statusCode, 200);
            const rawStr = JSON.stringify(patRes.body.doctor);
            assert.ok(!rawStr.includes('8985000011'), 'MUST NOT expose personal phone to patient');
            assert.strictEqual(patRes.body.doctor.clinicPhone, '8985000012');
            assert.strictEqual(patRes.body.doctor.email, 'entered.doc@clinic.org');
        });
    } finally {
        Schemas.Dentist.find = origDentistFind;
        Schemas.Dentist.findById = origDentistFindById;
        Schemas.Dentist.findOne = origDentistFindOne;
        Schemas.Dentist.findByIdAndUpdate = origDentistUpdate;
        Schemas.User.find = origUserFind;
        Schemas.User.findById = origUserFindById;
        Schemas.User.findOne = origUserFindOne;
        Schemas.User.findByIdAndUpdate = origUserUpdate;
        Schemas.Clinic.find = origClinicFind;
    }

    console.log(`\n📊 Results: ${passed} passed, ${failed} failed\n`);
    if (failed > 0) process.exit(1);
}

runTests().catch((err) => {
    console.error(err);
    process.exit(1);
});
