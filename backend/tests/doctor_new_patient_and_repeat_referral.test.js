const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_doc_new_patient_repeat_ref_secret_001';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://test.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'test-anon-key';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'test-service-role-key';

const supabaseConfig = require('../src/config/supabase');

const IDS = {
    docAUser: '11111111-1111-4111-8111-111111111101',
    docADentist: '11111111-1111-4111-8111-111111111201',
    docBUser: '22222222-2222-4222-8222-222222222102',
    docBDentist: '22222222-2222-4222-8222-222222222202',
    specUser: '33333333-3333-4333-8333-333333333103',
    specDentist: '33333333-3333-4333-8333-333333333203',
    patAssociated: '44444444-4444-4444-8444-444444444101',
    patDocB: '55555555-5555-4555-8555-555555555102',
    patSelfReferrer: '66666666-6666-4666-8666-666666666103',
    clinic: '88888888-8888-4888-8888-888888888101',
};

const dbState = {
    users: [
        { id: IDS.docAUser, name: 'Dr. Alpha One', email: 'doca@gshealth.test', phone: '9000000001', role: 'DOCTOR', status: 'ACTIVE', city: 'Hyderabad' },
        { id: IDS.docBUser, name: 'Dr. Beta Two', email: 'docb@gshealth.test', phone: '9000000002', role: 'DOCTOR', status: 'ACTIVE', city: 'Bengaluru' },
        { id: IDS.specUser, name: 'Dr. Specialist Target', email: 'spec@gshealth.test', phone: '9000000003', role: 'DOCTOR', status: 'ACTIVE', city: 'Hyderabad' },
        { id: IDS.patAssociated, name: 'Aarav Associated', email: 'aarav@gshealth.test', phone: '9876501111', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', pincode: '500081', age: '32', gender: 'Male' },
        { id: IDS.patDocB, name: 'Bhavna OtherDoc', email: 'bhavna@gshealth.test', phone: '9876502222', role: 'Patient', status: 'ACTIVE', city: 'Bengaluru', pincode: '560038', age: '29', gender: 'Female' },
        { id: IDS.patSelfReferrer, name: 'Kavya Patient', email: 'kavya@gshealth.test', phone: '9876503333', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad', pincode: '500034', age: '28', gender: 'Female' },
    ],
    dentists: [
        { id: IDS.docADentist, user_id: IDS.docAUser, name: 'Dr. Alpha One', speciality: 'General Medicine', clinic_id: IDS.clinic, availability_status: 'Available', is_available: true, city: 'Hyderabad' },
        { id: IDS.docBDentist, user_id: IDS.docBUser, name: 'Dr. Beta Two', speciality: 'Dermatology', availability_status: 'Available', is_available: true, city: 'Bengaluru' },
        { id: IDS.specDentist, user_id: IDS.specUser, name: 'Dr. Specialist Target', speciality: 'Cardiology', clinic_name: 'Metro Heart Centre', clinic_address: 'Banjara Hills Road 12', availability_status: 'Available', is_available: true, city: 'Hyderabad', pincode: '500034' },
    ],
    clinics: [
        { id: IDS.clinic, clinic_name: 'Alpha Care Clinic', location: 'Madhapur', city: 'Hyderabad', pincode: '500081', phone: '9000000099' },
    ],
    appointments: [
        { id: 'appt-a1', patient_id: IDS.patAssociated, dentist_id: IDS.docADentist, status: 'Confirmed', appointment_date: '2026-12-20', time_slot: '10:00 AM' },
    ],
    patient_problem_requests: [
        { id: 'pr-b1', patient_id: IDS.patDocB, patient_name: 'Bhavna OtherDoc', patient_phone: '9876502222', suggested_dentist_id: IDS.docBDentist, status: 'Assigned', city: 'Bengaluru', pincode: '560038' },
    ],
    dentist_suggestions: [],
    patient_doctors: [],
    medical_records: [],
    notifications: [],
    referrals: [],
};

function makeQueryBuilder(table) {
    const filters = [];
    let pendingInsert = null;
    let pendingUpdate = null;

    const matches = (row) => filters.every((f) => {
        if (f.type === 'eq') return String(row[f.col] ?? '') === String(f.val ?? '');
        if (f.type === 'in') return f.vals.map(String).includes(String(row[f.col] ?? ''));
        if (f.type === 'ilike') {
            const needle = String(f.val ?? '').replace(/%/g, '').toLowerCase();
            return String(row[f.col] ?? '').toLowerCase() === needle ||
                String(row[f.col] ?? '').toLowerCase().includes(needle);
        }
        if (f.type === 'or') {
            return f.expr.split(',').some((clause) => {
                const m = clause.trim().match(/^(\w+)\.(eq|ilike)\.(.+)$/);
                if (!m) return false;
                if (m[2] === 'ilike') {
                    return String(row[m[1]] ?? '').toLowerCase() === m[3].toLowerCase();
                }
                return String(row[m[1]] ?? '') === m[3];
            });
        }
        return true;
    });

    const execute = async (singleMode = null) => {
        const list = dbState[table] || [];
        if (pendingInsert) {
            const items = Array.isArray(pendingInsert) ? pendingInsert : [pendingInsert];
            const inserted = items.map((item, idx) => {
                const n = list.length + idx + 1;
                const hex = String(n).padStart(12, '0');
                const row = {
                    id: item.id || `99999999-9999-4999-8999-${hex}`,
                    created_at: new Date().toISOString(),
                    updated_at: new Date().toISOString(),
                    ...item,
                };
                list.push(row);
                return { ...row };
            });
            return { data: singleMode ? (inserted[0] || null) : inserted, error: null };
        }
        if (pendingUpdate) {
            const updated = [];
            for (const row of list) {
                if (matches(row)) {
                    Object.assign(row, pendingUpdate);
                    updated.push({ ...row });
                }
            }
            return { data: singleMode ? (updated[0] || null) : updated, error: null };
        }
        const result = list.filter(matches).map((r) => ({ ...r }));
        return { data: singleMode ? (result[0] || null) : result, error: null };
    };

    const builder = {
        select() { return builder; },
        eq(col, val) { filters.push({ type: 'eq', col, val }); return builder; },
        in(col, vals) { filters.push({ type: 'in', col, vals: Array.isArray(vals) ? vals : [vals] }); return builder; },
        ilike(col, val) { filters.push({ type: 'ilike', col, val }); return builder; },
        or(expr) { filters.push({ type: 'or', expr }); return builder; },
        order() { return builder; },
        limit() { return builder; },
        insert(payload) { pendingInsert = payload; return builder; },
        upsert(payload) { pendingInsert = payload; return builder; },
        update(payload) { pendingUpdate = payload; return builder; },
        maybeSingle() { return execute('maybeSingle'); },
        single() { return execute('single'); },
        then(resolve, reject) { return execute(null).then(resolve, reject); },
    };
    return builder;
}

const origFrom = supabaseConfig.supabaseAdmin.from.bind(supabaseConfig.supabaseAdmin);
supabaseConfig.supabaseAdmin.from = (table) => {
    if (Object.prototype.hasOwnProperty.call(dbState, table)) {
        return makeQueryBuilder(table);
    }
    return origFrom(table);
};

const origGetUser = supabaseConfig.supabase.auth.getUser.bind(supabaseConfig.supabase.auth);
supabaseConfig.supabase.auth.getUser = async () => ({ data: { user: null }, error: { message: 'use jwt' } });

const app = require('../src/app');

function requestJson(server, { method, path, token, body }) {
    return new Promise((resolve, reject) => {
        const addr = server.address();
        const payload = body ? JSON.stringify(body) : null;
        const headers = { 'Content-Type': 'application/json' };
        if (token) headers.Authorization = `Bearer ${token}`;
        if (payload) headers['Content-Length'] = Buffer.byteLength(payload);

        const req = http.request(
            { hostname: '127.0.0.1', port: addr.port, path, method, headers },
            (res) => {
                let raw = '';
                res.on('data', (chunk) => { raw += chunk; });
                res.on('end', () => {
                    let json = {};
                    try { json = JSON.parse(raw); } catch (_) { }
                    resolve({ status: res.statusCode, body: json });
                });
            }
        );
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

test('Doctor Refer -> Specialist: existing patient, new unregistered patient, duplicate pending block, repeat after Completed, history preservation, and Patient flow', async () => {
    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    const docAToken = jwt.sign({ id: IDS.docAUser, role: 'DOCTOR' }, process.env.JWT_SECRET);
    const specToken = jwt.sign({ id: IDS.specUser, role: 'DOCTOR' }, process.env.JWT_SECRET);
    const patientToken = jwt.sign({ id: IDS.patSelfReferrer, role: 'Patient' }, process.env.JWT_SECRET);

    try {
        const initialUserCount = dbState.users.length;

        // 1. Existing associated patient referral succeeds and preserves existing behavior
        const existingRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: docAToken,
            body: {
                referredPatientId: IDS.patAssociated,
                referredPatientName: 'Aarav Associated',
                referredPatientMobile: '9876501111',
                referredPatientAge: '32',
                referredPatientGender: 'Male',
                referredPatientCity: 'Hyderabad',
                referredPatientPincode: '500081',
                referredPatientLocation: 'Madhapur',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'Existing associated patient consult',
                doctorId: IDS.specDentist,
            },
        });
        assert.equal(existingRes.status, 201, JSON.stringify(existingRes.body));
        assert.equal(existingRes.body.referral.referredPatientId, IDS.patAssociated);
        assert.equal(existingRes.body.referral.referrerPatientId, IDS.docAUser);
        assert.equal(dbState.users.length, initialUserCount, 'Must not duplicate user for existing patient');

        // 2. Spoofing another doctor's patient ID is still rejected (403)
        const hijackById = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: docAToken,
            body: {
                referredPatientId: IDS.patDocB,
                referredPatientName: 'Bhavna OtherDoc',
                referredPatientMobile: '9876502222',
                referredPatientAge: '29',
                referredPatientGender: 'Female',
                referredPatientCity: 'Bengaluru',
                referredPatientPincode: '560038',
                referredPatientLocation: 'Bengaluru',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'Cross-doctor ID tampering attempt',
                doctorId: IDS.specDentist,
            },
        });
        assert.equal(hijackById.status, 403);

        // 3. New unregistered person (never registered in GS Health, not in doctor's patient list)
        const unregisteredMobile = '9988776655';
        const newUnregRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: docAToken,
            body: {
                referredPatientName: 'Vikram Unregistered',
                referredPatientMobile: unregisteredMobile,
                referredPatientAge: '45',
                referredPatientGender: 'Male',
                referredPatientCity: 'Not specified',
                referredPatientPincode: '000000',
                referredPatientLocation: 'Not specified',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'Walk-in chest pain evaluation',
                doctorId: IDS.specDentist,
                autoCreateReferredPatient: false,
                isNewPatientReferral: true,
            },
        });
        assert.equal(newUnregRes.status, 201, `Expected 201 for new unregistered person, got ${newUnregRes.status}: ${JSON.stringify(newUnregRes.body)}`);
        const firstNewRefId = newUnregRes.body.referral.id;
        assert.equal(newUnregRes.body.referral.referredPatientName, 'Vikram Unregistered');
        assert.equal(newUnregRes.body.referral.referredPatientMobile, unregisteredMobile);
        assert.equal(newUnregRes.body.referral.referrerPatientId, IDS.docAUser);
        assert.equal(newUnregRes.body.referral.doctorId, IDS.specDentist);
        assert.equal(newUnregRes.body.referral.status, 'Pending');
        assert.equal(dbState.users.length, initialUserCount, 'Must NOT create unnecessary duplicate/synthetic user accounts for doctor new patient referral');

        // 4. Duplicate Pending referral for same person & same specialist is rejected (409 Conflict)
        const dupPendingRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: docAToken,
            body: {
                referredPatientName: 'Vikram Unregistered',
                referredPatientMobile: unregisteredMobile,
                referredPatientAge: '45',
                referredPatientGender: 'Male',
                referredPatientCity: 'Not specified',
                referredPatientPincode: '000000',
                referredPatientLocation: 'Not specified',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'Duplicate pending submission',
                doctorId: IDS.specDentist,
                autoCreateReferredPatient: false,
                isNewPatientReferral: true,
            },
        });
        assert.equal(dupPendingRes.status, 409, `Expected 409 duplicate rejection, got ${dupPendingRes.status}`);
        assert.equal(dupPendingRes.body.isDuplicate, true);

        // 5. Mark previous referral Completed, then repeat referral for SAME person succeeds and preserves history
        const completeRes = await requestJson(server, {
            method: 'PATCH',
            path: `/api/v1/referrals/${firstNewRefId}/status`,
            token: specToken,
            body: { status: 'Completed' },
        });
        assert.equal(completeRes.status, 200, JSON.stringify(completeRes.body));
        assert.equal(completeRes.body.referral.status, 'Completed');

        const repeatAfterCompletedRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: docAToken,
            body: {
                referredPatientName: 'Vikram Unregistered',
                referredPatientMobile: unregisteredMobile,
                referredPatientAge: '45',
                referredPatientGender: 'Male',
                referredPatientCity: 'Not specified',
                referredPatientPincode: '000000',
                referredPatientLocation: 'Not specified',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'Follow-up repeat specialist evaluation after Completed',
                doctorId: IDS.specDentist,
                autoCreateReferredPatient: false,
                isNewPatientReferral: true,
            },
        });
        assert.equal(repeatAfterCompletedRes.status, 201, `Expected 201 after Completed, got ${repeatAfterCompletedRes.status}: ${JSON.stringify(repeatAfterCompletedRes.body)}`);
        const repeatRefId = repeatAfterCompletedRes.body.referral.id;
        assert.notEqual(repeatRefId, firstNewRefId);
        assert.equal(dbState.users.length, initialUserCount, 'Repeat referral must also not create user accounts');

        // 6. Verify referral history preserves BOTH the Completed referral and new Pending referral
        const myRefsRes = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/referrals/my-referrals',
            token: docAToken,
        });
        assert.equal(myRefsRes.status, 200);
        const vikramRefs = myRefsRes.body.referrals.filter((r) => r.referredPatientMobile === unregisteredMobile);
        assert.equal(vikramRefs.length, 2, 'Both Completed and new repeat referral must be preserved in history');
        assert.ok(vikramRefs.some((r) => r.id === firstNewRefId && r.status === 'Completed'));
        assert.ok(vikramRefs.some((r) => r.id === repeatRefId && r.status === 'Pending'));

        const specInboxRes = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/referrals/doctor',
            token: specToken,
        });
        assert.equal(specInboxRes.status, 200);
        const inboxVikram = specInboxRes.body.referrals.filter((r) => r.referredPatientMobile === unregisteredMobile);
        assert.equal(inboxVikram.length, 2, 'Specialist inbox must receive both historical Completed and new repeat referral');

        // 7. Existing Patient referral flow remains unchanged (still creates patient user + referral when patient refers)
        const patientFlowRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: patientToken,
            body: {
                referredPatientName: 'Meera Friend',
                referredPatientMobile: '9112233445',
                referredPatientAge: '30',
                referredPatientGender: 'Female',
                referredPatientCity: 'Hyderabad',
                referredPatientPincode: '500034',
                referredPatientLocation: 'Banjara Hills',
                requiredSpecialist: 'Cardiology',
                clinicalComplaint: 'Palpitations checkup',
                doctorId: IDS.specDentist,
            },
        });
        assert.equal(patientFlowRes.status, 201, JSON.stringify(patientFlowRes.body));
        assert.equal(patientFlowRes.body.referral.referrerPatientId, IDS.patSelfReferrer);
        assert.equal(patientFlowRes.body.referral.referredPatientName, 'Meera Friend');
        // 8. Synthetic ref_pat_ ID sent by a quick-select caller for a completed unregistered referral must NOT fail with 400 PATIENT_ACCOUNT_DELETED
        const syntheticRepeatRes = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/referrals',
            token: docAToken,
            body: {
                referredPatientId: `ref_pat_${firstNewRefId}`,
                referredPatientName: 'Vikram Unregistered',
                referredPatientMobile: unregisteredMobile,
                referredPatientAge: '45',
                referredPatientGender: 'Male',
                referredPatientCity: 'Hyderabad',
                referredPatientPincode: '500034',
                referredPatientLocation: 'Banjara Hills',
                requiredSpecialist: 'General Medicine',
                clinicalComplaint: 'Quick-select repeat referral after Completed',
                doctorId: IDS.docBDentist,
                autoCreateReferredPatient: false,
            },
        });
        assert.equal(syntheticRepeatRes.status, 201, `Expected 201 when synthetic ref_pat_ ID is passed, got ${syntheticRepeatRes.status}: ${JSON.stringify(syntheticRepeatRes.body)}`);
        assert.notEqual(syntheticRepeatRes.body.referral.id, firstNewRefId);
        assert.notEqual(syntheticRepeatRes.body.referral.id, repeatRefId);
        assert.equal(syntheticRepeatRes.body.referral.referredPatientName, 'Vikram Unregistered');
        assert.equal(syntheticRepeatRes.body.referral.referredPatientMobile, unregisteredMobile);
        assert.equal(syntheticRepeatRes.body.referral.referredPatientId || null, null);
    } finally {
        supabaseConfig.supabaseAdmin.from = origFrom;
        supabaseConfig.supabase.auth.getUser = origGetUser;
        await new Promise((resolve) => server.close(resolve));
    }
});
