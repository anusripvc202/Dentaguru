const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_doc_patient_referrals_referrer_details_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');

const IDS = {
    receivingDocUser: '10101010-1010-4010-8010-101010101001',
    receivingDocDentist: '10101010-1010-4010-8010-101010101002',
    otherDocUser: '20202020-2020-4020-8020-202020202001',
    otherDocDentist: '20202020-2020-4020-8020-202020202002',
    refDocAlphaUser: '30303030-3030-4030-8030-303030303001',
    refDocAlphaDentist: '30303030-3030-4030-8030-303030303002',
    refDocBetaUser: '30303030-3030-4030-8030-303030303003',
    refDocBetaDentist: '30303030-3030-4030-8030-303030303004',
    clinicUser: '40404040-4040-4040-8040-404040404001',
    clinicRecord: '40404040-4040-4040-8040-404040404002',
    clinicDirectRecord: '40404040-4040-4040-8040-404040404003',
    patReferrerUser: '50505050-5050-4050-8050-505050505001',
    patUnrelatedUser: '50505050-5050-4050-8050-505050505099',
    deletedReferrerId: '60606060-6060-4060-8060-606060606099',
    refDoctorByUserId: '70707070-7070-4070-8070-707070707001',
    refDoctorByDentistId: '70707070-7070-4070-8070-707070707002',
    refClinicByUserId: '70707070-7070-4070-8070-707070707003',
    refClinicByClinicId: '70707070-7070-4070-8070-707070707004',
    refPatient: '70707070-7070-4070-8070-707070707005',
    refLegacyNull: '70707070-7070-4070-8070-707070707006',
    refLegacyDeleted: '70707070-7070-4070-8070-707070707007',
    refCorruptedSelfDoc: '70707070-7070-4070-8070-707070707008',
};

const dbState = {
    users: [
        { id: IDS.receivingDocUser, name: 'Dr. Target Specialist', email: 'target@gshealth.test', phone: '9000000099', role: 'DOCTOR', status: 'ACTIVE', city: 'Hyderabad' },
        { id: IDS.otherDocUser, name: 'Dr. Unauthorized Peer', email: 'other@gshealth.test', phone: '9000000088', role: 'DOCTOR', status: 'ACTIVE', city: 'Bengaluru' },
        { id: IDS.refDocAlphaUser, name: 'Alpha One', email: 'alpha@gshealth.test', phone: '9000000001', role: 'DOCTOR', status: 'ACTIVE', city: 'Hyderabad' },
        { id: IDS.refDocBetaUser, name: 'Dr. Beta Two', email: 'beta@gshealth.test', phone: '9000000002', role: 'Dentist', status: 'ACTIVE', city: 'Pune' },
        { id: IDS.clinicUser, name: 'Smile Care Admin', email: 'smilecare@gshealth.test', phone: '9000000022', role: 'Clinic', status: 'ACTIVE', city: 'Hyderabad' },
        { id: IDS.patReferrerUser, name: 'Ananya Sharma', email: 'ananya@gshealth.test', phone: '9876503333', role: 'Patient', status: 'ACTIVE', city: 'Hyderabad' },
        { id: IDS.patUnrelatedUser, name: 'Stranger Patient', email: 'stranger@gshealth.test', phone: '9876509999', role: 'Patient', status: 'ACTIVE', city: 'Chennai' },
    ],
    dentists: [
        { id: IDS.receivingDocDentist, user_id: IDS.receivingDocUser, name: 'Dr. Target Specialist', speciality: 'Cardiology', qualifications: 'MBBS, MD, DM', clinic_name: 'Metro Heart Centre', city: 'Hyderabad' },
        { id: IDS.otherDocDentist, user_id: IDS.otherDocUser, name: 'Dr. Unauthorized Peer', speciality: 'Dermatology', qualifications: 'MBBS, MD', clinic_name: 'Skin Clinic', city: 'Bengaluru' },
        { id: IDS.refDocAlphaDentist, user_id: IDS.refDocAlphaUser, name: 'Alpha One', speciality: 'General Medicine', qualifications: 'MBBS, MD', clinic_name: 'Alpha Care Clinic', city: 'Hyderabad' },
        { id: IDS.refDocBetaDentist, user_id: IDS.refDocBetaUser, name: 'Dr. Beta Two', speciality: 'Orthopedics', qualifications: 'MBBS, MS', clinic_name: 'Beta Ortho Clinic', city: 'Pune' },
    ],
    clinics: [
        { id: IDS.clinicRecord, user_id: IDS.clinicUser, clinic_name: 'Smile Care Clinic', phone: '9000000022', email: 'desk@smilecare.test', city: 'Hyderabad', status: 'ACTIVE' },
        { id: IDS.clinicDirectRecord, user_id: null, clinic_name: 'Direct Wellness Clinic', phone: '9000000023', email: 'info@directwellness.test', city: 'Mumbai', status: 'ACTIVE' },
    ],
    referrals: [
        {
            id: IDS.refDoctorByUserId,
            referrer_patient_id: IDS.refDocAlphaUser,
            referrer_id: IDS.refDocAlphaUser,
            referred_patient_name: 'Aarav Rao',
            referred_patient_mobile: '9876501111',
            doctor_id: IDS.receivingDocDentist,
            assigned_doctor_id: IDS.receivingDocDentist,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Intermittent chest discomfort',
            status: 'Pending',
            referral_code: 'REF-DOC-001',
            created_at: '2026-11-29T10:00:00.000Z',
        },
        {
            id: IDS.refDoctorByDentistId,
            referrer_patient_id: IDS.refDocBetaDentist,
            referrer_id: IDS.refDocBetaDentist,
            referred_patient_name: 'Bhavna Nair',
            referred_patient_mobile: '9876501112',
            doctor_id: IDS.receivingDocDentist,
            assigned_doctor_id: IDS.receivingDocDentist,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Pre-op cardiac clearance',
            status: 'Accepted',
            referral_code: 'REF-DOC-002',
            created_at: '2026-11-28T09:30:00.000Z',
        },
        {
            id: IDS.refClinicByUserId,
            referrer_patient_id: IDS.clinicUser,
            referrer_id: IDS.clinicUser,
            referred_patient_name: 'Charan Verma',
            referred_patient_mobile: '9876502222',
            doctor_id: IDS.receivingDocDentist,
            assigned_doctor_id: IDS.receivingDocDentist,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Referred from clinic triage desk',
            status: 'Pending',
            referral_code: 'REF-CLN-001',
            created_at: '2026-11-27T11:15:00.000Z',
        },
        {
            id: IDS.refClinicByClinicId,
            referrer_patient_id: IDS.clinicDirectRecord,
            referrer_id: IDS.clinicDirectRecord,
            referred_patient_name: 'Deepak Joshi',
            referred_patient_mobile: '9876502223',
            doctor_id: IDS.receivingDocDentist,
            assigned_doctor_id: IDS.receivingDocDentist,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Referred by Direct Wellness Clinic',
            status: 'Contacted',
            referral_code: 'REF-CLN-002',
            created_at: '2026-11-26T14:00:00.000Z',
        },
        {
            id: IDS.refPatient,
            referrer_patient_id: IDS.patReferrerUser,
            referrer_id: IDS.patReferrerUser,
            referred_patient_name: 'Esha Kulkarni',
            referred_patient_mobile: '9876504444',
            doctor_id: IDS.receivingDocDentist,
            assigned_doctor_id: IDS.receivingDocDentist,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Friend recommended consultation',
            status: 'Pending',
            referral_code: 'REF-PAT-001',
            created_at: '2026-11-25T16:45:00.000Z',
        },
        {
            id: IDS.refLegacyNull,
            referrer_patient_id: null,
            referrer_id: null,
            referred_patient_name: 'Farhan Legacy',
            referred_patient_mobile: '9876505555',
            doctor_id: IDS.receivingDocDentist,
            assigned_doctor_id: IDS.receivingDocDentist,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Legacy referral with null referrer',
            status: 'Completed',
            referral_code: 'REF-LEG-001',
            created_at: '2026-11-20T08:00:00.000Z',
        },
        {
            id: IDS.refLegacyDeleted,
            referrer_patient_id: IDS.deletedReferrerId,
            referrer_id: IDS.deletedReferrerId,
            referred_patient_name: 'Gauri Orphan',
            referred_patient_mobile: '9876506666',
            doctor_id: IDS.receivingDocDentist,
            assigned_doctor_id: IDS.receivingDocDentist,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Legacy referral with removed referrer user',
            status: 'Pending',
            referral_code: 'REF-LEG-002',
            created_at: '2026-11-19T08:00:00.000Z',
        },
        {
            id: IDS.refCorruptedSelfDoc,
            referrer_patient_id: IDS.receivingDocUser,
            referrer_id: IDS.receivingDocUser,
            referred_patient_name: 'Hari SelfGuard',
            referred_patient_mobile: '9876507777',
            doctor_id: IDS.receivingDocDentist,
            assigned_doctor_id: IDS.receivingDocDentist,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Corrupted legacy row pointing referrer to receiving doctor',
            status: 'Pending',
            referral_code: 'REF-GRD-001',
            created_at: '2026-11-18T08:00:00.000Z',
        },
    ],
    appointments: [],
    patient_problem_requests: [],
    notifications: [],
    districts: [],
    sub_admin_districts: [],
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
            return String(row[f.col] ?? '').toLowerCase().includes(needle);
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
        update(payload) { pendingUpdate = payload; return builder; },
        single() { return execute('single'); },
        maybeSingle() { return execute('maybeSingle'); },
        then(resolve, reject) { return execute(null).then(resolve, reject); },
    };
    return builder;
}

supabaseConfig.supabaseAdmin.from = (table) => makeQueryBuilder(table);
supabaseConfig.supabase.from = (table) => makeQueryBuilder(table);

const app = require('../src/app');

function makeToken(userId, role) {
    return jwt.sign({ id: userId, role }, getJwtSecret(), { expiresIn: '1h' });
}

function requestJson(server, method, path, { token = null, body = null } = {}) {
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
                    let parsed = null;
                    try { parsed = raw ? JSON.parse(raw) : null; } catch (_) { parsed = raw; }
                    resolve({ status: res.statusCode, body: parsed });
                });
            }
        );
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

let server;
let receivingDocToken;
let otherDocToken;
let unrelatedPatientToken;

test.before(async () => {
    receivingDocToken = makeToken(IDS.receivingDocUser, 'DOCTOR');
    otherDocToken = makeToken(IDS.otherDocUser, 'DOCTOR');
    unrelatedPatientToken = makeToken(IDS.patUnrelatedUser, 'Patient');

    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
});

test.after(async () => {
    if (server) {
        await new Promise((resolve) => server.close(resolve));
    }
});

test('1. GET /api/v1/referrals/doctor returns accurate Doctor, Clinic, Patient, and Legacy referral source details', async () => {
    const res = await requestJson(server, 'GET', '/api/v1/referrals/doctor', { token: receivingDocToken });
    assert.equal(res.status, 200);
    assert.equal(res.body.success, true);
    assert.equal(Array.isArray(res.body.referrals), true);

    const byId = new Map(res.body.referrals.map((r) => [r.id, r]));

    // 1a. Doctor-to-Doctor referral (stored by referring doctor user_id)
    const docRef1 = byId.get(IDS.refDoctorByUserId);
    assert.ok(docRef1, 'Doctor-to-doctor referral (by user_id) must be returned');
    assert.equal(docRef1.referredPatientName, 'Aarav Rao');
    assert.equal(docRef1.referredPatientMobile, '9876501111');
    assert.equal(docRef1.referrerType, 'Doctor');
    assert.equal(docRef1.referralSourceType, 'Doctor');
    assert.equal(docRef1.referrerName, 'Dr. Alpha One');
    assert.equal(docRef1.referrerPatientName, 'Dr. Alpha One');
    assert.equal(docRef1.referrerPhone, '9000000001');
    assert.equal(docRef1.referrerPatientPhone, '9000000001');
    assert.notEqual(docRef1.referrerName, 'Dr. Target Specialist');
    assert.notEqual(docRef1.referrerPhone, '9000000099');

    // 1b. Doctor-to-Doctor referral (stored by referring doctor dentists.id)
    const docRef2 = byId.get(IDS.refDoctorByDentistId);
    assert.ok(docRef2, 'Doctor-to-doctor referral (by dentists.id) must be returned');
    assert.equal(docRef2.referrerType, 'Doctor');
    assert.equal(docRef2.referrerName, 'Dr. Beta Two');
    assert.equal(docRef2.referrerPhone, '9000000002');
    assert.equal(docRef2.status, 'Accepted');

    // 1c. Clinic referral (stored by clinic user_id)
    const clinicRef1 = byId.get(IDS.refClinicByUserId);
    assert.ok(clinicRef1, 'Clinic referral (by user_id) must be returned');
    assert.equal(clinicRef1.referredPatientName, 'Charan Verma');
    assert.equal(clinicRef1.referrerType, 'Clinic');
    assert.equal(clinicRef1.referralSourceType, 'Clinic');
    assert.equal(clinicRef1.referrerName, 'Smile Care Clinic');
    assert.equal(clinicRef1.referrerPhone, '9000000022');

    // 1d. Clinic referral (stored by clinics.id directly)
    const clinicRef2 = byId.get(IDS.refClinicByClinicId);
    assert.ok(clinicRef2, 'Clinic referral (by clinics.id) must be returned');
    assert.equal(clinicRef2.referrerType, 'Clinic');
    assert.equal(clinicRef2.referrerName, 'Direct Wellness Clinic');
    assert.equal(clinicRef2.referrerPhone, '9000000023');

    // 1e. Patient / Individual referral
    const patRef = byId.get(IDS.refPatient);
    assert.ok(patRef, 'Patient referral must be returned');
    assert.equal(patRef.referredPatientName, 'Esha Kulkarni');
    assert.equal(patRef.referredPatientMobile, '9876504444');
    assert.equal(patRef.referrerType, 'Patient');
    assert.equal(patRef.referralSourceType, 'Patient');
    assert.equal(patRef.referrerName, 'Ananya Sharma');
    assert.equal(patRef.referrerPhone, '9876503333');
});

test('2. Legacy/missing referrer records return Not Available and NEVER invent data or show receiving doctor', async () => {
    const res = await requestJson(server, 'GET', '/api/v1/referrals/doctor', { token: receivingDocToken });
    assert.equal(res.status, 200);
    const byId = new Map(res.body.referrals.map((r) => [r.id, r]));

    // 2a. Null referrer_patient_id
    const legacyNull = byId.get(IDS.refLegacyNull);
    assert.ok(legacyNull);
    assert.equal(legacyNull.referrerName, 'Not Available');
    assert.equal(legacyNull.referrerPatientName, 'Not Available');
    assert.equal(legacyNull.referrerPhone, '');
    assert.equal(legacyNull.referrerType, 'Other');
    assert.notEqual(legacyNull.referrerName.toLowerCase(), 'patient referrer');

    // 2b. Deleted/missing referrer UUID
    const legacyDeleted = byId.get(IDS.refLegacyDeleted);
    assert.ok(legacyDeleted);
    assert.equal(legacyDeleted.referrerName, 'Not Available');
    assert.equal(legacyDeleted.referrerPhone, '');
    assert.equal(legacyDeleted.referrerType, 'Other');

    // 2c. Corrupted row where referrer_patient_id == receiving doctor user_id
    const selfGuard = byId.get(IDS.refCorruptedSelfDoc);
    assert.ok(selfGuard);
    assert.equal(selfGuard.referrerName, 'Not Available');
    assert.equal(selfGuard.referrerPhone, '');
    assert.equal(selfGuard.referrerType, 'Other');
    assert.notEqual(selfGuard.referrerName, 'Dr. Target Specialist');
    assert.notEqual(selfGuard.referrerPhone, '9000000099');
});

test('3. GET /api/v1/referrals/:referralId returns full referrer source details for authorized receiving doctor', async () => {
    const res = await requestJson(server, 'GET', `/api/v1/referrals/${IDS.refDoctorByUserId}`, { token: receivingDocToken });
    assert.equal(res.status, 200);
    assert.equal(res.body.success, true);
    assert.equal(res.body.referral.referrerType, 'Doctor');
    assert.equal(res.body.referral.referrerName, 'Dr. Alpha One');
    assert.equal(res.body.referral.referrerPhone, '9000000001');
});

test('4. RBAC & Authentication: unauthenticated and unauthorized callers cannot access doctor referrals or phone numbers', async () => {
    // Unauthenticated -> 401
    const unauthList = await requestJson(server, 'GET', '/api/v1/referrals/doctor');
    assert.equal(unauthList.status, 401);

    const unauthSingle = await requestJson(server, 'GET', `/api/v1/referrals/${IDS.refDoctorByUserId}`);
    assert.equal(unauthSingle.status, 401);

    // Other doctor trying to query receiving doctor's referrals via ?doctorId -> 403
    const otherDocList = await requestJson(
        server,
        'GET',
        `/api/v1/referrals/doctor?doctorId=${IDS.receivingDocDentist}`,
        { token: otherDocToken }
    );
    assert.equal(otherDocList.status, 403);

    // Other doctor trying to read receiving doctor's referral by ID -> 403
    const otherDocSingle = await requestJson(
        server,
        'GET',
        `/api/v1/referrals/${IDS.refDoctorByUserId}`,
        { token: otherDocToken }
    );
    assert.equal(otherDocSingle.status, 403);

    // Unrelated patient trying to call doctor referrals endpoint or read another referral -> 403
    const patList = await requestJson(server, 'GET', '/api/v1/referrals/doctor', { token: unrelatedPatientToken });
    assert.equal(patList.status, 403);

    const patSingle = await requestJson(
        server,
        'GET',
        `/api/v1/referrals/${IDS.refDoctorByUserId}`,
        { token: unrelatedPatientToken }
    );
    assert.equal(patSingle.status, 403);
});
