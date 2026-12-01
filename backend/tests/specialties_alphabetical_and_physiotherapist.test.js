const test = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');
const jwt = require('jsonwebtoken');

process.env.NODE_ENV = 'test';
process.env.JWT_SECRET = 'test_specialties_az_physio_secret_001';

const { getJwtSecret } = require('../src/config/secrets');
const supabaseConfig = require('../src/config/supabase');
const {
    DEFAULT_MEDICAL_SPECIALTIES,
    matchesSpecialtyQuery,
    getDefaultQualificationForSpecialty,
} = require('../src/models/Schemas');

const dbState = {
    // Simulate a legacy unsorted DB table without Physiotherapist yet
    medical_specialties: [
        { id: 'db-uro', code: 'URO', name: 'Urology', is_active: true, display_order: 11 },
        { id: 'db-cardio', code: 'CARDIO', name: 'Cardiology', is_active: true, display_order: 2 },
        { id: 'db-ent', code: 'ENT', name: 'ENT', is_active: true, display_order: 8 },
        { id: 'db-gen', code: 'GEN_MED', name: 'General Medicine', is_active: true, display_order: 1 },
        { id: 'db-derm', code: 'DERM', name: 'Dermatology', is_active: true, display_order: 3 },
        { id: 'db-custom', code: 'ALLERGY', name: 'allergy & Immunology', is_active: true, display_order: 99 },
    ],
    users: [],
    dentists: [],
    clinics: [],
    notifications: [],
};

function makeQueryBuilder(table) {
    const filters = [];
    let pendingInsert = null;
    let pendingUpdate = null;

    const matches = (row) => filters.every((f) => {
        if (f.type === 'eq') return String(row[f.col] ?? '') === String(f.val ?? '');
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
                    id: item.id || `cccccccc-dddd-4eee-8fff-${hex}`,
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
        ilike(col, val) { filters.push({ type: 'ilike', col, val }); return builder; },
        or(expr) { filters.push({ type: 'or', expr }); return builder; },
        order() { return builder; },
        limit() { return builder; },
        insert(payload) { pendingInsert = payload; return builder; },
        update(payload) { pendingUpdate = payload; return builder; },
        maybeSingle() { return execute('maybeSingle'); },
        single() { return execute('single'); },
        then(resolve, reject) { return execute(null).then(resolve, reject); },
    };
    return builder;
}

const origFrom = supabaseConfig.supabaseAdmin.from.bind(supabaseConfig.supabaseAdmin);
supabaseConfig.supabaseAdmin.from = (table) => {
    if (['medical_specialties', 'users', 'dentists', 'clinics', 'notifications'].includes(table)) {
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

test('1. DEFAULT_MEDICAL_SPECIALTIES includes Physiotherapist and all existing specialties in strict case-insensitive A–Z order without duplicates', () => {
    const names = DEFAULT_MEDICAL_SPECIALTIES.map((s) => s.name);
    const lowerNames = names.map((n) => n.toLowerCase());

    // Zero duplicates
    assert.equal(new Set(lowerNames).size, names.length);

    // Strictly sorted A–Z (case-insensitive)
    const expectedSorted = [...names].sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()));
    assert.deepEqual(names, expectedSorted);

    // Includes Physiotherapist under P (between Pediatrics and Psychiatry)
    const physioIdx = names.indexOf('Physiotherapist');
    const pediaIdx = names.indexOf('Pediatrics');
    const psychIdx = names.indexOf('Psychiatry');
    assert.ok(physioIdx > -1, 'Physiotherapist must exist in DEFAULT_MEDICAL_SPECIALTIES');
    assert.ok(pediaIdx < physioIdx && physioIdx < psychIdx, 'Physiotherapist must appear between Pediatrics and Psychiatry');

    // Existing specialties preserved
    for (const core of ['Cardiology', 'Dentistry', 'Dermatology', 'Endocrinology', 'ENT', 'Gastroenterology', 'General Medicine', 'Gynecology', 'Neurology', 'Oncology', 'Ophthalmology', 'Orthopedics', 'Pediatrics', 'Psychiatry', 'Pulmonology', 'Urology']) {
        assert.ok(names.includes(core), `Expected existing specialty ${core}`);
    }

    // Matching & default qualification helpers support Physiotherapist
    assert.equal(matchesSpecialtyQuery('Physiotherapist', 'Physiotherapist'), true);
    assert.equal(matchesSpecialtyQuery('Physiotherapist', 'Physiotherapy'), true);
    assert.equal(matchesSpecialtyQuery('Cardiology', 'Physiotherapist'), false);
    assert.equal(getDefaultQualificationForSpecialty('Physiotherapist'), 'BPT, MPT (Physiotherapy)');
});

test('2. /api/v1/specialties returns case-insensitive A–Z list with Physiotherapist; registration, profile edit & doctor search work cleanly', async () => {
    const server = await new Promise((resolve) => {
        const s = app.listen(0, '127.0.0.1', () => resolve(s));
    });

    try {
        // 1. GET /api/v1/specialties returns merged & case-insensitively sorted A–Z list
        const specRes = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/specialties?activeOnly=true',
        });
        assert.equal(specRes.status, 200);
        const apiNames = specRes.body.specialties.map((s) => s.name);
        const apiSorted = [...apiNames].sort((a, b) => a.toLowerCase().localeCompare(b.toLowerCase()));
        assert.deepEqual(apiNames, apiSorted, 'API specialties must be sorted A–Z case-insensitively');
        assert.equal(new Set(apiNames.map((n) => n.toLowerCase())).size, apiNames.length, 'API specialties must not contain duplicates');
        assert.equal(apiNames[0], 'allergy & Immunology', 'Case-insensitive sort must place lowercase "allergy & Immunology" first');
        assert.ok(apiNames.includes('Physiotherapist'), 'API must include Physiotherapist');
        assert.ok(apiNames.indexOf('Pediatrics') < apiNames.indexOf('Physiotherapist'));
        assert.ok(apiNames.indexOf('Physiotherapist') < apiNames.indexOf('Psychiatry'));

        // 2. Register a Physiotherapist doctor
        const physioReg = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/auth/register',
            body: {
                name: 'Dr. Neha Physio',
                email: 'neha.physio@gshealth.test',
                phone: '9876511101',
                role: 'Dentist',
                specialty: 'Physiotherapist',
                qualification: 'BPT, MPT',
                languages: ['English', 'Hindi'],
                city: 'Hyderabad',
            },
        });
        assert.equal(physioReg.status, 201, `Expected 201, got ${physioReg.status}: ${JSON.stringify(physioReg.body)}`);
        const physioDoc = dbState.dentists.find((d) => d.user_id === physioReg.body.user.id);
        assert.ok(physioDoc);
        assert.equal(physioDoc.speciality, 'Physiotherapist');

        // 3. Register an existing Cardiology doctor and confirm profile edit preserves saved specialty unless explicitly changed
        const cardioReg = await requestJson(server, {
            method: 'POST',
            path: '/api/v1/auth/register',
            body: {
                name: 'Dr. Rohan Heart',
                email: 'rohan.heart@gshealth.test',
                phone: '9876511102',
                role: 'Dentist',
                specialty: 'Cardiology',
                qualification: 'MBBS, MD, DM',
                languages: ['English'],
                city: 'Mumbai',
            },
        });
        assert.equal(cardioReg.status, 201);
        const cardioDoc = dbState.dentists.find((d) => d.user_id === cardioReg.body.user.id);
        const cardioToken = jwt.sign(
            { id: cardioReg.body.user.id, email: 'rohan.heart@gshealth.test', role: 'DOCTOR' },
            getJwtSecret(),
            { expiresIn: '1h' }
        );
        const editBioRes = await requestJson(server, {
            method: 'PUT',
            path: `/api/v1/doctors/${cardioDoc.id}/profile`,
            token: cardioToken,
            body: { bio: 'Senior Interventional Cardiologist' },
        });
        assert.equal(editBioRes.status, 200);
        assert.equal(dbState.dentists.find((d) => d.id === cardioDoc.id).speciality, 'Cardiology');

        // 4. Edit profile specialty to Physiotherapist works cleanly
        const editSpecRes = await requestJson(server, {
            method: 'PUT',
            path: `/api/v1/doctors/${physioDoc.id}/profile`,
            token: jwt.sign(
                { id: physioReg.body.user.id, email: 'neha.physio@gshealth.test', role: 'DOCTOR' },
                getJwtSecret(),
                { expiresIn: '1h' }
            ),
            body: { specialty: 'Physiotherapist', bio: 'Sports & spine rehab specialist' },
        });
        assert.equal(editSpecRes.status, 200);
        assert.equal(dbState.dentists.find((d) => d.id === physioDoc.id).speciality, 'Physiotherapist');

        // 5. Doctor Search filtering by Physiotherapist returns only matching Physiotherapist doctor
        const searchRes = await requestJson(server, {
            method: 'GET',
            path: '/api/v1/doctors?specialty=Physiotherapist',
        });
        assert.equal(searchRes.status, 200);
        const foundDoctors = Array.isArray(searchRes.body.doctors)
            ? searchRes.body.doctors
            : (Array.isArray(searchRes.body.dentists) ? searchRes.body.dentists : []);
        assert.ok(foundDoctors.some((d) => d.id === physioDoc.id), 'Search for Physiotherapist must return registered Physiotherapist');
        assert.ok(!foundDoctors.some((d) => d.id === cardioDoc.id), 'Search for Physiotherapist must not include Cardiology doctor');
    } finally {
        supabaseConfig.supabaseAdmin.from = origFrom;
        supabaseConfig.supabase.auth.getUser = origGetUser;
        await new Promise((resolve) => server.close(resolve));
    }
});
