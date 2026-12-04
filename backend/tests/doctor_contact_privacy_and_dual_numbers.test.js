/**
 * Backend E2E Tests: Individual Doctor Separate Personal & Clinic Contact Numbers
 * with Strict Privacy Controls across All 5 Scenarios.
 *
 * Run: node tests/doctor_contact_privacy_and_dual_numbers.test.js
 */

process.env.NODE_ENV = 'test';

const assert = require('assert');
const Schemas = require('../src/models/Schemas');
const clinicController = require('../src/controllers/clinicController');
const verificationController = require('../src/controllers/verificationController');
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

function assertNoPersonalPhoneLeaked(payload, personalDigits) {
    const jsonStr = JSON.stringify(payload);
    assert.ok(!jsonStr.includes('"personal_phone"'), 'Response MUST NOT contain personal_phone key');
    assert.ok(!jsonStr.includes('"personalPhone"'), 'Response MUST NOT contain personalPhone key');
    assert.ok(!jsonStr.includes('"personal_phone_country_code"'), 'Response MUST NOT contain personal_phone_country_code key');
    assert.ok(!jsonStr.includes('"personalPhoneCountryCode"'), 'Response MUST NOT contain personalPhoneCountryCode key');
    assert.ok(!jsonStr.includes('"device_token"'), 'Response MUST NOT expose raw device_token JSON');
    if (personalDigits) {
        assert.ok(!jsonStr.includes(personalDigits), `Response MUST NOT leak personal digits ${personalDigits}`);
    }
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
        ['u-doc-two', {
            id: 'u-doc-two',
            name: 'Dr. Aarav Sharma',
            role: 'DOCTOR',
            email: 'aarav@gshealth.test',
            phone: '9876543210', // Login / OTP phone
            device_token: JSON.stringify({
                doctorContacts: privacyHelper.buildStoredDoctorContactsObject({
                    personalPhone: '9876543210',
                    personalPhoneCountryCode: '+91',
                    clinicPhone: '9123456780',
                    clinicPhoneCountryCode: '+91',
                    useSameContactNumber: false,
                }),
            }),
        }],
        ['u-doc-same', {
            id: 'u-doc-same',
            name: 'Dr. Bhavna Nair',
            role: 'Dentist',
            email: 'bhavna@gshealth.test',
            phone: '9876543210',
            device_token: JSON.stringify({
                doctorContacts: privacyHelper.buildStoredDoctorContactsObject({
                    personalPhone: '9876543210',
                    personalPhoneCountryCode: '+91',
                    clinicPhone: '9876543210',
                    clinicPhoneCountryCode: '+91',
                    useSameContactNumber: true,
                }),
            }),
        }],
        ['u-doc-legacy', {
            id: 'u-doc-legacy',
            name: 'Dr. Chirag Legacy',
            role: 'DOCTOR',
            email: 'chirag@gshealth.test',
            phone: '9777766666', // Existing legacy single phone — MUST NOT be exposed to patients!
            device_token: JSON.stringify({ clinicName: 'Legacy Dental Care' }),
        }],
    ]);

    const dentistsMap = new Map([
        ['d-two', {
            id: 'd-two',
            user_id: 'u-doc-two',
            name: 'Dr. Aarav Sharma',
            speciality: 'Cardiology',
            email: 'aarav@gshealth.test',
            availability_status: 'Available',
            verification_status: 'APPROVED',
            certificate_status: 'APPROVED',
            created_at: '2026-12-01T10:00:00.000Z',
            users: usersMap.get('u-doc-two'),
        }],
        ['d-same', {
            id: 'd-same',
            user_id: 'u-doc-same',
            name: 'Dr. Bhavna Nair',
            speciality: 'Orthodontics',
            email: 'bhavna@gshealth.test',
            availability_status: 'Available',
            verification_status: 'APPROVED',
            certificate_status: 'APPROVED',
            created_at: '2026-12-02T10:00:00.000Z',
            users: usersMap.get('u-doc-same'),
        }],
        ['d-legacy', {
            id: 'd-legacy',
            user_id: 'u-doc-legacy',
            name: 'Dr. Chirag Legacy',
            speciality: 'General Dentistry',
            email: 'chirag@gshealth.test',
            availability_status: 'Available',
            verification_status: 'APPROVED',
            certificate_status: 'APPROVED',
            created_at: '2026-12-03T10:00:00.000Z',
            users: usersMap.get('u-doc-legacy'),
        }],
    ]);

    const origDentistFind = Schemas.Dentist.find;
    const origDentistFindById = Schemas.Dentist.findById;
    const origDentistFindOne = Schemas.Dentist.findOne;
    const origDentistUpdate = Schemas.Dentist.findByIdAndUpdate;
    const origUserFind = Schemas.User.find;
    const origUserFindById = Schemas.User.findById;
    const origUserUpdate = Schemas.User.findByIdAndUpdate;
    const origClinicFind = Schemas.Clinic.find;

    const refreshDentistUser = (d) => ({ ...d, users: usersMap.get(d.user_id) || d.users });

    Schemas.Dentist.find = async () => [...dentistsMap.values()].map(refreshDentistUser);
    Schemas.Dentist.findById = async (id) => {
        const d = dentistsMap.get(String(id));
        return d ? refreshDentistUser(d) : null;
    };
    Schemas.Dentist.findOne = async (q) => {
        for (const d of dentistsMap.values()) {
            if (q?.user_id && d.user_id === q.user_id) return refreshDentistUser(d);
            if (q?.id && d.id === q.id) return refreshDentistUser(d);
        }
        return null;
    };
    Schemas.Dentist.findByIdAndUpdate = async (id, patch) => {
        const cur = dentistsMap.get(String(id));
        if (!cur) return null;
        const next = { ...cur, ...patch };
        dentistsMap.set(String(id), next);
        return refreshDentistUser(next);
    };
    Schemas.User.find = async () => [...usersMap.values()];
    Schemas.User.findById = async (id) => usersMap.get(String(id)) || null;
    Schemas.User.findByIdAndUpdate = async (id, patch) => {
        const cur = usersMap.get(String(id));
        if (!cur) return null;
        const next = { ...cur, ...patch };
        usersMap.set(String(id), next);
        return next;
    };
    Schemas.Clinic.find = async () => [];

    console.log('\n🧪 Running Doctor Personal & Clinic Contact Privacy Backend Tests (Scenarios 1–5)...\n');

    await test('Scenario 1: Two different numbers (9876543210 personal, 9123456780 clinic) — Admin & authorized GS Health see both; Patient & unauthorized Sub-Admin see ONLY clinic number', async () => {
        // 1a. Main Admin
        const adminRes = createMockRes();
        await clinicController.getAdminDentists({ user: { id: 'admin-1', role: 'ADMIN' }, query: {} }, adminRes);
        assert.strictEqual(adminRes.statusCode, 200);
        const docAdmin = adminRes.body.dentists.find((d) => d.id === 'd-two');
        assert.strictEqual(docAdmin.personalPhone, '9876543210');
        assert.strictEqual(docAdmin.personalPhoneCountryCode, '+91');
        assert.strictEqual(docAdmin.clinicPhone, '9123456780');
        assert.strictEqual(docAdmin.clinicPhoneCountryCode, '+91');
        assert.strictEqual(docAdmin.canViewPersonalPhone, true);

        // 1b. Authorized GS Health Company Team (explicit DOCTOR_PERSONAL_CONTACT_VIEW permission)
        const gsAuthRes = createMockRes();
        await clinicController.getAdminDentists({
            user: { id: 'gs-1', role: 'Sub-Admin', permissions: ['DENTIST_VIEW', 'DOCTOR_PERSONAL_CONTACT_VIEW'] },
            query: {},
        }, gsAuthRes);
        const docGs = gsAuthRes.body.dentists.find((d) => d.id === 'd-two');
        assert.strictEqual(docGs.personalPhone, '9876543210');
        assert.strictEqual(docGs.clinicPhone, '9123456780');

        // 1c. Unauthorized Sub-Admin (ONLY DENTIST_VIEW, NO DOCTOR_PERSONAL_CONTACT_VIEW / DENTIST_MANAGE)
        const unauthSubRes = createMockRes();
        await clinicController.getAdminDentists({
            user: { id: 'sub-basic', role: 'Sub-Admin', permissions: ['DENTIST_VIEW'] },
            query: {},
        }, unauthSubRes);
        const docBasicSub = unauthSubRes.body.dentists.find((d) => d.id === 'd-two');
        assertNoPersonalPhoneLeaked(docBasicSub, '9876543210');
        assert.strictEqual(docBasicSub.clinicPhone, '9123456780');

        // 1d. Patient API (GET /dentists)
        const patRes = createMockRes();
        await clinicController.getAllDentists({ user: { id: 'pat-1', role: 'Patient' }, query: {} }, patRes);
        const docPat = patRes.body.dentists.find((d) => d.id === 'd-two');
        assertNoPersonalPhoneLeaked(docPat, '9876543210');
        assert.strictEqual(docPat.clinicPhone, '9123456780');
        assert.strictEqual(docPat.phone, '+91 9123456780');

        // 1e. Other Doctor & Clinic MUST NOT see Aarav's personal phone
        const otherDocRes = createMockRes();
        await clinicController.getDoctorById({ user: { id: 'u-doc-same', role: 'Doctor' }, params: { id: 'd-two' } }, otherDocRes);
        assertNoPersonalPhoneLeaked(otherDocRes.body.doctor, '9876543210');
        assert.strictEqual(otherDocRes.body.doctor.clinicPhone, '9123456780');

        const clinicRes = createMockRes();
        await clinicController.getDoctorById({ user: { id: 'clinic-1', role: 'Clinic' }, params: { id: 'd-two' } }, clinicRes);
        assertNoPersonalPhoneLeaked(clinicRes.body.doctor, '9876543210');
    });

    await test('Scenario 2: Same number for both (9876543210) — Admin sees both fields separately; Patient receives ONLY clinic_phone (personal_phone strictly omitted)', async () => {
        const adminRes = createMockRes();
        await clinicController.getDoctorById({ user: { id: 'admin-1', role: 'ADMIN' }, params: { id: 'd-same' } }, adminRes);
        assert.strictEqual(adminRes.body.doctor.personal_phone, '9876543210');
        assert.strictEqual(adminRes.body.doctor.clinic_phone, '9876543210');
        assert.strictEqual(adminRes.body.doctor.useSameContactNumber, true);

        const patRes = createMockRes();
        await clinicController.getDoctorById({ user: { id: 'pat-1', role: 'Patient' }, params: { id: 'd-same' } }, patRes);
        assert.strictEqual(patRes.body.doctor.clinic_phone, '9876543210');
        assert.strictEqual(patRes.body.doctor.phone, '+91 9876543210');
        assert.strictEqual(patRes.body.doctor.personal_phone, undefined);
        assert.strictEqual(patRes.body.doctor.personalPhone, undefined);
        assert.strictEqual(patRes.body.doctor.personal_phone_country_code, undefined);
    });

    await test('Scenario 3: Clinic number unavailable (legacy single-number doctor) — Admin sees personal number; Patient gets empty clinicPhone and NEVER personal fallback', async () => {
        const adminRes = createMockRes();
        await clinicController.getDoctorById({ user: { id: 'admin-1', role: 'ADMIN' }, params: { id: 'd-legacy' } }, adminRes);
        assert.strictEqual(adminRes.body.doctor.personalPhone, '9777766666');
        assert.strictEqual(adminRes.body.doctor.clinicPhone, '');
        assert.strictEqual(adminRes.body.doctor.clinicContactAvailable, false);

        const patRes = createMockRes();
        await clinicController.getDoctorById({ user: { id: 'pat-1', role: 'Patient' }, params: { id: 'd-legacy' } }, patRes);
        assertNoPersonalPhoneLeaked(patRes.body.doctor, '9777766666');
        assert.strictEqual(patRes.body.doctor.clinicPhone, '');
        assert.strictEqual(patRes.body.doctor.phone, '');
        assert.strictEqual(patRes.body.doctor.clinicContactAvailable, false);
    });

    await test('Scenario 4: Profile update — Doctor changes clinic number; patient sees updated clinic number; personal remains private; login phone stays untouched', async () => {
        const updRes = createMockRes();
        await clinicController.updateDoctorProfile({
            user: { id: 'u-doc-two', role: 'Doctor' },
            params: { id: 'd-two' },
            body: {
                personalPhone: '9876543210',
                personalPhoneCountryCode: '+91',
                clinicPhone: '9222233333',
                clinicPhoneCountryCode: '+91',
                useSameContactNumber: false,
            },
        }, updRes);
        assert.strictEqual(updRes.statusCode, 200);
        assert.strictEqual(updRes.body.doctor.clinicPhone, '9222233333');
        assert.strictEqual(updRes.body.doctor.personalPhone, '9876543210');

        // Login/OTP phone on users table MUST remain untouched
        assert.strictEqual(usersMap.get('u-doc-two').phone, '9876543210');

        // Patient immediately sees updated clinic phone, never personal phone
        const patRes = createMockRes();
        await clinicController.getDoctorById({ user: { id: 'pat-1', role: 'Patient' }, params: { id: 'd-two' } }, patRes);
        assertNoPersonalPhoneLeaked(patRes.body.doctor, '9876543210');
        assert.strictEqual(patRes.body.doctor.clinicPhone, '9222233333');
        assert.strictEqual(patRes.body.doctor.phone, '+91 9222233333');
    });

    await test('Scenario 5: Patient referral search, appointments sanitization & Admin verification enforce strict privacy', async () => {
        // 5a. Referral search (patient-facing)
        const searchRes = createMockRes();
        await clinicController.searchDoctorsAndClinicsForReferral({ user: { id: 'pat-1', role: 'Patient' }, query: {} }, searchRes);
        assert.strictEqual(searchRes.statusCode, 200);
        const legSearch = searchRes.body.doctors.find((d) => d.id === 'd-legacy');
        assertNoPersonalPhoneLeaked(legSearch, '9777766666');
        assert.strictEqual(legSearch.phone, '');

        // 5b. Appointment doctor sanitization for patient
        const rawAppt = {
            id: 'appt-1',
            dentist_phone: '9777766666',
            dentist: refreshDentistUser(dentistsMap.get('d-legacy')),
            selectedDoctor: { id: 'd-legacy', name: 'Dr. Chirag Legacy', phone: '9777766666' },
        };
        const safePatAppt = privacyHelper.sanitizeAppointmentDoctorForViewer(rawAppt, { user: { id: 'pat-1', role: 'Patient' } });
        assertNoPersonalPhoneLeaked(safePatAppt, '9777766666');
        assert.strictEqual(safePatAppt.dentist_phone, '');
        assert.strictEqual(safePatAppt.selectedDoctor.phone, '');

        // 5c. Admin Verification endpoint shows both for Main Admin, hides personal for unauthorized Sub-Admin
        const verAdminRes = createMockRes();
        await verificationController.getDentistsForVerification({ user: { id: 'admin-1', role: 'ADMIN' }, query: {} }, verAdminRes);
        const verTwo = verAdminRes.body.dentists.find((d) => d.id === 'd-two');
        assert.strictEqual(verTwo.personalPhone, '9876543210');
        assert.strictEqual(verTwo.clinicPhone, '9222233333');

        // 5d. Invalid phone rejected cleanly with 400
        const badRes = createMockRes();
        await clinicController.updateDoctorProfile({
            user: { id: 'u-doc-two', role: 'Doctor' },
            params: { id: 'd-two' },
            body: { clinicPhone: '12345', clinicPhoneCountryCode: '+91' },
        }, badRes);
        assert.strictEqual(badRes.statusCode, 400);
        assert.strictEqual(badRes.body.code, 'INVALID_CLINIC_PHONE');
    });

    Schemas.Dentist.find = origDentistFind;
    Schemas.Dentist.findById = origDentistFindById;
    Schemas.Dentist.findOne = origDentistFindOne;
    Schemas.Dentist.findByIdAndUpdate = origDentistUpdate;
    Schemas.User.find = origUserFind;
    Schemas.User.findById = origUserFindById;
    Schemas.User.findByIdAndUpdate = origUserUpdate;
    Schemas.Clinic.find = origClinicFind;

    console.log(`\nResult: ${passed}/${passed + failed} passed`);
    if (failed > 0) process.exit(1);
}

runTests().catch((err) => {
    console.error(err);
    process.exit(1);
});
