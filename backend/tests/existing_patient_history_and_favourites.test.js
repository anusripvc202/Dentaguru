/**
 * Regression Tests: Existing Migrated Patient Recognition & Unavailable Favourite Doctor Hydration
 * Runs offline against isolated in-memory mocks without mutating any live database.
 */
const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const express = require('express');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.SUPABASE_URL = process.env.SUPABASE_URL || 'https://mock.supabase.co';
process.env.SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY || 'mock_anon_key_for_unit_tests';
process.env.SUPABASE_SERVICE_ROLE_KEY = process.env.SUPABASE_SERVICE_ROLE_KEY || 'mock_service_key_for_unit_tests';
process.env.JWT_SECRET = 'test_existing_patient_jwt_secret_123456';
process.env.REFRESH_SECRET = 'test_existing_patient_refresh_secret_123456';

const supabaseConfig = require('../src/config/supabase');
const Schemas = require('../src/models/Schemas');
const { User, Dentist, Clinic, ClinicDoctor, PatientDoctor, canonicalPhone10 } = Schemas;
const { otpStoreService } = require('../src/services/otpStoreService');
const apiRoutes = require('../src/routes/api');

function requestJson(baseUrl, method, routePath, body = null, headers = {}) {
    return new Promise((resolve, reject) => {
        const payload = body ? JSON.stringify(body) : null;
        const req = http.request(`${baseUrl}${routePath}`, {
            method,
            headers: {
                ...(payload ? { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(payload) } : {}),
                ...headers,
            },
        }, (res) => {
            let data = '';
            res.on('data', (c) => { data += c; });
            res.on('end', () => {
                let json = {};
                try {
                    json = data ? JSON.parse(data) : {};
                } catch (_) {
                    json = { raw: data };
                }
                resolve({ status: res.statusCode, body: json });
            });
        });
        req.on('error', reject);
        if (payload) req.write(payload);
        req.end();
    });
}

test('Existing migrated patient with stub metadata + history is NOT treated as new stub, and unavailable favourites stay hydrated', async (t) => {
    const dbState = {
        users: new Map([
            ['pat-migrated-1', {
                id: 'pat-migrated-1',
                name: 'Patient',
                email: 'user_9063663180@dentaguru.internal',
                phone: '+91 9063663180',
                role: 'Patient',
                status: 'ACTIVE',
                age: '',
                gender: '',
                city: '',
                pincode: '',
                device_token: JSON.stringify({ profileCompleted: false }),
                refresh_tokens: [],
            }],
            ['pat-empty-stub-2', {
                id: 'pat-empty-stub-2',
                name: 'Patient',
                email: 'user_9999900001@dentaguru.internal',
                phone: '+91 9999900001',
                role: 'Patient',
                status: 'ACTIVE',
                age: '',
                gender: '',
                city: '',
                pincode: '',
                device_token: JSON.stringify({ profileCompleted: false }),
                refresh_tokens: [],
            }],
            ['doc-user-avail', {
                id: 'doc-user-avail',
                name: 'Dr. Ananya Rao',
                email: 'ananya@gshealth.test',
                phone: '9888000001',
                role: 'Dentist',
                status: 'ACTIVE',
            }],
            ['doc-user-unavail', {
                id: 'doc-user-unavail',
                name: 'Dr. Jai Kumar',
                email: 'jai@gshealth.test',
                phone: '9888000002',
                role: 'Dentist',
                status: 'ACTIVE',
            }],
        ]),
        appointments: [
            { id: 'appt-1', patient_id: 'pat-migrated-1', dentist_id: 'doc-unavail' },
        ],
        medical_records: [],
        patient_problem_requests: [],
        referrals: [],
        patient_doctors: [
            { id: 'pd-1', patient_id: 'pat-migrated-1', doctor_id: 'doc-avail' },
            { id: 'pd-2', patient_id: 'pat-migrated-1', doctor_id: 'doc-unavail' },
        ],
        patient_clinics: [],
        chat_participants: [],
        dentists: [
            {
                id: 'doc-avail',
                user_id: 'doc-user-avail',
                name: 'Dr. Ananya Rao',
                speciality: 'Endodontics',
                availability_status: 'Available',
                is_available: true,
                verification_status: 'APPROVED',
            },
            {
                id: 'doc-unavail',
                user_id: 'doc-user-unavail',
                name: 'Dr. Jai Kumar',
                speciality: 'Prosthodontics',
                availability_status: 'Unavailable',
                is_available: false,
                verification_status: 'APPROVED',
            },
        ],
    };

    const origSupabaseFrom = supabaseConfig.supabaseAdmin.from;
    const origSupabaseGetUser = supabaseConfig.supabase.auth.getUser;
    const origFindByMobile = User.findByMobile;
    const origFindOne = User.findOne;
    const origFindById = User.findById;
    const origFindAll = User.find;
    const origUpdate = User.findByIdAndUpdate;
    const origDentistFind = Dentist.find;
    const origClinicFind = Clinic.find;
    const origClinicDoctorFind = ClinicDoctor.find;
    const origGetDoctorsForPatient = PatientDoctor.getDoctorsForPatient;
    const origVerifyOtp = otpStoreService.verifyOtp;

    t.after(() => {
        supabaseConfig.supabaseAdmin.from = origSupabaseFrom;
        supabaseConfig.supabase.auth.getUser = origSupabaseGetUser;
        User.findByMobile = origFindByMobile;
        User.findOne = origFindOne;
        User.findById = origFindById;
        User.find = origFindAll;
        User.findByIdAndUpdate = origUpdate;
        Dentist.find = origDentistFind;
        Clinic.find = origClinicFind;
        ClinicDoctor.find = origClinicDoctorFind;
        PatientDoctor.getDoctorsForPatient = origGetDoctorsForPatient;
        otpStoreService.verifyOtp = origVerifyOtp;
    });

    supabaseConfig.supabaseAdmin.from = (table) => {
        const filters = [];
        const builder = {
            select() { return builder; },
            eq(col, val) { filters.push({ col, val }); return builder; },
            in() { return builder; },
            order() { return builder; },
            limit() { return builder; },
            maybeSingle() {
                const rows = Array.isArray(dbState[table]) ? dbState[table] : [];
                const hit = rows.find((r) => filters.every((f) => String(r[f.col] ?? '') === String(f.val ?? '')));
                return Promise.resolve({ data: hit || null, error: null });
            },
            then(resolve, reject) {
                const rows = Array.isArray(dbState[table]) ? dbState[table] : [];
                const matched = rows.filter((r) => filters.every((f) => String(r[f.col] ?? '') === String(f.val ?? '')));
                return Promise.resolve({ data: matched, count: matched.length, error: null }).then(resolve, reject);
            },
        };
        return builder;
    };

    User.findByMobile = async (rawPhone) => {
        const c10 = canonicalPhone10(rawPhone);
        for (const u of dbState.users.values()) {
            if (canonicalPhone10(u.phone) === c10) return { ...u };
        }
        return null;
    };
    User.findOne = async (q = {}) => {
        if (q.phone) return User.findByMobile(q.phone);
        if (q.id) return dbState.users.get(q.id) ? { ...dbState.users.get(q.id) } : null;
        return null;
    };
    User.findById = async (id) => (dbState.users.get(id) ? { ...dbState.users.get(id) } : null);
    User.find = async () => Array.from(dbState.users.values()).map((u) => ({ ...u }));
    User.findByIdAndUpdate = async (id, patch) => {
        const cur = dbState.users.get(id);
        if (!cur) return null;
        const merged = { ...cur, ...patch };
        dbState.users.set(id, merged);
        return { ...merged };
    };
    Dentist.find = async () => dbState.dentists.map((d) => ({ ...d }));
    Clinic.find = async () => [];
    ClinicDoctor.find = async () => [];
    PatientDoctor.getDoctorsForPatient = async (pid) =>
        dbState.patient_doctors.filter((r) => r.patient_id === pid).map((r) => r.doctor_id);
    otpStoreService.verifyOtp = async () => ({ valid: true });

    const app = express();
    app.use(express.json());
    app.use('/api/v1', apiRoutes);
    const server = http.createServer(app);
    await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
    t.after(() => server.close());
    const baseUrl = `http://127.0.0.1:${server.address().port}/api/v1`;

    // 1. Migrated patient with historical records verifying on Register tab -> logs into existing UUID, NOT canUpgradePatientStub
    const verifyMigrated = await requestJson(baseUrl, 'POST', '/auth/otp/verify', {
        phone: '9063663180',
        code: '123456',
        role: 'Patient',
        forRegistration: true,
    });
    assert.strictEqual(verifyMigrated.status, 200);
    assert.strictEqual(verifyMigrated.body.success, true);
    assert.notStrictEqual(verifyMigrated.body.canUpgradePatientStub, true);
    assert.strictEqual(verifyMigrated.body.user?.id, 'pat-migrated-1');
    assert.ok(verifyMigrated.body.token || verifyMigrated.body.accessToken, 'Existing historical patient must receive a session JWT');

    // 2. Registering with the migrated patient phone MUST be rejected with MOBILE_ALREADY_REGISTERED
    const registerDup = await requestJson(baseUrl, 'POST', '/auth/register', {
        name: 'Different Name',
        phone: '9063663180',
        role: 'Patient',
        city: 'Khammam',
    });
    assert.strictEqual(registerDup.status, 400);
    assert.strictEqual(registerDup.body.code, 'MOBILE_ALREADY_REGISTERED');

    // 3. Brand-new empty stub with ZERO historical records still keeps canUpgradePatientStub behavior on forRegistration=true
    const verifyEmpty = await requestJson(baseUrl, 'POST', '/auth/otp/verify', {
        phone: '9999900001',
        code: '123456',
        role: 'Patient',
        forRegistration: true,
    });
    assert.strictEqual(verifyEmpty.status, 200);
    assert.strictEqual(verifyEmpty.body.canUpgradePatientStub, true);
    assert.strictEqual(verifyEmpty.body.accountExists, false);
    assert.strictEqual(verifyEmpty.body.isNewUser, true);

    // 4. GET /patient/my-doctors includes hydrated `doctors` even when an approved favourite doctor is Unavailable
    const patToken = jwt.sign(
        { id: 'pat-migrated-1', role: 'Patient' },
        process.env.JWT_SECRET,
        { expiresIn: '1h' }
    );
    const favRes = await requestJson(baseUrl, 'GET', '/patient/my-doctors', null, {
        Authorization: `Bearer ${patToken}`,
    });
    assert.strictEqual(favRes.status, 200);
    assert.deepEqual([...favRes.body.doctorIds].sort(), ['doc-avail', 'doc-unavail']);
    assert.ok(Array.isArray(favRes.body.doctors));
    const returnedDocIds = favRes.body.doctors.map((d) => d.id).sort();
    assert.deepEqual(returnedDocIds, ['doc-avail', 'doc-unavail']);
});
