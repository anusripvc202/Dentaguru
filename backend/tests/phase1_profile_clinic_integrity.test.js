const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_phase1_profile_clinic_integrity_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');

const IDS = {
    clinicUser: '11000000-0000-4000-8000-000000000001',
    clinic: '22000000-0000-4000-8000-000000000001',
    missingClinic: '22000000-0000-4000-8000-000000000099',
    patientUser: '33000000-0000-4000-8000-000000000001',
    doctorUser: '44000000-0000-4000-8000-000000000001',
    doctor: '55000000-0000-4000-8000-000000000001',
};

const flags = {
    failClinicUpdateWithDbError: false,
    returnEmptyClinicUpdate: false,
    returnNullUserUpdate: false,
};

const dbState = {
    users: [
        {
            id: IDS.clinicUser,
            name: 'City Care Clinic',
            email: 'citycare@gshealth.test',
            phone: '9000020001',
            role: 'CLINIC',
            status: 'ACTIVE',
            device_token: JSON.stringify({ clinicId: IDS.clinic, clinicName: 'City Care Clinic' }),
        },
        {
            id: IDS.patientUser,
            name: 'Anu Patient',
            email: 'anu@gshealth.test',
            phone: '9000020002',
            role: 'Patient',
            status: 'ACTIVE',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500001',
            device_token: '{}',
        },
        {
            id: IDS.doctorUser,
            name: 'Dr. Ravi Kumar',
            email: 'ravi@gshealth.test',
            phone: '9000020003',
            role: 'DOCTOR',
            status: 'ACTIVE',
            device_token: '{}',
        },
    ],
    clinics: [
        {
            id: IDS.clinic,
            user_id: IDS.clinicUser,
            clinic_name: 'City Care Clinic',
            clinic_address: 'Jubilee Hills',
            location: 'Jubilee Hills, Hyderabad',
            city: 'Hyderabad',
            state: 'Telangana',
            pincode: '500033',
            status: 'ACTIVE',
            services: ['Dentistry'],
        },
    ],
    dentists: [
        {
            id: IDS.doctor,
            user_id: IDS.doctorUser,
            clinic_id: IDS.clinic,
            clinic_name: 'City Care Clinic',
            speciality: 'Dentistry',
            verification_status: '',
            availability_status: 'Available',
        },
    ],
};

function makeBuilder(table) {
    let op = 'select';
    let payload = null;
    const eqs = [];
    const ors = [];

    const matches = (row) => {
        for (const [k, v] of eqs) {
            if (String(row?.[k] ?? '') !== String(v ?? '')) return false;
        }
        for (const clauses of ors) {
            const anyMatch = clauses.some(([k, v]) => String(row?.[k] ?? '') === String(v ?? ''));
            if (!anyMatch) return false;
        }
        return true;
    };

    const exec = async () => {
        if (table === 'clinic_doctors') {
            return { data: null, error: { message: "Could not find the table 'public.clinic_doctors' in the schema cache" } };
        }
        const rows = dbState[table] || [];
        if (op === 'select') {
            return { data: rows.filter(matches).map((r) => ({ ...r })), error: null };
        }
        if (op === 'update') {
            if (table === 'clinics' && flags.failClinicUpdateWithDbError) {
                return { data: null, error: { code: '42501', message: 'permission denied for table clinics' } };
            }
            if (table === 'clinics' && flags.returnEmptyClinicUpdate) {
                return { data: [], error: null };
            }
            if (table === 'users' && flags.returnNullUserUpdate) {
                return { data: [], error: null };
            }
            const updated = [];
            for (let i = 0; i < rows.length; i++) {
                if (matches(rows[i])) {
                    rows[i] = { ...rows[i], ...payload };
                    updated.push({ ...rows[i] });
                }
            }
            return { data: updated, error: null };
        }
        return { data: [], error: null };
    };

    const b = {
        select() { return b; },
        update(data) { op = 'update'; payload = data; return b; },
        delete() { op = 'delete'; return b; },
        eq(col, val) { eqs.push([col, val]); return b; },
        or(expr) {
            const clauses = String(expr || '')
                .split(',')
                .map((p) => p.trim().split('.eq.'))
                .filter((parts) => parts.length === 2);
            if (clauses.length > 0) ors.push(clauses);
            return b;
        },
        ilike(col, val) { eqs.push([col, val]); return b; },
        order() { return b; },
        limit() { return b; },
        async maybeSingle() {
            const res = await exec();
            return { data: Array.isArray(res.data) ? (res.data[0] || null) : res.data, error: res.error };
        },
        async single() {
            const res = await exec();
            return { data: Array.isArray(res.data) ? (res.data[0] || null) : res.data, error: res.error };
        },
        then(resolve, reject) {
            return exec().then(resolve, reject);
        },
    };
    return b;
}

const origFrom = supabaseConfig.supabaseAdmin.from;
supabaseConfig.supabaseAdmin.from = (table) => makeBuilder(table);

const app = require('../src/app');
const { Clinic } = require('../src/models/Schemas');
const authController = require('../src/controllers/authController');

let server;
let baseUrl;

function sign(userId, role) {
    return jwt.sign({ id: userId, role }, getJwtSecret(), { expiresIn: '1h' });
}

async function reqJson(method, path, { token, body } = {}) {
    const res = await fetch(`${baseUrl}${path}`, {
        method,
        headers: {
            'Content-Type': 'application/json',
            ...(token ? { Authorization: `Bearer ${token}` } : {}),
        },
        ...(body !== undefined ? { body: JSON.stringify(body) } : {}),
    });
    const text = await res.text();
    let json = null;
    try { json = text ? JSON.parse(text) : null; } catch (_) {}
    return { status: res.status, json };
}

test.before(async () => {
    await new Promise((resolve) => {
        server = http.createServer(app);
        server.listen(0, '127.0.0.1', () => {
            const addr = server.address();
            baseUrl = `http://127.0.0.1:${addr.port}/api/v1`;
            resolve();
        });
    });
});

test.after(async () => {
    supabaseConfig.supabaseAdmin.from = origFrom;
    if (server) {
        await new Promise((resolve) => server.close(resolve));
    }
});

test.beforeEach(() => {
    flags.failClinicUpdateWithDbError = false;
    flags.returnEmptyClinicUpdate = false;
    flags.returnNullUserUpdate = false;
});

test('Clinic.findByIdAndUpdate throws on real DB error instead of returning stale row', async () => {
    flags.failClinicUpdateWithDbError = true;
    await assert.rejects(
        () => Clinic.findByIdAndUpdate(IDS.clinic, { clinic_name: 'Broken Rename' }),
        /permission denied/i
    );
});

test('PUT /clinics/:id returns 500 when Supabase clinic update fails (never 200 false success)', async () => {
    flags.failClinicUpdateWithDbError = true;
    const token = sign(IDS.clinicUser, 'CLINIC');
    const res = await reqJson('PUT', `/clinics/${IDS.clinic}`, {
        token,
        body: { clinicName: 'City Care Updated', location: 'Banjara Hills' },
    });
    assert.equal(res.status, 500);
    assert.equal(res.json?.success, false);
});

test('DELETE /clinics/:clinicId/doctors/:doctorId returns 404 when doctor record does not exist', async () => {
    const token = sign(IDS.clinicUser, 'CLINIC');
    const res = await reqJson('DELETE', `/clinics/${IDS.clinic}/doctors/00000000-0000-4000-8000-000000009999`, {
        token,
    });
    assert.equal(res.status, 404);
    assert.equal(res.json?.success, false);
});

test('PUT /auth/patient/profile rejects unsupported profile image data URI with 400', async () => {
    const token = sign(IDS.patientUser, 'Patient');
    const res = await reqJson('PUT', '/auth/patient/profile', {
        token,
        body: {
            completeProfile: false,
            profilePhoto: 'data:image/svg+xml;base64,PHN2Zy8+',
        },
    });
    assert.equal(res.status, 400);
    assert.equal(res.json?.success, false);
    assert.equal(res.json?.code, 'INVALID_PROFILE_IMAGE_TYPE');
});

test('PUT /auth/patient/profile returns 500 when user DB update returns null (never fabricated 200)', async () => {
    flags.returnNullUserUpdate = true;
    const token = sign(IDS.patientUser, 'Patient');
    const res = await reqJson('PUT', '/auth/patient/profile', {
        token,
        body: {
            completeProfile: false,
            name: 'Anu Updated',
            city: 'Hyderabad',
            state: 'Telangana',
        },
    });
    assert.equal(res.status, 500);
    assert.equal(res.json?.success, false);
});

test('authController source defaults missing doctor verification_status to PENDING_VERIFICATION', async () => {
    const fs = require('node:fs');
    const path = require('node:path');
    const src = fs.readFileSync(path.join(__dirname, '../src/controllers/authController.js'), 'utf8');
    assert.equal(src.includes("verification_status || 'VERIFIED'"), false);
    assert.ok(src.includes("verification_status || 'PENDING_VERIFICATION'"));
    assert.equal(typeof authController.updatePatientProfile, 'function');
});
