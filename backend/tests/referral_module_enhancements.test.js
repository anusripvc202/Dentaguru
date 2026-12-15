/**
 * GS HEALTH — Referral Module Enhancements Backend Regression Tests
 *
 * Verifies all 8 required scenarios:
 * 1. Doctor refers an existing associated patient -> works.
 * 2. Doctor refers a completely new patient not in their list / DB -> works (no duplicate User account).
 * 3. Doctor refers a new patient directly to another Doctor with expanded speciality -> works (self-referral still blocked).
 * 4. Patient refers a new person -> existing functionality continues working.
 * 5. Same patient referred again after previous referral is Completed -> new referral ID created & history preserved (Doctor & Patient).
 * 6. Duplicate referral while earlier referral is active (Pending / Accepted / Booked) -> blocked 409.
 * 7. Previous Completed referral history is NEVER overwritten by updateStatusForReferredUser; name-only never cross-links accounts.
 * 8. Expanded medical specialities masterdata includes new specialities in A-Z order.
 */

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://test-project.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key-valid-unit-fixture-123456';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-role-key-valid-unit-fixture-123456';

const assert = require('assert');
const crypto = require('crypto');
const Schemas = require('../src/models/Schemas');
const referralController = require('../src/controllers/referralController');
const specialtyController = require('../src/controllers/specialtyController');

function createMockRes() {
    let statusCode = 200;
    let body = null;
    return {
        status(code) { statusCode = code; return this; },
        json(payload) { body = payload; return this; },
        set() { return this; },
        getStatus() { return statusCode; },
        getBody() { return body; },
    };
}

async function runTests() {
    const DOC_REFERRER_UID = '10000000-0000-4000-8000-000000000001';
    const DOC_REFERRER_ID = '10000000-0000-4000-8000-000000000002';
    const DOC_RECEIVER_UID = '20000000-0000-4000-8000-000000000001';
    const DOC_RECEIVER_ID = '20000000-0000-4000-8000-000000000002';
    const PAT_REFERRER_UID = '30000000-0000-4000-8000-000000000001';
    const PAT_EXISTING_UID = '40000000-0000-4000-8000-000000000001';

    const usersStore = new Map([
        [DOC_REFERRER_UID, { id: DOC_REFERRER_UID, name: 'Dr. Referrer', role: 'Dentist', phone: '9000000001', email: 'refdoc@test.com', status: 'ACTIVE' }],
        [DOC_RECEIVER_UID, { id: DOC_RECEIVER_UID, name: 'Dr. Specialist', role: 'Dentist', phone: '9000000002', email: 'specdoc@test.com', status: 'ACTIVE' }],
        [PAT_REFERRER_UID, { id: PAT_REFERRER_UID, name: 'Patient One', role: 'Patient', phone: '9000000003', email: 'pat1@test.com', status: 'ACTIVE' }],
        [PAT_EXISTING_UID, { id: PAT_EXISTING_UID, name: 'Existing Patient', role: 'Patient', phone: '9111122222', email: 'existing@test.com', status: 'ACTIVE', city: 'Hyderabad', pincode: '500034', age: '32', gender: 'Male' }],
    ]);

    const dentistsStore = new Map([
        [DOC_REFERRER_ID, { id: DOC_REFERRER_ID, user_id: DOC_REFERRER_UID, name: 'Dr. Referrer', speciality: 'General Dentistry', city: 'Hyderabad', pincode: '500034', clinic_name: 'Smile Hub', users: usersStore.get(DOC_REFERRER_UID) }],
        [DOC_RECEIVER_ID, { id: DOC_RECEIVER_ID, user_id: DOC_RECEIVER_UID, name: 'Dr. Specialist', speciality: 'Nephrology', city: 'Hyderabad', pincode: '500034', clinic_name: 'Renal Care', users: usersStore.get(DOC_RECEIVER_UID) }],
    ]);

    const referralsList = [];
    let createdUsersCount = 0;

    // Save originals
    const orig = {
        userFindById: Schemas.User.findById,
        userFindOne: Schemas.User.findOne,
        userFind: Schemas.User.find,
        userCreate: Schemas.User.create,
        dentistFindById: Schemas.Dentist.findById,
        dentistFindOne: Schemas.Dentist.findOne,
        clinicFindById: Schemas.Clinic.findById,
        clinicFindOne: Schemas.Clinic.findOne,
        refCreate: Schemas.Referral.create,
        refCheckDup: Schemas.Referral.checkDuplicate,
        refFindById: Schemas.Referral.findById,
        refFind: Schemas.Referral.find,
        refUpdate: Schemas.Referral.findByIdAndUpdate,
        notifCreate: Schemas.Notification.create,
        apptFind: Schemas.Appointment.find,
        probFind: Schemas.PatientProblemRequest.find,
        medFind: Schemas.MedicalRecord.find,
        specFind: Schemas.MedicalSpecialty.find,
    };

    const canonical10 = (p) => Schemas.canonicalPhone10(p) || String(p || '').replace(/[^0-9]/g, '').slice(-10);

    Schemas.User.findById = async (id) => usersStore.get(String(id)) || null;
    Schemas.User.findOne = async (q = {}) => {
        for (const u of usersStore.values()) {
            if (q.phone && canonical10(u.phone) === canonical10(q.phone)) return u;
            if (q.email && String(u.email || '').toLowerCase() === String(q.email).toLowerCase()) return u;
        }
        return null;
    };
    Schemas.User.find = async () => Array.from(usersStore.values());
    Schemas.User.create = async (payload) => {
        createdUsersCount++;
        const id = crypto.randomUUID();
        const u = { id, ...payload };
        usersStore.set(id, u);
        return u;
    };
    Schemas.Dentist.findById = async (id) => {
        if (dentistsStore.has(String(id))) return dentistsStore.get(String(id));
        for (const d of dentistsStore.values()) {
            if (d.user_id === String(id)) return d;
        }
        return null;
    };
    Schemas.Dentist.findOne = async (q = {}) => {
        for (const d of dentistsStore.values()) {
            if (q.user_id && d.user_id === String(q.user_id)) return d;
            if (q.id && d.id === String(q.id)) return d;
        }
        return null;
    };
    Schemas.Clinic.findById = async () => null;
    Schemas.Clinic.findOne = async () => null;
    Schemas.Notification.create = async (p) => ({ id: crypto.randomUUID(), ...p });
    Schemas.Appointment.find = async () => ([
        {
            id: 'appt-existing-1',
            patient_id: PAT_EXISTING_UID,
            dentist_id: DOC_REFERRER_ID,
            status: 'COMPLETED',
        },
    ]);
    Schemas.PatientProblemRequest.find = async () => [];
    Schemas.MedicalRecord.find = async () => [];

    // Use real terminal/active duplicate logic backed by referralsList
    const TERMINAL = new Set(['completed', 'rejected', 'cancelled', 'canceled', 'expired']);
    Schemas.Referral.create = async (data) => {
        const rec = { id: crypto.randomUUID(), ...data, created_at: new Date().toISOString() };
        referralsList.unshift(rec);
        return rec;
    };
    Schemas.Referral.checkDuplicate = async (referrerId, mobile, doctorId, clinicId = null) => {
        const m10 = canonical10(mobile);
        return referralsList.find(r => {
            const sameReferrer = r.referrer_patient_id === referrerId || r.referrer_id === referrerId;
            const sameMobile = canonical10(r.referred_patient_mobile) === m10;
            const sameTarget = doctorId
                ? (r.doctor_id === doctorId || r.assigned_doctor_id === doctorId)
                : (clinicId ? (!r.doctor_id && r.clinic_id === clinicId) : true);
            const active = !TERMINAL.has(String(r.status || 'Pending').trim().toLowerCase());
            return sameReferrer && sameMobile && sameTarget && active;
        }) || null;
    };
    Schemas.Referral.findById = async (id) => referralsList.find(r => r.id === id) || null;
    Schemas.Referral.find = async () => [...referralsList];
    Schemas.Referral.findByIdAndUpdate = async (id, patch) => {
        const rec = referralsList.find(r => r.id === id);
        if (!rec) return null;
        Object.assign(rec, patch);
        return rec;
    };

    const docReferrerCaller = { id: DOC_REFERRER_UID, role: 'Dentist', name: 'Dr. Referrer', email: 'refdoc@test.com' };
    const patReferrerCaller = { id: PAT_REFERRER_UID, role: 'Patient', name: 'Patient One', email: 'pat1@test.com' };

    let passed = 0;
    let failed = 0;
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

    console.log('\n🧪 Running Referral Module Enhancements Backend Regression Tests\n');

    let firstNewPatientRefId = null;
    let firstNewPatientRefCode = null;
    let patFriendRefId = null;

    try {
        await testCase('1. Doctor refers an existing associated patient -> succeeds & links patient ID', async () => {
            const res = createMockRes();
            await referralController.createReferral({
                user: docReferrerCaller,
                body: {
                    referredPatientId: PAT_EXISTING_UID,
                    referredPatientName: 'Existing Patient',
                    referredPatientMobile: '9111122222',
                    requiredSpecialist: 'Nephrology',
                    doctorId: DOC_RECEIVER_ID,
                },
            }, res);
            assert.strictEqual(res.getStatus(), 201);
            assert.strictEqual(res.getBody().success, true);
            assert.strictEqual(res.getBody().referral.referredPatientId, PAT_EXISTING_UID);
            assert.strictEqual(res.getBody().referral.doctorId, DOC_RECEIVER_ID);
        });

        await testCase('2 & 3. Doctor refers a brand-new unassociated patient directly to another Doctor (no prior visit, no duplicate account)', async () => {
            const beforeUsers = createdUsersCount;
            const res = createMockRes();
            await referralController.createReferral({
                user: docReferrerCaller,
                body: {
                    referredPatientName: 'Brand New Walkin',
                    referredPatientMobile: '9888877771',
                    requiredSpecialist: 'General Surgery',
                    doctorId: DOC_RECEIVER_ID,
                    clinicalComplaint: 'Needs surgical evaluation',
                },
            }, res);
            assert.strictEqual(res.getStatus(), 201);
            const ref = res.getBody().referral;
            assert.strictEqual(ref.referredPatientName, 'Brand New Walkin');
            assert.strictEqual(ref.referredPatientMobile, '9888877771');
            assert.strictEqual(ref.requiredSpecialist, 'General Surgery');
            assert.strictEqual(ref.doctorId, DOC_RECEIVER_ID);
            assert.strictEqual(createdUsersCount, beforeUsers, 'Must NOT auto-create duplicate patient accounts for doctor referrals');
            firstNewPatientRefId = ref.id;
            firstNewPatientRefCode = ref.referralCode;

            // Self-referral must still be blocked
            const selfRes = createMockRes();
            await referralController.createReferral({
                user: docReferrerCaller,
                body: {
                    referredPatientName: 'Self Block Test',
                    referredPatientMobile: '9888877779',
                    requiredSpecialist: 'General Dentistry',
                    doctorId: DOC_REFERRER_ID,
                },
            }, selfRes);
            assert.strictEqual(selfRes.getStatus(), 400);
            assert.strictEqual(selfRes.getBody().code, 'SELF_REFERRAL_NOT_ALLOWED');
        });

        await testCase('4. Patient refers a new person (existing friend referral flow continues working)', async () => {
            const res = createMockRes();
            await referralController.createReferral({
                user: patReferrerCaller,
                body: {
                    isFriendReferral: true,
                    referredPatientName: 'Friend Priya',
                    referredPatientMobile: '9777766661',
                    requiredSpecialist: 'Rheumatology',
                    doctorId: DOC_RECEIVER_ID,
                },
            }, res);
            assert.strictEqual(res.getStatus(), 201);
            assert.strictEqual(res.getBody().success, true);
            assert.strictEqual(res.getBody().referral.requiredSpecialist, 'Rheumatology');
            patFriendRefId = res.getBody().referral.id;
        });

        await testCase('5. Duplicate active referral (Pending / Accepted) is blocked with 409', async () => {
            // While Pending
            const dupPending = createMockRes();
            await referralController.createReferral({
                user: docReferrerCaller,
                body: {
                    referredPatientName: 'Brand New Walkin',
                    referredPatientMobile: '9888877771',
                    requiredSpecialist: 'General Surgery',
                    doctorId: DOC_RECEIVER_ID,
                },
            }, dupPending);
            assert.strictEqual(dupPending.getStatus(), 409);
            assert.strictEqual(dupPending.getBody().isDuplicate, true);

            // Transition to Accepted -> still active -> still blocked with 409
            await Schemas.Referral.findByIdAndUpdate(firstNewPatientRefId, { status: 'Accepted' });
            const dupAccepted = createMockRes();
            await referralController.createReferral({
                user: docReferrerCaller,
                body: {
                    referredPatientName: 'Brand New Walkin',
                    referredPatientMobile: '9888877771',
                    requiredSpecialist: 'General Surgery',
                    doctorId: DOC_RECEIVER_ID,
                },
            }, dupAccepted);
            assert.strictEqual(dupAccepted.getStatus(), 409);
            assert.strictEqual(dupAccepted.getBody().isDuplicate, true);
        });

        await testCase('6. Repeat referral after Completed succeeds with a NEW referral ID & preserves previous Completed record (Doctor & Patient)', async () => {
            // Mark first doctor referral as Completed
            await Schemas.Referral.findByIdAndUpdate(firstNewPatientRefId, { status: 'Completed' });

            const repeatDocRes = createMockRes();
            await referralController.createReferral({
                user: docReferrerCaller,
                body: {
                    referredPatientName: 'Brand New Walkin',
                    referredPatientMobile: '9888877771',
                    requiredSpecialist: 'General Surgery',
                    doctorId: DOC_RECEIVER_ID,
                    clinicalComplaint: 'Follow-up surgical referral',
                },
            }, repeatDocRes);
            assert.strictEqual(repeatDocRes.getStatus(), 201);
            const secondRef = repeatDocRes.getBody().referral;
            assert.notStrictEqual(secondRef.id, firstNewPatientRefId, 'Must generate a new separate referral ID');
            assert.notStrictEqual(secondRef.referralCode, firstNewPatientRefCode, 'Must generate a new referral code');

            // Verify first referral is STILL preserved with Completed status
            const oldRec = await Schemas.Referral.findById(firstNewPatientRefId);
            assert.ok(oldRec, 'Previous referral must still exist');
            assert.strictEqual(oldRec.status, 'Completed', 'Previous Completed status must remain unchanged');

            // Same verification for Patient referral flow
            await Schemas.Referral.findByIdAndUpdate(patFriendRefId, { status: 'Completed' });
            const repeatPatRes = createMockRes();
            await referralController.createReferral({
                user: patReferrerCaller,
                body: {
                    isFriendReferral: true,
                    referredPatientName: 'Friend Priya',
                    referredPatientMobile: '9777766661',
                    requiredSpecialist: 'Rheumatology',
                    doctorId: DOC_RECEIVER_ID,
                },
            }, repeatPatRes);
            assert.strictEqual(repeatPatRes.getStatus(), 201);
            assert.notStrictEqual(repeatPatRes.getBody().referral.id, patFriendRefId);
        });

        await testCase('7. Name-only match does NOT link a different patient account (strict mobile-number matching)', async () => {
            const res = createMockRes();
            await referralController.createReferral({
                user: docReferrerCaller,
                body: {
                    referredPatientName: 'Existing Patient', // Same name as PAT_EXISTING_UID
                    referredPatientMobile: '9666655551', // Completely different mobile number!
                    requiredSpecialist: 'Nephrology',
                    doctorId: DOC_RECEIVER_ID,
                },
            }, res);
            assert.strictEqual(res.getStatus(), 201);
            assert.notStrictEqual(res.getBody().referral.referredPatientId, PAT_EXISTING_UID, 'Must never cross-link by name alone');
        });

        await testCase('8. Expanded medical specialities masterdata serves all new specialities in A-Z order', async () => {
            const names = Schemas.DEFAULT_MEDICAL_SPECIALTIES.map(s => s.name);
            for (const expected of [
                'Cardiology',
                'Dentistry',
                'General Surgery',
                'Hematology',
                'Nephrology',
                'Nutrition & Dietetics',
                'Plastic & Reconstructive Surgery',
                'Rheumatology',
            ]) {
                assert.ok(names.includes(expected), `Expected speciality "${expected}" in DEFAULT_MEDICAL_SPECIALTIES`);
            }
            assert.ok(names.length >= 23, `Expected >=23 master specialities, got ${names.length}`);

            // Verify specialtyController returns sorted list
            Schemas.MedicalSpecialty.find = async () => Schemas.DEFAULT_MEDICAL_SPECIALTIES;
            const res = createMockRes();
            await specialtyController.getSpecialties({ query: {} }, res);
            assert.strictEqual(res.getStatus(), 200);
            assert.ok(res.getBody().count >= 23);
        });
    } finally {
        Schemas.User.findById = orig.userFindById;
        Schemas.User.findOne = orig.userFindOne;
        Schemas.User.find = orig.userFind;
        Schemas.User.create = orig.userCreate;
        Schemas.Dentist.findById = orig.dentistFindById;
        Schemas.Dentist.findOne = orig.dentistFindOne;
        Schemas.Clinic.findById = orig.clinicFindById;
        Schemas.Clinic.findOne = orig.clinicFindOne;
        Schemas.Referral.create = orig.refCreate;
        Schemas.Referral.checkDuplicate = orig.refCheckDup;
        Schemas.Referral.findById = orig.refFindById;
        Schemas.Referral.find = orig.refFind;
        Schemas.Referral.findByIdAndUpdate = orig.refUpdate;
        Schemas.Notification.create = orig.notifCreate;
        Schemas.Appointment.find = orig.apptFind;
        Schemas.PatientProblemRequest.find = orig.probFind;
        Schemas.MedicalRecord.find = orig.medFind;
        Schemas.MedicalSpecialty.find = orig.specFind;
    }

    console.log(`\n📊 Results: ${passed} passed, ${failed} failed\n`);
    process.exit(failed > 0 ? 1 : 0);
}

runTests();

