const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_clinic_patient_referrals_referrer_details_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');

const IDS = {
    receivingClinicUser: 'a0000000-0000-4000-8000-000000000001',
    receivingClinic: 'b0000000-0000-4000-8000-000000000001',
    receivingDocUser: 'c0000000-0000-4000-8000-000000000001',
    receivingDoc: 'd0000000-0000-4000-8000-000000000001',

    referringClinicUser: 'a0000000-0000-4000-8000-000000000002',
    referringClinic: 'b0000000-0000-4000-8000-000000000002',

    referringDocUser: 'c0000000-0000-4000-8000-000000000002',
    referringDoc: 'd0000000-0000-4000-8000-000000000002',

    referringPatientUser: 'e0000000-0000-4000-8000-000000000001',
    referredPatient1: 'e0000000-0000-4000-8000-000000000011',
    referredPatient2: 'e0000000-0000-4000-8000-000000000012',
    referredPatient3: 'e0000000-0000-4000-8000-000000000013',

    refFromDoctor: 'f0000000-0000-4000-8000-000000000001',
    refFromClinic: 'f0000000-0000-4000-8000-000000000002',
    refFromPatient: 'f0000000-0000-4000-8000-000000000003',
    refLegacyMissing: 'f0000000-0000-4000-8000-000000000004',
    refCorruptReceivingClinic: 'f0000000-0000-4000-8000-000000000005',
};

const dbState = {
    users: [
        { id: IDS.receivingClinicUser, name: 'Apollo Heart Hospital', email: 'apollo@gshealth.test', phone: '9999900000', role: 'CLINIC', status: 'ACTIVE' },
        { id: IDS.receivingDocUser, name: 'Dr. Receiving Specialist', email: 'rec@gshealth.test', phone: '9999900009', role: 'DOCTOR', status: 'ACTIVE' },
        { id: IDS.referringClinicUser, name: 'Sunrise Dental & Health', email: 'sunrise@gshealth.test', phone: '9222200002', role: 'CLINIC', status: 'ACTIVE' },
        { id: IDS.referringDocUser, name: 'Priya Nair', email: 'priya.nair@gshealth.test', phone: '9111100001', role: 'DOCTOR', status: 'ACTIVE' },
        { id: IDS.referringPatientUser, name: 'Ananya Sharma', email: 'ananya@gshealth.test', phone: '9333300003', role: 'Patient', status: 'ACTIVE' },
        { id: IDS.referredPatient1, name: 'Rohan Kumar', email: 'rohan@gshealth.test', phone: '9888800011', role: 'Patient', status: 'ACTIVE' },
        { id: IDS.referredPatient2, name: 'Meera Iyer', email: 'meera@gshealth.test', phone: '9888800012', role: 'Patient', status: 'ACTIVE' },
        { id: IDS.referredPatient3, name: 'Karthik Reddy', email: 'karthik@gshealth.test', phone: '9888800013', role: 'Patient', status: 'ACTIVE' },
    ],
    clinics: [
        {
            id: IDS.receivingClinic,
            user_id: IDS.receivingClinicUser,
            clinic_name: 'Apollo Heart Hospital',
            clinic_address: 'Hitech City, Hyderabad',
            location: 'Hitech City, Hyderabad',
            phone: '9999900000',
            status: 'ACTIVE',
        },
        {
            id: IDS.referringClinic,
            user_id: IDS.referringClinicUser,
            clinic_name: 'Sunrise Dental & Health',
            clinic_address: 'Banjara Hills, Hyderabad',
            location: 'Banjara Hills, Hyderabad',
            phone: '9222200002',
            status: 'ACTIVE',
        },
    ],
    dentists: [
        {
            id: IDS.receivingDoc,
            user_id: IDS.receivingDocUser,
            clinic_id: IDS.receivingClinic,
            name: 'Dr. Receiving Specialist',
            speciality: 'Cardiology',
            clinic_name: 'Apollo Heart Hospital',
            status: 'ACTIVE',
        },
        {
            id: IDS.referringDoc,
            user_id: IDS.referringDocUser,
            clinic_id: IDS.referringClinic,
            name: 'Dr. Priya Nair',
            speciality: 'General Medicine',
            clinic_name: 'Sunrise Dental & Health',
            status: 'ACTIVE',
        },
    ],
    referrals: [
        // 1. Doctor refers patient to Receiving Clinic
        {
            id: IDS.refFromDoctor,
            referrer_patient_id: IDS.referringDocUser,
            referrer_id: IDS.referringDocUser,
            referred_patient_id: IDS.referredPatient1,
            referred_patient_name: 'Rohan Kumar',
            referred_patient_mobile: '9888800011',
            clinic_id: IDS.receivingClinic,
            doctor_id: IDS.receivingDoc,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Chest pain evaluation | Notes: ECG abnormal',
            status: 'Pending',
            referral_code: 'REF-DOC-CLN1',
            referral_date: '2026-12-01T10:00:00.000Z',
            created_at: '2026-12-01T10:00:00.000Z',
        },
        // 2. Clinic refers patient to Receiving Clinic
        {
            id: IDS.refFromClinic,
            referrer_patient_id: IDS.referringClinicUser,
            referrer_id: IDS.referringClinicUser,
            referred_patient_id: IDS.referredPatient2,
            referred_patient_name: 'Meera Iyer',
            referred_patient_mobile: '9888800012',
            clinic_id: IDS.receivingClinic,
            required_specialist: 'Clinic Referral',
            clinical_complaint: 'Tertiary cardiac ICU transfer | Notes: Stable vitals',
            status: 'Accepted',
            referral_code: 'REF-CLN-CLN2',
            referral_date: '2026-12-01T09:00:00.000Z',
            created_at: '2026-12-01T09:00:00.000Z',
        },
        // 3. Patient refers someone to Receiving Clinic
        {
            id: IDS.refFromPatient,
            referrer_patient_id: IDS.referringPatientUser,
            referrer_id: IDS.referringPatientUser,
            referred_patient_id: IDS.referredPatient3,
            referred_patient_name: 'Karthik Reddy',
            referred_patient_mobile: '9888800013',
            clinic_id: IDS.receivingClinic,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Recommended for annual heart screening',
            status: 'Pending',
            referral_code: 'REF-PAT-CLN3',
            referral_date: '2026-12-01T08:00:00.000Z',
            created_at: '2026-12-01T08:00:00.000Z',
        },
        // 4. Legacy referral with NO referrer record
        {
            id: IDS.refLegacyMissing,
            referrer_patient_id: '',
            referrer_id: '',
            referred_patient_name: 'Legacy Patient',
            referred_patient_mobile: '9888800014',
            clinic_id: IDS.receivingClinic,
            required_specialist: 'General Consultation',
            clinical_complaint: 'Older walk-in referral',
            status: 'Completed',
            referral_code: 'REF-LEG-CLN4',
            referral_date: '2026-11-15T08:00:00.000Z',
            created_at: '2026-11-15T08:00:00.000Z',
        },
        // 5. Corrupted legacy record where referrer_id erroneously points to receiving clinic ID
        {
            id: IDS.refCorruptReceivingClinic,
            referrer_patient_id: IDS.receivingClinic,
            referrer_id: IDS.receivingClinic,
            referred_patient_name: 'Guard Test Patient',
            referred_patient_mobile: '9888800015',
            clinic_id: IDS.receivingClinic,
            required_specialist: 'Cardiology',
            clinical_complaint: 'Receiver self-guard check',
            status: 'Pending',
            referral_code: 'REF-GRD-CLN5',
            referral_date: '2026-11-14T08:00:00.000Z',
            created_at: '2026-11-14T08:00:00.000Z',
        },
    ],
    appointments: [],
    patient_problem_requests: [],
    dentist_suggestions: [],
    patient_clinics: [],
    patient_doctors: [],
    medical_records: [],
    notifications: [],
};

function makeQueryBuilder(table) {
    const filters = [];
    const matches = (row) => filters.every((f) => {
        if (f.type === 'eq') return String(row[f.col] ?? '') === String(f.val ?? '');
        if (f.type === 'in') return f.vals.map(String).includes(String(row[f.col] ?? ''));
        if (f.type === 'ilike') {
            const needle = String(f.val ?? '').replace(/%/g, '').toLowerCase();
            return String(row[f.col] ?? '').toLowerCase().includes(needle);
        }
        if (f.type === 'or') {
            return String(f.expr || '').split(',').some((part) => {
                const segs = part.trim().split('.');
                if (segs.length >= 3 && segs[1] === 'eq') {
                    return String(row[segs[0]] ?? '') === segs.slice(2).join('.');
                }
                return false;
            });
        }
        return true;
    });

    const hydrate = (row) => {
        const clone = { ...row };
        if (table === 'clinics' && row.user_id) {
            const u = dbState.users.find((x) => x.id === row.user_id);
            if (u) clone.users = { ...u };
        }
        if (table === 'dentists') {
            if (row.user_id) {
                const u = dbState.users.find((x) => x.id === row.user_id);
                if (u) clone.users = { ...u };
            }
            if (row.clinic_id) {
                const c = dbState.clinics.find((x) => x.id === row.clinic_id);
                if (c) clone.clinics = { ...c };
            }
        }
        return clone;
    };

    const execute = async (singleMode = null) => {
        const list = dbState[table] || [];
        const matched = list.filter(matches).map(hydrate);
        if (singleMode === 'single') {
            if (matched.length === 0) return { data: null, error: { message: 'Not found' } };
            return { data: matched[0], error: null };
        }
        if (singleMode === 'maybeSingle') {
            return { data: matched[0] || null, error: null };
        }
        return { data: matched, error: null };
    };

    const builder = {
        select() { return builder; },
        eq(col, val) { filters.push({ type: 'eq', col, val }); return builder; },
        in(col, vals) { filters.push({ type: 'in', col, vals: vals || [] }); return builder; },
        ilike(col, val) { filters.push({ type: 'ilike', col, val }); return builder; },
        or(expr) { filters.push({ type: 'or', expr }); return builder; },
        order() { return builder; },
        limit() { return builder; },
        single() { return execute('single'); },
        maybeSingle() { return execute('maybeSingle'); },
        then(resolve, reject) { return execute().then(resolve, reject); },
    };
    return builder;
}

const mockClient = {
    from: (table) => makeQueryBuilder(table),
};

supabaseConfig.supabaseAdmin = mockClient;
supabaseConfig.supabase = mockClient;

const app = require('../src/app');

function signToken(payload) {
    return jwt.sign(payload, getJwtSecret(), { expiresIn: '1h' });
}

async function apiRequest(server, { method = 'GET', path, token }) {
    const addr = server.address();
    return new Promise((resolve, reject) => {
        const req = http.request({
            hostname: '127.0.0.1',
            port: addr.port,
            path,
            method,
            headers: token ? { Authorization: `Bearer ${token}` } : {},
        }, (res) => {
            let raw = '';
            res.on('data', (chunk) => { raw += chunk; });
            res.on('end', () => {
                try {
                    resolve({ status: res.statusCode, body: raw ? JSON.parse(raw) : {} });
                } catch {
                    resolve({ status: res.statusCode, body: { raw } });
                }
            });
        });
        req.on('error', reject);
        req.end();
    });
}

let server;
let tokenReceivingClinic;
let tokenReferringClinic;
let tokenPatient;
let tokenDoctor;

test.before(async () => {
    server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));

    tokenReceivingClinic = signToken({ id: IDS.receivingClinicUser, role: 'CLINIC', clinicId: IDS.receivingClinic });
    tokenReferringClinic = signToken({ id: IDS.referringClinicUser, role: 'CLINIC', clinicId: IDS.referringClinic });
    tokenPatient = signToken({ id: IDS.referringPatientUser, role: 'Patient' });
    tokenDoctor = signToken({ id: IDS.referringDocUser, role: 'DOCTOR' });
});

test.after(async () => {
    if (server) {
        await new Promise((resolve) => server.close(resolve));
    }
});

test('1-3. Receiving clinic gets accurate Doctor, Clinic, Patient, and Legacy referrer name, type, phone, reason & destination details', async () => {
    const res = await apiRequest(server, {
        path: '/api/v1/referrals/clinic',
        token: tokenReceivingClinic,
    });
    assert.equal(res.status, 200);
    const list = res.body.referrals || [];

    // 1. Doctor referral to clinic
    const docRef = list.find((r) => r.id === IDS.refFromDoctor);
    assert.ok(docRef);
    assert.equal(docRef.referrerType, 'Doctor');
    assert.equal(docRef.referrerName, 'Dr. Priya Nair');
    assert.equal(docRef.referrerPhone, '9111100001');
    assert.equal(docRef.referrerClinicName, 'Sunrise Dental & Health');
    assert.equal(docRef.referrerSpecialty, 'General Medicine');
    assert.equal(docRef.referralReason, 'Chest pain evaluation');
    assert.equal(docRef.notes, 'ECG abnormal');
    assert.notEqual(docRef.referrerName, 'Apollo Heart Hospital');
    assert.notEqual(docRef.referrerName, 'Dr. Receiving Specialist');

    // 2. Clinic referral to clinic
    const clnRef = list.find((r) => r.id === IDS.refFromClinic);
    assert.ok(clnRef);
    assert.equal(clnRef.referrerType, 'Clinic');
    assert.equal(clnRef.referrerName, 'Sunrise Dental & Health');
    assert.equal(clnRef.referrerPhone, '9222200002');
    assert.equal(clnRef.destinationClinicAddress, 'Hitech City, Hyderabad');
    assert.equal(clnRef.destinationClinicPhone, '9999900000');
    assert.notEqual(clnRef.referrerName, 'Apollo Heart Hospital');

    // 3. Patient referral to clinic
    const patRef = list.find((r) => r.id === IDS.refFromPatient);
    assert.ok(patRef);
    assert.equal(patRef.referrerType, 'Patient');
    assert.equal(patRef.referrerName, 'Ananya Sharma');
    assert.equal(patRef.referrerPhone, '9333300003');

    // 4. Legacy missing referrer -> Not Available (never invented)
    const legRef = list.find((r) => r.id === IDS.refLegacyMissing);
    assert.ok(legRef);
    assert.equal(legRef.referrerName, 'Not Available');
    assert.equal(legRef.referrerPhone, '');
    assert.equal(legRef.referrerType, 'Other');

    // 5. Corrupted referrer pointing to receiving clinic -> MUST NOT display receiving clinic as referrer!
    const guardRef = list.find((r) => r.id === IDS.refCorruptReceivingClinic);
    assert.ok(guardRef);
    assert.equal(guardRef.referrerName, 'Not Available');
    assert.equal(guardRef.referrerPhone, '');
    assert.notEqual(guardRef.referrerName, 'Apollo Heart Hospital');
});

test('4. Authorization: unauthenticated, patient, doctor, and cross-clinic callers cannot read clinic referral phone numbers', async () => {
    const noAuth = await apiRequest(server, {
        path: `/api/v1/referrals/clinic?clinicId=${IDS.receivingClinic}`,
    });
    assert.equal(noAuth.status, 401);

    const patCall = await apiRequest(server, {
        path: `/api/v1/referrals/clinic?clinicId=${IDS.receivingClinic}`,
        token: tokenPatient,
    });
    assert.equal(patCall.status, 403);

    const docCall = await apiRequest(server, {
        path: `/api/v1/referrals/clinic?clinicId=${IDS.receivingClinic}`,
        token: tokenDoctor,
    });
    assert.equal(docCall.status, 403);

    const crossClinicCall = await apiRequest(server, {
        path: `/api/v1/referrals/clinic?clinicId=${IDS.receivingClinic}`,
        token: tokenReferringClinic,
    });
    assert.equal(crossClinicCall.status, 403);
});
